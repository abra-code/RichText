// The find controller (port of the cases of RichTextFindControllerTest.kt) and the highlighter: the text of a rendered
// document, the map from its ranges back to text nodes, and painting through the CSS Custom Highlight API.

import assert from "node:assert/strict";
import { test, afterEach } from "node:test";

import { parseMarkdown } from "../src/markdown/RichTextMarkdownParser.js";
import { renderDocument } from "../src/rendering/RichTextDOMRenderer.js";
import { RichTextFindController } from "../src/find/RichTextFindController.js";
import { documentText, rangeEndpoints, RichTextFindHighlighter, MATCH_HIGHLIGHT, CURRENT_HIGHLIGHT } from "../src/find/RichTextFindHighlighter.js";
import { createStubDocument } from "./dom-stub.mjs";

const markdown = "The quick brown fox jumps over the lazy dog. The fox again.\n\nA second paragraph about a fox.";

function rendered(source) {
    const document = createStubDocument();
    const root = renderDocument(parseMarkdown(source), { document });
    root.ownerDocument = document;
    return { root, document };
}

test("the cursor wraps and the summary reads", () => {
    const controller = new RichTextFindController();
    controller.bind(documentText(rendered(markdown).root).text);
    assert.equal(controller.summary, "");
    controller.query = "fox";
    assert.equal(controller.ranges.length, 3);
    assert.equal(controller.currentIndex, 0);
    assert.equal(controller.summary, "1 of 3");
    controller.next();
    controller.next();
    assert.equal(controller.currentIndex, 2);
    controller.next();
    assert.equal(controller.currentIndex, 0, "wraps forward");
    controller.previous();
    assert.equal(controller.currentIndex, 2, "wraps backward");
    controller.query = "zebra";
    assert.equal(controller.summary, "No matches");
    assert.equal(controller.currentIndex, null);
    controller.query = "";
    assert.equal(controller.summary, "");
    controller.query = "   ";
    assert.equal(controller.summary, "", "a blank query is not a search");
});

test("the current match survives a rebind and an options change", () => {
    const controller = new RichTextFindController();
    controller.bind("fox one fox two Fox three");
    controller.query = "fox";
    controller.next();
    assert.equal(controller.currentIndex, 1);
    controller.bind("fox one fox two Fox three");
    assert.equal(controller.currentIndex, 1, "the same text bound again moves nothing");
    controller.bind("intro fox one fox two Fox three");
    assert.equal(controller.currentIndex, 0, "the old range is gone: back to the first");
    controller.options = { caseSensitive: true };
    assert.equal(controller.ranges.length, 2);
    controller.options = { limit: 1 };
    assert.equal(controller.ranges.length, 1);
    assert.equal(controller.summary, "1 of 1+");
});

test("an invalid expression is reported", () => {
    const controller = new RichTextFindController();
    controller.bind("fox (fox) fox");
    controller.options = { regularExpression: true };
    controller.query = "(fox";
    assert.equal(controller.summary, "Invalid expression");
    assert.deepEqual(controller.ranges, []);
    controller.query = "\\(fox\\)";
    assert.equal(controller.summary, "1 of 1");
    assert.deepEqual(controller.ranges, [{ start: 4, end: 9 }]);
    controller.options = {};
    assert.equal(controller.summary, "No matches", "as literal text the same characters are not in the text");
});

test("present asks for the focus unless a host asks it not to", () => {
    const controller = new RichTextFindController();
    controller.present();
    controller.present();
    assert.equal(controller.isPresented, true);
    assert.equal(controller.focusRequests, 2);
    controller.markFocusHonored();
    assert.equal(controller.focusHonored, 2);
    controller.present(false);
    assert.equal(controller.focusRequests, 2, "a present by a host leaves the focus alone");
});

test("dismiss hides and clears, and listeners hear each change", () => {
    const controller = new RichTextFindController();
    let calls = 0;
    const unsubscribe = controller.subscribe(() => { calls += 1; });
    controller.bind("fox");
    controller.present();
    controller.query = "fox";
    controller.dismiss();
    assert.equal(controller.isPresented, false);
    assert.equal(controller.query, "");
    assert.deepEqual(controller.ranges, []);
    assert.equal(calls, 4);
    unsubscribe();
    controller.present();
    assert.equal(calls, 4, "an unsubscribed listener hears nothing");
});

