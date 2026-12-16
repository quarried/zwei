import AppKit

struct BlockInfo: Equatable {
    let title: String, group: String, icon: String, help: String, io: String

    init(_ k: Kind, title: String? = nil, icon: String? = nil, group: String? = nil, ports: [String]? = nil) {
        self.title = title ?? k.title
        self.icon = icon ?? k.icon
        self.group = group ?? k.group
        help = k.help.isEmpty ? k.summary : k.help
        let outs = (ports ?? k.ports(FNode(id: "", kind: k.kind, args: [], comment: "", pos: .zero))).map(k.label)
        if k.passive {
            io = "No inputs or outputs"
        } else {
            let input = k.trigger ? "Input: none" : "Input: the previous block’s value"
            io =
                input + " · " + (outs.count == 1 ? "Output: " : "Outputs: ")
                + (outs.isEmpty ? "none" : outs.joined(separator: ", "))
        }
    }
}

final class BlockTip {
    static let shared = BlockTip()

    private let panel: NSPanel
    private let card = TipCard()
    private var work: DispatchWorkItem?
    private var shown: BlockInfo?

    private init() {
        panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = true
        panel.contentView = card
    }

    private static var delay: TimeInterval {
        let ms = UserDefaults.standard.double(forKey: "NSInitialToolTipDelay")
        return ms > 0 ? ms / 1000 : 0.75
    }

    func show(_ info: BlockInfo, beside rect: NSRect, from view: NSView) {
        if info == shown, panel.isVisible, panel.parent === view.window { return reposition(rect) }
        work?.cancel()
        let w = DispatchWorkItem { [weak self, weak view] in
            guard let self, let view, let window = view.window else { return }
            self.shown = info
            self.card.appearance = view.effectiveAppearance
            self.card.info = info
            self.panel.setContentSize(self.card.fit())
            self.reposition(rect)
            if self.panel.parent !== window {
                self.panel.parent?.removeChildWindow(self.panel)
                window.addChildWindow(self.panel, ordered: .above)
            }
            self.panel.orderFront(nil)
        }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (panel.isVisible ? 0 : Self.delay), execute: w)
    }

    func hide() {
        work?.cancel()
        work = nil
        shown = nil
        guard panel.isVisible else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    private func reposition(_ r: NSRect) {
        let size = panel.frame.size
        let screen =
            NSScreen.screens.first { $0.frame.intersects(r) }?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        var x = r.maxX + UI.Space.s
        if x + size.width > screen.maxX { x = r.minX - UI.Space.s - size.width }
        x = max(screen.minX, min(screen.maxX - size.width, x))
        let y = min(max(r.maxY - size.height, screen.minY), screen.maxY - size.height)
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
    }
}

private final class TipCard: DrawnView {
    var info: BlockInfo? {
        didSet {
            needsDisplay = true
            guard let spec = info?.icon, spec != oldValue?.icon else { return }
            art = nil
            Icons.resolve(spec, size: 20, fallback: "questionmark") { [weak self] img in
                guard self?.info?.icon == spec else { return }
                self?.art = img
                self?.needsDisplay = true
            }
            needsDisplay = true
        }
    }
    private var art: NSImage?
    private static let width: CGFloat = 300, pad = UI.Space.m, tile: CGFloat = 36

    override var isFlipped: Bool { true }

    private var fonts: (title: NSFont, sub: NSFont, body: NSFont) {
        let t = Theme.current
        return (t.font(UI.Size.body, .semibold), t.font(UI.Size.caption), t.font(UI.Size.footnote))
    }

    private func height(_ s: String, _ f: NSFont, _ w: CGFloat) -> CGFloat {
        ceil(
            NSAttributedString(string: s, attributes: [.font: f]).boundingRect(
                with: NSSize(width: w, height: 10_000),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            ).height)
    }

