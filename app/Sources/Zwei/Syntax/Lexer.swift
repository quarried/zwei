import AppKit

final class Lexer {
    let u: [UInt16]
    let n: Int
    var spans: [Span] = []
    var depth = 0

    init(_ u: [UInt16]) {
        self.u = u
        n = u.count
        spans.reserveCapacity(n / 4)
    }

    @inline(__always) func at(_ i: Int) -> UInt16 { i >= 0 && i < n ? u[i] : 0 }
    @inline(__always) func put(_ a: Int, _ b: Int, _ t: Tok) {
        if a >= 0 && min(b, n) > a && t != .plain { spans.append(Span(a: Int32(a), b: Int32(min(b, n)), t: t)) }
    }
    @inline(__always) static func digit(_ c: UInt16) -> Bool { c >= 48 && c <= 57 }
    @inline(__always) static func alpha(_ c: UInt16) -> Bool {
        (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c > 127
    }
    @inline(__always) static func hex(_ c: UInt16) -> Bool { digit(c) || (c >= 65 && c <= 70) || (c >= 97 && c <= 102) }
    @inline(__always) static func space(_ c: UInt16) -> Bool { c == 32 || c == 9 || c == 13 }
    @inline(__always) static func upper(_ c: UInt16) -> Bool { c >= 65 && c <= 90 }

    func starts(_ s: [UInt16], _ i: Int) -> Bool {
        guard i >= 0, i <= n - s.count else { return false }
        for k in 0..<s.count where u[i + k] != s[k] { return false }
        return true
    }
    func starts(_ s: String, _ i: Int) -> Bool {
        guard i >= 0 else { return false }
        var j = i
        for c in s.utf16 {
            guard j < n, u[j] == c else { return false }
            j += 1
        }
        return true
    }
    func eol(_ i: Int, _ e: Int) -> Int {
        var j = i
        while j < e && u[j] != 10 { j += 1 }
        return j
    }
    func word(_ a: Int, _ b: Int) -> String { String(decoding: u[a..<b], as: UTF16.self) }
    func skipSpace(_ i: Int, _ e: Int) -> Int {
        var j = i
        while j < e && Lexer.space(u[j]) { j += 1 }
        return j
    }
    func ident(_ i: Int, _ e: Int, _ extra: Set<UInt16> = []) -> Int {
        var j = i
        while j < e && (Lexer.alpha(u[j]) || Lexer.digit(u[j]) || extra.contains(u[j])) { j += 1 }
        return j
    }
    func match(_ i: Int, _ e: Int, _ open: UInt16, _ close: UInt16) -> Int {
        var d = 0, j = i
        while j < e {
            let c = u[j]
            if c == open {
                d += 1
            } else if c == close {
                d -= 1
                if d == 0 { return j }
            } else if (c == 34 || c == 39 || c == 96) && j > i {
                let q = c
                j += 1
                while j < e && u[j] != q && u[j] != 10 {
                    if u[j] == 92 { j += 1 }
                    j += 1
                }
            }
            j += 1
        }
        return e
    }

    func run(_ name: String, _ s: Int, _ e: Int) {
        depth += 1
        defer { depth -= 1 }
        guard depth < 12, s < e else { return }
        switch name {
        case "json": json(s, e)
        case "yaml": yaml(s, e)
        case "toml": toml(s, e)
        case "ini": ini(s, e)
        case "env": env(s, e)
        case "markup": markup(s, e, html: false)
        case "html": markup(s, e, html: true)
        case "css": css(s, e)
        case "markdown": markdown(s, e)
        case "diff": diff(s, e)
        case "log": log(s, e)
        case "make": make(s, e)
        case "docker": docker(s, e)
        case "latex": latex(s, e)
        case "typst": typst(s, e)
        case "csv": csv(s, e)
        case "text": urls(s, e)
        default:
            if let l = Syntax.langs[name] { code(l, s, e) }
        }
    }

    func escape(_ i: Int, _ e: Int) -> Int {
        let c = at(i + 1)
        if c == 117 && at(i + 2) == 123 || c == 120 && at(i + 2) == 123 {
            var j = i + 3
            while j < e && u[j] != 125 && u[j] != 10 { j += 1 }
            return min(e, j + 1)
        }
        if c == 120 {
            var j = i + 2
            while j < min(e, i + 4) && Lexer.hex(u[j]) { j += 1 }
            return j
        }
        if c == 117 {
            var j = i + 2
            while j < min(e, i + 6) && Lexer.hex(u[j]) { j += 1 }
            return j
        }
        if c == 85 {
            var j = i + 2
            while j < min(e, i + 10) && Lexer.hex(u[j]) { j += 1 }
            return j
        }
        if Lexer.digit(c) {
            var j = i + 1
            while j < min(e, i + 4) && Lexer.digit(u[j]) { j += 1 }
            return j
        }
        return min(e, i + 2)
    }

    func string(_ l: Lang?, _ r: Str, _ i0: Int, _ e: Int, skip: Int = 0, hashes: Int = 0, raw: Bool = false) -> Int {
        var close = r.close
        if hashes > 0 { close += Array(repeating: 35, count: hashes) }
        var i = i0 + skip + r.open.count
        var seg = i0
        let tok = r.tok
        while i < e {
            if starts(close, i) {
                i += close.count
                put(seg, i, tok)
                return i
            }
            let c = u[i]
            if c == 10 && !r.multi {
                put(seg, i, tok)
                return i
            }
            if let ip = r.interp, let l {
                let isDollar = ip == [36]
                var hit = starts(ip, i)
                if hashes > 0, ip.first == 92 {
                    hit = c == 92 && starts(Array(repeating: 35, count: hashes) + [40], i + 1)
                }
                if hit && ip == [123] && at(i + 1) == 123 {
                    i += 2
                    continue
                }
                if hit && isDollar {
                    put(seg, i, tok)
                    if at(i + 1) == 123 {
                        let m = match(i + 1, e, 123, 125)
                        put(i, i + 2, .variable)
                        code(l, i + 2, m)
                        put(m, min(e, m + 1), .variable)
                        i = min(e, m + 1)
                    } else if at(i + 1) == 40 && l.name == "shell" {
                        let m = match(i + 1, e, 40, 41)
                        put(i, i + 2, .variable)
                        code(l, i + 2, m)
                        put(m, min(e, m + 1), .variable)
                        i = min(e, m + 1)
                    } else if Lexer.alpha(at(i + 1))
                        || (l.name == "shell" && (Lexer.digit(at(i + 1)) || "@#?*!$-".utf16.contains(at(i + 1))))
                    {
                        let j = Lexer.alpha(at(i + 1)) ? ident(i + 1, e) : i + 2
                        put(i, j, .variable)
                        i = j
                    } else {
                        i += 1
                        continue
                    }
                    seg = i
                    continue
                }
                if hit {
                    put(seg, i, tok)
                    let open = hashes > 0 ? i + 1 + hashes : i + ip.count - 1
                    let (o, cl): (UInt16, UInt16) = u[open] == 40 ? (40, 41) : (123, 125)
                    let m = match(open, e, o, cl)
                    put(i, open + 1, .escape)
                    code(l, open + 1, m)
                    put(m, min(e, m + 1), .escape)
                    i = min(e, m + 1)
                    seg = i
                    continue
                }
            }
            if c == 92 && r.esc && !raw {
                put(seg, i, tok)
                var j = escape(i, e)
                if l?.name == "lua", at(i + 1) == 122 {
                    while j < e && (Lexer.space(u[j]) || (10...12).contains(u[j])) { j += 1 }
                }
                put(i, j, .escape)
                i = j
                seg = i
                continue
            }
            if c == 92 && r.esc && raw && hashes == 0 {
                i += 2
                continue
            }
            i += 1
        }
        put(seg, e, tok)
        return e
    }

    func number(_ i: Int, _ e: Int) -> Int {
        var j = i
        if u[j] == 48, j + 1 < e, "xXbBoO".utf16.contains(u[j + 1]) {
            j += 2
            while j < e && (Lexer.hex(u[j]) || u[j] == 95) { j += 1 }
        } else {
            while j < e && (Lexer.digit(u[j]) || u[j] == 95) { j += 1 }
            if j + 1 < e && u[j] == 46 && Lexer.digit(u[j + 1]) {
                j += 1
                while j < e && (Lexer.digit(u[j]) || u[j] == 95) { j += 1 }
            }
            if j < e && (u[j] == 101 || u[j] == 69)
                && (Lexer.digit(at(j + 1)) || ((at(j + 1) == 43 || at(j + 1) == 45) && Lexer.digit(at(j + 2))))
            {
                j += 2
                while j < e && Lexer.digit(u[j]) { j += 1 }
            }
        }
        while j < e && (Lexer.alpha(u[j]) || Lexer.digit(u[j])) && u[j] != 95 { j += 1 }
        return j
    }

    func commentBody(_ a: Int, _ b: Int, _ t: Tok) {
        put(a, b, t)
        var i = a
        while i < b {
            let c = u[i]
            if c == 64 || (c == 92 && t == .doc), Lexer.alpha(at(i + 1)) {
                let j = ident(i + 1, b)
                let w = word(i + 1, j)
                if t == .doc
                    || [
                        "param", "return", "returns", "throws", "see", "deprecated", "type", "class", "field", "module",
                    ].contains(w)
                {
                    put(i, j, .docTag)
                }
                i = j
                continue
            }
            if c == 45 && t == .doc && at(i + 1) == 32 && Lexer.upper(at(i + 2)) {
                let j = ident(i + 2, b)
                if at(j) == 58 || at(j) == 32 { put(i, j, .docTag) }
                i = j
                continue
            }
            if Lexer.upper(c) && (i == a || !Lexer.alpha(u[i - 1])) {
                let j = ident(i, b)
                if at(j) == 58
                    && ["MARK", "TODO", "FIXME", "NOTE", "WARNING", "HACK", "XXX", "SAFETY", "BUG"].contains(word(i, j))
                {
                    put(i, j + 1, .mark)
                }
                i = j
                continue
            }
            if c == 104 && (starts("https://", i) || starts("http://", i)) {
                var j = i
                while j < b && !Lexer.space(u[j]) && u[j] != 10 && u[j] != 41 && u[j] != 62 { j += 1 }
                put(i, j, .url)
                i = j
                continue
            }
            if c == 96 && t == .doc {
                var j = i + 1
                while j < b && u[j] != 96 && u[j] != 10 { j += 1 }
                if j < b && u[j] == 96 {
                    put(i, j + 1, .docTag)
                    i = j + 1
                    continue
                }
            }
            i += 1
        }
    }

    func luaLong(_ i: Int, _ e: Int) -> Int? {
        guard at(i) == 91 else { return nil }
        var k = i + 1
        while k < e && u[k] == 61 { k += 1 }
        guard k < e, u[k] == 91 else { return nil }
        let close = [UInt16(93)] + Array(u[(i + 1)..<k]) + [93]
        var j = k + 1
        while j < e && !starts(close, j) { j += 1 }
        return min(e, j + close.count)
    }

    func comment(_ l: Lang, _ i: Int, _ e: Int) -> Int? {
        if l.name == "lua", at(i) == 45, at(i + 1) == 45, let j = luaLong(i + 2, e) {
            commentBody(i, j, .comment)
            return j
        }
        for (open, close) in l.block where starts(open, i) {
            if l.name == "ruby", i > 0, u[i - 1] != 10 { break }
            let doc =
                l.docBlock.contains { starts($0, i) }
                && !(at(i + open.count + 1) == close.last && starts(close, i + open.count))
                && at(i + open.count) != open.last
            var j = i + open.count, d = 1
            while j < e {
                if l.nest && starts(open, j) {
                    d += 1
                    j += open.count
                    continue
                }
                if starts(close, j) {
                    d -= 1
                    j += close.count
                    if d == 0 { break }
                    continue
                }
                j += 1
            }
            j = min(j, e)
            commentBody(i, j, doc ? .doc : .comment)
            return j
        }
        for m in l.line where starts(m, i) {
            if l.wsHash, i > 0, !Lexer.space(u[i - 1]), u[i - 1] != 10, u[i - 1] != 59 { return nil }
            if l.name == "haskell", Lexer.alpha(at(i + 2)) == false, "!#$%&*+./<=>?@\\^|~:".utf16.contains(at(i + 2)) {
                return nil
            }
            let j = eol(i, e)
            let doc = l.docLine.contains { starts($0, i) } && at(i + m.count + 1) != m.last
            commentBody(i, j, doc ? .doc : .comment)
            return j
        }
        return nil
    }

    func code(_ l: Lang, _ s: Int, _ e: Int) {
        depth += 1
        defer { depth -= 1 }
        guard depth < 64 else { return }
        var i = s
        var pending: Tok? = nil
        var lineStart = true
        var prev: UInt16 = 0
        var prevWord = ""
        while i < e {
            let c = u[i]
            if c == 10 {
                lineStart = true
                pending = nil
                i += 1
                continue
            }
            if Lexer.space(c) {
                i += 1
                continue
            }
            let wasStart = lineStart
            lineStart = false
            if let j = comment(l, i, e) {
                i = j
                lineStart = true
                continue
            }
            if l.preproc && c == 35 && wasStart {
                var j = i
                repeat {
                    j = eol(j, e)
                    if j < e, j > 0, u[j - 1] == 92 { j += 1 } else { break }
                } while j < e
                put(i, j, .preproc)
                var k = i + 1
                k = skipSpace(k, j)
                let d = ident(k, j)
                if ["include", "import"].contains(word(k, d)) {
                    let a = skipSpace(d, j)
                    if at(a) == 60 || at(a) == 34 {
                        var b = a + 1
                        while b < j && u[b] != (at(a) == 60 ? 62 : 34) { b += 1 }
                        put(a, min(j, b + 1), .string)
                    }
                } else {
                    var q = d
                    while q < j {
                        if u[q] == 34 {
                            let r = string(nil, Str("\""), q, j)
                            q = r
                            continue
                        }
                        if u[q] == 47 && (at(q + 1) == 47 || at(q + 1) == 42) {
                            commentBody(q, j, .comment)
                            break
                        }
                        q += 1
                    }
                }
                i = j
                continue
            }
            if let j = prefixed(l, i, e) {
                i = j
                prev = 34
                continue
            }
            if let r = l.strs.first(where: { starts($0.open, i) }) {
                let doc = l.name == "python" && wasStart && r.open.count == 3
                i = string(l, doc ? Str(String(decoding: r.open, as: UTF16.self), tok: .doc) : r, i, e)
                prev = 34
                continue
            }
            if l.name == "python", c == 34 || c == 39 {
                let triple = at(i + 1) == c && at(i + 2) == c
                let q = String(decoding: [c, c, c][0..<(triple ? 3 : 1)], as: UTF16.self)
                i = string(l, Str(q, multi: triple, tok: wasStart && triple ? .doc : .string), i, e)
                prev = 34
                continue
            }
            if l.chars && c == 39 {
                if l.lifetime, Lexer.alpha(at(i + 1)), at(i + 2) != 39 {
                    let j = ident(i + 1, e)
                    if at(j) != 39 {
                        put(i, j, .attr)
                        i = j
                        continue
                    }
                }
                if l.prime, i > s, Lexer.alpha(u[i - 1]) || Lexer.digit(u[i - 1]) || u[i - 1] == 39 {
                    i += 1
                    continue
                }
                var j = i + 1
                if at(j) == 92 { j = escape(j, e) } else { j += 1 }
                if at(j) == 39 {
                    put(i, j + 1, .number)
                    i = j + 1
                    prev = 34
                    continue
                }
                if l.prime {
                    let k = ident(i + 1, e)
                    put(i, k, .type)
                    i = k
                    continue
                }
            }
            if Lexer.digit(c) || (c == 46 && Lexer.digit(at(i + 1)) && !Lexer.alpha(prev) && prev != 41) {
                if i > s, Lexer.alpha(u[i - 1]) {
                    i += 1
                    continue
                }
                let j = number(i, e)
                put(i, j, .number)
                i = j
                prev = 48
                continue
            }
            if c == 64 && l.at != .plain && (Lexer.alpha(at(i + 1)) || at(i + 1) == 64 && l.name == "ruby") {
                var j = ident(i + 1 + (at(i + 1) == 64 ? 1 : 0), e)
                if l.name == "python" || l.name == "java" || l.name == "kotlin" || l.name == "ts" || l.name == "tsx" {
                    while at(j) == 46 && Lexer.alpha(at(j + 1)) { j = ident(j + 1, e) }
                }
                if l.name == "objc" && at(i + 1) == 34 {
                    i = string(l, Str("\""), i + 1, e)
                    continue
                }
                put(i, j, l.at)
                if l.name == "elixir", ["doc", "moduledoc", "typedoc"].contains(word(i + 1, j)) {
                    let k = skipSpace(j, e)
                    if starts("\"\"\"", k) {
                        i = string(l, Str("\"\"\"", multi: true, tok: .doc), k, e)
                        continue
                    }
                    if at(k) == 34 {
                        i = string(l, Str("\"", tok: .doc), k, e)
                        continue
                    }
                }
                i = j
                continue
            }
            if c == 64 && l.name == "objc" && at(i + 1) == 34 {
                i = string(l, Str("\""), i + 1, e)
                put(i - 1, i, .string)
                continue
            }
            if c == 35 && l.hashAttr && (at(i + 1) == 91 || at(i + 1) == 33 && at(i + 2) == 91) {
                let j = match(i + (at(i + 1) == 33 ? 2 : 1), e, 91, 93)
                put(i, min(e, j + 1), .attr)
                i = min(e, j + 1)
                continue
            }
            if c == 91 && at(i + 1) == 91 && (l.name == "cpp" || l.name == "objc") {
                let j = match(i, e, 91, 93)
                put(i, min(e, j + 1), .attr)
                i = min(e, j + 1)
                continue
            }
            if c == 91 && wasStart && l.name == "csharp" {
                let j = match(i, e, 91, 93)
                put(i, min(e, j + 1), .attr)
                i = min(e, j + 1)
                continue
            }
            if c == 35 && l.hashWord && Lexer.alpha(at(i + 1)) {
                let j = ident(i + 1, e)
                put(i, j, .preproc)
                i = j
                continue
            }
            if c == 36 && l.dollar {
                if at(i + 1) == 123 || at(i + 1) == 40 && l.name != "php" {
                    let (o, cl): (UInt16, UInt16) = at(i + 1) == 123 ? (123, 125) : (40, 41)
                    let m = match(i + 1, e, o, cl)
                    put(i, i + 2, .variable)
                    code(l, i + 2, m)
                    put(m, min(e, m + 1), .variable)
                    i = min(e, m + 1)
                    continue
                }
                if l.name == "shell" && at(i + 1) == 39 {
                    i = string(l, Str("'"), i + 1, e)
                    put(i - 1, i, .string)
                    continue
                }
                var j = i + 1
                if Lexer.alpha(at(j)) {
                    j = ident(j, e)
                } else if Lexer.digit(at(j)) || "@#?*!$-_".utf16.contains(at(j)) {
                    j += 1
                }
                put(i, j, .variable)
                i = max(j, i + 1)
                continue
            }
            if l.atom && c == 58 && Lexer.alpha(at(i + 1)) && prev != 58
                && !(i > s && (Lexer.alpha(u[i - 1]) || Lexer.digit(u[i - 1])))
            {
                let j = ident(i + 1, e, l.suffix)
                put(i, j, .constant)
                i = j
                continue
            }
            if l.regex && c == 47 && at(i + 1) != 47 && at(i + 1) != 42 && regexOK(prev, prevWord) {
                if let j = regex(i, e) {
                    put(i, j, .string)
                    i = j
                    prev = 34
                    continue
                }
            }
            if l.jsx && c == 60 && (Lexer.alpha(at(i + 1)) || at(i + 1) == 62) && regexOK(prev, prevWord) {
                i = jsx(l, i, e)
                prev = 41
                continue
            }
            if l.name == "typstc" && c == 91 {
                let m = match(i, e, 91, 93)
                put(i, i + 1, .punct)
                typst(i + 1, m)
                put(m, min(e, m + 1), .punct)
                i = min(e, m + 1)
                continue
            }
            if pending != nil && c == 40 && l.name == "go" && prevWord == "func" {
                let m = match(i, e, 40, 41)
                code(l, i + 1, m)
                i = min(e, m + 1)
                continue
            }
            if Lexer.alpha(c) || l.extra.contains(c) && (c != 45 || l.lisp) && c != 46
                || (l.extra.contains(c) && c == 36)
            {
                var j = ident(i, e, l.extra)
                if l.prime { while at(j) == 39 { j += 1 } }
                if !l.suffix.isEmpty, l.suffix.contains(at(j)), at(j + 1) != 61 { j += 1 }
                if j == i {
                    i += 1
                    continue
                }
                let w = word(i, j)
                let key = l.ci ? w.lowercased() : w
                var t: Tok = .plain
                let nx = at(j)
                if l.atom, nx == 58, at(j + 1) != 58, l.name != "ruby" || at(j + 1) == 32 {
                    t = .constant
                    put(i, j + 1, t)
                    i = j + 1
                    prev = 0
                    continue
                }
                if let p = pending, l.kw.contains(key), nx == 40 || nx == 60, !l.declKw.contains(key),
                    !l.typeKw.contains(key)
                {
                    t = p
                    pending = nil
                } else if l.kw.contains(key) {
                    t = .keyword
                    if l.declKw.contains(key) {
                        pending = .decl
                    } else if l.typeKw.contains(key) {
                        pending = .typeDecl
                    } else if !l.keep.contains(key) {
                        pending = nil
                    }
                    if l.lisp && prev != 40 { t = .plain }
                } else if let p = pending {
                    t = p
                    pending = nil
                } else if l.consts.contains(key) {
                    t = .keyword
                } else if l.values.contains(w) {
                    t = .constant
                } else if l.types.contains(w) {
                    t = .type
                } else if l.macro && nx == 33 && at(j + 1) != 61 {
                    put(i, j + 1, .preproc)
                    i = j + 1
                    continue
                } else if l.lisp {
                    t = prev == 40 ? .function : (w.hasPrefix(":") ? .constant : .plain)
                } else if nx == 40 || (l.name == "swift" || l.name == "kotlin") && nx == 123 && prev == 46 {
                    t = .function
                } else if l.builtins.contains(w) {
                    t = .function
                } else if l.name == "shell" || l.name == "fish" {
                    if nx == 61 && (prev == 0 || prev == 59 || wasStart) {
                        t = .variable
                    } else if wasStart || prev == 124 || prev == 59 || prev == 38 || prev == 40 {
                        t = .function
                    }
                } else if l.name == "haskell" && wasStart && at(skipSpace(j, e)) == 58 && at(skipSpace(j, e) + 1) == 58
                {
                    t = .decl
                } else if l.upper, Lexer.upper(u[i]) {
                    var caps = j - i > 1
                    for k in i..<j where u[k] >= 97 && u[k] <= 122 {
                        caps = false
                        break
                    }
                    t = caps ? .constant : .type
                }
                if l.name == "python" || l.name == "ruby", j - i >= 1, at(j) == 34 || at(j) == 39, j - i <= 2,
                    "rRbBfFuU".utf16.contains(u[i])
                {
                    let q = at(j)
                    let triple = at(j + 1) == q && at(j + 2) == q
                    let fmt = w.lowercased().contains("f")
                    let raw = w.lowercased().contains("r")
                    let qs = String(decoding: Array(repeating: q, count: triple ? 3 : 1), as: UTF16.self)
                    i = string(l, Str(qs, multi: triple, interp: fmt ? "{" : nil), i, e, skip: j - i, raw: raw)
                    prev = 34
                    continue
                }
                put(i, j, t)
                prevWord = w
                prev = 97
                i = j
                continue
            }
            if "{}[]();,.".utf16.contains(c) {
                put(i, i + 1, .punct)
                if c == 59 || c == 123 || c == 125 { pending = nil }
            } else if c == 61 && at(i + 1) != 61 {
                pending = nil
            }
            prev = c
            prevWord = ""
            i += 1
        }
    }

    func regexOK(_ prev: UInt16, _ word: String) -> Bool {
        if prev == 0 { return true }
        if prev == 97 {
            return [
                "return", "typeof", "case", "do", "else", "in", "of", "yield", "await", "when", "if", "unless", "and",
                "or", "not",
            ].contains(word)
        }
        return "(,=:[!&|?{};+-*%<>~^".utf16.contains(prev)
    }

    func regex(_ i: Int, _ e: Int) -> Int? {
        var j = i + 1, cls = false
        while j < e {
            let c = u[j]
            if c == 10 { return nil }
            if c == 92 {
                j += 2
                continue
            }
            if c == 91 { cls = true } else if c == 93 { cls = false } else if c == 47 && !cls { break }
            j += 1
        }
        guard j < e else { return nil }
        j += 1
        while j < e && Lexer.alpha(u[j]) { j += 1 }
        return j
    }

    func prefixed(_ l: Lang, _ i: Int, _ e: Int) -> Int? {
        let c = u[i]
        switch l.name {
        case "swift":
            if c == 35 {
                var h = 0
                while at(i + h) == 35 { h += 1 }
                if at(i + h) == 34 {
                    let triple = starts("\"\"\"", i + h)
                    let r = Str(triple ? "\"\"\"" : "\"", multi: triple, interp: "\\(")
                    return string(l, r, i, e, skip: h, hashes: h, raw: true)
                }
                if at(i + h) == 47 {
                    var j = i + h + 1
                    while j < e && !(u[j] == 47 && at(j + 1) == 35) { j += 1 }
                    put(i, min(e, j + 1 + h), .string)
                    return min(e, j + 1 + h)
                }
                if h > 1 { return min(e, i + h - 1) }
            }
        case "rust":
            if c == 114 || c == 98 || c == 99 {
                var k = i + 1
                if c == 98 && at(k) == 114 { k += 1 }
                if c == 98 && at(k) == 39 {
                    var j = k + 1
                    if at(j) == 92 { j = escape(j, e) } else { j += 1 }
                    if at(j) == 39 {
                        put(i, j + 1, .number)
                        return j + 1
                    }
                    return nil
                }
                var h = 0
                while at(k + h) == 35 { h += 1 }
                if at(k + h) == 34 && (i == 0 || !Lexer.alpha(u[i - 1])) {
                    return string(
                        nil, Str("\"", multi: true), i, e, skip: k + h - i, hashes: h, raw: u[k - 1] == 114 || h > 0)
                }
            }
        case "cpp", "c", "objc":
            if (c == 82 || c == 76 || c == 117 || c == 85) && (i == 0 || !Lexer.alpha(u[i - 1])) {
                var k = i
                while k < i + 3 && Lexer.alpha(at(k)) && at(k) != 82 { k += 1 }
                if at(k) == 82 && at(k + 1) == 34 {
                    var d = k + 2
                    while d < e && u[d] != 40 && u[d] != 10 { d += 1 }
                    let delim = [41] + Array(u[(k + 2)..<d]) + [34]
                    var j = d
                    while j < e && !starts(delim, j) { j += 1 }
                    put(i, min(e, j + delim.count), .string)
                    return min(e, j + delim.count)
                }
                if k > i && at(k) == 34 { return string(l, Str("\""), i, e, skip: k - i) }
            }
        case "csharp":
            if c == 64 || c == 36 {
                var k = i
                var interp = false, verb = false
                while at(k) == 64 || at(k) == 36 {
                    if at(k) == 36 { interp = true } else { verb = true }
                    k += 1
                }
                if at(k) == 34 && k > i {
                    if starts("\"\"\"", k) {
                        return string(
                            l, Str("\"\"\"", esc: false, multi: true, interp: interp ? "{" : nil), i, e, skip: k - i)
                    }
                    return string(l, Str("\"", esc: !verb, multi: verb, interp: interp ? "{" : nil), i, e, skip: k - i)
                }
                if k > i + 1 { return min(e, k - 1) }
            }
        case "dart":
            if c == 114, at(i + 1) == 34 || at(i + 1) == 39, i == 0 || !Lexer.alpha(u[i - 1]) {
                return string(nil, Str(String(UnicodeScalar(at(i + 1))!)), i, e, skip: 1, raw: true)
            }
        case "lua":
            if let j = luaLong(i, e) {
                put(i, j, .string)
                return j
            }
        case "shell", "fish":
            if c == 60 && at(i + 1) == 60 && at(i + 2) != 60 {
                var k = i + 2
                if at(k) == 45 || at(k) == 126 { k += 1 }
                k = skipSpace(k, e)
                let quoted = at(k) == 39 || at(k) == 34
                if quoted { k += 1 }
                let a = k
                k = ident(k, e)
                guard k > a else { return nil }
                let tag = Array(u[a..<k])
                if quoted { k += 1 }
                put(i, k, .keyword)
                var j = eol(k, e)
                let body = j
                while j < e {
                    let ls = j + 1
                    let t = skipSpace(ls, e)
                    if starts(tag, t) && (t + tag.count >= e || u[t + tag.count] == 10) {
                        put(body, t, .string)
                        put(t, t + tag.count, .keyword)
                        return t + tag.count
                    }
                    j = eol(ls, e)
                }
                put(body, e, .string)
                return e
            }
            if c == 96 {
                let j = string(l, Str("`", multi: true, interp: "$"), i, e)
                return j
            }
        case "zig":
            if c == 92 && at(i + 1) == 92 {
                let j = eol(i, e)
                put(i, j, .string)
                return j
            }
        default: break
        }
        return nil
    }

    func jsx(_ l: Lang, _ i: Int, _ e: Int) -> Int {
        depth += 1
        defer { depth -= 1 }
        guard depth < 64 else { return e }
        put(i, i + 1, .punct)
        var j = i + 1
        let ns = j
        while j < e && (Lexer.alpha(u[j]) || Lexer.digit(u[j]) || u[j] == 46 || u[j] == 45 || u[j] == 58) { j += 1 }
        put(ns, j, Lexer.upper(at(ns)) ? .type : .tag)
        while j < e {
            let c = u[j]
            if c == 47 && at(j + 1) == 62 {
                put(j, j + 2, .punct)
                return j + 2
            }
            if c == 62 {
                put(j, j + 1, .punct)
                j += 1
                break
            }
            if c == 123 {
                let m = match(j, e, 123, 125)
                code(l, j + 1, m)
                j = min(e, m + 1)
                continue
            }
            if c == 34 || c == 39 {
                var k = j + 1
                while k < e && u[k] != c { k += 1 }
                put(j, min(e, k + 1), .string)
                j = min(e, k + 1)
                continue
            }
            if Lexer.alpha(c) {
                let k = ident(j, e, [45, 58])
                put(j, k, .attr)
                j = k
                continue
            }
            j += 1
        }
        while j < e {
            let c = u[j]
            if c == 123 {
                let m = match(j, e, 123, 125)
                code(l, j + 1, m)
                j = min(e, m + 1)
                continue
            }
            if c == 60 {
                if at(j + 1) == 47 {
                    var k = j + 2
                    while k < e && u[k] != 62 { k += 1 }
                    put(j, j + 2, .punct)
                    put(j + 2, k, Lexer.upper(at(j + 2)) ? .type : .tag)
                    put(k, min(e, k + 1), .punct)
                    return min(e, k + 1)
                }
                if Lexer.alpha(at(j + 1)) || at(j + 1) == 62 {
                    j = jsx(l, j, e)
                    continue
                }
            }
            j += 1
        }
        return e
    }

    func urlEnd(_ i: Int, _ e: Int) -> Int {
        var j = i
        while j < e && !Lexer.space(u[j]) && u[j] != 10 && u[j] != 34 && u[j] != 62 && u[j] != 41 { j += 1 }
        return j
    }

    func urls(_ s: Int, _ e: Int) {
        var i = s
        while i < e {
            if u[i] == 104 && (starts("https://", i) || starts("http://", i)) && (i == s || !Lexer.alpha(u[i - 1])) {
                let j = urlEnd(i, e)
                put(i, j, .url)
                i = j
                continue
            }
            i += 1
        }
    }
}
