import Foundation

extension Lexer {
    func diff(_ s: Int, _ e: Int) {
        var i = s
        while i < e {
            let le = eol(i, e)
            let c = at(i)
            if starts("diff ", i) || starts("index ", i) || starts("--- ", i) || starts("+++ ", i)
                || starts("new file", i) || starts("deleted file", i)
                || starts("similarity", i) || starts("rename ", i) || starts("Only in", i)
            {
                put(i, le, .meta)
            } else if c == 64 && at(i + 1) == 64 {
                var k = i + 2
                while k < le && !starts("@@", k) { k += 1 }
                put(i, min(le, k + 2), .hunk)
                put(min(le, k + 2), le, .comment)
            } else if c == 43 {
                put(i, min(e, le + 1), .add)
            } else if c == 45 {
                put(i, min(e, le + 1), .del)
            } else if c == 92 {
                put(i, le, .comment)
            }
            i = le + 1
        }
    }

    static let levels: [String: Tok] = [
        "ERROR": .error, "ERR": .error, "FATAL": .error, "CRITICAL": .error, "CRIT": .error, "PANIC": .error,
        "SEVERE": .error, "FAIL": .error,
        "FAILED": .error, "EMERG": .error, "ALERT": .error, "WARN": .warn, "WARNING": .warn, "INFO": .info,
        "NOTICE": .info, "DEBUG": .debug,
        "TRACE": .debug, "VERBOSE": .debug, "FINE": .debug, "E": .error, "W": .warn, "I": .info, "D": .debug,
        "V": .debug,
    ]

    func log(_ s: Int, _ e: Int) {
        var i = s
        while i < e {
            let le = eol(i, e)
            var j = i
            var first = true
            var lookahead = (le - i) * 12
            while j < le {
                let c = u[j]
                if Lexer.digit(c) {
                    var k = j
                    while k < le
                        && (Lexer.digit(u[k]) || "-:.TZ+/,".utf16.contains(u[k])
                            || u[k] == 32 && Lexer.digit(at(k + 1)) && k - j <= 11)
                    { k += 1 }
                    while k < le && (Lexer.hex(u[k]) || u[k] == 45 && Lexer.hex(at(k + 1)))
                        && !(j > i && Lexer.alpha(u[j - 1]))
                    { k += 1 }
                    let w = word(j, k)
                    let stamp = w.contains(":") && w.count >= 5 || w.filter({ $0 == "-" }).count == 2
                    put(j, k, stamp ? .comment : .number)
                    j = k
                    continue
                }
                if first, Lexer.upper(c),
                    let mon = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
                        .first(where: { starts($0, j) }),
                    Lexer.space(at(j + mon.count))
                {
                    var k = j + 4
                    while k < le && (Lexer.digit(u[k]) || u[k] == 58 || u[k] == 32) && k < j + 16 { k += 1 }
                    put(j, k, .comment)
                    j = k
                    continue
                }
                if Lexer.alpha(c) {
                    let k = ident(j, le, [46, 45])
                    let w = word(j, k)
                    if let t = Lexer.levels[w.uppercased()],
                        w.count > 1 || at(j - 1) == 32 && at(k) == 32 || at(j - 1) == 91 || at(j - 1) == 47
                    {
                        if w == w.uppercased() || at(j - 1) == 91 || at(j - 1) == 61 { put(j, k, t) }
                    } else if at(k) == 61 && Lexer.alpha(at(j)) {
                        put(j, k, .decl)
                    } else if w == "Exception" || w.hasSuffix("Error") || w.hasSuffix("Exception") {
                        put(j, k, .error)
                    } else if (w == "http" || w == "https") && starts("://", k) {
                        var m = k
                        while m < le && !Lexer.space(u[m]) && u[m] != 34 { m += 1 }
                        put(j, m, .url)
                        j = m
                        continue
                    }
                    j = k
                    first = false
                    continue
                }
                if c == 34 {
                    j = string(nil, Str("\""), j, le)
                    continue
                }
                if c == 91 && lookahead > 0 {
                    let m = match(j, le, 91, 93)
                    lookahead -= m - j
                    if m < le {
                        let w = word(j + 1, m)
                        if let t = Lexer.levels[w.uppercased()] {
                            put(j, m + 1, t)
                        } else if Lexer.digit(at(j + 1)) {
                            put(j, m + 1, .comment)
                        } else {
                            put(j, m + 1, .attr)
                        }
                        j = m + 1
                        continue
                    }
                }
                if !Lexer.space(c) { first = false }
                j += 1
            }
            i = le + 1
        }
    }

