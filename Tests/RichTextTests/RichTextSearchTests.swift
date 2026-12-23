// Tests/RichTextTests/RichTextSearchTests.swift
//
// The find engine (layer 1): matching rules over plain and rendered text, snippets, the plain-text
// linearization for indexers, and the parity guarantee that a headless document search reports the ranges
// the rendered attributed string contains.

import XCTest
@testable import RichText

#if os(Linux) || os(Windows)
// The expectations are UTF-16 ranges, as the Apple engine reports them; the Linux engine reports characters
// (Unicode scalars, GtkTextBuffer offsets), converted here so both engines meet the same expectations. The
// Windows engine reports UTF-16 ranges, as a Range.
struct NSRange: Equatable {
    var location: Int
    var length: Int
}
#endif

#if os(Linux)

private func utf16Range(_ range: Range<Int>, in text: String) -> NSRange {
    let scalars = Array(text.unicodeScalars)
    let before = scalars[..<range.lowerBound].reduce(0) { $0 + UTF16.width($1) }
    let inside = scalars[range].reduce(0) { $0 + UTF16.width($1) }
    return NSRange(location: before, length: inside)
}
#endif

final class RichTextSearchTests: XCTestCase {

    private func ranges(_ text: String, _ query: String, _ options: RichTextSearchOptions = .default) -> [NSRange] {
        #if os(Linux)
        return RichTextSearch.matches(in: text, query: query, options: options).map { utf16Range($0.range, in: text) }
        #elseif os(Windows)
        return RichTextSearch.matches(in: text, query: query, options: options).map {
            NSRange(location: $0.range.lowerBound, length: $0.range.count)
        }
        #else
        return RichTextSearch.matches(in: text, query: query, options: options).map(\.range)
        #endif
    }

    // The text of a match inside its snippet, and that range in UTF-16.
    private func inSnippet(_ match: RichTextMatch) -> String {
        #if os(Linux)
        return String(String.UnicodeScalarView(Array(match.snippet.unicodeScalars)[match.rangeInSnippet]))
        #elseif os(Windows)
        return String(decoding: Array(match.snippet.utf16)[match.rangeInSnippet], as: UTF16.self)
        #else
        return (match.snippet as NSString).substring(with: match.rangeInSnippet)
        #endif
    }

    private func snippetRange(_ match: RichTextMatch?) -> NSRange? {
        guard let match else {
            return nil
        }
        #if os(Linux)
        return utf16Range(match.rangeInSnippet, in: match.snippet)
        #elseif os(Windows)
        return NSRange(location: match.rangeInSnippet.lowerBound, length: match.rangeInSnippet.count)
        #else
        return match.rangeInSnippet
        #endif
    }

    // MARK: - Matching rules

    func testEmptyOrBlankQueryMatchesNothing() {
        XCTAssertEqual(ranges("anything at all", ""), [])
        XCTAssertEqual(ranges("anything at all", "   "), [])
        XCTAssertEqual(ranges("", "x"), [])
    }

    func testCaseAndDiacriticsAreFoldedByDefault() {
        XCTAssertEqual(ranges("Cafe cafe CAFE", "cafe").count, 3)
        XCTAssertEqual(ranges("resume r\u{e9}sum\u{e9}", "resume").count, 2)
    }

    func testCaseSensitiveOption() {
        let found = ranges("Cafe cafe CAFE", "cafe", RichTextSearchOptions(caseSensitive: true))
        XCTAssertEqual(found, [NSRange(location: 5, length: 4)])
    }

    func testDiacriticSensitiveOption() {
        let found = ranges("resume r\u{e9}sum\u{e9}", "resume", RichTextSearchOptions(diacriticSensitive: true))
        XCTAssertEqual(found, [NSRange(location: 0, length: 6)])
    }

    func testMatchesAreNonOverlappingAndInOrder() {
        // "aaaa" contains "aa" at 0, 1, 2 overlapping; a find bar counts 2 (at 0 and 2).
        XCTAssertEqual(ranges("aaaa", "aa"), [NSRange(location: 0, length: 2), NSRange(location: 2, length: 2)])
    }

    func testWholeWordRequiresNonWordNeighbors() {
        let whole = RichTextSearchOptions(wholeWord: true)
        XCTAssertEqual(ranges("cat concatenate cat.", "cat", whole),
                       [NSRange(location: 0, length: 3), NSRange(location: 16, length: 3)])
        XCTAssertEqual(ranges("snake_case case", "case", whole), [NSRange(location: 11, length: 4)])
        XCTAssertEqual(ranges("x1 x", "x", whole), [NSRange(location: 3, length: 1)])
        // A rejected candidate must not swallow the accepted one starting inside it.
        XCTAssertEqual(ranges("kno no no", "no no", whole), [NSRange(location: 4, length: 5)])
        XCTAssertEqual(ranges("no no no", "no no", whole), [NSRange(location: 0, length: 5)])
    }

