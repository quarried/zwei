import Foundation

extension Lexer {
    func markup(_ s: Int, _ e: Int, html: Bool) {
        var i = s
        var lastTag = ""
        while i < e {
            let c = u[i]
            if c == 60 {
                if starts("<!--", i) {
                    var j = i + 4
                    while j < e && !starts("-->", j) { j += 1 }
                    commentBody(i, min(e, j + 3), .comment)
                    i = min(e, j + 3)
                    continue
                }
                if starts("<![CDATA[", i) {
                    var j = i + 9
                    while j < e && !starts("]]>", j) { j += 1 }
                    put(i, i + 9, .preproc)
                    put(i + 9, j, .string)
                    put(j, min(e, j + 3), .preproc)
                    i = min(e, j + 3)
                    continue
                }
                if at(i + 1) == 63 || at(i + 1) == 33 {
                    let close: [UInt16] = at(i + 1) == 63 ? [63, 62] : [62]
                    var j = i + 2
                    while j < e && !starts(close, j) { j += 1 }
                    if at(i + 1) == 63, starts("<?php", i), let php = Syntax.langs["php"] {
                        put(i, i + 5, .preproc)
                        code(php, i + 5, j)
                        put(j, min(e, j + 2), .preproc)
                    } else {
                        put(i, min(e, j + close.count), .preproc)
                    }
                    i = min(e, j + close.count)
                    continue
                }
                var j = i + 1
                let closing = at(j) == 47
                if closing { j += 1 }
                guard Lexer.alpha(at(j)) else {
                    i += 1
                    continue
                }
                put(i, j, .punct)
                let ns = j
                j = ident(j, e, [45, 58, 46])
                put(ns, j, .tag)
                let tag = word(ns, j).lowercased()
                while j < e && u[j] != 62 {
                    let d = u[j]
                    if d == 34 || d == 39 {
                        var k = j + 1
                        while k < e && u[k] != d { k += 1 }
                        put(j, min(e, k + 1), .string)
                        entities(j, k)
                        j = min(e, k + 1)
                        continue
                    }
                    if Lexer.alpha(d) {
                        let k = ident(j, e, [45, 58, 46])
                        put(j, k, .attr)
                        j = k
                        continue
                    }
                    if d == 47 || d == 61 { put(j, j + 1, .punct) }
                    j += 1
                }
                put(j, min(e, j + 1), .punct)
                i = min(e, j + 1)
                lastTag = closing ? "" : tag
                if html && !closing && (tag == "script" || tag == "style") {
                    var k = i
                    let end = Array("</\(tag)".utf16)
                    while k < e
                        && !(u[k] == 60 && at(k + 1) == 47 && word(k, min(e, k + end.count)).lowercased() == "</\(tag)")
                    { k += 1 }
                    run(tag == "style" ? "css" : "js", i, k)
                    i = k
                }
                continue
            }
            if c == 38 {
                var j = i + 1
                while j < e && j < i + 10 && (Lexer.alpha(u[j]) || Lexer.digit(u[j]) || u[j] == 35) { j += 1 }
                if at(j) == 59 {
                    put(i, j + 1, .escape)
                    i = j + 1
                    continue
                }
            }
            if lastTag == "key" && !Lexer.space(c) && c != 10 {
                var j = i
                while j < e && u[j] != 60 { j += 1 }
                put(i, j, .decl)
                lastTag = ""
                i = j
                continue
            }
            i += 1
        }
    }

    func entities(_ a: Int, _ b: Int) {
        var i = a
        while i < b {
            if u[i] == 38 {
                var j = i + 1
                while j < b && j < i + 10 && (Lexer.alpha(u[j]) || Lexer.digit(u[j]) || u[j] == 35) { j += 1 }
                if at(j) == 59 {
                    put(i, j + 1, .escape)
                    i = j + 1
                    continue
                }
            }
            i += 1
        }
    }

