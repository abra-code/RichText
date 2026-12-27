// Preview/Linux/sushi/plugins-1/markdown-preview.js
//
// Markdown files in Sushi 51 and later, which draws with GTK 4; ../viewers has the viewer for Sushi up to 50. Sushi loads
// every module in ~/.local/share/sushi/plugins-1 and takes its Klass for its contentTypes; install.sh puts this one there,
// and the page beside it in ~/.local/share/markdown-preview. Sushi's plugins/Plugins.md describes what Renderer offers.

import Adw from 'gi://Adw';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import Gtk from 'gi://Gtk';

import {Renderer} from 'resource://org/gnome/NautilusPreviewer/plugin-api-1.js';

let WebKit;
try {
    WebKit = (await import('gi://WebKit?version=6.0')).default;
} catch {
    // Without WebKitGTK Sushi shows the source, as before.
}

// Bytes of a file that are shown: all of it is laid out before it shows.
const SIZE_LIMIT = 2 * 1024 * 1024;
// Milliseconds the loaded page has to start its scripts.
const START_LIMIT = 5000;
const SCHEME = 'markdown-preview';
const ORIGIN = `${SCHEME}://page`;
const PAGE = `${ORIGIN}/Preview/Web/preview.html`;
const FILES = GLib.build_filenamev([GLib.get_user_data_dir(), 'markdown-preview']);
const CONTENT_TYPES = {html: 'text/html', css: 'text/css', js: 'text/javascript'};
const LINK_SCHEMES = ['http', 'https', 'mailto', 'tel'];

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
    } catch (error) {
        request.finish_error(error);
    }
}

let sharedContext = null;
function webContext() {
    if (sharedContext === null) {
        sharedContext = new WebKit.WebContext();
        sharedContext.register_uri_scheme(SCHEME, serve);
        // Its modules are loaded as a web site's are.
        sharedContext.get_security_manager().register_uri_scheme_as_secure(SCHEME);
        sharedContext.get_security_manager().register_uri_scheme_as_cors_enabled(SCHEME);
    }
    return sharedContext;
}

// Awaits one of Gio's calls: `start` gets the callback, and `finish` makes the result from what that is given.
function finished(start, finish) {
    return new Promise((resolve, reject) => {
        start((source, result) => {
            try {
                resolve(finish(source, result));
            } catch (error) {
                reject(error);
            }
        });
    });
}

// The first `limit` bytes of `file`, or all of it.
async function readBytes(file, limit, cancellable) {
    const priority = GLib.PRIORITY_DEFAULT;
    const stream = await finished(
        callback => file.read_async(priority, cancellable, callback),
        (source, result) => source.read_finish(result));
    const bytes = new Uint8Array(limit);
    let count = 0;
    try {
        // One read may give fewer than it is asked for.
        while (count < limit) {
            const chunk = await finished(
                callback => stream.read_bytes_async(limit - count, priority, cancellable, callback),
                (source, result) => source.read_bytes_finish(result));
            if (chunk.get_size() === 0)
                break;
            bytes.set(chunk.toArray(), count);
            count += chunk.get_size();
        }
    } finally {
        // Now, not when the stream is collected, which may be long after in a Sushi that keeps running.
        stream.close_async(priority, null, (source, result) => {
            try {
                source.close_finish(result);
            } catch {
                // The bytes are read.
            }
        });
    }
    return bytes.subarray(0, count);
}

