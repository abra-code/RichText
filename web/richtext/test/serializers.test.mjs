// Tests for the HTML and Markdown serializers and the clipboard helper (src/serialization/). The HTML serializer
// must reproduce Fixtures/expected/<name>.html byte for byte from each fixture's parse tree, as the Kotlin port does
// (RichTextFixtureParityTest.kt). The other cases are ports of android/richtext/.../RichTextSerializerTest.kt, itself
// a port of Tests/RichTextTests/RichTextSerializerTests.swift (the RTF cases are out of scope: no RTF on the web).

import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { test } from "node:test";

import { parseMarkdown } from "../src/markdown/RichTextMarkdownParser.js";
import { RichTextBlock, RichTextInline } from "../src/model/RichTextModel.js";
import { fragment } from "../src/serialization/RichTextHTMLSerializer.js";
import { markdownString } from "../src/serialization/RichTextMarkdownSerializer.js";
import { representations, write } from "../src/serialization/RichTextClipboard.js";

const fixturesDir = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "..", "Fixtures");

test("the HTML fragment of every fixture matches the Swift emitted HTML byte for byte", () => {
    const sources = readdirSync(join(fixturesDir, "markdown")).filter((f) => f.endsWith(".md")).sort();
    assert.ok(sources.length > 0);
    const failures = [];
    for (const file of sources) {
        const name = file.slice(0, -3);
        const expected = readFileSync(join(fixturesDir, "expected", name + ".html"), "utf8");
        const actual = fragment(parseMarkdown(readFileSync(join(fixturesDir, "markdown", file), "utf8")));
        if (actual !== expected) {
            let i = 0;
            while (i < actual.length && actual[i] === expected[i]) i += 1;
            failures.push(`${name}.html differs at ${i}: expected ${JSON.stringify(expected.slice(i, i + 40))}, got ${JSON.stringify(actual.slice(i, i + 40))}`);
        }
    }
    assert.deepEqual(failures, []);
});

const richDoc = parseMarkdown([
    "# Title", "", "Para with **bold**, *italic*, `code`, and [link](https://swift.org).", "", "> a quote", "",
    "```swift", "let x = 1", "```", "", "| Feature | Status |", "| --- | :-: |", "| Code | ok |", "", "---",
].join("\n"));

test("the Markdown serializer is the parser's inverse for the supported subset", () => {
    const simple = parseMarkdown("# Hi\n\nA **b** and `c`.\n\n| A | B |\n| --- | ---: |\n| 1 | 2 |");
    assert.deepEqual(parseMarkdown(markdownString(simple)), simple);
});

test("HTML holds the blocks and the inline styles", () => {
    const html = fragment(richDoc);
    for (const needle of ["<h1", "<strong>", "<em>", "<code", "<a href=\"https://swift.org\"", "<blockquote", "<pre", "<hr", "<table", "<th", "<td"]) {
        assert.ok(html.includes(needle), `HTML missing '${needle}'`);
    }
    for (const needle of ["border-collapse:collapse", "border:1px solid", "background:#f0f0f0", "border-left:3px solid", "border-top:1px solid", "font-size:1.6em"]) {
        assert.ok(html.includes(needle), `HTML missing style '${needle}'`);
    }
});

const imageDoc = parseMarkdown("![cat](https://x.test/cat.png)");
const b64 = (bytes) => Buffer.from(bytes).toString("base64");

test("a resolved image is embedded as a data: URI with its type; an unresolved one keeps its URL", () => {
    const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a]);
    const html = fragment(imageDoc, (url) => (url === "https://x.test/cat.png" ? { mimeType: "image/png", bytes: png } : null));
    assert.ok(html.includes(`src="data:image/png;base64,${b64(png)}"`), html);
    const jpeg = new Uint8Array([0xff, 0xd8, 0xff, 0xe0]);
    assert.ok(fragment(imageDoc, () => ({ mimeType: "image/jpeg", bytes: jpeg })).includes(`src="data:image/jpeg;base64,${b64(jpeg)}"`));
    const plain = fragment(imageDoc);
    assert.ok(plain.includes("src=\"https://x.test/cat.png\""));
    assert.ok(!plain.includes("data:image"));
    const crafted = fragment(imageDoc, () => ({ mimeType: "image/png\" onerror=\"x", bytes: png }));
    assert.ok(!crafted.includes("\" onerror"), "the type cannot close the src attribute");
});

test("a javascript: link keeps its text and loses its href; an https one keeps it", () => {
    const bad = fragment([RichTextBlock.Paragraph([RichTextInline.Link([RichTextInline.Text("click")], "javascript:alert(1)")])]);
    assert.ok(bad.includes("click"));
    assert.ok(!bad.includes("href"));
    assert.ok(!bad.includes("javascript:"));
    const good = fragment([RichTextBlock.Paragraph([RichTextInline.Link([RichTextInline.Text("go")], "https://swift.org")])]);
    assert.ok(good.includes("<a href=\"https://swift.org\""));
});

test("a code-fence language cannot break out of its attribute", () => {
    const html = fragment([RichTextBlock.CodeBlock("rust\"><img/src=x/onerror=alert(1)>", "let x = 1")]);
    assert.ok(!html.includes("<img"));
    assert.ok(!html.includes("onerror="));
    assert.ok(!html.includes("/src=x"));
    assert.ok(html.includes("class=\"language-rustimgsrcxonerroralert1\""), html);
    assert.ok(html.includes("let x = 1"));
    const stripped = fragment([RichTextBlock.CodeBlock("\"'><&", "x")]);
    assert.ok(!stripped.includes("<script"));
    assert.ok(!stripped.includes("class="));
    assert.ok(stripped.includes("<code>"));
});

test("an unloaded file: image falls back to its alt text; an https one stays an image", () => {
    const file = fragment([RichTextBlock.Paragraph([RichTextInline.Image("secret", "file:///etc/passwd")])]);
    assert.ok(!file.includes("file:"));
    assert.ok(!file.includes("<img"));
    assert.ok(file.includes("secret"));
    const tabbed = fragment(parseMarkdown("![secret](<fi\tle:///etc/passwd>)"));
    assert.ok(!tabbed.includes("<img"), "a tab inside the scheme is still file:");
    const https = fragment([RichTextBlock.Paragraph([RichTextInline.Image("cat", "https://x.test/cat.png")])]);
    assert.ok(https.includes("src=\"https://x.test/cat.png\""));
});

test("the clipboard gets a full HTML document and the Markdown", async () => {
    const forms = representations(richDoc);
    assert.ok(forms["text/html"].startsWith("<!DOCTYPE html>\n<html><head><meta charset=\"utf-8\"></head><body>\n"));
    assert.ok(forms["text/html"].endsWith("\n</body></html>"));
    assert.equal(forms["text/plain"], markdownString(richDoc));

    const written = [];
    const savedItem = globalThis.ClipboardItem;
    globalThis.ClipboardItem = class { constructor(items) { this.items = items; } };
    try {
        await write(richDoc, undefined, { write: async (items) => { written.push(...items); } });
    } finally {
        globalThis.ClipboardItem = savedItem;
    }
    assert.equal(written.length, 1);
    assert.deepEqual(Object.keys(written[0].items), ["text/html", "text/plain"]);
    assert.equal(await written[0].items["text/plain"].text(), forms["text/plain"]);

    let plain = null;
    await write(richDoc, undefined, { writeText: async (text) => { plain = text; } });
    assert.equal(plain, forms["text/plain"], "without ClipboardItem, the Markdown alone");
    await assert.rejects(write(richDoc, undefined, null));
});
