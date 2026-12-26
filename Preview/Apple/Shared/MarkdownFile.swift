// Preview/Apple/Shared/MarkdownFile.swift
//
// The text of a Markdown file for the viewer and its Quick Look extension: decoded, and cut when the file is large, since
// the whole document is laid out before it shows.

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import RichText

struct MarkdownFile: Equatable, Sendable {
    /// Bytes of a file that are shown.
    static let sizeLimit = 2 * 1024 * 1024

    var text: String
    /// Whether the end of the file was left out.
    var isCut: Bool

    #if !canImport(FoundationEssentials)
    /// Reads at most `limit` bytes of the file at `url`.
    init(contentsOf url: URL, limit: Int = MarkdownFile.sizeLimit) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        // One more than is shown tells whether there is more.
        self.init(data: try handle.read(upToCount: limit + 1) ?? Data(), limit: limit)
    }
    #endif

    /// UTF-8, UTF-16 with a byte order mark, else Windows-1252, which any bytes are.
    init(data: Data, limit: Int = MarkdownFile.sizeLimit) {
        isCut = data.count > limit
        let shown = data.prefix(limit)
        if shown.starts(with: [0xFF, 0xFE]) || shown.starts(with: [0xFE, 0xFF]) {
            let whole = shown.prefix(shown.count / 2 * 2)
            // Foundation refuses a lone surrogate, which a cut can leave at the end.
            let decoded = String(data: whole, encoding: .utf16) ?? Self.lossyUTF16(whole)
            text = isCut ? Self.wholeLines(decoded) : decoded
            return
        }
        let lines = isCut ? Self.wholeLines(shown) : shown
        let decoded = String(data: lines, encoding: .utf8) ?? Self.windows1252(lines)
        text = decoded.hasPrefix("\u{FEFF}") ? String(decoded.dropFirst()) : decoded
    }

    /// The parsed document, relative image paths resolved against the file's own folder.
    func document(at url: URL?) -> RichTextDocument {
        let document = RichTextDocument(markdown: text)
        return url.map { document.resolvingImageURLs(against: $0) } ?? document
    }

    /// UTF-16 after its byte order mark, with U+FFFD for a lone surrogate.
    private static func lossyUTF16(_ data: Data) -> String {
        let bigEndian = data.starts(with: [0xFE, 0xFF])
        let bytes = Array(data.dropFirst(2))
        let units = stride(from: 0, to: bytes.count - 1, by: 2).map { index in
            bigEndian ? UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1]) : UInt16(bytes[index + 1]) << 8 | UInt16(bytes[index])
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// FoundationEssentials cannot read Windows-1252. The bytes it leaves undefined become control characters, as in browsers.
    private static func windows1252(_ data: Data) -> String {
        let from0x80: [UInt16] = [
            0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
            0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178,
        ]
        let units = data.map { byte in
            (0x80...0x9F).contains(byte) ? from0x80[Int(byte) - 0x80] : UInt16(byte)
        }
        return String(decoding: units, as: UTF16.self)
    }

    private static func wholeLines(_ data: Data) -> Data {
        if let newline = data.lastIndex(of: 0x0A) {
            return data[...newline]
        }
        // One long line: not in the middle of a UTF-8 character, which has at most 4 bytes.
        for dropped in 0..<4 where String(data: data.dropLast(dropped), encoding: .utf8) != nil {
            return data.dropLast(dropped)
        }
        return data
    }

    private static func wholeLines(_ text: String) -> String {
        // "\r\n" is one Character, so not lastIndex(of: "\n").
        guard let newline = text.lastIndex(where: \.isNewline) else {
            return text
        }
        return String(text[...newline])
    }
}
