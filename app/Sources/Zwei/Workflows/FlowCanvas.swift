import AppKit

extension NSPasteboard.PasteboardType {
    static let flowKind = NSPasteboard.PasteboardType("net.computatorium.zwei.flow-kind")
}

final class StageArea: NSView {
    weak var canvas: FlowCanvas?
    let model = StageModel()
    lazy var host = StageHost(model: model)
    let banner = Banner()
    let map = MiniMap()
    let title: NSTextField = {
        let t = NSTextField(labelWithString: "")
        t.lineBreakMode = .byTruncatingMiddle
        t.maximumNumberOfLines = 1
        t.setAccessibilityRole(.staticText)
        return t
    }()

    func setEmpty(_ s: StageModel.State) {
        if model.state != s { model.state = s }
        let none = s == .noFlows || s == .noSelection
        host.isHidden = s == .none
        canvas?.isHidden = none
        map.update()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        host.frame = bounds
        canvas?.frame = bounds
        let pad: CGFloat = 12
        if banner.superview == nil { addSubview(banner) }
        banner.place(in: bounds)
        if map.superview == nil {
            map.canvas = canvas
            addSubview(map, positioned: .above, relativeTo: canvas)
        }
        let m = NSRect(
            x: bounds.width - MiniMap.size.width - pad, y: pad, width: MiniMap.size.width, height: MiniMap.size.height)
        map.frame = m
        map.update()
        if title.superview == nil { addSubview(title, positioned: .above, relativeTo: canvas) }
        let t = Theme.of(window)
        title.font = t.font(UI.Size.body, .semibold)
        title.textColor = t.text
        title.isHidden = canvas?.isHidden ?? true
        let fit = title.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 10_000, height: 100)) ?? .zero
        let h = ceil(fit.height)
        let w = max(0, min(ceil(fit.width), bounds.width - UI.Space.l * 2))
        title.frame = NSRect(
            x: UI.Space.l, y: (bounds.height - safeAreaInsets.top - UI.Space.s - h).rounded(), width: w, height: h)
    }
}

enum Selection: Equatable {
    case none
    case node(String)
    case wire(Int)
}

enum Hover: Equatable {
    case none
    case out(String, String)
    case input(String)
    case node(String)
    case wire(Int)
}

enum FlowPrefs {
    nonisolated(unsafe) static var grid: CGFloat = 20
    nonisolated(unsafe) static var snap = true
    nonisolated(unsafe) static var wires = "curved"
    nonisolated(unsafe) static var zoom: CGFloat = 1
    nonisolated(unsafe) static var fit = true

    static func reload() {
        zoom = CGFloat(max(0.3, min(2.2, (Core.option("flows.zoom") as? NSNumber)?.doubleValue ?? 1)))
        fit = (Core.option("flows.fit") as? NSNumber)?.boolValue ?? true
        grid = CGFloat(max(4, (Core.option("flows.grid") as? NSNumber)?.doubleValue ?? 20))
        snap = (Core.option("flows.snap") as? NSNumber)?.boolValue ?? true
        wires = Core.option("flows.wires") as? String ?? "curved"
    }
}

final class FlowCanvas: DrawnView {
    weak var editor: FlowEditor?
    var selected: Selection = .none { didSet { if selected != oldValue { refresh() } } }
    var group: [String] = [] { didSet { if group != oldValue { refresh() } } }
    var selection: [String] {
        var out = group
        if case let .node(id) = selected, !out.contains(id) { out.append(id) }
        return out
    }
    var hover: Hover = .none { didSet { if hover != oldValue { refresh() } } }
    var pan = CGPoint(x: 0, y: 0)
    var zoom: CGFloat = 1
    private var nodes: [String: NodeView] = [:]
    private var blocks: [String: FNode] = [:]
    private var outputs: [String: [String]] = [:]
    private var incoming: Set<String> = []
    private var outgoing: [String: Set<String>] = [:]
    private var movedPositions: [String: CGPoint] = [:]
    private var cards: [CodeCard] = []
    private let ports = PortLayer()
    private var drag: Drag?
    private var link: CADisplayLink?
    private var springs: [String: (h: CGFloat, v: CGFloat)] = [:]
    private var pulses: [Int: CFTimeInterval] = [:]
    private var tracking: NSTrackingArea?
    private var wirePreview: (index: Int, original: FWire, wire: FWire)?
    private var menuKinds: [[Int]: Entry] = [:]
    private var menuPick: ((Entry) -> Void)?
    private struct Geo {
        var ports: [(CGPoint, Hover)] = []
        var wires: [(index: Int, path: CGPath, bounds: CGRect)] = []
        var strokes: [Int: CGPath] = [:]
    }
    private var geo: Geo?

    enum Drag {
        case node(String, CGPoint, [String: CGPoint], Bool)
        case marquee(CGPoint, CGPoint, [String])
        case connect(String, String, CGPoint?)
        case point(Int, Bool, CGPoint)
        case tension(CGFloat)
        case pan(CGPoint)
    }

    static let size = CGSize(width: 200, height: 56)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        ports.canvas = self
        addSubview(ports)
        registerForDraggedTypes([.flowKind])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Workflow canvas")
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var graph: Graph { editor?.graph ?? Graph() }

    var selectedWire: FWire? {
        if case let .wire(i) = selected { return graph.wires[safe: i] }
        return nil
    }

    func wireSelection(_ wire: FWire) -> Selection {
        graph.wires.firstIndex(where: { Self.key($0) == Self.key(wire) }).map(Selection.wire) ?? .none
    }

