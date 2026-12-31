# richtext-markdown (web)

A plain JavaScript (ES modules) port of the RichText Markdown parser and an HTML renderer for its documents. It
runs in a browser and in Node, and uses only the JavaScript standard library.

- `src/markdown`, `src/model`, `src/RichTextHelpers.js`: the block and inline parser, the autolinker and the
  document model. A port of the Kotlin parser under android/richtext and of the normative Swift parser under
  Sources/RichText, kept in step with them: same names, same structure, same output.
- `src/rendering/RichTextDOMRenderer.js`: `renderDocument(blocks, options)` draws a parsed document as semantic
  HTML (headings, paragraphs, lists, quotes, code, a real table) in a `div.rt-document`. It builds nodes with
  `createElement` and text nodes only, never from HTML strings. The host decides what a link and an image
  become (`makeLink`, `makeImage`); by default an allowed link is an `<a href>` and an image is a placeholder
  showing its alt text, so nothing loads unless the host loads it.
- `src/RichTextURLPolicy.js`: the link and image allow-lists of Sources/RichText/RichTextURLPolicy.swift. Links
  are http, https, mailto and tel; images http, https, data and file; only absolute URLs pass.
- `src/model/RichTextDocumentBaseURL.js`: `resolvingImageURLs(blocks, base)` resolves relative image paths against
  the URL of the document itself (a file, a folder or a web page), giving the strings Swift gives where the browser allows (the file lists the differences).
  `src/rendering/RichTextImagePlaceholder.js`: what a placeholder says for an image that is loading, failed, or held
  by the remote image setting ("Click to load from charts.example"). Ports of the Swift and Kotlin sources.
  `src/rendering/RichTextImages.js`: `createImageMaker({ remoteImages })`, a `makeImage` for `renderDocument` that
  shows images at their natural size, scaled down only to the column (320 in a table cell), holds remote images
  under "onClick" (a button naming the host) or "never", and shows the placeholders while an image loads or after it
  fails. `localImages(address)` in its options says the same of each `file:` image, which loads at once without it.
  `remoteImageRule(address)` answers for single remote images in the place of `remoteImages`, and leaves one to it by
  returning nothing.
  Every image is fetched with no referrer.
- `src/rendering/RichTextSyntaxTokenizer.js`: the syntax colors of fenced code blocks (keywords, strings, numbers,
  comments) by the language of the block, a port of `RichTextSyntaxTokenizer.swift`. The renderer colors every code
  block with a language unless `syntaxHighlighting: false` is passed; a block with no language stays plain.
- `src/search/RichTextSearch.js`: the find engine (`ranges`, `matches` with snippets, `isValidQuery`): case and
  diacritic folding, whole words, a limit, and regular expressions with the Unicode `\d`, `\w` and `\b` of ICU.
  `src/search/RichTextPlainText.js`: a document as the plain text a reader sees, for indexing. Ports of the Kotlin
  `RichTextSearch.kt`.
- `src/find/RichTextFindController.js`: the state behind a find bar over one document (query, options, matches, the
  current match, "3 of 12"), a port of the Kotlin `RichTextFindController.kt`. `src/find/RichTextFindHighlighter.js`
  binds it to a rendered document: it searches the text of the drawn blocks, paints the matches with the CSS Custom
  Highlight API (no change to the DOM) and scrolls the current match into view (below a header pinned to the top of the
  scroller, such as a sticky find bar, when its `obscuredTop` option gives that height).
  `src/find/RichTextFindBar.js`: the find bar (the field, the count, previous and next, an options menu, Close), a
  port of `RichTextFindBar.swift`, and `attachFindKeys`, which gives a container Command-F, Command-G, Shift-Command-G
  and Escape (Control off a Mac) only while the focus is inside it. demo.html shows them.
- `src/serialization/RichTextHTMLSerializer.js`, `RichTextMarkdownSerializer.js`: a document as HTML with inline
  styles (a real table, loaded images embedded as data: URIs) and as Markdown, ports of the Kotlin serializers that
  give the same bytes. `RichTextClipboard.js`: `write(blocks)` puts both on the clipboard, the HTML as the rich form
  and the Markdown as the plain text, the hook for a "Copy as rich text" command (call it from a click or a key press).
- `src/RichTextSelectAll.js`: `attachSelectAllKey`, Command-A (Control-A off a Mac) inside a rendered document
  selects the document alone, not the page, while the focus is inside it. `src/RichTextDocumentCopy.js`:
  `attachDocumentCopy`, a copy of the whole document puts the serializer HTML on the clipboard (with the browser
  plain text), so a table keeps its borders in a paste target; a copy of part of it stays the browser's own.
- `src/richtext.css`: the look, with the metrics of the Apple renderer. The colors and the main lengths are a `--rt-*`
  variable a page can set (see the top of the file); the defaults follow light and dark mode and the size class: regular
  as on the Mac, compact as on an iPhone (its colors, heading sizes and line heights, and tables sized to their content).
  The size class follows the screen. The class `rt-size-compact` or `rt-size-regular` on the document or an element
  around it chooses one, whatever the screen is. A find bar outside the document follows its own ancestors, so the
  class goes on an element around both. The body font is the page's own (17px on an iPhone, 13px on a Mac).

```js
import { parseMarkdown } from "./src/markdown/RichTextMarkdownParser.js";
import { renderDocument } from "./src/rendering/RichTextDOMRenderer.js";
container.replaceChildren(renderDocument(parseMarkdown(text)));
```

`demo.html` shows a text box beside its rendering. To load the shared fixtures in it, serve the repository over
HTTP (for example `python3 -m http.server` from its root) and open `/web/richtext/demo.html`, or
`/web/richtext/demo.html?fixture=mixed-flagship`.

Run the tests with `cd web/richtext && node --test`: the parse trees of every Fixtures/markdown/*.md against
Fixtures/expected/*.json, the rendered structure against Fixtures/expected/*.html, the URL policy, the search engine (the cases of RichTextSearchTest.kt), the find controller and highlighter (the cases of RichTextFindControllerTest.kt), the find bar and keys, the image base URL and placeholder labels, the image element, the syntax tokenizer (the cases of RichTextSyntaxHighlighterTest.kt), the HTML serializer against Fixtures/expected/*.html byte for byte and the cases of RichTextSerializerTest.kt, the clipboard forms, the select-all key, and the whole-document copy.
