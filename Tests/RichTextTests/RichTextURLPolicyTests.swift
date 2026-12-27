// Tests/RichTextTests/RichTextURLPolicyTests.swift

import XCTest
@testable import RichText

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

final class RichTextURLPolicyTests: XCTestCase {

    // MARK: - Policy allow-lists

    func testAllowedLinkSchemes() {
        XCTAssertNotNil(RichTextURLPolicy.allowedLink("https://example.com"))
        XCTAssertNotNil(RichTextURLPolicy.allowedLink("http://example.com"))
        XCTAssertNotNil(RichTextURLPolicy.allowedLink("mailto:a@b.com"))
        XCTAssertNotNil(RichTextURLPolicy.allowedLink("tel:+15551234567"))
    }

    func testRejectedLinkSchemes() {
        XCTAssertNil(RichTextURLPolicy.allowedLink("javascript:alert(1)"))
        XCTAssertNil(RichTextURLPolicy.allowedLink("JavaScript:alert(1)"), "scheme match must be case-insensitive")
        XCTAssertNil(RichTextURLPolicy.allowedLink("file:///etc/passwd"))
        XCTAssertNil(RichTextURLPolicy.allowedLink("data:text/html,<b>hi</b>"))
        XCTAssertNil(RichTextURLPolicy.allowedLink("/relative/path"), "a scheme-less/relative link is rejected")
    }

    func testAllowedImageSchemes() {
        XCTAssertTrue(RichTextURLPolicy.allowsImage(URL(string: "https://x.test/y.png")!))
        XCTAssertTrue(RichTextURLPolicy.allowsImage(URL(string: "http://x.test/y.png")!))
        XCTAssertTrue(RichTextURLPolicy.allowsImage(URL(string: "data:image/png;base64,AAAA")!))
        XCTAssertTrue(RichTextURLPolicy.allowsImage(URL(string: "file:///Users/me/notes/a.png")!), "local images load")
        XCTAssertTrue(RichTextURLPolicy.allowsImage(URL(string: "FILE:///a.png")!), "schemes are case-insensitive")
    }

    /// Windows opens these from another computer, with the user's sign-in.
    private static let onServer = [
        "file://server/share/a.png", "FILE://SERVER/share/a.png", "file://server/C:/a.png", "file://192.0.2.1/share/a.png",
        "file://localhost.example/share/a.png", "file://%6Cocalhost/share/a.png",
        "file:////server/share/a.png", "file://///server/share/a.png", "file://localhost//server/share/a.png",
        "file:///%5Cserver/share/a.png", "file:///%5C%5Cserver/share/a.png", "file:////%3F/UNC/server/share/a.png",
        "file://server@SSL/share/a.png", "file:%5C%5Cserver/share/a.png", "file:%2F%2Fserver/share/a.png",
        "file:////./UNC/server/share/a.png", "file:///%3F%3F/UNC/server/share/a.png", "file:///%5C%3F%3F%5CUNC/server/share/a.png",
    ]
    private static let onThisComputer = [
        "file:///C:/Users/me/a.png", "file://localhost/C:/Users/me/a.png", "file://LOCALHOST/a.png", "file:///a.png",
        "file:///Users/me/?/a.png", "file:///C:/a//b.png", "file:a.png", "file:///",
    ]

    func testWhichFilesAreOnAnotherComputer() throws {
        for string in Self.onServer {
            let url = try XCTUnwrap(URL(string: string), string)
            XCTAssertTrue(RichTextURLPolicy.namesFileOnServer(url), string)
        }
        for string in Self.onThisComputer {
            let url = try XCTUnwrap(URL(string: string), string)
            XCTAssertFalse(RichTextURLPolicy.namesFileOnServer(url), string)
        }
    }

    func testAFileOnAnotherComputerIsRemoteOnWindows() throws {
        #if os(Windows)
        let isRemote = true
        #else
        let isRemote = false   // read as a path of this computer
        #endif
        for string in Self.onServer {
            let url = try XCTUnwrap(URL(string: string), string)
            XCTAssertEqual(RichTextURLPolicy.isRemoteImage(url), isRemote, string)
            XCTAssertEqual(RichTextURLPolicy.isLocalImage(url), !isRemote, string)
        }
        for string in Self.onThisComputer {
            let url = try XCTUnwrap(URL(string: string), string)
            XCTAssertFalse(RichTextURLPolicy.isRemoteImage(url), string)
            XCTAssertTrue(RichTextURLPolicy.isLocalImage(url), string)
        }
        func text(_ string: String, _ hold: RichTextImageHold = .awaitingClick) throws -> String {
            RichTextImagePlaceholder.label(alt: "a", url: try XCTUnwrap(URL(string: string)), failed: false, hold: hold, action: "Click")
        }
        XCTAssertEqual(try text("file://server/share/a.png", .off), isRemote ? "a\nNot loaded: a file on server" : "a\nNot loaded: a local file")
        XCTAssertEqual(try text("https://a.example/a.png", .off), "a\nNot loaded from a.example: remote images are off")
        XCTAssertEqual(try text("file://server/share/a.png"), isRemote ? "a\nClick to load from server" : "a\nClick to load the local file")
        XCTAssertEqual(try text("file:////server/share/a.png"),
                       isRemote ? "a\nClick to load from another computer" : "a\nClick to load the local file")
        XCTAssertEqual(try text("file:///C:/a.png"), "a\nClick to load the local file")
    }

    func testRejectedImageSchemes() {
        XCTAssertFalse(RichTextURLPolicy.allowsImage(URL(string: "img/a.png")!),
                       "a relative path is resolved by the caller first (resolvingImageURLs), never guessed")
        XCTAssertFalse(RichTextURLPolicy.allowsImage(URL(string: "javascript:alert(1)")!))
    }

    // MARK: - Render boundary (attributed string, Apple platforms)

    #if !os(Linux) && !os(Windows)
    func testJavascriptLinkIsNotTappable() {
        let doc = RichTextDocument(blocks: [.paragraph([.link(text: [.text("tap")], url: "javascript:alert(1)")])])
        let attributed = RichTextAttributedString.make(doc)
        XCTAssertTrue(attributed.string.contains("tap"), "link text must still render")
        var hasLink = false
        attributed.enumerateAttribute(.link, in: NSRange(location: 0, length: attributed.length)) { value, _, _ in
            if value != nil { hasLink = true }
        }
        XCTAssertFalse(hasLink, "javascript: target must not set a tappable .link attribute")
    }

    func testHTTPLinkIsTappable() {
        let doc = RichTextDocument(blocks: [.paragraph([.link(text: [.text("tap")], url: "https://swift.org")])])
        let attributed = RichTextAttributedString.make(doc)
        var linkURL: URL?
        attributed.enumerateAttribute(.link, in: NSRange(location: 0, length: attributed.length)) { value, _, _ in
            if let url = value as? URL { linkURL = url }
        }
        XCTAssertEqual(linkURL, URL(string: "https://swift.org"), "an allow-listed link stays tappable")
    }
    #endif
}
