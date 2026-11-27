// Sources/RichText/Windows/RichTextSearch+Windows.swift
//
// The find engine on Windows: the counterpart of Search/RichTextSearch.swift (Apple platforms) and
// Gtk/RichTextSearch+Linux.swift, with the same options and rules. The matching is the Linux engine's, scalar by
// scalar over a folded copy of the text with a map back to the original; what GLib does there, Windows' own ICU
// does here (icu.dll in System32, Windows 10 1903 and later): canonical decomposition and composition (unorm2),
// full case folding (u_strFoldCase), and regular expressions (uregex, ICU's engine, the one NSRegularExpression
// runs on Apple platforms, so a pattern means here what it means there). Ranges are in UTF-16 code units of the
// searched text, as on Apple platforms, which is how a WinUI RichTextBlock's text positions count.
//
// Without icu.dll (a trimmed system image) literal matching folds ASCII only, and a regular expression matches
// nothing.

#if os(Windows)

import FoundationEssentials
import Synchronization
import WinSDK

/// One hit: where it is in the searched text, and a little context to show in a result list.
public struct RichTextMatch: Hashable, Sendable {
    /// UTF-16 range in the searched text.
    public let range: Range<Int>
    /// The line the match is on, trimmed to `snippetContext` characters on each side of the hit with an
    /// ellipsis where it was cut, whitespace collapsed and attachment placeholders dropped. The match itself
    /// is always kept whole.
    public let snippet: String
    /// Where the match sits inside `snippet` (UTF-16).
    public let rangeInSnippet: Range<Int>

    public init(range: Range<Int>, snippet: String, rangeInSnippet: Range<Int>) {
        self.range = range
        self.snippet = snippet
        self.rangeInSnippet = rangeInSnippet
    }
}

public enum RichTextSearch {

    /// Every non-overlapping match of `query` in `text`, in order, as UTF-16 ranges. An empty (or
    /// all-whitespace) query matches nothing: a find bar being cleared must not light up the document.
    public static func ranges(in text: String, query: String,
                              options: RichTextSearchOptions = .default) -> [Range<Int>] {
        let scalars = Array(text.unicodeScalars)
        let found = scalarRanges(in: scalars, query: query, options: options)
        guard !found.isEmpty else {
            return []
        }
        let starts = utf16Starts(scalars)
        return found.map { starts[$0.lowerBound]..<starts[$0.upperBound] }
    }

    /// `ranges(in:query:options:)` plus a snippet per match, for a result list.
    public static func matches(in text: String, query: String,
                               options: RichTextSearchOptions = .default) -> [RichTextMatch] {
        let scalars = Array(text.unicodeScalars)
        let found = scalarRanges(in: scalars, query: query, options: options)
        guard !found.isEmpty else {
            return []
        }
        let characters = Array(text)
        // Each Character's first scalar offset, so a snippet never splits a Character.
        var starts: [Int] = []
        starts.reserveCapacity(characters.count + 1)
        var offset = 0
        for character in characters {
            starts.append(offset)
            offset += character.unicodeScalars.count
        }
        starts.append(offset)
        let textStarts = utf16Starts(scalars)
        return found.map { range in
            let (snippet, inSnippet) = snippet(around: range, characters: characters, starts: starts,
                                               context: options.snippetContext)
            let snippetStarts = utf16Starts(Array(snippet.unicodeScalars))
            return RichTextMatch(range: textStarts[range.lowerBound]..<textStarts[range.upperBound], snippet: snippet,
                                 rangeInSnippet: snippetStarts[inSnippet.lowerBound]..<snippetStarts[inSnippet.upperBound])
        }
    }

    /// Whether `query` can be searched for at all: always for literal text, and for a regular expression only
    /// when the pattern compiles.
    public static func isValidQuery(_ query: String, options: RichTextSearchOptions = .default) -> Bool {
        guard options.regularExpression else {
            return true
        }
        return regexCache.regex(for: query, options: options) != nil
    }

