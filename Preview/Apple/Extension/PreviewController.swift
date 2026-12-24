// Preview/Apple/Extension/PreviewController.swift
//
// The Quick Look preview of a Markdown file. It is a view of its own, not HTML handed to Quick Look, whose text cannot be
// selected.

import AppKit
import QuickLookUI
import SwiftUI

@objc(PreviewController)
final class PreviewController: NSViewController, QLPreviewingController {
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 820, height: 900))
    }

    func preparePreviewOfFile(at url: URL) async throws {
        // Quick Look waits for this on the main thread, so the file is read and parsed off it.
        let (document, isCut) = try await Task.detached(priority: .userInitiated) {
            let file = try MarkdownFile(contentsOf: url)
            return (file.document(at: url), file.isCut)
        }.value
        let page = MarkdownPage(document, isCut: isCut, showsLocalImages: false)
            .environment(\.openURL, OpenURLAction { [weak self] link in
                self?.open(link)
                return .handled
            })
        let hosted = NSHostingView(rootView: page)
        hosted.frame = view.bounds
        hosted.autoresizingMask = [.width, .height]
        view.subviews = [hosted]
    }

    /// Opens the link in the browser: the sandbox may refuse the extension, so the system is asked on its behalf.
    private func open(_ link: URL) {
        guard let context = extensionContext else {
            NSWorkspace.shared.open(link)
            return
        }
        context.open(link) { opened in
            if !opened {
                Task { @MainActor in NSWorkspace.shared.open(link) }
            }
        }
    }
}
