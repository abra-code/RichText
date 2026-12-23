// Sources/RichText/Rendering/RichTextDocument+RenderedText.swift

extension RichTextDocument {
    /// The text a RichText view shows for this document, every character in its place: a range RichTextSearch finds in
    /// it is a range of the view's text. An image is U+FFFC. The theme changes no text. The view is one with the default
    /// engine: the text of a table differs with TextKit 2 on macOS (RichTextAttributedString.make takes the engine).
    public var renderedText: String {
        RichTextAttributedString.make(self).string
    }
}
