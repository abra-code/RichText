// Sources/RichText/Gtk/RichTextGtkImageSlot.swift
//
// One image in the GTK view: the widget at the image's child anchor. It is a placeholder (a framed box with the
// alt text, or for a held remote image the host a click would contact) until the image loads through
// AsyncImageCache, then the image at its natural size, scaled down only to its room on the line (never up), as on
// Apple platforms. Loading follows RichTextRemoteImages: automatic, on a click on the placeholder, or never; data:
// images always load, local file: images as the view's localImages says (at once without it), and an image whose scheme is not allow-listed (javascript:, a relative path)
// never does.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import AsyncImageCache
import CRichTextGtk

@MainActor
final class RichTextGtkImageSlot {
    /// The widest an image is decoded, in pixels: a memory guard, not a display size (as
    /// RichTextImageLoading.decodeMaxWidth on Apple platforms). The image shows at its natural size, a point a
    /// pixel, scaled down only when its room on the line is narrower (setColumnWidth), never up.
    nonisolated static let decodeMaxWidth = 4096.0
    /// The widest an image in a table cell is shown: a cell's width is set when the table is built, before the
    /// image loads (as RichTextImageLoading.tableCellMaxWidth).
    nonisolated static let tableCellMaxWidth = 320.0
    static let placeholderSize = (width: 240.0, height: 120.0)

    /// The widget placed at the anchor: a box holding the placeholder or the picture.
    let widget: UnsafeMutablePointer<GtkWidget>
    let alt: String
    let url: URL?
    /// The left margin of the image's paragraph, taken off the view's width.
    let indent: Double
    /// A width the image is never shown wider than (an image in a table cell), else nil.
    let fixedMaxWidth: Double?
    /// The width the image has on its line (setColumnWidth), nil until the view is allocated.
    private(set) var room: Double?
    private var picture: UnsafeMutablePointer<GtkWidget>?
    /// The shown size, which the box's layout reads (applySize).
    let sizing = RichTextGtkImageSizing()
    private(set) var hold: RichTextImageHold = .none
    private(set) var failed = false
    private(set) var loaded: PlatformImage?
    private var approved = false
    private var isRefused = false      // by the host's rule for local images
    private var loading = false        // a load is in flight: starting again (a policy change) waits for it
    private let frame: UnsafeMutablePointer<GtkWidget>
    private let label: UnsafeMutablePointer<GtkWidget>