    // The matches in scalars of `scalars`: the Linux engine's rules.
    static func scalarRanges(in scalars: [Unicode.Scalar], query: String,
                             options: RichTextSearchOptions) -> [Range<Int>] {
        // Blank as Foundation's whitespacesAndNewlines judges it on Apple platforms: White_Space plus U+200B.
        guard query.unicodeScalars.contains(where: { !$0.properties.isWhitespace && $0 != "\u{200B}" }) else {
            return []
        }
        if options.regularExpression {
            return regularExpressionRanges(in: scalars, pattern: query, options: options)
        }
        let haystack = Folded(scalars, caseFold: !options.caseSensitive, diacriticFold: !options.diacriticSensitive,
                              literal: true)
        let needle = Folded(Array(query.unicodeScalars), caseFold: !options.caseSensitive,
                            diacriticFold: !options.diacriticSensitive, literal: true).scalars
        guard !needle.isEmpty else {
            return []
        }
        var result: [Range<Int>] = []
        var cursor = 0
        while cursor + needle.count <= haystack.scalars.count {
            if let limit = options.limit, result.count >= limit {
                break
            }
            guard let start = haystack.firstIndex(of: needle, from: cursor) else {
                break
            }
            let end = start + needle.count
            // A match must start and end on an original scalar's boundary ("s" never matches half of "ss" from
            // a folded U+00DF sharp s). Where marks are kept it must not end before one either: a diacritic-sensitive
            // "e" is not the base of a decomposed "e\u{301}".
            let endsBeforeMark = options.diacriticSensitive && end < haystack.scalars.count
                && isCombining(haystack.scalars[end])
            if haystack.isBoundary(start), haystack.isBoundary(end), !endsBeforeMark {
                let mapped = haystack.originalRange(start..<end)
                if !options.wholeWord || isWholeWord(mapped, in: scalars) {
                    result.append(mapped)
                    cursor = end
                    continue
                }
            }
            // Rejected: one folded scalar on, as a rejected candidate may hold the start of an accepted one.
            cursor = start + 1
        }
        return result
    }

    // The UTF-16 offset where each scalar starts, and the end.
    static func utf16Starts(_ scalars: [Unicode.Scalar]) -> [Int] {
        var starts: [Int] = []
        starts.reserveCapacity(scalars.count + 1)
        var offset = 0
        for scalar in scalars {
            starts.append(offset)
            offset += UTF16.width(scalar)
        }
        starts.append(offset)
        return starts
    }

    // MARK: - Folding

    // A copy of the text's scalars, folded, with the original scalar each came from.
    struct Folded {
        var scalars: [Unicode.Scalar] = []
        var origin: [Int] = []
        let originalCount: Int

        // `literal`: decomposed even when marks are kept, so precomposed and decomposed text compare equal as
        // NSString's literal search has them (a regular expression, like NSRegularExpression, sees the text as is).
        init(_ source: [Unicode.Scalar], caseFold: Bool, diacriticFold: Bool, literal: Bool = false) {
            originalCount = source.count
            scalars.reserveCapacity(source.count)
            origin.reserveCapacity(source.count)
            for (index, scalar) in source.enumerated() {
                for piece in Self.fold(scalar, caseFold: caseFold, diacriticFold: diacriticFold, literal: literal) {
                    scalars.append(piece)
                    origin.append(index)
                }
            }
        }

        // One scalar folded: ASCII directly, anything else through ICU (decomposed, marks dropped, case-folded).
        static func fold(_ scalar: Unicode.Scalar, caseFold: Bool, diacriticFold: Bool,
                         literal: Bool) -> [Unicode.Scalar] {
            if scalar.isASCII {
                if caseFold, ("A"..."Z").contains(scalar) {
                    return [Unicode.Scalar(scalar.value + 32)!]
                }
                return [scalar]
            }
            if diacriticFold, RichTextSearch.isMark(scalar) {
                return []
            }
            var pieces = [scalar]
            if diacriticFold || literal {
                pieces = WindowsICU.shared?.normalize(pieces, composed: false) ?? pieces
            }
            if diacriticFold {
                pieces = pieces.filter { !RichTextSearch.isMark($0) }
                // What a regular expression sees stays one character per character: a Hangul syllable, which
                // decomposes into its two or three letters (jamo), is put back together so `.` matches all of it.
                if !literal, pieces.count > 1 {
                    pieces = WindowsICU.shared?.normalize(pieces, composed: true) ?? pieces
                }
            }
            if caseFold {
                pieces = pieces.flatMap { piece in WindowsICU.shared?.foldCase([piece]) ?? [piece] }
            }
            return pieces
        }

        func firstIndex(of needle: [Unicode.Scalar], from start: Int) -> Int? {
            guard needle.count <= scalars.count else {
                return nil
            }
            var index = start
            while index + needle.count <= scalars.count {
                if scalars[index] == needle[0], scalars[index..<(index + needle.count)].elementsEqual(needle) {
                    return index
                }
                index += 1
            }
            return nil
        }

