// A click on a link goes through RichText's openLink action, else SwiftUI's openURL, and does nothing in a
// disabled view (macOS harness: the real view in an offscreen NSHostingView, clicked through NSTextView's own
// clicked(onLink:at:), which asks the text view's delegate).

#if os(macOS)
import XCTest
import SwiftUI
import AppKit
@testable import RichText

@MainActor
final class RichTextLinkOpeningTests: XCTestCase {
    private let markdown = "See [the **site**](https://example.com/page) now."
    private let url = URL(string: "https://example.com/page")!

    /// Hosts `view` offscreen, lets SwiftUI lay it out, then clicks the link through the text view. Fails
    /// (without clicking, so nothing opens in a browser) unless the delegate is RichText's link opener.
    private func click<V: View>(in view: V) throws {
        let hosting = NSHostingView(rootView: view.frame(width: 400))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        defer { window.orderOut(nil) }
        window.contentView = hosting
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        let textView = try XCTUnwrap(Self.textView(in: hosting))
        XCTAssertTrue(textView.delegate is RichTextLinkOpener)
        guard textView.delegate is RichTextLinkOpener else {
            return
        }
        textView.clicked(onLink: url, at: 4)
    }

    private static func textView(in view: NSView) -> NSTextView? {
        if let textView = view as? NSTextView {
            return textView
        }
        for subview in view.subviews {
            if let found = textView(in: subview) {
                return found
            }
        }
        return nil
    }

    func testTheOpenLinkActionGetsTheClickOnBothEngines() throws {
        for engine in [RichTextEngine.textKit1, .textKit2] {
            var opened: [URL] = []
            try click(in: RichText(markdown: markdown, engine: engine).openLink { opened.append($0) })
            XCTAssertEqual(opened, [url], "\(engine)")
        }
    }

    func testWithoutAnActionTheLinkOpensThroughOpenURL() throws {
        for engine in [RichTextEngine.textKit1, .textKit2] {
            var opened: [URL] = []
            try click(in: RichText(markdown: markdown, engine: engine)
                .environment(\.openURL, OpenURLAction { opened.append($0); return .handled }))
            XCTAssertEqual(opened, [url], "\(engine)")
        }
    }

    func testADisabledViewOpensNothing() throws {
        for engine in [RichTextEngine.textKit1, .textKit2] {
            var opened: [URL] = []
            try click(in: RichText(markdown: markdown, engine: engine)
                .openLink { opened.append($0) }
                .environment(\.openURL, OpenURLAction { opened.append($0); return .handled })
                .disabled(true))
            XCTAssertEqual(opened, [], "\(engine)")
        }
    }

    func testADisabledViewKeepsTheTextCursorOverItsLinks() throws {
        let hosting = NSHostingView(rootView: RichText(markdown: markdown).disabled(true).frame(width: 400))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        defer { window.orderOut(nil) }
        window.contentView = hosting
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        let textView = try XCTUnwrap(Self.textView(in: hosting))
        XCTAssertTrue(textView.linkTextAttributes?[.cursor] as? NSCursor === NSCursor.iBeam)
    }
}
#endif
