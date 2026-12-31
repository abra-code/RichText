// Sources/RichText/Rendering/RichTextImage.swift
//
// Asynchronous image rendering. A Markdown image (![alt](url)) becomes a RichTextImageAttachment - an
// NSTextAttachment that starts as a sized placeholder (so layout reserves space) and, once the bytes are
// fetched, shows the image at its natural size, scaled down only to the width of its text column (never up).
// RichTextImageLoading fetches URLs off the main thread and caches decoded images in a PROCESS-WIDE cache;
// the attachment checks that cache at creation, so a rebuilt attributed string (SwiftUI re-inits the view
// freely) shows an already-loaded image immediately instead of flashing the placeholder again. When a fetch
// finishes, a reload closure re-applies cached images to the LIVE text storage and re-lays-out - which is why
// correctness does not depend on the SwiftUI view (or its attributed string) being stable across updates.
//
// Attachments are real text-attachment characters, so images stay part of the one selectable text view.
//
// Image LOADING + CACHING (memory + disk, off-main decode/scale) is delegated to the reusable
// AsyncImageCache.ImageStore; this file is only the RichText glue - the attachment, the placeholder, the copy
// representation the serializers embed, and mapping text attachments to store load requests.

import Foundation
import AsyncImageCache

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// When the images of a view load: the remote ones by one rule, unless the host's rule for single remote images says
/// otherwise of one (`remoteByURL`), each local one by its own (`local`), and one that is in neither at once. The host's
/// rules are asked for each image when a view is made or updated, so that two policies compare, and an update that
/// changes nothing starts nothing.
struct RichTextImagePolicy: Equatable {
    var remote: RichTextRemoteImages = .automatic
    var remoteByURL: [URL: RichTextRemoteImages] = [:]
    var local: [URL: RichTextRemoteImages] = [:]

    init(remote: RichTextRemoteImages = .automatic) {
        self.remote = remote
    }

    @MainActor
    init(remote: RichTextRemoteImages, remoteRule: (@MainActor (URL) -> RichTextRemoteImages?)? = nil,
         local rule: (@MainActor (URL) -> RichTextRemoteImages)?, in content: NSAttributedString) {
        self.remote = remote
        guard rule != nil || remoteRule != nil else {
            return
        }
        content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: content.length)) { value, _, _ in
            guard let url = (value as? RichTextImageAttachment)?.url else {
                return
            }
            if RichTextURLPolicy.isLocalImage(url) {
                if let rule, local[url] == nil {
                    local[url] = rule(url)
                }
            } else if RichTextURLPolicy.isRemoteImage(url), let remoteRule, remoteByURL[url] == nil {
                remoteByURL[url] = remoteRule(url)
            }
        }
    }

    func mode(for url: URL) -> RichTextRemoteImages {
        RichTextURLPolicy.isRemoteImage(url) ? remoteByURL[url] ?? remote : local[url] ?? .automatic
    }
}

/// An image attachment that is a placeholder until its bytes load, then shows the (width-capped) image.
final class RichTextImageAttachment: NSTextAttachment {
    let url: URL?
    let alt: String
    private(set) var loadedImage: RTVImage?
    private var failed = false
    private(set) var hold: RichTextImageHold = .none
    // Set by a click on the held placeholder, so a later loading pass under `.onClick` fetches this
    // attachment instead of holding it again.
    var approved = false
    // The widest the image is decoded, in pixels (a memory guard, not a display size). Not private:
    // RichTextImageLoading (same file, different type) reads it so every cache lookup / load for this
    // attachment builds the SAME ImageRequest variant (see RichTextImageLoading.imageRequest).
    let decodeWidth: CGFloat
    // The width of the text column the image is shown in (setColumnWidth), in points; nil until the view knows
    // it. A wider image is scaled down to it; a narrower one keeps its natural size, never scaled up.
    private(set) var columnWidth: CGFloat?
    // A width the image is never shown wider than, whatever the column: set for an image in a table cell, whose
    // width is fixed when the table is built (RichTextImageLoading.tableCellMaxWidth); nil elsewhere.
    let fixedMaxWidth: CGFloat?