        // Whether a folded index is where an original scalar's folding begins (or the end).
        func isBoundary(_ index: Int) -> Bool {
            index == 0 || index >= scalars.count || origin[index - 1] != origin[index]
        }

        // A folded range in original scalars: from its first scalar's origin to the next folded scalar's origin
        // (so dropped marks after the match are inside it), or to the end.
        func originalRange(_ range: Range<Int>) -> Range<Int> {
            let start = range.lowerBound < origin.count ? origin[range.lowerBound] : originalCount
            let end = range.upperBound < origin.count ? origin[range.upperBound] : originalCount
            return start..<max(start, end)
        }
    }

    static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark:
            return true
        default:
            return false
        }
    }

    // A nonspacing or enclosing mark: what NSString keeps with the character before it. A spacing mark (a
    // Devanagari vowel sign) is not, there.
    static func isCombining(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark:
            return true
        default:
            return false
        }
    }

    // MARK: - Regular expressions

    private static func regularExpressionRanges(in scalars: [Unicode.Scalar], pattern: String,
                                                options: RichTextSearchOptions) -> [Range<Int>] {
        // Kept alive through the clone: Swift may release `compiled` after reading its pointer, and a search on
        // another thread replacing the cache entry would then close the pattern before ICU's clone counts it.
        guard let icu = WindowsICU.shared, let compiled = regexCache.regex(for: pattern, options: options),
              let regex = withExtendedLifetime(compiled, { icu.cloneRegex(compiled.pointer) }) else {
            return []
        }
        defer {
            icu.closeRegex(regex)
        }
        // Diacritic folding: the text is folded like the pattern (the cache folds it), and each match is mapped
        // back through the fold. Case folding is the regex's own case-insensitive mode.
        let folded = Folded(scalars, caseFold: false, diacriticFold: !options.diacriticSensitive)
        let units = Array(String(String.UnicodeScalarView(folded.scalars)).utf16)
        // The UTF-16 offset where each folded scalar starts, and the end.
        let unitStarts = utf16Starts(folded.scalars)
        func scalarIndex(ofUnit unit: Int) -> Int {
            var low = 0
            var high = unitStarts.count - 1
            while low < high {
                let middle = (low + high) / 2
                if unitStarts[middle] < unit {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            return low
        }

        var result: [Range<Int>] = []
        units.withUnsafeBufferPointer { text in
            // ICU keeps a pointer to the text, which stays valid inside this closure.
            guard icu.setText(regex, text) else {
                return
            }
            var cursor = 0   // folded scalar index
            while cursor < folded.scalars.count {
                if let limit = options.limit, result.count >= limit {
                    break
                }
                // From the cursor, with the text before it in view (a lookbehind sees past it), as GLib's match_full.
                guard let (startUnit, endUnit) = icu.find(regex, from: unitStarts[cursor]) else {
                    break
                }
                let start = scalarIndex(ofUnit: startUnit)
                let end = scalarIndex(ofUnit: endUnit)
                // An empty match at the very end ($) is the last thing the pattern can find.
                guard start < folded.scalars.count else {
                    break
                }
                let mapped = folded.originalRange(start..<end)
                if !mapped.isEmpty, !options.wholeWord || isWholeWord(mapped, in: scalars) {
                    result.append(mapped)
                    cursor = max(end, cursor + 1)
                } else {
                    // An empty match, or a whole-word rejection: one scalar on.
                    cursor = start + 1
                }
            }
        }
        return result
    }

    // A compiled pattern, closed with the last reference (the cache may replace it while a search uses it). A
    // search matches with a clone of it: ICU's matcher keeps its state in the regular expression object.
    final class CompiledRegex: @unchecked Sendable {
        let pointer: OpaquePointer
        init(adopting pointer: OpaquePointer) {
            self.pointer = pointer
        }
        deinit {
            WindowsICU.shared?.closeRegex(pointer)
        }
    }

    /// The last compiled pattern, keyed by the raw query and the options that shape the compile; a broken
    /// pattern is remembered as nil. `isValidQuery` and the search share it, so the pattern a bar calls valid
    /// is the pattern that runs.
    private static let regexCache = RegexCache()

    private final class RegexCache: Sendable {
        private struct Entry {
            var pattern: String
            var caseSensitive: Bool
            var diacriticSensitive: Bool
            var compiled: CompiledRegex?
        }
        private let entry = Mutex<Entry?>(nil)

        func regex(for pattern: String, options: RichTextSearchOptions) -> CompiledRegex? {
            entry.withLock { entry -> CompiledRegex? in
                if let entry, entry.pattern == pattern, entry.caseSensitive == options.caseSensitive,
                   entry.diacriticSensitive == options.diacriticSensitive {
                    return entry.compiled
                }
                // Under diacritic folding the pattern is folded like the text; the fold rewrites only non-ASCII
                // scalars, so the pattern's syntax survives (a combining mark in it is dropped).
                let searched = options.diacriticSensitive ? pattern
                    : String(String.UnicodeScalarView(Folded(Array(pattern.unicodeScalars), caseFold: false,
                                                             diacriticFold: true).scalars))
                // An empty pattern (or one of marks only, folded away) is invalid, as NSRegularExpression has it.
                let made = searched.isEmpty ? nil
                    : WindowsICU.shared?.openRegex(searched, caseInsensitive: !options.caseSensitive)
                let compiled = made.map { CompiledRegex(adopting: $0) }
                entry = Entry(pattern: pattern, caseSensitive: options.caseSensitive,
                              diacriticSensitive: options.diacriticSensitive, compiled: compiled)
                return compiled
            }
        }
    }

    // MARK: - Helpers

    // Word characters: letters, marks, digits (CharacterSet.alphanumerics) and the underscore.
    private static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == "_" {
            return true
        }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }

    private static func isWholeWord(_ range: Range<Int>, in scalars: [Unicode.Scalar]) -> Bool {
        if range.lowerBound > 0, isWordScalar(scalars[range.lowerBound - 1]) {
            return false
        }
        if range.upperBound < scalars.count, isWordScalar(scalars[range.upperBound]) {
            return false
        }
        return true
    }

    // The snippet and the match's range within it (scalars), built by collapsing whitespace run by run while
    // tracking where the match's two ends land.
    private static func snippet(around range: Range<Int>, characters: [Character], starts: [Int],
                                context: Int) -> (String, Range<Int>) {
        // The Characters holding the match: the one its first scalar is in, through the one its last is in.
        func characterIndex(atScalar offset: Int) -> Int {
            var low = 0
            var high = starts.count - 1
            while low < high {
                let middle = (low + high + 1) / 2
                if starts[middle] <= offset {
                    low = middle
                } else {
                    high = middle - 1
                }
            }
            return low
        }
        let matchStart = characterIndex(atScalar: range.lowerBound)
        let matchEnd = range.isEmpty ? matchStart : characterIndex(atScalar: range.upperBound - 1) + 1
        // Stay on the match's own line, looking no further than the context: scanning to the line's ends would
        // make every snippet cost the line's length, quadratic over a long line with many matches.
        let context = max(0, context)
        var start = matchStart
        while start > 0, matchStart - start < context, !characters[start - 1].isNewline {
            start -= 1
        }
        var end = matchEnd
        while end < characters.count, end - matchEnd < context, !characters[end].isNewline {
            end += 1
        }
        let leadingCut = start > 0 && !characters[start - 1].isNewline
        // Cut when anything but whitespace follows on the line.
        var rest = end
        while rest < characters.count, !characters[rest].isNewline, characters[rest].isWhitespace {
            rest += 1
        }
        let trailingCut = rest < characters.count && !characters[rest].isNewline

        var out = leadingCut ? "..." : ""
        var count = out.unicodeScalars.count
        var innerStart: Int?
        var innerEnd: Int?
        var pendingSpace = false
        for index in start..<end {
            if index == matchStart {
                innerStart = count + (pendingSpace ? 1 : 0)
            }
            if index == matchEnd {
                innerEnd = count
            }
            let character = characters[index]
            if character == "\u{FFFC}" {
                continue
            }
            if character.isWhitespace {
                pendingSpace = !out.isEmpty || leadingCut
                continue
            }
            if pendingSpace {
                out += " "
                count += 1
                pendingSpace = false
            }
            out.append(character)
            count += character.unicodeScalars.count
        }
        let finalEnd = innerEnd ?? count
        if trailingCut {
            out += "..."
        }
        let finalStart = innerStart ?? 0
        // A match of only whitespace or placeholders after a space ("foo  " for " $") ends before it starts,
        // past the snippet's last scalar: an empty range at 0, as the Apple engine has it.
        return (out, finalStart <= finalEnd ? finalStart..<finalEnd : 0..<0)
    }
}

