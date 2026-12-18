// Relative image paths resolved against the location of the document (a port of Tests/RichTextTests/RichTextBaseURLTests.swift
// and android RichTextBaseUrlTest.kt), and what an image placeholder says (the placeholder cases of
// RichTextRemoteImagesTests.swift and RichTextRemoteImagesTest.kt).

import assert from "node:assert/strict";
import { test } from "node:test";

import { parseMarkdown } from "../src/markdown/RichTextMarkdownParser.js";
import { RichTextBlock, RichTextInline } from "../src/model/RichTextModel.js";
import { resolvingImageURLs } from "../src/model/RichTextDocumentBaseURL.js";
import { imagePlaceholderLabel, imageHost, RichTextImageHold } from "../src/rendering/RichTextImagePlaceholder.js";
import { isRemoteImage } from "../src/RichTextURLPolicy.js";

const file = "file:///Users/me/notes/read.md";

function resolved(markdown, base) {
    const urls = [];
    const walkInlines = (inlines) => {
        for (const inline of inlines) {
            if (inline.kind === "Image") urls.push(inline.url);
            else if (inline.kind === "Link") walkInlines(inline.text);
            else if (inline.children) walkInlines(inline.children);
        }
    };
    const walkBlocks = (blocks) => {
        for (const block of blocks) {
            if (block.kind === "Heading" || block.kind === "Paragraph") walkInlines(block.inlines);
            else if (block.kind === "BlockQuote") walkBlocks(block.blocks);
            else if (block.kind === "ListBlock") block.items.forEach(walkBlocks);
            else if (block.kind === "Table") {
                block.headers.forEach(walkInlines);
                block.rows.forEach((row) => row.forEach(walkInlines));
            }
        }
    };
    walkBlocks(resolvingImageURLs(parseMarkdown(markdown), base));
    return urls;
}

test("relative paths resolve against the file of the document", () => {
    assert.deepEqual(resolved("![a](img/a.png)", file), ["file:///Users/me/notes/img/a.png"]);
    assert.deepEqual(resolved("![a](../a.png)", file), ["file:///Users/me/a.png"]);
    assert.deepEqual(resolved("![a](/srv/a.png)", file), ["file:///srv/a.png"]);
    assert.deepEqual(resolved("![a](a.png)", file), ["file:///Users/me/notes/a.png"]);
});

test("a folder base keeps its last component", () => {
    assert.deepEqual(resolved("![a](img/a.png)", "file:///Users/me/notes/"), ["file:///Users/me/notes/img/a.png"]);
});

test("a web page base gives remote images", () => {
    const urls = resolved("![a](img/a.png)", new URL("https://example.test/docs/guide.md"));
    assert.deepEqual(urls, ["https://example.test/docs/img/a.png"]);
    assert.equal(isRemoteImage(urls[0]), true);
    assert.deepEqual(resolved("![a](//cdn.test/a.png)", "https://example.test/docs/"), ["https://cdn.test/a.png"], "a path with a host takes the scheme of the page");
});

test("absolute URLs are left alone", () => {
    const markdown = "![a](https://x.test/a.png) ![b](data:image/png;base64,AAAA) ![c](file:///tmp/c.png) ![d](javascript:alert(1))";
    assert.deepEqual(resolved(markdown, file), ["https://x.test/a.png", "data:image/png;base64,AAAA", "file:///tmp/c.png", "javascript:alert(1)"]);
});

test("images anywhere in the tree resolve", () => {
    const markdown = "# ![h](h.png)\n\n> - **![q](q.png)** [![l](l.png)](https://x.test)\n\n| ![t](t.png) |\n| --- |\n| ![r](r.png) |\n";
    assert.deepEqual(resolved(markdown, file), ["h", "q", "l", "t", "r"].map((name) => `file:///Users/me/notes/${name}.png`));
});

