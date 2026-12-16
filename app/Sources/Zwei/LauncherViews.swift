import AppKit

final class ResultsTable: NSTableView {
    private struct Press {
        let point: NSPoint
        let result: Launcher.PointerResult
        let click: Bool

        func moved(to location: NSPoint) -> Bool {
            hypot(location.x - point.x, location.y - point.y) >= Drag.threshold
        }
    }

    weak var launcher: Launcher?
    private var lastMouse: NSPoint?
    private var area: NSTrackingArea?
    private let dragSource = Drag.Source()
    private var press: Press?
    private var trackingPress = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let p = event.locationInWindow
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        trackingPress = false
        press = nil
        guard modifiers.isEmpty, let result = launcher?.pressResult(at: row(at: convert(p, from: nil))) else {
            super.mouseDown(with: event)
            return
        }
        press = Press(point: p, result: result, click: event.clickCount == 1)
        trackingPress = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard trackingPress else {
            super.mouseDragged(with: event)
            return
        }
        guard let press, press.moved(to: event.locationInWindow) else { return }
        self.press = nil
        guard let writers = launcher?.dragWriters(for: press.result), !writers.isEmpty else { return }
        trackingPress = false
        let anchor = convert(press.point, from: nil)
        let session = beginDraggingSession(
            with: writers.map { Drag.item($0, at: anchor) }, event: event, source: dragSource)
        session.draggingFormation = .pile
    }

    override func mouseUp(with event: NSEvent) {
        guard trackingPress else {
            super.mouseUp(with: event)
            return
        }
        let press = self.press
        self.press = nil
        trackingPress = false
        let p = event.locationInWindow
        guard let press, press.click, !press.moved(to: p) else { return }
        launcher?.releaseResult(press.result, at: row(at: convert(p, from: nil)))
    }

    override func mouseMoved(with e: NSEvent) {
        guard !trackingPress, !Drag.active else { return }
        let screen = NSEvent.mouseLocation
        guard screen != lastMouse else { return }
        let first = lastMouse == nil
        lastMouse = screen
        if first { return }
        launcher?.hover(row(at: convert(e.locationInWindow, from: nil)))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        launcher?.menu(forRow: row(at: convert(event.locationInWindow, from: nil)))
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingSource is Drag.Source ? [] : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingSource is Drag.Source ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { Drag.accept(sender) }
}

enum LauncherLayout {
    static let minimumPreviewHeight: CGFloat = 176
    static let pillInset: CGFloat = 8

    static func panelWidth(_ theme: Theme, split: Bool) -> CGFloat {
        split ? max(theme.width, min(theme.width * 1.42, 1040)) : theme.width
    }

    static func listFrame(in body: NSRect, theme: Theme, split: Bool) -> NSRect {
        let minimum = min(
            body.width * 0.55, max(240, theme.padding * 2 + (theme.icons ? theme.iconSize + 12 : 0) + 172))
        let width = split ? floor(max(minimum, body.width * (1 - theme.previewWidth))) : body.width
        return NSRect(
            x: split && theme.previewLeft ? body.maxX - width : body.minX, y: body.minY,
            width: width, height: body.height)
    }

    static func barQueryWidth(_ width: CGFloat) -> CGFloat { floor(min(width * 0.42, max(240, width * 0.3))) }

    static func selectionFrame(in row: NSRect, width: CGFloat) -> NSRect {
        NSRect(
            x: row.minX + pillInset, y: row.minY + 1, width: max(0, width - pillInset * 2),
            height: max(0, row.height - 2))
    }
}

final class BarStrip: DrawnView {
    var previewTheme: Theme? {
        didSet {
            widths.removeAll(keepingCapacity: true)
            needsDisplay = true
        }
    }
    var items: [[String: Any]] = [] {
        didSet {
            first = 0
            hits.removeAll(keepingCapacity: true)
            widths.removeAll(keepingCapacity: true)
            refreshAccessibility()
            needsDisplay = true
        }
    }
    private var widths: [Int: CGFloat] = [:]
    var selected = -1 {
        didSet {
            if selected != oldValue {
                refreshAccessibility()
                needsDisplay = true
            }
        }
    }
    var onPick: ((Int) -> Void)?
    var onPage: ((Int) -> Void)?
    var notch: ClosedRange<CGFloat>? { didSet { if notch != oldValue { needsDisplay = true } } }
    private var first = 0
    private var hits: [(Int, NSRect)] = []
    var page: Int { max(1, hits.count) }
    private let arrow: CGFloat = 20
    private let gap: CGFloat = 2

    private func refreshAccessibility() {
        guard items.indices.contains(selected) else {
            setAccessibilityElement(false)
            setAccessibilityLabel(nil)
            return
        }
        let item = items[selected], reason = item.str("disabled")
        let extra = reason.isEmpty ? item.str("subtitle") : reason
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityEnabled(reason.isEmpty || item.bool("fixable"))
        setAccessibilityLabel(
            [item.str("title"), extra, "\(selected + 1) of \(items.count)"].filter { !$0.isEmpty }.joined(
                separator: ", "))
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onPick, items.indices.contains(selected),
            items[selected].str("disabled").isEmpty || items[selected].bool("fixable")
        else { return false }
        onPick(selected)
        return true
    }

