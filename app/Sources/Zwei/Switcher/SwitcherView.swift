import AppKit

private final class SwitchAXItem: NSAccessibilityElement {
    var pick: (() -> Bool)?

    override func accessibilityPerformPress() -> Bool { pick?() ?? false }
}

final class SwitcherView: DrawnView {
    var items: [SwitchItem] = [] { didSet { accessibilityRevision &+= 1 } }
    private var accessibilityRevision = 0
    private var selected = 0
    var onPick: ((Int) -> Void)?
    var onMenu: ((Int) -> NSMenu?)?
    var onHover: ((Int) -> Void)?
    var onScroll: ((Int) -> Void)?
    var onFix: (() -> Void)?
    var onKey: ((NSEvent) -> Void)?
    var onBack: (() -> Void)?
    var crumb = ""
    var empty = "No windows"
    var icon: ((SwitchItem, CGFloat) -> NSImage?)?
    var thumb: ((SwitchItem, PreviewStyle) -> NSImage?)?
    private(set) var columns = 1

    private var kind = "grid"
    private var size: CGFloat = 60
    private var thumbW: CGFloat = 200
    private var previewStyle: PreviewStyle = .clear
    private var titles = true
    private var query = ""
    private var searching = false
    private var hint: String?
    private var limit = NSSize(width: 1200, height: 800)
    private var rects: [NSRect] = []
    private var offset: CGFloat = 0
    private var viewport: CGFloat = 0
    private var armed = false
    private var lastMouse = NSPoint.zero

    private var pad: CGFloat { kind == "list" ? Theme.current.listInset : UI.Space.m }
    private static let crumbHeight: CGFloat = 36
    private var head: CGFloat { searching ? Theme.current.headerHeight : crumb.isEmpty ? 0 : Self.crumbHeight }
    private var foot: CGFloat { hint == nil ? 0 : Theme.current.footerHeight }
    private var permissionRect: NSRect {
        NSRect(
            x: bounds.width - Theme.current.padding - 80, y: bounds.height - foot,
            width: 80 + Theme.current.padding, height: foot)
    }
    private var bodyRect: NSRect { NSRect(x: 0, y: head, width: bounds.width, height: bounds.height - head - foot) }
    private var rowH: CGFloat { Theme.current.rowHeight }
    private var thumbH: CGFloat { (thumbW * 0.625).rounded() }
    private var cell: NSSize {
        let height =
            kind == "previews" ? thumbH + UI.Space.m * 2 + (titles ? 20 : 0) : size + UI.Space.m * 2 + (titles ? 18 : 0)
        return NSSize(
            width: cellWidth(items, layout: kind, size: size, thumb: thumbW, titles: titles, style: previewStyle),
            height: height)
    }

