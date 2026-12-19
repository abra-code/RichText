// Sources/RichText/Rendering/RichTextTK2.swift
//
// The TextKit 2 backend for RichText: hosts the document in a TK2-backed text view whose layout
// manager vends our custom RichTextLayoutFragment (RichTextLayoutFragment.swift) to paint decorations.
// It is read-only-but-selectable, non-scrolling, transparent, and self-sizes by measuring the laid-out
// fragments. The TextKit 1 backend (RichTextRepresentableTK1, in RichText.swift) is unchanged; the
// two are selected by RichTextEngine so they can be compared.

import SwiftUI

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

// Retains the one TK2 piece that must outlive a render pass: the fragment provider, which the layout
// manager keeps only a WEAK reference to. Both platforms build the text view through the shared factory
// (RichTextAppKit / RichTextUIKit), which returns that provider as `owner` for the coordinator to hold.
final class TextKit2Coordinator {
    var owner: AnyObject?
    var appliedHighlights: RichTextHighlights?
    // setContent's setAttributedString on the content storage drops the rendering attributes with the
    // old text, so the applied value is stale after a content change even when it compares equal.
    var needsHighlightReapply = false
    let matchFrames = RichTextMatchFrameReporter()
    var contentGeneration = 0
    // The remote-image policy the current content was loaded under; a change re-runs the loading pass.
    var remoteImages: RichTextRemoteImages = .automatic
    // The text view's delegate for link clicks (RichTextLinkOpener), made with the view.
    var links: RichTextLinkOpener?
    #if canImport(UIKit)
    var heldImageTap: RichTextHeldImageTap?
    #endif
}

// Applies the find highlights as rendering attributes (RichTextHighlightTK2) when they changed, asks the
// view to show them (`invalidateDisplay`), and schedules the current match's frame report (see
// RichTextMatchFrameReporter). Shared by the AppKit / UIKit representables; `containerOrigin` is evaluated
// at measurement time, not now.
@MainActor
private func applyHighlightsTK2(_ highlights: RichTextHighlights?, layoutManager: NSTextLayoutManager?,
                                coordinator: TextKit2Coordinator, containerOrigin: @escaping () -> CGPoint,
                                storageLength: @escaping () -> Int, containerWidth: @escaping () -> CGFloat,
                                invalidateDisplay: () -> Void,
                                report: @escaping @MainActor (CGRect?) -> Void) {
    guard let layoutManager else {
        return
    }
    if coordinator.needsHighlightReapply || coordinator.appliedHighlights != highlights {
        coordinator.needsHighlightReapply = false
        coordinator.appliedHighlights = highlights
        RichTextHighlightTK2.apply(highlights, to: layoutManager)
        // After a content change the view redraws anyway; the extra marking costs nothing but a flag.
        invalidateDisplay()
    }
    scheduleMatchFrameTK2(highlights?.currentRange, layoutManager: layoutManager, coordinator: coordinator,
                          containerOrigin: containerOrigin, storageLength: storageLength,
                          containerWidth: containerWidth, report: report)
}

@MainActor
private func scheduleMatchFrameTK2(_ range: NSRange?, layoutManager: NSTextLayoutManager,
                                   coordinator: TextKit2Coordinator, containerOrigin: @escaping () -> CGPoint,
                                   storageLength: @escaping () -> Int, containerWidth: @escaping () -> CGFloat,
                                   report: @escaping @MainActor (CGRect?) -> Void) {
    coordinator.matchFrames.schedule({ [weak layoutManager, weak coordinator] in
        guard let layoutManager, let coordinator else {
            return (nil, 0, 0, 0, { nil })
        }
        return (range, containerWidth(), storageLength(), coordinator.contentGeneration, {
            guard let range, let rect = RichTextHighlightTK2.frame(of: range, in: layoutManager) else {
                return nil
            }
            let origin = containerOrigin()
            return rect.offsetBy(dx: origin.x, dy: origin.y)
        })
    }, report: report)
}

// Full content height under TextKit 2: force layout and take the bottom of the lowest fragment.
private func measuredHeight(_ layoutManager: NSTextLayoutManager) -> CGFloat {
    var maxY: CGFloat = 0
    layoutManager.enumerateTextLayoutFragments(from: layoutManager.documentRange.location,
                                               options: [.ensuresLayout]) { fragment in
        maxY = max(maxY, fragment.layoutFragmentFrame.maxY)
        return true
    }
    return maxY
}

#if canImport(AppKit)