// MARK: - Windows' ICU

/// The few functions of Windows' ICU (icu.dll in System32, whose C functions carry no version suffix) the engine
/// uses, looked up once. Nil when the DLL or one of them is missing.
final class WindowsICU: @unchecked Sendable {
    // ICU's C types: UChar is UTF-16, UErrorCode an int32_t (0: no error, above 0: an error), UBool a byte.
    typealias FoldCase = @convention(c) (UnsafeMutablePointer<UInt16>?, Int32, UnsafePointer<UInt16>?, Int32, UInt32,
                                         UnsafeMutablePointer<Int32>?) -> Int32
    typealias NormalizerInstance = @convention(c) (UnsafeMutablePointer<Int32>?) -> OpaquePointer?
    typealias Normalize = @convention(c) (OpaquePointer?, UnsafePointer<UInt16>?, Int32, UnsafeMutablePointer<UInt16>?,
                                          Int32, UnsafeMutablePointer<Int32>?) -> Int32
    typealias RegexOpen = @convention(c) (UnsafePointer<UInt16>?, Int32, UInt32, UnsafeMutableRawPointer?,
                                          UnsafeMutablePointer<Int32>?) -> OpaquePointer?
    typealias RegexClone = @convention(c) (OpaquePointer?, UnsafeMutablePointer<Int32>?) -> OpaquePointer?
    typealias RegexClose = @convention(c) (OpaquePointer?) -> Void
    typealias RegexSetText = @convention(c) (OpaquePointer?, UnsafePointer<UInt16>?, Int32, UnsafeMutablePointer<Int32>?) -> Void
    typealias RegexFind = @convention(c) (OpaquePointer?, Int32, UnsafeMutablePointer<Int32>?) -> Int8
    typealias RegexBound = @convention(c) (OpaquePointer?, Int32, UnsafeMutablePointer<Int32>?) -> Int32

