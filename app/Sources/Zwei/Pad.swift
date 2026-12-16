import AppKit

final class PadNode: NSScrollView, Node, NSTextViewDelegate {
    let kind = "pad"
    weak var stage: StageView?
    private let text = PadTextView(usingTextLayoutManager: false)
    private var focused = false
    private var pending: DispatchWorkItem?
    fileprivate var answersAreCurrent: Bool { pending == nil }
    private var sent = 0.0, gap = 0.08

    init() {
        super.init(frame: .zero)
        text.isRichText = false
        text.drawsBackground = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.textContainerInset = NSSize(width: 14, height: 14)
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        text.textContainer?.widthTracksTextView = false
        text.allowsUndo = true
        text.setAccessibilityLabel("Calculator pad")
        text.setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: "Copy current answer") { [weak self] in self?.copyAnswer() ?? false },
            NSAccessibilityCustomAction(name: "Copy pad with answers") { [weak self] in self?.copyPad() ?? false },
        ])
        text.delegate = self
        text.onKey = { [weak self] e in self?.key(e) ?? false }
        documentView = text
        drawsBackground = false
        hasVerticalScroller = true
        scrollerStyle = .overlay
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(_ n: [String: Any], _ stage: StageView) {
        self.stage = stage
        let t = Theme.of(stage.window ?? window)
        let font = UI.digits(t.font(max(t.fontSize, 15) + 1))
        if text.bodyFont != font {
            text.bodyFont = font
            text.font = font
        }
        text.textColor = t.text
        text.insertionPointColor = t.accent
        text.theme = t
        let value = n.str("value")
        if text.string != value {
            guard window?.firstResponder !== text, pending == nil else { return }
            text.replaceSource(value)
        }
        text.answers = n["answers"] as? [[String: Any]] ?? []
        text.apply(spans: Spans.parse(n["spans"] as? [Any] ?? []))
        text.headings()
        describeLine()
        if n.bool("focus"), !focused { focus() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, !focused { focus() }
    }

    override func viewWillMove(toWindow w: NSWindow?) {
        if w == nil { flush() }
        super.viewWillMove(toWindow: w)
    }

    private func focus() {
        guard window != nil else { return }
        focused = true
        DispatchQueue.main.async { [weak self] in
            guard let self, let w = self.window else { return }
            w.makeFirstResponder(self.text)
        }
    }

    private func describeLine() {
        let a = text.answer(at: text.selectedRange().location)
        let help = a?.str("err").isEmpty == false ? a?.str("err") : a?.str("text")
        let shortcut = "Command-Return copies the answer. Shift-Command-C copies the pad with answers."
        text.setAccessibilityHelp(help.map { $0 + ". " + shortcut } ?? shortcut)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        if answersAreCurrent && !text.hasMarkedText() { describeLine() }
    }

    func textDidChange(_ notification: Notification) {
        guard !text.hasMarkedText() else { return }
        guard pending == nil else { return }
        let wait = sent + gap - CACurrentMediaTime()
        guard wait > 0 else { return send() }
        let w = DispatchWorkItem { [weak self] in self?.send() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: w)
    }

    func textDidEndEditing(_ notification: Notification) { flush() }

    func flush() { if pending != nil { send() } }

    static func flush(in view: NSView) {
        if let p = view as? PadNode { p.flush() } else { view.subviews.forEach { flush(in: $0) } }
    }

    private func send() {
        pending?.cancel()
        pending = nil
        let t0 = CACurrentMediaTime()
        stage?.emit(self, "change", ["value": text.string])
        sent = CACurrentMediaTime()
        gap = min(0.4, max(0.08, (sent - t0) * 3))
    }

    private func copyAnswer() -> Bool {
        guard !text.hasMarkedText() else { return false }
        flush()
        guard let a = text.answer(at: text.selectedRange().location), !a.str("text").isEmpty else { return false }
        copy(a.str("plain").isEmpty ? a.str("text") : a.str("plain"))
        return true
    }

    private func copyPad() -> Bool {
        guard !text.hasMarkedText() else { return false }
        flush()
        copy(text.document(), toast: "Copied pad with answers")
        return true
    }

    private func key(_ e: NSEvent) -> Bool {
        guard !text.hasMarkedText() else { return false }
        switch Keys.chord(e) {
        case "cmd+enter":
            if !copyAnswer() { NSSound.beep() }
        case "shift+cmd+c": _ = copyPad()
        default: return false
        }
        return true
    }

    fileprivate func copy(_ s: String, toast: String? = nil) {
        guard !s.isEmpty else { return }
        NSPasteboard.copy(s)
        Toast.show(toast ?? "Copied \(s)")
    }
}

final class PadTextView: SpanTextView {
    var bodyFont: NSFont?
    var answers: [[String: Any]] = [] {
        didSet {
            hits.removeAll(keepingCapacity: true)
            needsDisplay = true
        }
    }
    private var hits: [(NSRect, Int)] = []
    private var flash = -1
    private var tips: [(NSRect, String)] = []

