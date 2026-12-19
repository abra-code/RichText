// Tests for attachSelectAllKey (src/RichTextSelectAll.js): Command-A (Control-A off a Mac) inside a rendered document
// selects the document alone, not the page; a field inside it keeps its own select-all.

import assert from "node:assert/strict";
import { test } from "node:test";
import { attachSelectAllKey } from "../src/RichTextSelectAll.js";
import { createStubDocument } from "./dom-stub.mjs";

function setup(options) {
    const document = createStubDocument();
    const container = document.createElement("div");
    const doc = document.createElement("div");
    doc.className = "rt-document";
    const paragraph = document.createElement("p");
    doc.appendChild(paragraph);
    const field = document.createElement("input");
    container.appendChild(field);
    container.appendChild(doc);
    container.querySelector = (selector) => (selector === ".rt-document" ? doc : null);
    const selected = [];
    const saved = globalThis.getSelection;
    globalThis.getSelection = () => ({ selectAllChildren: (node) => selected.push(node) });
    const detach = attachSelectAllKey(container, options);
    return { container, doc, paragraph, field, selected, detach, restore: () => { globalThis.getSelection = saved; } };
}

test("Command-A inside the document selects the document alone", () => {
    const s = setup({ mac: true });
    try {
        assert.equal(s.container.tabIndex, -1, "the container can take the focus");
        const event = s.paragraph.dispatch("keydown", { key: "a", metaKey: true });
        assert.equal(event.defaultPrevented, true);
        assert.deepEqual(s.selected, [s.doc]);
        assert.equal(s.paragraph.dispatch("keydown", { key: "a", ctrlKey: true }).defaultPrevented, false, "not Control-A on a Mac");
        assert.equal(s.paragraph.dispatch("keydown", { key: "a", metaKey: true, shiftKey: true }).defaultPrevented, false);
        assert.equal(s.paragraph.dispatch("keydown", { key: "\u0444", code: "KeyA", metaKey: true }).defaultPrevented, true, "the physical key on another layout");
        s.detach();
        assert.equal(s.paragraph.dispatch("keydown", { key: "a", metaKey: true }).defaultPrevented, false, "removed");
    } finally {
        s.restore();
    }
});

test("a field keeps its own select-all, and off a Mac the key is Control-A", () => {
    const s = setup({ mac: false });
    try {
        assert.equal(s.field.dispatch("keydown", { key: "a", ctrlKey: true }).defaultPrevented, false);
        assert.deepEqual(s.selected, []);
        assert.equal(s.paragraph.dispatch("keydown", { key: "a", metaKey: true }).defaultPrevented, false);
        assert.equal(s.paragraph.dispatch("keydown", { key: "a", ctrlKey: true }).defaultPrevented, true);
        assert.deepEqual(s.selected, [s.doc]);
    } finally {
        s.restore();
    }
});

test("a target function names the node to select", () => {
    const s = setup({ mac: true, target: () => null });
    try {
        s.paragraph.dispatch("keydown", { key: "a", metaKey: true });
        assert.deepEqual(s.selected, [s.doc], "null falls back to the .rt-document");
    } finally {
        s.restore();
    }
    const detached = { isConnected: false };
    const t = setup({ mac: true, target: () => detached });
    try {
        t.paragraph.dispatch("keydown", { key: "a", metaKey: true });
        assert.deepEqual(t.selected, [t.doc], "a node no longer on the page falls back to the .rt-document");
    } finally {
        s.restore();
    }
});