    // ICU's flags: U_FOLD_CASE_DEFAULT, UREGEX_CASE_INSENSITIVE, UREGEX_MULTILINE.
    private static let foldCaseDefault: UInt32 = 0
    private static let regexCaseInsensitive: UInt32 = 2
    private static let regexMultiline: UInt32 = 8

    private let foldCaseFunction: FoldCase
    private let normalizeFunction: Normalize
    private let decomposing: OpaquePointer
    private let composing: OpaquePointer
    private let regexOpen: RegexOpen
    private let regexClone: RegexClone
    private let regexClose: RegexClose
    private let regexSetText: RegexSetText
    private let regexFind: RegexFind
    private let regexStart: RegexBound
    private let regexEnd: RegexBound

    static let shared: WindowsICU? = WindowsICU()

    private init?() {
        let module = "icu.dll".withCString(encodedAs: UTF16.self) { LoadLibraryExW($0, nil, DWORD(LOAD_LIBRARY_SEARCH_SYSTEM32)) }
        guard let module else {
            return nil
        }
        func lookup<Function>(_ name: String, as type: Function.Type) -> Function? {
            guard let address = GetProcAddress(module, name) else {
                return nil
            }
            return unsafeBitCast(address, to: type)
        }
        guard let foldCase = lookup("u_strFoldCase", as: FoldCase.self),
              let nfd = lookup("unorm2_getNFDInstance", as: NormalizerInstance.self),
              let nfc = lookup("unorm2_getNFCInstance", as: NormalizerInstance.self),
              let normalize = lookup("unorm2_normalize", as: Normalize.self),
              let open = lookup("uregex_open", as: RegexOpen.self),
              let clone = lookup("uregex_clone", as: RegexClone.self),
              let close = lookup("uregex_close", as: RegexClose.self),
              let setText = lookup("uregex_setText", as: RegexSetText.self),
              let find = lookup("uregex_find", as: RegexFind.self),
              let start = lookup("uregex_start", as: RegexBound.self),
              let end = lookup("uregex_end", as: RegexBound.self) else {
            return nil
        }
        var status: Int32 = 0
        // The instances belong to ICU and live as long as the library.
        guard let decomposing = nfd(&status), status <= 0, let composing = nfc(&status), status <= 0 else {
            return nil
        }
        foldCaseFunction = foldCase
        normalizeFunction = normalize
        self.decomposing = decomposing
        self.composing = composing
        regexOpen = open
        regexClone = clone
        regexClose = close
        regexSetText = setText
        regexFind = find
        regexStart = start
        regexEnd = end
    }

