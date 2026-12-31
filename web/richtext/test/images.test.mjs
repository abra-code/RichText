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

// The image element: what each image becomes under each remote image setting (RichTextRemoteImagesTests.swift).
import { createStubDocument } from "./dom-stub.mjs";
import { createImageMaker, remoteImagesMode } from "../src/rendering/RichTextImages.js";
import v8 from "node:v8";
import vm from "node:vm";
import { renderDocument } from "../src/rendering/RichTextDOMRenderer.js";
import { documentText } from "../src/find/RichTextFindHighlighter.js";

function imageFrame(url, options = {}, alt = "chart", inTableCell = false) {
    const document = createStubDocument();
    const make = options.maker ?? createImageMaker(options);
    return make({ alt, url, inTableCell, document });
}

const only = (frame) => {
    assert.equal(frame.childNodes.length, 1);
    return frame.childNodes[0];
};

test("an unknown remote image setting fails closed", () => {
    assert.equal(remoteImagesMode(undefined), "automatic");
    assert.equal(remoteImagesMode("never"), "never");
    assert.equal(remoteImagesMode("onClick"), "onClick");
    assert.equal(remoteImagesMode("sometimes"), "onClick");
    assert.equal(remoteImagesMode(""), "onClick");
});

test("an automatic remote image loads at once without a referrer, behind a loading placeholder", () => {
    let changes = 0;
    const frame = imageFrame("https://charts.example/c.png", { onChange: () => changes++ });
    assert.equal(frame.className, "rt-image");
    const box = only(frame);
    assert.equal(box.tagName, "SPAN");
    assert.equal(box.getAttribute("aria-label"), "chart");
    assert.notEqual(box.getAttribute("data-rt-find-skip"), null);
    assert.equal(changes, 0, "nothing changed until the image loads");
});

test("a loaded image replaces its placeholder, and a failed one says unavailable", () => {
    const document = createStubDocument();
    const created = [];
    const createElement = document.createElement;
    document.createElement = (tag) => {
        const element = createElement(tag);
        if (tag === "img") created.push(element);
        return element;
    };
    let changes = 0;
    const make = createImageMaker({ onChange: () => changes++ });
    const frame = make({ alt: "chart", url: "https://charts.example/c.png", inTableCell: true, document });
    assert.equal(frame.className, "rt-image rt-image-in-cell");
    assert.equal(created.length, 1);
    const img = created[0];
    assert.equal(img.getAttribute("src"), "https://charts.example/c.png");
    assert.equal(img.getAttribute("referrerpolicy"), "no-referrer");
    assert.equal(img.getAttribute("decoding"), "async");
    assert.equal(img.getAttribute("alt"), "chart");
    img.dispatch("load");
    assert.equal(only(frame), img);
    assert.equal(changes, 1);

    const failing = make({ alt: "chart", url: "https://charts.example/missing.png", inTableCell: false, document });
    created[1].dispatch("error");
    assert.equal(only(failing).getAttribute("aria-label"), "chart (unavailable)");
    assert.equal(changes, 2);
    created[1].dispatch("load");
    assert.equal(only(failing).getAttribute("aria-label"), "chart (unavailable)", "a late load after the failure is ignored");
});

test("an image the policy refuses never loads", () => {
    for (const url of ["javascript:alert(1)", "img/a.png", "", "blob:https://x.test/1"]) {
        const document = createStubDocument();
        let made = 0;
        const createElement = document.createElement;
        document.createElement = (tag) => {
            if (tag === "img") made++;
            return createElement(tag);
        };
        const frame = createImageMaker()({ alt: "a", url, inTableCell: false, document });
        assert.equal(made, 0, url);
        assert.equal(only(frame).getAttribute("aria-label"), "a (unavailable)", url);
    }
});

test("under onClick a remote image waits for a click on a button naming its host", () => {
    const document = createStubDocument();
    const created = [];
    const createElement = document.createElement;
    document.createElement = (tag) => {
        const element = createElement(tag);
        if (tag === "img") created.push(element);
        return element;
    };
    let changes = 0;
    const make = createImageMaker({ remoteImages: "onClick", onChange: () => changes++ });
    const frame = make({ alt: "chart", url: "https://charts.example/c.png", inTableCell: false, document });
    const button = only(frame);
    assert.equal(button.tagName, "BUTTON");
    assert.equal(button.getAttribute("type"), "button");
    assert.equal(button.textContent, "chartClickTap to load from charts.example");
    assert.equal(created.length, 0, "nothing is fetched before the click");

    button.setAttribute("disabled", "");
    button.dispatch("click");
    assert.equal(created.length, 0, "a disabled document does not load a held image");
    button.attributes.delete("disabled");

    button.dispatch("click");
    assert.equal(created.length, 1);
    assert.equal(changes, 1);
    // The same maker remembers the click: the document drawn again loads the image at once.
    make({ alt: "chart", url: "https://charts.example/c.png", inTableCell: false, document });
    assert.equal(created.length, 2);
    // Local images are not held.
    make({ alt: "d", url: "data:image/png;base64,AAAA", inTableCell: false, document });
    assert.equal(created.length, 3);
});

