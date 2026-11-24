// Sources/RichText/Rendering/RichTextSyntaxTokenizer.swift
//
// The lexer of the syntax highlighter (RichTextSyntaxHighlighter.swift applies its tokens as colors on Apple
// platforms). It is a GENERIC lexer - it recognizes comments, strings, numbers, and a per-language keyword set -
// rather than a full grammar, which is enough to make code read like code without pulling in a parser per
// language. The fenced block's info string selects a language profile (comment / string styles + keywords); an
// unknown language falls back to a permissive default, in which an apostrophe inside a word ("it's") starts no
// string. A block with no language (or a plain-text one: text, txt, plain, plaintext) is not highlighted at all,
// as GitHub renders it: it is as often prose (a commit message) as code.
//
// Platform-independent and Foundation-free: every renderer colors code blocks from the same tokens. Each token
// carries its range both in UTF-16 units (NSString, TextKit) and in Unicode scalars (GtkTextBuffer's character
// offsets).

public enum RichTextSyntaxHighlighter {
    public enum TokenType: Sendable {
        case comment
        case string
        case number
        case keyword
    }

    public struct Token: Sendable {
        public let utf16Range: Range<Int>    // UTF-16 offsets into the original code string
        public let scalarRange: Range<Int>   // Unicode scalar offsets into the same string
        public let type: TokenType
    }

    // MARK: - Lexer

    public static func tokenize(_ code: String, profile: SyntaxProfile) -> [Token] {
        if profile.isPlain {
            return []
        }
        let scanner = Scanner(code)
        var tokens: [Token] = []

        while let c = scanner.peek() {
            // Block comment (may span lines; unterminated runs to end - streaming-safe).
            if let block = profile.blockComment, scanner.matches(block.open) {
                let start = scanner.position
                scanner.advance(block.open.count)
                while !scanner.isAtEnd, !scanner.matches(block.close) {
                    scanner.advance()
                }
                if scanner.matches(block.close) {
                    scanner.advance(block.close.count)
                }
                tokens.append(scanner.token(from: start, .comment))
                continue
            }

            // Line comment (to end of line).
            if let marker = profile.lineComments.first(where: { scanner.matches($0) }) {
                let start = scanner.position
                scanner.advance(marker.count)
                while let ch = scanner.peek(), ch != "\n" {
                    scanner.advance()
                }
                tokens.append(scanner.token(from: start, .comment))
                continue
            }

            // String literal (stops at the matching unescaped delimiter, or end of line - streaming-safe). In the
            // default profile a "'" right after a letter or digit is an apostrophe ("desktop's"), not a quote.
            if profile.stringDelimiters.contains(c),
               !(c == "'" && profile.apostrophesInWords && (scanner.previous.map { $0.isLetter || $0.isNumber } ?? false)) {
                let start = scanner.position
                scanner.advance()
                while let ch = scanner.peek(), ch != c, ch != "\n" {
                    if ch == "\\" {
                        scanner.advance()       // skip the escaped character
                    }
                    scanner.advance()
                }
                if scanner.peek() == c {
                    scanner.advance()
                }
                tokens.append(scanner.token(from: start, .string))
                continue
            }

            // Number literal. Starts on a digit only (a leading-dot form like ".5" is rare and would
            // mis-lex the trailing "." of a range operator such as "0...5"); "0.5" still works because it
            // starts on the digit and the fraction is consumed below.
            if c.isNumber {
                let start = scanner.position
                scanNumber(scanner)
                tokens.append(scanner.token(from: start, .number))
                continue
            }

            // Identifier - colored only if it is a keyword.
            if c.isLetter || c == "_" {
                let start = scanner.position
                var word = ""
                while let ch = scanner.peek(), ch.isLetter || ch.isNumber || ch == "_" {
                    word.append(ch)
                    scanner.advance()
                }
                if profile.keywords.contains(word) {
                    tokens.append(scanner.token(from: start, .keyword))
                }
                continue
            }

            scanner.advance()
        }
        return tokens
    }

    private static func scanNumber(_ scanner: Scanner) {
        // Hex / binary / octal prefix.
        if scanner.peek() == "0", let next = scanner.peek(1), "xXbBoO".contains(next) {
            scanner.advance(2)
            while let ch = scanner.peek(), ch.isHexDigit || ch == "_" {
                scanner.advance()
            }
            return
        }
        while let ch = scanner.peek(), ch.isNumber || ch == "_" {
            scanner.advance()
        }
        if scanner.peek() == ".", let next = scanner.peek(1), next.isNumber {
            scanner.advance()
            while let ch = scanner.peek(), ch.isNumber || ch == "_" {
                scanner.advance()
            }
        }
        if let e = scanner.peek(), e == "e" || e == "E" {
            var lookahead = 1
            if let sign = scanner.peek(lookahead), sign == "+" || sign == "-" {
                lookahead += 1
            }
            if let digit = scanner.peek(lookahead), digit.isNumber {
                scanner.advance(lookahead)
                while let ch = scanner.peek(), ch.isNumber || ch == "_" {
                    scanner.advance()
                }
            }
        }
    }
}

