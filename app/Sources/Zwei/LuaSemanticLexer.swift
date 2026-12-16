import Foundation

struct LuaIssue: Equatable {
    let range: NSRange
    let message: String
}

struct LuaIssues {
    private(set) var items: [LuaIssue] = []
    private(set) var truncated = false
    static let limit = 100

    mutating func add(_ issue: LuaIssue, compiler: Bool = false) {
        if items.count < Self.limit {
            items.append(issue)
        } else {
            truncated = true
            if compiler { items[items.count - 1] = issue }
        }
    }

    mutating func replace(_ index: Int, with issue: LuaIssue) {
        items[index] = issue
    }
}

enum LuaAnalysisStop: Error { case cancelled, tooLarge }

struct LuaToken {
    enum Kind { case name, keyword, number, string, punctuation, invalid, eof }
    let kind: Kind
    let text: String
    let start: Int
    let end: Int
    let line: Int
    var range: NSRange { NSRange(location: start, length: end - start) }
}

struct LuaLexer {
    static let keywords: Set<String> = [
        "and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if",
        "in", "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while",
    ]
    static let builtins: Set<String> = [
        "assert", "collectgarbage", "dofile", "error", "getmetatable", "ipairs", "load",
        "loadfile", "next", "pairs", "pcall", "print", "rawequal", "rawget", "rawlen", "rawset", "require", "select",
        "setmetatable", "tonumber", "tostring", "type", "warn", "xpcall",
    ]
    static let modules: Set<String> = [
        "string", "table", "math", "os", "io", "coroutine", "utf8", "debug", "package", "_G", "_ENV", "zwei",
    ]

    let text: [UInt16]
    let cancelled: () -> Bool
    var tokens: [LuaToken] = []
    var issues = LuaIssues()
    var comments: [NSRange] = []
    var annotations: [Int: String] = [:]
    var lines = [0]
    private var i = 0

    init(_ source: String, cancelled: @escaping () -> Bool) throws {
        text = Array(source.utf16)
        self.cancelled = cancelled
        try scan()
    }

    static func letter(_ c: UInt16) -> Bool { c == 95 || (65...90).contains(c) || (97...122).contains(c) }
    static func digit(_ c: UInt16) -> Bool { (48...57).contains(c) }
    static func name(_ c: UInt16) -> Bool { letter(c) || digit(c) }

    private func at(_ n: Int) -> UInt16 { n < text.count ? text[n] : 0 }
    private func slice(_ lo: Int, _ hi: Int) -> String { String(decoding: text[lo..<hi], as: UTF16.self) }

    private mutating func newline() {
        let first = text[i]
        i += 1
        if (first == 13 && at(i) == 10) || (first == 10 && at(i) == 13) { i += 1 }
        lines.append(i)
    }

    private func checkCancellation() throws {
        if cancelled() { throw LuaAnalysisStop.cancelled }
    }

    private mutating func advance(while accepts: (UInt16) -> Bool) throws {
        var checkpoint = i + 128
        while i < text.count, accepts(text[i]) {
            if i >= checkpoint {
                try checkCancellation()
                checkpoint = i + 128
            }
            i += 1
        }
    }

    private func brackets(_ pos: Int, _ delimiter: UInt16) throws -> Int? {
        guard at(pos) == delimiter else { return nil }
        var j = pos + 1
        while at(j) == 61 {
            if (j - pos).isMultiple(of: 128) { try checkCancellation() }
            j += 1
        }
        return at(j) == delimiter ? j + 1 : nil
    }

    private mutating func longString(_ end: Int, start: Int, label: String) throws -> String {
        let count = end - i
        i = end
        var checkpoint = i + 128
        while i < text.count {
            if i >= checkpoint {
                try checkCancellation()
                checkpoint = i + 128
            }
            if at(i) == 93, let close = try brackets(i, 93), close - i == count {
                let content = slice(end, i)
                i = close
                return content
            }
            if at(i) == 10 || at(i) == 13 { newline() } else { i += 1 }
        }
        issue(start, end, "Unclosed long " + label)
        return slice(end, i)
    }

