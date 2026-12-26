import assert from "node:assert/strict";
import { test } from "node:test";
import { bytesFromBase64, markdownText } from "../MarkdownBytes.js";

const utf8 = (text) => new TextEncoder().encode(text);

test("the encodings of a Markdown file", () => {
    assert.equal(markdownText(utf8("# Za\u017C\u00F3\u0142\u0107")), "# Za\u017C\u00F3\u0142\u0107");
    assert.equal(markdownText(Uint8Array.of(0xEF, 0xBB, 0xBF, ...utf8("# A"))), "# A");
    assert.equal(markdownText(Uint8Array.of(0xFF, 0xFE, 0x23, 0, 0x7C, 0x01)), "#\u017C");
    assert.equal(markdownText(Uint8Array.of(0xFE, 0xFF, 0, 0x23, 0x01, 0x7C)), "#\u017C");
    assert.equal(markdownText(Uint8Array.of(0x63, 0x61, 0x66, 0xE9)), "caf\u00E9");
    assert.equal(markdownText(Uint8Array.of(0xFF, 0xFE, 0x61, 0, 0x3D, 0xD8, 0x62, 0)), "a\uFFFDb");
    assert.equal(markdownText(new Uint8Array()), "");
});

test("a cut file ends after a whole line, or between two characters", () => {
    assert.equal(markdownText(utf8("one\ntwo\nth"), true), "one\ntwo\n");
    assert.equal(markdownText(Uint8Array.of(0x61, 0x0A, 0x63, 0x61, 0x66, 0xE9, 0x0A, 0x7A), true), "a\ncaf\u00E9\n");
    assert.equal(markdownText(Uint8Array.of(0xFF, 0xFE, 0x61, 0, 0x0A, 0, 0x3D, 0xD8), true), "a\n");
    assert.equal(markdownText(Uint8Array.of(0xFF, 0xFE, 0x61, 0, 0x0A, 0, 0x62), true), "a\n");
    const bytes = utf8("a\u017C\u{1F600}b");
    const cuts = Array.from({ length: 8 }, (_, index) => markdownText(bytes.subarray(0, index + 1), true));
    assert.deepEqual(cuts, ["a", "a", "a\u017C", "a\u017C", "a\u017C", "a\u017C", "a\u017C\u{1F600}", "a\u017C\u{1F600}b"]);
});

test("base64 gives the bytes back", () => {
    assert.deepEqual(bytesFromBase64("AP+A"), Uint8Array.of(0, 0xFF, 0x80));
});