// A character scanner that tracks the UTF-16 and Unicode scalar offsets alongside the character index, so emitted
// ranges are valid in either unit of the original string.
private final class Scanner {
    private let chars: [Character]
    private var index = 0
    private var utf16Offset = 0    // UTF-16 offset of chars[index]
    private var scalarOffset = 0   // Unicode scalar offset of chars[index]

    /// Where the scanner is, in both units: the start of a token.
    var position: (utf16: Int, scalar: Int) {
        (utf16Offset, scalarOffset)
    }

    init(_ string: String) {
        chars = Array(string)
    }

    var isAtEnd: Bool {
        return index >= chars.count
    }

    /// The character before the current one, if any.
    var previous: Character? {
        return index > 0 && index <= chars.count ? chars[index - 1] : nil
    }

    func peek(_ ahead: Int = 0) -> Character? {
        let position = index + ahead
        return position < chars.count ? chars[position] : nil
    }

    func advance(_ count: Int = 1) {
        for _ in 0..<count {
            guard index < chars.count else {
                return
            }
            utf16Offset += chars[index].utf16.count
            scalarOffset += chars[index].unicodeScalars.count
            index += 1
        }
    }

    func matches(_ token: String) -> Bool {
        let tokenChars = Array(token)
        guard index + tokenChars.count <= chars.count else {
            return false
        }
        for (offset, ch) in tokenChars.enumerated() where chars[index + offset] != ch {
            return false
        }
        return true
    }

    func token(from start: (utf16: Int, scalar: Int), _ type: RichTextSyntaxHighlighter.TokenType)
        -> RichTextSyntaxHighlighter.Token {
        return RichTextSyntaxHighlighter.Token(utf16Range: start.utf16..<utf16Offset,
                                               scalarRange: start.scalar..<scalarOffset, type: type)
    }
}

// MARK: - Language profiles

public struct SyntaxProfile: Sendable {
    var lineComments: [String]
    var blockComment: (open: String, close: String)?
    var stringDelimiters: Set<Character>
    var keywords: Set<String>
    /// The fallback profile reads "'" after a letter or digit as an apostrophe, not a string's start (a real
    /// language's profile does not: a letter before a quote can be a string prefix, as Python's f'...').
    var apostrophesInWords = false
    /// No highlighting at all: a block with no language, or a plain-text one.
    var isPlain = false

    public static let plain = SyntaxProfile(lineComments: [], blockComment: nil, stringDelimiters: [], keywords: [], isPlain: true)

    public static func profile(for language: String?) -> SyntaxProfile {
        let key = trimmingWhitespace((language ?? "").lowercased())
        switch key {
        case "", "text", "txt", "plain", "plaintext":
            return plain
        case "swift":
            return SyntaxProfile(lineComments: ["//"], blockComment: ("/*", "*/"), stringDelimiters: ["\""], keywords: swiftKeywords)
        case "c", "cpp", "c++", "cxx", "objc", "objective-c", "m", "mm", "h", "hpp":
            return SyntaxProfile(lineComments: ["//"], blockComment: ("/*", "*/"), stringDelimiters: ["\"", "'"], keywords: cKeywords)
        case "js", "javascript", "jsx", "ts", "typescript", "tsx":
            return SyntaxProfile(lineComments: ["//"], blockComment: ("/*", "*/"), stringDelimiters: ["\"", "'", "`"], keywords: jsKeywords)
        case "python", "py":
            return SyntaxProfile(lineComments: ["#"], blockComment: nil, stringDelimiters: ["\"", "'"], keywords: pythonKeywords)
        case "ruby", "rb":
            return SyntaxProfile(lineComments: ["#"], blockComment: nil, stringDelimiters: ["\"", "'"], keywords: rubyKeywords)
        case "bash", "sh", "shell", "zsh", "console":
            return SyntaxProfile(lineComments: ["#"], blockComment: nil, stringDelimiters: ["\"", "'"], keywords: shellKeywords)
        case "go", "golang":
            return SyntaxProfile(lineComments: ["//"], blockComment: ("/*", "*/"), stringDelimiters: ["\"", "`"], keywords: goKeywords)
        case "rust", "rs":
            return SyntaxProfile(lineComments: ["//"], blockComment: ("/*", "*/"), stringDelimiters: ["\""], keywords: rustKeywords)
        case "java", "kotlin", "kt":
            return SyntaxProfile(lineComments: ["//"], blockComment: ("/*", "*/"), stringDelimiters: ["\"", "'"], keywords: javaKeywords)
        case "json":
            return SyntaxProfile(lineComments: [], blockComment: nil, stringDelimiters: ["\""], keywords: ["true", "false", "null"])
        default:
            return SyntaxProfile(lineComments: ["//", "#"], blockComment: ("/*", "*/"), stringDelimiters: ["\"", "'", "`"], keywords: defaultKeywords,
                                 apostrophesInWords: true)
        }
    }

