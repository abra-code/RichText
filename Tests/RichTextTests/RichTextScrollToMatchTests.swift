// Tests/RichTextTests/RichTextScrollToMatchTests.swift
//
// RichText.scrollsToCurrentMatch: a new current match is scrolled into view in the enclosing SwiftUI
// ScrollView, on both engines; without the modifier nothing scrolls; and the reporter reveals a match once,
// not again when the same match is measured at another width.

import XCTest
import SwiftUI
@testable import RichText

#if canImport(AppKit)
import AppKit

@MainActor
final class RichTextScrollToMatchTests: XCTestCase {

    private let markdown = (1...80).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n")
        + "\n\nThe needle is here."

    func testTextKit1ScrollsANewMatchIntoView() {
        let result = scroll(engine: .textKit1, reveals: true)
        XCTAssertTrue(result.visible.contains(result.match), "\(result.match) in \(result.visible)")
    }

    func testTextKit2ScrollsANewMatchIntoView() {
        let result = scroll(engine: .textKit2, reveals: true)
        XCTAssertTrue(result.visible.contains(result.match), "\(result.match) in \(result.visible)")
    }

    func testWithoutTheModifierNothingScrolls() {
        XCTAssertEqual(scroll(engine: .textKit1, reveals: false).visible.minY, 0)
        XCTAssertEqual(scroll(engine: .textKit2, reveals: false).visible.minY, 0)
    }

