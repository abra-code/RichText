import assert from "node:assert/strict";
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { test } from "node:test";

import { parseMarkdown } from "../src/markdown/RichTextMarkdownParser.js";

// Cross-platform parity: the Swift parser is NORMATIVE and EMITS the shared fixtures
// (Tests/RichTextTests/RichTextFixtureEmitterTests.swift); this suite asserts the JavaScript port reproduces
// them byte-for-byte. For every markdown file in `Fixtures/markdown/` it checks that the JavaScript parse tree,
// re-encoded to the SAME canonical JSON, equals `Fixtures/expected/<name>.json`. It is a port of
// android/richtext/.../RichTextFixtureParityTest.kt for the parse tree; serializers.test.mjs compares the HTML
// serializer with `Fixtures/expected/<name>.html` byte for byte, and dom-renderer.test.mjs checks that the
// DOM renderer builds the same structure (tags and text).
//
// The canonical JSON writer below MUST stay byte-identical to the Swift `FixtureJSON` and the Kotlin
// `FixtureJson` (same key order, same minimal escaping, same 2-space indentation, same trailing newline).

const fixturesDir = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "..", "Fixtures");

test("parse trees match the Swift emitted fixtures", () => {
    const markdownDir = join(fixturesDir, "markdown");
    const expectedDir = join(fixturesDir, "expected");
    assert.ok(existsSync(markdownDir) && statSync(markdownDir).isDirectory(), "fixtures markdown dir missing: " + markdownDir);

    const sources = readdirSync(markdownDir).filter((f) => f.endsWith(".md")).sort();
    assert.ok(sources.length > 0, "no *.md fixtures found under " + markdownDir);

    const failures = [];
    for (const file of sources) {
        const name = file.substring(0, file.length - 3);
        const source = readFileSync(join(markdownDir, file), "utf8");
        const blocks = parseMarkdown(source);

        const jsonPath = join(expectedDir, name + ".json");
        if (!existsSync(jsonPath)) {
            failures.push(name + ": expected JSON missing (" + name + ".json)");
            continue;
        }
        const difference = firstDifference(readFileSync(jsonPath, "utf8"), FixtureJson.canonical(blocks));
        if (difference !== null) {
            failures.push(name + ".json " + difference);
        }
    }

    assert.ok(
        failures.length === 0,
        "cross-platform fixture drift (regenerate with RICHTEXT_EMIT_FIXTURES=1 swift test):\n" + failures.join("\n"),
    );
});

// Returns a compact description of the first line where expected and actual diverge, or null if identical.
// Line-oriented so the message points at the exact drift without dumping kilobytes of JSON.
function firstDifference(expected, actual) {
    if (expected === actual) return null;
    const e = expected.split("\n");
    const a = actual.split("\n");
    const n = Math.min(e.length, a.length);
    for (let i = 0; i < n; i++) {
        if (e[i] !== a[i]) {
            return "differs at line " + (i + 1) + ":\n    expected: " + snippet(e[i]) + "\n    actual:   " + snippet(a[i]);
        }
    }
    const longer = a.length > e.length ? a : e;
    return "differs in length (expected " + e.length + " lines, actual " + a.length + " lines); first extra: " +
        snippet(n < longer.length ? longer[n] : "");
}

function snippet(line) {
    return line.length <= 200 ? line : line.substring(0, 200) + "... (" + line.length + " chars)";
}

// Canonical JSON for the parse tree - the byte-for-byte mirror of the Swift `FixtureJSON` enum. Test-only.
const FixtureJson = {
    // The parse tree (an array of blocks) rendered as canonical JSON with a trailing newline.
    canonical(blocks) {
        return render(Arr(blocks.map(encodeBlock)), 0) + "\n";
    },
};

// A tiny ordered JSON tree so all formatting lives in one `render` function that mirrors Swift's exactly.
// Obj pairs are insertion-ordered [key, value] arrays; NEVER sorted.
function Obj(pairs) { return { type: "obj", pairs }; }
function Arr(items) { return { type: "arr", items }; }
function Str(value) { return { type: "str", value }; }
function Integer(value) { return { type: "int", value }; }
function Bool(value) { return { type: "bool", value }; }
const Null = { type: "null" };

