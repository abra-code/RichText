// Preview/Apple/App/ViewerApp.swift
//
// The viewer: a window per Markdown file, read only. The app also carries the Quick Look extension, which macOS finds in
// it once the app has been opened.

import RichText
import SwiftUI
import UniformTypeIdentifiers

@main
struct ViewerApp: App {
    var body: some Scene {
        DocumentGroup(viewing: ViewedMarkdown.self) { file in
            MarkdownPage(file.document.file.document(at: file.fileURL), isCut: file.document.file.isCut, showsLocalImages: true)
                .frame(minWidth: 360, minHeight: 240)
        }
        .defaultSize(width: 820, height: 900)
    }
}

struct ViewedMarkdown: FileDocument {
    /// The system declares net.daringfireball.markdown (.md, .markdown); Info.plist imports the others.
    static let readableContentTypes = [
        "net.daringfireball.markdown", "com.rstudio.rmarkdown", "org.quarto.qmarkdown", "com.abracode.markdown-variant",
    ].map { UTType(importedAs: $0, conformingTo: .plainText) }

    let file: MarkdownFile

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        file = MarkdownFile(data: data)
    }

    /// Never asked for: the scene only views.
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        throw CocoaError(.fileWriteNoPermission)
    }
}