    init(alt: String, url: URL?, decodeWidth: CGFloat = RichTextImageLoading.decodeMaxWidth, fixedMaxWidth: CGFloat? = nil) {
        self.fixedMaxWidth = fixedMaxWidth
        self.alt = alt
        self.url = url
        self.decodeWidth = decodeWidth
        super.init(data: nil, ofType: nil)
        // If this URL was already fetched (e.g. the attributed string was rebuilt), show it right away.
        // cachedImage gates the scheme (a disallowed image is never fetched, so it is never in the cache) and uses
        // this attachment's decodeWidth so the variant key matches what a load would store.
        if let url, let cached = RichTextImageLoading.cachedImage(for: url, decodeWidth: decodeWidth) {
            loadedImage = cached
        }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The host's rule for local images refuses this one. It keeps its placeholder also when its bytes are in the cache.
    private(set) var isRefused = false

    /// Refuses the image, also one that shows, or takes that back. Returns true when the attachment changed.
    @discardableResult
    func setRefused(_ refused: Bool) -> Bool {
        guard refused != isRefused else {
            return false
        }
        isRefused = refused
        loadedImage = nil
        hold = refused ? .off : .none
        refresh()
        return true
    }

    func setImage(_ image: RTVImage) {
        guard !isRefused else {
            return
        }
        loadedImage = image
        failed = false
        hold = .none
        refresh()
    }

    /// Hold (or release) a not-yet-loaded image. Returns true when the placeholder changed and needs a redraw.
    @discardableResult
    func setHold(_ newHold: RichTextImageHold) -> Bool {
        guard loadedImage == nil, hold != newHold else {
            return false
        }
        hold = newHold
        refresh()
        return true
    }

    var hasFailed: Bool {
        return failed
    }

    /// Shows the image (or its placeholder) no wider than a text column `width` points wide. Returns true when
    /// its size changed, so the text must be laid out again.
    @discardableResult
    func setColumnWidth(_ width: CGFloat) -> Bool {
        guard width > 0, width != columnWidth else {
            return false
        }
        let before = bounds.size
        columnWidth = width
        refresh()
        return bounds.size != before
    }

    func markFailed() {
        failed = true
        refresh()
    }

    // Drive rendering through the `image` and `bounds` PROPERTIES, not the image(forBounds:) /
    // attachmentBounds(for:) overrides: macOS TextKit 1 draws an attachment from its image/cell property and
    // does NOT reliably call those overrides, so overriding-only renders nothing on macOS (not even the
    // placeholder). Setting the properties works on both platforms and both engines.
    private func refresh() {
        if let loadedImage {
            image = loadedImage
            bounds = CGRect(origin: .zero, size: displaySize(loadedImage))
        } else {
            let size = CGSize(width: min(columnWidth ?? 240, 240), height: 120)
            let label = RichTextImageAttachment.placeholderLabel(alt: alt, url: url, failed: failed, hold: hold)
            image = RichTextImageAttachment.placeholderImage(size: size, label: label)
            bounds = CGRect(origin: .zero, size: size)
        }
    }

    // The image at its natural size (a point per decoded pixel), scaled down to the column (and a table cell's
    // fixed cap) when it is wider; never scaled up. Before the column is known, the natural size up to that cap.
    private func displaySize(_ image: RTVImage) -> CGSize {
        guard image.size.width > 0 else {
            return CGSize(width: min(columnWidth ?? 240, 240), height: 120)
        }
        let limits = [columnWidth, fixedMaxWidth].compactMap { $0 }
        guard let limit = limits.min(), image.size.width > limit else {
            return image.size
        }
        let scale = limit / image.size.width
        return CGSize(width: limit, height: (image.size.height * scale).rounded())
    }

    /// The placeholder's text: the alt text while loading or after a failure; for a held remote image, the alt
    /// text over a second line naming the image's host, so the user sees where a click would send a request.
    static func placeholderLabel(alt: String, url: URL?, failed: Bool, hold: RichTextImageHold) -> String {
        #if canImport(AppKit)
        let action = "Click"
        #else
        let action = "Tap"
        #endif
        return RichTextImagePlaceholder.label(alt: alt, url: url, failed: failed, hold: hold, action: action)
    }

    // A light rounded box with the label, one paragraph per line, each truncated rather than wrapped.
    private static func placeholderImage(size: CGSize, label: String) -> RTVImage? {
        guard size.width > 1, size.height > 1 else {
            return nil
        }
        let rect = CGRect(origin: .zero, size: size)
        let lineCount = CGFloat(label.split(separator: "\n", omittingEmptySubsequences: false).count)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: RTVFont.systemFont(ofSize: 12),
            .foregroundColor: RTVColors.secondary,
            .paragraphStyle: paragraph,
        ]
        let text = NSMutableAttributedString(string: label, attributes: attributes)
        // The last line of a held image's label names the host a click would contact. Truncate it in the
        // middle, so a long host keeps its right end - the domain that receives the request - on screen: at
        // the tail, "https://apple.com.images.chart.collector.example/" shows as "...from apple.com.images.c...".
        let lastBreak = (label as NSString).range(of: "\n", options: .backwards)
        if lastBreak.location != NSNotFound {
            let hostParagraph = NSMutableParagraphStyle()
            hostParagraph.alignment = .center
            hostParagraph.lineBreakMode = .byTruncatingMiddle
            text.addAttribute(.paragraphStyle, value: hostParagraph,
                              range: NSRange(location: NSMaxRange(lastBreak), length: text.length - NSMaxRange(lastBreak)))
        }
        let inset = rect.insetBy(dx: 8, dy: max(0, (size.height - 16 * lineCount) / 2))

        let draw: () -> Void = {
            fillRoundedRect(rect.insetBy(dx: 0.5, dy: 0.5), radius: 6, color: RTVColors.codeFill)
            #if canImport(AppKit)
            let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
            border.lineWidth = 1
            RTVColors.separator.setStroke()
            border.stroke()
            #else
            let border = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 6)
            border.lineWidth = 1
            RTVColors.separator.setStroke()
            border.stroke()
            #endif
            text.draw(with: inset, options: [.usesLineFragmentOrigin], context: nil)
        }