    override var isFlipped: Bool { true }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { crumb.isEmpty ? "App switcher" : crumb }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    override func accessibilityChildren() -> [Any]? {
        let clip = bodyRect
        let revision = accessibilityRevision
        var back: [SwitchAXItem] = []
        if !searching, !crumb.isEmpty {
            let e = SwitchAXItem()
            e.setAccessibilityRole(.button)
            e.setAccessibilityLabel("Back from " + crumb)
            if let window { e.setAccessibilityFrame(window.convertToScreen(convert(crumbRect, to: nil))) }
            e.setAccessibilityParent(self)
            e.pick = { [weak self] in
                guard let self, self.accessibilityRevision == revision, let back = self.onBack else { return false }
                back()
                return true
            }
            back.append(e)
        }
        let rows = visibleRows(in: clip).compactMap { i -> SwitchAXItem? in
            let rect = frame(i).intersection(clip)
            guard !rect.isEmpty else { return nil }
            let item = items[i]
            let element = SwitchAXItem()
            element.setAccessibilityRole(.button)
            element.setAccessibilityEnabled(!item.unavailable)
            let title = item.title(for: previewStyle, titles: titles)
            let subtitle = item.subtitle(for: previewStyle, titles: titles)
            element.setAccessibilityLabel(subtitle.isEmpty ? title : title + ", " + subtitle)
            if let window { element.setAccessibilityFrame(window.convertToScreen(convert(rect, to: nil))) }
            element.setAccessibilityParent(self)
            element.setAccessibilitySelected(i == selected)
            element.pick = { [weak self] in
                guard let self, self.accessibilityRevision == revision, !item.unavailable, let pick = self.onPick else {
                    return false
                }
                pick(i)
                return true
            }
            return element
        }
        guard let hint, let window else { return back + rows }
        let grant = SwitchAXItem()
        grant.setAccessibilityRole(.button)
        grant.setAccessibilityLabel("Allow Screen Recording")
        grant.setAccessibilityHelp(hint)
        grant.setAccessibilityFrame(window.convertToScreen(convert(permissionRect, to: nil)))
        grant.setAccessibilityParent(self)
        grant.pick = { [weak self] in
            guard let self, self.accessibilityRevision == revision, let fix = self.onFix else { return false }
            fix()
            return true
        }
        return back + rows + [grant]
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func configure(
        layout: String, size: CGFloat, thumb: CGFloat, previewStyle: PreviewStyle, titles: Bool, query: String,
        searching: Bool, hint: String?, max: NSSize
    ) {
        kind = layout
        self.size = size
        thumbW = thumb
        self.previewStyle = previewStyle
        self.titles = titles
        self.query = query
        self.searching = searching
        self.hint = hint
        limit = max
    }

    func gridColumns(
        _ rows: [SwitchItem], layout: String, size: CGFloat, thumb: CGFloat,
        titles: Bool, style: PreviewStyle, width: CGFloat
    ) -> Int {
        let cell = cellWidth(rows, layout: layout, size: size, thumb: thumb, titles: titles, style: style)
        return max(1, min(max(rows.count, 1), Int((width - UI.Space.m * 2) / cell)))
    }

    private func cellWidth(
        _ rows: [SwitchItem], layout: String, size: CGFloat, thumb: CGFloat,
        titles: Bool, style: PreviewStyle
    ) -> CGFloat {
        let base = (layout == "previews" ? thumb : size) + UI.Space.m * 2
        guard layout == "grid", titles else { return base }
        let font = Theme.current.font(UI.Size.caption, .semibold)
        let cap = (size * 2).rounded()
        let inset = UI.Space.s * 2 + 2
        var width = base
        for item in rows {
            let title = item.title(for: style) as NSString
            width = max(width, min(ceil(title.size(withAttributes: [.font: font]).width) + inset, cap))
            if width >= cap { break }
        }
        return width
    }

    func measure() -> NSSize {
        rects = []
        let n = items.count
        var w: CGFloat, body: CGFloat
        if kind == "list" {
            w = min(Theme.current.width, limit.width)
            let rows = max(
                1, min(n, Int((limit.height - head - foot - pad * 2) / rowH), max(Theme.current.maxRows, 12)))
            for i in 0..<n { rects.append(NSRect(x: 0, y: CGFloat(i) * rowH, width: w, height: rowH)) }
            body = CGFloat(rows) * rowH
            columns = 1
        } else {
            let c = cell
            columns = max(1, min(max(n, 1), Int((limit.width - pad * 2) / c.width)))
            let rows = Int(ceil(Double(max(n, 1)) / Double(columns)))
            let vis = max(1, min(rows, Int((limit.height - head - foot - pad * 2) / c.height)))
            w = pad * 2 + CGFloat(columns) * c.width
            for i in 0..<n {
                rects.append(
                    NSRect(
                        x: pad + CGFloat(i % columns) * c.width, y: CGFloat(i / columns) * c.height, width: c.width,
                        height: c.height))
            }
            body = CGFloat(vis) * c.height
        }
        if n == 0 { body = max(44, rowH) }
        if n == 0 { w = min(max(w, 440), limit.width) }
        if searching || hint != nil || !crumb.isEmpty {
            let t = Theme.current
            let path =
                (crumb as NSString).size(withAttributes: [.font: t.font(UI.Size.footnote, .medium)]).width + t.padding
                * 2 + 40
            let cap = min(t.width, limit.width)
            let want = max(w, min(searching ? cap : hint != nil ? max(420, path) : path, cap))
            if kind != "list" { rects = rects.map { $0.offsetBy(dx: ((want - w) / 2).rounded(), dy: 0) } }
            if kind == "list" { rects = rects.map { NSRect(x: 0, y: $0.minY, width: ceil(want), height: $0.height) } }
            w = want
        }
        viewport = body
        offset = min(offset, max(0, (rects.last?.maxY ?? 0) - viewport))
        return NSSize(width: ceil(w), height: ceil(head + foot + pad * 2 + body))
    }

    func select(_ i: Int, reveal: Bool = true) -> Bool {
        let old = selected
        selected = i
        guard rects.indices.contains(i), items.indices.contains(i) else {
            setAccessibilityValue(items.isEmpty ? (searching ? "No matches" : empty) : "")
            needsDisplay = true
            return false
        }
        let title = items[i].title(for: previewStyle, titles: titles)
        let value = "\(title), \(i + 1) of \(items.count)"
        if accessibilityValue() as? String != value {
            setAccessibilityValue(value)
            if window?.isVisible == true { NSAccessibility.post(element: self, notification: .valueChanged) }
        }
        let previousOffset = offset
        let r = rects[i]
        if reveal {
            if r.minY < offset { offset = r.minY } else if r.maxY > offset + viewport { offset = r.maxY - viewport }
            offset = max(0, offset)
        }
        let scrolled = offset != previousOffset
        if scrolled {
            setNeedsDisplay(bodyRect)
        } else if old != i {
            if rects.indices.contains(old) { invalidateCell(old) }
            invalidateCell(i)
        }
        return scrolled
    }

    func previewIDs() -> [CGWindowID] {
        let visible = visibleRows(in: bodyRect).lazy.map { self.items[$0].previewID }
        let focused = items.indices.contains(selected) ? items[selected].previewID : 0
        return Thumbs.visibleIDs(visible, selected: focused)
    }

    func previewArrived(_ ids: Set<CGWindowID>) {
        guard kind == "previews" else { return }
        for i in visibleRows(in: bodyRect)
        where ids.contains(items[i].previewID) || (!items[i].memo.isEmpty && items[i].kind == .tab) {
            invalidateCell(i)
        }
    }

    private func invalidateCell(_ i: Int) {
        let dirty = frame(i).intersection(bodyRect)
        if !dirty.isEmpty { setNeedsDisplay(dirty) }
    }

    func armHover() {
        armed = false
        wheel = 0
        lastMouse = NSEvent.mouseLocation
        window?.makeFirstResponder(self)
    }

    private func frame(_ i: Int) -> NSRect { rects[i].offsetBy(dx: 0, dy: head + pad - offset) }

    private func visibleRows(in rect: NSRect) -> Range<Int> {
        let count = min(items.count, rects.count)
        guard count > 0, !rect.isEmpty else { return 0..<0 }
        let height = rects[0].height
        let origin = head + pad - offset
        let first = max(0, Int(floor((rect.minY - origin) / height)))
        let last = max(first, Int(ceil((rect.maxY - origin) / height)))
        return min(count, first * columns)..<min(count, last * columns)
    }

    private var accentSel: Bool { Theme.current.selection == "accent" }

    private func text(_ s: String, _ r: NSRect, _ font: NSFont, _ color: NSColor, center: Bool = false) {
        UI.text(s, in: r, font: font, color: color, align: center ? .center : .left)
    }

    @discardableResult
    private func badge(_ s: String, at p: NSPoint, right: Bool = false) -> NSRect {
        guard !s.isEmpty else { return NSRect(origin: p, size: .zero) }
        let t = Theme.current, fill = t.color("error")
        return UI.chip(
            s, at: p, height: 18, font: t.font(UI.Size.caption, .semibold), fill: fill, ink: Theme.accentPair(fill).1,
            anchor: right ? .right : .center)
    }

    private func chip(_ it: SwitchItem, at p: NSPoint, right: Bool) {
        guard it.count > 1, it.kind == .app || it.kind == .window else { return }
        let t = Theme.current
        UI.chip(
            "\(it.count)", at: p, height: 16, font: t.font(10, .semibold), fill: t.color("bg").withAlphaComponent(0.9),
            ink: t.dim,
            stroke: t.hair, anchor: right ? .right : .left)
    }

    private func highlight(_ r: NSRect) {
        Theme.current.paintSelection(snap(r), dark: effectiveAppearance.isDark)
    }

    private func ink(_ it: SwitchItem, _ sel: Bool) -> (NSColor, NSColor) {
        let t = Theme.current, (primary, secondary) = UI.ink(t, selected: sel)
        return (it.dim && !(sel && accentSel) ? t.dim : primary, secondary)
    }

    private func drawSearch(_ t: Theme) {
        let m = HeaderMetrics(t)
        var x = m.pad
        if !t.searchIcon.isEmpty, let g = Icons.cached(t.searchIcon, size: m.icon) {
            Icons.draw(
                g, in: NSRect(x: x, y: ((head - m.icon) / 2).rounded(), width: m.icon, height: m.icon),
                tint: g.isTemplate ? t.dim : nil, alpha: 1)
            x += m.icon + m.gap
        }
        let lh = UI.lineHeight(m.query)
        let tr = NSRect(x: x, y: ((head - lh) / 2).rounded(), width: max(0, bounds.width - x - m.pad), height: lh)
        text(query.isEmpty ? "Search Windows and Apps" : query, tr, m.query, query.isEmpty ? t.dim : t.text)
        let w = query.isEmpty ? 0 : ceil((query as NSString).size(withAttributes: [.font: m.query]).width)
        t.accent.setFill()
        snap(NSRect(x: min(tr.maxX - 2, tr.minX + w + 1), y: tr.minY + 2, width: 2, height: lh - 4)).fill()
        UI.hairline(NSRect(x: 0, y: head - px, width: bounds.width, height: 0), in: self)
    }

    private var crumbRect: NSRect {
        let t = Theme.current, h: CGFloat = 24
        let w = ceil((crumb as NSString).size(withAttributes: [.font: t.font(UI.Size.footnote, .medium)]).width) + 40
        return NSRect(
            x: t.padding, y: ((head - h) / 2).rounded(), width: min(w, bounds.width - t.padding * 2), height: h)
    }

    private func drawCrumb(_ t: Theme) {
        let r = crumbRect
        t.color("fill").setFill()
        NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
        if let g = UI.symbol("chevron.left", "Back", size: 10, weight: .semibold) {
            Icons.draw(g, in: NSRect(x: r.minX + 8, y: r.minY, width: 12, height: r.height), tint: t.dim, alpha: 1)
        }
        UI.text(
            crumb, centeredIn: NSRect(x: r.minX + 24, y: r.minY, width: r.width - 35, height: r.height),
            font: t.font(UI.Size.footnote, .medium), color: t.dim)
    }

    override func draw(_ dirty: NSRect) {
        let t = Theme.current
        if dirty.minY <= head {
            if searching { drawSearch(t) } else if !crumb.isEmpty { drawCrumb(t) }
        }
        let clip = bodyRect.intersection(dirty)
        if !clip.isEmpty {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: clip).addClip()
            if items.isEmpty {
                UI.text(
                    searching ? "No Matches" : empty,
                    centeredIn: NSRect(x: pad, y: head + pad, width: bounds.width - pad * 2, height: viewport),
                    font: t.font(UI.Size.body, .medium), color: t.dim, align: .center)
            }
            for i in visibleRows(in: clip) {
                let r = frame(i)
                guard r.intersects(clip), needsToDraw(r) else { continue }
                switch kind {
                case "list": drawRow(i, r)
                case "previews": drawPreview(i, r)
                default: drawCell(i, r)
                }
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        if let hint, dirty.maxY >= bounds.height - foot {
            let f = NSRect(x: t.padding, y: bounds.height - foot, width: bounds.width - t.padding * 2, height: foot)
            UI.hairline(NSRect(x: 0, y: f.minY, width: bounds.width, height: 0), in: self)
            UI.text(
                hint, centeredIn: NSRect(x: f.minX, y: f.minY, width: f.width - 80, height: foot),
                font: t.font(UI.Size.footnote), color: t.dim)
            UI.text("Allow…", centeredIn: f, font: t.font(UI.Size.footnote, .semibold), color: t.accent, align: .right)
        }
    }

    private func drawIcon(_ it: SwitchItem, _ r: NSRect) {
        let r = snap(r)
        if let img = icon?(it, r.width) {
            img.draw(
                in: r, from: .zero, operation: .sourceOver, fraction: it.dim ? 0.5 : 1, respectFlipped: true,
                hints: [.interpolation: NSImageInterpolation.high.rawValue])
        } else if let g = UI.symbol("app.dashed", nil, size: (r.width * 0.7).rounded(), weight: .light) {
            Icons.draw(g, in: r, tint: Theme.current.dim, alpha: it.dim ? 0.5 : 1)
        }
    }

    private func drawCell(_ i: Int, _ r: NSRect) {
        let it = items[i], t = Theme.current
        let sel = i == selected
        if sel { highlight(r.insetBy(dx: UI.Space.xs, dy: UI.Space.xs)) }
        let ir = snap(NSRect(x: r.midX - size / 2, y: r.minY + UI.Space.m, width: size, height: size))
        drawIcon(it, ir)
        if it.kind == .window || it.kind == .tab,
            let g = UI.symbol(
                it.kind == .tab ? "square.on.square" : "macwindow", nil, size: (max(16, size * 0.26) * 0.55).rounded(),
                weight: .semibold)
        {
            let s = max(16, (size * 0.26).rounded())
            let br = NSRect(x: ir.maxX - s + 2, y: ir.maxY - s + 2, width: s, height: s)
            t.color("bg").withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: br, xRadius: (s * 0.28).rounded(), yRadius: (s * 0.28).rounded()).fill()
            Icons.draw(g, in: br, tint: t.dim, alpha: 1)
        }
        chip(it, at: NSPoint(x: it.kind == .app ? ir.maxX + 2 : ir.minX - 2, y: ir.maxY - 14), right: it.kind == .app)
        badge(it.badge, at: NSPoint(x: ir.maxX - 4, y: ir.minY - 4))
        if it.pinned { pinDot(NSPoint(x: ir.minX + 4, y: ir.minY + 2), selected: sel) }
        if titles {
            text(
                it.title(for: previewStyle, titles: titles),
                NSRect(x: r.minX + UI.Space.s, y: ir.maxY + 6, width: r.width - UI.Space.s * 2, height: 16),
                t.font(UI.Size.caption, sel ? .semibold : .medium), ink(it, sel).0, center: true)
        }
    }

    private func pinDot(_ p: NSPoint, selected: Bool) {
        let t = Theme.current
        (selected && accentSel ? t.onAccent : t.accent).setFill()
        NSBezierPath(ovalIn: snap(NSRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6))).fill()
    }