// What a loading pass or a click runs after an image arrives or a placeholder changes: re-apply cached images
// to the live content, re-lay-out and redraw (see the TK1 twin in RichText.swift).
@MainActor
private func imageReloadTK2(_ textView: NSTextView) -> @MainActor () -> Void {
    return { [weak textView] in
        guard let textView, let content = RichTextAppKit.currentContent(of: textView),
              let layoutManager = textView.textLayoutManager else {
            return
        }
        RichTextImageLoading.applyCached(in: content)
        layoutManager.invalidateLayout(for: layoutManager.documentRange)
        textView.invalidateIntrinsicContentSize()
        textView.needsDisplay = true
    }
}

struct RichTextRepresentableTK2: NSViewRepresentable {
    let attributed: NSAttributedString
    let metrics: RichTextDecorationMetrics
    let widthBehavior: RichTextWidthBehavior
    let highlights: RichTextHighlights?
    let remoteImages: RichTextRemoteImages
    let openLink: (@MainActor (URL) -> Void)?
    let revealsCurrentMatch: Bool
    let onFocusChange: (@MainActor (Bool) -> Void)?
    let onCurrentMatchFrame: @MainActor (CGRect?) -> Void

    func makeCoordinator() -> TextKit2Coordinator {
        TextKit2Coordinator()
    }

    // Builds the text view through the shared AppKit factory (RichTextAppKit) so the SwiftUI host and a
    // plain AppKit host exercise identical setup. The factory's text view is a SelectableTextView, which
    // clears the SwiftUI-installed gesture delay so click-drag selection / link clicks reach TextKit 2.
    func makeNSView(context: Context) -> NSTextView {
        let (textView, owner) = RichTextAppKit.makeTextKit2View(attributed: attributed, metrics: metrics)
        context.coordinator.owner = owner
        let links = RichTextLinkOpener()
        links.attach(to: textView, open: openLink)
        context.coordinator.links = links
        (textView as? RichTextHostSnapping)?.snapsToHostBounds = true   // SwiftUI adaptor fills its host
        (textView as? RichTextHeldImageClicking)?.onHeldImageClick = { [weak textView, weak links] attachment in
            guard let textView, links?.isEnabled == true, let content = RichTextAppKit.currentContent(of: textView) else {
                return
            }
            RichTextImageLoading.loadOnClick(attachment, in: content, reload: imageReloadTK2(textView))
        }
        RichTextDiagnostics.register(textView)
        (textView as? RichTextDiagnosableTextView)?.diag.note(textView, "make", "len=\(attributed.length)")
        startImageLoading(textView, context.coordinator)
        return textView
    }

    func updateNSView(_ textView: NSTextView, context: Context) {
        (textView as? RichTextFocusReporting)?.focusChanged = onFocusChange
        context.coordinator.matchFrames.reveal = revealsCurrentMatch ? RichTextMatchReveal.action(for: textView) : nil
        if RichTextAppKit.currentContent(of: textView)?.isEqual(to: attributed) == false {
            (textView as? RichTextDiagnosableTextView)?.diag
                .note(textView, "contentChange", "len=\(RichTextAppKit.currentContent(of: textView)?.length ?? -1) -> \(attributed.length)")
            RichTextAppKit.setContent(attributed, on: textView)
            textView.invalidateIntrinsicContentSize()
            startImageLoading(textView, context.coordinator)
            context.coordinator.needsHighlightReapply = true
            context.coordinator.contentGeneration += 1
        } else if context.coordinator.remoteImages != remoteImages {
            startImageLoading(textView, context.coordinator)
        }
        context.coordinator.links?.attach(to: textView, open: openLink)
        applyHighlightsTK2(highlights, layoutManager: textView.textLayoutManager, coordinator: context.coordinator,
                           containerOrigin: { [weak textView] in textView?.textContainerOrigin ?? .zero },
                           storageLength: { [weak textView] in textView?.textStorage?.length ?? 0 },
                           containerWidth: { [weak textView] in textView?.textContainer?.size.width ?? 0 },
                           invalidateDisplay: { RichTextHighlightTK2.invalidateDisplay(in: textView) },
                           report: onCurrentMatchFrame)
    }