    func testLimitStopsEarly() {
        XCTAssertEqual(ranges("a a a a", "a", RichTextSearchOptions(limit: 2)).count, 2)
        XCTAssertEqual(ranges("a a a a", "a", RichTextSearchOptions(limit: 0)).count, 0)
    }

    func testUnicodeQueryAndEmojiText() {
        // Emoji are surrogate pairs in UTF-16: the range past one must land on the right unit.
        let text = "\u{1F600} smile \u{1F600}"
        XCTAssertEqual(ranges(text, "smile"), [NSRange(location: 3, length: 5)])
        XCTAssertEqual(ranges(text, "\u{1F600}").count, 2)
    }

    func testDiacriticSensitiveSearchIsCanonical() {
        let sensitive = RichTextSearchOptions(diacriticSensitive: true)
        // Precomposed and decomposed accents are the same text, and a bare letter is not the base of an accented one.
        XCTAssertEqual(ranges("cafe\u{301} caf\u{e9}", "caf\u{e9}", sensitive),
                       [NSRange(location: 0, length: 5), NSRange(location: 6, length: 4)])
        XCTAssertEqual(ranges("cafe\u{301}", "cafe", sensitive), [])
        // A zero-width space alone is a blank query.
        XCTAssertEqual(ranges("x\u{200B}", "\u{200B}"), [])
    }

    // MARK: - Regular expressions

    private let regex = RichTextSearchOptions(regularExpression: true)

    func testRegularExpressionMatchesAndFoldsCaseByDefault() {
        XCTAssertEqual(ranges("cat Cot cut", "c.t", regex).count, 3)
        // Classes are Unicode-aware (and Android compiles with the flag that makes java.util.regex agree).
        XCTAssertEqual(ranges("\u{661}\u{662}\u{663} x", "\\d+", regex), [NSRange(location: 0, length: 3)])
        XCTAssertEqual(ranges("\u{43f}\u{440}\u{438}\u{432}\u{435}\u{442} !", "\\w+", regex), [NSRange(location: 0, length: 6)])
        XCTAssertEqual(ranges("\u{394}\u{395}\u{396}", "\u{3b4}\u{3b5}\u{3b6}", regex), [NSRange(location: 0, length: 3)])
        XCTAssertEqual(ranges("cat Cot cut", "c.t", RichTextSearchOptions(caseSensitive: true, regularExpression: true)),
                       [NSRange(location: 0, length: 3), NSRange(location: 8, length: 3)])
        XCTAssertEqual(ranges("v1.2 and v10", "v\\d+(\\.\\d+)?", regex),
                       [NSRange(location: 0, length: 4), NSRange(location: 9, length: 3)])
        // The same text as literal: a dot is a dot.
        XCTAssertEqual(ranges("cat c.t", "c.t"), [NSRange(location: 4, length: 3)])
    }

    func testRegularExpressionAnchorsMatchLinesAndSeeAcrossTheCursor() {
        XCTAssertEqual(ranges("the a\nthe b\nother", "^the", regex).count, 2)
        XCTAssertEqual(ranges("a end\nend b", "end$", regex), [NSRange(location: 2, length: 3)])
        // The search resumes after each match: `^` must still mean a line start there, not the resume
        // point, and a lookbehind must still see the character before it.
        XCTAssertEqual(ranges("ab", "a|^b", regex), [NSRange(location: 0, length: 1)])
        // After "a" is matched the search resumes at "b", and the lookbehind must reach the "a" before it.
        XCTAssertEqual(ranges("ab", "a|(?<=a)b", regex), [NSRange(location: 0, length: 1), NSRange(location: 1, length: 1)])
    }

    func testRegularExpressionSkipsEmptyMatches() {
        XCTAssertEqual(ranges("baab", "a*", regex), [NSRange(location: 1, length: 2)])
        XCTAssertEqual(ranges("xyz", "^", regex), [])
        XCTAssertEqual(ranges("xyz", "$", regex), [], "an empty match at the end must not step past the text")
        XCTAssertEqual(ranges("xyz\nq", "z$", regex), [NSRange(location: 2, length: 1)])
    }

    func testRegularExpressionHonorsWholeWordAndLimit() {
        let whole = RichTextSearchOptions(wholeWord: true, regularExpression: true)
        XCTAssertEqual(ranges("cat concatenate cot.", "c.t", whole), [NSRange(location: 0, length: 3), NSRange(location: 16, length: 3)])
        XCTAssertEqual(ranges("a a a a", "a", RichTextSearchOptions(regularExpression: true, limit: 2)).count, 2)
    }

