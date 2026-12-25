// The preview page: one Markdown file drawn by RichText for the web, with its find bar. The program around the page waits
// for the title, calls markdownPreview.show, and opens the links itself: a click on one is a navigation, which the program stops.

import { attachDocumentCopy } from "../../web/richtext/src/RichTextDocumentCopy.js";
import { attachSelectAllKey } from "../../web/richtext/src/RichTextSelectAll.js";
import { RichTextFindBar, attachFindKeys } from "../../web/richtext/src/find/RichTextFindBar.js";
import { RichTextFindController } from "../../web/richtext/src/find/RichTextFindController.js";
import { RichTextFindHighlighter } from "../../web/richtext/src/find/RichTextFindHighlighter.js";
import { parseMarkdown } from "../../web/richtext/src/markdown/RichTextMarkdownParser.js";
import { resolvingImageURLs } from "../../web/richtext/src/model/RichTextDocumentBaseURL.js";
import { renderDocument } from "../../web/richtext/src/rendering/RichTextDOMRenderer.js";
import { createImageMaker } from "../../web/richtext/src/rendering/RichTextImages.js";
import { bytesFromBase64, markdownText } from "./MarkdownBytes.js";

const page = document.getElementById("page");
const output = document.getElementById("document");
let blocks = [];

const find = new RichTextFindController();
const highlighter = new RichTextFindHighlighter(find, output);
page.prepend(new RichTextFindBar(find, { returnFocus: () => page.focus() }).element);
attachFindKeys(page, find);
attachSelectAllKey(page, { target: () => output.firstElementChild ?? output });
attachDocumentCopy(page, { blocks: () => blocks });

/** Shows a file: its bytes as base64, its address, and whether the bytes are only its beginning. */
function show(base64, address, isCut) {
    blocks = resolvingImageURLs(parseMarkdown(markdownText(bytesFromBase64(base64), isCut)), address);
    const makeImage = createImageMaker({
        remoteImages: "never",
        // The page may read no file but the one it is given.
        localImages: () => "never",
        onChange: () => highlighter.documentChanged(),
    });
    output.replaceChildren(renderDocument(blocks, { makeImage }));
    if (isCut) {
        const note = document.createElement("p");
        note.className = "cut";
        note.textContent = "This file is large. Only its beginning is shown.";
        output.append(note);
    }
    output.scrollTop = 0;
    highlighter.documentChanged();
    page.focus();
}

// Alt and a click on a link would download what it leads to, without the program around the page hearing of it.
page.addEventListener("click", (event) => {
    if (event.altKey && event.target.closest("a")) {
        event.preventDefault();
    }
});

// Sushi's window closes on "q" and Space and switches files on arrows, so its viewer has to know when keys are text.
const typing = globalThis.webkit?.messageHandlers?.typing;
if (typing) {
    const report = (event) => typing.postMessage(event.type === "focusin" && event.target.matches("input"));
    page.addEventListener("focusin", report);
    page.addEventListener("focusout", report);
}

// In Explorer a click does not bring the keyboard focus along, so the preview handler has to take it.
const host = globalThis.chrome?.webview;
if (host) {
    // At the end as well: Explorer may take the focus back after the press.
    for (const type of ["pointerdown", "pointerup"]) {
        document.addEventListener(type, () => host.postMessage("clicked"));
    }
}

globalThis.markdownPreview = Object.freeze({ show });
// The page has loaded before its scripts have run, so the program waits for this title.
document.title = "Markdown";