    // Fetch image attachments (as remoteImages allows); when each arrives, re-apply cached images to the live
    // content and re-lay-out.
    private func startImageLoading(_ textView: NSTextView, _ coordinator: TextKit2Coordinator) {
        guard let content = RichTextAppKit.currentContent(of: textView) else {
            return
        }
        coordinator.remoteImages = remoteImages
        RichTextImageLoading.startLoading(in: content, remoteImages: remoteImages, reload: imageReloadTK2(textView))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        // Resolve the width like the TK1 twin (see richTextResolvedLayout): a finite proposal wraps to it, an
        // unspecified / infinite one sizes to the natural content width - never the live bounds width, which
        // is 0 on the first layout pass. TK2 lays decorations out through a custom fragment whose height can
        // differ from NSAttributedString.size() (code blocks, quotes), so only the WIDTH is borrowed; the
        // height is measured below via the TK2 fragments.
        // Images no wider than the column a real proposal gives (see richTextFittingSize).
        if let storage = nsView.textStorage, let proposed = proposal.width, proposed.isFinite, proposed > 0,
           RichTextImageLoading.applyColumnWidth(proposed, in: storage), let layoutManager = nsView.textLayoutManager {
            layoutManager.invalidateLayout(for: layoutManager.documentRange)
        }
        let width = richTextResolvedLayout(proposalWidth: proposal.width, storage: nsView.textStorage,
                                           behavior: widthBehavior).width
        nsView.textContainer?.size = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        let height: CGFloat
        if let layoutManager = nsView.textLayoutManager {
            height = ceil(measuredHeight(layoutManager))
        } else if let layoutManager = nsView.layoutManager, let container = nsView.textContainer {
            // NSTextView silently downgrades itself to TextKit 1 for content TK2 cannot lay out (e.g.
            // NSTextTable decoded from RTF / HTML); textLayoutManager is nil from then on. Measure via the
            // TK1 stack instead of giving SwiftUI no answer. Only reached AFTER a downgrade - merely
            // touching .layoutManager on a live TK2 view would itself force one.
            layoutManager.ensureLayout(for: container)
            height = ceil(layoutManager.usedRect(for: container).height)
        } else {
            return nil
        }
        // Measuring mutates the LIVE container and SwiftUI probes several widths (including 0); the
        // container only re-tracks the view on an actual frame CHANGE. Restore the on-screen width so
        // drawing never uses probe geometry (a width-0 container draws nothing). See the TK1 twin.
        let liveWidth = nsView.bounds.width
        if liveWidth > 0, liveWidth != width {
            nsView.textContainer?.size = CGSize(width: liveWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        let size = CGSize(width: width, height: height)
        (nsView as? RichTextDiagnosableTextView)?.diag.noteFit(nsView, proposalWidth: proposal.width, result: size)
        if let range = highlights?.currentRange, let layoutManager = nsView.textLayoutManager {
            scheduleMatchFrameTK2(range, layoutManager: layoutManager, coordinator: context.coordinator,
                                  containerOrigin: { [weak nsView] in nsView?.textContainerOrigin ?? .zero },
                                  storageLength: { [weak nsView] in nsView?.textStorage?.length ?? 0 },
                                  containerWidth: { [weak nsView] in nsView?.textContainer?.size.width ?? 0 },
                                  report: onCurrentMatchFrame)
        }
        return size
    }
}

// When an NSView is embedded in SwiftUI via NSViewRepresentable, SwiftUI installs its own pan / click
// gesture recognizers on it with delaysPrimaryMouseButtonEvents = true. The pan recognizer buffers
// mouse-down / drag while it decides whether it owns the gesture, so primary mouse events reach the text
// view late and batched. A TextKit 2 NSTextView (which selects via normal event delivery) then never gets
// a real-time drag stream and click-drag selection silently fails - even though the caret cursor still
// shows on hover. Clearing the delay on each recognizer as it is attached restores selection. (TextKit 1
// is unaffected: its mouseDown enters a modal event-tracking loop that pulls events directly.)
final class SelectableTextView: NSTextView, RichTextDiagnosableTextView, RichTextHostSnapping,
                                RichTextHeldImageClicking, RichTextFocusReporting {
    let diag = RichTextViewDiagnostics()
    var focusChanged: (@MainActor (Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            reportFocus(true)
        }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            reportFocus(false)
        }
        return resigned
    }

    // AppKit does not resign a first responder that leaves the window (the window takes the focus), so a
    // focused document removed from the view tree would leave the find keys on window-wide.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, window?.firstResponder === self {
            reportFocus(false)
        }
        super.viewWillMove(toWindow: newWindow)
    }
    var snapsToHostBounds = false   // set true only under SwiftUI hosting (the factory also serves AppKit hosts)
    var onHeldImageClick: ((RichTextImageAttachment) -> Void)?

    override func mouseDown(with event: NSEvent) {
        if handleHeldImageClick(event) {
            return
        }
        super.mouseDown(with: event)
    }

    override func addGestureRecognizer(_ gestureRecognizer: NSGestureRecognizer) {
        gestureRecognizer.delaysPrimaryMouseButtonEvents = false
        super.addGestureRecognizer(gestureRecognizer)
    }

    // Geometry diagnostics (see RichTextDiagnostics.swift): record who mutates the view's geometry,
    // and cross-check the whole chain just before each draw.
    override func setFrameSize(_ newSize: NSSize) {
        diag.noteFrameSize(self, from: frame.size, to: newSize)
        super.setFrameSize(newSize)
        // The column follows the view: images no wider than it, laid out again if one changed size. Only the
        // TK2 layout manager is touched: reading .layoutManager would downgrade the view to TextKit 1.
        let column = newSize.width - 2 * textContainerInset.width
        if let textStorage, let textLayoutManager, RichTextImageLoading.applyColumnWidth(column, in: textStorage) {
            textLayoutManager.invalidateLayout(for: textLayoutManager.documentRange)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        diag.noteFrameOrigin(self, from: frame.origin, to: newOrigin)
        super.setFrameOrigin(newOrigin)
    }

    override func setBoundsOrigin(_ newOrigin: NSPoint) {
        diag.noteBoundsOrigin(self, from: bounds.origin, to: newOrigin)
        super.setBoundsOrigin(newOrigin)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        diag.note(self, "windowChange", window == nil ? "nil" : "attached")
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        snapToHostBoundsIfNeeded()
        diag.checkAndReport(self)
    }

    // Keep glyphs pinned to the top of the view - the TextKit 2 twin of RichTextTopAlignedTextView. If the
    // layout leaves a gap above the first line/fragment, the text renders low inside the chat bubble; subtract
    // that offset so it always draws from the top (a no-op when there is no offset). The offset is the top of
    // the first TK2 layout fragment; if the view has downgraded itself to TextKit 1 (NSTextTable content), fall
    // back to the TK1 used rect, matching the sizeThatFits height path.
    private var isMeasuringOrigin = false
    override var textContainerOrigin: NSPoint {
        let base = NSPoint(x: textContainerInset.width, y: textContainerInset.height)
        // Guard against re-entrancy: forcing layout below can query this origin back.
        guard !isMeasuringOrigin else {
            return base
        }
        isMeasuringOrigin = true
        defer { isMeasuringOrigin = false }
        let top: CGFloat
        if let layoutManager = textLayoutManager {
            var firstMinY: CGFloat = 0
            layoutManager.enumerateTextLayoutFragments(from: layoutManager.documentRange.location,
                                                       options: [.ensuresLayout]) { fragment in
                firstMinY = fragment.layoutFragmentFrame.minY
                return false   // first fragment only - it is the topmost
            }
            top = firstMinY
        } else if let layoutManager, let textContainer {
            top = layoutManager.usedRect(for: textContainer).minY
        } else {
            return base
        }
        return NSPoint(x: base.x, y: base.y - top)
    }
}