    func testRegularExpressionFoldsDiacriticsAndReportsOriginalRanges() {
        XCTAssertEqual(ranges("resume r\u{e9}sum\u{e9}", "r.sume", regex), [NSRange(location: 0, length: 6), NSRange(location: 7, length: 6)])
        XCTAssertEqual(ranges("resume r\u{e9}sum\u{e9}", "r.sume", RichTextSearchOptions(diacriticSensitive: true, regularExpression: true)),
                       [NSRange(location: 0, length: 6)])
        // The pattern is folded too, and a decomposed accent in the text is covered by the reported range.
        XCTAssertEqual(ranges("resume", "r\u{e9}sum\u{e9}", regex), [NSRange(location: 0, length: 6)])
        XCTAssertEqual(ranges("cafe\u{301} x", "caf.", regex), [NSRange(location: 0, length: 5)])
        XCTAssertEqual(ranges("cafe\u{301}", "caf.", regex), [NSRange(location: 0, length: 5)], "a trailing mark is covered")
        // Validity is judged on the pattern that runs, the folded one: a lone mark before a quantifier
        // folds away and leaves the quantifier with nothing to bind.
        XCTAssertFalse(RichTextSearch.isValidQuery("\u{301}?", options: regex))
        XCTAssertTrue(RichTextSearch.isValidQuery("\u{301}?", options: RichTextSearchOptions(diacriticSensitive: true, regularExpression: true)))
        // A surrogate pair in the text keeps the map exact past it.
        XCTAssertEqual(ranges("\u{1F600} caf\u{e9}", "caf.", regex), [NSRange(location: 3, length: 4)])
        // Folding keeps a Hangul syllable one character, so `.` matches all of it.
        XCTAssertEqual(ranges("\u{D55C}\u{AD6D}", "^..$", regex), [NSRange(location: 0, length: 2)])
    }

    func testInvalidRegularExpressionMatchesNothingAndSaysSo() {
        XCTAssertEqual(ranges("(anything", "(", regex), [])
        XCTAssertFalse(RichTextSearch.isValidQuery("(", options: regex))
        XCTAssertTrue(RichTextSearch.isValidQuery("(", options: .default), "a literal parenthesis is a fine query")
        XCTAssertTrue(RichTextSearch.isValidQuery("(a|b)", options: regex))
        XCTAssertFalse(RichTextSearch.isValidQuery("", options: regex), "an empty pattern does not compile")
        // A literal search still finds the parenthesis.
        XCTAssertEqual(ranges("(anything", "("), [NSRange(location: 0, length: 1)])
    }

    // An emoji next to a match is not a word character: the check reads whole scalars, not UTF-16 units.
    func testWholeWordNextToAnEmoji() {
        let whole = RichTextSearchOptions(wholeWord: true)
        XCTAssertEqual(ranges("\u{1F600}x x\u{1F600}", "x", whole), [NSRange(location: 2, length: 1), NSRange(location: 4, length: 1)])
        XCTAssertEqual(ranges("x\u{1F600} x", "x", RichTextSearchOptions(wholeWord: true, regularExpression: true)),
                       [NSRange(location: 0, length: 1), NSRange(location: 4, length: 1)])
    }

    // MARK: - Snippets

    func testSnippetKeepsAstralCharactersWhole() {
        let match = RichTextSearch.matches(in: "I \u{1F600} like cats", query: "cats").first
        XCTAssertEqual(match?.snippet, "I \u{1F600} like cats")
        XCTAssertEqual(match.map { inSnippet($0) }, "cats")
    }

    func testSnippetStaysOnTheMatchLineAndCollapsesWhitespace() {
        let text = "first line\nthe   quick brown   fox\nthird line"
        let match = RichTextSearch.matches(in: text, query: "brown").first
        XCTAssertEqual(match?.snippet, "the quick brown fox")
        XCTAssertEqual(snippetRange(match), NSRange(location: 10, length: 5))
        XCTAssertEqual(inSnippet(match!), "brown")
    }

    func testSnippetRangeSurvivesLeadingCutAndCollapsedRuns() {
        let text = String(repeating: "y", count: 60) + "   a   needle   b"
        let match = RichTextSearch.matches(in: text, query: "needle", options: RichTextSearchOptions(snippetContext: 10)).first!
        XCTAssertEqual(match.snippet, "...yyy a needle b")
        XCTAssertEqual(inSnippet(match), "needle")
        // A match containing collapsed whitespace keeps its collapsed form inside the snippet.
        let spaced = RichTextSearch.matches(in: "the   quick   fox", query: "quick   fox").first!
        XCTAssertEqual(spaced.snippet, "the quick fox")
        XCTAssertEqual(inSnippet(spaced), "quick fox")
    }