    override func accessibilityPerformIncrement() -> Bool {
        guard let onPage, let last = hits.last, last.0 + 1 < items.count else { return false }
        onPage(1)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        guard let onPage, first > 0 else { return false }
        onPage(-1)
        return true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if p.x < arrow, first > 0 {
            onPage?(-1)
            return
        }
        if p.x >= bounds.maxX - arrow, let last = hits.last, last.0 + 1 < items.count {
            onPage?(1)
            return
        }
        if let hit = hits.first(where: { $0.1.contains(p) }) { onPick?(hit.0) }
    }

    private func label(_ item: [String: Any], _ t: Theme, selected: Bool = false) -> NSAttributedString {
        let disabled = !item.str("disabled").isEmpty
        let (primary, secondary) = UI.ink(t, selected: selected, disabled: disabled)
        let s = NSMutableAttributedString(
            string: item.str("title"),
            attributes: [
                .font: t.font(), .foregroundColor: primary,
            ])
        if t.subtitles, !item.str("subtitle").isEmpty {
            s.append(
                NSAttributedString(
                    string: "  " + item.str("subtitle"),
                    attributes: [
                        .font: t.font(t.subtitleSize), .foregroundColor: secondary,
                    ]))
        }
        return s
    }

    private func icon(_ t: Theme) -> CGFloat { t.icons ? max(0, min(t.iconSize, bounds.height - 8)) : 0 }

    private func width(_ index: Int, _ t: Theme) -> CGFloat {
        if widths[index] == nil { widths[index] = ceil(label(items[index], t).size().width) + 20 }
        let i = icon(t)
        return min((widths[index] ?? 0) + (i > 0 ? i + 8 : 0), max(80, bounds.width * 0.45))
    }

    override func draw(_ dirtyRect: NSRect) {
        let t = previewTheme ?? Theme.launcher
        hits = []
        guard !items.isEmpty else { return }
        if items.indices.contains(selected) {
            let previous = first
            first = selected
            var x = bounds.maxX - arrow
            while first >= previous {
                let w = width(first, t)
                if let g = notch, x > g.lowerBound, x - w < g.upperBound { x = g.lowerBound }
                if x - w < arrow {
                    first = min(first + 1, selected)
                    break
                }
                x -= w + gap
                if first == previous { break }
                first -= 1
            }
        }
        first = min(first, items.count - 1)
        let inset: CGFloat = t.selectionRadius > 0 ? 4 : 0
        let dark = effectiveAppearance.isDark
        var x = arrow
        var more = false
        for i in first..<items.count {
            let needed = width(i, t)
            if let g = notch, x < g.upperBound, x + needed > g.lowerBound { x = max(x, g.upperBound) }
            let w = min(needed, bounds.maxX - arrow - x)
            if w <= 0 || (i > first && w < needed) {
                more = true
                break
            }
            let r = NSRect(x: x, y: inset, width: w, height: bounds.height - inset * 2)
            let on = i == selected
            if on { t.paintSelection(r, dark: dark) }
            let ink: NSColor? = on && t.selection == "accent" ? t.onAccent : nil
            var tx = r.minX + 10
            let size = icon(t)
            if size > 0, let img = Icons.artwork(items[i].str("icon"), size: size, fallback: "command") {
                let ir = NSRect(x: tx, y: ((bounds.height - size) / 2).rounded(), width: size, height: size)
                Icons.draw(img, in: ir, tint: img.isTemplate ? (ink ?? t.text) : nil, alpha: 1)
                tx += size + 8
            }
            let s = NSMutableAttributedString(attributedString: label(items[i], t, selected: on))
            let p = NSMutableParagraphStyle()
            p.lineBreakMode = .byTruncatingTail
            s.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: s.length))
            let h = ceil(s.size().height)
            s.draw(
                with: NSRect(x: tx, y: ((bounds.height - h) / 2).rounded(), width: max(0, r.maxX - 10 - tx), height: h),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            hits.append((i, r))
            x += w + gap
        }
        func mark(_ name: String, _ x: CGFloat) {
            guard let image = Icons.image("symbol:" + name, size: 16) else { return }
            Icons.draw(image, in: NSRect(x: x, y: 0, width: arrow, height: bounds.height), tint: t.dim, alpha: 1)
        }
        if first > 0 { mark("chevron.left", 0) }
        if more { mark("chevron.right", bounds.maxX - arrow) }
    }
}

final class Hairline: DrawnView {
    var previewTheme: Theme? { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let r =
            bounds.width >= bounds.height
            ? NSRect(x: 0, y: bounds.maxY - px, width: bounds.width, height: 0)
            : NSRect(x: 0, y: 0, width: 0, height: bounds.height)
        UI.hairline(r, in: self, theme: previewTheme ?? Theme.launcher)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }
}

final class RowView: NSTableRowView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var isSelected: Bool {
        didSet {
            guard isSelected != oldValue else { return }
            subviews.forEach {
                $0.setAccessibilitySelected(isSelected)
                $0.needsDisplay = true
            }
        }
    }
    override var isEmphasized: Bool {
        get { true }
        set {}
    }

    override func drawBackground(in dirtyRect: NSRect) {}
}

