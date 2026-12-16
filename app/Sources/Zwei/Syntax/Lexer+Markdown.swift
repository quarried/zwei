import Foundation

extension Lexer {
    func inline(_ a: Int, _ b: Int) {
        var i = a
        var lookahead = (b - a) * 12, tags = true
        while i < b {
            let c = u[i]
            if c == 92 && i + 1 < b && !Lexer.alpha(u[i + 1]) {
                put(i, i + 2, .escape)
                i += 2
                continue
            }
            if c == 96 {
                var k = i
                while k < b && u[k] == 96 { k += 1 }
                let ticks = k - i
                var j = k
                while j < b {
                    if u[j] == 96 {
                        var m = j
                        while m < b && u[m] == 96 { m += 1 }
                        if m - j == ticks {
                            j = m
                            break
                        }
                        j = m
                        continue
                    }
                    j += 1
                }
                put(i, j, .code)
                i = j
                continue
            }
            if (c == 42 || c == 95) && at(i + 1) == c && !Lexer.space(at(i + 2)) {
                var j = i + 2
                while j + 1 < b && !(u[j] == c && u[j + 1] == c) { j += 1 }
                if j + 1 < b {
                    put(i, j + 2, .strong)
                    i = j + 2
                    continue
                }
            }
            if (c == 42 || c == 95) && !Lexer.space(at(i + 1)) && at(i + 1) != c
                && (c == 42 || i == a || !Lexer.alpha(u[i - 1]))
            {
                var j = i + 1
                while j < b && u[j] != c { j += 1 }
                if j < b && j > i + 1 && (c == 42 || !Lexer.alpha(at(j + 1))) {
                    put(i, j + 1, .emph)
                    i = j + 1
                    continue
                }
            }
            if c == 126 && at(i + 1) == 126 {
                var j = i + 2
                while j + 1 < b && !(u[j] == 126 && u[j + 1] == 126) { j += 1 }
                put(i, min(b, j + 2), .comment)
                i = min(b, j + 2)
                continue
            }
            if lookahead > 0, c == 91 || c == 33 && at(i + 1) == 91 {
                let o = c == 33 ? i + 1 : i
                let m = match(o, b, 91, 93)
                lookahead -= m - o
                if m < b && at(m + 1) == 40 {
                    let p = match(m + 1, b, 40, 41)
                    put(i, o + 1, .punct)
                    put(o + 1, m, .typeDecl)
                    put(m, m + 2, .punct)
                    put(m + 2, p, .url)
                    put(p, min(b, p + 1), .punct)
                    i = min(b, p + 1)
                    continue
                }
                if m < b && at(m + 1) == 91 {
                    let p = match(m + 1, b, 91, 93)
                    put(o + 1, m, .typeDecl)
                    put(m + 1, min(b, p + 1), .attr)
                    i = min(b, p + 1)
                    continue
                }
            }
            if tags && c == 60 && (Lexer.alpha(at(i + 1)) || at(i + 1) == 47) {
                var j = i + 1
                while j < b && u[j] != 62 && u[j] != 10 { j += 1 }
                if j < b {
                    if starts("<http", i) { put(i, j + 1, .url) } else { markup(i, j + 1, html: true) }
                    i = j + 1
                    continue
                }
                tags = false
            }
            if c == 104 && (starts("https://", i) || starts("http://", i)) {
                var j = i
                while j < b && !Lexer.space(u[j]) && u[j] != 41 { j += 1 }
                put(i, j, .url)
                i = j
                continue
            }
            i += 1
        }
    }

    func markdown(_ s: Int, _ e: Int) {
        var i = s
        if starts("---\n", s) {
            var j = s + 4
            while j < e && !(u[j - 1] == 10 && starts("---", j)) { j = eol(j, e) + 1 }
            if j < e {
                put(s, s + 3, .preproc)
                yaml(s + 4, j)
                put(j, j + 3, .preproc)
                i = eol(j, e) + 1
            }
        }
        var fence: (UInt16, Int, String, Int)? = nil
        while i < e {
            let le = eol(i, e)
            let t = skipSpace(i, le)
            let c = at(t)
            if let f = fence {
                var k = t
                while k < le && u[k] == f.0 { k += 1 }
                if k - t >= f.1 && t - i < 4 && skipSpace(k, le) == le {
                    if let lang = Syntax.canonical(f.2) { run(lang, f.3, max(f.3, i - 1)) } else { put(f.3, i, .code) }
                    put(t, le, .punct)
                    fence = nil
                }
                i = le + 1
                continue
            }
            if (c == 96 || c == 126) && t - i < 4 {
                var k = t
                while k < le && u[k] == c { k += 1 }
                if k - t >= 3 {
                    let info =
                        word(skipSpace(k, le), le).split(separator: " ").first.map {
                            String($0).trimmingCharacters(in: CharacterSet(charactersIn: "{}."))
                        } ?? ""
                    put(t, k, .punct)
                    put(k, le, .attr)
                    fence = (c, k - t, info, min(e, le + 1))
                    i = le + 1
                    continue
                }
            }
            if c == 35 {
                var k = t
                while k < le && u[k] == 35 { k += 1 }
                if k - t <= 6 && (k == le || Lexer.space(u[k])) {
                    put(t, le, .heading)
                    inline(k, le)
                    i = le + 1
                    continue
                }
            }
            if (c == 45 || c == 42 || c == 95) {
                var k = t, count = 0
                while k < le && (u[k] == c || Lexer.space(u[k])) {
                    if u[k] == c { count += 1 }
                    k += 1
                }
                if k == le && count >= 3 {
                    put(t, le, .punct)
                    i = le + 1
                    continue
                }
            }
            if c == 61 && i > s {
                var k = t
                while k < le && u[k] == 61 { k += 1 }
                if skipSpace(k, le) == le {
                    put(t, le, .heading)
                    i = le + 1
                    continue
                }
            }
            var k = t
            while at(k) == 62 {
                put(k, k + 1, .comment)
                k = skipSpace(k + 1, le)
            }
            if (at(k) == 45 || at(k) == 42 || at(k) == 43) && Lexer.space(at(k + 1)) {
                put(k, k + 1, .keyword)
                k = skipSpace(k + 1, le)
                if at(k) == 91 && at(k + 2) == 93 {
                    put(k, k + 3, .keyword)
                    k += 3
                }
            } else if Lexer.digit(at(k)) {
                var d = k
                while Lexer.digit(at(d)) { d += 1 }
                if (at(d) == 46 || at(d) == 41) && Lexer.space(at(d + 1)) {
                    put(k, d + 1, .keyword)
                    k = d + 1
                }
            }
            if at(k) == 124 {
                var q = k
                while q < le {
                    if u[q] == 124 { put(q, q + 1, .punct) }
                    q += 1
                }
                var dash = true
                for z in k..<le where !"|-: ".utf16.contains(u[z]) {
                    dash = false
                    break
                }
                if dash { put(k, le, .punct) }
            }
            if at(k) == 60 && Lexer.alpha(at(k + 1)) && k == t {
                markup(k, le, html: true)
                i = le + 1
                continue
            }
            inline(k, le)
            i = le + 1
        }
        if let f = fence {
            if let lang = Syntax.canonical(f.2) { run(lang, f.3, e) } else { put(f.3, e, .code) }
        }
    }
}
