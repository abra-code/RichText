import assert from "node:assert/strict";
import { existsSync, readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { test } from "node:test";

import { parseMarkdown } from "../src/markdown/RichTextMarkdownParser.js";
import { renderDocument, imagePlaceholderText } from "../src/rendering/RichTextDOMRenderer.js";
import { allowedLink, allowsImage, isRemoteImage } from "../src/RichTextURLPolicy.js";
import { createStubDocument } from "./dom-stub.mjs";

const fixturesDir = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "..", "Fixtures");
const VOID = new Set(["br", "hr", "img"]);

// The structure of an HTML fixture: open tags, close tags and text, in order, with the attributes dropped and the
// entities the Swift serializer writes decoded. The line breaks it puts between blocks are dropped.
function tokensOfHTML(html) {
    const tokens = [];
    const tag = /<(\/?)([a-zA-Z][a-zA-Z0-9]*)[^>]*>/g;
    let last = 0;
    let match;
    while ((match = tag.exec(html)) !== null) {
        pushText(tokens, html.slice(last, match.index));
        const name = match[2].toLowerCase();
        tokens.push(match[1] ? "</" + name + ">" : "<" + name + ">");
        last = tag.lastIndex;
    }
    pushText(tokens, html.slice(last));
    return tokens;
}

function pushText(tokens, raw) {
    if (raw === "" || /^\n+$/.test(raw)) {
        return;
    }
    const text = raw.replaceAll("&lt;", "<").replaceAll("&gt;", ">").replaceAll("&quot;", "\"").replaceAll("&amp;", "&");
    if (tokens.length > 0 && tokens[tokens.length - 1].startsWith("#")) {
        tokens[tokens.length - 1] += text;
    } else {
        tokens.push("#" + text);
    }
}