final class SectionCell: DrawnView {
    var previewTheme: Theme? { didSet { needsDisplay = true } }
    var title = "" {
        didSet {
            needsDisplay = true
            setAccessibilityElement(true)
            setAccessibilityRole(.staticText)
            setAccessibilityLabel(title)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let t = previewTheme ?? Theme.launcher
        let s = NSAttributedString(
            string: title,
            attributes: [
                .font: t.font(t.sectionSize, .semibold), .foregroundColor: t.dim,
            ])
        var x = max(t.padding, LauncherLayout.pillInset + UI.Space.s)
        let symbol: String?
        switch title {
        case "Favorites": symbol = "star.fill"
        case "Recent Searches", "Recent": symbol = "clock.arrow.circlepath"
        case "Pinned": symbol = "pin.fill"
        case "Suggestions", "Top Hits": symbol = "bolt.fill"
        default: symbol = nil
        }
        if t.sectionIcons, t.icons, let symbol, let image = Icons.image("symbol:" + symbol, size: t.sectionSize + 4) {
            let w = t.sectionSize + 1
            Icons.draw(image, in: NSRect(x: x, y: 0, width: w, height: bounds.height), tint: t.dim, alpha: 1)
            x += w + UI.Space.xs
        }
        s.draw(
            with: NSRect(
                x: x, y: ((bounds.height - s.size().height) / 2).rounded(), width: max(0, bounds.width - x * 2),
                height: ceil(s.size().height)),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

private struct AliasBadge {
    enum Match: String { case exact, prefix, ambiguous }
    let text: String
    let match: Match?

    init?(_ item: [String: Any]) {
        match = Match(rawValue: item.str("alias_match"))
        let raw = item.str("matched_alias")
        text = raw.isEmpty ? item.str("alias") : raw
        if text.isEmpty { return nil }
    }

    var label: String {
        switch match {
        case .exact: "Exact alias \(text)"
        case .prefix: "Alias prefix \(text)"
        case .ambiguous: "Shared alias \(text)"
        case nil: "Alias \(text)"
        }
    }

    var title: String { match == .ambiguous ? "Shared · \(text)" : text }
}

private struct ShortcutCap {
    let label: String
    let font: NSFont
    let width: CGFloat
    let plain: Bool
    private var keys: [(String, CGFloat)] = []

    init(_ chord: String, theme: Theme, available: CGFloat) {
        let face = theme.font(UI.Size.caption, .medium)
        func measure(_ s: String) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: face]).width) }
        font = face
        plain = theme.shortcutStyle == "plain"
        if theme.shortcutStyle == "individual" {
            let (mods, key) = Keys.split(Keys.canon(chord))
            let parts = (mods + [key]).map { Keys.glyphs[$0] ?? $0.uppercased() }
            label = parts.joined()
            let caps = parts.map { ($0, max(18, measure($0) + 7)) }
            let total = caps.reduce(CGFloat(-2)) { $0 + $1.1 + 2 }
            if total <= available {
                keys = caps
                width = total
                return
            }
        } else {
            label = Keys.display(chord)
        }
        width = plain ? measure(label) : max(20, measure(label) + 10)
    }

    func draw(at x: CGFloat, in view: NSView, ink: NSColor) {
        let h = min(view.bounds.height - 2, max(18, UI.lineHeight(font) + 3))
        guard h > 0 else { return }
        var cap = NSRect(x: x, y: view.bounds.midY - h / 2, width: width, height: h)
        if keys.isEmpty {
            draw(label, in: view.snap(cap), view: view, ink: ink)
            return
        }
        for (key, width) in keys {
            cap.size.width = width
            draw(key, in: view.snap(cap), view: view, ink: ink)
            cap.origin.x += width + 2
        }
    }

    private func draw(_ key: String, in cap: NSRect, view: NSView, ink: NSColor) {
        defer { UI.text(key, centeredIn: cap, font: font, color: ink, align: .center) }
        guard !plain else { return }
        ink.withAlphaComponent(0.085).setFill()
        let r = UI.Radius.chip
        NSBezierPath(roundedRect: cap, xRadius: r, yRadius: r).fill()
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            ink.withAlphaComponent(0.55).setStroke()
            let edge = NSBezierPath(roundedRect: cap.insetBy(dx: view.px / 2, dy: view.px / 2), xRadius: r, yRadius: r)
            edge.lineWidth = view.px
            edge.stroke()
        }
    }
}

