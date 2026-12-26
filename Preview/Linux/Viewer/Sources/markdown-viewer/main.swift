// Preview/Linux/Viewer/Sources/markdown-viewer/main.swift
//
// Markdown files, one window each: the document in RichText's GTK view, with its find bar. Images on this computer show;
// images on the web do not load, since opening a file should tell nobody.

import CViewerGtk
// Not Foundation: it would put 30 MB of language data into the program.
import FoundationEssentials
import Glibc
import RichText

let applicationID = "com.abracode.markdown-viewer"
let programName = "MarkdownViewer"

/// At most `count` bytes from the beginning of a file; nil, with the reason in errno, when it cannot be read.
func readFile(_ path: String, upTo count: Int) -> Data? {
    guard let file = fopen(path, "rb") else {
        return nil
    }
    var bytes = [UInt8](repeating: 0, count: count)
    let length = fread(&bytes, 1, count, file)
    let failure = ferror(file) != 0 ? errno : 0
    fclose(file)
    errno = failure
    return failure == 0 ? Data(bytes[..<length]) : nil
}

// MARK: - GTK helpers

typealias Widget = UnsafeMutablePointer<GtkWidget>

func widget(_ pointer: OpaquePointer) -> Widget {
    UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: GtkWidget.self)
}

func cast<T>(_ pointer: Widget) -> UnsafeMutablePointer<T> {
    UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: T.self)
}

/// A Swift closure as a signal handler's data, released by GLib with the handler.
final class Handler {
    let run: @MainActor () -> Void
    init(_ run: @escaping @MainActor () -> Void) {
        self.run = run
    }
}

/// Connects a signal without arguments of its own. GTK calls handlers on the main thread.
@MainActor
func connect(_ instance: UnsafeMutableRawPointer, _ signal: String, _ run: @escaping @MainActor () -> Void) {
    let trampoline: @convention(c) (gpointer?, gpointer?) -> Void = { _, data in
        guard let data else { return }
        let handler = Unmanaged<Handler>.fromOpaque(data).takeUnretainedValue()
        MainActor.assumeIsolated { handler.run() }
    }
    g_signal_connect_data(instance, signal, unsafeBitCast(trampoline, to: GCallback.self), Unmanaged.passRetained(Handler(run)).toOpaque(),
                          { data, _ in data.map { Unmanaged<Handler>.fromOpaque($0).release() } }, GConnectFlags(0))
}

/// A path with "~" for the home folder.
func shortened(_ path: String) -> String {
    let home = String(cString: g_get_home_dir())
    return path == home || path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}

// MARK: - A window

/// One window and what draws in it; `windows` keeps it until the window goes.
@MainActor
final class ViewerWindow {
    private static var windows: [ObjectIdentifier: ViewerWindow] = [:]