    private mutating func quoted(_ quote: UInt16, start: Int) throws -> String {
        i += 1
        var checkpoint = i + 128
        while i < text.count {
            if i >= checkpoint {
                try checkCancellation()
                checkpoint = i + 128
            }
            let c = text[i]
            if c == quote {
                i += 1
                return slice(start + 1, i - 1)
            }
            if c == 10 || c == 13 { break }
            i += 1
            if c == 92, i < text.count {
                if at(i) == 10 || at(i) == 13 {
                    newline()
                } else if at(i) == 122 {
                    i += 1
                    while [9, 10, 11, 12, 13, 32].contains(at(i)) {
                        if i >= checkpoint {
                            try checkCancellation()
                            checkpoint = i + 128
                        }
                        if at(i) == 10 || at(i) == 13 { newline() } else { i += 1 }
                    }
                } else {
                    i += 1
                }
            }
        }
        issue(start, i, "Unclosed string")
        return slice(start + 1, i)
    }

    private mutating func number() throws {
        let hex = at(i) == 48 && [88, 120].contains(at(i + 1))
        if hex { i += 2 }
        func digit(_ c: UInt16) -> Bool {
            Self.digit(c) || (hex && ((65...70).contains(c) || (97...102).contains(c)))
        }
        try advance(while: digit)
        if at(i) == 46, at(i + 1) != 46 {
            i += 1
            try advance(while: digit)
        }
        if (hex ? [80, 112] : [69, 101]).contains(at(i)) {
            let start = i
            i += 1
            if [43, 45].contains(at(i)) { i += 1 }
            if !Self.digit(at(i)) { issue(start, i, "Expected exponent digits") }
            try advance(while: Self.digit)
        }
    }

    private mutating func issue(_ from: Int, _ to: Int, _ message: String) {
        issues.add(LuaIssue(range: NSRange(location: from, length: to - from), message: message))
    }

    private mutating func scan() throws {
        var checkpoint = 0
        while i < text.count {
            if i >= checkpoint {
                try checkCancellation()
                checkpoint = i + 128
            }
            let start = i
            let line = lines.count - 1
            let c = text[i], next = at(i + 1)
            if c == 10 || c == 13 {
                newline()
                continue
            }
            if [9, 11, 12, 32].contains(c) {
                i += 1
                continue
            }
            var kind: LuaToken.Kind = .punctuation
            var value: String?
            if c == 45, next == 45 {
                i += 2
                if let end = try brackets(i, 91) {
                    _ = try longString(end, start: start, label: "comment")
                } else {
                    try advance { $0 != 10 && $0 != 13 }
                    let comment = slice(start, i)
                    if comment.hasPrefix("---@") { annotations[line] = String(comment.dropFirst(4)) }
                }
                comments.append(NSRange(location: start, length: i - start))
                continue
            } else if c == 34 || c == 39 {
                kind = .string
                value = try quoted(c, start: start)
            } else if c == 91, let end = try brackets(i, 91) {
                kind = .string
                value = try longString(end, start: start, label: "string")
            } else if Self.letter(c) {
                i += 1
                try advance(while: Self.name)
                value = slice(start, i)
                kind = Self.keywords.contains(value ?? "") ? .keyword : .name
            } else if Self.digit(c) || (c == 46 && Self.digit(next)) {
                kind = .number
                try number()
            } else if c == 46, next == 46 {
                i += at(i + 2) == 46 ? 3 : 2
            } else if (([61, 126, 60, 62].contains(c)) && next == 61)
                || (c == next && [47, 58, 60, 62].contains(c))
            {
                i += 2
            } else {
                i += 1
                if !"+-*/%^#&~|<>=(){}[];:,.".utf16.contains(c) {
                    kind = .invalid
                    if (0xD800...0xDBFF).contains(c), (0xDC00...0xDFFF).contains(at(i)) { i += 1 }
                    issue(start, i, "Unexpected character")
                }
            }
            guard tokens.count < 80_000 else { throw LuaAnalysisStop.tooLarge }
            tokens.append(LuaToken(kind: kind, text: value ?? slice(start, i), start: start, end: i, line: line))
        }
        tokens.append(LuaToken(kind: .eof, text: "", start: i, end: i, line: lines.count - 1))
    }
}