test("the text of a rendered document has one line per drawn block, as the rendered text on Android", () => {
    const source = "# H\n\npara\n\n---\n\n> quoted\n\n- one\n- two\n\n```\ncode\n```\n\n| a | b |\n|---|---|\n| c | d |\n";
    assert.equal(documentText(rendered(source).root).text.replace(/\n+$/, ""), "H\npara\nquoted\none\ntwo\ncode\na\nb\nc\nd");
    assert.equal(documentText(rendered("one  \ntwo").root).text.replace(/\n+$/, ""), "one\ntwo", "a line break is a newline");
});

test("a match across inline runs maps back to the text nodes that show it", () => {
    const { root } = rendered("un**believ**able and *more*");
    const map = documentText(root);
    const range = { start: 0, end: 12 };
    assert.equal(map.text.slice(range.start, range.end), "unbelievable");
    const ends = rangeEndpoints(map, range);
    assert.equal(ends.startNode.data, "un");
    assert.equal(ends.startOffset, 0);
    assert.equal(ends.endNode.data, "able and ");
    assert.equal(ends.endOffset, 4);
    assert.equal(rangeEndpoints(map, { start: map.text.length, end: map.text.length + 1 }), null);
});

// A stand-in for CSS.highlights and Range, which Node lacks.
function installHighlights(document) {
    const registry = new Map();
    globalThis.CSS = { highlights: registry };
    globalThis.Highlight = class extends Set {};
    document.createRange = () => ({
        setStart(node, offset) { this.startNode = node; this.startOffset = offset; },
        setEnd(node, offset) { this.endNode = node; this.endOffset = offset; },
    });
    return registry;
}

afterEach(() => {
    delete globalThis.CSS;
    delete globalThis.Highlight;
});

test("the highlighter paints every match and the current one, and clears on dismiss", () => {
    const { root, document } = rendered(markdown);
    const registry = installHighlights(document);
    const controller = new RichTextFindController();
    const highlighter = new RichTextFindHighlighter(controller, root);
    controller.query = "fox";
    assert.equal(registry.get(MATCH_HIGHLIGHT).size, 3);
    assert.equal(registry.get(CURRENT_HIGHLIGHT).size, 1);
    const [current] = registry.get(CURRENT_HIGHLIGHT);
    assert.equal(current.startNode.data.slice(current.startOffset, current.endOffset), "fox");
    controller.next();
    assert.equal(registry.get(CURRENT_HIGHLIGHT).size, 1, "one current match at a time");
    controller.dismiss();
    assert.equal(registry.get(MATCH_HIGHLIGHT).size, 0);
    assert.equal(registry.get(CURRENT_HIGHLIGHT).size, 0);
    highlighter.disconnect();
});

test("a redrawn document is painted again, and two documents keep their own ranges", () => {
    const first = rendered("fox fox");
    const registry = installHighlights(first.document);
    const second = rendered("a fox");
    second.root.ownerDocument = first.document;
    const a = new RichTextFindController();
    const b = new RichTextFindController();
    const highlighterA = new RichTextFindHighlighter(a, first.root);
    const highlighterB = new RichTextFindHighlighter(b, second.root);
    a.query = "fox";
    b.query = "fox";
    assert.equal(registry.get(MATCH_HIGHLIGHT).size, 3);
    const redrawn = renderDocument(parseMarkdown("fox fox"), { document: first.document });
    first.root.childNodes = redrawn.childNodes;
    highlighterA.documentChanged();
    assert.equal(registry.get(MATCH_HIGHLIGHT).size, 3, "the old ranges of A are replaced, not added to");
    const fresh = [...registry.get(MATCH_HIGHLIGHT)].filter((r) => redrawn.childNodes.some((p) => p.childNodes.includes(r.startNode)));
    assert.equal(fresh.length, 2, "A paints the new text nodes");
    highlighterB.disconnect();
    assert.equal(registry.get(MATCH_HIGHLIGHT).size, 2, "B removes only its own");
    highlighterA.disconnect();
});

test("a step moves only the current highlight, and a long document maps each match once", () => {
    const { root, document } = rendered(markdown);
    const registry = installHighlights(document);
    const controller = new RichTextFindController();
    const highlighter = new RichTextFindHighlighter(controller, root);
    controller.query = "fox";
    const before = [...registry.get(MATCH_HIGHLIGHT)];
    controller.next();
    assert.deepEqual([...registry.get(MATCH_HIGHLIGHT)], before, "the match ranges are kept, not made again");
    assert.deepEqual([...registry.get(CURRENT_HIGHLIGHT)], [before[1]]);
    highlighter.disconnect();
    const long = documentText(rendered(Array.from({ length: 400 }, (_, i) => `p${i} a **b** c`).join("\n\n")).root);
    const at = long.text.indexOf("p399");
    assert.equal(rangeEndpoints(long, { start: at, end: at + 4 }).startNode.data, "p399 a ", "the binary search lands on the piece");
});

