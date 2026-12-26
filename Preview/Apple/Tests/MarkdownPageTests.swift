import RichText
import SwiftUI
import XCTest

@MainActor
final class MarkdownPageTests: XCTestCase {
    /// The page in a window that is never on the screen, laid out.
    private func window(_ markdown: String, isCut: Bool = false, width: CGFloat = 820) -> NSWindow {
        let file = MarkdownFile(data: Data(markdown.utf8))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 900), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MarkdownPage(file.document(at: nil), isCut: isCut, showsLocalImages: false))
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        return window
    }

    private func textViews(in view: NSView?) -> [NSTextView] {
        guard let view else {
            return []
        }
        return ((view as? NSTextView).map { [$0] } ?? []) + view.subviews.flatMap { textViews(in: $0) }
    }

    func testTheWholeDocumentIsOneSelectableText() throws {
        let window = window("# Title\n\nSome *text*.\n\n| A | B |\n|---|---|\n| one | two |\n\n```swift\nlet a = 1\n```\n")
        let views = textViews(in: window.contentView)
        XCTAssertEqual(views.count, 1)
        let text = try XCTUnwrap(views.first)
        XCTAssertTrue(text.isSelectable)
        XCTAssertFalse(text.isEditable)
        text.selectAll(nil)
        XCTAssertEqual(text.selectedRange().length, text.string.utf16.count)
        for part in ["Title", "Some text.", "two", "let a = 1"] {
            XCTAssertTrue(text.string.contains(part), part)
        }
        XCTAssertLessThanOrEqual(text.frame.width, 860)
    }

    /// With PREVIEW_PICTURE naming a PNG file and PREVIEW_MARKDOWN a Markdown file, draws that file there, to look at.
    func testPicture() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let picture = environment["PREVIEW_PICTURE"], let markdown = environment["PREVIEW_MARKDOWN"] else {
            throw XCTSkip("PREVIEW_PICTURE and PREVIEW_MARKDOWN are not set")
        }
        let window = window(try String(contentsOfFile: markdown, encoding: .utf8), isCut: true)
        let view = try XCTUnwrap(window.contentView)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: picture))
    }
}