    func css(_ s: Int, _ e: Int) {
        var i = s, depth = 0, inValue = false, boundary = s
        while i < e {
            let c = u[i]
            if Lexer.space(c) || c == 10 {
                i += 1
                continue
            }
            if c == 47 && at(i + 1) == 42 {
                var j = i + 2
                while j < e && !starts("*/", j) { j += 1 }
                commentBody(i, min(e, j + 2), .comment)
                i = min(e, j + 2)
                continue
            }
            if c == 47 && at(i + 1) == 47 && (i == s || u[i - 1] != 58) {
                let j = eol(i, e)
                commentBody(i, j, .comment)
                i = j
                continue
            }
            if c == 34 || c == 39 {
                i = string(nil, Str(c == 34 ? "\"" : "'"), i, e)
                continue
            }
            if c == 123 {
                depth += 1
                inValue = false
                put(i, i + 1, .punct)
                i += 1
                continue
            }
            if c == 125 {
                depth = max(0, depth - 1)
                inValue = false
                put(i, i + 1, .punct)
                i += 1
                continue
            }
            if c == 59 {
                inValue = false
                put(i, i + 1, .punct)
                i += 1
                continue
            }
            if c == 64 && Lexer.alpha(at(i + 1)) {
                let j = ident(i + 1, e, [45])
                put(i, j, .keyword)
                i = j
                continue
            }
            if c == 36 && Lexer.alpha(at(i + 1)) || c == 45 && at(i + 1) == 45 {
                let j = ident(i + 1, e, [45])
                put(i, j, .variable)
                if !inValue && at(skipSpace(j, e)) == 58 {
                    inValue = true
                    put(skipSpace(j, e), skipSpace(j, e) + 1, .punct)
                    i = skipSpace(j, e) + 1
                    continue
                }
                i = j
                continue
            }
            if c == 33 && starts("!important", i) {
                put(i, i + 10, .keyword)
                i += 10
                continue
            }
            if !inValue && depth > 0 && boundary <= i {
                boundary = i
                while boundary < e && u[boundary] != 123 && u[boundary] != 59 && u[boundary] != 125 { boundary += 1 }
            }
            let selector = !inValue && (depth == 0 || at(boundary) == 123)
            if selector {
                if c == 46 || c == 35 {
                    let j = ident(i + 1, e, [45])
                    put(i, j, .typeDecl)
                    i = j
                    continue
                }
                if c == 58 {
                    var j = i + 1
                    if at(j) == 58 { j += 1 }
                    j = ident(j, e, [45])
                    put(i, j, .attr)
                    i = j
                    continue
                }
                if c == 91 {
                    let m = match(i, e, 91, 93)
                    put(i, min(e, m + 1), .attr)
                    i = min(e, m + 1)
                    continue
                }
                if c == 38 {
                    put(i, i + 1, .keyword)
                    i += 1
                    continue
                }
                if Lexer.alpha(c) {
                    let j = ident(i, e, [45])
                    put(i, j, .tag)
                    i = j
                    continue
                }
                if "(),>+~*".utf16.contains(c) { put(i, i + 1, .punct) }
                i += 1
                continue
            }
            if !inValue && Lexer.alpha(c) || c == 45 && Lexer.alpha(at(i + 1)) && !inValue {
                let j = ident(i, e, [45])
                let k = skipSpace(j, e)
                if at(k) == 58 {
                    put(i, j, .decl)
                    put(k, k + 1, .punct)
                    inValue = true
                    i = k + 1
                    continue
                }
                i = j
                continue
            }
            if c == 35 && Lexer.hex(at(i + 1)) {
                let j = ident(i + 1, e)
                put(i, j, .number)
                i = j
                continue
            }
            if Lexer.digit(c) || (c == 46 || c == 45) && Lexer.digit(at(i + 1)) {
                var j = i + 1
                while j < e && (Lexer.digit(u[j]) || u[j] == 46) { j += 1 }
                while j < e && (Lexer.alpha(u[j]) || u[j] == 37) { j += 1 }
                put(i, j, .number)
                i = j
                continue
            }
            if Lexer.alpha(c) || c == 45 {
                let j = ident(i, e, [45])
                if at(j) == 40 {
                    put(i, j, .function)
                    if word(i, j) == "url" {
                        let m = match(j, e, 40, 41)
                        put(j + 1, m, .url)
                        i = min(e, m + 1)
                        continue
                    }
                }
                i = j
                continue
            }
            if "(),:".utf16.contains(c) { put(i, i + 1, .punct) }
            i += 1
        }
    }
}
