import AppKit

enum Spans {
    static let kinds = [
        "number", "operator", "unit", "function", "variable", "keyword", "date", "entity", "prefix", "comment",
    ]
    static let chips: Set<String> = ["prefix", "entity", "date", "unit", "variable"]

    static func parse(_ flat: [Any]) -> [(NSRange, String)] {
        var out: [(NSRange, String)] = []
        var i = 0
        while i + 2 < flat.count {
            if let loc = (flat[i] as? NSNumber)?.intValue, let len = (flat[i + 1] as? NSNumber)?.intValue,
                let kind = flat[i + 2] as? String, loc >= 0, len > 0
            {
                out.append((NSRange(location: loc, length: len), kind))
            }
            i += 3
        }
        return out
    }
}

extension Theme {
    func spanColor(_ kind: String) -> NSColor {
        if let c = tokens[kind] { return c.contrasting(toward: text) }
        switch kind {
        case "operator", "keyword": return dim
        case "comment": return faint
        default: break
        }
        let shift: [String: CGFloat] = [
            "unit": 0.08, "function": -0.10, "variable": 0.16, "date": 0.42, "entity": 0.58,
        ]
        let d = shift[kind] ?? 0, accent = accent, ink = text, back = background
        return NSColor(name: nil) { appearance in
            var out = ink
            appearance.performAsCurrentDrawingAppearance {
                guard let a = accent.usingColorSpace(.sRGB), let t = ink.usingColorSpace(.sRGB),
                    let b = (back ?? .windowBackgroundColor).usingColorSpace(.sRGB)
                else { return }
                var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, al: CGFloat = 0
                a.getHue(&h, saturation: &s, brightness: &v, alpha: &al)
                var hue = (h + d).truncatingRemainder(dividingBy: 1)
                if hue < 0 { hue += 1 }
                let base = NSColor(
                    colorSpace: .sRGB, hue: hue, saturation: max(s, 0.45), brightness: max(v, 0.55), alpha: 1)
                func contrast(_ c: NSColor) -> CGFloat { Theme.contrast(c, b) }
                var c = base
                for f in stride(from: CGFloat(0), through: 0.8, by: 0.1) {
                    c = base.blended(withFraction: f, of: t.withAlphaComponent(1)) ?? base
                    if contrast(c) >= 3.5 { break }
                }
                out = c.contrasting(toward: t)
            }
            return out
        }
    }
}

class SpanTextView: NSTextView {
    private(set) var spans: [(NSRange, String)] = []
    private var spannedText = ""
    private var colors: [String: NSColor] = [:]
    var theme = Theme.current {
        didSet {
            guard
                theme.tokenStyle != oldValue.tokenStyle || theme.tokens != oldValue.tokens
                    || theme.accent != oldValue.accent || theme.text != oldValue.text || theme.dim != oldValue.dim
                    || theme.faint != oldValue.faint || theme.background != oldValue.background
            else { return }
            colors.removeAll(keepingCapacity: true)
            restyle()
        }
    }
    var onKey: ((NSEvent) -> Bool)?

    func apply(spans new: [(NSRange, String)]) {
        let n = (string as NSString).length
        let clamped = new.compactMap { r, k -> (NSRange, String)? in
            guard r.location >= 0, r.location < n, r.length > 0 else { return nil }
            return (NSRange(location: r.location, length: min(r.length, n - r.location)), k)
        }
        let same =
            spannedText == string && clamped.count == spans.count
            && zip(clamped, spans).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        if same { return }
        spans = clamped
        spannedText = string
        restyle()
    }

    private var live: Bool { spannedText == string }

