// A small stand-in for the browser DOM, enough for RichTextDOMRenderer.js in Node: createElement, createTextNode,
// appendChild, setAttribute and className, and for the find bar append, events, focus and contains. It is not a DOM;
// it only records what the code under test builds.

class StubText {
    constructor(data) {
        this.nodeType = 3;
        this.data = String(data);
        this.parentNode = null;
    }
    get textContent() {
        return this.data;
    }
}

function addListener(type, listener) {
    if (!this.listeners.has(type)) this.listeners.set(type, new Set());
    this.listeners.get(type).add(listener);
}

function removeListener(type, listener) {
    this.listeners.get(type)?.delete(listener);
}

class StubElement {
    constructor(tag) {
        this.nodeType = 1;
        this.localName = String(tag).toLowerCase();
        this.childNodes = [];
        this.attributes = new Map();
        this.parentNode = null;
        this.listeners = new Map();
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
        child.parentNode = this;
        this.childNodes.push(child);
        return child;
    }
    removeChild(child) {
        const index = this.childNodes.indexOf(child);
        if (index >= 0) {
            this.childNodes.splice(index, 1);
            child.parentNode = null;
        }
        return child;
    }
    append(...nodes) {
        for (const node of nodes) this.appendChild(node);
    }
    get children() {
        return this.childNodes.filter((node) => node.nodeType === 1);
    }
    get textContent() {
        return this.childNodes.map((node) => node.textContent).join("");
    }
    set textContent(value) {
        this.childNodes = [];
        this.appendChild(new StubText(value));
    }
    hasClass(name) {
        return this.className.split(/\s+/).includes(name);
    }
    contains(other) {
        for (let node = other; node; node = node.parentNode) {
            if (node === this) return true;
        }
        return false;
    }
    addEventListener(type, listener) {
        addListener.call(this, type, listener);
    }
    removeEventListener(type, listener) {
        removeListener.call(this, type, listener);
    }
    // Calls the listeners of this element and then those of each ancestor (bubbling), until one stops it.
    dispatch(type, fields = {}) {
        let stopped = false;
        const event = {
            type,
            target: this,
            defaultPrevented: false,
            preventDefault() { this.defaultPrevented = true; },
            stopPropagation() { stopped = true; },
            ...fields,
        };
        for (let node = this; node && !stopped; node = node.parentNode) {
            for (const listener of [...(node.listeners?.get(type) ?? [])]) listener(event);
        }
        return event;
    }
    focus() {
        if (this.ownerDocument) this.ownerDocument.activeElement = this;
    }
    select() {}
}

export function createStubDocument() {
    const document = {
        activeElement: null,
        listeners: new Map(),
        addEventListener(type, listener) {
            addListener.call(this, type, listener);
        },
        removeEventListener(type, listener) {
            removeListener.call(this, type, listener);
        },
        createElement: (tag) => {
            const element = new StubElement(tag);
            element.ownerDocument = document;
            return element;
        },
        createTextNode: (data) => new StubText(data),
    };
    return document;
}
