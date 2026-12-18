// Port of android/richtext/.../RichTextSearchTest.kt (itself a port of Tests/RichTextTests/RichTextSearchTests.swift):
// the matching rules, regular expressions, snippets and the plain text for indexers. The rendered-document tests
// (segments, ranges into the drawn text) belong with the find controller, which searches the rendered DOM.

import assert from "node:assert/strict";
import { test } from "node:test";

import { parseMarkdown } from "../src/markdown/RichTextMarkdownParser.js";
import { ranges as search, matches, isValidQuery, unicodeClasses, defaultSearchOptions } from "../src/search/RichTextSearch.js";
import { plainText } from "../src/search/RichTextPlainText.js";

const r = (start, end) => ({ start, end });
const regex = { regularExpression: true };
const smile = String.fromCodePoint(0x1f600);

test("an empty or blank query matches nothing", () => {
    assert.deepEqual(search("anything at all", ""), []);
    assert.deepEqual(search("anything at all", "   "), []);
    assert.deepEqual(search("", "x"), []);
});

test("case and diacritics are folded by default, ranges in the original text", () => {
    assert.equal(search("Cafe cafe CAFE", "cafe").length, 3);
    assert.deepEqual(search("resume r\u00e9sum\u00e9", "resume"), [r(0, 6), r(7, 13)]);
});

test("the case-sensitive option", () => {
    assert.deepEqual(search("Cafe cafe CAFE", "cafe", { caseSensitive: true }), [r(5, 9)]);
});

test("decomposed accents fold like precomposed ones", () => {
    assert.deepEqual(search("re\u0301sume\u0301 re\u0301sume\u0301", "resume"), [r(0, 8), r(9, 17)]);
    assert.deepEqual(search("cafe\u0301 x", "cafe"), [r(0, 5)]);
    assert.deepEqual(search("cafe\u0301 x", "cafe x"), [r(0, 7)]);
    assert.deepEqual(search("caf\u00e9", "cafe\u0301"), [r(0, 4)]);
    assert.deepEqual(search("caf\u00e9", "\u0301"), [], "a query of nothing but a mark finds nothing");
});

test("the snippet of a match crossing a newline keeps the whole match", () => {
    const text = "say world\nhello there";
    const match = matches(text, "world\nhello")[0];
    assert.equal(text.substring(match.range.start, match.range.end), "world\nhello");
    assert.equal(match.snippet.substring(match.rangeInSnippet.start, match.rangeInSnippet.end), "world hello");
    assert.deepEqual(matches("\nabc", "abc")[0].rangeInSnippet, r(0, 3));
});

test("the diacritic-sensitive option", () => {
    assert.deepEqual(search("resume r\u00e9sum\u00e9", "resume", { diacriticSensitive: true }), [r(0, 6)]);
});

test("matches do not overlap and come in order", () => {
    assert.deepEqual(search("aaaa", "aa"), [r(0, 2), r(2, 4)]);
});

test("whole word needs non-word neighbors", () => {
    const whole = { wholeWord: true };
    assert.deepEqual(search("cat concatenate cat.", "cat", whole), [r(0, 3), r(16, 19)]);
    assert.deepEqual(search("snake_case case", "case", whole), [r(11, 15)]);
    assert.deepEqual(search("x1 x", "x", whole), [r(3, 4)]);
    assert.deepEqual(search("kno no no", "no no", whole), [r(4, 9)], "a rejected candidate does not swallow the next one");
    assert.deepEqual(search("no no no", "no no", whole), [r(0, 5)]);
});

test("a limit stops early", () => {
    assert.equal(search("a a a a", "a", { limit: 2 }).length, 2);
    assert.equal(search("a a a a", "a", { limit: 0 }).length, 0);
});

test("a Unicode query and emoji in the text", () => {
    const text = smile + " smile " + smile;
    assert.deepEqual(search(text, "smile"), [r(3, 8)]);
    assert.equal(search(text, smile).length, 2);
});