    func fit() -> NSSize {
        guard let info else { return .zero }
        let w = Self.width - Self.pad * 2, f = fonts
        var h = Self.pad + Self.tile + UI.Space.s
        if !info.help.isEmpty { h += height(info.help, f.body, w) + UI.Space.s }
        h += height(info.io, f.sub, w) + Self.pad
        return NSSize(width: Self.width, height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let info else { return }
        let t = Theme.current, f = fonts, pad = Self.pad, w = bounds.width - pad * 2
        let card = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: UI.Radius.card, yRadius: UI.Radius.card)
        t.color("bg").setFill()
        card.fill()
        t.color("surface").setFill()
        card.fill()
        t.line.setStroke()
        card.lineWidth = 1
        card.stroke()
        let tile = NSRect(x: pad, y: pad, width: Self.tile, height: Self.tile)
        t.color("fill").setFill()
        NSBezierPath(roundedRect: tile, xRadius: UI.Radius.control, yRadius: UI.Radius.control).fill()
        if let art { Icons.draw(art, in: tile.insetBy(dx: 8, dy: 8), tint: art.isTemplate ? t.text : nil, alpha: 1) }
        let x = tile.maxX + UI.Space.s + UI.Space.xxs, tw = bounds.width - x - pad
        let th = UI.lineHeight(f.title), sh = UI.lineHeight(f.sub)
        let top = tile.minY + ((Self.tile - th - sh) / 2).rounded()
        UI.text(info.title, in: NSRect(x: x, y: top, width: tw, height: th), font: f.title, color: t.text)
        UI.text(info.group, in: NSRect(x: x, y: top + th, width: tw, height: sh), font: f.sub, color: t.dim)
        var y = tile.maxY + UI.Space.s
        func wrap(_ s: String, _ font: NSFont, _ c: NSColor) {
            let h = height(s, font, w)
            NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: c])
                .draw(
                    with: NSRect(x: pad, y: y, width: w, height: h),
                    options: [.usesLineFragmentOrigin, .usesFontLeading])
            y += h + UI.Space.s
        }
        if !info.help.isEmpty { wrap(info.help, f.body, t.text) }
        wrap(info.io, f.sub, t.dim)
    }
}

final class CodeCard: DrawnView {
    static let width: CGFloat = 260
    static let lines = 6
    private var rows: [Substring] = []
    var code = "" {
        didSet {
            rows = code.split(separator: "\n", maxSplits: Self.lines, omittingEmptySubsequences: false)
            needsDisplay = true
        }
    }
    var onOpen: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Lua code")
        toolTip = "Open in Lua"
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onOpen?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func accessibilityPerformPress() -> Bool {
        onOpen?()
        return onOpen != nil
    }

    static func mono() -> NSFont { UI.textStyle("mono", size: UI.Size.caption).font }

    var height: CGFloat {
        let n = min(Self.lines, max(1, rows.count))
        return UI.Space.s * 2 + UI.lineHeight(Theme.current.font(UI.Size.caption, .semibold)) + UI.Space.xs + CGFloat(n)
            * UI.lineHeight(Self.mono())
    }

    override func draw(_ dirtyRect: NSRect) {
        let t = Theme.current
        let card = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: UI.Radius.card, yRadius: UI.Radius.card)
        t.color("bg").setFill()
        card.fill()
        t.color("panel").setFill()
        card.fill()
        t.line.setStroke()
        card.lineWidth = 1
        let dash: [CGFloat] = [4, 3]
        card.setLineDash(dash, count: 2, phase: 0)
        card.stroke()
        let pad = UI.Space.m, w = bounds.width - pad * 2
        let head = t.font(UI.Size.caption, .semibold), hh = UI.lineHeight(head)
        UI.text("Lua", in: NSRect(x: pad, y: UI.Space.s, width: w, height: hh), font: head, color: t.dim)
        let mono = Self.mono(), lh = UI.lineHeight(mono)
        for (i, row) in rows.prefix(Self.lines).enumerated() {
            let more = i == Self.lines - 1 && rows.count > Self.lines
            UI.text(
                more ? "…" : String(row),
                in: NSRect(x: pad, y: UI.Space.s + hh + UI.Space.xs + CGFloat(i) * lh, width: w, height: lh),
                font: mono, color: t.text)
        }
    }
}