    init(alt: String, url: URL?, indent: Double = 0, fixedMaxWidth: Double? = nil) {
        self.alt = alt
        self.url = url
        self.indent = indent
        self.fixedMaxWidth = fixedMaxWidth
        // A reference of the slot's own on the box and the frame: the frame leaves the box when the image
        // shows, and the box leaves the text view when the document is rebuilt.
        widget = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0)!
        g_object_ref_sink(UnsafeMutableRawPointer(widget))
        frame = gtk_frame_new(nil)!
        g_object_ref_sink(UnsafeMutableRawPointer(frame))
        label = gtk_label_new(nil)!
        gtk_label_set_justify(OpaquePointer(label), GTK_JUSTIFY_CENTER)
        gtk_label_set_ellipsize(OpaquePointer(label), PANGO_ELLIPSIZE_MIDDLE)
        gtk_widget_add_css_class(label, "dim-label")
        gtk_widget_set_valign(label, GTK_ALIGN_CENTER)
        gtk_frame_set_child(Self.cast(frame), label)
        gtk_box_append(Self.cast(widget), frame)
        // Sized by RichTextGtkImageLayout from `sizing`, not by size requests: a request is a minimum the text view
        // passes on, so an image's would hold the window at least that wide and never let it shrink to the window.
        RichTextGtkImageLayout.install(on: widget, sizing)
        applySize()
        let click = gtk_gesture_click_new()!
        RichTextGtkSignals.onClickReleased(UnsafeMutableRawPointer(click)) { [weak self] _, _ in
            self?.placeholderClicked()
        }
        gtk_widget_add_controller(frame, click)
        refresh()
    }

    /// The request every lookup and load of this image uses, so they share one cache variant.
    var request: ImageRequest? {
        url.map { ImageRequest(url: $0, targetWidth: Self.decodeMaxWidth) }
    }

    /// Shows the image if it is cached, else loads it or holds it as `policy` says, which is the policy for this image.
    /// A local image under .never does not show from the cache either: the host refuses the picture itself.
    func start(policy: RichTextRemoteImages) {
        isRefused = policy == .never && url.map(RichTextURLPolicy.isLocalImage) == true
        if isRefused {
            hide()
            return
        }
        guard loaded == nil, !loading else {
            return
        }
        guard let url, let request, RichTextURLPolicy.allowsImage(url) else {
            // Not an allow-listed scheme (javascript:, a relative path, a malformed URL): never read.
            failed = true
            refresh()
            return
        }
        if let cached = ImageStore.shared.cachedImage(for: request) {
            show(cached)
            return
        }
        // A click approves the image under .onClick only; it does not outlive a switch to .never (a clicked
        // image whose fetch failed would otherwise be fetched again), as on Apple platforms.
        switch policy {
        case .never:
            setHold(.off)
            return
        case .onClick:
            if !approved {
                setHold(.awaitingClick)
                return
            }
        case .automatic:
            break
        }
        setHold(.none)
        loading = true
        ImageStore.shared.load(request) { [weak self] image in
            // Completions run on the GLib main context's thread, the main thread.
            MainActor.assumeIsolated {
                guard let self else {
                    return
                }
                self.loading = false
                guard !self.isRefused else {
                    return
                }
                if let image {
                    self.show(image)
                } else {
                    self.failed = true
                    self.refresh()
                }
            }
        }
    }

    /// The placeholder's text now.
    var placeholderText: String {
        RichTextImagePlaceholder.label(alt: alt, url: url, failed: failed, hold: hold, action: "Click")
    }

    /// A click on the placeholder (internal for tests).
    func placeholderClicked() {
        guard hold == .awaitingClick else {
            return
        }
        approved = true
        start(policy: .automatic)
    }

    private func setHold(_ newHold: RichTextImageHold) {
        hold = newHold
        refresh()
    }

    private func refresh() {
        gtk_label_set_text(OpaquePointer(label), placeholderText)
        gtk_widget_set_cursor_from_name(frame, hold == .awaitingClick ? "pointer" : nil)
    }

    // The placeholder of a refused image, in place of the picture if that shows.
    private func hide() {
        if let picture {
            gtk_box_remove(Self.cast(widget), picture)
            gtk_box_append(Self.cast(widget), frame)
            self.picture = nil
            loaded = nil
        }
        setHold(.off)
        applySize()
    }

    // The picture in place of the placeholder, at the display size (applySize).
    private func show(_ image: PlatformImage) {
        guard loaded == nil else {
            return
        }
        loaded = image
        hold = .none
        failed = false
        let picture = gtk_picture_new_for_paintable(image.texture)!
        self.picture = picture
        gtk_picture_set_content_fit(OpaquePointer(picture), GTK_CONTENT_FIT_FILL)
        gtk_picture_set_alternative_text(OpaquePointer(picture), alt.isEmpty ? nil : alt)
        gtk_box_remove(Self.cast(widget), frame)
        gtk_box_append(Self.cast(widget), picture)
        applySize()
    }

    /// The view has `viewWidth` for its text: the image has that less its paragraph's margin.
    func setColumnWidth(_ viewWidth: Double) {
        let newRoom = max(1, viewWidth - indent)
        guard viewWidth > 0, newRoom != room else {
            return
        }
        room = newRoom
        applySize()
    }

    /// The widest the image is shown: its room on the line and a table cell's cap, whichever is less.
    var limit: Double? {
        [room, fixedMaxWidth].compactMap { $0 }.min()
    }

    /// The width the image's line takes with the image at its natural size (a table cell's cap aside): its
    /// paragraph's margin and the image, or the placeholder. The view's natural width counts this, not the shown
    /// width, which follows the view's own width and would shrink it a step each allocation in a parent that gives
    /// the view its natural width.
    var naturalLineWidth: Double {
        let width = loaded.map { Double($0.pixelWidth) } ?? Self.placeholderSize.width
        return indent + min(width, fixedMaxWidth ?? width)
    }

    // The picture at its natural size (a point a pixel), scaled down to the limit when wider, never up; the
    // placeholder no wider than the limit either.
    private func applySize() {
        if picture != nil, let loaded {
            let width = Double(loaded.pixelWidth)
            let height = Double(loaded.pixelHeight)
            let scale = limit.map { width > $0 ? $0 / width : 1 } ?? 1
            sizing.width = (width * scale).rounded()
            sizing.height = (height * scale).rounded()
            sizing.keepsAspect = true
        } else {
            sizing.width = min(Self.placeholderSize.width, limit ?? Self.placeholderSize.width).rounded()
            sizing.height = Self.placeholderSize.height
            sizing.keepsAspect = false
        }
        gtk_widget_queue_resize(widget)
    }

    isolated deinit {
        g_object_unref(UnsafeMutableRawPointer(frame))
        g_object_unref(UnsafeMutableRawPointer(widget))
    }

    private static func cast<T>(_ widget: UnsafeMutablePointer<GtkWidget>) -> UnsafeMutablePointer<T> {
        UnsafeMutableRawPointer(widget).assumingMemoryBound(to: T.self)
    }
}
