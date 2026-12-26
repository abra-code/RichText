import RichText
import XCTest

final class MarkdownFileTests: XCTestCase {
    private func file(_ bytes: [UInt8], limit: Int = 1000) -> MarkdownFile {
        MarkdownFile(data: Data(bytes), limit: limit)
    }

    func testEncodings() {
        XCTAssertEqual(file(Array("# Za\u{17C}\u{F3}\u{142}\u{107}".utf8)).text, "# Za\u{17C}\u{F3}\u{142}\u{107}")
        XCTAssertEqual(file([0xEF, 0xBB, 0xBF] + Array("# A".utf8)).text, "# A", "no byte order mark, or the heading is lost")
        XCTAssertEqual(file([0xFF, 0xFE, 0x23, 0, 0x20, 0, 0x7C, 0x01]).text, "# \u{17C}")
        XCTAssertEqual(file([0xFE, 0xFF, 0, 0x23, 0, 0x20, 0x01, 0x7C]).text, "# \u{17C}")
        XCTAssertEqual(file([0x63, 0x61, 0x66, 0xE9]).text, "caf\u{E9}")
        XCTAssertEqual(file([]).text, "")
        // Every byte Windows-1252 defines, as Foundation reads it.
        let defined = (0x01...0xFF).filter { ![0x81, 0x8D, 0x8F, 0x90, 0x9D].contains($0) }.map { UInt8($0) }
        XCTAssertEqual(file(defined).text, String(data: Data(defined), encoding: .windowsCP1252))
        XCTAssertEqual(file([0x81, 0xE9]).text, "\u{81}\u{E9}")
    }

    func testALargeFileIsCutAtALineEnd() {
        XCTAssertEqual(file(Array("one\ntwo\n".utf8), limit: 8), file(Array("one\ntwo\n".utf8)), "exactly the limit is whole")
        let cut = file(Array("one\ntwo\nthree".utf8), limit: 10)
        XCTAssertEqual(cut.text, "one\ntwo\n")
        XCTAssertTrue(cut.isCut)
        XCTAssertEqual(file([0xFF, 0xFE] + Array("a\r\nbcd".utf16).flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }, limit: 11).text, "a\r\n")
        // A cut inside a surrogate pair.
        XCTAssertEqual(file([0xFF, 0xFE, 0x61, 0, 0x0A, 0, 0x3D, 0xD8, 0x00, 0xDE], limit: 8).text, "a\n")
        XCTAssertEqual(file([0xFE, 0xFF, 0, 0x61, 0, 0x0A, 0xD8, 0x3D, 0xDE, 0x00], limit: 8).text, "a\n")
        XCTAssertEqual(file([0xFF, 0xFE, 0x61, 0, 0x3D, 0xD8, 0x62, 0]).text, "a\u{FFFD}b")
    }

    func testOneLongLineIsCutBetweenCharacters() {
        let bytes = Array("a\u{17C}\u{1F600}b".utf8)   // 1, 2, 4 and 1 bytes
        XCTAssertEqual((1...8).map { file(bytes, limit: $0).text }, [
            "a", "a", "a\u{17C}", "a\u{17C}", "a\u{17C}", "a\u{17C}", "a\u{17C}\u{1F600}", "a\u{17C}\u{1F600}b",
        ])
    }

    func testReadsTheFileAndResolvesItsImages() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("read me.md")
        try Data("![a](pic.png)\nmore".utf8).write(to: url)
        let read = try MarkdownFile(contentsOf: url, limit: 15)
        XCTAssertEqual(read.text, "![a](pic.png)\n")
        XCTAssertTrue(read.isCut)
        XCTAssertEqual(read.document(at: url).blocks,
                       [.paragraph([.image(alt: "a", url: folder.appendingPathComponent("pic.png").absoluteString)])])
    }
}