        #if canImport(UIKit)
        return UIGraphicsImageRenderer(size: size).image { _ in draw() }
        #else
        let image = NSImage(size: size)
        image.lockFocus()
        draw()
        image.unlockFocus()
        return image
        #endif
    }
}

/// Loads and caches images for the attachments in a rendered document. Stateless from the view's point of
/// view: the cache is process-wide and the reload closure operates on the live text storage, so it does
/// not matter how often SwiftUI rebuilds the view or its attributed string.
@MainActor
enum RichTextImageLoading {
    // Loading + caching (memory + disk, off-main decode) is delegated to AsyncImageCache.ImageStore. This
    // enum is the glue that maps text attachments to store load requests and re-applies loaded images to the
    // live text storage.
    //
    // One fetch per URL at a time, and EVERY document that needs the URL meanwhile waits on that one fetch:
    // `waiting` maps each URL being fetched to the documents to update when it ends. A document that found
    // the fetch already running used to be skipped and never told, so when several views showed the same
    // image at once (the same inline image in three documents, the same picture in two messages) only the
    // first showed it; the rest kept their placeholder until SwiftUI happened to rebuild them.
    private static var waiting: [URL: [(content: NSAttributedString, reload: @MainActor () -> Void)]] = [:]

    // The widest an inline image is decoded, in pixels: a memory guard (a decompression-bomb / OOM defense), not
    // a display size. The image is shown at its natural size, a point per decoded pixel, scaled down only to the
    // width of its text column (RichTextImageAttachment.setColumnWidth); a wider source is decoded down to this.
    // A display cap here (it was 320) both shrank every larger image to a thumbnail and, decoded at that width,
    // drew it soft on a 2x display.
    nonisolated static let decodeMaxWidth: CGFloat = 4096

    // The widest an image in a table cell is shown: a cell's width is set when the table is built, before the
    // image loads, so it cannot follow the view; this is the cap every image had before (320 points).
    nonisolated static let tableCellMaxWidth: CGFloat = 320

    // The SINGLE place that builds a store request for an inline image, so every lookup and the load for a
    // given URL share ONE variant key (ImageRequest.variantKey includes targetWidth; a mismatch between the
    // stored variant and a lookup = permanent cache miss => images reload forever / never display).
    // targetWidth caps the decode/downscale (see decodeMaxWidth); it is the same at every call site and does
    // not depend on the screen or the column, so the variant key never changes with the window.
    nonisolated static func imageRequest(for url: URL, decodeWidth: CGFloat) -> ImageRequest {
        return ImageRequest(url: url, targetWidth: decodeWidth)
    }

    nonisolated static func cachedImage(for url: URL, decodeWidth: CGFloat = decodeMaxWidth) -> RTVImage? {
        // Disallowed schemes (javascript:, relative paths, ...) are never loaded, so never cached - short-circuit.
        guard RichTextURLPolicy.allowsImage(url) else {
            return nil
        }
        return ImageStore.shared.cachedImage(for: imageRequest(for: url, decodeWidth: decodeWidth))
    }