// The same tokens for what the renderer built. The padding cells of a short table row are left out: Apple draws
// them, the HTML serializer does not write them.
function tokensOfDOM(root) {
    const tokens = [];
    const walk = (node) => {
        if (node.nodeType === 3) {
            pushText(tokens, node.data.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;"));
            return;
        }
        if (node.hasClass("rt-cell-empty")) {
            return;
        }
        tokens.push("<" + node.localName + ">");
        if (VOID.has(node.localName)) {
            return;
        }
        node.childNodes.forEach(walk);
        tokens.push("</" + node.localName + ">");
    };
    root.childNodes.forEach(walk);
    return tokens;
}

// Images as the HTML serializer writes them with nothing loaded: an <img> for an allowed scheme other than file:,
// the alt text otherwise.
function serializerImage(image) {
    if (allowsImage(image.url) && !image.url.toLowerCase().startsWith("file:")) {
        const img = image.document.createElement("img");
        img.setAttribute("alt", image.alt);
        return img;
    }
    return image.document.createTextNode(image.alt);
}

test("every fixture renders the structure of the Swift HTML serializer", () => {
    const sources = readdirSync(join(fixturesDir, "markdown")).filter((f) => f.endsWith(".md")).sort();
    assert.ok(sources.length > 0);
    const failures = [];
    for (const file of sources) {
        const name = file.slice(0, -3);
        const htmlPath = join(fixturesDir, "expected", name + ".html");
        if (!existsSync(htmlPath)) {
            failures.push(name + ": expected HTML missing");
            continue;
        }
        const blocks = parseMarkdown(readFileSync(join(fixturesDir, "markdown", file), "utf8"));
        // The serializer draws code plain: no syntax colors here (the tokenizer has its own tests).
        const root = renderDocument(blocks, { document: createStubDocument(), makeImage: serializerImage, syntaxHighlighting: false });
        const expected = tokensOfHTML(readFileSync(htmlPath, "utf8"));
        const actual = tokensOfDOM(root);
        const n = Math.min(expected.length, actual.length);
        let at = 0;
        while (at < n && expected[at] === actual[at]) at++;
        if (at < expected.length || at < actual.length) {
            failures.push(name + " at token " + at + ": expected " + JSON.stringify(expected.slice(at, at + 4)) + ", rendered " + JSON.stringify(actual.slice(at, at + 4)));
        }
    }
    assert.deepEqual(failures, []);
});

function render(markdown, options = {}) {
    return renderDocument(parseMarkdown(markdown), { document: createStubDocument(), ...options });
}

function find(node, localName) {
    if (node.nodeType === 1 && node.localName === localName) return node;
    for (const child of node.childNodes ?? []) {
        const found = find(child, localName);
        if (found) return found;
    }
    return null;
}

test("a link with an allowed scheme is an anchor to the parsed URL, rel noopener noreferrer", () => {
    const anchor = find(render("[Swift](https://swift.org)"), "a");
    assert.equal(anchor.getAttribute("href"), "https://swift.org/");
    assert.equal(anchor.getAttribute("rel"), "noopener noreferrer");
    assert.equal(anchor.className, "rt-link");
    assert.equal(anchor.textContent, "Swift");
});

test("a link with a refused target keeps its text and makes no anchor", () => {
    for (const target of ["javascript:alert(1)", "JavaScript:alert(1)", "java%09script:alert(1)", "file:///etc/passwd", "data:text/html,hi", "/relative/path"]) {
        const root = render("[tap](" + target + ")");
        assert.equal(find(root, "a"), null, target);
        assert.equal(root.textContent, "tap", target);
    }
});

test("the host decides what a link becomes", () => {
    const seen = [];
    const root = render("[a](https://a.test) and [b](https://b.test)", {
        makeLink: (url, source) => {
            seen.push([url.href, source]);
            return source.includes("a.test") ? createStubDocument().createElement("a") : null;
        },
    });
    assert.deepEqual(seen, [["https://a.test/", "https://a.test"], ["https://b.test/", "https://b.test"]]);
    assert.equal(find(root, "a").textContent, "a");
    assert.equal(root.textContent, "a and b", "a link the host refuses keeps its text");
});

test("an image is a placeholder with its alt text unless the host shows it", () => {
    const placeholder = find(render("![a diagram](https://x.test/d.png)"), "span");
    assert.equal(placeholder.className, "rt-image-placeholder");
    assert.equal(placeholder.getAttribute("role"), "img");
    assert.equal(placeholder.textContent, "a diagram");
    assert.equal(find(render("![](https://x.test/d.png)"), "span").textContent, "Image");
    assert.equal(imagePlaceholderText(""), "Image");
    const cells = [];
    render("| A |\n| --- |\n| ![i](https://x.test/i.png) |\n\n![j](https://x.test/j.png)", { makeImage: (image) => { cells.push([image.alt, image.inTableCell]); return null; } });
    assert.deepEqual(cells, [["i", true], ["j", false]], "the host learns whether the image is in a table cell");
});

test("blocks take their semantic tags and classes", () => {
    const root = render("# Title\n\npara\n\n> quote\n\n3. three\n4. four\n\n- a\n\n---\n\n```js\nx < 1\n```");
    assert.equal(root.className, "rt-document");
    assert.deepEqual(root.children.map((node) => node.localName + "." + node.className), [
        "h1.rt-heading rt-h1", "p.rt-paragraph", "blockquote.rt-quote", "ol.rt-list", "ul.rt-list", "hr.rt-rule", "pre.rt-code-block",
    ]);
    assert.equal(root.children[3].getAttribute("start"), "3");
    assert.equal(root.children[4].getAttribute("start"), null);
    // The markers are text for the stylesheet to draw, as Apple draws them; a list keeps its role without a list style.
    assert.deepEqual(root.children[3].children.map((li) => li.getAttribute("data-rt-marker")), ["3.", "4."]);
    assert.deepEqual(root.children[4].children.map((li) => li.getAttribute("data-rt-marker")), ["\u2022"]);
    assert.equal(root.children[3].getAttribute("role"), "list");
    assert.equal(root.children[4].getAttribute("role"), "list");
    const code = root.children[6].children[0];
    assert.equal(code.className, "language-js");
    assert.equal(code.textContent, "x < 1", "code is text, never markup");
});

test("a code language keeps only safe class characters", () => {
    const code = find(render("```a\"b<c\nz\n```"), "code");
    assert.equal(code.className, "language-abc");
});

test("a short table row is padded with empty cells and alignments are classes", () => {
    const table = find(render("| L | C | R |\n| :-- | :-: | --: |\n| one |"), "table");
    const row = find(table, "tbody").children[0];
    assert.deepEqual(row.children.map((cell) => cell.className), ["rt-align-left", "rt-align-center rt-cell-empty", "rt-align-right rt-cell-empty"]);
});

test("a table with very many rows renders (no spread of the rows onto the stack)", () => {
    const table = find(render("| a |\n| - |\n" + "|x|\n".repeat(150000)), "tbody");
    assert.equal(table.children.length, 150000);
});

test("markup in the text stays text", () => {
    const root = render("<script>alert(1)</script> & <b>bold</b>");
    assert.equal(find(root, "script"), null);
    assert.equal(find(root, "b"), null);
    assert.match(root.textContent, /<script>alert\(1\)<\/script> & <b>bold<\/b>/);
});

test("renderDocument needs a document", () => {
    assert.throws(() => renderDocument([], { document: {} }), TypeError);
});

// Port of Tests/RichTextTests/RichTextURLPolicyTests.swift.
test("link and image schemes follow the allow-lists", () => {
    for (const ok of ["https://example.com", "http://example.com", "mailto:a@b.com", "tel:+15551234567"]) {
        assert.ok(allowedLink(ok), ok);
    }
    for (const refused of ["javascript:alert(1)", "JavaScript:alert(1)", "file:///etc/passwd", "data:text/html,<b>hi</b>", "/relative/path", "", "java\tscript:alert(1)"]) {
        assert.equal(allowedLink(refused), null, refused);
    }
    for (const ok of ["https://x.test/y.png", "http://x.test/y.png", "data:image/png;base64,AAAA", "file:///Users/me/notes/a.png", "FILE:///a.png"]) {
        assert.ok(allowsImage(ok), ok);
    }
    for (const refused of ["img/a.png", "javascript:alert(1)", ""]) {
        assert.equal(allowsImage(refused), false, refused);
    }
    assert.equal(isRemoteImage("https://x.test/y.png"), true);
    assert.equal(isRemoteImage("HTTP://x.test/y.png"), true);
    assert.equal(isRemoteImage("data:image/png;base64,AAAA"), false);
    assert.equal(isRemoteImage("file:///a.png"), false);
    assert.equal(isRemoteImage("img/a.png"), false);
});
