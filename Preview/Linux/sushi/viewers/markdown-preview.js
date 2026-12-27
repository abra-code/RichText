// Preview/Linux/sushi/viewers/markdown-preview.js
//
// Markdown files in Sushi up to 50, the Space bar preview of GNOME Files, drawn by RichText for the web (Preview/Web);
// ../plugins-1 has the viewer for Sushi 51 and later. Sushi loads every script in ~/.local/share/sushi/viewers and takes
// its Klass for its mimeTypes; install.sh puts this one there, and the page beside it in ~/.local/share/markdown-preview.
// It is written as Sushi's own viewers were then: GTK 3 and gjs' older imports.

const {Gio, GLib, GObject, Gtk} = imports.gi;

var WebKit2;
try {
    imports.gi.versions.WebKit2 = '4.1';
    WebKit2 = imports.gi.WebKit2;
} catch (e) {
    // Without WebKitGTK Sushi shows the source, as before.
}

const Renderer = imports.ui.renderer;

// Bytes of a file that are shown: all of it is laid out before it shows.
const SIZE_LIMIT = 2 * 1024 * 1024;
// Milliseconds the loaded page has to start its scripts.
const START_LIMIT = 5000;
const SCHEME = 'markdown-preview';
const ORIGIN = `${SCHEME}://page`;
const FILES = GLib.build_filenamev([GLib.get_user_data_dir(), 'markdown-preview']);
const CONTENT_TYPES = {html: 'text/html', css: 'text/css', js: 'text/javascript'};

// Hands the page its own files, and nothing else of the disk.
function serve(request) {
    const path = GLib.canonicalize_filename(FILES + request.get_path(), null);
    const type = CONTENT_TYPES[path.split('.').pop()];
    try {
        if (!path.startsWith(`${FILES}/`) || !type)
            throw new GLib.Error(Gio.IOErrorEnum, Gio.IOErrorEnum.NOT_FOUND, `No such file: ${request.get_path()}`);
        const file = Gio.File.new_for_path(path);
        const size = file.query_info('standard::size', Gio.FileQueryInfoFlags.NONE, null).get_size();
        request.finish(file.read(null), size, type);
    } catch (e) {
        request.finish_error(e);
    }
}

let sharedContext = null;
function webContext() {
    if (sharedContext === null) {
        sharedContext = WebKit2.WebContext.new_ephemeral();
        sharedContext.set_sandbox_enabled(true);
        sharedContext.register_uri_scheme(SCHEME, serve);
        // Its modules are loaded as a web site's are.
        sharedContext.get_security_manager().register_uri_scheme_as_secure(SCHEME);
        sharedContext.get_security_manager().register_uri_scheme_as_cors_enabled(SCHEME);
    }
    return sharedContext;
}

