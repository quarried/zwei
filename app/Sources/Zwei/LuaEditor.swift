import AppKit

enum LuaHighlight {
    static let keywords: Set<String> = LuaLexer.keywords.subtracting(["true", "false", "nil"])

    struct State: Equatable { var word = "", sym: UInt16 = 0 }

    static func lex(
        _ u: [UInt16], from: Int = 0, _ state: State = State(), stop: (Int, State) -> Bool = { _, _ in false }
    )
        -> (spans: [Span], lines: [Int], states: [State?], end: Int)
    {
        var out: [Span] = [], lines: [Int] = [], states: [State?] = []
        let n = u.count
        var i = from
        var prevWord = state.word, prevSym = state.sym
        func nl(_ k: Int) {
            lines.append(k)
            states.append(nil)
        }
        @inline(__always) func at(_ k: Int) -> UInt16 { k < n ? u[k] : 0 }
        func put(_ a: Int, _ b: Int, _ t: Tok) { if b > a { out.append(Span(a: Int32(a), b: Int32(b), t: t)) } }
        func level(_ k: Int) -> Int? {
            guard at(k) == 91 else { return nil }
            var j = k + 1
            while at(j) == 61 { j += 1 }
            return at(j) == 91 ? j - k - 1 : nil
        }
        func long(_ from: Int, _ eq: Int) -> Int {
            var j = from
            while j < n {
                if u[j] == 10 { nl(j + 1) }
                if u[j] == 93 {
                    var k = j + 1
                    while at(k) == 61 { k += 1 }
                    if k - j - 1 == eq, at(k) == 93 { return k + 1 }
                }
                j += 1
            }
            return n
        }
        func word(_ a: Int, _ b: Int) -> String { String(decoding: u[a..<b], as: UTF16.self) }
        while i < n {
            let c = u[i]
            if c == 10 {
                i += 1
                let st = State(word: prevWord, sym: prevSym)
                lines.append(i)
                states.append(st)
                if stop(i, st) { return (out, lines, states, i) }
                continue
            }
            if c == 32 || c == 9 || c == 13 || c == 11 || c == 12 {
                i += 1
                continue
            }
            let s = i
            if c == 45, at(i + 1) == 45 {
                if let eq = level(i + 2) {
                    i = long(i + 4 + eq, eq)
                    put(s, i, .comment)
                } else {
                    while i < n, u[i] != 10 { i += 1 }
                    if at(s + 2) == 45, at(s + 3) == 64 {
                        put(s, s + 3, .doc)
                        var k = s + 4
                        while k < i, LuaLexer.name(u[k]) { k += 1 }
                        put(s + 3, k, .docTag)
                        put(k, i, .doc)
                    } else {
                        put(s, i, at(s + 2) == 45 ? .doc : .comment)
                    }
                }
                prevSym = 0
                continue
            }
            if c == 34 || c == 39 {
                i += 1
                var run = s
                while i < n, u[i] != c, u[i] != 10 {
                    if u[i] == 92 {
                        put(run, i, .string)
                        let e = i
                        i += 1
                        switch at(i) {
                        case 120:
                            i += 1
                            for _ in 0..<2
                            where LuaLexer.digit(at(i)) || (65...70).contains(at(i)) || (97...102).contains(at(i)) {
                                i += 1
                            }
                        case 117:
                            i += 1
                            if at(i) == 123 {
                                while i < n, u[i] != 125, u[i] != 10, u[i] != c { i += 1 }
                                if at(i) == 125 { i += 1 }
                            }
                        case 122:
                            i += 1
                            while i < n, [9, 10, 13, 32].contains(u[i]) {
                                if u[i] == 10 { nl(i + 1) }
                                i += 1
                            }
                        case 48...57:
                            var d = 0
                            while d < 3, LuaLexer.digit(at(i)) {
                                i += 1
                                d += 1
                            }
                        case 13 where at(i + 1) == 10:
                            nl(i + 2)
                            i += 2
                        case 10:
                            nl(i + 1)
                            i += 1
                        default: i += 1
                        }
                        i = min(i, n)
                        put(e, i, .escape)
                        run = i
                    } else {
                        i += 1
                    }
                }
                if i < n, u[i] == c { i += 1 }
                put(run, i, .string)
                prevSym = 0
                prevWord = ""
                continue
            }
            if let eq = level(i) {
                i = long(i + 2 + eq, eq)
                put(s, i, .string)
                prevSym = 0
                prevWord = ""
                continue
            }
            if LuaLexer.digit(c) || (c == 46 && LuaLexer.digit(at(i + 1))) {
                let hex = c == 48 && (at(i + 1) == 120 || at(i + 1) == 88)
                if hex { i += 2 }
                while i < n {
                    let d = u[i]
                    let exp = hex ? (d == 112 || d == 80) : (d == 101 || d == 69)
                    if exp, at(i + 1) == 43 || at(i + 1) == 45 {
                        i += 2
                        continue
                    }
                    guard LuaLexer.name(d) || d == 46 else { break }
                    i += 1
                }
                put(s, i, .number)
                prevSym = 0
                prevWord = ""
                continue
            }
            if LuaLexer.letter(c) || c > 127 {
                while i < n, LuaLexer.name(u[i]) || u[i] > 127 { i += 1 }
                let w = word(s, i)
                var k = i
                while k < n, u[k] == 32 || u[k] == 9 { k += 1 }
                let next = at(k)
                let member = prevSym == 46 || prevSym == 58
                if keywords.contains(w) && !member {
                    put(s, i, .keyword)
                } else if ["true", "false", "nil"].contains(w) && !member {
                    put(s, i, .constant)
                } else if w == "self" && !member {
                    put(s, i, .variable)
                } else if prevWord == "goto" {
                    put(s, i, .tag)
                } else if prevWord == "function" || (prevSym == 58 && next == 40) || next == 40 || next == 34
                    || next == 39 || next == 123
                {
                    put(s, i, prevWord == "function" ? .decl : .function)
                } else if !member && LuaLexer.builtins.contains(w) {
                    put(s, i, .function)
                } else if !member && LuaLexer.modules.contains(w) {
                    put(s, i, .type)
                }
                prevWord = w
                prevSym = 0
                continue
            }
            if c == 58, at(i + 1) == 58 {
                var k = i + 2
                while k < n, LuaLexer.name(u[k]) { k += 1 }
                if at(k) == 58, at(k + 1) == 58 {
                    i = k + 2
                    put(s, i, .tag)
                    continue
                }
            }
            if c == 60, prevSym == 0, !prevWord.isEmpty {
                var k = i + 1
                while LuaLexer.name(at(k)) { k += 1 }
                let w = word(i + 1, k)
                if (w == "const" || w == "close"), at(k) == 62 {
                    i = k + 1
                    put(s, i, .attr)
                    continue
                }
            }
            i += 1
            prevSym = c
            if c != 46 && c != 58 { prevWord = "" }
        }
        return (out, lines, states, n)
    }
}

