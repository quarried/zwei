import Foundation

extension Lexer {
    func json(_ s: Int, _ e: Int) {
        var i = s
        while i < e {
            let c = u[i]
            if c == 34 {
                var j = i + 1
                while j < e && u[j] != 34 && u[j] != 10 {
                    if u[j] == 92 { j += 1 }
                    j += 1
                }
                j = min(e, j + 1)
                var k = j
                while k < e && (Lexer.space(u[k]) || u[k] == 10) { k += 1 }
                if at(k) == 58 { put(i, j, .decl) } else { _ = string(nil, Str("\""), i, e) }
                i = j
                continue
            }
            if c == 47 && (at(i + 1) == 47 || at(i + 1) == 42) {
                let j =
                    at(i + 1) == 47
                    ? eol(i, e)
                    : {
                        var k = i + 2
                        while k < e && !starts("*/", k) { k += 1 }
                        return min(e, k + 2)
                    }()
                commentBody(i, j, .comment)
                i = j
                continue
            }
            if Lexer.digit(c) || c == 45 && Lexer.digit(at(i + 1)) {
                let j = number(c == 45 ? i + 1 : i, e)
                put(i, j, .number)
                i = j
                continue
            }
            if Lexer.alpha(c) {
                let j = ident(i, e)
                if ["true", "false", "null", "NaN", "Infinity"].contains(word(i, j)) { put(i, j, .keyword) }
                i = j
                continue
            }
            if "{}[],:".utf16.contains(c) { put(i, i + 1, .punct) }
            i += 1
        }
    }

    func scalar(_ a: Int, _ b: Int) {
        var e = b
        while e > a && Lexer.space(u[e - 1]) { e -= 1 }
        guard e > a else { return }
        let w = word(a, e)
        let lw = w.lowercased()
        if ["true", "false", "yes", "no", "on", "off", "null", "~", "nil", "none"].contains(lw) {
            put(a, e, .keyword)
            return
        }
        if Lexer.digit(u[a]) || (u[a] == 45 || u[a] == 43 || u[a] == 46) && Lexer.digit(at(a + 1)) {
            var ok = true
            for k in a..<e where !(Lexer.hex(u[k]) || "-+.:_xXoOT Z".utf16.contains(u[k])) {
                ok = false
                break
            }
            if ok {
                put(a, e, .number)
                return
            }
        }
        urls(a, e)
    }

    func yamlValue(_ a: Int, _ b: Int) {
        var i = a
        var start = -1
        func flush(_ k: Int) {
            if start >= 0 {
                scalar(start, k)
                start = -1
            }
        }
        while i < b {
            let c = u[i]
            if c == 35 && (i == a || Lexer.space(u[i - 1])) {
                flush(i)
                commentBody(i, b, .comment)
                return
            }
            if start < 0 && (c == 34 || c == 39) {
                let j = string(nil, Str(c == 34 ? "\"" : "'", esc: c == 34), i, b)
                i = j
                continue
            }
            if start < 0 && (c == 38 || c == 42) && Lexer.alpha(at(i + 1)) {
                let j = ident(i + 1, b, [45, 46])
                put(i, j, .attr)
                i = j
                continue
            }
            if start < 0 && c == 33 {
                var j = i + 1
                while j < b && !Lexer.space(u[j]) { j += 1 }
                put(i, j, .keyword)
                i = j
                continue
            }
            if "[]{},".utf16.contains(c) {
                flush(i)
                put(i, i + 1, .punct)
                i += 1
                continue
            }
            if c == 58 && (at(i + 1) == 32 || i + 1 == b) && start >= 0 {
                put(start, i, .decl)
                start = -1
                put(i, i + 1, .punct)
                i += 1
                continue
            }
            if start < 0 && !Lexer.space(c) { start = i }
            i += 1
        }
        flush(b)
    }

