import AppKit
import CZwei

struct DisplayList {
    private let p: UnsafeRawPointer
    private let n: Int
    private var i = 0

    struct Glass: Equatable {
        var rect: CGRect
        var radius: CGFloat
        var clear: Bool
        var tint: NSColor?
    }

    init(_ p: UnsafeRawPointer, _ n: Int) {
        self.p = p
        self.n = n
    }

    private mutating func u8() -> UInt8 {
        defer { i += 1 }
        return i < n ? p.load(fromByteOffset: i, as: UInt8.self) : 0
    }

    private mutating func f() -> CGFloat {
        defer { i += 4 }
        return i + 4 <= n ? CGFloat(p.loadUnaligned(fromByteOffset: i, as: Float32.self)) : 0
    }

    private mutating func str() -> String {
        let len = i + 2 <= n ? Int(p.loadUnaligned(fromByteOffset: i, as: UInt16.self)) : 0
        i += 2
        defer { i += len }
        guard i + len <= n else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: p + i, count: len), as: UTF8.self)
    }

    private mutating func floats() -> [CGFloat] {
        let count = i + 2 <= n ? Int(p.loadUnaligned(fromByteOffset: i, as: UInt16.self)) : 0
        i += 2
        return (0..<count).map { _ in f() }
    }

    private mutating func readColor(_ theme: Theme) -> NSColor {
        if u8() == 0 {
            return NSColor(srgbRed: f(), green: f(), blue: f(), alpha: f())
        }
        let a = f()
        let c = theme.color(str())
        return a < 1 ? c.withAlphaComponent(c.alphaComponent * a) : c
    }

    private static func points(_ v: [CGFloat]) -> [CGPoint] {
        stride(from: 0, to: v.count - 1, by: 2).map { CGPoint(x: v[$0], y: v[$0 + 1]) }
    }

    private static func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath {
        let rad = max(0, min(radius, min(r.width, r.height) / 2))
        return rad > 0
            ? CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil)
            : CGPath(rect: r, transform: nil)
    }

    private static func path(_ v: [CGFloat]) -> CGPath {
        let p = CGMutablePath()
        var k = 0
        func take(_ c: Int) -> [CGFloat]? {
            guard k + c <= v.count else { return nil }
            defer { k += c }
            return Array(v[k..<k + c])
        }
        while k < v.count {
            let op = Int(v[k])
            k += 1
            switch op {
            case 0: if let a = take(2) { p.move(to: CGPoint(x: a[0], y: a[1])) }
            case 1: if let a = take(2) { p.addLine(to: CGPoint(x: a[0], y: a[1])) }
            case 2:
                if let a = take(6) {
                    p.addCurve(
                        to: CGPoint(x: a[4], y: a[5]), control1: CGPoint(x: a[0], y: a[1]),
                        control2: CGPoint(x: a[2], y: a[3]))
                }
            case 3:
                if let a = take(4) { p.addQuadCurve(to: CGPoint(x: a[2], y: a[3]), control: CGPoint(x: a[0], y: a[1])) }
            case 4: p.closeSubpath()
            case 5:
                if let a = take(5) {
                    p.addArc(
                        center: CGPoint(x: a[0], y: a[1]), radius: a[2], startAngle: a[3], endAngle: a[4],
                        clockwise: a[4] < a[3])
                }
            case 6: if let a = take(5) { p.addPath(rounded(CGRect(x: a[0], y: a[1], width: a[2], height: a[3]), a[4])) }
            case 7:
                if let a = take(3) {
                    p.addEllipse(in: CGRect(x: a[0] - a[2], y: a[1] - a[2], width: a[2] * 2, height: a[2] * 2))
                }
            default: k = v.count
            }
        }
        return p
    }

    struct Paint {
        var radial: Bool
        var angle: CGFloat
        var x: CGFloat
        var y: CGFloat
        var from: NSColor
        var to: NSColor
    }

    mutating func draw(in ctx: CGContext, theme: Theme) -> [Glass] {
        var color = theme.text
        var paint: Paint?
        var font = theme.font(13)
        var stack: [(NSColor, Paint?, NSFont)] = []
        var glass: [Glass] = []
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setLineWidth(1)

        func fill(_ path: CGPath) {
            if let g = paint,
                let grad = CGGradient(
                    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                    colors: [g.from.cgColor, g.to.cgColor] as CFArray, locations: [0, 1])
            {
                let b = path.boundingBoxOfPath
                ctx.saveGState()
                ctx.addPath(path)
                ctx.clip()
                if g.radial {
                    let c = CGPoint(x: b.minX + b.width * g.x, y: b.minY + b.height * g.y)
                    let r = max(b.width, b.height) * 0.75
                    ctx.drawRadialGradient(
                        grad, startCenter: c, startRadius: 0, endCenter: c, endRadius: r,
                        options: [.drawsAfterEndLocation])
                } else {
                    let rad = g.angle * .pi / 180
                    let (dx, dy) = (cos(rad) * b.width / 2, sin(rad) * b.height / 2)
                    ctx.drawLinearGradient(
                        grad, start: CGPoint(x: b.midX - dx, y: b.midY - dy),
                        end: CGPoint(x: b.midX + dx, y: b.midY + dy),
                        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
                ctx.restoreGState()
            } else {
                ctx.addPath(path)
                ctx.setFillColor(color.cgColor)
                ctx.fillPath()
            }
        }
        func stroke(_ path: CGPath) {
            ctx.addPath(path)
            ctx.setStrokeColor(color.cgColor)
            ctx.strokePath()
        }
        func paintPath(_ path: CGPath, _ line: Bool) { line ? stroke(path) : fill(path) }

        while i < n {
            switch u8() {
            case 1:
                color = readColor(theme)
                paint = nil
            case 3:
                let line = u8() == 1
                let r = CGRect(x: f(), y: f(), width: f(), height: f())
                paintPath(Self.rounded(r, f()), line)
            case 4:
                let line = u8() == 1
                let (cx, cy, rx, ry) = (f(), f(), f(), f())
                paintPath(
                    CGPath(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2), transform: nil),
                    line)
            case 5:
                let pts = Self.points(floats())
                guard pts.count > 1 else { break }
                let path = CGMutablePath()
                path.addLines(between: pts)
                stroke(path)
            case 6:
                let line = u8() == 1
                let pts = Self.points(floats())
                guard pts.count > 2 else { break }
                let path = CGMutablePath()
                path.addLines(between: pts)
                path.closeSubpath()
                paintPath(path, line)
            case 7:
                let line = u8() == 1
                let (cx, cy, r, a1, a2) = (f(), f(), f(), f(), f())
                let path = CGMutablePath()
                if !line { path.move(to: CGPoint(x: cx, y: cy)) }
                path.addArc(center: CGPoint(x: cx, y: cy), radius: r, startAngle: a1, endAngle: a2, clockwise: a2 < a1)
                if !line { path.closeSubpath() }
                paintPath(path, line)
            case 8:
                let (x, y, w) = (f(), f(), f())
                let (align, valign, lines) = (u8(), u8(), u8())
                let text = str()
                let para = NSMutableParagraphStyle()
                para.alignment = align == 1 ? .center : align == 2 ? .right : .left
                para.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
                let s = NSAttributedString(
                    string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: para])
                let limit = w > 0 ? w : 10_000
                let height = lines > 0 ? UI.lineHeight(font) * CGFloat(lines) : 10_000
                let size = s.boundingRect(
                    with: CGSize(width: limit, height: height),
                    options: [.usesLineFragmentOrigin, .usesFontLeading]
                ).size
                let drawnHeight = min(ceil(size.height), height)
                let top = valign == 1 ? y - drawnHeight / 2 : y
                if w > 0 || lines != 1 {
                    s.draw(
                        with: CGRect(x: x, y: top, width: limit, height: drawnHeight + 1),
                        options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
                } else {
                    s.draw(at: CGPoint(x: x, y: top))
                }
            case 9:
                let (size, style, weight, design) = (f(), str(), str(), str())
                font = UI.textStyle(style, size: size, weight: weight, design: design, theme: theme).font
            case 10: ctx.setLineWidth(f())
            case 11:
                ctx.saveGState()
                stack.append((color, paint, font))
            case 12:
                if let top = stack.popLast() {
                    ctx.restoreGState()
                    (color, paint, font) = top
                }
            case 13: ctx.translateBy(x: f(), y: f())
            case 14: ctx.rotate(by: f())
            case 15: ctx.scaleBy(x: f(), y: f())
            case 16:
                let (blur, dx, dy) = (f(), f(), f())
                let c = readColor(theme)
                if blur <= 0 && dx == 0 && dy == 0 {
                    ctx.setShadow(offset: .zero, blur: 0, color: nil)
                } else {
                    let scale = ctx.ctm.a
                    ctx.setShadow(
                        offset: CGSize(width: dx * scale, height: -dy * scale), blur: blur * scale, color: c.cgColor)
                }
            case 17:
                let (x, y, size) = (f(), f(), f())
                let w = u8()
                let name = str()
                if Self.drawable(CGRect(x: x, y: y, width: size, height: size), ctx),
                    let img = Self.symbol(name, size, w, color)
                {
                    let s = img.size
                    img.draw(
                        in: CGRect(x: x - s.width / 2, y: y - s.height / 2, width: s.width, height: s.height),
                        from: .zero, operation: .sourceOver, fraction: color.alphaComponent > 0 ? 1 : 0,
                        respectFlipped: true, hints: nil)
                }
            case 19:
                let r = CGRect(x: f(), y: f(), width: f(), height: f())
                ctx.addPath(Self.rounded(r, f()))
                ctx.clip()
            case 21:
                let radial = u8() == 1
                let (angle, x, y) = (f(), f(), f())
                let from = readColor(theme)
                let to = readColor(theme)
                paint = Paint(radial: radial, angle: angle, x: x, y: y, from: from, to: to)
            case 22: ctx.setAlpha(f())
            case 23:
                let (on, off) = (f(), f())
                ctx.setLineDash(phase: 0, lengths: on > 0 ? [on, off] : [])
            case 25:
                let a = CGPoint(x: f(), y: f())
                let (c1, c2, b) = (CGPoint(x: f(), y: f()), CGPoint(x: f(), y: f()), CGPoint(x: f(), y: f()))
                let path = CGMutablePath()
                path.move(to: a)
                path.addCurve(to: b, control1: c1, control2: c2)
                stroke(path)
            case 26:
                let r = CGRect(x: f(), y: f(), width: f(), height: f())
                let radius = f()
                let clear = u8() == 1
                let tint = readColor(theme)
                glass.append(Glass(rect: r, radius: radius, clear: clear, tint: tint.alphaComponent > 0 ? tint : nil))
            case 27:
                let line = u8() == 1
                let (x, y, s) = (f(), f(), f())
                let path = Self.path(floats())
                ctx.saveGState()
                ctx.translateBy(x: x, y: y)
                ctx.scaleBy(x: s, y: s)
                paintPath(path, line)
                ctx.restoreGState()
            case 28:
                let r = CGRect(x: f(), y: f(), width: f(), height: f())
                let radius = f()
                let src = str()
                guard Self.drawable(r, ctx) else { break }
                let img = Icons.cached(src, size: max(r.width, r.height))
                if img == nil { Self.missed = true }
                if let img {
                    ctx.saveGState()
                    if radius > 0 {
                        ctx.addPath(Self.rounded(r, radius))
                        ctx.clip()
                    }
                    img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                    ctx.restoreGState()
                }
            case 29: ctx.setLineCap([CGLineCap.butt, .round, .square][min(Int(u8()), 2)])
            case 30: ctx.setLineJoin([CGLineJoin.miter, .round, .bevel][min(Int(u8()), 2)])
            default:
                i = n
            }
        }
        while stack.popLast() != nil { ctx.restoreGState() }
        return glass
    }

    nonisolated(unsafe) private static var symbols: [String: NSImage] = [:]
    nonisolated(unsafe) private(set) static var missed = false

    static func symbol(_ name: String, _ size: CGFloat, _ w: UInt8, _ color: NSColor) -> NSImage? {
        let key = "\(name)|\(size)|\(w)|\(color.description)"
        if let hit = symbols[key] { return hit }
        let weight: NSFont.Weight = [.regular, .medium, .semibold, .bold, .light, .heavy][min(Int(w), 5)]
        let config = NSImage.SymbolConfiguration(pointSize: size * 0.82, weight: weight).applying(
            .init(paletteColors: [color]))
        let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        if symbols.count > 400 { symbols.removeAll() }
        symbols[key] = img
        return img
    }

    static func drawable(_ r: CGRect, _ ctx: CGContext) -> Bool {
        guard r.size.width > 0, r.size.height > 0 else { return false }
        let d = r.applying(ctx.ctm)
        return d.minX.isFinite && d.minY.isFinite && d.width > 0 && d.height > 0
            && d.width <= 8192 && d.height <= 8192 && d.width * d.height <= 16_777_216
    }

    static func render(_ target: String, size: CGSize, dt: Double, theme: Theme, in ctx: CGContext) -> (
        glass: [Glass], more: Bool
    ) {
        var len = 0
        var more = false
        missed = false
        guard let p = zwei_draw(target, size.width, size.height, dt, &len, &more), len > 0 else { return ([], more) }
        var list = DisplayList(UnsafeRawPointer(p), len)
        return (list.draw(in: ctx, theme: theme), more)
    }
}