struct LuaCompletion {
    enum Kind: String {
        case keyword = "k", function = "f", method = "m", field = "p", variable = "v", module = "M", value = "=",
            option = "o"
    }
    let name: String
    let insert: String
    let kind: Kind
    let detail: String
    let doc: String
}

final class CodeView: LuaSemanticTextView {
    var onSave: (() -> Void)?
    var unit = "  "
    private(set) var lines = [0]
    private var spans: [Span] = []
    private var src: [UInt16] = []
    private var states: [LuaHighlight.State?] = [LuaHighlight.State()]
    private var issueLines: [Int: String] = [:]
    private var paintedRange: NSRange?
    private var matched: [NSRange] = []
    private var hoverTimer: Timer?
    private var hoverAt = -1
    private let tip = TipWindow()
    private let popup = CompletionPanel()
    private var completionAnchor = 0
    private var completionCaret = 0
    private var inserting = false
    private var completionItems: [LuaCompletion] = []
    private var gutter: LuaGutter? { enclosingScrollView?.verticalRulerView as? LuaGutter }

    convenience init() {
        self.init(frame: .zero)
        isRichText = false
        font = Syntax.font(12.5)
        typingAttributes = [.font: Syntax.font(12.5), .foregroundColor: NSColor.labelColor]
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        smartInsertDeleteEnabled = false
        allowsUndo = true
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        textContainerInset = NSSize(width: 8, height: 10)
        isVerticallyResizable = true
        autoresizingMask = [.width]
        drawsBackground = false
        popup.pick = { [weak self] in self?.accept($0) }
    }