    func yaml(_ s: Int, _ e: Int) {
        var i = s
        var block = -1
        while i < e {
            let le = eol(i, e)
            var t = skipSpace(i, le)
            let indent = t - i
            if block >= 0 {
                if t == le || indent > block {
                    put(i, le, .string)
                    i = le + 1
                    continue
                }
                block = -1
            }
            if t == le {
                i = le + 1
                continue
            }
            if at(t) == 35 {
                commentBody(t, le, .comment)
                i = le + 1
                continue
            }
            if indent == 0 && (starts("---", t) || starts("...", t) || at(t) == 37) {
                put(t, le, .preproc)
                i = le + 1
                continue
            }
            while at(t) == 45 && (at(t + 1) == 32 || t + 1 == le) {
                put(t, t + 1, .keyword)
                t = skipSpace(t + 1, le)
            }
            var k = t
            if at(k) == 34 || at(k) == 39 {
                let q = at(k)
                k += 1
                while k < le && u[k] != q { k += 1 }
                k += 1
            } else {
                while k < le && !(u[k] == 58 && (k + 1 == le || Lexer.space(at(k + 1))))
                    && !(u[k] == 35 && Lexer.space(at(k - 1)))
                { k += 1 }
            }
            var v = t
            if at(k) == 58 && (k + 1 == le || Lexer.space(at(k + 1))) && at(t) != 123 && at(t) != 91 {
                put(t, k, .decl)
                put(k, k + 1, .punct)
                v = k + 1
            }
            let vs = skipSpace(v, le)
            if at(vs) == 124 || at(vs) == 62 {
                var q = vs + 1
                while q < le && "+-0123456789".utf16.contains(u[q]) { q += 1 }
                if q == le || Lexer.space(at(q)) || at(skipSpace(q, le)) == 35 {
                    put(vs, q, .keyword)
                    if q < le { yamlValue(q, le) }
                    block = indent
                    i = le + 1
                    continue
                }
            }
            yamlValue(v, le)
            i = le + 1
        }
    }

    func value(_ a: Int, _ b: Int, interp: Bool) {
        var i = a
        while i < b {
            let c = u[i]
            if c == 35 && (i == a || Lexer.space(u[i - 1])) {
                commentBody(i, eol(i, b), .comment)
                i = eol(i, b)
                continue
            }
            if starts("\"\"\"", i) {
                i = string(nil, Str("\"\"\"", multi: true), i, b)
                continue
            }
            if starts("'''", i) {
                i = string(nil, Str("'''", esc: false, multi: true), i, b)
                continue
            }
            if c == 34 {
                if interp, let env = Syntax.langs["shell"] {
                    i = string(env, Str("\"", interp: "$"), i, b)
                } else {
                    i = string(nil, Str("\""), i, b)
                }
                continue
            }
            if c == 39 {
                i = string(nil, Str("'", esc: false), i, b)
                continue
            }
            if c == 36 && interp && (at(i + 1) == 123 || Lexer.alpha(at(i + 1))) {
                let j = at(i + 1) == 123 ? min(b, match(i + 1, b, 123, 125) + 1) : ident(i + 1, b)
                put(i, j, .variable)
                i = j
                continue
            }
            if Lexer.digit(c) || (c == 45 || c == 43) && Lexer.digit(at(i + 1)) {
                var j = i + 1
                while j < b && (Lexer.hex(u[j]) || "-:._+TZxob".utf16.contains(u[j])) { j += 1 }
                put(i, j, .number)
                i = j
                continue
            }
            if Lexer.alpha(c) {
                let j = ident(i, b, [45])
                let w = word(i, j)
                if ["true", "false", "yes", "no", "on", "off", "null", "inf", "nan"].contains(w.lowercased()) {
                    put(i, j, .keyword)
                } else if at(skipSpace(j, b)) == 61 {
                    put(i, j, .decl)
                } else if (w == "https" || w == "http") && starts("://", j) {
                    let end = urlEnd(j, b)
                    put(i, end, .url)
                    i = end
                    continue
                }
                i = j
                continue
            }
            if "[]{},=".utf16.contains(c) { put(i, i + 1, .punct) }
            i += 1
        }
    }

