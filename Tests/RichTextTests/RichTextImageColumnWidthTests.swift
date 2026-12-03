// Tests/RichTextTests/RichTextImageColumnWidthTests.swift
//
// An inline image is shown at its natural size, a point per decoded pixel, and scaled down only when it is
// wider than the text column it is in (RichTextImageAttachment.setColumnWidth); a narrower image is never
// scaled up. The column comes from the view's real width (a finite SwiftUI proposal, the view's frame), so the
// same document shows a large image at the window's width and a small one at its own. Images are decoded up
// to RichTextImageLoading.decodeMaxWidth pixels, a memory guard, not a display size.

import XCTest
import SwiftUI
@testable import RichText

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

@MainActor
final class RichTextImageColumnWidthTests: XCTestCase {

    private func image(width: CGFloat, height: CGFloat) -> RTVImage {
        #if canImport(AppKit)
        return NSImage(size: NSSize(width: width, height: height))
        #else
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height),
                                       format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
            .image { _ in }
        #endif
    }

    private func loaded(width: CGFloat, height: CGFloat) -> RichTextImageAttachment {
        let attachment = RichTextImageAttachment(alt: "picture", url: nil)
        attachment.setImage(image(width: width, height: height))
        return attachment
    }

    func testAnImageIsShownAtItsNaturalSizeUntilTheColumnIsKnown() {
        XCTAssertEqual(loaded(width: 2000, height: 1000).bounds.size, CGSize(width: 2000, height: 1000))
    }

    func testAnImageWiderThanTheColumnIsScaledDownToIt() {
        let attachment = loaded(width: 2000, height: 1000)
        XCTAssertTrue(attachment.setColumnWidth(800), "its size changed")
        XCTAssertEqual(attachment.bounds.size, CGSize(width: 800, height: 400))
    }

    func testAnImageNarrowerThanTheColumnKeepsItsNaturalSize() {
        let attachment = loaded(width: 200, height: 50)
        XCTAssertFalse(attachment.setColumnWidth(800), "never scaled up")
        XCTAssertEqual(attachment.bounds.size, CGSize(width: 200, height: 50))
    }

    func testTheImageFollowsTheColumnBothWays() {
        let attachment = loaded(width: 1000, height: 500)
        attachment.setColumnWidth(400)
        XCTAssertEqual(attachment.bounds.size, CGSize(width: 400, height: 200))
        attachment.setColumnWidth(1200)
        XCTAssertEqual(attachment.bounds.size, CGSize(width: 1000, height: 500), "back to its natural size, not larger")
    }

    func testAZeroOrUnknownColumnChangesNothing() {
        let attachment = loaded(width: 1000, height: 500)
        attachment.setColumnWidth(600)
        let content = NSAttributedString(attachment: attachment)
        XCTAssertFalse(RichTextImageLoading.applyColumnWidth(0, in: content))
        XCTAssertFalse(RichTextImageLoading.applyColumnWidth(.infinity, in: content))
        XCTAssertEqual(attachment.bounds.size, CGSize(width: 600, height: 300))
    }

    // In a quote or a list item the line starts at the paragraph's indent, so the image gets the column less
    // the indents, not the whole column (it would run past the right edge and be cut off).
    func testAnIndentedImageFitsTheRoomLeftOnItsLine() {
        let attachment = loaded(width: 2000, height: 1000)
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = 0
        style.headIndent = 22
        style.tailIndent = -10
        let content = NSMutableAttributedString(attachment: attachment)
        content.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: content.length))
        XCTAssertTrue(RichTextImageLoading.applyColumnWidth(500, in: content))
        XCTAssertEqual(attachment.bounds.size, CGSize(width: 468, height: 234))
    }

    func testThePlaceholderFitsANarrowColumn() {
        let attachment = RichTextImageAttachment(alt: "picture", url: nil)
        XCTAssertEqual(attachment.bounds.size.width, 240)
        attachment.setColumnWidth(100)
        XCTAssertEqual(attachment.bounds.size.width, 100)
    }

    func testImagesAreDecodedUpToAMemoryGuardNotADisplayWidth() {
        XCTAssertEqual(RichTextImageLoading.decodeMaxWidth, 4096)
        let request = RichTextImageLoading.imageRequest(for: URL(string: "file:///tmp/x.png")!, decodeWidth: RichTextImageLoading.decodeMaxWidth)
        XCTAssertEqual(request.targetWidth, 4096)
    }

    // A table cell's width is set when the table is built, before its image loads: an image in a cell keeps the
    // old 320-point cap in both table forms (native on TextKit 1, tab stops on TextKit 2); one outside a table
    // has none.
    func testAnImageInATableCellKeepsAFixedCap() {
        let markdown = "| Picture | Name |\n|---|---|\n| ![cell](file:///tmp/cell.png) | wide |\n\n![outside](file:///tmp/outside.png)\n"
        for engine in [RichTextEngine.textKit1, .textKit2] {
            let attributed = RichTextAttributedString.make(RichTextDocument(markdown: markdown), engine: engine)
            var caps: [String: CGFloat?] = [:]
            attributed.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attributed.length)) { value, _, _ in
                if let attachment = value as? RichTextImageAttachment {
                    caps[attachment.alt] = attachment.fixedMaxWidth
                }
            }
            XCTAssertEqual(caps["cell"], .some(RichTextImageLoading.tableCellMaxWidth), "\(engine)")
            XCTAssertEqual(caps["outside"], .some(nil), "\(engine)")
        }
        let attachment = RichTextImageAttachment(alt: "cell", url: nil, fixedMaxWidth: 320)
        attachment.setImage(image(width: 2000, height: 1000))
        attachment.setColumnWidth(800)
        XCTAssertEqual(attachment.bounds.size, CGSize(width: 320, height: 160), "the cell cap, below the column")
    }

    #if canImport(AppKit)
    // Through the SwiftUI view: a wide image in a RichText 500 points wide is shown 500 wide, and the view's
    // height follows the scaled image, not its natural height.
    func testARichTextViewShowsAWideImageAtItsWidth() throws {
        let attachment = loaded(width: 2000, height: 1000)
        let text = NSMutableAttributedString(string: "Before\n")
        text.append(NSAttributedString(attachment: attachment))
        let host = NSHostingView(rootView: RichText(attributed: text).frame(width: 500))
        host.frame = NSRect(x: 0, y: 0, width: 500, height: 2000)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(attachment.bounds.width, 500)
        XCTAssertLessThan(host.fittingSize.height, 400, "the view's height comes from the scaled image (250), not 1000")
    }
    #endif
}
