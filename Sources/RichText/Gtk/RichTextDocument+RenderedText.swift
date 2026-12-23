// Sources/RichText/Gtk/RichTextDocument+RenderedText.swift
//
// The text RichTextGtkView shows for a document, without GTK: for a host that searches documents it has not drawn, or
// off the main thread. The same rules as RichTextGtkBuilder, which adds the layout; its tests compare the two, so a
// change of the text there needs the same change here.

extension RichTextDocument {
    /// The text a RichTextGtkView shows for this document, every character in its place: a range RichTextSearch finds
    /// in it is a range of the view's buffer. An image is U+FFFC. The theme changes no text.
    public var renderedText: String {
        var writer = RenderedTextWriter()
        writer.append(blocks)
        return writer.finished()
    }
}

private struct RenderedTextWriter {
    // Scalars, not characters: a line break after a "\r" would join it as one character.
    private var text = String.UnicodeScalarView()
    // Whether the text ends with a spacer line, the space after a code card or a rule.
    private var endsWithSpacer = false

    /// The text without the line break after the last block, and without a spacer line after it.
    func finished() -> String {
        var text = text
        if endsWithSpacer {
            text.removeLast(2)
        }
        if text.last == "\n" {
            text.removeLast()
        }
        return String(text)
    }

    mutating func append(_ blocks: [RichTextBlock]) {
        for block in blocks {
            append(block)
        }
    }

    private mutating func append(_ block: RichTextBlock) {
        switch block {
        case .heading(_, let inlines), .paragraph(let inlines):
            append(inlines)
            append("\n")
        case .codeBlock(_, let code):
            append(code)
            append("\n")
            appendSpacer()
        case .blockQuote(let inner):
            append(inner)
        case .list(let ordered, let start, _, let items):
            for (index, item) in items.enumerated() {
                append(item, marker: ordered ? "\(start + index)." : "\u{2022}")
            }
        case .thematicBreak:
            appendSpacer()
            append(" \n")
            appendSpacer()
        case .table(let headers, _, let rows):
            let columns = max(headers.count, rows.map(\.count).max() ?? 0)
            guard columns > 0 else {
                return
            }
            for cells in [headers] + rows {
                for column in 0..<columns {
                    append("\t")
                    append(column < cells.count ? cells[column] : [])
                }
                append("\n")
            }
        }
    }

    // A list item: its marker goes on its first paragraph, or on a line of its own after an item without one.
    private mutating func append(_ item: [RichTextBlock], marker: String) {
        var markerUsed = false
        for block in item {
            if case .paragraph(let inlines) = block, !markerUsed {
                markerUsed = true
                appendLine(marker: marker, inlines)
            } else {
                append(block)
            }
        }
        if !markerUsed {
            appendLine(marker: marker, [])
        }
    }

    private mutating func appendLine(marker: String, _ inlines: [RichTextInline]) {
        append(marker)
        append("\t")
        append(inlines)
        append("\n")
    }

    private mutating func append(_ inlines: [RichTextInline]) {
        for inline in inlines {
            switch inline {
            case .text(let string), .code(let string):
                append(string)
            case .lineBreak:
                append("\u{2028}")
            case .image:
                append("\u{FFFC}")
            case .emphasis(let children), .strong(let children), .strikethrough(let children), .link(let children, _):
                append(children)
            }
        }
    }

    private mutating func appendSpacer() {
        append(" \n")
        endsWithSpacer = true
    }

    private mutating func append(_ string: String) {
        guard !string.isEmpty else {
            return
        }
        // A NUL would end the buffer's text: U+FFFD takes its place there.
        text.append(contentsOf: string.unicodeScalars.lazy.map { $0 == "\u{0}" ? "\u{FFFD}" : $0 })
        endsWithSpacer = false
    }
}