    func testTheReporterRevealsAMatchOnceAcrossWidths() {
        let reporter = RichTextMatchFrameReporter()
        var revealed: [CGRect] = []
        reporter.reveal = { revealed.append($0) }
        let range = NSRange(location: 3, length: 2)
        for width: CGFloat in [300, 320] {
            reporter.schedule({ (range, width, 10, 0, { CGRect(x: 0, y: width, width: 10, height: 10) }) },
                              report: { _ in })
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        XCTAssertEqual(revealed.count, 1, "the same match at another width is not revealed again")
        let other = NSRange(location: 7, length: 2)
        reporter.schedule({ (other, 320, 10, 0, { CGRect(x: 0, y: 1, width: 10, height: 10) }) }, report: { _ in })
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(revealed.count, 2, "a different match is revealed")
    }

    func testTheReporterDoesNotRevealAMatchAgainAfterAWidthZeroPass() {
        let reporter = RichTextMatchFrameReporter()
        var revealed = 0
        reporter.reveal = { _ in revealed += 1 }
        let range = NSRange(location: 3, length: 2)
        for width: CGFloat in [300, 0, 300] {
            reporter.schedule({ (range, width, 10, 0, { CGRect(x: 0, y: 1, width: 10, height: 10) }) }, report: { _ in })
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        XCTAssertEqual(revealed, 1, "a container that had no width for a moment does not make the match new")
    }

    func testTheReporterRevealsAMatchWhoseFirstMeasurementHadNoFrame() {
        let reporter = RichTextMatchFrameReporter()
        var revealed = 0
        reporter.reveal = { _ in revealed += 1 }
        let range = NSRange(location: 30, length: 2)
        // The match lies past the text at first (no frame), then the text grows to hold it.
        for (length, frame) in [(10, CGRect?.none), (40, CGRect(x: 0, y: 1, width: 10, height: 10))] {
            reporter.schedule({ (range, 300, length, 0, { frame }) }, report: { _ in })
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        XCTAssertEqual(revealed, 1, "the match is revealed once it has a frame")
    }

    /// Hosts a ScrollView with the document and the needle as the current match, and returns the visible part
    /// of the text view and the match frame the view reported, both in the text view coordinates.
    private func scroll(engine: RichTextEngine, reveals: Bool) -> (visible: CGRect, match: CGRect) {
        let attributed = RichTextAttributedString.make(RichTextDocument(markdown: markdown), engine: engine)
        let needle = (attributed.string as NSString).range(of: "needle")
        XCTAssertNotEqual(needle.location, NSNotFound)
        let highlights = RichTextHighlights(ranges: [needle], current: 0)
        let size = CGSize(width: 400, height: 300)
        let reported = Reported()
        let view = ScrollView {
            RichText(attributed: attributed, engine: engine)
                .findHighlights(highlights)
                .scrollsToCurrentMatch(reveals)
                .overlayPreferenceValue(RichTextCurrentMatchAnchorKey.self) { anchor in
                    GeometryReader { proxy in
                        Color.clear.onAppear { reported.frame = anchor.map { proxy[$0] } }
                            .onChange(of: anchor.map { proxy[$0] }) { reported.frame = $0 }
                    }
                }
        }
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        defer { window.orderOut(nil) }
        window.contentView = hosting
        window.orderBack(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.0))

        func textView(in view: NSView) -> NSTextView? {
            if let found = view as? NSTextView {
                return found
            }
            for sub in view.subviews {
                if let found = textView(in: sub) {
                    return found
                }
            }
            return nil
        }
        guard let textView = textView(in: hosting) else {
            XCTFail("no text view")
            return (.null, .zero)
        }
        if reveals {
            XCTAssertNotNil(reported.frame, "the match frame is reported")
        }
        return (textView.visibleRect, reported.frame ?? .zero)
    }
}

#elseif canImport(UIKit)
import UIKit

@MainActor
final class RichTextScrollToMatchTests: XCTestCase {

    private let markdown = (1...80).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n")
        + "\n\nThe needle is here."

    func testTextKit1ScrollsANewMatchIntoView() {
        let result = scroll(engine: .textKit1, reveals: true)
        XCTAssertTrue(result.visible.contains(result.match), "\(result.match) in \(result.visible)")
    }

    func testTextKit2ScrollsANewMatchIntoView() {
        let result = scroll(engine: .textKit2, reveals: true)
        XCTAssertTrue(result.visible.contains(result.match), "\(result.match) in \(result.visible)")
    }

    func testWithoutTheModifierNothingScrolls() {
        XCTAssertEqual(scroll(engine: .textKit1, reveals: false).visible.minY, 0, accuracy: 1)
        XCTAssertEqual(scroll(engine: .textKit2, reveals: false).visible.minY, 0, accuracy: 1)
    }

    /// Hosts a ScrollView with the document and the needle as the current match, and returns the part of the
    /// text view inside the scroller and the match frame, both in the text view coordinates.
    private func scroll(engine: RichTextEngine, reveals: Bool) -> (visible: CGRect, match: CGRect) {
        let attributed = RichTextAttributedString.make(RichTextDocument(markdown: markdown), engine: engine)
        let needle = (attributed.string as NSString).range(of: "needle")
        XCTAssertNotEqual(needle.location, NSNotFound)
        let reported = Reported()
        let view = ScrollView {
            RichText(attributed: attributed, engine: engine)
                .findHighlights(RichTextHighlights(ranges: [needle], current: 0))
                .scrollsToCurrentMatch(reveals)
                .overlayPreferenceValue(RichTextCurrentMatchAnchorKey.self) { anchor in
                    GeometryReader { proxy in
                        Color.clear.onAppear { reported.frame = anchor.map { proxy[$0] } }
                            .onChange(of: anchor.map { proxy[$0] }) { reported.frame = $0 }
                    }
                }
        }
        let controller = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 400))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.5))

        func find<T: UIView>(_ type: T.Type, in view: UIView, where test: (T) -> Bool = { _ in true }) -> T? {
            if let found = view as? T, test(found) {
                return found
            }
            for sub in view.subviews {
                if let found = find(type, in: sub, where: test) {
                    return found
                }
            }
            return nil
        }
        guard let textView = find(UITextView.self, in: window),
              let scroller = find(UIScrollView.self, in: window, where: { !($0 is UITextView) }) else {
            XCTFail("no text view or scroller")
            return (.null, .zero)
        }
        if reveals {
            XCTAssertNotNil(reported.frame, "the match frame is reported")
        }
        let visible = scroller.convert(scroller.bounds.inset(by: scroller.adjustedContentInset), to: textView)
        return (visible, reported.frame ?? .zero)
    }
}
#endif

@MainActor
private final class Reported {
    var frame: CGRect?
}
