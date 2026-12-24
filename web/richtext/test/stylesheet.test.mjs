// The variables of src/richtext.css agree with each other. A var() with a name that nothing sets is no error in a browser: it
// takes its fallback, so a wrong name in the compact size class would show the regular value, and nobody would be told.

import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const css = readFileSync(new URL("../src/richtext.css", import.meta.url), "utf8").replace(/\/\*[^]*?\*\//g, "");
const names = (pattern) => new Set(Array.from(css.matchAll(pattern), (match) => match[1]));
const written = names(/(--rt-i-[\w-]+)\s*:/g);
const read = names(/var\((--rt-i-[\w-]+)/g);

test("every private variable that is read is set, and the other way round", () => {
    assert.deepEqual([...read].filter((name) => !written.has(name)), []);
    assert.deepEqual([...written].filter((name) => !read.has(name)), []);
});

test("a compact value has no value in the regular size class", () => {
    const values = [...css.matchAll(/(--rt-i-compact-[\w-]+)\s*:([^;]*)/g)];
    assert.ok(values.length > 20);
    for (const [, name, value] of values) assert.match(value, /^ var\(--rt-i-compact\) \S/, name);
});

test("a variable of the page comes before a compact value", () => {
    for (const [declaration] of css.matchAll(/[\w-]+:[^;{}]*var\(--rt-i-compact-[^;]*/g)) {
        const name = /var\(--rt-i-compact-([\w-]+)/.exec(declaration)[1];
        if (!/^(?:secondary|link|separator|code-fill|cell-padding|line|h\d-\w+)$/.test(name)) continue; // the others are of no variable
        assert.match(declaration, new RegExp(`var\\(--rt-${name === "line" ? "line-height" : name}, var\\(--rt-i-compact-${name}`));
    }
});