var Klass = WebKit2 === undefined ? undefined : GObject.registerClass({
    Implements: [Renderer.Renderer],
    Properties: {
        fullscreen: GObject.ParamSpec.boolean('fullscreen', '', '', GObject.ParamFlags.READABLE, false),
        ready: GObject.ParamSpec.boolean('ready', '', '', GObject.ParamFlags.READABLE, false),
    },
}, class MarkdownPreviewRenderer extends WebKit2.WebView {
    get ready() {
        return !!this._ready;
    }

    get fullscreen() {
        return !!this._fullscreen;
    }

    _init(file) {
        super._init({web_context: webContext()});
        this._cancellable = new Gio.Cancellable();
        this.connect('destroy', () => {
            this._cancellable.cancel();
            this._stopWaiting();
            this._followKeys(null);
        });
        // Typing in the find bar: Sushi's window would take "q", "f", Space and the arrows as its shortcuts.
        const contentManager = this.get_user_content_manager();
        contentManager.connect('script-message-received::typing', (manager, message) => {
            this._isTyping = message.get_js_value().to_boolean();
        });
        contentManager.register_script_message_handler('typing');
        // Sushi gives the focus to its Open button, where Ctrl+F and Ctrl+C would do nothing.
        this.connect('map', () => this.grab_focus());
        this.connect('hierarchy-changed', () => {
            const window = this.get_toplevel();
            this._followKeys(window instanceof Gtk.Window ? window : null);
        });
        this.connect('decide-policy', (view, decision, type) => this._decide(decision, type));
        // Copy and Copy Link only: Reload would leave the page empty, and Download Linked File would fetch from the web.
        this.connect('context-menu', (view, menu) => {
            const kept = [WebKit2.ContextMenuAction.COPY, WebKit2.ContextMenuAction.COPY_LINK_TO_CLIPBOARD];
            for (const item of menu.get_items()) {
                if (!kept.includes(item.get_stock_action()))
                    menu.remove(item);
            }
            return menu.get_n_items() === 0;
        });
        this.connect('load-failed', (view, event, uri, error) => {
            this.emit('error', error);
            return true;
        });
        // The page sets its title once its scripts have run, which is after it has loaded.
        const waiting = this.connect('notify::title', () => {
            if (this.title) {
                this.disconnect(waiting);
                this._stopWaiting();
                this._read(file);
            }
        });
        // Sushi shows its window when the viewer is ready, so a page that never starts has to say so.
        this._startTimer = GLib.timeout_add(GLib.PRIORITY_DEFAULT, START_LIMIT, () => {
            this._startTimer = 0;
            this.disconnect(waiting);
            this.emit('error', new GLib.Error(Gio.IOErrorEnum, Gio.IOErrorEnum.FAILED, 'The Markdown page did not start'));
            return GLib.SOURCE_REMOVE;
        });
        this.load_uri(`${ORIGIN}/Preview/Web/preview.html`);
    }

    _stopWaiting() {
        if (this._startTimer)
            GLib.source_remove(this._startTimer);
        this._startTimer = 0;
    }

    // Hands keys to the page before `window` looks for a shortcut, while text is typed. Escape closes the find bar.
    _followKeys(window) {
        if (this._keyWindow)
            this._keyWindow.disconnect(this._keyHandler);
        this._keyWindow = window;
        if (window) {
            this._keyHandler = window.connect('key-press-event', (sender, event) => {
                if (!this._isTyping || !this.has_focus)
                    return false;
                // Not window.propagate_key_event: gjs has no way to make its Gdk.EventKey of this Gdk.Event.
                this.event(event);
                return true;
            });
        }
    }

    // The page itself loads here; a link opens in the browser, and nothing else goes anywhere.
    _decide(decision, type) {
        if (type === WebKit2.PolicyDecisionType.RESPONSE)
            return false;
        const action = decision.get_navigation_action();
        const uri = action.get_request().get_uri();
        if (type === WebKit2.PolicyDecisionType.NAVIGATION_ACTION && uri.startsWith(`${ORIGIN}/Preview/Web/preview.html`))
            return false;
        decision.ignore();
        if (action.is_user_gesture() && ['http', 'https', 'mailto', 'tel'].includes(GLib.uri_parse_scheme(uri)))
            this._openLink(uri);
        return true;
    }

    // Without a program for it the preview stays as it is.
    _openLink(uri) {
        try {
            Gtk.show_uri_on_window(this.get_toplevel(), uri, Gtk.get_current_event_time());
        } catch (e) {
            logError(e, `Cannot open ${uri}`);
        }
    }

    _read(file) {
        file.read_async(GLib.PRIORITY_DEFAULT, this._cancellable, (source, opened) => {
            this._reporting(() => {
                // One more byte than is shown tells whether there is more.
                this._readAll(source.read_finish(opened), [], SIZE_LIMIT + 1, bytes => this._show(file, bytes));
            });
        });
    }

    // Reads on until `room` bytes or the end: one read may give fewer.
    _readAll(stream, chunks, room, done) {
        stream.read_bytes_async(room, GLib.PRIORITY_DEFAULT, this._cancellable, (source, result) => {
            this._reporting(() => {
                const chunk = source.read_bytes_finish(result);
                if (chunk.get_size() > 0)
                    chunks.push(chunk.toArray());
                if (chunk.get_size() > 0 && chunk.get_size() < room) {
                    this._readAll(stream, chunks, room - chunk.get_size(), done);
                    return;
                }
                // Closed now, not when the stream is collected, which may be long after in a Sushi that keeps running.
                stream.close_async(GLib.PRIORITY_DEFAULT, null, (closed, closing) => {
                    try {
                        closed.close_finish(closing);
                    } catch (e) {
                        // The bytes are read.
                    }
                });
                const all = new Uint8Array(chunks.reduce((sum, part) => sum + part.length, 0));
                chunks.reduce((offset, part) => {
                    all.set(part, offset);
                    return offset + part.length;
                }, 0);
                done(all);
            });
        });
    }

    _show(file, bytes) {
        const shown = GLib.base64_encode(bytes.subarray(0, SIZE_LIMIT));
        const values = [shown, file.get_uri(), bytes.length > SIZE_LIMIT].map(value => JSON.stringify(value)).join(', ');
        this.evaluate_javascript(`markdownPreview.show(${values})`, -1, null, null, this._cancellable, (view, result) => {
            this._reporting(() => {
                this.evaluate_javascript_finish(result);
                this.isReady();
            });
        });
    }

    // Sushi shows an error in place of the preview; a preview that was closed meanwhile has none.
    _reporting(work) {
        try {
            work();
        } catch (e) {
            if (!(e instanceof GLib.Error))
                throw e;
            if (!e.matches(Gio.IOErrorEnum, Gio.IOErrorEnum.CANCELLED))
                this.emit('error', e);
        }
    }

    // A drag selects text; it does not move the window.
    get moveOnClick() {
        return false;
    }
});

var mimeTypes = Klass === undefined ? [] : ['text/markdown', 'text/x-markdown'];