    let window: Widget
    private let title = gtk_label_new(nil)!
    private let subtitle = gtk_label_new(nil)!
    private let column = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0)!
    private let findButton = gtk_button_new_from_icon_name("edit-find-symbolic")!
    private var view: RichTextGtkView?
    private var find: RichTextGtkFindController?
    private var bar: RichTextGtkFindBar?

    /// Whether it shows no file yet, so the next one opened can go in it.
    var isEmpty: Bool { view == nil }

    /// The folder of the file it shows.
    private(set) var folder: URL?

    static var firstEmpty: ViewerWindow? { windows.values.first(where: \.isEmpty) }

    static func showing(_ window: UnsafeMutablePointer<GtkWindow>?) -> ViewerWindow? {
        windows.values.first { cast($0.window) == window }
    }

    init(_ application: UnsafeMutablePointer<GtkApplication>) {
        window = gtk_application_window_new(application)!
        gtk_window_set_default_size(cast(window), 760, 860)
        let header = gtk_header_bar_new()!
        let titles = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0)!
        gtk_widget_set_valign(titles, GTK_ALIGN_CENTER)
        gtk_widget_add_css_class(title, "title")
        gtk_widget_add_css_class(subtitle, "subtitle")
        for label in [title, subtitle] {
            gtk_label_set_ellipsize(OpaquePointer(label), PANGO_ELLIPSIZE_MIDDLE)
            gtk_box_append(cast(titles), label)
        }
        gtk_header_bar_set_title_widget(OpaquePointer(header), titles)
        let open = gtk_button_new_with_mnemonic("_Open")!
        gtk_widget_set_tooltip_text(open, "Open a Markdown file (Ctrl+O)")
        gtk_actionable_set_action_name(OpaquePointer(open), "app.open")
        gtk_header_bar_pack_start(OpaquePointer(header), open)
        gtk_widget_set_tooltip_text(findButton, "Find (Ctrl+F)")
        setAccessibleLabel(OpaquePointer(findButton), "Find")
        gtk_header_bar_pack_end(OpaquePointer(header), findButton)
        gtk_window_set_titlebar(cast(window), header)
        gtk_window_set_child(cast(window), column)
        let key = ObjectIdentifier(self)
        Self.windows[key] = self
        connect(UnsafeMutableRawPointer(findButton), "clicked") { [weak self] in self?.find?.present() }
        connect(UnsafeMutableRawPointer(window), "destroy") { Self.windows[key] = nil }
        showNotice("Open a Markdown file to see it here.")
        setTitle(programName, detail: nil)
    }

    func present() {
        gtk_window_present(cast(window))
    }

    private func setTitle(_ name: String, detail: String?) {
        gtk_window_set_title(cast(window), name)
        gtk_label_set_text(OpaquePointer(title), name)
        gtk_label_set_text(OpaquePointer(subtitle), detail ?? "")
        gtk_widget_set_visible(subtitle, detail == nil ? 0 : 1)
    }

    private func clear() {
        while let child = gtk_widget_get_first_child(column) {
            gtk_box_remove(cast(column), child)
        }
        view = nil
        find = nil
        bar = nil
        gtk_widget_set_sensitive(findButton, 0)
    }

    private func showNotice(_ text: String) {
        clear()
        let label = gtk_label_new(text)!
        gtk_label_set_wrap(OpaquePointer(label), 1)
        gtk_widget_set_vexpand(label, 1)
        gtk_widget_add_css_class(label, "dim-label")
        gtk_box_append(cast(column), label)
    }

    func cannotOpen(_ name: String, _ reason: String) {
        showNotice("Cannot open \(name).\n\(reason)")
        setTitle(name, detail: nil)
    }

    func show(_ url: URL) {
        // One more byte than is shown tells whether there is more.
        guard let data = readFile(url.path, upTo: MarkdownFile.sizeLimit + 1) else {
            let reason = String(cString: strerror(errno))
            cannotOpen(url.lastPathComponent, reason)
            return
        }
        let file = MarkdownFile(data: data)
        clear()
        // In init: the view starts its images as it is made, so a policy set afterwards comes too late for them.
        let view = RichTextGtkView(document: file.document(at: url), remoteImages: .never, localImages: { _ in .automatic })
        let find = RichTextGtkFindController()
        find.bind(view: view)
        let bar = RichTextGtkFindBar(find)
        // The text view scrolls itself, so it is the scrolled window's own child. The side margins are the widget's,
        // since the document sets the text view's own.
        let text = widget(view.widget)
        gtk_widget_set_margin_start(text, 20)
        gtk_widget_set_margin_end(text, 20)
        gtk_text_view_set_top_margin(cast(text), 16)
        gtk_text_view_set_bottom_margin(cast(text), 16)
        let scrolled = gtk_scrolled_window_new()!
        gtk_widget_add_css_class(scrolled, "view")
        gtk_scrolled_window_set_child(OpaquePointer(scrolled), text)
        gtk_widget_set_vexpand(scrolled, 1)
        gtk_box_append(cast(column), widget(bar.widget))
        gtk_box_append(cast(column), scrolled)
        if file.isCut {
            let note = gtk_label_new("This file is large. Only its beginning is shown.")!
            gtk_widget_set_margin_top(note, 8)
            gtk_widget_set_margin_bottom(note, 8)
            gtk_box_append(cast(column), note)
        }
        // On the window, so they work wherever the focus is. A window shows one document, so this happens once.
        bar.installShortcuts(on: OpaquePointer(window))
        gtk_widget_set_sensitive(findButton, 1)
        gtk_widget_grab_focus(text)
        folder = url.deletingLastPathComponent()
        self.view = view
        self.find = find
        self.bar = bar
        setTitle(url.lastPathComponent, detail: shortened(url.deletingLastPathComponent().path))
    }
}

/// gtk_accessible_update_property takes C varargs, which Swift cannot call.
func setAccessibleLabel(_ accessible: OpaquePointer, _ label: String) {
    var property = GTK_ACCESSIBLE_PROPERTY_LABEL
    var value = GValue()
    gtk_accessible_property_init_value(property, &value)
    g_value_set_string(&value, label)
    gtk_accessible_update_property_value(accessible, 1, &property, &value)
    g_value_unset(&value)
}

// MARK: - The application

nonisolated(unsafe) let application = gtk_application_new(applicationID, G_APPLICATION_HANDLES_OPEN)!

/// Opens a GFile (transfer none). One with no path here (an sftp: or http: location without a FUSE mount) gets a
/// window that says so, rather than nothing at all.
@MainActor
func open(_ file: OpaquePointer) {
    let window = ViewerWindow.firstEmpty ?? ViewerWindow(application)
    if let path = g_file_get_path(file) {
        let url = URL(fileURLWithPath: String(cString: path))
        g_free(path)
        window.show(url)
    } else {
        let name = g_file_get_parse_name(file).map { name in
            defer { g_free(name) }
            return String(cString: name)
        } ?? "the file"
        window.cannotOpen(name, "Only files on this computer can be opened.")
    }
    window.present()
}

