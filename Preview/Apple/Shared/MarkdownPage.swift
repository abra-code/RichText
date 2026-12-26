// Preview/Apple/Shared/MarkdownPage.swift
//
// A Markdown document as the viewer and the Quick Look extension show it: one selectable text, with a find bar. It never
// fetches an image from the web, since opening a file, or just selecting it, should tell nobody.

import RichText
import SwiftUI

struct MarkdownPage: View {
    private let text: RichText
    private let isCut: Bool
    @StateObject private var find = RichTextFindController()

    /// `showsLocalImages`: false in Quick Look, whose sandbox lets the extension read the previewed file alone.
    init(_ document: RichTextDocument, isCut: Bool, showsLocalImages: Bool) {
        // Built here, not in `body`, which runs again for every key typed in the find bar.
        text = RichText(document)
            .remoteImages(.never)
            .localImages { _ in showsLocalImages ? .automatic : .never }
            .scrollsToCurrentMatch()
        self.isCut = isCut
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                text.find(find)
                if isCut {
                    Divider()
                    Text("This file is large. Only its beginning is shown.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .richTextFindBar(find)
        .background(Color(nsColor: .textBackgroundColor))
    }
}
