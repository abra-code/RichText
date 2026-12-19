// The find bar (src/find/RichTextFindBar.js): it follows the controller (shown, the count, the buttons, the options,
// the focus a reader asked for), edits it (typing, Enter, Shift-Enter, the options menu, Close), and the find keys act
// only on the focused container.

import assert from "node:assert/strict";
import { test } from "node:test";

import { RichTextFindController } from "../src/find/RichTextFindController.js";
import { RichTextFindBar, attachFindKeys } from "../src/find/RichTextFindBar.js";
import { createStubDocument } from "./dom-stub.mjs";

function setup(options = {}) {
    const document = createStubDocument();
    const controller = new RichTextFindController();
    controller.bind("fox one fox two Fox three");
    let returned = 0;
    const bar = new RichTextFindBar(controller, { document, returnFocus: () => { returned += 1; }, ...options });
    const byClass = (name) => {
        const walk = (node) => {
            if (node.hasClass?.(name)) return node;
            for (const child of node.children ?? []) {
                const found = walk(child);
                if (found) return found;
            }
            return null;
        };
        return walk(bar.element);
    };
    return { document, controller, bar, byClass, returned: () => returned };
}

test("the bar is hidden until presented, and takes the focus the reader asked for, once", () => {
    const { document, controller, bar } = setup();
    assert.equal(bar.element.hidden, true);
    controller.present(false);
    assert.equal(bar.element.hidden, false);
    assert.equal(document.activeElement, null, "a bar a host opened leaves the focus alone");
    controller.present(true);
    assert.equal(document.activeElement, bar.field);
    document.activeElement = null;
    controller.query = "fox";
    assert.equal(document.activeElement, null, "an honored request is not honored again");
    controller.present(true);
    assert.equal(document.activeElement, bar.field, "a repeat Command-F puts the focus back in the field");
});

test("typing searches, the count follows, Enter steps and Shift-Enter steps back", () => {
    const { controller, bar, byClass } = setup();
    controller.present();
    bar.field.value = "fox";
    bar.field.dispatch("input");
    assert.equal(controller.query, "fox");
    assert.equal(byClass("rt-find-summary").textContent, "1 of 3");
    assert.equal(byClass("rt-find-next").disabled, false);
    bar.field.dispatch("keydown", { key: "Enter" });
    assert.equal(byClass("rt-find-summary").textContent, "2 of 3");
    bar.field.dispatch("keydown", { key: "Enter", shiftKey: true });
    bar.field.dispatch("keydown", { key: "Enter", shiftKey: true });
    assert.equal(byClass("rt-find-summary").textContent, "3 of 3");
    byClass("rt-find-previous").dispatch("click");
    assert.equal(controller.currentIndex, 1);
    controller.query = "zebra";
    assert.equal(byClass("rt-find-summary").textContent, "No matches");
    assert.equal(byClass("rt-find-next").disabled, true);
    assert.equal(byClass("rt-find-previous").disabled, true);
});

test("a query set by a host shows in the field", () => {
    const { controller, bar } = setup();
    controller.query = "two";
    assert.equal(bar.field.value, "two");
});

test("the options menu toggles an option, shows it checked, and closes", () => {
    const { controller, byClass } = setup();
    controller.present();
    controller.query = "fox";
    const menu = byClass("rt-find-menu");
    const button = byClass("rt-find-options");
    assert.equal(menu.hidden, true);
    button.dispatch("click");
    assert.equal(menu.hidden, false);
    assert.equal(button.getAttribute("aria-expanded"), "true");
    const matchCase = menu.children.find((item) => item.textContent === "Match Case");
    assert.equal(matchCase.getAttribute("aria-checked"), "false");
    matchCase.dispatch("click");
    assert.equal(controller.options.caseSensitive, true);
    assert.equal(controller.ranges.length, 2);
    assert.equal(matchCase.getAttribute("aria-checked"), "true");
    assert.equal(menu.hidden, true, "the menu closes after a choice");
    assert.deepEqual(menu.children.map((item) => item.textContent), ["Match Case", "Whole Words", "Match Diacritics", "Regular Expression"]);
});

