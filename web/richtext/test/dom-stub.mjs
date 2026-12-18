// A small stand-in for the browser DOM, enough for RichTextDOMRenderer.js in Node: createElement, createTextNode,
// appendChild, setAttribute and className. It is not a DOM; it only records what the renderer builds.

class StubText {
    constructor(data) {
        this.nodeType = 3;
        this.data = String(data);
    }
    get textContent() {
        return this.data;
    }
}

class StubElement {
    constructor(tag) {
        this.nodeType = 1;
        this.localName = String(tag).toLowerCase();
        this.childNodes = [];
        this.attributes = new Map();
    }
    get tagName() {
        return this.localName.toUpperCase();
    }
    get className() {
        return this.attributes.get("class") ?? "";
    }
    set className(value) {
        this.attributes.set("class", String(value));
    }
    setAttribute(name, value) {
        this.attributes.set(String(name).toLowerCase(), String(value));
    }
    getAttribute(name) {
        return this.attributes.get(String(name).toLowerCase()) ?? null;
    }
    appendChild(child) {
        this.childNodes.push(child);
        return child;
    }
    get children() {
        return this.childNodes.filter((node) => node.nodeType === 1);
    }
    get textContent() {
        return this.childNodes.map((node) => node.textContent).join("");
    }
    hasClass(name) {
        return this.className.split(/\s+/).includes(name);
    }
}

export function createStubDocument() {
    return {
        createElement: (tag) => new StubElement(tag),
        createTextNode: (data) => new StubText(data),
    };
}