test("a regular expression matches and folds case by default, with Unicode classes", () => {
    assert.equal(search("cat Cot cut", "c.t", regex).length, 3);
    assert.deepEqual(search("\u0661\u0662\u0663 x", "\\d+", regex), [r(0, 3)]);
    assert.deepEqual(search("\u043f\u0440\u0438\u0432\u0435\u0442 !", "\\w+", regex), [r(0, 6)]);
    assert.deepEqual(search("\u0394\u0395\u0396", "\u03b4\u03b5\u03b6", regex), [r(0, 3)]);
    assert.deepEqual(search("cat Cot cut", "c.t", { caseSensitive: true, regularExpression: true }), [r(0, 3), r(8, 11)]);
    assert.deepEqual(search("v1.2 and v10", "v\\d+(\\.\\d+)?", regex), [r(0, 4), r(9, 12)]);
    assert.deepEqual(search("cat c.t", "c.t"), [r(4, 7)], "as literal text a dot is a dot");
});

test("word boundaries are Unicode aware, and escapes stay escapes", () => {
    assert.deepEqual(search("\u043a\u043e\u0442 \u043a\u043e\u0442\u044b", "\\b\u043a\u043e\u0442\\b", regex), [r(0, 3)]);
    assert.deepEqual(search("a\\d 5", "\\\\d", regex), [r(1, 3)], "an escaped backslash before d is a backslash and a d");
    assert.deepEqual(search("x-y_z", "[\\w-]+", regex), [r(0, 5)]);
    assert.equal(unicodeClasses("[\\b]"), "[\\b]", "\\b in a class is a backspace and stays");
    assert.equal(unicodeClasses("\\p{L}\\u0041"), "\\p{L}\\u0041");
    assert.deepEqual(search("a-b me@x #7", "a\\-b|\\w+\\@\\w|\\#\\d", regex), [r(0, 3), r(4, 8), r(9, 11)], "a backslash quotes punctuation, as in ICU");
    assert.deepEqual(search("a] [b-]", "[\\]\\-]+", regex), [r(1, 2), r(5, 7)]);
    assert.equal(isValidQuery("\\" + smile, regex), true);
});

test("a fractional snippet context is read as whole characters", () => {
    const match = matches("hello brave new world", "new", { snippetContext: 2.5 })[0];
    assert.equal(match.snippet.substring(match.rangeInSnippet.start, match.rangeInSnippet.end), "new");
    assert.ok(!match.snippet.includes("undefined"), match.snippet);
});

test("regular expression anchors match lines and see across the resume point", () => {
    assert.equal(search("the a\nthe b\nother", "^the", regex).length, 2);
    assert.deepEqual(search("a end\nend b", "end$", regex), [r(2, 5)]);
    assert.deepEqual(search("ab", "a|^b", regex), [r(0, 1)]);
    assert.deepEqual(search("ab", "a|(?<=a)b", regex), [r(0, 1), r(1, 2)]);
});

test("a regular expression skips empty matches", () => {
    assert.deepEqual(search("baab", "a*", regex), [r(1, 3)]);
    assert.deepEqual(search("xyz", "^", regex), []);
    assert.deepEqual(search("xyz", "$", regex), [], "an empty match at the end does not step past the text");
    assert.deepEqual(search("xyz\nq", "z$", regex), [r(2, 3)]);
});

test("a regular expression honors whole word and the limit", () => {
    assert.deepEqual(search("cat concatenate cot.", "c.t", { wholeWord: true, regularExpression: true }), [r(0, 3), r(16, 19)]);
    assert.equal(search("a a a a", "a", { regularExpression: true, limit: 2 }).length, 2);
});

