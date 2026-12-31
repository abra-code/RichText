# RichText

Cross-platform (iOS / iPadOS / macOS / visionOS, and GTK 4 on Linux; the model and find on Windows) component that renders a whole rich
document - headings, paragraphs, code blocks, block quotes, lists, GFM tables, inline styling, links -
into **one native text view**, so the entire document is **selectable and copyable as a single unit**.
Copy is **table-aware** (RTF / HTML / Markdown) so content round-trips into TextEdit / Notes / Word even
though iOS TextKit has no native table model.  

Depends on [AsyncImageCache](https://github.com/abra-code/AsyncImageCache)  


## Usage

```swift
import RichText

// From Markdown:
RichText(markdown: "# Hello\n\nA **bold** word and a `code` span.")

// From the document model (build it however you like):
let doc = RichTextDocument(blocks: [.heading(level: 1, [.text("Hi")])])
RichText(doc)

// Copy the document as rich text (RTF table + HTML + Markdown) to the pasteboard:
RichTextPasteboard.write(doc)
```

`RichText` is read-only-but-selectable and self-sizes to its content for the proposed width, so it
drops into a `ScrollView` / `VStack` / a chat transcript directly. See `Demo/` for a runnable app.

## Local images

Markdown read from a file names pictures beside it by relative paths (`![](img/diagram.png)`). Pass the document's own location and they load: `RichText(markdown: text, baseURL: fileURL)`, `RichTextGtkView(markdown: text, baseURL: fileURL)`, `RichText(markdown, baseUrl = ...)` on Android, or `RichTextDocument.resolvingImageURLs(against:)` for a document built another way. Without it, a relative path names nothing and shows as unavailable. Local `file:` images, like `data:` images, send nothing anywhere and always show, unless the host has a rule for them (see below). Against a web page's address, relative paths become remote images, which `remoteImages` governs.

## Remote images

Fetching an image is itself a disclosure: the request tells the image's host that the document was shown, from which address, and anything the URL carries. Markdown written by someone else, such as a model or an agent, can therefore use an image to send data wherever it likes the moment it renders. `RichText(...).remoteImages(_:)` decides when http and https images are fetched:
- `.automatic` (the default): as soon as the document renders.
- `.onClick`: a placeholder shows the image's alt text and host ("Click to load from example.com", "Tap" on iOS); a click on it fetches that one image. In a disabled view (`.disabled(true)`) the click does nothing.
- `.never`: the placeholder says remote images are off.

A host can answer for single remote images: `remoteImageRule(_:)` is called with the address of each and returns the case for that one, or nil to leave it to the setting. It is for the images of servers the host knows, which may load at once where the others wait for a click. An image that loads at once sends its whole address to its server as soon as the document shows, so name only servers that may learn what the writer of the Markdown put there. On Android it is the `remoteImageRule` parameter, in the web version the `remoteImageRule` option, and `RichTextGtkView` has it as a property.

`data:` images always show, and so do local `file:` images unless the host gives a rule for them: `localImages(_:)` is called with the address of each and returns one of the same three cases. Use it for Markdown whose writer should not choose which files are shown. The address is what the writer wrote, so a rule that compares paths has to resolve `..` and symbolic links first. A remote image already in the shared cache shows in every mode, since showing cached bytes sends nothing; a local one that the rule answers with `.never` does not show, whether cached or not. On Windows a file on another computer (`file://server/share/a.png`) counts as a remote image: opening it connects to that computer with the user's sign-in. A view there asks the rule for local images about it too, and the stricter answer holds. It does not show from the cache before it may load. On Android it is the `remoteImages` parameter of the `RichText` composable (`RichTextRemoteImages.AUTOMATIC`, `ON_CLICK`, `NEVER`), and `localImages` beside it; a held image's placeholder says "Tap to load from ...".

## Links

Only http, https, mailto and tel links are links (`RichTextURLPolicy`); any other is plain text. A click (tap) on one opens it through the view, so the host decides what opens:
- **Apple:** `RichText(...).openLink { url in ... }` takes the click. Without it the link opens through SwiftUI's `openURL` action, so `.environment(\.openURL, ...)` works too. In a disabled view (`.disabled(true)`) links look the same and do nothing, as in SwiftUI's Text.
- **Linux:** `RichTextGtkView.openLink`, whose default opens the link with GtkUriLauncher. An insensitive view takes no clicks.
- **Android:** the link opens through `LocalUriHandler`. `RichText(..., linksEnabled = false)`, for a disabled view, keeps the links' look and makes them no links.

## Find and highlight

Three layers, each usable without the one above it:

1. **Engine** (`RichTextSearch`, `RichTextPlainText`): pure functions. `RichTextSearch.matches(in:query:options:)` finds every hit in a string, an attributed string, or a document (rendered with the theme the view uses, so the ranges are the view's ranges), returning UTF-16 ranges in the rendered text plus a one-line snippet. `RichTextDocument.renderedText` is the text those ranges are in (for the default engine; TextKit 2 on macOS lays out a table's text differently), for a host that keeps it for many searches. Options: case, diacritics, whole word, and regular expression (`regularExpression: true` reads the query as a pattern - ICU on Apple, `java.util.regex` on Android, the common ECMAScript subset behaves the same on both; `^` / `$` match at line boundaries, zero-length matches are skipped, and case / diacritic / whole-word options still apply; `RichTextSearch.isValidQuery` says whether a pattern compiles, and the bars show "Invalid expression" when it does not). `RichTextPlainText.text(for:)` is the document as the text a reader sees (alt text for images, table rows as comma-separated cells), for indexers that search many documents without rendering any.
2. **Highlights** (`RichText.findHighlights(_:)`): paints ranges behind the text and a distinct color on the current one. Draw-only on both engines (TextKit 1 paints in the layout manager's `drawBackground`, TextKit 2 uses rendering attributes), so a query change never re-lays-out the document. The current match's frame is published through `RichTextCurrentMatchAnchorKey` so an embedding scroller can bring it into view; or `.scrollsToCurrentMatch()` scrolls each new current match into view in the enclosing scroller (a SwiftUI ScrollView, or any NSScrollView or UIScrollView), once per match.
3. **Find bar** (`RichTextFindController`, `RichTextFindBar`): the standalone UI over one document. `RichText(doc).find(controller)` binds and paints; `.richTextFindBar(controller)` on the container shows the bar and installs Cmd-F, Cmd-G, Shift-Cmd-G and Escape, which act only while the keyboard focus is in the document or in the bar (`controller.findKeysActive`), so they never take those keys from the rest of the window.

A chat transcript takes layers 1 and 2 only: it runs the engine over every message, keeps one cross-message cursor of its own, and hands each message just its ranges.

The Android port has the same three layers (`RichTextSearch` / `RichTextPlainText`, `RichText(highlights = ..., onCurrentMatchBounds = ...)`, `RichTextFindController` / `RichTextFindBar`). Its rendered text is assembled from the per-block texts in draw order (`RichTextRenderedText`), one segment per drawn `Text`, and the bar is opened by a host affordance rather than Cmd-F.

## Linux

On Linux the same `RichText` module builds over GTK 4 (`gtk4`, through pkg-config) and FoundationEssentials, with AsyncImageCache 0.2.1 or later for images. The oldest versions supported are GNOME 48's: GTK 4.18 and GLib 2.84.

- **`RichTextGtkView`** shows a document in one read-only GtkTextView, selectable and copyable as a unit: headings, inline styles, code blocks colored by the same syntax highlighter on rounded cards, quotes with their bar, lists, rules, tab-stop tables with their grid, links that open on a click, and images loading through AsyncImageCache under `remoteImages`. Colors follow the GTK style, light and dark, whatever changes it. Pad its sides with the widget's margins (the document's indents replace the text view's left and right margins); its top and bottom margins are free to use.
- **Size:** the widget's natural width is the width the document takes unwrapped, so a window or a box gives it room, and it can be placed in a box as well as in a GtkScrolledWindow. A GtkTextView has no height for a width it is only measured for: it reports the height of its last layout, so a new width shows its height one layout later. Give a long document a scrolled window, with the text view as its direct child.
- **Find:** `RichTextSearch` on Linux has the same options, over GLib (case folding, normalization, and GRegex, which is PCRE2, for regular expressions), with ranges in Unicode scalars, the GtkTextBuffer's character offsets. `RichTextDocument.renderedText` gives the buffer's text without a view or GTK, so documents can be searched before they are drawn and off the main thread. `RichTextGtkFindController` and `RichTextGtkFindBar` (a GtkSearchBar the host places above its scrolled window, with Ctrl+F and Ctrl+G) mirror the Apple controller and bar.
- **Copy as rich text:** `RichTextGtkClipboard.write(_:)` puts HTML (loaded images embedded) and Markdown on the clipboard. There is no RTF on Linux; GTK programs take HTML.
- **Tables:** a long last cell grows to the view's width and wraps there, its wrapped lines under its column, as macOS's tables use the width; the other cells stay single lines (macOS's native tables wrap them too).

`Demo/Linux` is a small GTK program with a sample document, local and remote images, the shared Markdown fixtures, the find bar, the remote-image policy and copy as rich text: `cd Demo/Linux && swift run RichTextDemo`.

## Windows

On Windows the platform-independent layers build over FoundationEssentials with no dependency: the model, the Markdown parser, the URL policy, the HTML and Markdown serializers, the syntax tokenizer and the accessibility text. There is no renderer in the package: a WinUI view needs a WinUI host's own layer, so ActionUI's RichText add-on draws the model there.

- **Find:** `RichTextSearch` on Windows has the same options and rules as on Linux, over Windows' own ICU (`icu.dll` in System32, Windows 10 1903 and later): normalization, full case folding, and ICU's regular expressions, the engine NSRegularExpression runs on Apple platforms. Ranges are in UTF-16, as on Apple platforms, which is how a WinUI RichTextBlock counts its text positions. Without `icu.dll`, literal matching folds ASCII only and a regular expression matches nothing. `RichTextDocument.renderedText` gives the text ActionUI's element searches, without a view: an image and the spacer that places a table cell are U+FFFC, and two cells have a plain space between them. A WinUI TextHighlighter does not count those, nor the newline between two paragraphs, so a host that highlights a range leaves them out of its positions.

## How it works

- **One model, one attributed string, one text view.** `RichTextDocument` (blocks + inline runs) is
  rendered by `RichTextAttributedString` into a single `NSAttributedString`, shown in an `NSTextView`
  (macOS) / `UITextView` (iOS).
- **Draw-only decorations.** The code-block rounded rectangle, block-quote bar, thematic-break hairline,
  and the table grid are PAINTED behind the text, keyed off semantic marker attributes. They add no block
  structure to the text, so selection / copy stay clean and the same string works on both platforms.
- **Two rendering engines, selectable side by side (`RichTextEngine`).** `.textKit1` paints decorations
  with a custom `NSLayoutManager` (`RichTextLayoutManager`); `.textKit2` paints them with a custom
  `NSTextLayoutFragment` (`RichTextLayoutFragment`) hosted in a TextKit 2 text view. They render
  identically except for tables (see status). Pick one at the call site: `RichText(doc, engine: .textKit2)`.
- **Serialization is decoupled from rendering.** `RichTextRTFSerializer` writes real RTF tables
  (`\trowd` / `\cellx` / `\cell` / `\row`), `RichTextHTMLSerializer` writes `<table>`, and
  `RichTextMarkdownSerializer` writes Markdown - so copy carries a real table even on iOS, where TextKit
  cannot render one. `RichTextPasteboard` puts all representations on the pasteboard at once.


## Rendering engines (TextKit 1 vs TextKit 2)

Both engines exist so the TextKit 2 path can be developed and compared against the proven TextKit 1 path.
They share everything below rendering (model, parser, serializers) and differ only in the rendering layer:

| | `.textKit1` (default) | `.textKit2` |
|---|---|---|
| Decoration painter | `RichTextLayoutManager` (`NSLayoutManager.drawBackground`) | `RichTextLayoutFragment` (`NSTextLayoutFragment.draw(at:in:)`) |
| Host | `NSTextView` / `UITextView` on an explicit TK1 stack | `NSTextView` (TK2 container) / `UITextView(usingTextLayoutManager:)` |
| Tables | macOS native `NSTextTable` (wrapping); iOS drawn grid (single-line) | drawn grid (single-line), both platforms |
| Layout | whole document laid out | viewport-based (the modern, streaming-friendly path) |

The demo's segmented control switches between them live. TextKit 2 is the strategic direction (and the
substrate for wrapping-cell tables); TextKit 1 remains the default until Strategy T2 lands.

## Key engineering decisions

- **Two engines, one model.** Because TextKit lives only in the rendering layer and copy is decoupled,
  the TextKit 2 backend was added as a parallel path (two files + an engine switch) rather than a rewrite;
  the model, parser, serializers, and tests are untouched and shared.
- **Draw-only decorations on both engines.** The same `.rtv*` marker attributes drive a custom
  `NSLayoutManager` (TK1) or a custom `NSTextLayoutFragment` (TK2); neither adds block structure, so
  selection and exported RTF stay clean.
- **Decouple copy from render.** Tables render per engine/platform, but copy ALWAYS goes through the
  serializer, so a copied table pastes as a real table everywhere.
- **No third-party dependencies.** The Markdown parser and all serializers are written from scratch.

## Verification

- `swift test` - 10 tests (parser + serializers), all pass.
- Library builds for macOS and iOS; the `Demo/` app builds for both.
- `Demo/` runs on the iOS simulator on BOTH engines: each launches cleanly and renders headings, inline
  styles, nested / ordered lists, the quote gutter bar, the rounded code card, the table (header tint +
  drawn grid), and the thematic-break hairline; the TextKit 2 decorations are not clipped (the custom
  fragment's `renderingSurfaceBounds` is grown to contain them). The macOS demo builds and launches on
  both engines (the macOS TextKit 2 `NSTextView` path runs without crashing). Still worth a manual pass:
  one-selection sweep across the whole document and copy -> paste a real table into TextEdit / Notes, on
  each engine.

### Note: the TextKit 1 stack must outlive the function that builds it

A TextKit 1 graph is rooted at the `NSTextStorage` (storage -> strong -> layout manager -> strong ->
container); the back-pointers `container.layoutManager` and `layoutManager.textStorage` are weak. The
text view holds only the container, so if nothing else retains the storage and layout manager they are
deallocated immediately, leaving `container.layoutManager == nil`. `UITextView(frame:textContainer:)`
then asserts *"text container must already have a layout manager."* `RichText` keeps the whole stack
(`TextKitStack`) in the SwiftUI `Coordinator`, so it lives as long as the view.

## Layout

- `Sources/RichText/Model/` - `RichTextDocument` (blocks + inline runs).
- `Sources/RichText/Markdown/` - the from-scratch Markdown parser (one input builder).
- `Sources/RichText/Rendering/` - attributes/theme, the attributed-string builder, the custom layout
  manager, and the SwiftUI `RichText`.
- `Sources/RichText/Serialization/` - RTF / HTML / Markdown writers + the pasteboard helper.
- `Tests/RichTextTests/` - parser + serializer tests.
- `Sources/RichText/Gtk/` - the Linux renderer, find, clipboard and the Linux find engine.
- `Sources/RichText/Windows/` - the Windows find engine and the text it searches.
- `Demo/` - a multiplatform demo app (xcodegen); `Demo/Linux` is the GTK demo (a SwiftPM package).
- `Preview/` - Markdown previews for Quick Look, GNOME Files and Windows Explorer, and viewer apps ([Preview/README.md](Preview/README.md)); not part of the library.