final class ItemCell: DrawnView {
    var breadcrumb: String?
    var previewTheme: Theme? { didSet { needsDisplay = true } }
    var previewSelected: Bool? { didSet { needsDisplay = true } }
    var hasNextResult = false { didSet { if oldValue != hasNextResult { needsDisplay = true } } }
    var onPress: (() -> Bool)?
    var numberHint: Int? { didSet { if numberHint != oldValue { needsDisplay = true } } }
    var item: [String: Any] = [:] {
        didSet {
            needsDisplay = true
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
            setAccessibilityEnabled(available)
            let extra = item.str("disabled").isEmpty ? item.str("subtitle") : item.str("disabled")
            let alias = AliasBadge(item)
            let state = item.str("mark") == "running" ? "Running" : item.str("mark") == "on" ? "On" : ""
            let key = shortcut(previewTheme ?? Theme.launcher)
            let fields = [
                item.str("title"), extra, alias?.label ?? "", item.str("badge"), state,
                key.isEmpty ? "" : Keys.display(key), item.bool("fixable") ? "Fix" : "",
            ].filter { !$0.isEmpty }
            toolTip = fields.joined(separator: "\n")
            setAccessibilityLabel(fields.joined(separator: ", "))
        }
    }

    private var selected: Bool { previewSelected ?? (superview as? NSTableRowView)?.isSelected ?? false }
    private var available: Bool { item.str("disabled").isEmpty || item.bool("fixable") }