    private func drawPreview(_ i: Int, _ r: NSRect) {
        let it = items[i], t = Theme.current
        let sel = i == selected
        if sel { highlight(r.insetBy(dx: UI.Space.xs, dy: UI.Space.xs)) }
        let box = snap(NSRect(x: r.minX + UI.Space.m, y: r.minY + UI.Space.m, width: thumbW, height: thumbH))
        let img = previewStyle == .glass ? nil : thumb?(it, previewStyle)
        let glass = img == nil || previewStyle == .blurred
        let tile = NSBezierPath(
            roundedRect: box.insetBy(dx: px / 2, dy: px / 2), xRadius: UI.Radius.tile, yRadius: UI.Radius.tile)
        if glass {
            t.color("surface").setFill()
            tile.fill()
        }
        if let img {
            let iw = img.size.width, ih = img.size.height
            let s = min(box.width / iw, box.height / ih)
            let tr = snap(NSRect(x: box.midX - iw * s / 2, y: box.midY - ih * s / 2, width: iw * s, height: ih * s))
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: tr, xRadius: UI.Radius.control, yRadius: UI.Radius.control).addClip()
            img.draw(
                in: tr, from: .zero, operation: .sourceOver,
                fraction: glass ? (it.dim ? 0.25 : 0.5) : (it.dim ? 0.55 : 1),
                respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            NSGraphicsContext.restoreGraphicsState()
            if !glass {
                let s: CGFloat = 32
                drawIcon(it, NSRect(x: tr.minX + 6, y: tr.maxY - s - 6, width: s, height: s))
            }
        }
        if glass {
            t.line.setStroke()
            tile.lineWidth = px
            tile.stroke()
            let s = min((box.height * 0.6).rounded(), size)
            drawIcon(it, NSRect(x: box.midX - s / 2, y: box.midY - s / 2, width: s, height: s))
        }
        chip(it, at: NSPoint(x: box.maxX - 6, y: box.maxY - 22), right: true)
        badge(it.badge, at: NSPoint(x: box.maxX - 2, y: box.minY - 4), right: true)
        if it.pinned { pinDot(NSPoint(x: box.minX + 6, y: box.minY + 6), selected: sel) }
        if titles {
            text(
                it.title(for: previewStyle, titles: titles),
                NSRect(x: box.minX, y: box.maxY + UI.Space.xs, width: thumbW, height: 16),
                t.font(UI.Size.footnote, sel ? .semibold : .medium), ink(it, sel).0, center: true)
        }
    }