test("under never a remote image is not loaded, and its placeholder says so", () => {
    const frame = imageFrame("https://charts.example/c.png", { remoteImages: "never" });
    const box = only(frame);
    assert.equal(box.tagName, "SPAN");
    assert.equal(box.getAttribute("aria-label"), "chart, Not loaded from charts.example: remote images are off");
    assert.equal(box.className, "rt-image-placeholder rt-image-box rt-image-held");
});

test("find does not search an image placeholder", () => {
    const document = createStubDocument();
    const root = renderDocument(parseMarkdown("See ![chart](https://charts.example/c.png) here."), {
        document,
        makeImage: createImageMaker({ remoteImages: "never" }),
    });
    assert.equal(documentText(root).text, "See  here.\n");
});

test("one click releases every held copy of the same image", () => {
    const document = createStubDocument();
    const created = [];
    const createElement = document.createElement;
    document.createElement = (tag) => {
        const element = createElement(tag);
        if (tag === "img") created.push(element);
        return element;
    };
    const make = createImageMaker({ remoteImages: "onClick" });
    const first = make({ alt: "a", url: "https://charts.example/c.png", inTableCell: false, document });
    const second = make({ alt: "b", url: "https://charts.example/c.png", inTableCell: false, document });
    const other = make({ alt: "c", url: "https://charts.example/other.png", inTableCell: false, document });
    only(first).dispatch("click");
    assert.equal(created.length, 2, "both copies load");
    assert.equal(only(second).getAttribute("aria-label"), "b", "the second copy shows its loading placeholder");
    assert.equal(only(other).tagName, "BUTTON", "another image stays held");
});

test("under onClick a copy from an earlier drawing is let go with its frame", async () => {
    // A garbage collection on demand: what the maker holds of a dropped drawing is gone after one.
    v8.setFlagsFromString("--expose-gc");
    const collect = vm.runInNewContext("gc");
    const document = createStubDocument();
    const created = [];
    const createElement = document.createElement;
    document.createElement = (tag) => {
        const element = createElement(tag);
        if (tag === "img") created.push(element);
        return element;
    };
    const make = createImageMaker({ remoteImages: "onClick" });
    // A document drawn 20 times without a click, each drawing dropped, then the latest one kept.
    for (let drawing = 0; drawing < 20; drawing++) {
        make({ alt: "a", url: "https://charts.example/c.png", inTableCell: false, document });
    }
    const kept = make({ alt: "a", url: "https://charts.example/c.png", inTableCell: false, document });
    await new Promise((resolve) => setImmediate(resolve));
    collect();
    await new Promise((resolve) => setImmediate(resolve));
    only(kept).dispatch("click");
    // The stub frames are never connected, so a copy that is still held would load too.
    assert.equal(created.length, 1, "only the kept copy loads");
});

test("the rule for local images is asked for each of them", () => {
    const asked = [];
    const make = createImageMaker({
        remoteImages: "never",
        localImages: (address) => {
            asked.push(address);
            return address.endsWith("asked.png") ? "onClick" : address.endsWith("refused.png") ? "never" : "automatic";
        },
    });
    const document = createStubDocument();
    const drawn = (url) => {
        const frame = make({ alt: "a", url, inTableCell: false, document });
        return frame.childNodes[0].textContent;
    };
    assert.equal(drawn("file:///x/asked.png"), "aClickTap to load the local file");
    assert.equal(drawn("file:///x/refused.png"), "aNot loaded: a local file");
    assert.equal(drawn("file:///x/shown.png"), "a");
    assert.equal(drawn("https://charts.example/c.png"), "aNot loaded from charts.example: remote images are off");
    assert.deepEqual(asked, ["file:///x/asked.png", "file:///x/refused.png", "file:///x/shown.png"]);
});

test("the rule for remote images answers for single ones", () => {
    const asked = [];
    const make = createImageMaker({
        remoteImages: "onClick",
        remoteImageRule: (address) => {
            asked.push(address);
            return address.includes("known.example") ? "automatic" : address.includes("refused.example") ? "never" : undefined;
        },
    });
    const document = createStubDocument();
    const drawn = (url) => make({ alt: "a", url, inTableCell: false, document }).childNodes[0].textContent;
    assert.equal(drawn("https://known.example/c.png"), "a");
    assert.equal(drawn("https://refused.example/c.png"), "aNot loaded from refused.example: remote images are off");
    assert.match(drawn("https://other.example/c.png"), /load from other\.example/);
    assert.equal(drawn("file:///x/a.png"), "a");
    assert.equal(asked.length, 3, "only a remote image is asked about");
});

test("a rule for remote images that fails cannot loosen the setting", () => {
    for (const remoteImageRule of [() => "always", () => { throw new Error("broken"); }]) {
        const document = createStubDocument();
        const drawn = (remoteImages) => createImageMaker({ remoteImages, remoteImageRule })(
            { alt: "a", url: "https://charts.example/c.png", inTableCell: false, document }).childNodes[0].textContent;
        assert.match(drawn("automatic"), /load from charts\.example/);
        assert.match(drawn("never"), /remote images are off/);
    }
});

test("a rule for local images that fails or says nothing holds the image", () => {
    for (const localImages of [() => undefined, () => null, () => { throw new Error("broken"); }]) {
        const document = createStubDocument();
        const frame = createImageMaker({ localImages })({ alt: "a", url: "file:///x/a.png", inTableCell: false, document });
        assert.equal(frame.childNodes[0].textContent, "aClickTap to load the local file");
    }
});