    func install(in scroll: NSScrollView) {
        scroll.documentView = self
        scroll.hasVerticalScroller = true
        let ruler = LuaGutter(code: self)
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
            object: scroll.contentView)
    }

    func setSource(_ s: String) {
        guard !s.utf16.elementsEqual(string.utf16) else { return }
        dismissCompletions()
        cancelHover()
        let sel = selectedRanges
        string = s
        let len = (s as NSString).length
        let kept: [NSValue] = sel.compactMap {
            let r = $0.rangeValue
            guard r.location <= len else { return nil }
            return NSValue(range: NSRange(location: r.location, length: min(r.length, len - r.location)))
        }
        selectedRanges = kept.isEmpty ? [NSValue(range: NSRange(location: len, length: 0))] : kept
        highlight()
        updateLuaAnalysis()
    }

    func highlight() {
        guard let ts = textStorage else { return }
        let n = ts.length
        if n > 0 {
            ts.beginEditing()
            ts.setAttributes(
                [.font: font ?? Syntax.font(12.5), .foregroundColor: NSColor.labelColor],
                range: NSRange(location: 0, length: n))
            ts.endEditing()
        }
        relex(full: true)
        paint(force: true)
        gutter?.refresh()
    }

    func reveal(line n: Int) {
        let source = string as NSString
        let i = min(max(n, 1), lines.count) - 1
        let start = min(lines[i], source.length)
        let end = i + 1 < lines.count ? lines[i + 1] - 1 : source.length
        let r = NSRange(location: start, length: max(0, end - start))
        setSelectedRange(NSRange(location: start, length: 0))
        guard let lm = layoutManager, let tc = textContainer, let scroll = enclosingScrollView else {
            return scrollRangeToVisible(r)
        }
        lm.ensureLayout(forCharacterRange: r)
        let rect = lm.boundingRect(
            forGlyphRange: lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: tc)
        let y = max(0, rect.midY + textContainerOrigin.y - scroll.contentView.bounds.height / 2)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: min(y, max(0, frame.height - scroll.contentView.bounds.height))))
        scroll.reflectScrolledClipView(scroll.contentView)
        showFindIndicator(for: r)
    }

    func line(of offset: Int) -> Int {
        var lo = 0, hi = lines.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lines[mid] <= offset { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    func issue(onLine i: Int) -> String? { issueLines[i] }

    override func didChangeText() {
        super.didChangeText()
        let count = lines.count
        relex(full: false)
        if lines.count != count { gutter?.refresh() }
        paint(force: true)
        cancelHover()
        if !inserting { dismissCompletions() }
    }

    override func analysisDidChange() {
        issueLines = [:]
        for issue in analysis?.issues ?? [] where issueLines[line(of: issue.range.location)] == nil {
            issueLines[line(of: issue.range.location)] = issue.message
        }
        gutter?.refresh()
    }

    private func relex(full: Bool) {
        let u = Array(string.utf16), old = src
        src = u
        let m = min(old.count, u.count)
        var p = 0, q = 0
        if !full {
            while p < m, old[p] == u[p] { p += 1 }
            if p == m, old.count == u.count { return }
            while q < m - p, old[old.count - 1 - q] == u[u.count - 1 - q] { q += 1 }
        }
        var l = full ? 0 : line(of: p)
        while l > 0, states[l] == nil { l -= 1 }
        let start = lines[l], delta = u.count - old.count, changed = u.count - q
        var at: Int?
        let r = LuaHighlight.lex(u, from: start, states[l] ?? LuaHighlight.State()) { x, st in
            guard !full, x >= changed else { return false }
            let k = line(of: x - delta)
            guard lines[k] == x - delta, states[k] == st else { return false }
            at = k
            return true
        }
        var a = 0, b = spans.count
        while a < b {
            let mid = (a + b) / 2
            if Int(spans[mid].a) < start { a = mid + 1 } else { b = mid }
        }
        var sp = Array(spans[..<a]) + r.spans
        var ls = Array(lines[...l]) + r.lines, ss = Array(states[...l]) + r.states
        if let k = at {
            let from = Int32(r.end - delta), d = Int32(delta)
            var t = a
            while t < spans.count, spans[t].a < from { t += 1 }
            sp += spans[t...].map { Span(a: $0.a + d, b: $0.b + d, t: $0.t) }
            ls += lines[(k + 1)...].map { $0 + delta }
            ss += states[(k + 1)...]
        }
        (spans, lines, states) = (sp, ls, ss)
    }

    @objc private func scrolled() {
        paint()
        cancelHover()
        if !inserting { dismissCompletions() }
    }

    private func paint(force: Bool = false) {
        guard let lm = layoutManager, let tc = textContainer else { return }
        let n = (string as NSString).length
        guard n > 0 else {
            paintedRange = nil
            return
        }
        let glyphs = lm.glyphRange(forBoundingRectWithoutAdditionalLayout: visibleRect, in: tc)
        let visible = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let lo = max(0, visible.location - 4000), hi = min(n, NSMaxRange(visible) + 4000)
        let r = NSRange(location: lo, length: hi - lo)
        guard force || paintedRange != r else { return }
        paintedRange = r
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: r)
        var a = 0, b = spans.count
        while a < b {
            let m = (a + b) / 2
            if Int(spans[m].b) <= lo { a = m + 1 } else { b = m }
        }
        while a < spans.count, Int(spans[a].a) < hi {
            let s = spans[a]
            let x = max(lo, Int(s.a)), y = min(hi, Int(s.b))
            if y > x, let color = Syntax.colors[s.t] {
                lm.addTemporaryAttribute(
                    .foregroundColor, value: color, forCharacterRange: NSRange(location: x, length: y - x))
            }
            a += 1
        }
    }

    private func span(at offset: Int) -> Span? {
        var a = 0, b = spans.count
        while a < b {
            let m = (a + b) / 2
            if Int(spans[m].b) <= offset { a = m + 1 } else { b = m }
        }
        return a < spans.count && Int(spans[a].a) <= offset ? spans[a] : nil
    }

    private func inText(_ offset: Int) -> Bool {
        guard let s = span(at: offset) else { return false }
        return [.string, .escape, .comment, .doc, .docTag].contains(s.t) && Int(s.a) < offset
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, !hasMarkedText() else { return super.performKeyEquivalent(with: event) }
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers ?? ""
        switch (mods, key) {
        case ([.command], "s") where onSave != nil: onSave?()
        case ([.command], "/"): toggleComment()
        case ([.command], "]"): shift(lines: true)
        case ([.command], "["): shift(lines: false)
        case ([.command], "l"): goToLine()
        case ([.command], "f"): find(.showFindInterface)
        case ([.command, .option], "f"): find(.showReplaceInterface)
        case ([.command], "g"): find(.nextMatch)
        case ([.command, .shift], "g"), ([.command, .shift], "G"): find(.previousMatch)
        case ([.command], "e"): find(.setSearchString)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    private func find(_ action: NSTextFinder.Action) {
        let item = NSMenuItem()
        item.tag = action.rawValue
        performTextFinderAction(item)
    }

    override func doCommand(by selector: Selector) {
        guard isEditable, !hasMarkedText() else { return super.doCommand(by: selector) }
        if popup.isVisible {
            switch selector {
            case #selector(moveUp(_:)):
                popup.move(-1)
                return
            case #selector(moveDown(_:)):
                popup.move(1)
                return
            case #selector(insertNewline(_:)), #selector(insertTab(_:)):
                if let item = popup.selected {
                    accept(item)
                    return
                }
            case #selector(cancelOperation(_:)):
                popup.close()
                return
            default: popup.close()
            }
        }
        switch selector {
        case #selector(insertNewline(_:)): newline()
        case #selector(insertTab(_:)) where selectedRange().length > 0 && selectedLines().count > 1: shift(lines: true)
        case #selector(insertTab(_:)): insertText(unit, replacementRange: selectedRange())
        case #selector(insertBacktab(_:)): shift(lines: false)
        case #selector(deleteBackward(_:)) where pairAround():
            let r = selectedRange()
            insertText("", replacementRange: NSRange(location: r.location - 1, length: 2))
        default: super.doCommand(by: selector)
        }
    }

    private static let pairs: [UInt16: UInt16] = [40: 41, 91: 93, 123: 125, 34: 34, 39: 39]

    private func char(_ i: Int) -> UInt16 {
        guard let s = textStorage?.mutableString else { return 0 }
        return i >= 0 && i < s.length ? s.character(at: i) : 0
    }

    private func pairAround() -> Bool {
        let r = selectedRange()
        guard r.length == 0, r.location > 0, let close = Self.pairs[char(r.location - 1)] else { return false }
        return char(r.location) == close
    }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        let r = selectedRange()
        guard isEditable, let text = insertString as? String, text.utf16.count == 1, !hasMarkedText(),
            selectedRanges.count == 1, replacementRange.location == NSNotFound || replacementRange == r
        else {
            dismissCompletions()
            return super.insertText(insertString, replacementRange: replacementRange)
        }
        let c = text.utf16.first!
        inserting = true
        defer {
            inserting = false
            if popup.isVisible { refilter() }
        }
        let code = r.length == 0 && !inText(r.location)
        let next = char(r.location)
        if code || c == 34 || c == 39, r.length == 0, [41, 93, 125, 34, 39].contains(c), next == c {
            setSelectedRange(NSRange(location: r.location + 1, length: 0))
            return
        }
        if code, let close = Self.pairs[c],
            next == 0 || next == 10 || next == 32 || next == 9 || [41, 93, 125, 44].contains(next),
            c > 39 || !LuaLexer.name(char(r.location - 1))
        {
            super.insertText(text + String(utf16CodeUnits: [close], count: 1), replacementRange: replacementRange)
            setSelectedRange(NSRange(location: r.location + 1, length: 0))
            return
        }
        super.insertText(insertString, replacementRange: replacementRange)
        if c == 46 || c == 58 {
            showCompletions(nil, automatic: true)
        } else if LuaLexer.name(c) {
            electric()
            if !popup.isVisible, wordBeforeCaret().count >= 2 { showCompletions(nil, automatic: true) }
        } else if c == 125 || c == 41 || c == 93 {
            electric()
        } else if c == 32 || c == 61 {
            if !popup.isVisible, settingsValueContext() != nil { showCompletions(nil, automatic: true) }
        }
    }

    private func lineRange(_ at: Int) -> NSRange {
        (string as NSString).lineRange(for: NSRange(location: at, length: 0))
    }

    private func indent(of r: NSRange) -> String {
        let s = (string as NSString).substring(with: r)
        return String(s.prefix { $0 == " " || $0 == "\t" })
    }

    private func newline() {
        let r = selectedRange()
        let source = string as NSString
        let lr = lineRange(r.location)
        let ind = indent(of: lr)
        let before = source.substring(with: NSRange(location: lr.location, length: r.location - lr.location))
        let code = before.replacingOccurrences(of: #"--.*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let opens =
            ["then", "do", "else", "repeat"].contains { code.hasSuffix(" " + $0) || code == $0 }
            || code.hasSuffix("{") || code.hasSuffix("(") || code.hasSuffix("[")
            || (code.range(of: #"\bfunction\b[^)]*\)$"#, options: .regularExpression) != nil)
        let closer = [41, 93, 125].contains(char(r.location))
        if opens && closer {
            insertText("\n" + ind + unit + "\n" + ind, replacementRange: r)
            setSelectedRange(NSRange(location: r.location + 1 + (ind + unit).utf16.count, length: 0))
        } else {
            insertText("\n" + ind + (opens ? unit : ""), replacementRange: r)
        }
    }

    private func electric() {
        let r = selectedRange()
        let lr = lineRange(r.location)
        let source = string as NSString
        let typed = source.substring(with: NSRange(location: lr.location, length: r.location - lr.location))
        let word = typed.trimmingCharacters(in: .whitespaces)
        guard ["end", "else", "elseif", "until", "}", ")", "]"].contains(word), !LuaLexer.name(char(r.location)) else {
            return
        }
        let ind = indent(of: lr)
        guard ind.count >= unit.count else { return }
        var p = lr.location
        var prev = ""
        while p > 0 {
            let pr = lineRange(p - 1)
            let text = source.substring(with: pr).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                prev = indent(of: pr)
                break
            }
            p = pr.location
        }
        guard ind.count >= prev.count, p > 0 else { return }
        insertText("", replacementRange: NSRange(location: lr.location, length: unit.count))
    }

    private func selectedLines() -> [NSRange] {
        let source = string as NSString
        let all = source.lineRange(for: selectedRange())
        var out: [NSRange] = []
        source.enumerateSubstrings(in: all, options: [.byLines, .substringNotRequired]) { _, _, enclosing, _ in
            out.append(enclosing)
        }
        return out.isEmpty ? [all] : out
    }

    private func replaceLines(_ transform: (String) -> String) {
        guard isEditable, !hasMarkedText() else { return }
        let source = string as NSString
        let all = source.lineRange(for: selectedRange())
        let old = source.substring(with: all)
        var parts = old.components(separatedBy: "\n")
        let trailing = old.hasSuffix("\n")
        if trailing { parts.removeLast() }
        let new = parts.map(transform).joined(separator: "\n") + (trailing ? "\n" : "")
        guard new != old, shouldChangeText(in: all, replacementString: new) else { return }
        textStorage?.replaceCharacters(in: all, with: new)
        didChangeText()
        setSelectedRange(NSRange(location: all.location, length: (new as NSString).length - (trailing ? 1 : 0)))
    }

    private func shift(lines indent: Bool) {
        let unit = unit
        replaceLines { line in
            if indent { return line.isEmpty ? line : unit + line }
            if line.hasPrefix(unit) { return String(line.dropFirst(unit.count)) }
            return line.hasPrefix("\t") || line.hasPrefix(" ") ? String(line.dropFirst()) : line
        }
    }

    private func toggleComment() {
        let source = string as NSString
        let text = source.substring(with: source.lineRange(for: selectedRange()))
        let rows = text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let commented = !rows.isEmpty && rows.allSatisfy { $0.trimmingCharacters(in: .whitespaces).hasPrefix("--") }
        let depth = rows.map { $0.prefix { $0 == " " || $0 == "\t" }.count }.min() ?? 0
        replaceLines { line in
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return line }
            let head = line.prefix(depth), body = line.dropFirst(depth)
            if commented {
                let t = line.drop { $0 == " " || $0 == "\t" }
                let lead = line.prefix(line.count - t.count)
                return lead + (t.hasPrefix("-- ") ? String(t.dropFirst(3)) : String(t.dropFirst(2)))
            }
            return head + "-- " + body
        }
    }

    @objc func goToLine() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Go to Line"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.placeholderString = "Line number (1–\(lines.count))"
        alert.accessoryView = field
        alert.addButton(withTitle: "Go")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] r in
            guard r == .alertFirstButtonReturn, let n = Int(field.stringValue.trimmingCharacters(in: .whitespaces))
            else { return }
            self?.reveal(line: n)
        }
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if !inserting { dismissCompletions() }
        guard !stillSelecting else { return }
        if let lm = layoutManager {
            for r in matched where NSMaxRange(r) <= (string as NSString).length {
                lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: r)
            }
        }
        matched = []
        let r = selectedRange()
        guard r.length == 0, let other = match(r.location - 1) else { return }
        matched = [NSRange(location: r.location - 1, length: 1), NSRange(location: other, length: 1)]
        let color = NSColor.controlAccentColor.withAlphaComponent(0.25)
        for m in matched { layoutManager?.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: m) }
    }

    private func match(_ at: Int) -> Int? {
        let opens: [UInt16: UInt16] = [40: 41, 91: 93, 123: 125], closes: [UInt16: UInt16] = [41: 40, 93: 91, 125: 123]
        let c = char(at)
        guard at >= 0, opens[c] != nil || closes[c] != nil, !inText(at), span(at: at)?.t != .string else { return nil }
        let forward = opens[c] != nil
        let other = forward ? opens[c]! : closes[c]!
        var depth = 0, i = at
        let n = (string as NSString).length
        var budget = 200_000
        while i >= 0 && i < n && budget > 0 {
            budget -= 1
            if let s = span(at: i), [.string, .comment, .doc, .docTag, .escape].contains(s.t) {
                i = forward ? Int(s.b) : Int(s.a) - 1
                continue
            }
            let x = char(i)
            if x == c {
                depth += 1
            } else if x == other {
                depth -= 1
                if depth == 0 { return i }
            }
            i += forward ? 1 : -1
        }
        return nil
    }

    private func wordBeforeCaret() -> String {
        let r = rangeForUserCompletion
        return r.location == NSNotFound ? "" : (string as NSString).substring(with: r)
    }

    override func presentCompletions(_ analysis: LuaSemantic, range: NSRange, automatic: Bool) {
        guard !inText(range.location) || settingsValueContext() != nil else { return }
        var items = settingsItems(analysis.library)
        if items == nil {
            let all = analysis.candidates(
                range: NSRange(location: range.location, length: 0), in: string as NSString, limit: 2000)
            items = all.map { name, symbol in
                let kind: LuaCompletion.Kind =
                    symbol.type == "keyword"
                    ? .keyword
                    : symbol.type == "function"
                        ? (symbol.method ? .method : .function)
                        : analysis.library.members[symbol.type] != nil && symbol.detail.isEmpty
                            ? .module
                            : symbol.detail.isEmpty ? .variable : .field
                let detail =
                    symbol.type == "keyword"
                    ? "keyword" : symbol.detail.isEmpty ? LuaSymbol.typeLabel(symbol.type) : symbol.detail
                return LuaCompletion(name: name, insert: name, kind: kind, detail: detail, doc: symbol.documentation)
            }
        }
        completionItems = items ?? []
        completionAnchor = range.location
        refilter(automatic: automatic)
    }

    private func refilter(automatic: Bool = false) {
        let r = selectedRange()
        guard isEditable, !hasMarkedText(), selectedRanges.count == 1, r.length == 0,
            r.location >= completionAnchor, r.location <= (string as NSString).length
        else { return popup.close() }
        completionCaret = r.location
        let typed = (string as NSString).substring(
            with: NSRange(location: completionAnchor, length: r.location - completionAnchor))
        guard typed.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) else { return popup.close() }
        let q = typed.lowercased()
        func fuzzy(_ s: String) -> Bool {
            var it = q.makeIterator(), c = it.next()
            for ch in s where ch == c { c = it.next() }
            return c == nil
        }
        var prefix: [LuaCompletion] = [], rest: [LuaCompletion] = []
        for item in completionItems where item.insert != typed {
            let name = item.name.lowercased()
            if name.drop(while: { $0 == "\"" }).hasPrefix(q) {
                prefix.append(item)
                if prefix.count == 200 { break }
            } else if rest.count < 200, fuzzy(name) {
                rest.append(item)
            }
        }
        let shown = prefix + rest.prefix(200 - prefix.count)
        if shown.isEmpty || (automatic && shown.count == 1 && shown[0].name == typed) { return popup.close() }
        guard let window else { return }
        let caret = firstRect(forCharacterRange: NSRange(location: completionAnchor, length: 0), actualRange: nil)
        popup.show(shown, below: caret, parent: window, font: font ?? Syntax.font(12.5))
    }

    private func accept(_ item: LuaCompletion) {
        let r = selectedRange()
        defer { dismissCompletions() }
        guard isEditable, window?.firstResponder === self, !hasMarkedText(), selectedRanges.count == 1,
            r.length == 0, r.location == completionCaret, r.location >= completionAnchor,
            r.location <= (string as NSString).length
        else { return }
        var range = NSRange(location: completionAnchor, length: r.location - completionAnchor)
        var insertion = item.insert
        let quote = char(completionAnchor - 1)
        if item.kind == .value, [34, 39].contains(quote), insertion.hasPrefix("\""), insertion.hasSuffix("\"") {
            let mark = quote == 34 ? "\"" : "'"
            var end = r.location
            while LuaLexer.name(char(end)) || char(end) == 45 { end += 1 }
            if char(end) == quote { range.length += end - r.location + 1 }
            insertion = String(insertion.dropFirst().dropLast()) + mark
        }
        popup.close()
        super.insertText(insertion, replacementRange: range)
    }

    private func dismissCompletions() {
        cancelCompletion()
        popup.close()
        completionItems = []
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        dismissCompletions()
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    }

    override func resignFirstResponder() -> Bool {
        dismissCompletions()
        cancelHover()
        return super.resignFirstResponder()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window {
            dismissCompletions()
            cancelHover()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    func settingsPath(at offset: Int) -> [String]? {
        let source = string as NSString
        var i = offset - 1, depth = 0
        var path: [String] = []
        func skipSpace(_ k: Int) -> Int {
            var k = k
            while k >= 0, [32, 9, 10, 13].contains(char(k)) { k -= 1 }
            return k
        }
        func name(endingAt k: Int) -> (String, Int)? {
            var a = k
            while a >= 0, LuaLexer.name(char(a)) { a -= 1 }
            return a == k ? nil : (source.substring(with: NSRange(location: a + 1, length: k - a)), a)
        }
        var budget = 400_000
        while i >= 0, budget > 0 {
            budget -= 1
            if let s = span(at: i), Int(s.a) <= i, [.string, .comment, .doc, .docTag, .escape].contains(s.t) {
                i = Int(s.a) - 1
                continue
            }
            let c = char(i)
            if [41, 93, 125].contains(c) {
                depth += 1
            } else if [40, 91].contains(c) {
                if depth == 0 { return nil }
                depth -= 1
            } else if c == 123 {
                if depth > 0 {
                    depth -= 1
                    i -= 1
                    continue
                }
                var k = skipSpace(i - 1)
                if char(k) == 40 { k = skipSpace(k - 1) }
                if let (w, a) = name(endingAt: k), w == "settings", char(a) == 46, let (z, _) = name(endingAt: a - 1),
                    z == "zwei"
                {
                    return path.reversed()
                }
                guard char(k) == 61, char(k - 1) != 61, let (key, a) = name(endingAt: skipSpace(k - 1)) else {
                    return nil
                }
                path.append(key)
                i = a
                continue
            }
            i -= 1
        }
        return nil
    }

    private func settingsValueContext() -> [String]? {
        let r = selectedRange()
        let lr = lineRange(r.location)
        let before = (string as NSString).substring(
            with: NSRange(location: lr.location, length: r.location - lr.location))
        if let m = before.range(
            of: #"zwei\.opt\.([A-Za-z0-9_.]+)\s*=\s*["']?[A-Za-z0-9_-]*$"#, options: .regularExpression)
        {
            let text = before[m].dropFirst(9)
            return text.prefix { !$0.isWhitespace && $0 != "=" }.split(separator: ".").map(String.init)
        }
        guard
            let m = before.range(
                of: #"(?<![A-Za-z0-9_.])([A-Za-z_][A-Za-z0-9_]*)\s*=\s*["']?[A-Za-z0-9_-]*$"#,
                options: .regularExpression),
            !before[..<m.lowerBound].hasSuffix("="), !before[..<m.lowerBound].hasSuffix("."),
            let path = settingsPath(at: lr.location + (before.utf16.count - before[m].utf16.count))
        else { return nil }
        let key = before[m].prefix { !$0.isWhitespace && $0 != "=" }
        return path + [String(key)]
    }

    private func optionClass(_ path: [String], _ library: LuaSemanticLibrary) -> String? {
        var type = "zwei.opt"
        for seg in path {
            guard let next = library.members[type]?[seg]?.type, next.hasPrefix("zwei.opt."),
                library.members[next] != nil
            else { return nil }
            type = next
        }
        return type
    }

    private func optionField(_ path: [String], _ library: LuaSemanticLibrary) -> LuaSymbol? {
        guard let last = path.last, let owner = optionClass(Array(path.dropLast()), library) else { return nil }
        return library.members[owner]?[last]
    }

    private static func describe(_ symbol: LuaSymbol) -> (type: String, doc: String) {
        let body =
            symbol.detail.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        var depth = 0, cut = body.endIndex
        for i in body.indices {
            if "([{".contains(body[i]) {
                depth += 1
            } else if ")]}".contains(body[i]) {
                depth -= 1
            } else if body[i] == " ", depth == 0 {
                cut = i
                break
            }
        }
        return (String(body[..<cut]), body[cut...].trimmingCharacters(in: .whitespaces))
    }

    private func settingsItems(_ library: LuaSemanticLibrary) -> [LuaCompletion]? {
        if let path = settingsValueContext() {
            guard let field = optionField(path, library) else { return nil }
            let (type, doc) = Self.describe(field)
            var values: [String] = []
            if type.hasPrefix("\"") {
                values = type.split(separator: "|").map(String.init)
            } else if type == "boolean" {
                values = ["true", "false"]
            }
            return values.map {
                LuaCompletion(name: $0, insert: $0, kind: .value, detail: path.joined(separator: "."), doc: doc)
            }
        }
        let start = rangeForUserCompletion.location
        guard start != NSNotFound, char(start - 1) != 46, let path = settingsPath(at: start),
            let owner = optionClass(path, library), let fields = library.members[owner]
        else { return nil }
        return fields.keys.sorted().map { key in
            let f = fields[key]!
            let (type, doc) = Self.describe(f)
            let group = f.type.hasPrefix("zwei.opt.") && library.members[f.type] != nil
            return LuaCompletion(
                name: key, insert: key + (group ? " = {" : " = "), kind: group ? .module : .option,
                detail: group ? "settings group" : type, doc: doc)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self && area.userInfo?["hover"] != nil {
            removeTrackingArea(area)
        }
        addTrackingArea(
            NSTrackingArea(
                rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self, userInfo: ["hover": true]))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let p = convert(event.locationInWindow, from: nil)
        guard let lm = layoutManager, let tc = textContainer, lm.numberOfGlyphs > 0 else { return }
        let local = NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
        var fraction: CGFloat = 0
        let g = lm.glyphIndex(for: local, in: tc, fractionOfDistanceThroughGlyph: &fraction)
        guard g < lm.numberOfGlyphs else { return cancelHover() }
        let rect = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc)
        let at = rect.insetBy(dx: -1, dy: -1).contains(local) ? lm.characterIndexForGlyph(at: g) : -1
        guard at != hoverAt else { return }
        hoverAt = at
        hoverTimer?.invalidate()
        tip.close()
        guard at >= 0 else { return }
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            self?.hover(at, rect: rect)
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        cancelHover()
    }

    private func cancelHover() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        hoverAt = -1
        tip.close()
    }

    override func keyDown(with event: NSEvent) {
        cancelHover()
        super.keyDown(with: event)
    }

    private func hover(_ at: Int, rect: NSRect) {
        guard let window, window.isKeyWindow, at == hoverAt, !popup.isVisible, !hasMarkedText() else { return }
        var text: String?
        if let issue = analysis?.issues.first(where: {
            NSLocationInRange(at, $0.range) || ($0.range.length == 0 && $0.range.location == at)
        }) {
            text = issue.message
        } else if let s = span(at: at), [.string, .comment, .doc, .escape].contains(s.t) {
            text = nil
        } else if let library = analysis?.library, let key = settingsKey(at: at), let field = optionField(key, library)
        {
            let (type, doc) = Self.describe(field)
            text = "\(key.joined(separator: ".")): \(type)" + (doc.isEmpty ? "" : "\n\(doc)")
        } else if let ref = analysis?.symbol(at: at), ref.symbol.type != "any" || !ref.symbol.detail.isEmpty {
            text = ref.symbol.description(ref.name)
        }
        guard let text else { return }
        let r = NSRect(
            x: rect.minX + textContainerOrigin.x, y: rect.minY + textContainerOrigin.y, width: rect.width,
            height: rect.height)
        tip.show(text, at: window.convertToScreen(convert(r, to: nil)), font: font ?? Syntax.font(12.5))
    }

    private func settingsKey(at: Int) -> [String]? {
        let source = string as NSString
        guard LuaLexer.name(char(at)) else { return nil }
        var a = at, b = at
        while a > 0, LuaLexer.name(char(a - 1)) { a -= 1 }
        while b < source.length, LuaLexer.name(char(b)) { b += 1 }
        var k = b
        while [32, 9].contains(char(k)) { k += 1 }
        guard char(k) == 61, char(k + 1) != 61, let path = settingsPath(at: a) else { return nil }
        return path + [source.substring(with: NSRange(location: a, length: b - a))]
    }
}

final class LuaGutter: NSRulerView {
    private weak var code: CodeView?

    init(code: CodeView) {
        self.code = code
        super.init(scrollView: nil, orientation: .verticalRuler)
        clientView = code
        ruleThickness = 40
    }

    required init(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) { drawHashMarksAndLabels(in: dirtyRect) }

    func refresh() {
        guard let code else { return }
        let digits = max(3, String(code.lines.count).count)
        let width = CGFloat(digits) * 7.5 + 18
        if abs(ruleThickness - width) > 0.5 { ruleThickness = width }
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let code, let lm = code.layoutManager, let tc = code.textContainer else { return }
        let source = code.string as NSString
        let font = Syntax.font(10.5)
        let caretLine = code.line(of: code.selectedRange().location)
        let visible = code.visibleRect
        let glyphs = lm.glyphRange(forBoundingRect: visible, in: tc)
        let offset = convert(NSPoint.zero, from: code).y + code.textContainerOrigin.y
        func label(_ i: Int, _ y: CGFloat, _ h: CGFloat) {
            let issue = code.issue(onLine: i) != nil
            let color: NSColor = issue ? .systemRed : i == caretLine ? .labelColor : .tertiaryLabelColor
            let s = NSAttributedString(string: "\(i + 1)", attributes: [.font: font, .foregroundColor: color])
            let size = s.size()
            s.draw(at: NSPoint(x: ruleThickness - size.width - 8, y: y + (h - size.height) / 2))
            if issue {
                NSColor.systemRed.setFill()
                NSBezierPath(ovalIn: NSRect(x: 3, y: y + h / 2 - 2.5, width: 5, height: 5)).fill()
            }
        }
        var lastLine = -1
        lm.enumerateLineFragments(forGlyphRange: glyphs) { frag, _, _, range, _ in
            let c = lm.characterIndexForGlyph(at: range.location)
            guard c == 0 || source.character(at: c - 1) == 10 else { return }
            let i = code.line(of: c)
            guard i != lastLine else { return }
            lastLine = i
            label(i, frag.minY + offset, frag.height)
        }
        let extra = lm.extraLineFragmentRect
        if !extra.isEmpty, source.length == 0 || source.character(at: source.length - 1) == 10 {
            label(code.lines.count - 1, extra.minY + offset, extra.height)
        }
    }

    private func line(at event: NSEvent) -> Int? {
        guard let code, let lm = code.layoutManager, let tc = code.textContainer, lm.numberOfGlyphs > 0 else {
            return nil
        }
        let p = code.convert(convert(event.locationInWindow, from: nil), from: self)
        let g = lm.glyphIndex(for: NSPoint(x: 0, y: p.y - code.textContainerOrigin.y), in: tc)
        guard g < lm.numberOfGlyphs else { return nil }
        return code.line(of: lm.characterIndexForGlyph(at: g))
    }

    override func mouseDown(with event: NSEvent) {
        guard let code, let i = line(at: event) else { return }
        let start = code.lines[i], end = i + 1 < code.lines.count ? code.lines[i + 1] : (code.string as NSString).length
        code.window?.makeFirstResponder(code)
        code.setSelectedRange(NSRange(location: start, length: end - start))
    }

    override func mouseMoved(with event: NSEvent) {
        toolTip = line(at: event).flatMap { code?.issue(onLine: $0) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
}

private func panelFrame(by anchor: NSRect, size: NSSize, offset: CGFloat = 0) -> NSRect {
    let bounds = (NSScreen.screens.first { $0.frame.contains(anchor.origin) } ?? NSScreen.main)?.visibleFrame
    let visible = bounds?.insetBy(dx: 4, dy: 4) ?? .infinite
    let width = min(size.width, visible.width), height = min(size.height, visible.height)
    let x = min(max(anchor.minX - offset, visible.minX), visible.maxX - width)
    let below = anchor.minY - height - 4
    let y = below >= visible.minY ? below : min(anchor.maxY + 4, visible.maxY - height)
    return NSRect(x: x, y: max(visible.minY, y), width: width, height: height)
}

final class TipWindow {
    private var panel: NSPanel?

    func show(_ text: String, at anchor: NSRect, font: NSFont) {
        close()
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = NSFont.monospacedSystemFont(ofSize: max(11, font.pointSize - 1), weight: .regular)
        label.textColor = .labelColor
        label.isSelectable = false
        label.preferredMaxLayoutWidth = 460
        let size = label.fittingSize
        let frame = panelFrame(by: anchor, size: NSSize(width: min(480, size.width + 20), height: size.height + 12))
        let p = NSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.ignoresMouseEvents = true
        let fx = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        fx.material = .toolTip
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 6
        fx.layer?.masksToBounds = true
        label.frame = NSRect(x: 10, y: 6, width: frame.width - 20, height: frame.height - 12)
        fx.addSubview(label)
        p.contentView = fx
        p.orderFront(nil)
        panel = p
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
    }
}

final class CompletionPanel: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    var pick: ((LuaCompletion) -> Void)?
    private var items: [LuaCompletion] = []
    private var panel: NSPanel?
    private let table = NSTableView()
    private let doc = NSTextField(wrappingLabelWithString: "")
    private var font = Syntax.font(12)
    private var anchor = NSRect.zero
    private var reloading = false

    var isVisible: Bool { panel?.isVisible == true }
    var selected: LuaCompletion? { items[safe: table.selectedRow] }

    override init() {
        super.init()
        let column = NSTableColumn(identifier: .init("item"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 20
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.style = .plain
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(chosen)
        doc.font = .systemFont(ofSize: 11)
        doc.textColor = .secondaryLabelColor
        doc.maximumNumberOfLines = 6
    }

    func show(_ items: [LuaCompletion], below caret: NSRect, parent: NSWindow, font: NSFont) {
        let keep = selected?.name
        self.items = items
        self.font = font
        anchor = caret
        reloading = true
        defer { reloading = false }
        table.reloadData()
        let row = keep.flatMap { k in items.firstIndex { $0.name == k } } ?? 0
        table.selectRowIndexes([row], byExtendingSelection: false)
        let p = panel ?? makePanel()
        layout(p)
        table.scrollRowToVisible(row)
        if p.parent == nil { parent.addChildWindow(p, ordered: .above) }
        p.orderFront(nil)
    }

    private func layout(_ panel: NSPanel) {
        let width: CGFloat = 420
        let listHeight = CGFloat(min(items.count, 9)) * table.rowHeight
        doc.preferredMaxLayoutWidth = width - 16
        updateDoc()
        let docHeight = doc.stringValue.isEmpty ? 0 : min(110, doc.fittingSize.height + 10)
        let frame = panelFrame(by: anchor, size: NSSize(width: width, height: listHeight + docHeight), offset: 22)
        panel.setFrame(frame, display: false)
        panel.contentView?.subviews.first?.frame = NSRect(
            x: 0, y: docHeight, width: frame.width, height: max(0, frame.height - docHeight))
        doc.frame = NSRect(x: 8, y: 4, width: frame.width - 16, height: max(0, docHeight - 8))
        doc.isHidden = docHeight == 0
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        let fx = NSVisualEffectView()
        fx.material = .menu
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 8
        fx.layer?.masksToBounds = true
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        fx.addSubview(scroll)
        fx.addSubview(doc)
        p.contentView = fx
        panel = p
        return p
    }

    func move(_ by: Int) {
        guard !items.isEmpty else { return }
        let row = max(0, min(items.count - 1, table.selectedRow + by))
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func close() {
        guard let panel, panel.parent != nil || panel.isVisible else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        items = []
    }

    @objc private func chosen() { if let s = selected { pick?(s) } }

    private func updateDoc() {
        guard let s = selected else {
            doc.stringValue = ""
            return
        }
        doc.stringValue = [s.detail == s.name ? "" : s.detail, s.doc].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !reloading, let panel, panel.isVisible else { return }
        layout(panel)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard items.indices.contains(row) else { return nil }
        let item = items[row]
        let cell = NSTableCellView()
        let badge = NSTextField(labelWithString: item.kind.rawValue)
        badge.font = .monospacedSystemFont(ofSize: 10, weight: .bold)
        badge.alignment = .center
        badge.textColor = Syntax.colors[Self.tok(item.kind)] ?? .secondaryLabelColor
        let name = NSTextField(labelWithString: item.name)
        name.font = font
        name.lineBreakMode = .byTruncatingTail
        let detail = NSTextField(labelWithString: item.kind == .keyword ? "" : Self.short(item))
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingMiddle
        detail.alignment = .right
        for v in [badge, name, detail] {
            v.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(v)
        }
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            badge.widthAnchor.constraint(equalToConstant: 14),
            badge.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            name.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 6),
            name.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            detail.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 10),
            detail.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            detail.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    private static func tok(_ k: LuaCompletion.Kind) -> Tok {
        switch k {
        case .keyword: .keyword
        case .function, .method: .function
        case .module: .type
        case .value: .string
        case .option, .field: .attr
        case .variable: .variable
        }
    }

    private static func short(_ item: LuaCompletion) -> String {
        if let arrow = item.detail.range(of: " → ") { return "→ " + item.detail[arrow.upperBound...] }
        if item.detail.hasPrefix(item.name + ": ") {
            return String(item.detail.dropFirst(item.name.count + 2)).split(separator: " ").first.map(String.init) ?? ""
        }
        return item.detail.contains("(") ? "function" : item.detail
    }
}