    /// Gives every image attachment in `content` the width of the text column it is shown in, `width` points:
    /// a wider image is shown at that width, a narrower one at its natural size. Returns true when an image's
    /// size changed, so the caller lays the text out again.
    @discardableResult
    static func applyColumnWidth(_ width: CGFloat, in content: NSAttributedString) -> Bool {
        guard width > 0, width.isFinite else {
            return false
        }
        var changed = false
        content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: content.length)) { value, range, _ in
            if let attachment = value as? RichTextImageAttachment,
               attachment.setColumnWidth(room(in: width, at: range.location, of: content)) {
                changed = true
            }
        }
        return changed
    }

    // The width an image has on its line: the column less its paragraph's indents. A quote or a list item is
    // indented, so a column-wide image there would run past the right edge and be cut off. tailIndent is
    // measured from the right edge when negative, from the left when positive, none when 0. A T1 table row's
    // indents place its last cell, not the cell an image is in, so a table row keeps the whole column.
    private static func room(in width: CGFloat, at index: Int, of content: NSAttributedString) -> CGFloat {
        guard content.attribute(.rtvTableRow, at: index, effectiveRange: nil) == nil,
              let style = content.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle else {
            return width
        }
        let leading = max(style.headIndent, style.firstLineHeadIndent)
        let trailing = style.tailIndent > 0 ? min(width, style.tailIndent) : width + style.tailIndent
        return max(1, trailing - leading)
    }

    /// The embeddable bytes + format + display size of an already-loaded image, or nil if not loaded. Used by
    /// the serializers to embed the picture in copied RTF/HTML - sourced from the store's original-bytes cache
    /// (PNG/JPEG/GIF kept verbatim; other formats were transcoded once at load time).
    nonisolated static func cachedInlineImage(for url: URL, maxWidth: CGFloat = decodeMaxWidth) -> RichTextInlineImage? {
        // Defense in depth at the embed boundary: only allow-listed image schemes are embeddable. (Loads are
        // already gated, so a disallowed scheme is never in the cache - but this makes the rule explicit here.)
        // This path embeds the ORIGINAL bytes (variant-width-independent), so it does not build an ImageRequest.
        guard RichTextURLPolicy.allowsImage(url), let original = ImageStore.shared.cachedOriginalBytes(for: url) else {
            return nil
        }
        // Transcode lazily, from the cache's ORIGINAL bytes - the cache stays generic (no copy concerns).
        return RichTextEmbeddedImage.make(from: original.data, pixelSize: original.pixelSize, maxWidth: maxWidth)
    }

    /// Apply any cached images to the not-yet-loaded image attachments in `content` (a rendered attributed
    /// string or a live NSTextStorage). With `images`, a local image that it refuses goes back to its placeholder
    /// first, and one that it no longer refuses can show again. Returns true if it changed anything.
    @discardableResult
    static func applyCached(in content: NSAttributedString, images: RichTextImagePolicy? = nil) -> Bool {
        var changed = false
        content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: content.length)) { value, _, _ in
            guard let attachment = value as? RichTextImageAttachment else {
                return
            }
            if let images, let url = attachment.url, RichTextURLPolicy.isLocalImage(url),
               attachment.setRefused(images.mode(for: url) == .never) {
                changed = true
            }
            guard attachment.loadedImage == nil, !attachment.isRefused,
                  let url = attachment.url, RichTextURLPolicy.allowsImage(url),
                  let image = ImageStore.shared.cachedImage(for: imageRequest(for: url, decodeWidth: attachment.decodeWidth)) else {
                return
            }
            attachment.setImage(image)
            changed = true
        }
        return changed
    }

    /// Start loading every not-yet-cached image URL in `content`, as `images` allows: under `.onClick`
    /// and `.never` an image is held with a placeholder instead of fetched, unless (under
    /// `.onClick` only) the user already clicked it. `reload` is called on the main actor after each load
    /// finishes, and once more when this pass changed a placeholder (it should re-apply cached images to the
    /// live storage and re-lay-out).
    static func startLoading(in content: NSAttributedString, images: RichTextImagePolicy,
                             reload: @escaping @MainActor () -> Void) {
        var placeholderChanged = applyCached(in: content, images: images)
        content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: content.length)) { value, _, _ in
            guard let attachment = value as? RichTextImageAttachment, attachment.loadedImage == nil else {
                return
            }
            // Gate the scheme here so a disallowed URL (javascript:, a relative path, ...) is never fetched. Its
            // placeholder says the image is unavailable rather than loading forever.
            guard let url = attachment.url, RichTextURLPolicy.allowsImage(url) else {
                if !attachment.hasFailed {
                    attachment.markFailed()
                    placeholderChanged = true
                }
                return
            }
            // A click approved the image under .onClick; it does not outlive a switch to .never (a clicked
            // image whose fetch failed would otherwise be fetched again here).
            let mode = images.mode(for: url)
            if mode == .never || (mode == .onClick && !attachment.approved) {
                if attachment.setHold(mode == .onClick ? .awaitingClick : .off) {
                    placeholderChanged = true
                }
                return
            }
            if attachment.setHold(.none) {
                placeholderChanged = true
            }
            fetch(attachment, url: url, in: content, reload: reload)
        }
        if placeholderChanged {
            reload()
        }
    }

    /// A click (tap) on a held image's placeholder: fetch that image, and remember the click so later loading
    /// passes over the same attachment fetch it too. Returns false, doing nothing, when the attachment was not
    /// waiting for a click.
    @discardableResult
    static func loadOnClick(_ attachment: RichTextImageAttachment, in content: NSAttributedString,
                            reload: @escaping @MainActor () -> Void) -> Bool {
        guard attachment.hold == .awaitingClick, let url = attachment.url, RichTextURLPolicy.allowsImage(url) else {
            return false
        }
        attachment.approved = true
        attachment.setHold(.none)
        fetch(attachment, url: url, in: content, reload: reload)
        reload()
        return true
    }

    /// Whether a fetch of `url` is running (for tests).
    static func isFetching(_ url: URL) -> Bool {
        return waiting[url] != nil
    }

    // Fetch one attachment's image unless it is cached; if a fetch of the URL is already running, wait on it
    // instead. When it ends, every waiting document gets the image (or, on failure, its not-yet-loaded
    // attachments of that URL say so) and its view is reloaded. decodeWidth aligns the cache-check and the load
    // variant key with the attachment's stored variant (see imageRequest).
    private static func fetch(_ attachment: RichTextImageAttachment, url: URL, in content: NSAttributedString,
                              reload: @escaping @MainActor () -> Void) {
        // A running fetch is joined BEFORE the cache is checked: the store caches the image off the main
        // thread and only then ends the fetch here, so a document that saw the image cached in between (after
        // its own applyCached) and returned would never get it.
        if let documents = waiting[url] {
            // One entry per document: a document using the image twice is updated once.
            if !documents.contains(where: { $0.content === content }) {
                waiting[url]?.append((content, reload))
            }
            return
        }
        guard ImageStore.shared.cachedImage(for: imageRequest(for: url, decodeWidth: attachment.decodeWidth)) == nil else {
            return
        }
        waiting[url] = [(content, reload)]
        let decodeWidth = attachment.decodeWidth
        Task {
            let image = await load(url, decodeWidth: decodeWidth)
            let documents = waiting.removeValue(forKey: url) ?? []
            for document in documents {
                if let image {
                    // The delivered image, not only a cache lookup: NSCache drops at once an entry that costs
                    // more than its limit (a large decoded image), so a lookup alone would never show it.
                    setImage(image, for: url, in: document.content)
                } else {
                    markFailed(url, in: document.content)
                }
                applyCached(in: document.content)
                document.reload()
            }
        }
    }

    // After a fetch: every not-yet-loaded attachment of `url` in `content` shows the image (as applyCached does).
    private static func setImage(_ image: RTVImage, for url: URL, in content: NSAttributedString) {
        content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: content.length)) { value, _, _ in
            if let attachment = value as? RichTextImageAttachment, attachment.url == url, attachment.loadedImage == nil {
                attachment.setImage(image)
            }
        }
    }

    // After a failed fetch: every attachment of `url` in `content` still waiting for it says it is unavailable.
    // Held attachments keep their "click to load" placeholder; they were never waiting.
    private static func markFailed(_ url: URL, in content: NSAttributedString) {
        content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: content.length)) { value, _, _ in
            if let attachment = value as? RichTextImageAttachment, attachment.url == url,
               attachment.loadedImage == nil, attachment.hold == .none {
                attachment.markFailed()
            }
        }
    }

    // Bridge the store's completion-based load into async so the surrounding Task stays on the main actor.
    // decodeWidth is threaded through so the LOAD stores the same variant the lookups above check for.
    private static func load(_ url: URL, decodeWidth: CGFloat) async -> RTVImage? {
        return await withCheckedContinuation { continuation in
            ImageStore.shared.load(imageRequest(for: url, decodeWidth: decodeWidth)) { image in
                continuation.resume(returning: image)
            }
        }
    }

}