    private func shortcut(_ theme: Theme) -> String {
        let key = item.str("shortcut")
        return !key.isEmpty && item["path"] is [Int] ? theme.shown(key) : key
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func accessibilityPerformPress() -> Bool {
        available && (onPress?() ?? false)
    }

    override func draw(_ dirtyRect: NSRect) {
        let tt = CACurrentMediaTime()
        defer {
            if Trace.on {
                let d = (CACurrentMediaTime() - tt) * 1000
                Trace.draws += 1
                Trace.drawMs += d
                if d > 1 { Trace.log(String(format: "draw %@ %.2f ms", item.str("title"), d)) }
            }
        }
        let t = previewTheme ?? Theme.launcher
        let disabled = !item.str("disabled").isEmpty
        let onAccent = selected && t.selection == "accent"
        let ink = t.onAccent
        let (primary, secondary) = UI.ink(t, selected: selected, disabled: disabled)
        var x = max(t.padding, LauncherLayout.pillInset + UI.Space.s)
        let h = bounds.height
        if t.icons {
            let size = t.iconSize
            let r = NSRect(x: x, y: ((h - size) / 2).rounded(), width: size, height: size)
            let spec = item.str("icon")
            let inner = (size * 0.8).rounded()
            let ri = r.insetBy(dx: (size - inner) / 2, dy: (size - inner) / 2)
            if item.bool("plugin_symbol"), t.iconStyle == "tile", spec.hasPrefix("symbol:"),
                let tile = Icons.tile(String(spec.dropFirst(7)), size: inner)
            {
                tile.draw(
                    in: ri, from: .zero, operation: .sourceOver, fraction: disabled ? 0.4 : 1, respectFlipped: true,
                    hints: nil)
            } else if let img = Icons.artwork(spec, size: size, fallback: "command") {
                Icons.draw(
                    img, in: img.isTemplate ? ri : r, tint: img.isTemplate ? (onAccent ? ink : t.text) : nil,
                    alpha: disabled ? 0.4 : 1)
            }
            if item.str("mark") == "running" || item.str("mark") == "on" {
                (onAccent ? ink : t.dim).setFill()
                NSBezierPath(ovalIn: NSRect(x: x - 9, y: h / 2 - 2, width: 4, height: 4)).fill()
            }
            x += size + 12
        }
        var right = bounds.width - max(t.padding, LauncherLayout.pillInset + UI.Space.s)
        if hasNextResult, t.rowSeparators != "none" {
            let start = t.rowSeparators == "full" ? LauncherLayout.pillInset : x
            let end = t.rowSeparators == "full" ? bounds.width - LauncherLayout.pillInset : right
            if end > start { UI.hairline(NSRect(x: start, y: 0, width: end - start, height: 0), in: self, theme: t) }
        }
        let key = numberHint.map { "cmd+\($0)" } ?? (t.shortcuts ? shortcut(t) : "")
        if !key.isEmpty {
            let cap = ShortcutCap(key, theme: t, available: right - x - 48)
            if right - x >= cap.width + 48 {
                cap.draw(at: right - cap.width, in: self, ink: primary)
                right -= cap.width + UI.Space.m
            }
        }
        let badge = item.str("badge")
        if !badge.isEmpty && t.badges && right - x > 90 {
            let font = t.font(UI.Size.footnote)
            let w = min(ceil((badge as NSString).size(withAttributes: [.font: font]).width), (right - x) * 0.32)
            let rect = NSRect(x: right - w, y: 0, width: w, height: h)
            if ["›", "✓"].contains(badge),
                let image = Icons.image("symbol:" + (badge == "›" ? "chevron.right" : "checkmark"), size: 16)
            {
                Icons.draw(image, in: NSRect(x: right - 14, y: 0, width: 14, height: h), tint: secondary, alpha: 1)
                right -= 14 + UI.Space.s
            } else {
                UI.text(badge, centeredIn: rect, font: font, color: secondary, align: .right)
                right -= w + UI.Space.m
            }
        }
        let titleText = item.str("title")
        var sub = disabled ? item.str("disabled") : (t.subtitles ? item.str("subtitle") : "")
        if let breadcrumb, !disabled {
            if let suffix = sub.range(of: " · ", options: .backwards) {
                let folder = sub[suffix.upperBound...]
                if folder.hasPrefix("/") || folder.hasPrefix("~") { sub = String(sub[..<suffix.lowerBound]) }
            } else if sub.hasPrefix("/") || sub.hasPrefix("~") {
                sub = ""
            }
            let font = t.font(t.subtitleSize)
            let width = min(ceil((breadcrumb as NSString).size(withAttributes: [.font: font]).width), (right - x) * 0.5)
            if width > 0 {
                UI.text(
                    breadcrumb, centeredIn: NSRect(x: right - width, y: 0, width: width, height: h),
                    font: font, color: secondary, align: .right, truncate: .byTruncatingMiddle)
                right -= width + UI.Space.m
            }
        }
        let titleHeight = UI.lineHeight(t.font())
        let subHeight = UI.lineHeight(t.font(t.subtitleSize))
        let stacked = t.stacked && !sub.isEmpty && h >= titleHeight + subHeight + 3
        let topY = ((h - titleHeight + (stacked ? subHeight + 1 : 0)) / 2).rounded()
        let title = NSMutableAttributedString(
            string: titleText,
            attributes: [.font: t.font(nil, stacked ? .medium : .regular), .foregroundColor: primary])
        if let hl = item["hl"] as? [Int], !disabled, t.highlight {
            var attrs: [NSAttributedString.Key: Any] = [.font: t.font(nil, .bold)]
            switch t.matchStyle {
            case "underline": attrs = [.underlineStyle: NSUnderlineStyle.single.rawValue]
            case "color" where !onAccent:
                let bg = t.background ?? .windowBackgroundColor
                if Theme.contrast(t.accent, bg) >= 4.5 { attrs[.foregroundColor] = t.accent }
            default: break
            }
            var start = 0, hit = 0
            for (i, character) in titleText.enumerated() {
                guard hit < hl.count else { break }
                let length = character.utf16.count
                if hl[hit] == i {
                    title.addAttributes(attrs, range: NSRange(location: start, length: length))
                    hit += 1
                }
                start += length
            }
        }
        if t.aliases, let alias = AliasBadge(item) {
            let tw = ceil(title.size().width)
            let size = max(9, t.fontSize - 4)
            let label = alias.title as NSString
            let font = t.font(size, alias.match == .exact ? .semibold : .medium)
            let width = label.size(withAttributes: [.font: font]).width
            let cw = min(ceil(width) + 12, bounds.width * 0.3)
            let ch = ceil(font.ascender - font.descender + font.leading) + 4
            let fitsInline = !stacked && x + tw + 8 + cw <= right
            if fitsInline || ((stacked || alias.match != nil) && right - x > cw + 50) {
                let chipX = fitsInline ? x + tw + 8 : right - cw
                let chip = NSRect(x: chipX, y: ((h - ch) / 2).rounded(), width: cw, height: ch)
                let accent = onAccent ? ink : (alias.match == .ambiguous ? t.color("warn") : t.accent)
                let fill =
                    onAccent
                    ? ink.withAlphaComponent(0.08)
                    : (alias.match == .exact ? accent.withAlphaComponent(0.16) : t.text.withAlphaComponent(0.06))
                fill.setFill()
                NSBezierPath(roundedRect: chip, xRadius: 5, yRadius: 5).fill()
                (alias.match == nil ? t.text.withAlphaComponent(0.1) : accent.withAlphaComponent(0.55)).setStroke()
                let border = NSBezierPath(roundedRect: chip.insetBy(dx: 0.5, dy: 0.5), xRadius: 4.5, yRadius: 4.5)
                border.lineWidth = alias.match == nil ? px : 1
                border.stroke()
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byTruncatingTail
                label.draw(
                    in: chip.insetBy(dx: 6, dy: 2),
                    withAttributes: [
                        .font: font, .foregroundColor: alias.match == .exact ? primary : secondary,
                        .paragraphStyle: paragraph,
                    ])
                if fitsInline {
                    let th0 = ceil(title.size().height)
                    title.draw(
                        with: NSRect(x: x, y: ((h - th0) / 2).rounded(), width: tw, height: th0),
                        options: [.usesLineFragmentOrigin])
                    let start = chip.maxX + UI.Space.s
                    if !sub.isEmpty, right - start >= 30 {
                        UI.text(
                            sub, centeredIn: NSRect(x: start, y: 0, width: right - start, height: h),
                            font: t.font(t.subtitleSize), color: secondary)
                    }
                    return
                } else {
                    right = chip.minX - 8
                }
            }
        }
        if stacked {
            let font = t.font(t.subtitleSize)
            let line = UI.lineHeight(font)
            UI.text(
                sub, in: NSRect(x: x, y: topY - line - 1, width: max(0, right - x), height: line), font: font,
                color: secondary)
        } else if !sub.isEmpty {
            title.append(
                NSAttributedString(
                    string: "  " + sub, attributes: [.font: t.font(t.subtitleSize), .foregroundColor: secondary]))
        }
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        title.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: title.length))
        let th = ceil(title.size().height)
        title.draw(
            with: NSRect(x: x, y: stacked ? topY : ((h - th) / 2).rounded(), width: max(0, right - x), height: th),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

final class HeaderView: NSView {
    let field = QueryField()
    var problems = 0 { didSet { if problems != oldValue { refreshProblems() } } }
    var onProblems: (() -> Void)?
    private let problemButton = NSButton()
    private let icon = NSImageView()
    let crumb = CrumbView()
    private var view: [String: Any] = [:]
    private var theme = Theme.launcher

    override init(frame: NSRect) {
        super.init(frame: frame)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.lineBreakMode = .byTruncatingTail
        field.setAccessibilityLabel("Search Zwei")
        icon.imageScaling = .scaleProportionallyDown
        icon.contentTintColor = theme.dim
        problemButton.isBordered = false
        problemButton.imagePosition = .imageLeading
        problemButton.target = self
        problemButton.action = #selector(showProblems)
        problemButton.isHidden = true
        for v in [icon, crumb, field, problemButton] as [NSView] { addSubview(v) }
    }

    @objc private func showProblems() { onProblems?() }

    private func refreshProblems() {
        problemButton.isHidden = problems == 0
        guard problems > 0 else {
            needsLayout = true
            return
        }
        let text = problems == 1 ? "1 problem" : "\(problems) problems"
        problemButton.image = Icons.image("symbol:exclamationmark.triangle.fill", size: 13)
        problemButton.contentTintColor = theme.color("warn")
        problemButton.attributedTitle = NSAttributedString(
            string: text, attributes: [.font: theme.font(12), .foregroundColor: theme.color("warn")])
        problemButton.setAccessibilityLabel(text)
        problemButton.toolTip = "Show " + text
        needsLayout = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(_ t: Theme) {
        theme = t
        field.font = t.font(t.querySize)
        field.textColor = t.text
        field.theme = t
        icon.contentTintColor = t.dim
        crumb.theme = t
        refreshProblems()
        update(view: view)
    }

    func updateIcon() {
        let data = view.dict("data")
        let depth = view.int("depth")
        var symbol = data.str("icon")
        if symbol.isEmpty {
            symbol = depth > 0 ? (view.str("title").isEmpty ? "symbol:chevron.left" : "") : theme.searchIcon
        }
        if !symbol.isEmpty, !symbol.contains(":") { symbol = "symbol:" + symbol }
        let image = Icons.cached(symbol, size: theme.iconSize)
        let hadIcon = icon.image != nil
        icon.image = image ?? (symbol.isEmpty ? nil : Icons.image("symbol:magnifyingglass", size: theme.iconSize))
        if hadIcon != (icon.image != nil) { needsLayout = true }
    }

    func update(view: [String: Any]) {
        self.view = view
        let data = view.dict("data")
        let depth = view.int("depth")
        updateIcon()
        crumb.title = view.str("title")
        field.setAccessibilityLabel(crumb.title.isEmpty ? "Search Zwei" : "Search " + crumb.title)
        crumb.isHidden = crumb.title.isEmpty
        let fallback = theme.placeholder
        let placeholder = view.str("placeholder").isEmpty ? (depth > 0 ? "" : fallback) : view.str("placeholder")
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .font: field.font ?? theme.font(theme.querySize), .foregroundColor: theme.dim,
                .paragraphStyle: paragraph,
            ])
        field.isHidden = data.str("kind") == "app" && !data.bool("input")
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let size = min(theme.iconSize, max(0, h - 6), floor(bounds.width / 6))
        let pad = min(theme.padding, floor(bounds.width * 0.08))
        let gap = bounds.width < 260 ? UI.Space.s : UI.Space.m
        let placeholder = ceil(field.placeholderAttributedString?.size().width ?? 0) + 6
        let controls: CGFloat = (crumb.title.isEmpty ? 0 : 30) + (problems > 0 ? 32 : 0)
        let roomForText = max(70, bounds.width - 2 * pad - controls)
        let reserve =
            field.isHidden ? 0 : min(roomForText, floor(bounds.width * 0.56), max(88, theme.querySize * 5, placeholder))
        var right = bounds.width - pad
        let hasIcon = icon.image != nil && right - pad - size - gap >= reserve + controls
        icon.isHidden = !hasIcon
        icon.frame = NSRect(x: pad, y: ((h - size) / 2).rounded(), width: size, height: size)
        var x: CGFloat = hasIcon ? pad + size + gap : pad
        if !problemButton.isHidden {
            let compact = right - x < reserve + (crumb.title.isEmpty ? 0 : 88) + 108
            let placement: NSControl.ImagePosition = compact ? .imageOnly : .imageLeading
            if problemButton.imagePosition != placement { problemButton.imagePosition = placement }
            let s = problemButton.fittingSize
            let width = max(24, s.width), height = min(h, max(24, s.height))
            right -= width
            problemButton.frame = NSRect(x: right, y: ((h - height) / 2).rounded(), width: width, height: height)
            right -= UI.Space.s
        }
        let room = min(crumb.fittingWidth, floor(bounds.width * 0.45), right - x - reserve - UI.Space.s)
        crumb.isHidden = crumb.title.isEmpty || room < 22
        if !crumb.isHidden {
            let w = room < 56 ? 22 : room
            let ch = min(24, max(0, h - 4))
            crumb.frame = NSRect(x: x, y: ((h - ch) / 2).rounded(), width: w, height: ch)
            x += w + UI.Space.s
        }
        let fh = field.intrinsicContentSize.height
        field.frame = NSRect(x: x, y: ((h - fh) / 2).rounded(), width: max(0, right - x), height: fh)
    }
}

final class CrumbView: DrawnView {
    var onBack: (() -> Void)?
    var theme = Theme.launcher { didSet { needsDisplay = true } }
    var title = "" {
        didSet {
            setAccessibilityElement(!title.isEmpty)
            setAccessibilityRole(.button)
            setAccessibilityLabel("Back from " + title)
            toolTip = "Back from " + title + " (⌘[)"
            needsDisplay = true
        }
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseDown(with event: NSEvent) { onBack?() }
    override func accessibilityPerformPress() -> Bool {
        guard let onBack, !isHidden else { return false }
        onBack()
        return true
    }

    private var text: NSAttributedString {
        NSAttributedString(string: title, attributes: [.font: theme.font(12, .medium), .foregroundColor: theme.dim])
    }

    var fittingWidth: CGFloat { ceil(text.size().width) + 34 }

    override func draw(_ dirtyRect: NSRect) {
        theme.text.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        if let arrow = UI.symbol("chevron.backward", nil, size: 10, weight: .semibold) {
            Icons.draw(
                arrow, in: NSRect(x: bounds.width < 34 ? 6 : 8, y: (bounds.height - 10) / 2, width: 10, height: 10),
                tint: theme.dim, alpha: 1)
        }
        guard bounds.width >= 34 else { return }
        let s = NSMutableAttributedString(attributedString: text)
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        s.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: s.length))
        let h = ceil(s.size().height)
        s.draw(
            with: NSRect(x: 22, y: ((bounds.height - h) / 2).rounded(), width: max(0, bounds.width - 33), height: h),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

private final class FooterHint: NSButton {
    private var cap: ShortcutCap?
    private var ink = NSColor.labelColor
    private var label = NSFont.systemFont(ofSize: UI.Size.footnote)
    private var tracking: NSTrackingArea?
    private var inside = false { didSet { needsDisplay = true } }
    private var pressed: Int?
    var revision = 0
    var perform: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        target = self
        action = #selector(run)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { inside = true }
    override func mouseExited(with event: NSEvent) { inside = false }

    override func mouseDown(with event: NSEvent) {
        pressed = revision
        super.mouseDown(with: event)
        pressed = nil
    }

    @objc private func run() {
        guard !isHidden, pressed == nil || pressed == revision else { return }
        perform?()
    }

    func place(
        _ name: String?, key: String, theme t: Theme, row: NSRect, right: inout CGFloat, minimum: CGFloat,
        truncate: Bool = true
    ) {
        guard let name, !name.isEmpty else {
            isHidden = true
            return
        }
        let font = t.font(UI.Size.footnote)
        let labelWidth = ceil((name as NSString).size(withAttributes: [.font: font]).width)
        let cap = ShortcutCap(t.shown(key), theme: t, available: right - minimum - min(labelWidth, 46) - 20)
        let w = min(labelWidth, right - minimum - cap.width - 20)
        guard w >= (truncate ? min(labelWidth, 46) : labelWidth) else {
            isHidden = true
            return
        }
        self.cap = cap
        label = font
        ink = t.text
        if title != name { title = name }
        let help = "\(name) (\(cap.label))"
        if toolTip != help {
            toolTip = help
            setAccessibilityLabel(help)
        }
        let width = w + cap.width + 19
        frame = NSRect(x: right - width, y: row.minY, width: width, height: row.height)
        right = frame.minX - UI.Space.xs
        isHidden = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let cap else { return }
        if inside || isHighlighted {
            ink.withAlphaComponent(isHighlighted ? 0.14 : 0.06).setFill()
            let r = UI.Radius.control
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 2), xRadius: r, yRadius: r).fill()
        }
        let x = bounds.maxX - cap.width - 6
        cap.draw(at: x, in: self, ink: ink)
        UI.text(title, centeredIn: NSRect(x: 6, y: 0, width: x - 13, height: bounds.height), font: label, color: ink)
    }
}

final class FooterView: DrawnView {
    var previewTheme: Theme? { didSet { refresh() } }
    var problems = 0 { didSet { if problems != oldValue { refresh() } } }
    var total = 0 { didSet { if total != oldValue { refresh() } } }
    var onProblems: (() -> Void)?
    var onPrimary: (() -> Void)? { didSet { primary.perform = onPrimary } }
    var onAlternate: (() -> Void)? { didSet { alternate.perform = onAlternate } }
    var onActions: (() -> Void)? { didSet { more.perform = onActions } }
    var onDrill: (() -> Void)? { didSet { drill.perform = onDrill } }
    private let primary = FooterHint(), alternate = FooterHint(), more = FooterHint(), drill = FooterHint()
    private let problem = NSButton()
    private var actions: [[String: Any]] = []
    private var viewingActions = false
    private var note = ""
    private var disabledReason = ""
    private var kind = ""
    private var clear: DispatchWorkItem?
    private var status = NSRect.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        problem.isBordered = false
        problem.imagePosition = .imageLeading
        problem.target = self
        problem.action = #selector(showProblems)
        for button in [primary, alternate, more, drill, problem] { addSubview(button) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func showProblems() { onProblems?() }

    private func refresh() {
        needsLayout = true
        needsDisplay = true
    }

    func update(detail: [String: Any], item: [String: Any]?, view: [String: Any]) {
        actions = detail.list("actions").filter { !$0.bool("separator") && $0["header"] == nil }
        for button in [primary, alternate, more, drill] { button.revision += 1 }
        viewingActions = view.dict("data").str("kind") == "actions"
        disabledReason = item?.str("disabled") ?? ""
        if item == nil && detail.isEmpty && view.isEmpty {
            clear?.cancel()
            clear = nil
        }
        if clear == nil {
            note = disabledReason
            kind = ""
        }
        refresh()
    }

    func flash(_ text: String, kind: String = "") {
        clear?.cancel()
        note = text
        self.kind = kind
        refresh()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.note = self.disabledReason
            self.kind = ""
            self.clear = nil
            self.refresh()
        }
        clear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    override func layout() {
        super.layout()
        let t = previewTheme ?? Theme.launcher
        let row = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - px))
        var x = max(t.padding, UI.Space.l)
        var right = row.maxX - x + 6
        problem.isHidden = problems <= 0 || !t.problems || row.width < 130
        if !problem.isHidden {
            let title = problems == 1 ? "1 problem" : "\(problems) problems"
            problem.image = Icons.image("symbol:exclamationmark.triangle.fill", size: 15)
            problem.contentTintColor = t.color("warn")
            problem.attributedTitle = NSAttributedString(
                string: title, attributes: [.font: t.font(UI.Size.footnote), .foregroundColor: t.text])
            problem.toolTip = "Show " + title
            problem.setAccessibilityLabel(problem.toolTip)
            problem.imagePosition = row.width < 330 || !note.isEmpty ? .imageOnly : .imageLeading
            problem.frame = NSRect(x: x, y: row.minY, width: max(24, problem.fittingSize.width), height: row.height)
            x = problem.frame.maxX + UI.Space.s
        }
        let minimum = x + (note.isEmpty ? 0 : min(row.width * 0.4, 180))
        let hints = t.footerHints && (!viewingActions || disabledReason.isEmpty) ? actions : []
        let group = hints.first { $0.bool("drill") && $0.str("disabled").isEmpty }
        let open = hints.first { $0.str("key") == "enter" && $0.str("disabled").isEmpty }
        let other = hints.first {
            $0.str("key") == "cmd+enter" && $0.str("disabled").isEmpty && $0["enabled"] as? Bool != false
        }
        let showMore = !viewingActions && hints.count > (group == nil ? 0 : 1)
        drill.place(group?.str("name"), key: "right", theme: t, row: row, right: &right, minimum: minimum)
        more.place(showMore ? "Actions" : nil, key: "cmd+k", theme: t, row: row, right: &right, minimum: minimum)
        primary.place(open?.str("name"), key: "enter", theme: t, row: row, right: &right, minimum: minimum)
        let reserve =
            count.isEmpty
            ? 0 : ceil((count as NSString).size(withAttributes: [.font: t.font(UI.Size.footnote)]).width) + UI.Space.m
        alternate.place(
            group == nil && !primary.isHidden && note.isEmpty ? other?.str("name") : nil,
            key: "cmd+enter", theme: t, row: row, right: &right, minimum: minimum + reserve, truncate: false)
        status = NSRect(x: x, y: 0, width: max(0, right - x - 6), height: row.height)
        toolTip = note.isEmpty ? nil : note
        setAccessibilityLabel(note.isEmpty ? (count.isEmpty ? "Actions" : count) : note)
    }