#elseif canImport(UIKit)

// See the AppKit twin.
@MainActor
private func imageReloadTK2(_ textView: UITextView) -> @MainActor () -> Void {
    return { [weak textView] in
        guard let textView, let content = RichTextUIKit.currentContent(of: textView),
              let layoutManager = textView.textLayoutManager else {
            return
        }
        RichTextImageLoading.applyCached(in: content)
        layoutManager.invalidateLayout(for: layoutManager.documentRange)
        textView.invalidateIntrinsicContentSize()
        textView.setNeedsDisplay()
    }
}

struct RichTextRepresentableTK2: UIViewRepresentable {
    let attributed: NSAttributedString
    let metrics: RichTextDecorationMetrics
    let widthBehavior: RichTextWidthBehavior
    let highlights: RichTextHighlights?
    let remoteImages: RichTextRemoteImages
    let openLink: (@MainActor (URL) -> Void)?
    let revealsCurrentMatch: Bool
    let onFocusChange: (@MainActor (Bool) -> Void)?
    let onCurrentMatchFrame: @MainActor (CGRect?) -> Void

    func makeCoordinator() -> TextKit2Coordinator {
        TextKit2Coordinator()
    }

    // Builds the text view through the shared UIKit factory (RichTextUIKit) so the SwiftUI host and a plain
    // UIKit host exercise identical setup.
    func makeUIView(context: Context) -> UITextView {
        let (textView, owner) = RichTextUIKit.makeTextKit2View(attributed: attributed, metrics: metrics)
        context.coordinator.owner = owner
        let links = RichTextLinkOpener()
        links.attach(to: textView, open: openLink)
        context.coordinator.links = links
        let tap = RichTextHeldImageTap(textView: textView)
        tap.onTap = { [weak textView, weak links] attachment in
            guard let textView, links?.isEnabled == true, let content = RichTextUIKit.currentContent(of: textView) else {
                return
            }
            RichTextImageLoading.loadOnClick(attachment, in: content, reload: imageReloadTK2(textView))
        }
        context.coordinator.heldImageTap = tap
        startImageLoading(textView, context.coordinator)
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        (textView as? RichTextFocusReporting)?.focusChanged = onFocusChange
        context.coordinator.matchFrames.reveal = revealsCurrentMatch ? RichTextMatchReveal.action(for: textView) : nil
        if RichTextUIKit.currentContent(of: textView)?.isEqual(to: attributed) == false {
            RichTextUIKit.setContent(attributed, on: textView)
            textView.invalidateIntrinsicContentSize()
            startImageLoading(textView, context.coordinator)
            context.coordinator.needsHighlightReapply = true
            context.coordinator.contentGeneration += 1
        } else if context.coordinator.remoteImages != remoteImages {
            startImageLoading(textView, context.coordinator)
        }
        context.coordinator.links?.attach(to: textView, open: openLink)
        applyHighlightsTK2(highlights, layoutManager: textView.textLayoutManager, coordinator: context.coordinator,
                           containerOrigin: { [weak textView] in
                               let inset = textView?.textContainerInset ?? .zero
                               return CGPoint(x: inset.left, y: inset.top)
                           },
                           storageLength: { [weak textView] in textView?.textStorage.length ?? 0 },
                           containerWidth: { [weak textView] in textView?.textContainer.size.width ?? 0 },
                           invalidateDisplay: { RichTextHighlightTK2.invalidateDisplay(in: textView) },
                           report: onCurrentMatchFrame)
    }

