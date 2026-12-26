// swift-tools-version: 6.0
//
// MarkdownViewer for Linux: Markdown files in a GTK 4 window, drawn by RichText's own GTK view.
//   cd Preview/Linux/Viewer && swift run markdown-viewer FILE.md

import PackageDescription

let package = Package(
    name: "markdown-viewer",
    dependencies: [
        .package(name: "RichText", path: "../../.."),
    ],
    targets: [
        .systemLibrary(name: "CViewerGtk", pkgConfig: "gtk4"),
        // MarkdownFile.swift is a link to the macOS viewer's.
        .executableTarget(
            name: "markdown-viewer",
            dependencies: ["CViewerGtk", .product(name: "RichText", package: "RichText")]
        ),
    ]
)