// The same strings as Swift URL gives: what a URL may not hold is percent-encoded, "?" still starts a query, and
// ".." stops at the root.
test("encoding, queries and the root", () => {
    assert.deepEqual(resolved("![a](<my pic.png?v=1 2#top>)", file), ["file:///Users/me/notes/my%20pic.png?v=1%202#top"]);
    assert.deepEqual(resolved("![a](caf\u00e9.png)", file), ["file:///Users/me/notes/caf%C3%A9.png"]);
    assert.deepEqual(resolved("![a](a|b%zz.png)", file), ["file:///Users/me/notes/a%7Cb%25zz.png"]);
    assert.deepEqual(resolved("![a](../../../../a.png)", file), ["file:///a.png"]);
    assert.deepEqual(resolved("![a](../../a.png)", "https://example.test/docs/guide.md"), ["https://example.test/a.png"]);
    assert.deepEqual(resolved("![a](a\\b.png)", "https://example.test/docs/"), ["https://example.test/docs/a%5Cb.png"], "a backslash is not a separator");
});

test("links, empty URLs and a base the parser refuses are left alone", () => {
    const blocks = [RichTextBlock.Paragraph([
        RichTextInline.Link([RichTextInline.Text("x")], "other.md"),
        RichTextInline.Image("e", ""),
    ])];
    assert.deepEqual(resolvingImageURLs(blocks, file), blocks);
    const relative = parseMarkdown("![a](a.png)");
    assert.equal(resolvingImageURLs(relative, "not a url"), relative);
    assert.deepEqual(resolved("![a](a.png)", "mailto:me@example.test"), ["a.png"], "a base with no path to resolve against");
});

test("held placeholders name the host", () => {
    const url = "https://charts.example/c.png";
    assert.equal(imagePlaceholderLabel("chart", url, false, RichTextImageHold.awaitingClick, "Click"), "chart\nClick to load from charts.example");
    assert.equal(imagePlaceholderLabel("chart", url, false, RichTextImageHold.off, "Click"), "chart\nNot loaded from charts.example: remote images are off");
    assert.equal(imagePlaceholderLabel("", url, false, RichTextImageHold.awaitingClick, "Tap"), "Image\nTap to load from charts.example");
    assert.equal(imagePlaceholderLabel("chart", new URL(url), false, RichTextImageHold.awaitingClick, "Tap"), "chart\nTap to load from charts.example");
});

test("the host is the one the browser would contact", () => {
    // A host outside ASCII shows in its ASCII form, so a Cyrillic look-alike cannot pass for the real domain.
    assert.equal(imageHost("https://\u0430pple.com/x.png"), "xn--pple-43d.com");
    // No user information and no port.
    assert.equal(imageHost("https://u@a_b.example:8080/x.png"), "a_b.example");
    // An escaped "/" in the host: the browser refuses the URL, so it names no host and would not load.
    assert.equal(imageHost("https://evil.example%2Fapple.com/x.png"), null);
    assert.equal(imagePlaceholderLabel("a", "not a url", false, RichTextImageHold.awaitingClick, "Tap"), "a\nTap to load from the web");
    assert.equal(imagePlaceholderLabel("a", null, false, RichTextImageHold.off, "Tap"), "a\nNot loaded from the web: remote images are off");
});

test("placeholders that are not held", () => {
    assert.equal(imagePlaceholderLabel("chart", null, true, RichTextImageHold.none, "Tap"), "chart (unavailable)");
    assert.equal(imagePlaceholderLabel("", null, true, RichTextImageHold.none, "Tap"), "image unavailable");
    assert.equal(imagePlaceholderLabel("chart", null, false, RichTextImageHold.none, "Tap"), "chart");
    assert.equal(imagePlaceholderLabel("", null, false, RichTextImageHold.none, "Tap"), "loading image...");
});

test("three slashes against a web page stay relative, as they never load on Apple", () => {
    assert.deepEqual(resolved("![a](///a.png)", "https://example.test/docs/"), ["///a.png"], "not a host named a.png");
    assert.deepEqual(resolved("![a](///a.png)", file), ["file:///a.png"], "a file base gives the root, as in Swift");
});