    private var reserve: CGFloat { min(bounds.width * 0.47, max(195, bounds.width * 0.38)) }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let w = max(40, newSize.width - reserve - textContainerInset.width * 2)
        if let tc = textContainer, tc.containerSize.width != w {
            tc.containerSize = NSSize(width: w, height: .greatestFiniteMagnitude)
        }
        needsDisplay = true
    }

    private var lineStarts: [Int]?

    func replaceSource(_ value: String) {
        lineStarts = nil
        string = value
    }

    override func didChangeText() {
        lineStarts = nil
        answers = []
        super.didChangeText()
    }

    private func starts() -> [Int] {
        if let lineStarts { return lineStarts }
        var out = [0]
        let s = string as NSString
        var i = 0
        while i < s.length {
            let r = s.range(of: "\n", range: NSRange(location: i, length: s.length - i))
            if r.location == NSNotFound { break }
            out.append(r.location + 1)
            i = r.location + 1
        }
        lineStarts = out
        return out
    }

    func answer(at location: Int) -> [String: Any]? {
        let line = (starts().lastIndex { $0 <= location }) ?? 0
        guard line < answers.count else { return nil }
        return answers[line]
    }

    func document() -> String {
        let lines = string.components(separatedBy: "\n")
        return lines.enumerated().map { i, l in
            let a = i < answers.count ? answers[i].str("text") : ""
            return a.isEmpty ? l : "\(l)  = \(a)"
        }.joined(separator: "\n")
    }

    func headings() {
        guard let storage = textStorage, !hasMarkedText(), let font = bodyFont else { return }
        let bold = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        let s = string as NSString
        let starts = starts()
        storage.beginEditing()
        for (i, a) in starts.enumerated() {
            let end = i + 1 < starts.count ? starts[i + 1] : s.length
            let r = NSRange(location: a, length: end - a)
            let heading = s.substring(with: r).trimmingCharacters(in: .whitespaces).hasPrefix("#")
            let want = heading ? bold : font
            if r.length > 0, (storage.attribute(.font, at: a, effectiveRange: nil) as? NSFont) != want {
                storage.addAttribute(.font, value: want, range: r)
            }
        }
        storage.endEditing()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        super.draw(dirtyRect)
        NSGraphicsContext.restoreGraphicsState()
        hits.removeAll(keepingCapacity: true)
        removeAllToolTips()
        tips.removeAll(keepingCapacity: true)
        guard let lm = layoutManager, let tc = textContainer, let font = bodyFont else { return }
        let starts = starts()
        let n = (string as NSString).length
        let origin = textContainerOrigin
        let right = bounds.width - textContainerInset.width
        let small = UI.digits(theme.font(max(UI.Size.caption, font.pointSize - 3)))
        let shownFont = UI.digits(font)
        var box = visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        box.size.height += 1
        let chars = lm.characterRange(forGlyphRange: lm.glyphRange(forBoundingRect: box, in: tc), actualGlyphRange: nil)
        let first = max(0, (starts.lastIndex { $0 <= chars.location }) ?? 0)
        for i in first..<max(first, min(answers.count, starts.count)) {
            if starts[i] > NSMaxRange(chars) { break }
            let a = answers[i], err = a.str("err")
            var shown = err.isEmpty ? a.str("text") : err
            guard !shown.isEmpty else { continue }
            let f = err.isEmpty ? shownFont : small
            let line: NSRect, base: CGFloat
            if starts[i] < n {
                let g = lm.glyphIndexForCharacter(at: starts[i])
                line = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
                base = lm.location(forGlyphAt: g).y
            } else {
                line = lm.extraLineFragmentRect
                base = lm.defaultBaselineOffset(for: font)
            }
            guard line.height > 0 else { continue }
            let width = max(1, reserve - UI.Space.m)
            let style: [NSAttributedString.Key: Any] = [
                .font: f, .foregroundColor: err.isEmpty ? (flash == i ? theme.text : theme.accent) : theme.dim,
            ]
            if err.isEmpty, !a.str("short").isEmpty, (shown as NSString).size(withAttributes: style).width > width {
                shown = a.str("short")
            }
            let str = NSAttributedString(string: shown, attributes: style)
            let w = min(ceil(str.size().width), width)
            let r = snap(
                NSRect(x: right - w, y: line.minY + origin.y + base - f.ascender, width: w, height: UI.lineHeight(f)))
            if r.intersects(dirtyRect) {
                str.draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            }
            let rect = r.insetBy(dx: -UI.Space.xs, dy: -UI.Space.xxs)
            if err.isEmpty { hits.append((rect, i)) }
            tips.append((rect, err.isEmpty ? a.str("text") + " · Click to copy" : err))
            addToolTip(rect, owner: self, userData: nil)
        }
        window?.invalidateCursorRects(for: self)
    }

    @objc func view(
        _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?
    ) -> String {
        tips.first { $0.0.contains(point) }?.1 ?? ""
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        for (rect, _) in hits { addCursorRect(rect, cursor: .pointingHand) }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let pad = enclosingScrollView as? PadNode, pad.answersAreCurrent,
            let (_, i) = hits.first(where: { $0.0.contains(p) }), i < answers.count
        {
            let a = answers[i]
            pad.copy(a.str("plain").isEmpty ? a.str("text") : a.str("plain"))
            flash = i
            needsDisplay = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.flash = -1
                self?.needsDisplay = true
            }
            return
        }
        super.mouseDown(with: event)
    }
}
