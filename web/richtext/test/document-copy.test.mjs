// Tests for attachDocumentCopy (src/RichTextDocumentCopy.js): a copy of the whole rendered document puts the
// serializer HTML on the clipboard with the browser's plain text; a copy of part of it stays the browser's own.

import assert from "node:assert/strict";
import { test } from "node:test";
import { parseMarkdown } from "../src/markdown/RichTextMarkdownParser.js";
import { attachDocumentCopy, rangeSelectsWholeNode } from "../src/RichTextDocumentCopy.js";
import { htmlDocument } from "../src/serialization/RichTextHTMLSerializer.js";

// A drawn document whose DOM text is `text`, as a Range over its contents reads it.
function fakeNode(text) {
    return {
        isConnected: true,
        ownerDocument: { createRange: () => ({ selectNodeContents() {}, toString: () => text }) },
    };
}

function setup(nodeText, selectedText, options = {}) {
    const node = fakeNode(nodeText);
    const listeners = [];
    const container = { addEventListener: (type, l) => listeners.push([type, l]), removeEventListener: (type, l) => {
        const i = listeners.findIndex(([t, x]) => t === type && x === l);
        if (i >= 0) listeners.splice(i, 1);
    }, querySelector: () => node, contains: (n) => n !== "outside" };
    const saved = globalThis.getSelection;
    globalThis.getSelection = () => ({ rangeCount: 1, getRangeAt: () => ({ toString: () => selectedText, commonAncestorContainer: options.common ?? node }), toString: () => selectedText });
    const detach = attachDocumentCopy(container, options);
    const copy = (target = null) => {
        const data = {};
        const event = { target, defaultPrevented: false, preventDefault() { this.defaultPrevented = true; }, clipboardData: { setData: (t, v) => { data[t] = v; } } };
        for (const [type, l] of [...listeners]) if (type === "copy") l(event);
        return { event, data };
    };
    return { copy, detach, restore: () => { globalThis.getSelection = saved; } };
}

const blocks = parseMarkdown("# Title\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\n![cat](https://x.test/cat.png) ![dot](data:image/png;base64,AA==)");

test("a range selects the whole node when it holds all its text, however the white space differs", () => {
    const node = fakeNode("Title\nA B\n1 2");
    assert.equal(rangeSelectsWholeNode({ toString: () => "Title A\tB 1 2 " }, node), true);
    assert.equal(rangeSelectsWholeNode({ toString: () => "Title A B 1" }, node), false, "part of it");
    assert.equal(rangeSelectsWholeNode({ toString: () => "Menu Title A B 1 2" }, node), false, "more than it");
    assert.equal(rangeSelectsWholeNode({ toString: () => "" }, fakeNode(" ")), false, "an empty document");
    assert.equal(rangeSelectsWholeNode(null, node), false);
});

test("copying the whole document writes the serializer HTML and the browser plain text", () => {
    const s = setup("Title A B 1 2", "Title\nA\tB\n1\t2", { blocks: () => blocks });
    try {
        const { event, data } = s.copy();
        assert.equal(event.defaultPrevented, true);
        assert.equal(data["text/html"], htmlDocument(blocks));
        assert.equal(data["text/plain"], "Title\nA\tB\n1\t2");
        s.detach();
        assert.equal(s.copy().event.defaultPrevented, false, "removed");
    } finally {
        s.restore();
    }
});

test("copying part of the document is the browser's own", () => {
    const s = setup("Title A B 1 2", "Title", { blocks: () => blocks });
    try {
        const { event, data } = s.copy();
        assert.equal(event.defaultPrevented, false);
        assert.deepEqual(data, {});
    } finally {
        s.restore();
    }
});

test("an image keepImage refuses goes into the HTML as its alt text", () => {
    const s = setup("x", "x", { blocks: () => blocks, keepImage: (url) => !url.startsWith("https:") });
    try {
        const html = s.copy().data["text/html"];
        assert.ok(!html.includes("https://x.test/cat.png"), html);
        assert.ok(html.includes("cat"));
        assert.ok(html.includes("<img src=\"data:image/png;base64,AA==\""), "a data: image is kept");
        assert.ok(html.includes("<table"), "the rest is unchanged");
    } finally {
        s.restore();
    }
});

test("a copy in a field, or of a selection that runs on past the container, is the browser's own", () => {
    const field = setup("Title A B 1 2", "Title A B 1 2", { blocks: () => blocks });
    try {
        assert.equal(field.copy({ nodeType: 1, tagName: "INPUT" }).event.defaultPrevented, false, "the find bar field");
        assert.equal(field.copy({ nodeType: 1, tagName: "DIV" }).event.defaultPrevented, true, "the document");
    } finally {
        field.restore();
    }
    const past = setup("Title A B 1 2", "Title A B 1 2", { blocks: () => blocks, common: "outside" });
    try {
        assert.equal(past.copy().event.defaultPrevented, false, "an image after the view has no text");
    } finally {
        past.restore();
    }
});