    private static let swiftKeywords: Set<String> = [
        "associatedtype", "class", "deinit", "enum", "extension", "func", "import", "init", "inout", "let",
        "operator", "private", "fileprivate", "internal", "public", "open", "protocol", "static", "struct",
        "subscript", "typealias", "var", "actor", "async", "await", "break", "case", "continue", "default",
        "defer", "do", "else", "fallthrough", "for", "guard", "if", "in", "repeat", "return", "switch",
        "where", "while", "as", "is", "nil", "self", "Self", "super", "throw", "throws", "rethrows", "try",
        "true", "false", "some", "any", "lazy", "weak", "unowned", "mutating", "nonmutating", "override",
        "final", "convenience", "required", "indirect",
    ]

    private static let cKeywords: Set<String> = [
        "auto", "break", "case", "char", "const", "continue", "default", "do", "double", "else", "enum",
        "extern", "float", "for", "goto", "if", "inline", "int", "long", "register", "return", "short",
        "signed", "sizeof", "static", "struct", "switch", "typedef", "union", "unsigned", "void", "volatile",
        "while", "bool", "class", "namespace", "template", "public", "private", "protected", "virtual",
        "new", "delete", "this", "nullptr", "true", "false", "using", "typename",
    ]

    private static let jsKeywords: Set<String> = [
        "break", "case", "catch", "class", "const", "continue", "debugger", "default", "delete", "do",
        "else", "export", "extends", "finally", "for", "function", "if", "import", "in", "instanceof",
        "let", "new", "return", "super", "switch", "this", "throw", "try", "typeof", "var", "void", "while",
        "with", "yield", "async", "await", "of", "true", "false", "null", "undefined", "interface", "type",
        "enum", "implements", "public", "private", "protected", "readonly", "as",
    ]

    private static let pythonKeywords: Set<String> = [
        "False", "None", "True", "and", "as", "assert", "async", "await", "break", "class", "continue",
        "def", "del", "elif", "else", "except", "finally", "for", "from", "global", "if", "import", "in",
        "is", "lambda", "nonlocal", "not", "or", "pass", "raise", "return", "try", "while", "with", "yield",
        "self", "print",
    ]

    private static let rubyKeywords: Set<String> = [
        "begin", "break", "case", "class", "def", "do", "else", "elsif", "end", "ensure", "false", "for",
        "if", "in", "module", "next", "nil", "not", "or", "and", "redo", "rescue", "retry", "return",
        "self", "super", "then", "true", "unless", "until", "when", "while", "yield", "require", "attr_accessor",
    ]

    private static let shellKeywords: Set<String> = [
        "if", "then", "else", "elif", "fi", "case", "esac", "for", "while", "until", "do", "done", "in",
        "function", "select", "time", "return", "export", "local", "readonly", "echo", "cd", "set", "unset",
        "source", "alias",
    ]

    private static let goKeywords: Set<String> = [
        "break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough", "for",
        "func", "go", "goto", "if", "import", "interface", "map", "package", "range", "return", "select",
        "struct", "switch", "type", "var", "nil", "true", "false", "string", "int", "bool", "error",
    ]

    private static let rustKeywords: Set<String> = [
        "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum", "extern",
        "false", "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub",
        "ref", "return", "self", "Self", "static", "struct", "super", "trait", "true", "type", "unsafe",
        "use", "where", "while",
    ]

    private static let javaKeywords: Set<String> = [
        "abstract", "assert", "boolean", "break", "byte", "case", "catch", "char", "class", "const",
        "continue", "default", "do", "double", "else", "enum", "extends", "final", "finally", "float",
        "for", "if", "implements", "import", "instanceof", "int", "interface", "long", "native", "new",
        "package", "private", "protected", "public", "return", "short", "static", "super", "switch",
        "synchronized", "this", "throw", "throws", "transient", "try", "void", "volatile", "while", "var",
        "val", "fun", "true", "false", "null", "object", "when",
    ]

    private static let defaultKeywords: Set<String> = [
        "if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return",
        "function", "func", "def", "class", "struct", "enum", "const", "let", "var", "import", "export",
        "public", "private", "static", "new", "try", "catch", "throw", "true", "false", "null", "nil",
        "void", "int", "string", "bool",
    ]
}

/// Without leading and trailing white space (tabs, Unicode space separators and U+200B ZERO WIDTH SPACE), as
/// trimmingCharacters(in: .whitespaces) has it, which is not in FoundationEssentials.
private func trimmingWhitespace(_ text: String) -> String {
    func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\t" || scalar == "\u{200B}" || scalar.properties.generalCategory == .spaceSeparator
    }
    let scalars = text.unicodeScalars
    guard let first = scalars.firstIndex(where: { !isWhitespace($0) }),
          let last = scalars.lastIndex(where: { !isWhitespace($0) }) else {
        return ""
    }
    return String(String.UnicodeScalarView(scalars[first...last]))
}