/// Asks for a file, over the active window.
@MainActor
func chooseFile() {
    let dialog = gtk_file_dialog_new()!
    let filter = gtk_file_filter_new()!
    gtk_file_filter_set_name(filter, "Markdown")
    gtk_file_filter_add_mime_type(filter, "text/markdown")
    for ending in ["md", "markdown"] {
        gtk_file_filter_add_suffix(filter, ending)
    }
    gtk_file_dialog_set_default_filter(dialog, filter)
    g_object_unref(UnsafeMutableRawPointer(filter))
    let window = gtk_application_get_active_window(application)
    if let folder = ViewerWindow.showing(window)?.folder {
        let place = g_file_new_for_path(folder.path)!
        gtk_file_dialog_set_initial_folder(dialog, place)
        g_object_unref(UnsafeMutableRawPointer(place))
    }
    gtk_file_dialog_open(dialog, window, nil, { dialog, result, _ in
        var error: UnsafeMutablePointer<GError>?
        guard let dialog, let file = gtk_file_dialog_open_finish(OpaquePointer(dialog), result, &error) else {
            // Closing the dialog without a file is an error too, and nothing to report.
            if let error, g_error_matches(error, gtk_dialog_error_quark(), Int32(GTK_DIALOG_ERROR_DISMISSED.rawValue)) == 0 {
                let message = "markdown-viewer: no file dialog: \(String(cString: error.pointee.message))\n"
                write(STDERR_FILENO, message, message.utf8.count)
            }
            g_clear_error(&error)
            return
        }
        defer { g_object_unref(UnsafeMutableRawPointer(file)) }
        MainActor.assumeIsolated { open(file) }
    }, nil)
    g_object_unref(UnsafeMutableRawPointer(dialog))
}

/// The desktop's light or dark mode: GTK without libadwaita does not follow it by itself.
@MainActor
func followDesktopColors() {
    let name = "org.gnome.desktop.interface"
    guard let schema = g_settings_schema_source_lookup(g_settings_schema_source_get_default(), name, 1) else { return }
    let hasKey = g_settings_schema_has_key(schema, "color-scheme") != 0
    g_settings_schema_unref(schema)
    guard hasKey, let settings = g_settings_new(name), let gtk = gtk_settings_get_default() else { return }
    let apply: @MainActor () -> Void = {
        let scheme = g_settings_get_string(settings, "color-scheme")
        var value = GValue()
        g_value_init(&value, GType(5 << 2))  // G_TYPE_BOOLEAN, a macro Swift does not see.
        g_value_set_boolean(&value, scheme.map { String(cString: $0) == "prefer-dark" } == true ? 1 : 0)
        g_free(scheme)
        g_object_set_property(UnsafeMutableRawPointer(gtk).assumingMemoryBound(to: GObject.self), "gtk-application-prefer-dark-theme", &value)
        g_value_unset(&value)
    }
    apply()
    // `settings` lives as long as the program.
    let changed: @convention(c) (gpointer?, UnsafePointer<CChar>?, gpointer?) -> Void = { _, _, data in
        guard let data else { return }
        let handler = Unmanaged<Handler>.fromOpaque(data).takeUnretainedValue()
        MainActor.assumeIsolated { handler.run() }
    }
    g_signal_connect_data(UnsafeMutableRawPointer(settings), "changed::color-scheme", unsafeBitCast(changed, to: GCallback.self),
                          Unmanaged.passRetained(Handler(apply)).toOpaque(), nil, GConnectFlags(0))
}

let object = UnsafeMutableRawPointer(application)
g_set_application_name(programName)
connect(object, "startup") {
    followDesktopColors()
    let action = g_simple_action_new("open", nil)!
    // (action, parameter, data), not the shape `connect` takes.
    let activated: @convention(c) (gpointer?, gpointer?, gpointer?) -> Void = { _, _, _ in MainActor.assumeIsolated { chooseFile() } }
    g_signal_connect_data(UnsafeMutableRawPointer(action), "activate", unsafeBitCast(activated, to: GCallback.self), nil, nil, GConnectFlags(0))
    g_action_map_add_action(OpaquePointer(object), action)
    for (name, key) in [("app.open", "<Control>o"), ("window.close", "<Control>w")] {
        key.withCString { key in
            var keys: [UnsafePointer<CChar>?] = [key, nil]
            gtk_application_set_accels_for_action(application, name, &keys)
        }
    }
}
connect(object, "activate") {
    (ViewerWindow.firstEmpty ?? ViewerWindow(application)).present()
}
typealias OpenHandler = @convention(c) (gpointer?, UnsafeMutablePointer<OpaquePointer?>?, gint, UnsafePointer<CChar>?, gpointer?) -> Void
let openFiles: OpenHandler = { _, files, count, _, _ in
    guard let files else { return }
    MainActor.assumeIsolated {
        for index in 0..<Int(count) {
            if let file = files[index] {
                open(file)
            }
        }
    }
}
g_signal_connect_data(object, "open", unsafeBitCast(openFiles, to: GCallback.self), nil, nil, GConnectFlags(0))
let status = g_application_run(object.assumingMemoryBound(to: GApplication.self), CommandLine.argc, CommandLine.unsafeArgv)
exit(status)