    private var count: String {
        guard (previewTheme ?? Theme.launcher).resultCount, total > 0, problem.isHidden else { return "" }
        return total == 1 ? "1 result" : "\(total) results"
    }

    override func draw(_ dirtyRect: NSRect) {
        let t = previewTheme ?? Theme.launcher
        UI.hairline(NSRect(x: 0, y: bounds.height - px, width: bounds.width, height: 0), in: self, theme: t)
        let label = t.font(UI.Size.footnote)
        var r = status
        guard r.width > 0 else { return }
        if note.isEmpty {
            if !count.isEmpty, (count as NSString).size(withAttributes: [.font: label]).width <= r.width {
                UI.text(count, centeredIn: r, font: label, color: t.dim)
            }
            return
        }
        if kind == "error" || kind == "warn" {
            let symbol = kind == "error" ? "exclamationmark.circle.fill" : "exclamationmark.triangle.fill"
            if let image = Icons.image("symbol:" + symbol, size: 15) {
                Icons.draw(
                    image, in: NSRect(x: r.minX, y: r.midY - 7, width: 14, height: 14), tint: t.color(kind), alpha: 1)
                r = r.divided(atDistance: 19, from: .minXEdge).remainder
            }
        }
        if r.width > 0 { UI.text(note, centeredIn: r, font: label, color: t.text) }
    }
}