    func toml(_ s: Int, _ e: Int) {
        var i = s
        while i < e {
            let le = eol(i, e)
            let t = skipSpace(i, le)
            if at(t) == 35 {
                commentBody(t, le, .comment)
                i = le + 1
                continue
            }
            if at(t) == 91 {
                var k = t
                while k < le && u[k] != 35 { k += 1 }
                var end = k
                while end > t && Lexer.space(u[end - 1]) { end -= 1 }
                put(t, end, .typeDecl)
                if k < le { commentBody(k, le, .comment) }
                i = le + 1
                continue
            }
            var k = t
            while k < le && u[k] != 61 {
                if u[k] == 34 || u[k] == 39 {
                    let q = u[k]
                    k += 1
                    while k < le && u[k] != q { k += 1 }
                }
                k += 1
            }
            if k < le {
                var ke = k
                while ke > t && Lexer.space(u[ke - 1]) { ke -= 1 }
                put(t, ke, .decl)
                put(k, k + 1, .punct)
                var end = le
                let vs = skipSpace(k + 1, le)
                if starts("\"\"\"", vs) || starts("'''", vs) || at(vs) == 91 {
                    let close: [UInt16] = at(vs) == 91 ? [] : Array(u[vs..<(vs + 3)])
                    if !close.isEmpty {
                        var j = vs + 3
                        while j < e && !starts(close, j) { j += 1 }
                        end = max(le, min(e, j + 3))
                    } else {
                        end = max(le, min(e, match(vs, e, 91, 93) + 1))
                        end = eol(end, e)
                    }
                }
                value(k + 1, end, interp: false)
                i = end + 1
                continue
            }
            i = le + 1
        }
    }

    func ini(_ s: Int, _ e: Int) {
        var i = s
        while i < e {
            let le = eol(i, e)
            let t = skipSpace(i, le)
            let c = at(t)
            if t < le && (c == 35 || c == 59) {
                commentBody(t, le, .comment)
                i = le + 1
                continue
            }
            if c == 91 {
                let m = match(t, le, 91, 93)
                put(t, min(le, m + 1), .typeDecl)
                i = le + 1
                continue
            }
            var k = t
            while k < le && u[k] != 61 && u[k] != 58 { k += 1 }
            if k < le && k > t {
                var ke = k
                while ke > t && Lexer.space(u[ke - 1]) { ke -= 1 }
                put(t, ke, .decl)
                put(k, k + 1, .punct)
                value(k + 1, le, interp: true)
            } else if t < le {
                urls(t, le)
            }
            i = le + 1
        }
    }

    func env(_ s: Int, _ e: Int) {
        var i = s
        while i < e {
            let le = eol(i, e)
            var t = skipSpace(i, le)
            if at(t) == 35 {
                commentBody(t, le, .comment)
                i = le + 1
                continue
            }
            if starts("export ", t) {
                put(t, t + 6, .keyword)
                t = skipSpace(t + 7, le)
            }
            var k = t
            while k < le && u[k] != 61 { k += 1 }
            if k < le {
                put(t, k, .decl)
                put(k, k + 1, .punct)
                value(k + 1, le, interp: true)
            }
            i = le + 1
        }
    }

    func csv(_ s: Int, _ e: Int) {
        let sep: UInt16 = {
            var counts: [UInt16: Int] = [44: 0, 9: 0, 59: 0, 124: 0]
            var k = s
            while k < min(e, s + 2000) && u[k] != 10 {
                if counts[u[k]] != nil { counts[u[k]]! += 1 }
                k += 1
            }
            return counts.max { $0.value < $1.value }?.key ?? 44
        }()
        var i = s, col = 0, start = s, quoted = false
        let kinds: [Tok] = [.decl, .keyword, .constant, .attr, .type, .string]
        while i <= e {
            let c = i < e ? u[i] : 10
            if c == 34 { quoted.toggle() }
            if !quoted && (c == sep || c == 10) {
                put(start, i, kinds[col % kinds.count])
                if c == sep { put(i, i + 1, .punct) }
                col = c == 10 ? 0 : col + 1
                start = i + 1
            }
            i += 1
        }
    }
}