extension RichTextImageLoading {
    /// The held attachments of `content` that wait for a click, with their character indexes.
    static func attachmentsAwaitingClick(in content: NSAttributedString) -> [(index: Int, attachment: RichTextImageAttachment)] {
        var found: [(index: Int, attachment: RichTextImageAttachment)] = []
        content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: content.length)) { value, range, _ in
            if let attachment = value as? RichTextImageAttachment, attachment.hold == .awaitingClick {
                found.append((range.location, attachment))
            }
        }
        return found
    }
}

#if canImport(AppKit)

extension RichTextImageLoading {
    /// The image attachment under `point` (in `textView`'s coordinates) whose placeholder waits for a click,
    /// or nil. Each held attachment's own rectangle is tested, rather than the character nearest the point:
    /// TextKit 2 answers an insertion-index query with the end of the document until the view has been laid
    /// out for display, and a document holds few images.
    static func heldAttachment(at point: CGPoint, in textView: NSTextView) -> RichTextImageAttachment? {
        guard let storage = textView.textStorage, let window = textView.window else {
            return nil
        }
        for (index, attachment) in attachmentsAwaitingClick(in: storage) {
            let screenRect = textView.firstRect(forCharacterRange: NSRange(location: index, length: 1), actualRange: nil)
            let rect = textView.convert(window.convertFromScreen(screenRect), from: nil)
            if rect.contains(point) {
                return attachment
            }
        }
        return nil
    }
}

