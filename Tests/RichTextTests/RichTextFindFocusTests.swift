// Tests/RichTextTests/RichTextFindFocusTests.swift
//
// The find keys belong to the document: RichText.find(_:) tells the controller when the keyboard focus enters
// and leaves the text view, on both engines, and findKeysActive follows it (and the bar field focus).

import XCTest
import SwiftUI
@testable import RichText

#if canImport(AppKit)
import AppKit
typealias FocusTestView = NSView
#elseif canImport(UIKit)
import UIKit
typealias FocusTestView = UIView
#endif

private final class FocusTestModel: ObservableObject {
    @Published var showsDocument = true
}

// A document the test can take out of the view tree, under a find bar.
private struct FocusTestHost: View {
    @ObservedObject var model: FocusTestModel
    @ObservedObject var controller: RichTextFindController
    let attributed: NSAttributedString
    let engine: RichTextEngine

    var body: some View {
        VStack {
            if model.showsDocument {
                RichText(attributed: attributed, engine: engine).find(controller)
            }
            Spacer()
        }
        .richTextFindBar(controller)
    }
}

@MainActor
private func firstTextView(in view: FocusTestView) -> FocusTestView? {
    #if canImport(AppKit)
    if view is NSTextView { return view }
    #elseif canImport(UIKit)
    if view is UITextView { return view }
    #endif
    for sub in view.subviews {
        if let found = firstTextView(in: sub) {
            return found
        }
    }
    return nil
}

@MainActor
final class RichTextFindFocusTests: XCTestCase {

    func testTextKit1DocumentFocusReachesTheController() {
        checkFocus(engine: .textKit1)
    }

    func testTextKit2DocumentFocusReachesTheController() {
        checkFocus(engine: .textKit2)
    }

    // A focused document taken out of the view tree must give up the find keys: AppKit does not resign a
    // first responder that leaves the window.
    func testRemovingTheFocusedDocumentClearsTheDocumentFocus() {
        for engine in [RichTextEngine.textKit1, .textKit2] {
            let controller = RichTextFindController()
            let model = FocusTestModel()
            let attributed = RichTextAttributedString.make(RichTextDocument(markdown: "Find a fox."), engine: engine)
            let view = FocusTestHost(model: model, controller: controller, attributed: attributed, engine: engine)
            let size = CGSize(width: 320, height: 200)
            #if canImport(AppKit)
            let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            hosting.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled],
                                  backing: .buffered, defer: false)
            window.contentView = hosting
            window.orderBack(nil)
            #elseif canImport(UIKit)
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.rootViewController = UIHostingController(rootView: view)
            window.makeKeyAndVisible()
            #endif
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
            #if canImport(AppKit)
            guard let document = firstTextView(in: hosting) else {
                window.orderOut(nil)
                return XCTFail("no text view (\(engine))")
            }
            XCTAssertTrue(window.makeFirstResponder(document))
            #elseif canImport(UIKit)
            guard let document = firstTextView(in: window) else {
                window.isHidden = true
                return XCTFail("no text view (\(engine))")
            }
            XCTAssertTrue(document.becomeFirstResponder())
            #endif
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            XCTAssertTrue(controller.documentHasFocus, "focus in the document (\(engine))")
            model.showsDocument = false
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
            XCTAssertFalse(controller.documentHasFocus, "the document left with the focus (\(engine))")
            XCTAssertFalse(controller.findKeysActive, "\(engine)")
            #if canImport(AppKit)
            window.orderOut(nil)
            #elseif canImport(UIKit)
            window.isHidden = true
            #endif
        }
    }

    func testFindKeysAreActiveWithTheDocumentOrTheBarFocused() {
        let controller = RichTextFindController()
        XCTAssertFalse(controller.findKeysActive)
        controller.documentHasFocus = true
        XCTAssertTrue(controller.findKeysActive)
        controller.documentHasFocus = false
        controller.barHasFocus = true
        XCTAssertTrue(controller.findKeysActive)
        controller.barHasFocus = false
        XCTAssertFalse(controller.findKeysActive)
    }

    private func checkFocus(engine: RichTextEngine) {
        let controller = RichTextFindController()
        let attributed = RichTextAttributedString.make(RichTextDocument(markdown: "Find a fox in this text."), engine: engine)
        let view = RichText(attributed: attributed, engine: engine).find(controller).richTextFindBar(controller)
        let size = CGSize(width: 320, height: 200)
        #if canImport(AppKit)
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled],
                              backing: .buffered, defer: false)
        defer { window.orderOut(nil) }
        window.contentView = hosting
        window.orderBack(nil)
        #elseif canImport(UIKit)
        let controllerView = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = controllerView
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        #endif
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        XCTAssertFalse(controller.documentHasFocus, "no focus at first")

        func textView(in view: FocusTestView) -> FocusTestView? {
            #if canImport(AppKit)
            if view is NSTextView { return view }
            #elseif canImport(UIKit)
            if view is UITextView { return view }
            #endif
            for sub in view.subviews {
                if let found = textView(in: sub) {
                    return found
                }
            }
            return nil
        }
        #if canImport(AppKit)
        guard let document = textView(in: hosting) else {
            return XCTFail("no text view")
        }
        XCTAssertTrue(window.makeFirstResponder(document))
        #elseif canImport(UIKit)
        guard let document = textView(in: window) else {
            return XCTFail("no text view")
        }
        XCTAssertTrue(document.becomeFirstResponder())
        #endif
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertTrue(controller.documentHasFocus, "focus in the document")
        XCTAssertTrue(controller.findKeysActive)

        #if canImport(AppKit)
        XCTAssertTrue(window.makeFirstResponder(nil))
        #elseif canImport(UIKit)
        XCTAssertTrue(document.resignFirstResponder())
        #endif
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertFalse(controller.documentHasFocus, "focus left the document")
        XCTAssertFalse(controller.findKeysActive)
    }
}
