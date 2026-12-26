// The text of a Markdown file from its bytes, as Preview/Apple/Shared/MarkdownFile.swift reads it: UTF-8, UTF-16 with a
// byte order mark, else Windows-1252.

/** `isCut`: the bytes are the beginning of a longer file, so the text ends after its last whole line. */
export function markdownText(bytes, isCut = false) {
    const encoding = bytes[0] === 0xFF && bytes[1] === 0xFE ? "utf-16le" : bytes[0] === 0xFE && bytes[1] === 0xFF ? "utf-16be" : null;
    if (encoding !== null) {
        const text = new TextDecoder(encoding).decode(bytes.subarray(0, bytes.length - bytes.length % 2));
        return isCut ? wholeLines(text) : text;
    }
    const newline = isCut ? bytes.lastIndexOf(0x0A) : -1;
    const shown = newline >= 0 ? bytes.subarray(0, newline + 1) : bytes;
    // One long line may end inside a character of at most 4 bytes; text cut after a line end has no such tail.
    for (let dropped = 0; dropped < (isCut && newline < 0 ? 4 : 1); dropped += 1) {
        try {
            return new TextDecoder("utf-8", { fatal: true }).decode(shown.subarray(0, Math.max(0, shown.length - dropped)));
        } catch {
            // Not UTF-8 up to there.
        }
    }
    return new TextDecoder("windows-1252").decode(shown);
}

/** The bytes a base64 string holds. */
export function bytesFromBase64(base64) {
    return Uint8Array.from(atob(base64), (character) => character.charCodeAt(0));
}

function wholeLines(text) {
    const newline = text.lastIndexOf("\n");
    return newline >= 0 ? text.slice(0, newline + 1) : text;
}