    private func startImageLoading(_ textView: UITextView, _ coordinator: TextKit2Coordinator) {
        guard let content = RichTextUIKit.currentContent(of: textView) else {
            return
        }
        coordinator.remoteImages = remoteImages
        RichTextImageLoading.startLoading(in: content, remoteImages: remoteImages, reload: imageReloadTK2(textView))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        // See the AppKit twin: borrow only the WIDTH from the shared resolver (natural content width for an
        // unspecified / infinite proposal, never the live bounds width); TK2 measures its own height below.
        // Images no wider than the column a real proposal gives (see richTextFittingSize).
        if let proposed = proposal.width, proposed.isFinite, proposed > 0,
           RichTextImageLoading.applyColumnWidth(proposed, in: uiView.textStorage),
           let layoutManager = uiView.textLayoutManager {
            layoutManager.invalidateLayout(for: layoutManager.documentRange)
        }
        let width = richTextResolvedLayout(proposalWidth: proposal.width, storage: uiView.textStorage,
                                           behavior: widthBehavior).width
        uiView.textContainer.size = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        let height: CGFloat
        if let layoutManager = uiView.textLayoutManager {
            height = ceil(measuredHeight(layoutManager))
        } else {
            height = ceil(uiView.sizeThatFits(CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)).height)
        }
        // See the AppKit twin: restore the on-screen width so drawing never uses probe geometry.
        let liveWidth = uiView.bounds.width
        if liveWidth > 0, liveWidth != width {
            uiView.textContainer.size = CGSize(width: liveWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        if let range = highlights?.currentRange, let layoutManager = uiView.textLayoutManager {
            scheduleMatchFrameTK2(range, layoutManager: layoutManager, coordinator: context.coordinator,
                                  containerOrigin: { [weak uiView] in
                                      let inset = uiView?.textContainerInset ?? .zero
                                      return CGPoint(x: inset.left, y: inset.top)
                                  },
                                  storageLength: { [weak uiView] in uiView?.textStorage.length ?? 0 },
                                  containerWidth: { [weak uiView] in uiView?.textContainer.size.width ?? 0 },
                                  report: onCurrentMatchFrame)
        }
        return CGSize(width: width, height: height)
    }
}

#endif