final class GlassPlates: NSView {
    private var panes: [NSGlassEffectView] = []
    private var plates: [NSView] = []
    private let container = NSGlassEffectContainerView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        container.frame = bounds
        container.autoresizingMask = [.width, .height]
        container.contentView = NSView(frame: bounds)
        container.contentView?.autoresizingMask = [.width, .height]
        addSubview(container)
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func place(_ glass: [DisplayList.Glass]) {
        guard let host = container.contentView else { return }
        let t = Theme.of(window)
        let solid = t.material == "solid"
        let want = solid ? 0 : glass.count
        while panes.count > want { panes.removeLast().removeFromSuperview() }
        while panes.count < want {
            let g = HoverGlass()
            host.addSubview(g)
            panes.append(g)
        }
        while plates.count > glass.count - want { plates.removeLast().removeFromSuperview() }
        while plates.count < glass.count - want {
            let v = NSView()
            v.wantsLayer = true
            host.addSubview(v)
            plates.append(v)
        }
        func frame(_ g: DisplayList.Glass) -> NSRect {
            host.isFlipped
                ? g.rect
                : NSRect(x: g.rect.minX, y: bounds.height - g.rect.maxY, width: g.rect.width, height: g.rect.height)
        }
        for (pane, g) in zip(panes, glass) {
            let r = frame(g)
            if pane.frame != r { pane.frame = r }
            if pane.cornerRadius != g.radius { pane.cornerRadius = g.radius }
            let style: NSGlassEffectView.Style = g.clear ? .clear : .regular
            if pane.style != style { pane.style = style }
            if pane.tintColor != g.tint { pane.tintColor = g.tint }
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for (plate, g) in zip(plates, glass) {
                plate.frame = frame(g)
                guard let l = plate.layer else { continue }
                l.cornerRadius = g.radius
                l.cornerCurve = .continuous
                l.backgroundColor = (g.tint ?? t.color("surface")).cgColor
                l.borderColor = t.line.cgColor
                l.borderWidth = 1
            }
        }
    }
}