    func testSnippetTrimsLongLinesWithEllipses() {
        let filler = String(repeating: "x", count: 100)
        let text = filler + " needle " + filler
        let match = RichTextSearch.matches(in: text, query: "needle").first
        XCTAssertNotNil(match)
        XCTAssertTrue(match!.snippet.hasPrefix("..."), match!.snippet)
        XCTAssertTrue(match!.snippet.hasSuffix("..."), match!.snippet)
        XCTAssertTrue(match!.snippet.contains("needle"))
        XCTAssertLessThan(match!.snippet.count, 2 * RichTextSearchOptions.default.snippetContext + 20)
        XCTAssertEqual(inSnippet(match!), "needle")
    }

    func testSnippetOfAWhitespaceMatchAfterASpaceIsEmpty() {
        // " $" matches the space before the newline; the snippet collapses it away, so the match is an empty range
        // at the start rather than one past the snippet's end.
        let match = RichTextSearch.matches(in: "foo  \nbar", query: " $",
                                           options: RichTextSearchOptions(regularExpression: true)).first
        XCTAssertEqual(match?.snippet, "foo")
        XCTAssertEqual(snippetRange(match), NSRange(location: 0, length: 0))
    }

    func testSnippetDropsAttachmentPlaceholders() {
        let text = "see \u{FFFC} the chart"
        let match = RichTextSearch.matches(in: text, query: "chart").first
        XCTAssertEqual(match?.snippet, "see the chart")
    }

    // MARK: - Rendered documents (Apple platforms; on Linux the rendered text is the GTK view's)

    #if !os(Linux) && !os(Windows)
    func testMatchAcrossInlineRuns() {
        // "un**believ**able": the rendered string is one word, so a query spanning the bold run matches.
        let document = RichTextDocument(markdown: "un**believ**able")
        let found = RichTextSearch.matches(in: document, query: "unbelievable")
        XCTAssertEqual(found.count, 1)
    }

    func testMatchInsideCodeBlockAndTableCell() {
        let markdown = """
        ```swift
        let needle = 1
        ```

        | a | b |
        |---|---|
        | haystack | needle |
        """
        let document = RichTextDocument(markdown: markdown)
        for engine in [RichTextEngine.textKit1, .textKit2] {
            let found = RichTextSearch.matches(in: document, query: "needle", engine: engine)
            XCTAssertEqual(found.count, 2, "\(engine)")
        }
    }

    func testDocumentRangesAreRenderedStringRanges() {
        // Parity: the range a headless search reports is where the text sits in the attributed string the
        // view draws - the whole point of searching the rendered form.
        let document = RichTextDocument(markdown: "# Title\n\nSome *emphasis* here.\n\n- one\n- two")
        let attributed = RichTextAttributedString.make(document, theme: .default, engine: .textKit1)
        for query in ["emphasis", "two", "title"] {
            let found = RichTextSearch.matches(in: document, query: query)
            XCTAssertEqual(found.count, 1, query)
            for match in found {
                let slice = (attributed.string as NSString).substring(with: match.range)
                XCTAssertEqual(slice.lowercased(), query)
            }
        }
    }

    func testImageAltIsNotInRenderedTextButIsInPlainText() {
        let document = RichTextDocument(markdown: "Here ![a napping cat](https://x/c.png) sleeps.")
        // Rendered: the image is an attachment placeholder, so its alt text is not searchable on screen.
        XCTAssertEqual(RichTextSearch.matches(in: document, query: "napping").count, 0)
        // Plain text for an index: the alt text IS what a reader gets from the image.
        XCTAssertTrue(RichTextPlainText.text(for: document).contains("a napping cat"))
    }
    #endif

    func testRenderedTextIsWhatSearchRangesAreIn() {
        let document = RichTextDocument(markdown: "# Title\n\nSome *emphasis* and ![a cat](c.png).\n\n- one\n- two\n\n3. three")
        let text = document.renderedText
        #if os(Windows)
        let gap = " "   // between a list marker and its item
        #else
        let gap = "\t"
        #endif
        XCTAssertEqual(text, "Title\nSome emphasis and \u{FFFC}.\n\u{2022}\(gap)one\n\u{2022}\(gap)two\n3.\(gap)three")
        XCTAssertEqual(RichTextSearch.matches(in: text, query: "cat").count, 0)
        XCTAssertEqual(RichTextSearch.matches(in: text, query: "emphasis").count, 1)
        #if !os(Linux) && !os(Windows)
        XCTAssertEqual(RichTextSearch.matches(in: text, query: "emphasis"), RichTextSearch.matches(in: document, query: "emphasis"))
        #endif
    }

    // MARK: - Plain text

    func testPlainTextDropsMarkdownSyntaxAndReadsTablesRowByRow() {
        let markdown = """
        # Heading

        A **bold** word and `code`.

        | h1 | h2 |
        |----|----|
        | c1 | c2 |
        """
        let text = RichTextPlainText.text(for: RichTextDocument(markdown: markdown))
        XCTAssertEqual(text, "Heading\nA bold word and code.\nh1, h2\nc1, c2")
    }
}
