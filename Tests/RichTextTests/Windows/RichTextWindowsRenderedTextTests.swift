// Tests/RichTextTests/Windows/RichTextWindowsRenderedTextTests.swift
//
// RichTextDocument.renderedText on Windows. The view is in ActionUI's RichText add-on, so its text is written out here.

import XCTest
@testable import RichText

final class RichTextWindowsRenderedTextTests: XCTestCase {

    // Compared by UTF-16 unit: Swift's == takes canonically equivalent strings as equal, whose offsets differ.
    private func assertText(_ markdown: String, _ expected: String, line: UInt = #line) {
        assertText(RichTextDocument(markdown: markdown), expected, line: line)
    }

    private func assertText(_ document: RichTextDocument, _ expected: String, line: UInt = #line) {
        let text = document.renderedText
        XCTAssertEqual(Array(text.utf16), Array(expected.utf16), text.debugDescription, line: line)
    }

    func testParagraphsHeadingsAndQuotes() {
        assertText("", "")
        assertText("# Title\n\nSome *emphasis*, **strong** and `code`.\n\n> quoted\n>\n> again",
                   "Title\nSome emphasis, strong and code.\nquoted\nagain")
        assertText("one\\\ntwo", "one\ntwo")
        assertText("e\u{301} \u{1F468}\u{200D}\u{1F469}", "e\u{301} \u{1F468}\u{200D}\u{1F469}")
    }

    func testAnImageIsOneCharacterAndALinkIsPlainText() {
        assertText("a ![cat](c.png) b", "a \u{FFFC} b")
        assertText("[a *b* ![cat](c.png)](https://example.com)", "a b cat")
    }

    func testCodeEndsWithoutALineBreakAndARuleIsASpace() {
        assertText("```swift\nlet a = 1\n\nlet b = 2\n```\n\nafter", "let a = 1\n\nlet b = 2\nafter")
        assertText("before\n\n---\n\nafter", "before\n\u{00A0}\nafter")
    }

    func testListMarkers() {
        assertText("- one\n- two\n  1. in\n\n5. five", "\u{2022} one\n\u{2022} two\n1. in\n5. five")
        assertText("- ```\n  code\n  ```", "\u{2022}\ncode")
    }

    func testATableHasAnElementBeforeEachCell() {
        assertText("| a | b |\n|---|---|\n| c | |\n\nafter", "\u{FFFC}a \u{FFFC}b\n\u{FFFC}c \u{FFFC}\nafter")
        assertText(.init(blocks: [.table(headers: [[.text("a")]], alignments: [], rows: [[[.text("b")], [.text("c")]], []])]),
                   "\u{FFFC}a \u{FFFC}\n\u{FFFC}b \u{FFFC}c\n\u{FFFC} \u{FFFC}")
        assertText(.init(blocks: [.table(headers: [], alignments: [], rows: [])]), "")
    }

    func testAParagraphWithNothingInItGivesNoNewline() {
        let a = RichTextBlock.paragraph([.text("a")])
        let b = RichTextBlock.paragraph([.text("b")])
        assertText(.init(blocks: [a, .paragraph([]), .codeBlock(language: nil, code: "\n"), b]), "a\nb")
        // An empty run is something.
        assertText(.init(blocks: [a, .paragraph([.text("")]), b]), "a\n\nb")
    }

    func testANulEndsItsRun() {
        // The shim takes each run as a C string; code is a run per line.
        assertText(.init(blocks: [.paragraph([.text("a\u{0}b"), .text("c")])]), "ac")
        assertText(.init(blocks: [.paragraph([.text("\u{0}")]), .paragraph([.text("d")])]), "\nd")
        assertText(.init(blocks: [.codeBlock(language: nil, code: "x\u{0}y\nz")]), "x\nz")
    }
}
