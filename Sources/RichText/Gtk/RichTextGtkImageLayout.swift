// Sources/RichText/Gtk/RichTextGtkImageLayout.swift
//
// The layout of an image's box in the GTK view (RichTextGtkImageSlot): its minimum and natural width are the image's
// shown width (its natural size, scaled down to its room on the line), since GtkTextView gives an anchored child its
// minimum size; the text view leaves its images out of its own minimum (RichTextGtkDecoratedTextView.measure), so an
// image never holds the window as wide as itself. Its height follows the width it is given, the picture keeping its
// shape; the placeholder keeps its height. The one child (picture or placeholder frame) fills the box.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import CRichTextGtk

/// The size an image's box shows, set by its slot (applySize) and read by its layout.
@MainActor
final class RichTextGtkImageSizing {
    var width = 0.0
    var height = 0.0
    /// A picture keeps its shape when narrower; a placeholder keeps its height.
    var keepsAspect = false

    /// The height at `width` (the shown width when unknown).
    func height(atWidth width: Double?) -> Double {
        guard keepsAspect, let width, width < self.width, self.width > 0 else {
            return height
        }
        return (height * width / self.width).rounded()
    }
}

@MainActor
enum RichTextGtkImageLayout {
    private static let sizingKey = "richtext-image-sizing"

    /// Gives `widget` this layout, reading `sizing` (kept with the widget for its life).
    static func install(on widget: UnsafeMutablePointer<GtkWidget>, _ sizing: RichTextGtkImageSizing) {
        g_object_set_data_full(UnsafeMutableRawPointer(widget).assumingMemoryBound(to: GObject.self), sizingKey,
                               Unmanaged.passRetained(sizing).toOpaque(), { data in
            if let data {
                Unmanaged<RichTextGtkImageSizing>.fromOpaque(data).release()
            }
        })
        let manager = g_object_new_with_properties(type, 0, nil, nil)!
        gtk_widget_set_layout_manager(widget, UnsafeMutableRawPointer(manager).assumingMemoryBound(to: GtkLayoutManager.self))
    }

    private static func sizing(of widget: UnsafeMutablePointer<GtkWidget>?) -> RichTextGtkImageSizing? {
        guard let widget, let data = g_object_get_data(UnsafeMutableRawPointer(widget).assumingMemoryBound(to: GObject.self),
                                                       sizingKey) else {
            return nil
        }
        return Unmanaged<RichTextGtkImageSizing>.fromOpaque(data).takeUnretainedValue()
    }

    /// The layout manager's GType, registered on first use.
    static let type: GType = {
        var info = GTypeInfo()
        info.class_size = guint16(MemoryLayout<GtkLayoutManagerClass>.size)
        info.instance_size = guint16(MemoryLayout<GtkLayoutManager>.size)
        info.class_init = { klass, _ in
            guard let klass else {
                return
            }
            let layoutClass = klass.assumingMemoryBound(to: GtkLayoutManagerClass.self)
            layoutClass.pointee.get_request_mode = { _, _ in GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH }
            layoutClass.pointee.measure = { _, widget, orientation, forSize, minimum, natural, minimumBaseline, naturalBaseline in
                // GTK measures on its main thread, the main actor's.
                nonisolated(unsafe) let widget = widget
                let size = MainActor.assumeIsolated { RichTextGtkImageLayout.measure(widget, orientation, forSize: forSize) }
                minimum?.pointee = size.minimum
                natural?.pointee = size.natural
                minimumBaseline?.pointee = -1
                naturalBaseline?.pointee = -1
            }
            layoutClass.pointee.allocate = { _, widget, width, height, _ in
                nonisolated(unsafe) let widget = widget
                MainActor.assumeIsolated { RichTextGtkImageLayout.allocate(widget, width: width, height: height) }
            }
        }
        // A name no other copy of this module in the process has taken (as RichTextGtkDecoratedTextView's).
        var name = "RichTextGtkImageLayout"
        var suffix = 1
        while g_type_from_name(name) != 0 {
            suffix += 1
            name = "RichTextGtkImageLayout\(suffix)"
        }
        return g_type_register_static(gtk_layout_manager_get_type(), name, &info, GTypeFlags(rawValue: 0))
    }()

    private static func measure(_ widget: UnsafeMutablePointer<GtkWidget>?, _ orientation: GtkOrientation,
                                forSize: Int32) -> (minimum: Int32, natural: Int32) {
        guard let sizing = sizing(of: widget) else {
            return (0, 0)
        }
        if orientation == GTK_ORIENTATION_HORIZONTAL {
            // GtkTextView gives an anchored widget its MINIMUM size, so the minimum is the shown width (never less than
            // the child's own: a placeholder's frame and label need a little). The text view leaves its images out of
            // its own minimum (RichTextGtkDecoratedTextView.measure), so this does not hold the window that wide.
            var childMinimum: Int32 = 0
            if let widget, let child = gtk_widget_get_first_child(widget) {
                gtk_widget_measure(child, GTK_ORIENTATION_HORIZONTAL, -1, &childMinimum, nil, nil, nil)
            }
            let width = max(1, childMinimum, Int32(sizing.width))
            return (width, width)
        }
        let height = Int32(max(1, sizing.height(atWidth: forSize >= 0 ? Double(forSize) : nil)))
        return (height, height)
    }

    private static func allocate(_ widget: UnsafeMutablePointer<GtkWidget>?, width: Int32, height: Int32) {
        guard let widget, let child = gtk_widget_get_first_child(widget) else {
            return
        }
        // Measured first, as GTK expects of a widget it allocates.
        var minimum: Int32 = 0
        gtk_widget_measure(child, GTK_ORIENTATION_HORIZONTAL, -1, &minimum, nil, nil, nil)
        gtk_widget_measure(child, GTK_ORIENTATION_VERTICAL, width, &minimum, nil, nil, nil)
        gtk_widget_allocate(child, width, height, -1, nil)
    }
}