    func make(_ s: Int, _ e: Int) {
        var i = s
        let shell = Syntax.langs["shell"]!
        while i < e {
            var le = eol(i, e)
            while le < e && le > i && u[le - 1] == 92 { le = eol(le + 1, e) }
            if at(i) == 9 {
                var t = i + 1
                while at(t) == 64 || at(t) == 45 {
                    put(t, t + 1, .keyword)
                    t += 1
                }
                makeVars(t, le)
                code(shell, t, le)
                i = le + 1
                continue
            }
            let t = skipSpace(i, le)
            if at(t) == 35 {
                commentBody(t, le, .comment)
                i = le + 1
                continue
            }
            var cut = t
            while cut < le && !(u[cut] == 35 && u[cut - 1] != 92) { cut += 1 }
            if cut < le {
                commentBody(cut, le, .comment)
                le = cut
            }
            let k = ident(t, le, [45, 46, 47, 37])
            let w = word(t, k)
            if [
                "include", "-include", "sinclude", "ifeq", "ifneq", "ifdef", "ifndef", "else", "endif", "define",
                "endef", "export", "override", "unexport", "vpath",
            ].contains(w) {
                put(t, k, .keyword)
                makeVars(k, le)
                i = le + 1
                continue
            }
            var m = t
            while m < le && u[m] != 61 && u[m] != 58 && u[m] != 35 { m += 1 }
            if at(m) == 61
                || (at(m) == 58 || at(m) == 63 || at(m) == 43 || at(m) == 33) && at(m + 1) == 61 && at(m) != 35
            {
                var ke = m
                while ke > t && (Lexer.space(u[ke - 1]) || "?+!:".utf16.contains(u[ke - 1])) { ke -= 1 }
                put(t, ke, .decl)
                makeVars(m, le)
                urls(m, le)
            } else if at(m) == 58 && m > t {
                put(t, m, w.hasPrefix(".") ? .preproc : .typeDecl)
                put(m, m + 1, .punct)
                makeVars(m + 1, le)
            } else {
                makeVars(t, le)
            }
            i = le + 1
        }
    }

    func makeVars(_ a: Int, _ b: Int) {
        depth += 1
        defer { depth -= 1 }
        guard depth < 64 else { return }
        var i = a
        while i < b {
            if u[i] == 36 {
                if at(i + 1) == 40 || at(i + 1) == 123 {
                    let (o, c): (UInt16, UInt16) = at(i + 1) == 40 ? (40, 41) : (123, 125)
                    let m = match(i + 1, b, o, c)
                    let k = ident(i + 2, m, [45, 46])
                    if at(k) == 32 {
                        put(i, k, .function)
                        makeVars(k, m)
                        put(m, min(b, m + 1), .function)
                    } else {
                        put(i, min(b, m + 1), .variable)
                    }
                    i = min(b, m + 1)
                    continue
                }
                put(i, min(b, i + 2), .variable)
                i += 2
                continue
            }
            i += 1
        }
    }

    func docker(_ s: Int, _ e: Int) {
        var i = s
        let shell = Syntax.langs["shell"]!
        while i < e {
            var le = eol(i, e)
            let t = skipSpace(i, le)
            if at(t) == 35 {
                commentBody(
                    t, le, starts("# syntax", t) || starts("# escape", t) || starts("# check", t) ? .preproc : .comment)
                i = le + 1
                continue
            }
            while le < e && le > i && u[le - 1] == 92 { le = eol(le + 1, e) }
            let k = ident(t, le)
            let w = word(t, k).uppercased()
            guard
                [
                    "FROM", "RUN", "CMD", "LABEL", "EXPOSE", "ENV", "ADD", "COPY", "ENTRYPOINT", "VOLUME", "USER",
                    "WORKDIR", "ARG", "ONBUILD", "STOPSIGNAL", "HEALTHCHECK", "SHELL", "MAINTAINER",
                ].contains(w)
            else {
                code(shell, t, le)
                i = le + 1
                continue
            }
            put(t, k, .keyword)
            var j = skipSpace(k, le)
            while starts("--", j) {
                var q = j
                while q < le && !Lexer.space(u[q]) { q += 1 }
                put(j, q, .attr)
                j = skipSpace(q, le)
            }
            if ["RUN", "CMD", "ENTRYPOINT", "SHELL", "HEALTHCHECK", "ONBUILD"].contains(w) {
                if at(j) == 91 { json(j, le) } else { code(shell, j, le) }
            } else if w == "FROM" {
                var q = j
                while q < le {
                    let r = ident(q, le, [45, 46, 47, 58])
                    if r > q {
                        let x = word(q, r)
                        if x.uppercased() == "AS" {
                            put(q, r, .keyword)
                            let n = skipSpace(r, le)
                            put(n, ident(n, le, [45, 46]), .typeDecl)
                            break
                        }
                        put(q, r, .type)
                        q = r
                    } else {
                        q += 1
                    }
                }
                makeVars(j, le)
            } else {
                env(j, le)
            }
            i = le + 1
        }
    }