test("a regular expression folds diacritics and reports original ranges", () => {
    assert.deepEqual(search("resume r\u00e9sum\u00e9", "r.sume", regex), [r(0, 6), r(7, 13)]);
    assert.deepEqual(search("resume r\u00e9sum\u00e9", "r.sume", { diacriticSensitive: true, regularExpression: true }), [r(0, 6)]);
    assert.deepEqual(search("resume", "r\u00e9sum\u00e9", regex), [r(0, 6)]);
    assert.deepEqual(search("cafe\u0301 x", "caf.", regex), [r(0, 5)]);
    assert.deepEqual(search("cafe\u0301", "caf.", regex), [r(0, 5)], "a trailing mark is covered");
    assert.equal(isValidQuery("\u0301?", regex), false, "a lone mark folds away and leaves the quantifier bare");
    assert.equal(isValidQuery("\u0301?", { diacriticSensitive: true, regularExpression: true }), true);
    assert.deepEqual(search(smile + " caf\u00e9", "caf.", regex), [r(3, 7)]);
});

test("an invalid regular expression matches nothing and says so", () => {
    assert.deepEqual(search("(anything", "(", regex), []);
    assert.equal(isValidQuery("(", regex), false);
    assert.equal(isValidQuery("("), true, "a literal parenthesis is a fine query");
    assert.equal(isValidQuery("(a|b)", regex), true);
    assert.deepEqual(search("(anything", "("), [r(0, 1)]);
});

test("a snippet stays on the line of the match and collapses whitespace", () => {
    const match = matches("first line\nthe   quick brown   fox\nthird line", "brown")[0];
    assert.equal(match.snippet, "the quick brown fox");
    assert.deepEqual(match.rangeInSnippet, r(10, 15));
});

test("a snippet trims long lines with ellipses", () => {
    const filler = "x".repeat(100);
    const match = matches(filler + " needle " + filler, "needle")[0];
    assert.ok(match.snippet.startsWith("...") && match.snippet.endsWith("..."), match.snippet);
    assert.equal(match.snippet.substring(match.rangeInSnippet.start, match.rangeInSnippet.end), "needle");
    assert.ok(match.snippet.length < 2 * defaultSearchOptions.snippetContext + 20);
});

test("the snippet range survives a leading cut and collapsed runs", () => {
    const match = matches("y".repeat(60) + "   a   needle   b", "needle", { snippetContext: 10 })[0];
    assert.equal(match.snippet, "...yyy a needle b");
    assert.equal(match.snippet.substring(match.rangeInSnippet.start, match.rangeInSnippet.end), "needle");
    const spaced = matches("the   quick   fox", "quick   fox")[0];
    assert.equal(spaced.snippet, "the quick fox");
    assert.equal(spaced.snippet.substring(spaced.rangeInSnippet.start, spaced.rangeInSnippet.end), "quick fox");
});

test("a snippet drops attachment placeholders", () => {
    assert.equal(matches("see \uFFFC the chart", "chart")[0].snippet, "see the chart");
});

test("plain text drops the Markdown syntax and reads tables row by row", () => {
    const markdown = "# Heading\n\nA **bold** word and `code`.\n\n| h1 | h2 |\n|----|----|\n| c1 | c2 |\n";
    assert.equal(plainText(parseMarkdown(markdown)), "Heading\nA bold word and code.\nh1, h2\nc1, c2");
});

test("plain text speaks the image alt and skips decorative images", () => {
    assert.ok(plainText(parseMarkdown("![a napping cat](https://x/c.png)")).includes("a napping cat"));
    assert.equal(plainText(parseMarkdown("![](https://x/c.png)")), "");
});

test("a search over the plain text of a document crosses inline runs", () => {
    assert.equal(matches(plainText(parseMarkdown("un**believ**able")), "unbelievable").length, 1);
    const markdown = "```swift\nlet needle = 1\n```\n\n| a | b |\n|---|---|\n| haystack | needle |\n";
    assert.equal(matches(plainText(parseMarkdown(markdown)), "needle").length, 2);
});