test("Escape in the field and Close both close the bar, clear the query and give the focus back", () => {
    const { controller, bar, byClass, returned } = setup();
    controller.present();
    controller.query = "fox";
    const event = bar.field.dispatch("keydown", { key: "Escape" });
    assert.equal(event.defaultPrevented, true);
    assert.equal(controller.isPresented, false);
    assert.equal(controller.query, "");
    assert.equal(bar.element.hidden, true);
    assert.equal(returned(), 1);
    controller.present();
    byClass("rt-find-close").dispatch("click");
    assert.equal(controller.isPresented, false);
    assert.equal(returned(), 2);
});

test("a disabled bar takes no typing and its buttons are off", () => {
    let disabled = true;
    const { controller, bar, byClass } = setup({ isDisabled: () => disabled });
    controller.present(true);
    assert.equal(bar.field.disabled, true);
    bar.field.value = "fox";
    bar.field.dispatch("input");
    assert.equal(controller.query, "", "typing in a disabled bar searches nothing");
    assert.equal(byClass("rt-find-options").disabled, true);
    assert.equal(byClass("rt-find-close").disabled, true, "Close too, as SwiftUI disables every control under a disabled view");
    disabled = false;
    bar.refresh();
    assert.equal(bar.field.disabled, false);
    assert.equal(byClass("rt-find-close").disabled, false);
});

test("the find keys act only on their container: Command-F, Command-G, Shift-Command-G, Escape", () => {
    const document = createStubDocument();
    const container = document.createElement("div");
    const inside = document.createElement("span");
    container.appendChild(inside);
    const controller = new RichTextFindController();
    controller.bind("fox fox fox");
    const detach = attachFindKeys(container, controller, { mac: true });
    assert.equal(container.tabIndex, -1, "the container can take the focus");
    let event = inside.dispatch("keydown", { key: "f", metaKey: true });
    assert.equal(event.defaultPrevented, true);
    assert.equal(controller.isPresented, true);
    assert.equal(controller.focusRequests, 1);
    controller.query = "fox";
    inside.dispatch("keydown", { key: "g", metaKey: true });
    assert.equal(controller.currentIndex, 1);
    inside.dispatch("keydown", { key: "G", metaKey: true, shiftKey: true });
    assert.equal(controller.currentIndex, 0);
    inside.dispatch("keydown", { key: "f", ctrlKey: true });
    assert.equal(controller.focusRequests, 1, "Control-F is not the find key on a Mac");
    inside.dispatch("keydown", { key: "Escape" });
    assert.equal(controller.isPresented, false);
    assert.equal(document.activeElement, container, "the focus goes back to the document");
    detach();
    event = inside.dispatch("keydown", { key: "f", metaKey: true });
    assert.equal(event.defaultPrevented, false, "removed keys do nothing");
});

test("off a Mac the find keys use Control, and a disabled document takes no find keys", () => {
    const document = createStubDocument();
    const container = document.createElement("div");
    const controller = new RichTextFindController();
    let disabled = false;
    attachFindKeys(container, controller, { mac: false, isDisabled: () => disabled });
    container.dispatch("keydown", { key: "f", metaKey: true });
    assert.equal(controller.isPresented, false);
    container.dispatch("keydown", { key: "f", ctrlKey: true });
    assert.equal(controller.isPresented, true);
    controller.dismiss();
    disabled = true;
    const event = container.dispatch("keydown", { key: "f", ctrlKey: true });
    assert.equal(controller.isPresented, false);
    assert.equal(event.defaultPrevented, false, "the browser keeps its own find");
});

test("Enter and Escape while an input method composes do not step or close", () => {
    const document = createStubDocument();
    const container = document.createElement("div");
    const controller = new RichTextFindController();
    controller.bind("fox fox fox");
    const bar = new RichTextFindBar(controller, { document });
    container.appendChild(bar.element);
    attachFindKeys(container, controller, { mac: true });
    controller.present();
    controller.query = "fox";
    bar.field.dispatch("keydown", { key: "Enter", isComposing: true });
    bar.field.dispatch("keydown", { key: "Enter", keyCode: 229 });
    assert.equal(controller.currentIndex, 0, "Enter that commits the composition does not step");
    bar.field.dispatch("keydown", { key: "Escape", isComposing: true });
    assert.equal(controller.isPresented, true, "Escape that cancels the composition does not close the bar");
});