    /// The scalars decomposed (NFD) or composed (NFC); as they are if ICU fails.
    func normalize(_ scalars: [Unicode.Scalar], composed: Bool) -> [Unicode.Scalar] {
        let normalizer = composed ? composing : decomposing
        return transform(scalars) { source, count, destination, capacity, status in
            normalizeFunction(normalizer, source, count, destination, capacity, status)
        }
    }

    /// The scalars case-folded (Unicode's full case folding: U+00DF is "ss"); as they are if ICU fails.
    func foldCase(_ scalars: [Unicode.Scalar]) -> [Unicode.Scalar] {
        transform(scalars) { source, count, destination, capacity, status in
            foldCaseFunction(destination, capacity, source, count, Self.foldCaseDefault, status)
        }
    }

    // A UTF-16 to UTF-16 ICU call, with a buffer that grows once when the result is longer.
    private func transform(_ scalars: [Unicode.Scalar],
                           _ call: (UnsafePointer<UInt16>?, Int32, UnsafeMutablePointer<UInt16>?, Int32,
                                    UnsafeMutablePointer<Int32>?) -> Int32) -> [Unicode.Scalar] {
        let source = Array(String(String.UnicodeScalarView(scalars)).utf16)
        var capacity = max(16, source.count * 4)
        for _ in 0..<2 {
            var output = [UInt16](repeating: 0, count: capacity)
            var status: Int32 = 0
            let length = source.withUnsafeBufferPointer { input in
                output.withUnsafeMutableBufferPointer { buffer in
                    call(input.baseAddress, Int32(input.count), buffer.baseAddress, Int32(buffer.count), &status)
                }
            }
            // U_BUFFER_OVERFLOW_ERROR (15): the length needed is returned.
            if status == 15, length > 0 {
                capacity = Int(length)
                continue
            }
            guard status <= 0, length >= 0, Int(length) <= output.count else {
                return scalars
            }
            return Array(String(decoding: output.prefix(Int(length)), as: UTF16.self).unicodeScalars)
        }
        return scalars
    }

    /// `pattern` compiled with `^` and `$` at line boundaries, case-insensitive when asked; nil when it does not
    /// compile.
    func openRegex(_ pattern: String, caseInsensitive: Bool) -> OpaquePointer? {
        let units = Array(pattern.utf16)
        var flags = Self.regexMultiline
        if caseInsensitive {
            flags |= Self.regexCaseInsensitive
        }
        var status: Int32 = 0
        let regex = units.withUnsafeBufferPointer { regexOpen($0.baseAddress, Int32($0.count), flags, nil, &status) }
        guard status <= 0, let regex else {
            if let regex {
                regexClose(regex)
            }
            return nil
        }
        return regex
    }

    func cloneRegex(_ regex: OpaquePointer) -> OpaquePointer? {
        var status: Int32 = 0
        let clone = regexClone(regex, &status)
        guard status <= 0 else {
            if let clone {
                regexClose(clone)
            }
            return nil
        }
        return clone
    }

    func closeRegex(_ regex: OpaquePointer) {
        regexClose(regex)
    }

    /// Gives `regex` the text it searches; ICU keeps the pointer, so the buffer must outlive the searches.
    /// False for an empty text, which has nothing to find.
    func setText(_ regex: OpaquePointer, _ text: UnsafeBufferPointer<UInt16>) -> Bool {
        guard let base = text.baseAddress, text.count > 0 else {
            return false
        }
        var status: Int32 = 0
        regexSetText(regex, base, Int32(text.count), &status)
        return status <= 0
    }

    /// The next match at or after the UTF-16 offset `start`, as UTF-16 offsets; nil when there is none.
    func find(_ regex: OpaquePointer, from start: Int) -> (Int, Int)? {
        var status: Int32 = 0
        guard regexFind(regex, Int32(start), &status) != 0, status <= 0 else {
            return nil
        }
        let low = regexStart(regex, 0, &status)
        let high = regexEnd(regex, 0, &status)
        guard status <= 0, low >= 0, high >= low else {
            return nil
        }
        return (Int(low), Int(high))
    }
}

#endif