    func latex(_ s: Int, _ e: Int) {
        var i = s
        var math = false, mathStart = 0
        while i < e {
            let c = u[i]
            if c == 37 && (i == s || u[i - 1] != 92) {
                let j = eol(i, e)
                commentBody(i, j, .comment)
                i = j
                continue
            }
            if c == 92 {
                if Lexer.alpha(at(i + 1)) {
                    var j = i + 1
                    while j < e && (Lexer.upper(u[j]) || u[j] >= 97 && u[j] <= 122 || u[j] == 64) { j += 1 }
                    if at(j) == 42 { j += 1 }
                    let w = word(i + 1, j)
                    put(
                        i, j,
                        ["begin", "end"].contains(w)
                            ? .keyword
                            : ["section", "subsection", "subsubsection", "chapter", "part", "paragraph", "title"]
                                .contains(w.replacingOccurrences(of: "*", with: "")) ? .keyword : .function)
                    if ["begin", "end"].contains(w) && at(j) == 123 {
                        let m = match(j, e, 123, 125)
                        put(j + 1, m, .typeDecl)
                        i = min(e, m + 1)
                        continue
                    }
                    if ["section", "subsection", "subsubsection", "chapter", "part", "title", "paragraph"].contains(
                        w.replacingOccurrences(of: "*", with: "")) && at(j) == 123
                    {
                        let m = match(j, e, 123, 125)
                        put(j + 1, m, .heading)
                        i = min(e, m + 1)
                        continue
                    }
                    i = j
                    continue
                }
                if at(i + 1) == 40 || at(i + 1) == 91 {
                    math = true
                    mathStart = i
                    i += 2
                    continue
                }
                if (at(i + 1) == 41 || at(i + 1) == 93) && math {
                    put(mathStart, i + 2, .string)
                    math = false
                    i += 2
                    continue
                }
                put(i, i + 2, .escape)
                i += 2
                continue
            }
            if c == 36 {
                let dbl = at(i + 1) == 36
                if math {
                    put(mathStart, i + (dbl ? 2 : 1), .string)
                    math = false
                } else {
                    math = true
                    mathStart = i
                }
                i += dbl ? 2 : 1
                continue
            }
            if c == 64 && Lexer.alpha(at(i + 1)) && !math {
                let j = ident(i + 1, e)
                put(i, j, .keyword)
                if at(j) == 123 {
                    var k = j + 1
                    while k < e && u[k] != 44 && u[k] != 10 { k += 1 }
                    put(j + 1, k, .typeDecl)
                }
                i = j
                continue
            }
            if !math && Lexer.alpha(c) && (i == s || u[i - 1] == 10 || Lexer.space(u[i - 1]))
                && at(skipSpace(ident(i, e), e)) == 61
            {
                let j = ident(i, e)
                put(i, j, .decl)
                i = j
                continue
            }
            if "{}[]".utf16.contains(c) && !math { put(i, i + 1, .punct) } else if c == 38 { put(i, i + 1, .keyword) }
            i += 1
        }
        if math { put(mathStart, e, .string) }
    }