// A document whose root scrolls (overflow: auto), with each match laid out 100px under the one before.
function scrollingDocument(source) {
    const { root, document } = rendered(source);
    installHighlights(document);
    const base = document.createRange;
    document.createRange = () => {
        const range = base();
        range.getBoundingClientRect = () => {
            const top = 400 + 100 * range.startOffset - root.scrollTop;
            return { top, bottom: top + 20, width: 30, height: 20 };
        };
        return range;
    };
    document.defaultView = {
        innerHeight: 1000,
        scrollBy() {},
        getComputedStyle: (element) => ({ overflowY: element === root ? "auto" : "visible" }),
    };
    Object.assign(root, { scrollTop: 0, scrollHeight: 2000, clientHeight: 200, getBoundingClientRect: () => ({ top: 0, bottom: 200 }) });
    return root;
}

test("the current match is scrolled into view in a root that scrolls, and again when the options move it", () => {
    const root = scrollingDocument("xfox fox");
    const controller = new RichTextFindController();
    const highlighter = new RichTextFindHighlighter(controller, root);
    controller.query = "fox";
    assert.equal(root.scrollTop, 400 + 100 * 1 + 20 - (200 - 24), "the root itself scrolls to the match at offset 1");
    controller.options = { wholeWord: true };
    assert.equal(controller.currentIndex, 0, "the same index, another match");
    assert.equal(root.scrollTop, 400 + 100 * 5 + 20 - (200 - 24), "the options moved the current match: scrolled to it");
    highlighter.documentChanged();
    assert.equal(root.scrollTop, 400 + 100 * 5 + 20 - (200 - 24), "a redraw around the same match does not scroll");
    highlighter.disconnect();
});

test("a step up keeps the current match below a header pinned to the top of the scroller", () => {
    const root = scrollingDocument("fox fox");
    const controller = new RichTextFindController();
    new RichTextFindHighlighter(controller, root, { obscuredTop: () => 50 });
    controller.query = "fox";
    controller.next();
    assert.equal(root.scrollTop, 400 + 100 * 4 + 20 - (200 - 24), "down: the bottom edge is not covered, no change");
    controller.previous();
    assert.equal(root.scrollTop, 400 + 100 * 0 - (24 + 50), "up: the match stops below the 50 pixel header and the margin");
});

test("with nothing that scrolls, the window keeps the match below the header; a bad height counts as 0", () => {
    for (const [height, expected] of [[50, -(24 + 50)], [Number.NaN, -24], [-10, -24]]) {
        const { root, document } = rendered("fox");
        installHighlights(document);
        const base = document.createRange;
        document.createRange = () => {
            const range = base();
            range.getBoundingClientRect = () => ({ top: 0, bottom: 20, width: 30, height: 20 });
            return range;
        };
        const scrolled = [];
        document.defaultView = { innerHeight: 1000, scrollBy: (x, y) => scrolled.push(y), getComputedStyle: () => ({ overflowY: "visible" }) };
        const live = new RichTextFindController();
        const painter = new RichTextFindHighlighter(live, root, { obscuredTop: () => height });
        live.query = "fox";
        assert.deepEqual(scrolled, [expected], `obscuredTop ${height}`);
        painter.disconnect();
    }
});

test("without the highlight API, find still counts", () => {
    const { root } = rendered(markdown);
    const controller = new RichTextFindController();
    new RichTextFindHighlighter(controller, root);
    controller.query = "fox";
    assert.equal(controller.summary, "1 of 3");
});

test("a step onto the only match still scrolls it back into view", () => {
    const controller = new RichTextFindController();
    controller.bind("one fox here");
    controller.query = "fox";
    const before = controller.steps;
    controller.next();
    assert.equal(controller.currentIndex, 0, "the only match stays current");
    assert.equal(controller.steps, before + 1, "but the step is counted, so a painter scrolls to it again");
    controller.select(0);
    assert.equal(controller.steps, before + 2);
});

test("a disconnected highlighter paints nothing more", () => {
    const { root, document } = rendered("fox fox");
    const registry = installHighlights(document);
    const controller = new RichTextFindController();
    const highlighter = new RichTextFindHighlighter(controller, root);
    controller.query = "fox";
    highlighter.disconnect();
    highlighter.documentChanged();
    assert.equal(registry.get(MATCH_HIGHLIGHT).size, 0);
});
