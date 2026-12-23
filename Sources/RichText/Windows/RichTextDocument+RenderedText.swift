// Sources/RichText/Windows/RichTextDocument+RenderedText.swift
//
// The text ActionUI's RichText element shows for a document on Windows, without WinUI: for a host that searches
// documents it has not drawn, or off the main thread. The renderer is in ActionUI's RichText add-on
// (RichTextWinUIBuilder, one WinUI RichTextBlock), so a change of the text there needs the same change here.

extension RichTextDocument {
    /// The text ActionUI's RichText element searches for this document: every character in its place, a new paragraph
    /// and a line break as a newline. An image is U+FFFC, and so is the spacer that places each table cell (after a
    /// plain space between two cells). The theme changes no text.
    ///
    /// A range RichTextSearch finds in it (UTF-16) is a range of that text. A WinUI TextHighlighter counts neither the
    /// newline between two paragraphs nor the U+FFFC of an image or a cell, so a host that highlights a range leaves
    /// them out of its positions, as the element does.
    public var renderedText: String {
        var writer = RenderedTextWriter()
        writer.append(blocks)
        return writer.text
    }
}

private struct RenderedTextWriter {
    private(set) var text = ""
    private var isEmpty = true
    // Whether a paragraph began and nothing is in it yet. One that stays empty gives no newline.
    private var startsParagraph = false

    mutating func append(_ blocks: [RichTextBlock]) {
        for block in blocks {
            append(block)
        }
    }

    private mutating func append(_ block: RichTextBlock) {
        switch block {
        case .heading(_, let inlines), .paragraph(let inlines):
            startsParagraph = true
            append(inlines)
        case .codeBlock(_, let code):
            startsParagraph = true
            appendCode(code)
        case .blockQuote(let inner):
            append(inner)
        case .list(let ordered, let start, _, let items):
            for (index, item) in items.enumerated() {
                append(item, marker: ordered ? "\(start + index)." : "\u{2022}")
            }
        case .thematicBreak:
            startsParagraph = true
            append("\u{00A0}")
        case .table(let headers, _, let rows):
            let columns = max(headers.count, rows.map(\.count).max() ?? 0)
            guard columns > 0 else {
                return
            }
            for cells in [headers] + rows {
                startsParagraph = true
                for column in 0..<columns {
                    // The space between two cells, and the element that places the cell.
                    append(column > 0 ? " \u{FFFC}" : "\u{FFFC}")
                    append(column < cells.count ? cells[column] : [])
                }
            }
        }
    }

    // Code, line by line, without the line break at its end.
    private mutating func appendCode(_ code: String) {
        var lines = code.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.count > 1, lines.last?.isEmpty == true {
            lines.removeLast()
        }
        for (index, line) in lines.enumerated() {
            if index > 0 {
                append("\n")
            }
            if !line.isEmpty {
                append(String(line))
            }
        }
    }

    // A list item: its marker goes on its first block when that is a paragraph, else on a paragraph of its own.
    private mutating func append(_ item: [RichTextBlock], marker: String) {
        startsParagraph = true
        if case .paragraph(let inlines)? = item.first {
            append(marker + " ")
            append(inlines)
            append(Array(item.dropFirst()))
        } else {
            append(marker)
            append(item)
        }
    }

    private mutating func append(_ inlines: [RichTextInline]) {
        for inline in inlines {
            switch inline {
            case .text(let string), .code(let string):
                append(string)
            case .emphasis(let children), .strong(let children), .strikethrough(let children):
                append(children)
            case .link(let children, _):
                // One run of plain text: an image in it is its alternative text, a line break is a space.
                append(children.plainText)
            case .image:
                append("\u{FFFC}")
            case .lineBreak:
                append("\n")
            }
        }
    }

    // A piece of the paragraph's text; an empty one counts as text of its paragraph.
    private mutating func append(_ string: String) {
        if startsParagraph, !isEmpty {
            text += "\n"
        }
        startsParagraph = false
        isEmpty = false
        // WinUI gets a run as a C string, which a NUL ends.
        text.unicodeScalars.append(contentsOf: string.unicodeScalars.prefix { $0 != "\u{0}" })
    }
}