test("Escape closes an open options menu before the bar, and a disabled bar closes its menu", () => {
    const document = createStubDocument();
    const container = document.createElement("div");
    const controller = new RichTextFindController();
    let disabled = false;
    const bar = new RichTextFindBar(controller, { document, isDisabled: () => disabled });
    container.appendChild(bar.element);
    attachFindKeys(container, controller, { mac: true });
    controller.present();
    const find = (name) => {
        const walk = (node) => node.hasClass?.(name) ? node : (node.children ?? []).map(walk).find(Boolean) ?? null;
        return walk(bar.element);
    };
    const button = find("rt-find-options");
    const menu = find("rt-find-menu");
    button.dispatch("click");
    button.dispatch("keydown", { key: "Escape" });
    assert.equal(menu.hidden, true);
    assert.equal(controller.isPresented, true, "the first Escape only closes the menu");
    button.dispatch("keydown", { key: "Escape" });
    assert.equal(controller.isPresented, false, "with the menu closed Escape closes the bar");
    controller.present();
    button.dispatch("click");
    assert.equal(menu.hidden, false);
    disabled = true;
    bar.refresh();
    assert.equal(menu.hidden, true, "a disabled bar leaves no option to toggle");
    assert.equal(document.listeners.get("pointerdown")?.size ?? 0, 0, "the outside listener is gone");
});

test("the options menu works from the keyboard: Down opens it, the arrows move, the focus leaving closes it", () => {
    const { document, byClass } = setup();
    const button = byClass("rt-find-options");
    const menu = byClass("rt-find-menu");
    const items = menu.children;
    button.focus();
    button.dispatch("keydown", { key: "ArrowDown" });
    assert.equal(menu.hidden, false);
    assert.equal(document.activeElement, items[0], "the first item takes the focus");
    items[0].dispatch("keydown", { key: "ArrowDown" });
    assert.equal(document.activeElement, items[1]);
    items[1].dispatch("keydown", { key: "End" });
    assert.equal(document.activeElement, items[3]);
    items[3].dispatch("keydown", { key: "ArrowDown" });
    assert.equal(document.activeElement, items[0], "the arrows wrap");
    items[0].dispatch("keydown", { key: "ArrowUp" });
    assert.equal(document.activeElement, items[3]);
    assert.equal(items[0].tabIndex, -1, "the items are not Tab stops");
    items[3].dispatch("focusout", { relatedTarget: byClass("rt-find-field") });
    assert.equal(menu.hidden, true, "Tab out of the menu closes it");
    button.dispatch("click", { detail: 0 });
    assert.equal(document.activeElement, items[0], "Enter or Space on the button opens it with the focus on the first item");
    button.dispatch("click", { detail: 1 });
    assert.equal(menu.hidden, true);
});

test("Enter and the step buttons do nothing in a disabled bar", () => {
    let disabled = false;
    const { controller, bar, byClass } = setup({ isDisabled: () => disabled });
    controller.present();
    controller.query = "fox";
    disabled = true;
    bar.field.dispatch("keydown", { key: "Enter" });
    byClass("rt-find-next").dispatch("click");
    assert.equal(controller.currentIndex, 0);
});

test("on a layout without Latin letters the physical F key finds", () => {
    const document = createStubDocument();
    const container = document.createElement("div");
    const controller = new RichTextFindController();
    attachFindKeys(container, controller, { mac: true });
    container.dispatch("keydown", { key: "\u0430", code: "KeyF", metaKey: true });
    assert.equal(controller.isPresented, true);
    controller.dismiss();
    container.dispatch("keydown", { key: "u", code: "KeyF", metaKey: true });
    assert.equal(controller.isPresented, false, "a Latin layout that puts another letter there keeps its letter");
});