function render(value, indent) {
    switch (value.type) {
    case "str":
        return quoted(value.value);
    case "int":
        return String(value.value);
    case "bool":
        return value.value ? "true" : "false";
    case "null":
        return "null";
    case "arr": {
        if (value.items.length === 0) return "[]";
        const pad = "  ".repeat(indent + 1);
        const close = "  ".repeat(indent);
        const body = value.items.map((item) => pad + render(item, indent + 1)).join(",\n");
        return "[\n" + body + "\n" + close + "]";
    }
    default: {
        if (value.pairs.length === 0) return "{}";
        const pad = "  ".repeat(indent + 1);
        const close = "  ".repeat(indent);
        const body = value.pairs.map((pair) => pad + quoted(pair[0]) + ": " + render(pair[1], indent + 1)).join(",\n");
        return "{\n" + body + "\n" + close + "}";
    }
    }
}

// Minimal JSON string escaping. Iterates UTF-16 code units; the special cases are all ASCII (single unit),
// and non-ASCII passes through literally, so the UTF-8 bytes match Swift's Unicode-scalar iteration.
function quoted(s) {
    let out = "\"";
    for (let k = 0; k < s.length; k++) {
        const c = s[k];
        switch (c) {
        case "\"": out += "\\\""; break;
        case "\\": out += "\\\\"; break;
        case "\n": out += "\\n"; break;
        case "\r": out += "\\r"; break;
        case "\t": out += "\\t"; break;
        case "\b": out += "\\b"; break;
        case "\f": out += "\\f"; break;
        default:
            if (c < " ") {
                const hex = c.charCodeAt(0).toString(16);
                out += "\\u" + "0".repeat(4 - hex.length) + hex;
            } else {
                out += c;
            }
        }
    }
    return out + "\"";
}

// MARK: node -> Value (fixed key order; must match the Swift encoder exactly)

function encodeBlock(block) {
    switch (block.kind) {
    case "Heading":
        return Obj([["type", Str("heading")], ["level", Integer(block.level)], ["inlines", encodeInlines(block.inlines)]]);
    case "Paragraph":
        return Obj([["type", Str("paragraph")], ["inlines", encodeInlines(block.inlines)]]);
    case "CodeBlock":
        return Obj([
            ["type", Str("codeBlock")],
            ["language", block.language === null ? Null : Str(block.language)],
            ["code", Str(block.code)],
        ]);
    case "BlockQuote":
        return Obj([["type", Str("blockQuote")], ["blocks", Arr(block.blocks.map(encodeBlock))]]);
    case "ListBlock":
        return Obj([
            ["type", Str("list")],
            ["ordered", Bool(block.ordered)],
            ["start", Integer(block.start)],
            ["tight", Bool(block.tight)],
            ["items", Arr(block.items.map((item) => Arr(item.map(encodeBlock))))],
        ]);
    case "ThematicBreak":
        return Obj([["type", Str("thematicBreak")]]);
    case "Table":
        return Obj([
            ["type", Str("table")],
            ["headers", Arr(block.headers.map(encodeInlines))],
            ["alignments", Arr(block.alignments.map((a) => Str(alignmentName(a))))],
            ["rows", Arr(block.rows.map((row) => Arr(row.map(encodeInlines))))],
        ]);
    default:
        throw new Error("unknown block kind: " + block.kind);
    }
}

function encodeInlines(inlines) {
    return Arr(inlines.map(encodeInline));
}

function encodeInline(inline) {
    switch (inline.kind) {
    case "Text":
        return Obj([["type", Str("text")], ["value", Str(inline.value)]]);
    case "Emphasis":
        return Obj([["type", Str("emphasis")], ["children", encodeInlines(inline.children)]]);
    case "Strong":
        return Obj([["type", Str("strong")], ["children", encodeInlines(inline.children)]]);
    case "Strikethrough":
        return Obj([["type", Str("strikethrough")], ["children", encodeInlines(inline.children)]]);
    case "Code":
        return Obj([["type", Str("code")], ["value", Str(inline.value)]]);
    case "Link":
        return Obj([["type", Str("link")], ["text", encodeInlines(inline.text)], ["url", Str(inline.url)]]);
    case "Image":
        return Obj([["type", Str("image")], ["alt", Str(inline.alt)], ["url", Str(inline.url)]]);
    case "LineBreak":
        return Obj([["type", Str("lineBreak")]]);
    default:
        throw new Error("unknown inline kind: " + inline.kind);
    }
}

function alignmentName(a) {
    switch (a) {
    case "NONE": return "none";
    case "LEFT": return "left";
    case "CENTER": return "center";
    case "RIGHT": return "right";
    default:
        throw new Error("unknown alignment: " + a);
    }
}