final class CanvasView: NSView {
    var target: String
    var onEvent: (([String: Any]) -> Bool)?
    var wheel = false, trackDrag = false, keyboard = false
    var drops = false {
        didSet {
            guard oldValue != drops else { return }
            if drops { registerForDraggedTypes([.fileURL, .string, .URL]) } else { unregisterDraggedTypes() }
        }
    }
    weak var plates: GlassPlates?
    var animates = false { didSet { if animates != oldValue { updateLink() } } }
    private var link: CADisplayLink?
    private var last = CACurrentMediaTime()
    private var tracking: NSTrackingArea?

    private var bitmap: CGContext?
    private var drawn = CGSize.zero
    private var awaiting = false
    private var icons: NSObjectProtocol?

    init(target: String) {
        self.target = target
        super.init(frame: .zero)
        icons = NotificationCenter.default.addObserver(forName: Icons.didLoad, object: nil, queue: .main) {
            [weak self] _ in
            if self?.awaiting == true { self?.needsDisplay = true }
        }
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layerContentsPlacement = .topLeft
    }

    required init?(coder: NSCoder) { fatalError() }
    deinit { icons.map(NotificationCenter.default.removeObserver) }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { keyboard }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if newSize != drawn { needsDisplay = true }
    }

    override func layout() {
        super.layout()
        if bounds.size != drawn { needsDisplay = true }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        bitmap = nil
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        if let window {
            center.addObserver(
                self, selector: #selector(visibilityChanged), name: NSWindow.didChangeOcclusionStateNotification,
                object: window)
        } else {
            bitmap = nil
        }
        updateLink()
    }

    override func viewDidHide() {
        super.viewDidHide()
        bitmap = nil
        updateLink()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        needsDisplay = true
        updateLink()
    }

    @objc private func visibilityChanged(_ note: Notification) { updateLink() }

    private func updateLink() {
        let visible = !isHiddenOrHasHiddenAncestor && window?.occlusionState.contains(.visible) == true
        if animates, visible, link == nil {
            last = CACurrentMediaTime()
            link = displayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        } else if !animates || !visible {
            link?.invalidate()
            link = nil
        }
    }

    @objc private func tick() { needsDisplay = true }

    override func updateLayer() {
        guard let layer else { return }
        let size = bounds.size
        func clear() {
            bitmap = nil
            layer.contents = nil
            plates?.place([])
            animates = false
            awaiting = false
        }
        drawn = size
        let area = size.width * size.height
        guard size.width > 0, size.height > 0, area.isFinite, area > 0 else { return clear() }
        let scale = min(window?.backingScaleFactor ?? 2, 8192 / max(size.width, size.height), 4096 / sqrt(area))
        let pw = Int(size.width * scale), ph = Int(size.height * scale)
        guard pw > 0, ph > 0 else { return clear() }
        if bitmap?.width != pw || bitmap?.height != ph {
            bitmap = CGContext(
                data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
        }
        guard let ctx = bitmap else { return clear() }
        ctx.saveGState()
        ctx.clear(CGRect(x: 0, y: 0, width: pw, height: ph))
        ctx.translateBy(x: 0, y: CGFloat(ph))
        ctx.scaleBy(x: scale, y: -scale)
        let now = CACurrentMediaTime()
        let dt = min(0.1, now - last)
        last = now
        var result: (glass: [DisplayList.Glass], more: Bool) = ([], false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            result = DisplayList.render(target, size: size, dt: dt, theme: Theme.of(window), in: ctx)
        }
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
        layer.contentsScale = scale
        layer.contents = ctx.makeImage()
        plates?.place(result.glass)
        awaiting = DisplayList.missed
        animates = result.more
    }

    private func send(_ type: String, _ e: NSEvent, _ extra: [String: Any] = [:]) {
        let p = convert(e.locationInWindow, from: nil)
        var args: [String: Any] = [
            "type": type, "x": p.x, "y": p.y, "button": e.type == .rightMouseDown || e.type == .rightMouseUp ? 2 : 1,
        ]
        if [.leftMouseDown, .rightMouseDown, .leftMouseUp, .rightMouseUp].contains(e.type) {
            args["clicks"] = e.clickCount
        }
        let m = e.modifierFlags
        args["shift"] = m.contains(.shift)
        args["alt"] = m.contains(.option)
        args["cmd"] = m.contains(.command)
        args["ctrl"] = m.contains(.control)
        args.merge(extra) { _, b in b }
        _ = onEvent?(args)
        needsDisplay = true
    }

    override func mouseDown(with e: NSEvent) {
        if keyboard { window?.makeFirstResponder(self) }
        send("mousepressed", e)
    }
    override func mouseDragged(with e: NSEvent) {
        send("mousemoved", e, ["dx": e.deltaX, "dy": e.deltaY, "down": true])
    }
    override func mouseUp(with e: NSEvent) { send("mousereleased", e) }
    override func mouseMoved(with e: NSEvent) { send("mousemoved", e, ["dx": e.deltaX, "dy": e.deltaY]) }
    override func mouseExited(with e: NSEvent) { send("mouseleft", e) }
    override func scrollWheel(with e: NSEvent) {
        guard wheel else { return super.scrollWheel(with: e) }
        send(
            "wheelmoved", e, ["dx": e.scrollingDeltaX, "dy": e.scrollingDeltaY, "precise": e.hasPreciseScrollingDeltas])
    }
    override func magnify(with e: NSEvent) { send("zoomed", e, ["scale": 1 + e.magnification]) }

    override func rightMouseDown(with e: NSEvent) {
        if let menu = menu(for: e) {
            NSMenu.popUpContextMenu(menu, with: e, for: self)
        } else {
            send("mousepressed", e)
        }
    }

    override func keyDown(with e: NSEvent) {
        _ = onEvent?(["type": "keypressed", "key": Keys.chord(e), "text": e.characters ?? "", "repeat": e.isARepeat])
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        drops && sender.draggingSourceOperationMask.contains(.copy) ? .copy : []
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard drops, sender.draggingSourceOperationMask.contains(.copy) else { return [] }
        guard trackDrag else { return .copy }
        let p = convert(sender.draggingLocation, from: nil)
        let accepted = onEvent?(["type": "dragmoved", "x": p.x, "y": p.y]) == true
        needsDisplay = true
        return accepted ? .copy : []
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard drops else { return false }
        let p = convert(sender.draggingLocation, from: nil)
        var args = Drag.payload(sender.draggingPasteboard)
        guard !args.isEmpty else { return false }
        args["type"] = "dropped"
        args["x"] = p.x
        args["y"] = p.y
        needsDisplay = true
        return onEvent?(args) == true
    }
}
