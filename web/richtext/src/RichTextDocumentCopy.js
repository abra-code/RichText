// A copy of the whole rendered document (after Command-A, say) puts the serializer HTML on the clipboard: inline
// styles, so a table keeps its borders and code its background in Notes, Mail, Pages or Word, where the browser's
// own copy carries the page classes that a paste target drops. The plain text stays what the browser gives, the text
// the reader sees. A copy of part of the document is the browser's own, as on Apple, where only a whole document maps
// back to the model.
//
// The copy event writes the clipboard synchronously, so this needs no clipboard permission and works in every
// browser.

import { htmlDocument } from "./serialization/RichTextHTMLSerializer.js";
import { RichTextInline, RichTextBlock } from "./model/RichTextModel.js";

// The text of a range with every white space removed: a range holds the DOM text, whatever the CSS shows, so the two
// sides compare alike however the blocks break.
function compactText(text) {
    return String(text ?? "").replace(/\s+/g, "");
}

/** True when `range` holds all the text of `node` (by text alone: the copy handler checks that it stays in the container). */
export function rangeSelectsWholeNode(range, node) {
    if (!range || !node) return false;
    const whole = node.ownerDocument?.createRange?.();
    if (!whole) return false;
    whole.selectNodeContents(node);
    const nodeText = compactText(whole.toString());
    return nodeText.length > 0 && compactText(range.toString()) === nodeText;
}

// True for a field, whose copy is its own text.
function isEditable(node) {
    if (!node || node.nodeType !== 1) return false;
    if (node.isContentEditable) return true;
    const tag = String(node.tagName ?? "").toUpperCase();
    return tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT";
}

// The blocks with every image `keepImage` refuses turned into its alt text.
function withImagesKept(blocks, keepImage) {
    const inlines = (nodes) => nodes.map((n) => {
        switch (n.kind) {
            case "Image": return keepImage(n.url) ? n : RichTextInline.Text(n.alt);
            case "Emphasis": return RichTextInline.Emphasis(inlines(n.children));
            case "Strong": return RichTextInline.Strong(inlines(n.children));
            case "Strikethrough": return RichTextInline.Strikethrough(inlines(n.children));
            case "Link": return RichTextInline.Link(inlines(n.text), n.url);
            default: return n;
        }
    });
    const block = (b) => {
        switch (b.kind) {
            case "Heading": return RichTextBlock.Heading(b.level, inlines(b.inlines));
            case "Paragraph": return RichTextBlock.Paragraph(inlines(b.inlines));
            case "BlockQuote": return RichTextBlock.BlockQuote(b.blocks.map(block));
            case "ListBlock": return RichTextBlock.ListBlock(b.ordered, b.start, b.tight, b.items.map((item) => item.map(block)));
            case "Table": return RichTextBlock.Table(b.headers.map(inlines), b.alignments, b.rows.map((row) => row.map(inlines)));
            default: return b;
        }
    };
    return blocks.map(block);
}

/**
 * Gives `container` the whole-document copy. `options.blocks()` returns the blocks drawn now (image URLs as drawn,
 * resolved against the base). `options.target()` names the drawn document node (default: the `.rt-document` in the
 * container). `options.keepImage(url)` says whether an image goes into the HTML as an image; one it refuses becomes
 * its alt text, so a view that holds remote images does not have them fetched by the paste target (default: all
 * kept). `options.images` resolves loaded image bytes, as for the serializer. Returns a function that removes it.
 */
export function attachDocumentCopy(container, options = {}) {
    const target = () => {
        const given = typeof options.target === "function" ? options.target() : null;
        if (given && given.isConnected !== false) return given;
        return container.querySelector?.(".rt-document") ?? null;
    };
    const onCopy = (event) => {
        if (event.defaultPrevented || !event.clipboardData) return;
        // A copy in a field (the find bar's) is the field's text: Firefox keeps the page selection while a field has
        // the focus, so the document selected before would stand in for it.
        if (isEditable(event.target)) return;
        const selection = globalThis.getSelection?.();
        if (!selection || selection.rangeCount !== 1) return;
        const range = selection.getRangeAt(0);
        // A selection that runs on past the container holds more than the document, though not more text when what
        // follows is an image or an empty view.
        const common = range?.commonAncestorContainer;
        if (common && typeof container.contains === "function" && !container.contains(common)) return;
        const node = target();
        if (!rangeSelectsWholeNode(range, node)) return;
        const blocks = typeof options.blocks === "function" ? options.blocks() : null;
        if (!Array.isArray(blocks)) return;
        const kept = typeof options.keepImage === "function" ? withImagesKept(blocks, options.keepImage) : blocks;
        event.clipboardData.setData("text/html", htmlDocument(kept, options.images));
        event.clipboardData.setData("text/plain", selection.toString());
        event.preventDefault();
    };
    container.addEventListener("copy", onCopy);
    return () => container.removeEventListener("copy", onCopy);
}