/// A RichText text view that loads a held image when its placeholder is clicked (RichTextRemoteImages.onClick).
@MainActor
protocol RichTextHeldImageClicking: NSTextView {
    var onHeldImageClick: ((RichTextImageAttachment) -> Void)? { get set }
}

extension RichTextHeldImageClicking {
    /// Call first in mouseDown: true when the press began on a held image and has been handled. The image
    /// is fetched only on a completed click - the mouse released on the same placeholder, with no modifier
    /// keys - so a drag that starts on a placeholder, or a Control-click for the menu, sends nothing. A
    /// press with modifiers is left to the text view (Shift extends a selection, Control opens the menu).
    func handleHeldImageClick(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.shift, .control, .option, .command])
        guard let onHeldImageClick, modifiers.isEmpty,
              let attachment = RichTextImageLoading.heldAttachment(at: convert(event.locationInWindow, from: nil), in: self) else {
            return false
        }
        // The usual NSView tracking loop: consume the press until the button comes up.
        var release: NSEvent?
        while let next = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            if next.type == .leftMouseUp {
                release = next
                break
            }
        }
        if let release,
           RichTextImageLoading.heldAttachment(at: convert(release.locationInWindow, from: nil), in: self) === attachment {
            onHeldImageClick(attachment)
        }
        return true
    }
}

#elseif canImport(UIKit)

extension RichTextImageLoading {
    /// The image attachment under `point` (in `textView`'s coordinates) whose placeholder waits for a tap,
    /// or nil. The point must fall inside the attachment's own rectangle, not merely nearest to it.
    static func heldAttachment(at point: CGPoint, in textView: UITextView) -> RichTextImageAttachment? {
        // See the AppKit twin for why each held attachment is tested rather than the nearest character.
        for (index, attachment) in attachmentsAwaitingClick(in: textView.textStorage) {
            guard let start = textView.position(from: textView.beginningOfDocument, offset: index),
                  let end = textView.position(from: start, offset: 1),
                  let range = textView.textRange(from: start, to: end) else {
                continue
            }
            if textView.firstRect(for: range).contains(point) {
                return attachment
            }
        }
        return nil
    }
}

/// Loads a held image when its placeholder is tapped (RichTextRemoteImages.onClick). The recognizer begins only
/// on a held image and recognizes alongside the text view's own gestures, so selection and links elsewhere are
/// untouched. Retained by the representable's coordinator.
@MainActor
final class RichTextHeldImageTap: NSObject, UIGestureRecognizerDelegate {
    private weak var textView: UITextView?
    var onTap: ((RichTextImageAttachment) -> Void)?

    init(textView: UITextView) {
        self.textView = textView
        super.init()
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = self
        textView.addGestureRecognizer(recognizer)
    }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let textView, let onTap,
              let attachment = RichTextImageLoading.heldAttachment(at: recognizer.location(in: textView), in: textView) else {
            return
        }
        onTap(attachment)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let textView, onTap != nil else {
            return false
        }
        return RichTextImageLoading.heldAttachment(at: gestureRecognizer.location(in: textView), in: textView) != nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }
}

#endif