    func typst(_ s: Int, _ e: Int) {
        depth += 1
        defer { depth -= 1 }
        guard depth < 64 else { return }
        var i = s
        var lineStart = true
        let codeLang = Syntax.langs["typstc"]!
        while i < e {
            let c = u[i]
            if c == 10 {
                lineStart = true
                i += 1
                continue
            }
            if Lexer.space(c) {
                i += 1
                continue
            }
            let ls = lineStart
            lineStart = false
            if c == 47 && at(i + 1) == 47 {
                let j = eol(i, e)
                commentBody(i, j, .comment)
                i = j
                continue
            }
            if c == 47 && at(i + 1) == 42 {
                var j = i + 2
                while j < e && !starts("*/", j) { j += 1 }
                commentBody(i, min(e, j + 2), .comment)
                i = min(e, j + 2)
                continue
            }
            if ls && c == 61 {
                let j = eol(i, e)
                put(i, j, .heading)
                i = j
                continue
            }
            if ls && (c == 45 || c == 43) && Lexer.space(at(i + 1)) {
                put(i, i + 1, .keyword)
                i += 1
                continue
            }
            if c == 92 {
                put(i, min(e, i + 2), .escape)
                i += 2
                continue
            }
            if c == 96 {
                if starts("```", i) {
                    let le = eol(i, e)
                    let lang = word(i + 3, le).trimmingCharacters(in: .whitespaces)
                    var j = le
                    while j < e && !starts("```", j) { j += 1 }
                    put(i, le, .punct)
                    if let l = Syntax.canonical(lang), !lang.isEmpty { run(l, le, j) } else { put(le, j, .code) }
                    put(j, min(e, j + 3), .punct)
                    i = min(e, j + 3)
                    continue
                }
                var j = i + 1
                while j < e && u[j] != 96 { j += 1 }
                put(i, min(e, j + 1), .code)
                i = min(e, j + 1)
                continue
            }
            if c == 36 {
                var j = i + 1
                while j < e && u[j] != 36 {
                    if u[j] == 92 { j += 1 }
                    j += 1
                }
                put(i, min(e, j + 1), .number)
                i = min(e, j + 1)
                continue
            }
            if c == 42 || c == 95 {
                var j = i + 1
                while j < e && u[j] != c && u[j] != 10 { j += 1 }
                if j < e && u[j] == c {
                    put(i, j + 1, c == 42 ? .strong : .emph)
                    i = j + 1
                    continue
                }
            }
            if c == 60 && Lexer.alpha(at(i + 1)) {
                var j = i + 1
                while j < e && (Lexer.alpha(u[j]) || Lexer.digit(u[j]) || u[j] == 45 || u[j] == 58 || u[j] == 46) {
                    j += 1
                }
                if at(j) == 62 {
                    put(i, j + 1, .attr)
                    i = j + 1
                    continue
                }
            }
            if c == 64 && Lexer.alpha(at(i + 1)) {
                let j = ident(i + 1, e, [45])
                put(i, j, .attr)
                i = j
                continue
            }
            if c == 35 {
                if at(i + 1) == 123 || at(i + 1) == 40 || at(i + 1) == 91 {
                    let (o, cl): (UInt16, UInt16) =
                        at(i + 1) == 123 ? (123, 125) : at(i + 1) == 40 ? (40, 41) : (91, 93)
                    let m = match(i + 1, e, o, cl)
                    put(i, i + 2, .keyword)
                    if o == 91 { typst(i + 2, m) } else { code(codeLang, i + 2, m) }
                    put(m, min(e, m + 1), .keyword)
                    i = min(e, m + 1)
                    continue
                }
                if Lexer.alpha(at(i + 1)) {
                    var j = ident(i + 1, e, [45])
                    while at(j) == 46 && Lexer.alpha(at(j + 1)) { j = ident(j + 1, e, [45]) }
                    let w = word(i + 1, j)
                    if codeLang.kw.contains(w) || codeLang.consts.contains(w) {
                        put(i, j, .keyword)
                        var k = j
                        var depth = 0
                        while k < e {
                            let d = u[k]
                            if d == 40 || d == 91 || d == 123 {
                                depth += 1
                            } else if d == 41 || d == 93 || d == 125 {
                                if depth == 0 { break }
                                depth -= 1
                            }
                            if d == 10 && depth == 0 { break }
                            k += 1
                        }
                        code(codeLang, j, k)
                        i = k
                        continue
                    }
                    put(i, j, .function)
                    i = j
                    while i < e && (u[i] == 40 || u[i] == 91) {
                        if u[i] == 40 {
                            let m = match(i, e, 40, 41)
                            code(codeLang, i + 1, m)
                            i = min(e, m + 1)
                        } else {
                            let m = match(i, e, 91, 93)
                            put(i, i + 1, .punct)
                            typst(i + 1, m)
                            put(m, min(e, m + 1), .punct)
                            i = min(e, m + 1)
                        }
                    }
                    continue
                }
            }
            if c == 104 && (starts("https://", i) || starts("http://", i)) {
                var j = i
                while j < e && !Lexer.space(u[j]) && u[j] != 10 && u[j] != 41 && u[j] != 93 { j += 1 }
                put(i, j, .url)
                i = j
                continue
            }
            i += 1
        }
    }
}
