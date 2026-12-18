// The syntax tokenizer (a port of the cases of android RichTextSyntaxHighlighterTest.kt, from
// Tests/RichTextTests/RichTextSyntaxHighlighterTests.swift), and the colored code blocks of the DOM renderer.

import assert from "node:assert/strict";
import { test } from "node:test";

import { tokenize, syntaxProfile } from "../src/rendering/RichTextSyntaxTokenizer.js";
import { renderDocument } from "../src/rendering/RichTextDOMRenderer.js";
import { parseMarkdown } from "../src/markdown/RichTextMarkdownParser.js";
import { createStubDocument } from "./dom-stub.mjs";

const tokens = (code, language) => tokenize(code, syntaxProfile(language));
const text = (code, token) => code.slice(token.start, token.start + token.length);
const strings = (code, language) => tokens(code, language).filter((t) => t.type === "string").map((t) => text(code, t));

test("keyword, string, number and comment", () => {
    const code = "// hi\nlet x = 42\nlet s = \"hello\"";
    const found = tokens(code, "swift");
    assert.ok(found.some((t) => t.type === "comment" && text(code, t) === "// hi"));
    assert.ok(found.some((t) => t.type === "keyword" && text(code, t) === "let"));
    assert.ok(found.some((t) => t.type === "number" && text(code, t) === "42"));
    assert.ok(found.some((t) => t.type === "string" && text(code, t) === "\"hello\""));
});

test("a block with no language is not highlighted", () => {
    // A commit message in a fenced block: no string from one apostrophe to the next, no comment at "#".
    const prose = "Linux: applets join the desktop's app list, with their icon\n\nso GNOME's Apps lists it # and 42";
    assert.deepEqual(tokens(prose, null), []);
    assert.deepEqual(tokens(prose, ""), []);
    for (const plain of ["text", "txt", "plain", "PlainText", " text "]) {
        assert.deepEqual(tokens("let x = 'a'", plain), [], plain);
    }
});

test("an apostrophe in a word starts no string in an unknown language", () => {
    const code = "the desktop's list, GNOME's apps: 'quoted' and x='y'";
    assert.deepEqual(strings(code, "unknownlang"), ["'quoted'", "'y'"]);
    // A letter with a combining mark, a letter outside the BMP, a superscript digit, a keycap: apostrophes too, as
    // the Swift scanner reads grapheme clusters; after an emoji a "'" opens a string.
    const unicode = "cafe\u0301's \uD835\uDC9C's x\u00B2's 1\uFE0F\u20E3's \uD83D\uDE00'y'";
    assert.deepEqual(strings(unicode, "unknownlang"), ["'y'"]);
    // A real language keeps its rules: f'...' in Python is a string after a letter, and so is it's in a shell.
    assert.deepEqual(strings("s = f'{name}'", "python"), ["'{name}'"]);
    assert.deepEqual(strings("echo it's", "sh"), ["'s"]);
});

test("an escape does not end a string early", () => {
    const code = "\"a\\\"b\"";
    assert.deepEqual(strings(code, "swift"), [code]);
});

test("a block comment spans lines", () => {
    const code = "/* a\n b */ let";
    const found = tokens(code, "swift");
    assert.ok(found.some((t) => t.type === "comment" && text(code, t) === "/* a\n b */"));
    assert.ok(found.some((t) => t.type === "keyword" && text(code, t) === "let"));
});

test("the comment style depends on the language", () => {
    const code = "# c\nx = 1";
    assert.ok(tokens(code, "python").some((t) => t.type === "comment" && text(code, t) === "# c"));
    assert.ok(!tokens(code, "swift").some((t) => t.type === "comment"));
});

test("a number does not swallow a range operator", () => {
    const code = "for i in 0...5 {}";
    assert.deepEqual(tokens(code, "swift").filter((t) => t.type === "number").map((t) => text(code, t)), ["0", "5"]);
    const more = "0x1F 1_000 2.5e-3 0b1010";
    assert.deepEqual(tokens(more, "rust").filter((t) => t.type === "number").map((t) => text(more, t)), ["0x1F", "1_000", "2.5e-3", "0b1010"]);
});

test("unterminated comments and strings run to the end, or the end of the line", () => {
    const code = "let s = \"open\nlet t /* open";
    const found = tokens(code, "swift").map((t) => [t.type, text(code, t)]);
    assert.deepEqual(found, [["keyword", "let"], ["string", "\"open"], ["keyword", "let"], ["comment", "/* open"]]);
});

test("a code block draws each token in an rt-syntax span, and the text stays whole", () => {
    const document = createStubDocument();
    const root = renderDocument(parseMarkdown("```swift\nlet x = 42 // n\n```\n"), { document });
    const code = root.children[0].children[0];
    assert.equal(code.textContent, "let x = 42 // n");
    assert.deepEqual(code.children.map((span) => [span.className, span.textContent]),
        [["rt-syntax-keyword", "let"], ["rt-syntax-number", "42"], ["rt-syntax-comment", "// n"]]);
    const plain = renderDocument(parseMarkdown("```swift\nlet x = 42\n```\n"), { document, syntaxHighlighting: false });
    assert.equal(plain.children[0].children[0].children.length, 0, "syntaxHighlighting false draws plain text");
    const none = renderDocument(parseMarkdown("```\nlet x = 42\n```\n"), { document });
    assert.equal(none.children[0].children[0].children.length, 0, "a block with no language is plain");
    assert.equal(none.children[0].children[0].textContent, "let x = 42");
});