    private func drawRow(_ i: Int, _ r: NSRect) {
        let it = items[i], t = Theme.current, m = RowMetrics(t)
        let sel = i == selected
        if sel { highlight(LauncherLayout.selectionFrame(in: r, width: r.width)) }
        let (fg, secondary) = ink(it, sel)
        let icon = t.iconSize
        let x = r.minX + m.pad + CGFloat(it.depth) * (icon + m.gap)
        let s = it.depth > 0 ? (icon * 0.8).rounded() : icon
        drawIcon(it, NSRect(x: x, y: r.midY - s / 2, width: s, height: s))
        if it.pinned { pinDot(NSPoint(x: x - 7, y: r.midY), selected: sel) }
        var right = r.maxX - m.pad
        if !it.badge.isEmpty {
            right = badge(it.badge, at: NSPoint(x: right, y: (r.midY - 9).rounded()), right: true).minX - m.gap
        }
        if i < 9 && !searching {
            let n = "\(i + 1)", w = ceil((n as NSString).size(withAttributes: [.font: m.hint]).width)
            UI.text(
                n, centeredIn: NSRect(x: right - w, y: r.minY, width: w, height: r.height), font: m.hint,
                color: secondary)
            right -= w + m.gap
        }
        let tx = x + s + m.gap
        let line = NSMutableAttributedString(
            string: it.title(for: previewStyle, titles: titles), attributes: [.font: m.title, .foregroundColor: fg])
        let sub = it.subtitle(for: previewStyle, titles: titles)
        if !sub.isEmpty {
            line.append(
                NSAttributedString(string: "  " + sub, attributes: [.font: m.subtitle, .foregroundColor: secondary]))
        }
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        line.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: line.length))
        let th = ceil(line.size().height)
        line.draw(
            with: NSRect(x: tx, y: (r.midY - th / 2).rounded(), width: max(0, right - tx), height: th),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private func hit(_ e: NSEvent) -> Int? {
        let p = convert(e.locationInWindow, from: nil)
        guard p.y >= head, p.y <= bounds.height - foot else { return nil }
        let point = NSRect(x: p.x, y: p.y, width: px, height: px)
        return visibleRows(in: point).first { frame($0).contains(p) }
    }

    override func mouseMoved(with e: NSEvent) {
        let m = NSEvent.mouseLocation
        if !armed {
            if hypot(m.x - lastMouse.x, m.y - lastMouse.y) < 3 { return }
            armed = true
        }
        if let i = hit(e), i != selected {
            _ = select(i, reveal: false)
            onHover?(i)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let i = hit(event) else { return nil }
        return onMenu?(i)
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if hint != nil, permissionRect.contains(p) {
            onFix?()
            return
        }
        if !searching, !crumb.isEmpty, crumbRect.contains(p) {
            onBack?()
            return
        }
        if let i = hit(e), !items[i].unavailable { onPick?(i) }
    }

    private var wheel: CGFloat = 0

    override func scrollWheel(with e: NSEvent) {
        guard e.momentumPhase.isEmpty else { return }
        if e.phase == .began { wheel = 0 }
        let delta = abs(e.scrollingDeltaY) >= abs(e.scrollingDeltaX) ? e.scrollingDeltaY : e.scrollingDeltaX
        if delta * wheel < 0 { wheel = 0 }
        wheel += delta
        let unit: CGFloat = e.hasPreciseScrollingDeltas ? 24 : 1
        let steps = Int(wheel / unit)
        if steps != 0 {
            wheel.formTruncatingRemainder(dividingBy: unit)
            onScroll?(-steps)
        }
    }

    override func keyDown(with e: NSEvent) { onKey?(e) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
}