    private func restyle() {
        guard let lm = layoutManager else { return }
        let all = NSRange(location: 0, length: (string as NSString).length)
        for key in [NSAttributedString.Key.foregroundColor, .underlineStyle, .underlineColor] {
            lm.removeTemporaryAttribute(key, forCharacterRange: all)
        }
        let style = theme.tokenStyle
        if style != "off", live {
            let marked = hasMarkedText() ? markedRange() : NSRange(location: NSNotFound, length: 0)
            for (r, k) in spans where NSMaxRange(r) <= all.length {
                if marked.location != NSNotFound,
                    NSIntersectionRange(r, marked).length > 0 || r.location == marked.location
                {
                    continue
                }
                let c = colors[k] ?? theme.spanColor(k)
                if colors[k] == nil, colors.count < 32 { colors[k] = c }
                lm.addTemporaryAttribute(.foregroundColor, value: c, forCharacterRange: r)
                if style == "underline", Spans.chips.contains(k) {
                    lm.addTemporaryAttribute(
                        .underlineStyle, value: NSUnderlineStyle.single.rawValue, forCharacterRange: r)
                    lm.addTemporaryAttribute(.underlineColor, value: c, forCharacterRange: r)
                }
            }
        }
        needsDisplay = true
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard theme.tokenStyle == "chip", live, !hasMarkedText(), let lm = layoutManager, let tc = textContainer else {
            return
        }
        let n = (string as NSString).length
        let origin = textContainerOrigin
        let dirty = rect.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -UI.Space.xxs, dy: 0)
        let visible = lm.characterRange(
            forGlyphRange: lm.glyphRange(forBoundingRect: dirty, in: tc), actualGlyphRange: nil)
        for (r, k) in spans
        where NSMaxRange(r) <= n && NSIntersectionRange(r, visible).length > 0 && Spans.chips.contains(k) {
            let glyphs = lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
            guard glyphs.length > 0 else { continue }
            let fill = (colors[k] ?? theme.spanColor(k)).withAlphaComponent(0.18)
            lm.enumerateEnclosingRects(
                forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: tc
            ) { box, _ in
                let line = lm.lineFragmentUsedRect(forGlyphAt: glyphs.location, effectiveRange: nil)
                var b = box.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -UI.Space.xxs, dy: 0)
                b.size.height = min(b.height, line.height)
                b = self.snap(b)
                guard b.intersects(rect) else { return }
                fill.setFill()
                NSBezierPath(roundedRect: b, xRadius: UI.Radius.chip, yRadius: UI.Radius.chip).fill()
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) == true { return }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, onKey?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func didChangeText() {
        super.didChangeText()
        if hasMarkedText() { restyle() }
    }
}

final class QueryField: NSTextField {
    private final class Cell: NSTextFieldCell {
        static let editor: SpanTextView = {
            let t = SpanTextView(usingTextLayoutManager: false)
            t.isFieldEditor = true
            t.isRichText = false
            t.importsGraphics = false
            t.allowsUndo = true
            t.isAutomaticQuoteSubstitutionEnabled = false
            t.isAutomaticDashSubstitutionEnabled = false
            t.isAutomaticTextReplacementEnabled = false
            return t
        }()
        override func fieldEditor(for controlView: NSView) -> NSTextView? { Self.editor }
    }

    override class var cellClass: AnyClass? {
        get { Cell.self }
        set {}
    }

    private var styled = false
    var theme = Theme.current {
        didSet { (currentEditor() as? SpanTextView)?.theme = theme }
    }

    override func becomeFirstResponder() -> Bool {
        if styled {
            styled = false
            let s = stringValue
            stringValue = s
        }
        Cell.editor.theme = theme
        return super.becomeFirstResponder()
    }

    func setSpans(_ flat: [Any], for text: String) {
        guard stringValue == text else { return }
        let spans = Spans.parse(flat)
        if let editor = currentEditor() as? SpanTextView {
            editor.apply(spans: spans)
            return
        }
        guard !spans.isEmpty || styled else { return }
        styled = !spans.isEmpty && theme.tokenStyle != "off"
        guard styled, let font else {
            stringValue = text
            return
        }
        let a = NSMutableAttributedString(
            string: text, attributes: [.font: font, .foregroundColor: textColor ?? theme.text])
        let n = a.length
        for (r, k) in spans where NSMaxRange(r) <= n {
            a.addAttribute(.foregroundColor, value: theme.spanColor(k), range: r)
            if theme.tokenStyle == "underline", Spans.chips.contains(k) {
                a.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: r)
            }
        }
        attributedStringValue = a
    }
}