    func toView(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * zoom + pan.x, y: p.y * zoom + pan.y) }
    func toWorld(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - pan.x) / zoom, y: (p.y - pan.y) / zoom) }

    fileprivate func refresh() {
        needsDisplay = true
        ports.needsDisplay = true
        let sel = Set(selection)
        for (id, v) in nodes {
            guard v.body.selected != sel.contains(id) || v.body.hovered != (hover == .node(id)) else { continue }
            v.body.selected = sel.contains(id)
            v.body.hovered = hover == .node(id)
            v.body.needsDisplay = true
        }
    }

    func refreshGeometry() {
        geo = nil
        springs.removeAll()
        refresh()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        for view in nodes.values { view.body.needsDisplay = true }
        refresh()
    }

    override func layout() {
        super.layout()
        ports.frame = bounds
        place()
    }

    func reload() {
        cancelWireDrag()
        cancelNodeDrag()
        editor?.toolbox.cancelQuickAdd()
        pulses.removeAll(keepingCapacity: true)
        let g = graph
        blocks = Dictionary(g.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        outputs = blocks.mapValues { editor?.ports($0) ?? ["out"] }
        incoming = Set(g.wires.map(\.to))
        outgoing = [:]
        for wire in g.wires {
            outgoing[wire.from, default: []].insert(wire.port)
            if wire.port == "err", outputs[wire.from]?.contains("err") == false { outputs[wire.from]?.append("err") }
        }
        for id in nodes.keys where blocks[id] == nil { nodes.removeValue(forKey: id)?.removeFromSuperview() }
        let selectedIDs = Set(selection)
        for n in g.nodes {
            let id = n.id
            let v =
                nodes[n.id]
                ?? {
                    let v = NodeView()
                    v.press = { [weak self] in
                        guard let self, let node = self.blocks[id] else { return }
                        self.window?.makeFirstResponder(self)
                        self.editor?.select(.node(node.id))
                        self.reveal(node)
                    }
                    addSubview(v, positioned: .below, relativeTo: ports)
                    nodes[n.id] = v
                    return v
                }()
            v.body.node = n
            v.body.kind = editor?.kinds[n.kind]
            v.body.selected = selectedIDs.contains(n.id)
            v.alphaValue = 1
            v.body.needsDisplay = true
            v.setAccessibilityLabel((editor?.kinds[n.kind]?.title ?? n.kind) + ", " + n.id)
        }
        let code = g.code.map { $0.str("code").trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        while cards.count > code.count { cards.removeLast().removeFromSuperview() }
        while cards.count < code.count {
            let c = CodeCard()
            addSubview(c, positioned: .below, relativeTo: ports)
            cards.append(c)
        }
        var occurrences: [String: Int] = [:]
        for (c, raw) in zip(cards, code) {
            c.code = raw
            let occurrence = occurrences[raw, default: 0]
            occurrences[raw] = occurrence + 1
            c.onOpen = { [weak self] in self?.editor?.showCode(raw, occurrence: occurrence) }
        }
        place()
        let live = Set(g.wires.map(Self.key))
        springs = springs.filter { live.contains($0.key) }
        animate()
        refresh()
        editor?.placeholder()
    }

    func position(_ node: FNode) -> CGPoint { movedPositions[node.id] ?? node.pos }

    private func place() {
        geo = nil
        for n in graph.nodes {
            guard let v = nodes[n.id] else { continue }
            let o = toView(position(n))
            let s = window?.backingScaleFactor ?? 2
            func px(_ v: CGFloat) -> CGFloat { (v * s).rounded() / s }
            v.frame = NSRect(
                x: px(o.x), y: px(o.y), width: px(Self.size.width * zoom), height: px(Self.size.height * zoom))
            v.bounds = NSRect(origin: .zero, size: Self.size)
        }
        let s = UI.scale(self)
        for (c, r) in zip(cards, cardRects()) {
            let o = toView(r.origin)
            c.frame = UI.snap(NSRect(x: o.x, y: o.y, width: r.width * zoom, height: r.height * zoom), s)
            c.bounds = NSRect(origin: .zero, size: r.size)
        }
        (superview as? StageArea)?.map.update()
    }

    private func cardRects() -> [CGRect] {
        let ns = graph.nodes
        var x = ns.lazy.map { self.position($0).x }.min() ?? 80
        let y = (ns.lazy.map { self.position($0).y }.max() ?? 0) + Self.size.height + FlowPrefs.grid * 3
        return cards.map { c in
            defer { x += CodeCard.width + FlowPrefs.grid }
            return CGRect(x: x, y: y, width: CodeCard.width, height: c.height)
        }
    }

    private var tween: (pan: CGPoint, zoom: CGFloat, to: CGPoint, toZoom: CGFloat, t0: CFTimeInterval)?

    func go(pan p: CGPoint, zoom z: CGFloat, animated: Bool) {
        guard animated, Motion.on, !Theme.current.reduceMotion, window?.isVisible == true, !isHiddenOrHasHiddenAncestor
        else {
            tween = nil
            pan = p
            zoom = z
            place()
            refresh()
            return
        }
        tween = (pan, zoom, p, z, CACurrentMediaTime())
        animate()
    }

    func center(on w: CGPoint, animated: Bool = false) {
        go(pan: CGPoint(x: bounds.midX - w.x * zoom, y: bounds.midY - w.y * zoom), zoom: zoom, animated: animated)
    }

    func fit(animated: Bool, automatic: Bool = false) {
        var box = graph.nodes.reduce(CGRect.null) { $0.union(CGRect(origin: position($1), size: Self.size)) }
        for rect in cardRects() { box = box.union(rect) }
        for (_, path, _) in geometry().wires {
            let r = path.boundingBoxOfPath
            if !r.isNull {
                box = box.union(
                    CGRect(origin: toWorld(r.origin), size: CGSize(width: r.width / zoom, height: r.height / zoom)))
            }
        }
        guard !box.isNull, bounds.width > 0, bounds.height > 0 else {
            go(pan: CGPoint(x: 260, y: 80), zoom: FlowPrefs.zoom, animated: false)
            return
        }
        let avail = bounds.insetBy(dx: min(140, bounds.width / 5), dy: min(100, bounds.height / 5))
        let z =
            automatic && !FlowPrefs.fit
            ? FlowPrefs.zoom
            : max(0.04, min(1.15 * FlowPrefs.zoom, min(avail.width / box.width, avail.height / box.height)))
        go(pan: CGPoint(x: bounds.midX - box.midX * z, y: bounds.midY - box.midY * z), zoom: z, animated: animated)
    }

    func outPort(_ id: String, _ port: String) -> CGPoint? {
        guard let n = blocks[id], let ports = outputs[id] else { return nil }
        let p = position(n)
        let i = CGFloat(ports.firstIndex(of: port) ?? 0)
        return CGPoint(x: p.x + Self.size.width, y: p.y + Self.size.height * (i + 1) / CGFloat(ports.count + 1))
    }

    func inPort(_ id: String) -> CGPoint? {
        guard let n = blocks[id] else { return nil }
        let p = position(n)
        return CGPoint(x: p.x, y: p.y + Self.size.height / 2)
    }

    fileprivate func outputNames(_ id: String) -> [String] { outputs[id] ?? [] }
    fileprivate func connected(_ id: String, port: String? = nil) -> Bool {
        if let port { return outgoing[id]?.contains(port) == true }
        return incoming.contains(id)
    }

    private func reach(_ a: CGPoint, _ b: CGPoint, _ tension: CGFloat) -> CGFloat {
        min(max(abs(b.x - a.x) * 0.5, 50), 260) * tension
    }

    static func key(_ w: FWire) -> String { "\(w.from).\(w.port)>\(w.to)" }

    func wirePath(_ i: Int) -> CGPath? {
        let wires = graph.wires
        guard wires.indices.contains(i) else { return nil }
        if case .connect(_, _, .some) = drag, wirePreview?.index == i { return nil }
        let w = displayedWire(i, wires[i])
        guard let a = outPort(w.from, w.port), let b = inPort(w.to) else { return nil }
        let h = springMotion ? (springs[Self.key(w)]?.h ?? reach(a, b, w.tension)) : reach(a, b, w.tension)
        return Self.curve(
            toView(a), toView(b), w.points.map(toView), h * zoom, w.tension, block: Self.size.height * zoom)
    }

    private func displayedWire(_ i: Int, _ wire: FWire) -> FWire {
        if let preview = wirePreview, preview.index == i, preview.original == wire { return preview.wire }
        return wire
    }

    static func curve(
        _ a: CGPoint, _ b: CGPoint, _ mid: [CGPoint], _ h: CGFloat, _ tension: CGFloat, block: CGFloat = 0
    ) -> CGPath {
        let style = FlowPrefs.wires
        let p = CGMutablePath()
        let pts = [a] + mid + [b]
        p.move(to: a)
        if style == "straight" {
            for q in pts.dropFirst() { p.addLine(to: q) }
            return p
        }
        if mid.isEmpty, b.x < a.x { return back(p, a, b, style == "angled" ? 0 : h, block) }
        if style == "angled", mid.isEmpty {
            let x = (a.x + b.x) / 2
            p.addLine(to: CGPoint(x: x, y: a.y))
            p.addLine(to: CGPoint(x: x, y: b.y))
            p.addLine(to: b)
            return p
        }
        var t: [CGPoint] = []
        for i in pts.indices {
            if i == 0 || i == pts.count - 1 {
                t.append(CGPoint(x: h * 3, y: 0))
            } else {
                t.append(
                    CGPoint(
                        x: (pts[i + 1].x - pts[i - 1].x) * 0.5 * tension,
                        y: (pts[i + 1].y - pts[i - 1].y) * 0.5 * tension))
            }
        }
        for i in 0..<pts.count - 1 {
            let c1 = CGPoint(x: pts[i].x + t[i].x / 3, y: pts[i].y + t[i].y / 3)
            let c2 = CGPoint(x: pts[i + 1].x - t[i + 1].x / 3, y: pts[i + 1].y - t[i + 1].y / 3)
            p.addCurve(to: pts[i + 1], control1: c1, control2: c2)
        }
        return p
    }

    private static func back(_ p: CGMutablePath, _ a: CGPoint, _ b: CGPoint, _ h: CGFloat, _ block: CGFloat) -> CGPath {
        let gap = max(block, 24)
        let y = abs(b.y - a.y) > gap ? (a.y + b.y) / 2 : max(a.y, b.y) + gap
        let x1 = a.x + max(h * 0.3, 12), x2 = b.x - max(h * 0.3, 12)
        let r = max(0, min(h * 0.3, abs(y - a.y) / 2, abs(b.y - y) / 2))
        let corners = [CGPoint(x: x1, y: a.y), CGPoint(x: x1, y: y), CGPoint(x: x2, y: y), CGPoint(x: x2, y: b.y), b]
        for i in 0..<corners.count - 1 {
            if r > 0 {
                p.addArc(tangent1End: corners[i], tangent2End: corners[i + 1], radius: r)
            } else {
                p.addLine(to: corners[i])
            }
        }
        p.addLine(to: b)
        return p
    }

    private func geometry() -> Geo {
        if let geo { return geo }
        let g = graph
        var out = Geo()
        for n in g.nodes.reversed() {
            let kind = editor?.kinds[n.kind]
            for port in outputNames(n.id) {
                if let q = outPort(n.id, port) { out.ports.append((toView(q), .out(n.id, port))) }
            }
            if kind?.trigger != true, kind?.passive != true, let q = inPort(n.id) {
                out.ports.append((toView(q), .input(n.id)))
            }
        }
        out.wires = g.wires.indices.compactMap { i in wirePath(i).map { (i, $0, $0.boundingBoxOfPath) } }
        geo = out
        return out
    }

    private func hit(_ p: CGPoint) -> Hover {
        let g = geometry()
        let radius = max(5, min(12, 10 * zoom))
        let nearby = g.ports.lazy.map { (hypot($0.0.x - p.x, $0.0.y - p.y), $0.1) }.filter { $0.0 < radius }
        if let h = nearby.min(by: { $0.0 < $1.0 })?.1 { return h }
        let w = toWorld(p)
        if let n = graph.nodes.last(where: { NSRect(origin: position($0), size: Self.size).contains(w) }) {
            return .node(n.id)
        }
        for (i, path, bounds) in g.wires.reversed() where bounds.insetBy(dx: -10, dy: -10).contains(p) {
            let stroke =
                g.strokes[i] ?? path.copy(strokingWithWidth: 14, lineCap: .round, lineJoin: .round, miterLimit: 1)
            geo?.strokes[i] = stroke
            if stroke.contains(p) { return .wire(i) }
        }
        return .none
    }

    private func waypoint(at p: CGPoint) -> (Int, Int)? {
        guard case let .wire(i) = selected, i < graph.wires.count else { return nil }
        for (k, q) in graph.wires[i].points.enumerated() {
            let v = toView(q)
            if hypot(v.x - p.x, v.y - p.y) < 10 { return (i, k) }
        }
        return nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        var step = FlowPrefs.grid * zoom
        while step < 14 { step *= 2 }
        let tile = Self.tile(
            step: (step * 2).rounded() / 2, dark: effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        ctx.saveGState()
        NSGraphicsContext.current?.patternPhase = NSPoint(
            x: pan.x.truncatingRemainder(dividingBy: step),
            y: bounds.height - pan.y.truncatingRemainder(dividingBy: step))
        NSColor(patternImage: tile).setFill()
        dirtyRect.fill()
        ctx.restoreGState()
        let accent = NSColor.controlAccentColor
        let g = graph
        for (i, path, bounds) in geometry().wires
        where bounds.insetBy(dx: -10, dy: -10).intersects(dirtyRect) || selected == .wire(i) {
            let sel = selected == .wire(i), hov = hover == .wire(i)
            let alt = g.wires[i].port == "no" || g.wires[i].port == "err"
            ctx.addPath(path)
            ctx.setLineCap(.round)
            ctx.setLineWidth((sel ? 3.4 : hov ? 3 : 2.2) * max(0.7, min(zoom, 1.3)))
            let base: NSColor = alt ? .systemOrange : .secondaryLabelColor
            ctx.setStrokeColor((sel ? accent : base.withAlphaComponent(hov ? 0.95 : 0.55)).cgColor)
            ctx.strokePath()
            if let start = pulses[i] {
                let t = min(1, CGFloat((CACurrentMediaTime() - start) / 0.6))
                let pt = Self.point(on: path, at: t)
                ctx.setFillColor(accent.withAlphaComponent(1 - t * 0.5).cgColor)
                ctx.fillEllipse(in: CGRect(x: pt.x - 5, y: pt.y - 5, width: 10, height: 10))
            }
            if sel {
                for q in displayedWire(i, g.wires[i]).points.map(toView) {
                    let r = CGRect(x: q.x - 5.5, y: q.y - 5.5, width: 11, height: 11)
                    ctx.setFillColor((Theme.current.background ?? .windowBackgroundColor).cgColor)
                    ctx.fillEllipse(in: r)
                    ctx.setStrokeColor(accent.cgColor)
                    ctx.setLineWidth(2)
                    ctx.strokeEllipse(in: r)
                }
            }
        }
        if case let .connect(id, port, to?) = drag, let a = outPort(id, port).map(toView) {
            ctx.addPath(Self.curve(a, to, [], reach(a, to, 1), 1))
            ctx.setLineDash(phase: 0, lengths: [7, 6])
            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(2.4)
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }
        if case let .marquee(a, b, _) = drag {
            let r = NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            ctx.setFillColor(accent.withAlphaComponent(0.12).cgColor)
            ctx.fill(r)
            ctx.setStrokeColor(accent.withAlphaComponent(0.7).cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(r.insetBy(dx: 0.5, dy: 0.5))
        }
    }

    private static var tiles: [String: NSImage] = [:]

    static func tile(step: CGFloat, dark: Bool) -> NSImage {
        let key = "\(step)|\(dark)"
        if let t = tiles[key] { return t }
        let img = NSImage(size: NSSize(width: step, height: step), flipped: false) { r in
            NSColor(white: dark ? 1 : 0, alpha: 0.13).setFill()
            NSBezierPath(ovalIn: NSRect(x: r.midX - 1, y: r.midY - 1, width: 2, height: 2)).fill()
            return true
        }
        if tiles.count > 16 { tiles.removeAll() }
        tiles[key] = img
        return img
    }

    static func bezier(_ p0: CGPoint, _ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ s: CGFloat) -> CGPoint {
        let u = 1 - s
        let w0 = u * u * u, w1 = 3 * u * u * s, w2 = 3 * u * s * s, w3 = s * s * s
        return CGPoint(x: w0 * p0.x + w1 * a.x + w2 * b.x + w3 * c.x, y: w0 * p0.y + w1 * a.y + w2 * b.y + w3 * c.y)
    }

    static func point(on path: CGPath, at t: CGFloat) -> CGPoint {
        var pts: [CGPoint] = []
        path.applyWithBlock { (e: UnsafePointer<CGPathElement>) in
            let el = e.pointee
            switch el.type {
            case .moveToPoint, .addLineToPoint: pts.append(el.points[0])
            case .addCurveToPoint:
                let p0: CGPoint = pts.last ?? .zero
                let a = el.points[0], b = el.points[1], c = el.points[2]
                for k in 1...12 { pts.append(bezier(p0, a, b, c, CGFloat(k) / 12)) }
            default: break
            }
        }
        guard pts.count > 1 else { return pts.first ?? .zero }
        var lengths: [CGFloat] = [0]
        for k in 1..<pts.count {
            lengths.append(lengths[k - 1] + hypot(pts[k].x - pts[k - 1].x, pts[k].y - pts[k - 1].y))
        }
        let target = lengths[lengths.count - 1] * min(1, max(0, t))
        for k in 1..<pts.count where lengths[k] >= target {
            let f = (target - lengths[k - 1]) / max(0.001, lengths[k] - lengths[k - 1])
            return CGPoint(
                x: pts[k - 1].x + (pts[k].x - pts[k - 1].x) * f, y: pts[k - 1].y + (pts[k].y - pts[k - 1].y) * f)
        }
        return pts[pts.count - 1]
    }

    func resetTrace() {
        pulses.removeAll()
        for node in nodes.values { node.flash(state: "", value: "") }
    }

    func pulse(node id: String, state: String, value: String, port: String) {
        guard window?.isVisible == true, !isHiddenOrHasHiddenAncestor else { return }
        nodes[id]?.flash(state: state, value: value)
        guard !port.isEmpty, !Theme.current.reduceMotion else { return }
        let now = CACurrentMediaTime()
        for (i, w) in graph.wires.enumerated() where w.from == id && w.port == port { pulses[i] = now }
        if !pulses.isEmpty { animate() }
    }

    private func animate() {
        guard link == nil, window?.isVisible == true, !isHiddenOrHasHiddenAncestor else { return }
        link = displayLink(target: self, selector: #selector(step))
        link?.add(to: .main, forMode: .common)
    }

    private var springMotion: Bool { Motion.on && !Theme.current.reduceMotion && FlowPrefs.wires != "straight" }

    func stopAnimation() {
        link?.invalidate()
        link = nil
        tween = nil
        pulses.removeAll()
        refreshGeometry()
    }

    @objc private func step(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        if !pulses.isEmpty { pulses = pulses.filter { now - $0.value <= 0.6 } }
        var busy = !pulses.isEmpty
        let dt = CGFloat(min(1 / 30, max(1 / 240, l.targetTimestamp - l.timestamp)))
        if let tw = tween {
            let t = min(1, CGFloat((now - tw.t0) / 0.3))
            let e = 1 - pow(1 - t, 3)
            zoom = tw.zoom + (tw.toZoom - tw.zoom) * e
            pan = CGPoint(x: tw.pan.x + (tw.to.x - tw.pan.x) * e, y: tw.pan.y + (tw.to.y - tw.pan.y) * e)
            place()
            if t < 1 { busy = true } else { tween = nil }
        }
        if springMotion {
            for (i, wire) in graph.wires.enumerated() {
                let w = displayedWire(i, wire)
                guard let a = outPort(w.from, w.port), let b = inPort(w.to) else { continue }
                let target = reach(a, b, w.tension)
                let k = Self.key(w)
                var s = springs[k] ?? (target, 0)
                s.v += (-170 * (s.h - target) - 19 * s.v) * dt
                s.h += s.v * dt
                if abs(s.h - target) < 0.15, abs(s.v) < 0.15 { s = (target, 0) } else { busy = true }
                if s.h != springs[k]?.h { geo = nil }
                springs[k] = s
            }
        }
        needsDisplay = true
        ports.needsDisplay = true
        if !busy || window == nil {
            link?.invalidate()
            link = nil
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseMoved(with e: NSEvent) {
        let h = hit(convert(e.locationInWindow, from: nil))
        hover = h
        tip(h)
        switch h {
        case .out, .input: NSCursor.crosshair.set()
        case .node: NSCursor.openHand.set()
        case .wire: NSCursor.pointingHand.set()
        case .none: NSCursor.arrow.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        hover = .none
        BlockTip.shared.hide()
        NSCursor.arrow.set()
    }

    func cancelWireDrag() {
        switch drag {
        case .connect?, .point?, .tension?:
            drag = nil
            wirePreview = nil
            geo = nil
            hover = .none
            refresh()
            animate()
        default: break
        }
    }

    func cancelNodeDrag() {
        guard case let .node(_, _, origins, _)? = drag else { return }
        drag = nil
        movedPositions = [:]
        editor?.toolbox.removing = false
        for id in origins.keys { nodes[id]?.alphaValue = 1 }
        place()
        refresh()
    }

    private func tip(_ h: Hover) {
        guard drag == nil, case let .node(id) = h, let n = graph.node(id), let k = editor?.kinds[n.kind],
            let v = nodes[id], let w = window
        else {
            return BlockTip.shared.hide()
        }
        BlockTip.shared.show(
            BlockInfo(k, ports: editor?.ports(n)), beside: w.convertToScreen(v.convert(v.bounds, to: nil)), from: self)
    }

    override func mouseDown(with e: NSEvent) {
        BlockTip.shared.hide()
        cancelWireDrag()
        cancelNodeDrag()
        window?.makeFirstResponder(self)
        guard let editor else { return }
        editor.toolbox.cancelQuickAdd()
        let p = convert(e.locationInWindow, from: nil)
        if let (w, k) = waypoint(at: p) {
            if e.clickCount == 2 {
                editor.change { g in
                    if w < g.wires.count, k < g.wires[w].points.count { g.wires[w].points.remove(at: k) }
                }
            } else {
                let wire = graph.wires[w]
                wirePreview = (w, wire, wire)
                drag = .point(k, false, p)
            }
            return
        }
        switch hit(p) {
        case let .out(id, port):
            drag = .connect(id, port, nil)
        case let .input(id):
            if let i = graph.wires.lastIndex(where: { $0.to == id }) {
                let w = graph.wires[i]
                wirePreview = (i, w, w)
                drag = .connect(w.from, w.port, nil)
            }
        case let .node(id):
            if !e.modifierFlags.intersection([.shift, .command]).isEmpty {
                var ids = selection
                if let k = ids.firstIndex(of: id) { ids.remove(at: k) } else { ids.append(id) }
                editor.select(ids.last.map { .node($0) } ?? .none, group: ids)
                return
            }
            let ids = selection.contains(id) ? selection : [id]
            guard editor.select(.node(id), group: ids.count > 1 ? ids : []) else { return }
            if e.clickCount == 2 { editor.inspector.focusName = true }
            let origins = Dictionary(
                ids.compactMap { id in blocks[id].map { (id, $0.pos) } }, uniquingKeysWith: { first, _ in first })
            if origins[id] != nil { drag = .node(id, toWorld(p), origins, false) }
            NSCursor.closedHand.set()
        case let .wire(i):
            guard editor.select(.wire(i)) else { return }
            let w = graph.wires[i]
            wirePreview = (i, w, w)
            if e.modifierFlags.contains(.option) {
                drag = .tension(p.y)
            } else {
                let world = toWorld(p)
                var at = w.points.count
                if let a = outPort(w.from, w.port) {
                    let chain = [a] + w.points
                    if let k = chain.indices.dropFirst().first(where: { world.x < chain[$0].x }) { at = k - 1 }
                }
                drag = .point(at, true, p)
            }
        case .none:
            let adding = e.modifierFlags.contains(.shift)
            if !adding, !editor.select(.none) { return }
            if e.clickCount == 2 {
                quickAdd(at: p, from: nil)
            } else if e.modifierFlags.contains(.option) {
                drag = .pan(p)
                NSCursor.closedHand.set()
            } else {
                drag = .marquee(p, p, adding ? selection : [])
            }
        }
    }

    override func mouseDragged(with e: NSEvent) {
        guard let editor else { return }
        let p = convert(e.locationInWindow, from: nil)
        switch drag {
        case let .node(id, start, origins, _)?:
            guard let origin = origins[id] else { break }
            let w = toWorld(p)
            let grid = CGFloat(Double(FlowPrefs.grid))
            var pos = CGPoint(x: origin.x + w.x - start.x, y: origin.y + w.y - start.y)
            if FlowPrefs.snap, !e.modifierFlags.contains(.command) {
                pos = CGPoint(x: (pos.x / grid).rounded() * grid, y: (pos.y / grid).rounded() * grid)
            }
            let (dx, dy) = (pos.x - origin.x, pos.y - origin.y)
            movedPositions = origins.mapValues { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            drag = .node(id, start, origins, true)
            let over = editor.toolbox.window === window && editor.toolbox.contains(window: e.locationInWindow)
            editor.toolbox.removing = over
            for k in origins.keys { nodes[k]?.alphaValue = over ? 0.4 : 1 }
            place()
            animate()
        case let .marquee(a, _, base)?:
            drag = .marquee(a, p, base)
            let r = NSRect(x: min(a.x, p.x), y: min(a.y, p.y), width: abs(p.x - a.x), height: abs(p.y - a.y))
            let hit = graph.nodes.filter {
                r.intersects(
                    NSRect(
                        origin: toView($0.pos),
                        size: CGSize(width: Self.size.width * zoom, height: Self.size.height * zoom)))
            }.map(\.id)
            let ids = base + hit.filter { !base.contains($0) }
            if ids != selection { editor.select(ids.last.map { .node($0) } ?? .none, group: ids.count > 1 ? ids : []) }
        case let .connect(id, port, _)?:
            drag = .connect(id, port, p)
            if wirePreview != nil { geo = nil }
            switch hit(p) {
            case let .node(t) where t != id: hover = .input(t)
            case let .input(t) where t != id: hover = .input(t)
            default: hover = .none
            }
        case let .point(k, insert, start)?:
            if var preview = wirePreview {
                preview.wire = preview.original
                if p != start {
                    if insert {
                        preview.wire.points.insert(toWorld(p), at: k)
                    } else {
                        preview.wire.points[k] = toWorld(p)
                    }
                }
                wirePreview = preview
                geo = nil
            }
        case let .tension(y0)?:
            if var preview = wirePreview {
                let t = preview.original.tension
                preview.wire.tension = p.y == y0 ? t : max(0.2, min(2.5, t + (y0 - p.y) / 120))
                wirePreview = preview
                geo = nil
                animate()
            }
        case let .pan(last)?:
            pan = CGPoint(x: pan.x + p.x - last.x, y: pan.y + p.y - last.y)
            drag = .pan(p)
            place()
        case nil: break
        }
        needsDisplay = true
        ports.needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        guard let editor else { return }
        let p = convert(e.locationInWindow, from: nil)
        let d = drag
        drag = nil
        let preview = wirePreview
        wirePreview = nil
        if preview != nil { geo = nil }
        switch d {
        case let .node(id, _, origins, moved)?:
            let now = movedPositions
            movedPositions = [:]
            place()
            if editor.toolbox.removing {
                editor.toolbox.removing = false
                for k in origins.keys { nodes[k]?.alphaValue = 1 }
                editor.delete(Array(origins.keys))
            } else if moved, now[id] != origins[id] {
                if !editor.change({ g in
                    for i in g.nodes.indices { if let q = now[g.nodes[i].id] { g.nodes[i].pos = q } }
                }) {
                    reload()
                }
            } else {
                place()
            }
        case .marquee?:
            needsDisplay = true
        case let .connect(id, port, .some)?:
            hover = .none
            let old = preview?.original
            switch hit(p) {
            case let .node(t), let .input(t): editor.connect(from: id, port: port, to: t, replacing: old)
            case .none: quickAdd(at: p, from: (id, port), replacing: old)
            default: break
            }
        case .point?, .tension?:
            if let preview, preview.wire != preview.original {
                let i = preview.index
                editor.change(when: { $0.wires.indices.contains(i) && $0.wires[i] == preview.original }) {
                    $0.wires[i] = preview.wire
                }
            }
        default: break
        }
        needsDisplay = true
        ports.needsDisplay = true
        mouseMoved(with: e)
    }

    override func scrollWheel(with e: NSEvent) {
        BlockTip.shared.hide()
        let p = convert(e.locationInWindow, from: nil)
        let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 8
        if e.modifierFlags.contains(.command) {
            zoom(by: max(0.5, 1 + e.scrollingDeltaY * k * 0.01), at: p)
            return
        }
        tween = nil
        pan = CGPoint(x: pan.x + e.scrollingDeltaX * k, y: pan.y + e.scrollingDeltaY * k)
        place()
        needsDisplay = true
        ports.needsDisplay = true
    }

    override func magnify(with e: NSEvent) {
        BlockTip.shared.hide()
        zoom(by: 1 + e.magnification, at: convert(e.locationInWindow, from: nil))
    }

    func zoom(by f: CGFloat, at p: CGPoint, animated: Bool = false) {
        let world = toWorld(p)
        let z = max(0.04, min(2.2, (tween?.toZoom ?? zoom) * f))
        if animated {
            go(pan: CGPoint(x: p.x - world.x * z, y: p.y - world.y * z), zoom: z, animated: true)
            return
        }
        tween = nil
        zoom = z
        pan = CGPoint(x: p.x - world.x * zoom, y: p.y - world.y * zoom)
        place()
        needsDisplay = true
        ports.needsDisplay = true
    }

    private func hop(_ dx: CGFloat, _ dy: CGFloat) {
        let g = graph
        guard case let .node(id) = selected, let n = g.node(id) else {
            if let first = g.nodes.min(by: { ($0.pos.x, $0.pos.y) < ($1.pos.x, $1.pos.y) }) {
                editor?.select(.node(first.id))
            }
            return
        }
        let best = g.nodes.filter { $0.id != id }.compactMap { m -> (FNode, CGFloat)? in
            let vx = m.pos.x - n.pos.x, vy = m.pos.y - n.pos.y
            let along = vx * dx + vy * dy
            guard along > 1 else { return nil }
            return (m, along + abs(vx * dy) * 2 + abs(vy * dx) * 2)
        }.min { $0.1 < $1.1 }?.0
        guard let best else { return NSSound.beep() }
        editor?.select(.node(best.id))
        reveal(best)
    }

    private func reveal(_ n: FNode) {
        let r = NSRect(
            origin: toView(n.pos), size: CGSize(width: Self.size.width * zoom, height: Self.size.height * zoom))
        if !bounds.insetBy(dx: 40, dy: 40).contains(r) {
            center(on: CGPoint(x: n.pos.x + Self.size.width / 2, y: n.pos.y + Self.size.height / 2), animated: true)
        }
    }

    private func cycle(_ back: Bool) {
        let ns = graph.nodes.sorted { ($0.pos.x, $0.pos.y) < ($1.pos.x, $1.pos.y) }
        guard !ns.isEmpty else { return }
        var i = back ? ns.count - 1 : 0
        if case let .node(id) = selected, let k = ns.firstIndex(where: { $0.id == id }) {
            i = (k + (back ? ns.count - 1 : 1)) % ns.count
        }
        editor?.select(.node(ns[i].id))
        reveal(ns[i])
    }

    private func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        let ids = Set(selection)
        let s = FlowPrefs.grid
        editor?.change { g in
            for i in g.nodes.indices where ids.contains(g.nodes[i].id) {
                g.nodes[i].pos.x += dx * s
                g.nodes[i].pos.y += dy * s
            }
        }
    }

    private static let clipType = NSPasteboard.PasteboardType("net.computatorium.zwei.flow-nodes")

    @objc func undo(_ sender: Any?) { editor?.undoLast() }
    @objc func redo(_ sender: Any?) { editor?.redoLast() }

    @objc override func selectAll(_ sender: Any?) {
        let ids = graph.nodes.map(\.id)
        editor?.select(ids.last.map { .node($0) } ?? .none, group: ids)
    }

    @objc func delete(_ sender: Any?) {
        guard let editor else { return }
        if !selection.isEmpty { return editor.delete(selection) }
        if case let .wire(i) = selected, i < graph.wires.count {
            let w = graph.wires[i]
            if editor.change({ g in g.wires.removeAll { $0 == w } }) { editor.select(.none) }
        }
    }

    @objc func copy(_ sender: Any?) { _ = copySelection() }

    private func copySelection() -> Bool {
        guard let d = editor?.clip(selection), let data = try? JSONSerialization.data(withJSONObject: d) else {
            return false
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        guard pb.setData(data, forType: Self.clipType) else { return false }
        if let lua = Core.call("flow.render", ["graph": d]) as? String { pb.setString(lua, forType: .string) }
        return true
    }

    @objc func cut(_ sender: Any?) {
        if copySelection() { editor?.delete(selection) }
    }

    @objc func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        var d = pb.data(forType: Self.clipType).flatMap {
            try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
        }
        if d == nil, let text = pb.string(forType: .string) { d = Core.dict("flow.parse", ["source": text]) }
        guard let d else { return NSSound.beep() }
        let step = CGFloat(Double(FlowPrefs.grid))
        editor?.paste(d, by: CGPoint(x: step * 2, y: step * 2))
    }

    override func keyDown(with e: NSEvent) {
        BlockTip.shared.hide()
        guard let editor else { return }
        switch Keys.chord(e) {
        case "delete", "forwarddelete": delete(nil)
        case "cmd+z": editor.undoLast()
        case "shift+cmd+z": editor.redoLast()
        case "cmd+a": selectAll(nil)
        case "cmd+r": editor.run()
        case "shift+cmd+r": if let path = editor.path { editor.reloadFlow(path) }
        case "cmd+0": fit(animated: true)
        case "cmd+=", "shift+cmd+=": zoom(by: 1.25, at: CGPoint(x: bounds.midX, y: bounds.midY), animated: true)
        case "cmd+-": zoom(by: 1 / 1.25, at: CGPoint(x: bounds.midX, y: bounds.midY), animated: true)
        case "left": hop(-1, 0)
        case "right": hop(1, 0)
        case "up": hop(0, -1)
        case "down": hop(0, 1)
        case "alt+left": nudge(-1, 0)
        case "alt+right": nudge(1, 0)
        case "alt+up": nudge(0, -1)
        case "alt+down": nudge(0, 1)
        case "tab": cycle(false)
        case "shift+tab": cycle(true)
        case "cmd+i": if case .node = selected { editor.inspector.focusName = true }
        case "cmd+k": chooseConnection()
        case "cmd+d": editor.duplicate(selection)
        case "cmd+l": editor.autoLayout()
        case "escape":
            cancelWireDrag()
            cancelNodeDrag()
            editor.toolbox.cancelQuickAdd()
            editor.select(.none)
        case "space", "enter":
            if case let .node(id) = selected, let n = blocks[id], let port = outputs[id]?.first {
                quickAdd(at: toView(CGPoint(x: n.pos.x + 280, y: n.pos.y + Self.size.height / 2)), from: (id, port))
            } else {
                quickAdd(at: CGPoint(x: bounds.midX, y: bounds.midY), from: nil)
            }
        default: super.keyDown(with: e)
        }
    }

    private func chooseConnection() {
        guard let editor, case let .node(id) = selected, let n = blocks[id],
            var ports = outputs[id], !ports.isEmpty
        else {
            editor?.problem("Select a block with an output first.")
            return
        }
        let kind = editor.kinds[n.kind]
        if kind?.trigger != true, !ports.contains("err") { ports.append("err") }
        let targets = graph.nodes.filter {
            let k = editor.kinds[$0.kind]
            return $0.id != id && k?.passive != true && k?.trigger != true
        }
        let point = toView(CGPoint(x: n.pos.x + Self.size.width, y: n.pos.y + Self.size.height / 2))
        let wired = Set(graph.wires.filter { $0.from == id }.map { $0.port + "\u{1f}" + $0.to })
        let menu: [[String: Any]] = ports.map { port in
            let label = port == "err" ? "Error" : kind?.label(port) ?? port
            var items: [[String: Any]] = [["name": "Add Next Step…", "icon": "symbol:plus"]]
            for target in targets {
                let connected = wired.contains(port + "\u{1f}" + target.id)
                let k = editor.kinds[target.kind]
                items.append([
                    "name": target.id, "detail": k?.title ?? target.kind, "checked": connected, "enabled": !connected,
                ])
            }
            return ["name": label, "children": items]
        }
        Menus.popUp(menu, in: self, at: point) { [weak self] path in
            guard let self, path.count == 2, let port = ports[safe: path[0]] else { return }
            if path[1] == 0 {
                self.quickAdd(
                    at: self.toView(CGPoint(x: n.pos.x + 280, y: n.pos.y + Self.size.height / 2)), from: (id, port))
            } else if let target = targets[safe: path[1] - 1] {
                self.editor?.connect(from: id, port: port, to: target.id)
            }
        }
    }

    private func kindMenu(_ pick: @escaping (Entry) -> Void, inputsOnly: Bool) -> [[String: Any]] {
        guard let editor else { return [] }
        var out: [[String: Any]] = []
        var map: [[Int]: Entry] = [:]
        func row(_ e: Entry, _ path: [Int], icon: Bool = true) -> [String: Any] {
            map[path] = e
            var r: [String: Any] = ["name": e.title, "disabled": e.disabled]
            if icon { r["icon"] = e.icon.contains(":") ? e.icon : "symbol:" + e.icon }
            return r
        }
        let entries = editor.entries.filter {
            let kind = editor.kinds[$0.kind]
            return !inputsOnly || (kind?.trigger != true && kind?.passive != true)
        }
        let favorites = entries.filter { editor.toolbox.isFavorite($0) }
        if !favorites.isEmpty {
            out.append([
                "name": "Favorites", "icon": "symbol:star",
                "children": favorites.enumerated().map { row($0.element, [0, $0.offset]) },
            ])
        }
        for g in editor.groups {
            let items = entries.filter { $0.group == g.0 }
            guard !items.isEmpty else { continue }
            let gi = out.count
            var children: [[String: Any]] = []
            for e in items where e.sub.isEmpty { children.append(row(e, [gi, children.count])) }
            var subs: [String] = []
            for e in items where !e.sub.isEmpty && !subs.contains(e.sub) { subs.append(e.sub) }
            if !subs.isEmpty { children.append(["separator": true]) }
            for sub in subs {
                let si = children.count
                let acts = items.filter { $0.sub == sub }
                let kids = acts.enumerated().map { ai, e in row(e, [gi, si, ai], icon: false) }
                children.append([
                    "name": sub, "icon": acts.first.map { $0.disabled.isEmpty ? $0.icon : "symbol:app.dashed" } ?? "",
                    "detail": acts.first?.disabled ?? "", "children": kids,
                ])
            }
            out.append(["name": g.0, "icon": "symbol:" + g.1, "children": children])
        }
        menuKinds = map
        menuPick = pick
        return out
    }

    private func picked(_ path: [Int], offset: Int) {
        let rest = Array(path.dropFirst(offset))
        if let k = menuKinds[rest], k.disabled.isEmpty { menuPick?(k) }
    }

    func quickAdd(at p: CGPoint, from: (String, String)?, replacing old: FWire? = nil) {
        let world = toWorld(p)
        let at = CGPoint(x: world.x - (from == nil ? Self.size.width / 2 : 0), y: world.y - Self.size.height / 2)
        if let tb = editor?.toolbox, !tb.isHidden, tb.window != nil {
            tb.quickAdd(at: at, from: from, replacing: old)
            return
        }
        let items = kindMenu(
            { [weak self] e in self?.editor?.add(e, at: at, from: from, replacing: old) }, inputsOnly: from != nil)
        drag = nil
        needsDisplay = true
        displayIfNeeded()
        Menus.popUp(items, in: self, at: p) { [weak self] path in self?.picked(path, offset: 0) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let editor else { return nil }
        let p = convert(event.locationInWindow, from: nil)
        switch hit(p) {
        case let .node(id):
            guard editor.select(.node(id)) else { return nil }
            let n = graph.node(id)
            let ports = n.map { editor.ports($0) } ?? []
            let port = ports.contains("out") ? "out" : ports.first
            return Menus.build([
                ["name": "Run Workflow", "icon": "symbol:play"],
                ["name": "Rename", "icon": "symbol:pencil"],
                ["name": "Duplicate", "icon": "symbol:plus.square.on.square", "key": "cmd+d"],
                ["separator": true],
                [
                    "name": "Add Next Step", "icon": "symbol:arrow.right.circle", "enabled": port != nil,
                    "children": kindMenu(
                        { [weak self] k in
                            guard let n, let port else { return }
                            self?.editor?.add(k, at: CGPoint(x: n.pos.x + 280, y: n.pos.y), from: (id, port))
                        }, inputsOnly: true),
                ],
                [
                    "name": "Disconnect All", "icon": "symbol:scissors",
                    "enabled": graph.wires.contains { $0.from == id || $0.to == id },
                ],
                ["separator": true],
                ["name": "Delete", "icon": "symbol:trash", "key": "delete"],
            ]) { [weak self] path in
                guard let self, let editor = self.editor else { return }
                switch path.first {
                case 0: editor.run()
                case 1: editor.inspector.focusName = true
                case 2: editor.duplicate(self.selection)
                case 4: self.picked(path, offset: 1)
                case 5: editor.change { g in g.wires.removeAll { $0.from == id || $0.to == id } }
                case 7: editor.deleteNode(id)
                default: break
                }
            }
        case let .wire(i):
            guard editor.select(.wire(i)) else { return nil }
            let w = graph.wires[i]
            return Menus.build([
                [
                    "name": "Insert Step", "icon": "symbol:plus.circle",
                    "children": kindMenu(
                        { [weak self] k in
                            guard let self, let editor = self.editor, let a = self.outPort(w.from, w.port),
                                let b = self.inPort(w.to)
                            else { return }
                            let mid = CGPoint(
                                x: (a.x + b.x) / 2 - Self.size.width / 2, y: (a.y + b.y) / 2 - Self.size.height / 2)
                            editor.addNode(
                                kind: k.kind, at: mid, args: k.args,
                                name: k.args == nil ? nil : (k.sub.isEmpty ? k.title : k.sub + " " + k.title),
                                replacing: w, inserting: true)
                        }, inputsOnly: true),
                ],
                ["separator": true],
                ["name": "Straighten", "icon": "symbol:line.diagonal"],
                ["name": "Reset Shape", "icon": "symbol:point.topleft.down.to.point.bottomright.curvepath"],
                ["separator": true],
                ["name": "Delete", "icon": "symbol:trash", "key": "delete"],
            ]) { [weak self] path in
                guard let self, let editor = self.editor else { return }
                switch path.first {
                case 0: self.picked(path, offset: 1)
                case 2:
                    editor.change { g in
                        if let j = g.wires.firstIndex(of: w) {
                            g.wires[j].points = []
                            g.wires[j].tension = 0.3
                        }
                    }
                case 3:
                    editor.change { g in
                        if let j = g.wires.firstIndex(of: w) {
                            g.wires[j].points = []
                            g.wires[j].tension = 1
                        }
                    }
                case 5:
                    editor.change { g in g.wires.removeAll { $0 == w } }
                    editor.select(.none)
                default: break
                }
            }
        case let .out(id, port):
            return Menus.build([
                [
                    "name": "Add Next Step", "icon": "symbol:arrow.right.circle",
                    "children": kindMenu(
                        { [weak self] k in
                            guard let n = self?.graph.node(id) else { return }
                            self?.editor?.add(k, at: CGPoint(x: n.pos.x + 280, y: n.pos.y), from: (id, port))
                        }, inputsOnly: true),
                ],
                [
                    "name": "Disconnect", "icon": "symbol:scissors",
                    "enabled": graph.wires.contains { $0.from == id && $0.port == port },
                ],
            ]) { [weak self] path in
                if path.first == 0 { self?.picked(path, offset: 1) }
                if path.first == 1 { editor.change { g in g.wires.removeAll { $0.from == id && $0.port == port } } }
            }
        case let .input(id):
            return Menus.build([
                [
                    "name": "Disconnect", "icon": "symbol:scissors",
                    "enabled": graph.wires.contains { $0.to == id },
                ]
            ]) { _ in
                editor.change { g in g.wires.removeAll { $0.to == id } }
            }
        case .none:
            let world = toWorld(p)
            return Menus.build([
                [
                    "name": "Add Step", "icon": "symbol:plus",
                    "children": kindMenu(
                        { [weak self] k in
                            self?.editor?.add(
                                k, at: CGPoint(x: world.x - Self.size.width / 2, y: world.y - Self.size.height / 2))
                        }, inputsOnly: false),
                ],
                ["separator": true],
                ["name": "Tidy Up", "icon": "symbol:rectangle.3.group", "key": "cmd+l"],
                ["name": "Zoom to Fit", "icon": "symbol:arrow.up.left.and.arrow.down.right", "key": "cmd+0"],
                ["separator": true],
                ["name": "Run", "icon": "symbol:play.fill", "key": "cmd+r"],
                ["name": "Show Lua", "icon": "symbol:curlybraces"],
            ]) { [weak self] path in
                guard let self, let editor = self.editor else { return }
                switch path.first {
                case 0: self.picked(path, offset: 1)
                case 2: editor.autoLayout()
                case 3: self.fit(animated: true)
                case 5: editor.run()
                case 6:
                    editor.mode.setSelected(true, forSegment: 1)
                    editor.modeChanged()
                default: break
                }
            }
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let kind = sender.draggingPasteboard.string(forType: .flowKind), kind.hasPrefix("block:"),
            let editor, let entry = editor.entries.first(where: { $0.toolboxID == String(kind.dropFirst(6)) })
        else { return false }
        let w = toWorld(convert(sender.draggingLocation, from: nil))
        return editor.add(entry, at: CGPoint(x: w.x - Self.size.width / 2, y: w.y - Self.size.height / 2))
    }
}

extension FlowCanvas: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(EditActions.undo(_:)): return editor?.canUndo == true
        case #selector(EditActions.redo(_:)): return editor?.canRedo == true
        case #selector(copy(_:)), #selector(cut(_:)): return !selection.isEmpty
        case #selector(delete(_:)): return !selection.isEmpty || selected != .none
        default: return true
        }
    }
}

final class PortLayer: DrawnView {
    weak var canvas: FlowCanvas?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = canvas, let editor = c.editor, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let g = editor.graph
        let accent = NSColor.controlAccentColor
        let z = max(0.75, min(c.zoom, 1.25))
        func port(_ p: CGPoint, filled: Bool, color: NSColor, hot: Bool) {
            let r = (hot ? 7.5 : 5.5) * z
            let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            ctx.setFillColor((Theme.current.background ?? .windowBackgroundColor).cgColor)
            ctx.fillEllipse(in: rect)
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(2 * z)
            ctx.strokeEllipse(in: rect.insetBy(dx: z, dy: z))
            if filled || hot {
                ctx.setFillColor(color.cgColor)
                ctx.fillEllipse(in: rect.insetBy(dx: r * 0.42, dy: r * 0.42))
            }
        }
        for n in g.nodes {
            let k = editor.kinds[n.kind]
            if k?.trigger != true, k?.passive != true, let p = c.inPort(n.id).map(c.toView) {
                if dirtyRect.insetBy(dx: -12, dy: -12).contains(p) {
                    let hot = c.hover == .input(n.id)
                    port(p, filled: c.connected(n.id), color: hot ? accent : .secondaryLabelColor, hot: hot)
                }
            }
            let names = c.outputNames(n.id)
            for name in names {
                guard let p = c.outPort(n.id, name).map(c.toView), dirtyRect.insetBy(dx: -100, dy: -12).contains(p)
                else { continue }
                let hot = c.hover == .out(n.id, name)
                port(p, filled: c.connected(n.id, port: name), color: name == "out" ? accent : .systemOrange, hot: hot)
                if names.count > 1
                    && (hot || (c.zoom >= 0.65 && FlowCanvas.size.height * c.zoom >= CGFloat(names.count + 1) * 14 * z))
                {
                    let l = NSAttributedString(
                        string: k?.label(name) ?? name,
                        attributes: [
                            .font: NSFont.systemFont(ofSize: 10 * z, weight: .medium),
                            .foregroundColor: NSColor.secondaryLabelColor,
                        ])
                    let at = CGPoint(x: p.x + 10 * z, y: p.y - l.size().height / 2)
                    let back = CGRect(origin: at, size: l.size()).insetBy(dx: -4 * z, dy: -1 * z)
                    ctx.setFillColor(
                        (Theme.current.background ?? .windowBackgroundColor).withAlphaComponent(0.94).cgColor)
                    ctx.addPath(
                        CGPath(
                            roundedRect: back, cornerWidth: back.height / 2, cornerHeight: back.height / 2,
                            transform: nil))
                    ctx.fillPath()
                    l.draw(at: at)
                }
            }
        }
    }
}

final class NodeView: NSView {
    let body = NodeBody()
    var press: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        addSubview(body)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func accessibilityPerformPress() -> Bool {
        press?()
        return press != nil
    }

    override func layout() {
        super.layout()
        body.frame = bounds
        let r = UI.Radius.block
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: r, cornerHeight: r, transform: nil)
    }

    private var flashes = 0

    func flash(state: String, value: String) {
        body.state = state
        toolTip = value.isEmpty ? nil : value
        body.needsDisplay = true
        flashes += 1
        guard !state.isEmpty, state != "error", state != "run" else { return }
        let n = flashes
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self, self.flashes == n else { return }
            self.body.state = ""
            self.body.needsDisplay = true
        }
    }
}

final class NodeBody: DrawnView {
    var node = FNode(id: "", kind: "", args: [], comment: "", pos: .zero)
    var kind: Kind? {
        didSet {
            let spec = kind?.icon ?? ""
            guard artwork == nil || spec != oldValue?.icon else { return }
            Icons.resolve(spec, size: 28, fallback: "questionmark") { [weak self] image in
                guard let self, (self.kind?.icon ?? "") == spec else { return }
                self.artwork = image
                self.needsDisplay = true
            }
        }
    }
    private var artwork: NSImage?
    var selected = false
    var hovered = false
    var state = ""

    override var isFlipped: Bool { true }

    private var summary: String {
        guard let first = node.args.first else { return node.id }
        if let v = first["value"] {
            let s: String
            if let a = v as? [Any] {
                s = a.map { (($0 as? [Any])?.first).map { "\($0)" } ?? "\($0)" }.joined(separator: ", ")
            } else if let d = v as? [String: Any] {
                s = Self.design(d["design"] as? [String: Any] ?? d) ?? d.keys.sorted().joined(separator: ", ")
            } else {
                s = "\(v)".replacingOccurrences(of: "\n", with: " ")
            }
            return s.isEmpty ? node.id : s
        }
        let c = first.str("code")
        if c.hasPrefix("zwei.kit.") { return String(c.dropFirst(9)) }
        return c.split(separator: "\n").first.map(String.init) ?? node.id
    }

    private static func design(_ tree: [String: Any]) -> String? {
        guard tree["kind"] is String, tree["children"] is [Any] else { return nil }
        let title = tree.dict("props").str("title")
        if !title.isEmpty { return title }
        func count(_ n: [String: Any]) -> Int {
            (n.dict("props").str("bind").isEmpty ? 0 : 1) + n.list("children").map(count).reduce(0, +)
        }
        let n = count(tree)
        return n == 1 ? "1 field" : "\(n) fields"
    }

    override func draw(_ dirtyRect: NSRect) {
        let card = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: UI.Radius.block, yRadius: UI.Radius.block)
        NSColor.controlBackgroundColor.setFill()
        card.fill()
        (hovered && !selected ? NSColor.tertiaryLabelColor : NSColor.separatorColor).setStroke()
        card.lineWidth = 1
        card.stroke()
        if selected || !state.isEmpty {
            let c: NSColor = state == "error" ? .systemRed : state == "run" ? .systemYellow : .controlAccentColor
            c.setStroke()
            let p = NSBezierPath(
                roundedRect: bounds.insetBy(dx: 1.25, dy: 1.25), xRadius: UI.Radius.block - 0.5,
                yRadius: UI.Radius.block - 0.5)
            p.lineWidth = 2.5
            p.stroke()
        }
        if let artwork {
            Icons.draw(
                artwork, in: NSRect(x: 14, y: 14, width: 28, height: 28),
                tint: artwork.isTemplate ? .labelColor : nil, alpha: 1)
        }
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        let w = bounds.width - 70
        NSAttributedString(
            string: kind?.title ?? node.kind,
            attributes: [
                .font: Theme.current.font(UI.Size.body, .semibold),
                .foregroundColor: NSColor.labelColor, .paragraphStyle: p,
            ]
        )
        .draw(
            with: NSRect(x: 54, y: 11, width: w, height: 17),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSAttributedString(
            string: summary,
            attributes: [
                .font: Theme.current.font(UI.Size.caption), .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: p,
            ]
        )
        .draw(
            with: NSRect(x: 54, y: 29, width: w, height: 15),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