export const Klass = WebKit === undefined ? undefined : class MarkdownPreviewRenderer extends WebKit.WebView {
    static {
        GObject.registerClass({Implements: [Renderer]}, this);
    }

    // Handlers on other objects than the view: they would keep it, and its web process, for as long as Sushi runs.
    #connections = [];
    #keys = null;
    #startTimer = 0;
    #focusSource = 0;
    #isTyping = false;

    constructor(file, _fileInfo, constructProperties = {}) {
        super({
            web_context: webContext(),
            network_session: WebKit.NetworkSession.new_ephemeral(),
            ...constructProperties,
        });

        // Typing in the find bar: Sushi would take "q" and Space to close, the arrows to switch files, and Delete to move
        // the file to the trash.
        const contentManager = this.get_user_content_manager();
        this.#listen(contentManager, 'script-message-received::typing', (_manager, value) => {
            this.#isTyping = value.to_boolean();
        });
        contentManager.register_script_message_handler('typing', null);

        this.connect('map', () => this.#onMap());
        this.connect('decide-policy', (_view, decision, type) => this.#decide(decision, type));
        this.connect('context-menu', (_view, menu) => this.#trim(menu));
        this.connect('load-failed', (_view, _event, _uri, error) => {
            this.markFailed(error);
            return true;
        });
        // The page sets its title once its scripts have run, which is after it has loaded.
        const waiting = this.connect('notify::title', () => {
            if (this.title) {
                this.disconnect(waiting);
                this.#stopWaiting();
                this.#show(file);
            }
        });
        // Sushi shows its spinner until the viewer is ready, so a page that never starts has to say so.
        this.#startTimer = GLib.timeout_add(GLib.PRIORITY_DEFAULT, START_LIMIT, () => {
            this.#startTimer = 0;
            this.disconnect(waiting);
            this.markFailed(new GLib.Error(Gio.IOErrorEnum, Gio.IOErrorEnum.FAILED, 'The Markdown page did not start'));
            return GLib.SOURCE_REMOVE;
        });
        this.load_uri(PAGE);
    }

    // Sushi is done with the view: its window closes, shows another file, or shows an error.
    stop() {
        this.#stopWaiting();
        if (this.#focusSource)
            GLib.source_remove(this.#focusSource);
        this.#focusSource = 0;
        for (const [object, handler] of this.#connections)
            object.disconnect(handler);
        this.#connections = [];
        this.#keys?.get_widget()?.remove_controller(this.#keys);
        this.#keys = null;
        // Sushi leaves this preview on the screen until the next one is ready.
        if (!this.get_mapped())
            this.cleanup();
    }

    // Off the screen. The view itself is collected much later, and its web process takes some 200 MB until then.
    cleanup() {
        this.terminate_web_process();
    }

    get topBarStyle() {
        return Adw.ToolbarStyle.RAISED_BORDER;
    }

    #listen(object, signal, handler) {
        this.#connections.push([object, object.connect(signal, handler)]);
    }

    #stopWaiting() {
        if (this.#startTimer)
            GLib.source_remove(this.#startTimer);
        this.#startTimer = 0;
    }

    #onMap() {
        // Sushi gives the focus to a button of its title bar, where Ctrl+F and Ctrl+C would do nothing.
        this.grab_focus();
        // When the preview before had the focus, Sushi's stack then moves it on into the view, to a text view of WebKit's
        // own that takes Ctrl+C and the text typed in the find bar. The view takes it back after that.
        if (!this.#focusSource) {
            this.#focusSource = GLib.idle_add(GLib.PRIORITY_DEFAULT, () => {
                this.#focusSource = 0;
                this.grab_focus();
                return GLib.SOURCE_REMOVE;
            });
        }
        if (this.#keys)
            return;
        // Hands keys to the page before the window looks for a shortcut, while text is typed. Escape closes the find bar.
        this.#keys = new Gtk.EventControllerKey({propagation_phase: Gtk.PropagationPhase.CAPTURE});
        this.#listen(this.#keys, 'key-pressed', controller => {
            if (!this.#isTyping || !this.#containsFocus())
                return false;
            // Taken even if the page has no use for it: Delete at the end of the text is still not meant for the file.
            controller.forward(this);
            return true;
        });
        this.get_root().add_controller(this.#keys);
    }

    // The focus is on the view or on a widget inside it, such as WebKit's text view.
    #containsFocus() {
        const focus = this.get_root()?.get_focus();
        return focus === this || (focus?.is_ancestor(this) ?? false);
    }

    // The page itself loads here; a link opens in the browser, and nothing else goes anywhere.
    #decide(decision, type) {
        if (type === WebKit.PolicyDecisionType.RESPONSE)
            return false;
        const action = decision.get_navigation_action();
        const uri = action.get_request().get_uri();
        if (type === WebKit.PolicyDecisionType.NAVIGATION_ACTION && uri.startsWith(PAGE))
            return false;
        decision.ignore();
        if (action.is_user_gesture() && LINK_SCHEMES.includes(GLib.uri_parse_scheme(uri)))
            this.#openLink(uri);
        return true;
    }

    // Without a program for it the preview stays as it is.
    #openLink(uri) {
        Gtk.UriLauncher.new(uri).launch(this.get_root(), this.cancellable, (launcher, result) => {
            try {
                launcher.launch_finish(result);
            } catch (error) {
                console.warn(`Cannot open ${uri}: ${error.message}`);
            }
        });
    }

    // Copy and Copy Link only: Reload would leave the page empty, and Download Linked File would fetch from the web.
    #trim(menu) {
        const kept = [WebKit.ContextMenuAction.COPY, WebKit.ContextMenuAction.COPY_LINK_TO_CLIPBOARD];
        for (const item of menu.get_items()) {
            if (!kept.includes(item.get_stock_action()))
                menu.remove(item);
        }
        return menu.get_n_items() === 0;
    }

    async #show(file) {
        const cancellable = this.cancellable;
        try {
            // One more byte than is shown tells whether there is more.
            const bytes = await readBytes(file, SIZE_LIMIT + 1, cancellable);
            const shown = GLib.base64_encode(bytes.subarray(0, SIZE_LIMIT));
            const values = [shown, file.get_uri(), bytes.length > SIZE_LIMIT].map(value => JSON.stringify(value)).join(', ');
            await finished(
                callback => this.evaluate_javascript(`markdownPreview.show(${values})`, -1, null, null, cancellable, callback),
                (view, result) => view.evaluate_javascript_finish(result));
            this.markReady();
        } catch (error) {
            // Sushi shows it in place of the preview, except that a preview was closed meanwhile.
            this.markFailed(error);
        }
    }
};

export const contentTypes = Klass === undefined ? [] : ['text/markdown', 'text/x-markdown'];
