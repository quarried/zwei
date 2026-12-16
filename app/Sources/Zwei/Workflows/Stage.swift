import AppKit

protocol Node: NSView {
    var kind: String { get }
    func apply(_ n: [String: Any], _ stage: StageView)
}

final class NodeBox {
    var id = 0
    var key = ""
    var width: NSLayoutConstraint?
    var height: NSLayoutConstraint?
    var declaredWidth: NSLayoutConstraint?
    var declaredHeight: NSLayoutConstraint?
    var hasMenu = false
}

private var boxKey = 0

extension NSView {
    var box: NodeBox {
        if let b = objc_getAssociatedObject(self, &boxKey) as? NodeBox { return b }
        let b = NodeBox()
        objc_setAssociatedObject(self, &boxKey, b, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return b
    }

    func pin(
        _ attr: NSLayoutConstraint.Attribute, _ value: CGFloat?,
        _ slot: ReferenceWritableKeyPath<NodeBox, NSLayoutConstraint?>
    ) {
        if let value {
            if let c = box[keyPath: slot] {
                c.constant = value
            } else {
                let c = NSLayoutConstraint(
                    item: self, attribute: attr, relatedBy: .equal, toItem: nil,
                    attribute: .notAnAttribute, multiplier: 1, constant: value)
                c.priority = .init(slot == \.declaredWidth || slot == \.declaredHeight ? 999 : 997)
                c.isActive = true
                box[keyPath: slot] = c
            }
        } else if let c = box[keyPath: slot] {
            c.isActive = false
            box[keyPath: slot] = nil
        }
    }
}

final class StageView: NSView {
    private(set) var app = 0
    private(set) var wantsEscape = false
    private var shortcuts = Set<String>()
    private var root: NSView?
    private var rendering = false
    private var size = NSSize(width: 480, height: 320)
    weak var focusCanvas: CanvasView?
    private weak var primaryButton: ButtonNode?
    private weak var initialFocus: NSView?
    var onClose: (() -> Void)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func show(view: [String: Any]) {
        let id = view.dict("data").int("app")
        guard id != 0 else { return clear() }
        if id != app {
            clear()
            app = id
        }
        render()
    }

    func show(app id: Int) {
        if id != app { clear() }
        app = id
        render()
    }

    func clear() {
        app = 0
        root?.removeFromSuperview()
        root = nil
        wantsEscape = false
        shortcuts.removeAll()
        focusCanvas = nil
        primaryButton = nil
        initialFocus = nil
    }

    func preferredSize(view: [String: Any]) -> NSSize {
        if app == 0 { show(view: view) }
        return size
    }

    func redraw() {
        render()
        repaint()
    }

    func repaint() {
        func walk(_ v: NSView) {
            if let c = v as? CanvasView { c.needsDisplay = true }
            v.subviews.forEach(walk)
        }
        walk(self)
    }

    func render() {
        guard app != 0, !rendering else { return }
        rendering = true
        defer { rendering = false }
        let owner = app
        let r = Core.dict("ui.render", ["app": owner])
        guard app == owner else {
            if app != 0 { DispatchQueue.main.async { [weak self] in self?.redraw() } }
            return
        }
        guard let tree = r["tree"] as? [String: Any] else { return clear() }
        wantsEscape = r.bool("escape")
        shortcuts = Set((r["shortcuts"] as? [String] ?? []).map(Keys.canon))
        primaryButton = nil
        let opening = root == nil
        initialFocus = nil
        let v = build(tree, reuse: root)
        if v !== root {
            root?.removeFromSuperview()
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: leadingAnchor),
                v.trailingAnchor.constraint(equalTo: trailingAnchor),
                v.topAnchor.constraint(equalTo: topAnchor), v.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            root = v
        }
        let w = r.num("w"), h = r.num("h")
        if w > 0, h <= 0, frame.width != CGFloat(w) {
            setFrameSize(NSSize(width: CGFloat(w), height: frame.height))
            layoutSubtreeIfNeeded()
        }
        let fit = h <= 0 || w <= 0 ? v.fittingSize : .zero
        let width = w > 0 ? CGFloat(w) : max(fit.width, 320)
        let height = h > 0 ? CGFloat(h) : (v as? ScrollNode)?.contentHeight(width: width) ?? fit.height
        size = NSSize(width: width, height: height)
        if let focused = focusCanvas,
            !focused.isDescendant(of: v) || focused.isHiddenOrHasHiddenAncestor
                || (focused.superview as? CanvasNode)?.keyboard != true
        {
            focusCanvas = nil
        }
        if focusCanvas == nil { focusCanvas = firstCanvas(v) }
        if let target = initialFocus ?? focusCanvas, target.isDescendant(of: v),
            opening || window?.firstResponder === self || window?.firstResponder === window
        {
            DispatchQueue.main.async { [weak self, weak target] in
                guard let self, let target, let window = self.window, target.window === window,
                    target.isDescendant(of: self), !target.isHiddenOrHasHiddenAncestor,
                    window.firstResponder === self || window.firstResponder === window
                else { return }
                window.makeFirstResponder(target)
            }
        }
    }

    private func firstCanvas(_ v: NSView) -> CanvasView? {
        guard !v.isHidden else { return nil }
        if let c = v as? CanvasNode, c.keyboard { return c.canvas }
        for s in v.subviews { if let c = firstCanvas(s) { return c } }
        return nil
    }

    @discardableResult
    func emit(_ sender: NSView, _ type: String, _ args: [String: Any] = [:]) -> Bool {
        guard sender.isDescendant(of: self) else { return false }
        return emit(sender.box.id, type, args)
    }

    @discardableResult
    private func emit(_ node: Int, _ type: String, _ args: [String: Any]) -> Bool {
        guard app != 0, !rendering else { return false }
        let owner = app
        var a = args
        a["app"] = owner
        a["node"] = node
        a["type"] = type
        let r = Core.dict("ui.event", a)
        guard app == owner else { return r.bool("handled") }
        if r.bool("close") {
            onClose?()
        } else if r.bool("popup"), let canvas = focusCanvas {
            return popMenu(in: canvas)
        } else if r["render"] as? Bool != false {
            render()
            if window === Launcher.shared.panel, Launcher.shared.visible { Launcher.shared.layout(animated: true) }
        }
        return r.bool("handled")
    }

    func isShortcut(_ chord: String, _ event: NSEvent) -> Bool {
        shortcuts.contains(chord) && !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
    }

    func key(_ chord: String, _ e: NSEvent) -> Bool {
        guard app != 0, !rendering, (window?.firstResponder as? NSTextView)?.hasMarkedText() != true else {
            return false
        }
        let shortcut = isShortcut(chord, e)
        if let r = window?.firstResponder as? NSView {
            if let editor = (r as? NSTextField)?.currentEditor() as? NSTextView, editor.hasMarkedText() { return false }
            if let choice = r as? SegmentedNode, choice.move(chord) { return true }
            if !shortcut {
                if let editor = r as? NSTextView, editor !== Launcher.shared.header.field.currentEditor() {
                    return false
                }
                if r is NSTextField { return false }
                if let c = r as? NSControl, c.isDescendant(of: self) { return false }
            }
        }
        let canvas = focusCanvas, owner = app
        let node = shortcut ? 0 : (canvas?.superview as? CanvasNode)?.box.id ?? 0
        let reply = Core.dict(
            "ui.event",
            [
                "app": app, "node": node, "type": "keypressed", "key": chord,
                "text": e.characters ?? "", "repeat": e.isARepeat,
            ])
        guard app == owner else { return true }
        if reply.bool("handled") {
            if reply.bool("render") { render() }
            canvas?.needsDisplay = true
            return true
        }
        if shortcut { return false }
        if chord == "enter", let button = primaryButton, button.isEnabled, !button.isHiddenOrHasHiddenAncestor {
            button.performClick(nil)
            return true
        }
        if chord == "cmd+k", let canvas { return popMenu(in: canvas) }
        return false
    }

    private func popMenu(in canvas: CanvasView) -> Bool {
        guard let host = canvas.superview as? CanvasNode, host.box.hasMenu else { return false }
        let id = host.box.id, owner = app
        let items = Core.dict("ui.event", ["app": app, "node": id, "type": "menu"]).list("menu")
        guard !items.isEmpty else { return false }
        Menus.popUp(items, in: canvas, at: NSPoint(x: canvas.bounds.midX, y: 12)) { [weak self] path in
            guard let self, self.app == owner else { return }
            self.emit(id, "menupick", ["path": path])
        }
        return true
    }

    private func canvasTarget(_ n: [String: Any]) -> String { "node:\(app):\(n.int("id"))" }

    private func make(_ kind: String, _ n: [String: Any]) -> NSView & Node {
        switch kind {
        case "vstack", "hstack": return StackNode(kind)
        case "wrap": return WrapNode()
        case "text": return TextNode()
        case "icon": return IconNode()
        case "button": return ButtonNode()
        case "toggle": return ToggleNode()
        case "slider": return SliderNode()
        case "segmented": return SegmentedNode()
        case "picker": return PickerNode()
        case "field": return FieldNode()
        case "editor": return EditorNode()
        case "pad": return PadNode()
        case "progress": return ProgressNode()
        case "divider": return DividerNode()
        case "spacer": return SpacerNode()
        case "card": return CardNode()
        case "scroll": return ScrollNode()
        case "canvas": return CanvasNode(target: canvasTarget(n))
        case "key": return KeyNode()
        case "color": return ColorNode()
        case "stepper": return StepperNode(duration: false)
        case "duration": return StepperNode(duration: true)
        default: return SpacerNode()
        }
    }

    func build(_ n: [String: Any], reuse: NSView?) -> NSView {
        let kind = n.str("t")
        let view: NSView & Node
        if let r = reuse as? (NSView & Node), r.kind == kind, r.box.key == n.str("key") {
            view = r
        } else {
            view = make(kind, n)
        }
        view.box.id = n.int("id")
        view.box.key = n.str("key")
        if let canvas = view as? CanvasNode { canvas.canvas.target = canvasTarget(n) }
        view.apply(n, self)
        if initialFocus == nil, n.bool("focus"), !n.bool("hidden"), n["enabled"] as? Bool != false {
            if let field = view as? FieldNode { initialFocus = field }
            if let editor = view as? EditorNode, n["editable"] as? Bool != false { initialFocus = editor.documentView }
        }
        if let button = view as? ButtonNode, button.isEnabled, !n.bool("hidden"), n.str("style") == "primary",
            primaryButton == nil
        {
            primaryButton = button
        }
        if let c = view as? Container {
            let old = c.children
            let kids = n.list("c")
            var keyed: [String: NSView] = [:]
            for child in old where !child.box.key.isEmpty { keyed[child.box.key] = child }
            let new = kids.enumerated().map { i, item in
                let key = item.str("key")
                let candidate = key.isEmpty ? (i < old.count ? old[i] : nil) : keyed.removeValue(forKey: key)
                return build(item, reuse: candidate)
            }
            if new.count != old.count || zip(new, old).contains(where: { $0 !== $1 }) { c.children = new }
        }
        (view as? FillColumn)?.fitColumns()
        view.pin(.width, (n["w"] as? NSNumber).map { CGFloat(min(max($0.doubleValue, 0), 4000)) }, \.declaredWidth)
        view.pin(.height, (n["h"] as? NSNumber).map { CGFloat(min(max($0.doubleValue, 0), 4000)) }, \.declaredHeight)
        view.isHidden = n.bool("hidden")
        view.toolTip = n.str("disabled").nilIfEmpty ?? n.str("tip").nilIfEmpty
        view.alphaValue = CGFloat(max(0, min(1, n.num("opacity", 1))))
        if view is NSControl && !(view is TextNode || view is ButtonNode) {
            view.setAccessibilityLabel(n.str("label").nilIfEmpty ?? n.str("placeholder").nilIfEmpty)
        }
        let grow = n.bool("grow")
        for o in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            view.setContentHuggingPriority(grow ? .init(1) : .init(n.str("t") == "spacer" ? 1 : 750), for: o)
        }
        view.box.hasMenu = n.bool("menu")
        return view
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        var v = window?.contentView?.hitTest(event.locationInWindow)
        while let cur = v, cur !== self {
            if cur.box.hasMenu {
                let id = cur.box.id, owner = app
                let items = Core.dict("ui.event", ["app": app, "node": id, "type": "menu"]).list("menu")
                return Menus.build(items) { [weak self] path in
                    guard let self, self.app == owner else { return }
                    self.emit(id, "menupick", ["path": path])
                }
            }
            v = cur.superview
        }
        return nil
    }
}

protocol Container: AnyObject {
    var children: [NSView] { get set }
}

private extension NSStackView {
    func reconcile(_ children: [NSView]) {
        let keep = Set(children.map(ObjectIdentifier.init))
        var current = arrangedSubviews.filter {
            if keep.contains(ObjectIdentifier($0)) { return true }
            removeArrangedSubview($0)
            $0.removeFromSuperview()
            return false
        }
        for (i, v) in children.enumerated() {
            if i < current.count, current[i] === v { continue }
            if let j = current[i...].firstIndex(where: { $0 === v }) {
                removeArrangedSubview(v)
                current.remove(at: j)
            }
            insertArrangedSubview(v, at: i)
            current.insert(v, at: i)
        }
    }
}

func insets(_ v: Any?) -> NSEdgeInsets {
    if let n = v as? NSNumber {
        let p = CGFloat(n.doubleValue)
        return NSEdgeInsets(top: p, left: p, bottom: p, right: p)
    }
    if let a = v as? [NSNumber] {
        let f = a.map { CGFloat($0.doubleValue) }
        if f.count == 2 { return NSEdgeInsets(top: f[0], left: f[1], bottom: f[0], right: f[1]) }
        if f.count == 4 { return NSEdgeInsets(top: f[0], left: f[1], bottom: f[2], right: f[3]) }
    }
    return NSEdgeInsets()
}

private protocol FillColumn: AnyObject {
    var columnStack: NSStackView { get }
    var fillsColumnWidth: Bool { get }
    var columnEdges: [NSLayoutConstraint] { get set }
}

private extension FillColumn {
    func fitColumns() {
        let stack = columnStack
        let children = stack.arrangedSubviews
        guard fillsColumnWidth else {
            if !columnEdges.isEmpty {
                NSLayoutConstraint.deactivate(columnEdges)
                columnEdges.removeAll()
            }
            return
        }
        let insets = stack.edgeInsets
        if columnEdges.count == children.count * 2
            && children.indices.allSatisfy({ columnEdges[$0 * 2].firstItem === children[$0] })
        {
            for i in children.indices {
                let left = columnEdges[i * 2], right = columnEdges[i * 2 + 1]
                let priority: NSLayoutConstraint.Priority =
                    children[i].box.width == nil && children[i].box.declaredWidth == nil ? .init(998) : .defaultLow
                if left.constant != insets.left { left.constant = insets.left }
                if right.constant != -insets.right { right.constant = -insets.right }
                if right.priority != priority { right.priority = priority }
            }
            return
        }
        NSLayoutConstraint.deactivate(columnEdges)
        columnEdges = children.flatMap { child in
            let leading = child.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: insets.left)
            let trailing = child.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -insets.right)
            leading.priority = .init(999)
            trailing.priority = child.box.width == nil && child.box.declaredWidth == nil ? .init(998) : .defaultLow
            return [leading, trailing]
        }
        NSLayoutConstraint.activate(columnEdges)
    }
}

final class StackNode: NSStackView, Node, Container, FillColumn {
    fileprivate var columnStack: NSStackView { self }
    fileprivate var columnEdges: [NSLayoutConstraint] = []
    fileprivate var fillsColumnWidth = false
    let kind: String

    init(_ kind: String) {
        self.kind = kind
        super.init(frame: .zero)
        orientation = kind == "vstack" ? .vertical : .horizontal
        distribution = .fill
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError() }

    var children: [NSView] {
        get { arrangedSubviews }
        set { reconcile(newValue) }
    }

    func apply(_ n: [String: Any], _ stage: StageView) {
        spacing = CGFloat(n.num("gap", 8))
        edgeInsets = insets(n["pad"])
        let vertical = orientation == .vertical
        fillsColumnWidth = vertical && n.str("align") == "fill"
        switch n.str("align") {
        case "center": alignment = vertical ? .centerX : .centerY
        case "end": alignment = vertical ? .trailing : .bottom
        case "fill": alignment = vertical ? .leading : .centerY
        case "baseline": alignment = .firstBaseline
        default: alignment = vertical ? .leading : .centerY
        }
        distribution = n.bool("equal") ? .fillEqually : .fill
    }
}

func wrappedFrames(_ sizes: [CGSize], width: CGFloat, gap: CGFloat, equal: Bool, sameHeight: Bool) -> [CGRect] {
    let widest = sizes.map(\.width).max() ?? 0
    let tallest = sizes.map(\.height).max() ?? 0
    var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
    return sizes.map { size in
        let w = min(equal ? widest : size.width, width), h = sameHeight ? tallest : size.height
        if x > 0, x + gap + w > width {
            y += line + gap
            x = 0
            line = 0
        }
        if x > 0 { x += gap }
        let rect = CGRect(x: x, y: y, width: w, height: h)
        x += w
        line = max(line, h)
        return rect
    }
}

final class WrapNode: NSView, Node, Container {
    let kind = "wrap"
    private var gap: CGFloat = 8
    private var pad = NSEdgeInsets()
    private var equal = false
    override var isFlipped: Bool { true }

    var children: [NSView] {
        get { subviews }
        set {
            subviews = newValue
            invalidateIntrinsicContentSize()
        }
    }

    func apply(_ n: [String: Any], _ stage: StageView) {
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.init(998), for: .vertical)
        gap = CGFloat(n.num("gap", 8))
        pad = insets(n["pad"])
        equal = n.bool("equal")
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    override func setFrameSize(_ size: NSSize) {
        let changed = size.width != bounds.width
        super.setFrameSize(size)
        if changed {
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
    }

    private func measure(place: Bool) -> NSSize {
        let views = subviews.filter { !$0.isHidden }
        let sizes = views.map { $0.fittingSize }
        let available = bounds.width > 0 ? max(1, bounds.width - pad.left - pad.right) : CGFloat.greatestFiniteMagnitude
        let frames = wrappedFrames(
            sizes, width: available, gap: gap, equal: equal,
            sameHeight: views.allSatisfy { $0 is ButtonNode })
        if place {
            for (view, frame) in zip(views, frames) { view.frame = frame.offsetBy(dx: pad.left, dy: pad.top) }
        }
        return NSSize(
            width: (frames.map(\.maxX).max() ?? 0) + pad.left + pad.right,
            height: (frames.map(\.maxY).max() ?? 0) + pad.top + pad.bottom)
    }

    override var intrinsicContentSize: NSSize { measure(place: false) }

    override func layout() {
        super.layout()
        _ = measure(place: true)
    }
}

final class TextNode: NSTextField, Node {
    let kind = "text"

    init() {
        super.init(frame: .zero)
        isEditable = false
        isBordered = false
        drawsBackground = false
        lineBreakMode = .byTruncatingTail
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.init(400), for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(_ n: [String: Any], _ stage: StageView) {
        let t = Theme.of(stage.window)
        let style = UI.textStyle(
            n.str("style"), size: CGFloat(n.num("size")), weight: n.str("weight"), design: n.str("design"), theme: t)
        font = style.font
        textColor = n.str("color").isEmpty ? style.color : t.color(n.str("color"))
        stringValue = n.str("text")
        isSelectable = n.bool("selectable")
        let lines = n.int("lines", 1)
        maximumNumberOfLines = lines
        lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
        cell?.wraps = lines != 1
        cell?.isScrollable = lines == 1
        preferredMaxLayoutWidth = lines == 1 ? 0 : CGFloat(n.num("w", 680))
        if lines != 1 { setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        switch n.str("align") {
        case "center": alignment = .center
        case "right": alignment = .right
        default: alignment = .left
        }
    }
}

final class IconNode: NSImageView, Node {
    let kind = "icon"

    func apply(_ n: [String: Any], _ stage: StageView) {
        let size = CGFloat(n.num("size", 18))
        image = Icons.image(n.str("icon"), size: size)
        imageScaling = .scaleProportionallyUpOrDown
        contentTintColor =
            n.str("color").isEmpty ? Theme.of(stage.window).dim : Theme.of(stage.window).color(n.str("color"))
        pin(.width, size, \.width)
        pin(.height, size, \.height)
    }
}

final class ButtonNode: NSButton, Node {
    let kind = "button"
    weak var stage: StageView?

    func apply(_ n: [String: Any], _ stage: StageView) {
        self.stage = stage
        title = n.str("title")
        cell?.wraps = false
        cell?.usesSingleLineMode = true
        cell?.lineBreakMode = .byTruncatingTail
        let style = n.str("style")
        keyEquivalent = style == "primary" ? "\r" : ""
        bezelColor = style == "primary" ? Theme.of(stage.window).accent : nil
        contentTintColor = nil
        controlSize = n.str("size") == "small" ? .small : n.str("size") == "large" ? .large : .regular
        if style == "plain" || style == "icon" {
            isBordered = false
            contentTintColor =
                n.str("color").isEmpty ? Theme.of(stage.window).dim : Theme.of(stage.window).color(n.str("color"))
        } else {
            isBordered = true
            bezelStyle = style == "push" || Theme.of(stage.window).material == "solid" ? .push : .glass
        }
        image = Icons.image(n.str("icon"), size: CGFloat(n.num("icon_size", 16)))
        if title.isEmpty, isBordered { contentTintColor = Theme.of(stage.window).text }
        imagePosition = title.isEmpty ? .imageOnly : (image == nil ? .noImage : .imageLeading)
        setAccessibilityLabel(n.str("label").nilIfEmpty ?? (title.isEmpty ? n.str("tip").nilIfEmpty : nil))
        isEnabled = !n.bool("disabled") && n.str("disabled").isEmpty && n["enabled"] as? Bool != false
        target = self
        action = #selector(clicked)
    }

    @objc private func clicked() { stage?.emit(self, "click") }
}

final class ToggleNode: NSSwitch, Node {
    let kind = "toggle"
    weak var stage: StageView?

    func apply(_ n: [String: Any], _ stage: StageView) {
        self.stage = stage
        controlSize = n.str("size") == "regular" ? .regular : .small
        state = n.bool("value") ? .on : .off
        isEnabled = n["enabled"] as? Bool != false
        target = self
        action = #selector(changed)
    }

    @objc private func changed() { stage?.emit(self, "change", ["value": state == .on]) }
}

final class SliderNode: NSSlider, Node {
    let kind = "slider"
    weak var stage: StageView?
    private var step = 0.0

    func apply(_ n: [String: Any], _ stage: StageView) {
        self.stage = stage
        minValue = n.num("min", 0)
        maxValue = max(minValue, n.num("max", 1))
        step = n.num("step")
        altIncrementValue = max(0, step)
        if window?.firstResponder !== self || NSEvent.pressedMouseButtons == 0 { doubleValue = n.num("value") }
        isContinuous = true
        controlSize = .small
        isEnabled = n["enabled"] as? Bool != false
        target = self
        action = #selector(changed)
    }

    @objc private func changed() {
        if step > 0 {
            let value = minValue + ((doubleValue - minValue) / step).rounded() * step
            doubleValue = min(max(value, minValue), maxValue)
        }
        stage?.emit(self, "change", ["value": doubleValue])
    }
}

final class SegmentedNode: NSSegmentedControl, Node {
    let kind = "segmented"
    weak var stage: StageView?
    private var options: [String] = []
    private var labels: [String] = []

    func apply(_ n: [String: Any], _ stage: StageView) {
        self.stage = stage
        let opts = n["options"] as? [String] ?? []
        let titles = n["choice_titles"] as? [String: String] ?? [:]
        let shown = opts.map { titles[$0] ?? $0 }
        if opts != options || shown != labels {
            options = opts
            labels = shown
            segmentCount = opts.count
            for (i, o) in shown.enumerated() { setLabel(o, forSegment: i) }
        }
        trackingMode = .selectOne
        segmentStyle = .automatic
        controlSize = n.str("size") == "regular" ? .regular : .small
        selectedSegment = opts.firstIndex(of: n.str("value")) ?? -1
        isEnabled = n["enabled"] as? Bool != false
        target = self
        action = #selector(changed)
    }

    override var acceptsFirstResponder: Bool { isEnabled }

    func move(_ chord: String) -> Bool {
        guard isEnabled, !options.isEmpty, chord == "left" || chord == "right" else { return false }
        let next = min(max(selectedSegment + (chord == "right" ? 1 : -1), 0), options.count - 1)
        if selectedSegment != next {
            selectedSegment = next
            changed()
        }
        return true
    }

    @objc private func changed() {
        guard selectedSegment >= 0, selectedSegment < options.count else { return }
        stage?.emit(self, "change", ["value": options[selectedSegment]])
    }
}

final class PickerNode: NSPopUpButton, Node {
    let kind = "picker"
    weak var stage: StageView?
    private var options: [String] = []
    private var labels: [String] = []

    func apply(_ n: [String: Any], _ stage: StageView) {
        self.stage = stage
        let opts = n["options"] as? [String] ?? []
        let titles = n["choice_titles"] as? [String: String] ?? [:]
        let shown = opts.map { titles[$0] ?? $0 }
        if opts != options || shown != labels {
            options = opts
            labels = shown
            removeAllItems()
            addItems(withTitles: opts)
            for (index, title) in shown.enumerated() { item(at: index)?.title = title }
        }
        controlSize = .small
        selectItem(at: opts.firstIndex(of: n.str("value")) ?? -1)
        isEnabled = n["enabled"] as? Bool != false
        target = self
        action = #selector(changed)
    }

    @objc private func changed() {
        guard options.indices.contains(indexOfSelectedItem) else { return }
        stage?.emit(self, "change", ["value": options[indexOfSelectedItem]])
    }
}

final class FieldNode: NSTextField, Node, NSTextFieldDelegate {
    let kind = "field"
    weak var stage: StageView?
    private var submitOnReturn = false
    private var previous = ""

    func apply(_ n: [String: Any], _ stage: StageView) {
        self.stage = stage
        delegate = self
        submitOnReturn = n.bool("submit_on_return")
        let value = n.str("value")
        if let editor = currentEditor() as? NSTextView {
            if value != previous, value != editor.string, !editor.hasMarkedText() {
                editor.string = value
                editor.setSelectedRange(NSRange(location: value.utf16.count, length: 0))
            }
        } else if value != stringValue {
            stringValue = value
        }
        previous = value
        placeholderString = n.str("placeholder")
        controlSize = n.str("size") == "regular" ? .regular : .small
        font = UI.textStyle(n.bool("mono") ? "mono" : "").font
        bezelStyle = .roundedBezel
        isEnabled = n["enabled"] as? Bool != false
        setContentHuggingPriority(.init(200), for: .horizontal)
    }

    func controlTextDidChange(_ obj: Notification) {
        guard (currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        stage?.emit(self, "change", ["value": stringValue])
    }
    func controlTextDidEndEditing(_ obj: Notification) {
        if submitOnReturn, (obj.userInfo?["NSTextMovement"] as? NSNumber)?.intValue != NSTextMovement.return.rawValue {
            return
        }
        stage?.emit(self, "submit", ["value": stringValue])
    }
}

final class EditorNode: NSScrollView, Node, NSTextViewDelegate {
    let kind = "editor"
    weak var stage: StageView?
    private let text = NSTextView(usingTextLayoutManager: false)
    private var previous = ""

    init() {
        super.init(frame: .zero)
        text.isRichText = false
        text.font = UI.textStyle("mono").font
        text.drawsBackground = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.textContainerInset = NSSize(width: 10, height: 10)
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        text.allowsUndo = true
        text.delegate = self
        documentView = text
        drawsBackground = false
        hasVerticalScroller = true
        scrollerStyle = .overlay
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(_ n: [String: Any], _ stage: StageView) {
        self.stage = stage
        text.isEditable = n["editable"] as? Bool != false && n["enabled"] as? Bool != false
        text.setAccessibilityLabel(n.str("label").nilIfEmpty)
        let value = n.str("value")
        if window?.firstResponder !== text || !text.isEditable || value != previous, !text.hasMarkedText(),
            text.string != value
        {
            text.string = value
        }
        previous = value
    }

    func textDidChange(_ notification: Notification) {
        if !text.hasMarkedText() { stage?.emit(self, "change", ["value": text.string]) }
    }
}

final class ProgressNode: NSProgressIndicator, Node {
    let kind = "progress"

    func apply(_ n: [String: Any], _ stage: StageView) {
        style = n.bool("ring") ? .spinning : .bar
        controlSize = .small
        isIndeterminate = n["value"] == nil
        minValue = 0
        maxValue = 1
        doubleValue = n.num("value")
        if isIndeterminate && !n.bool("hidden") { startAnimation(nil) } else { stopAnimation(nil) }
    }
}

final class DividerNode: NSBox, Node {
    let kind = "divider"
    func apply(_ n: [String: Any], _ stage: StageView) {
        boxType = .custom
        borderWidth = 0
        fillColor = Theme.of(stage.window).hair
    }

    override var intrinsicContentSize: NSSize {
        (superview as? NSStackView)?.orientation == .horizontal
            ? NSSize(width: 1, height: NSView.noIntrinsicMetric) : NSSize(width: NSView.noIntrinsicMetric, height: 1)
    }
}

final class SpacerNode: NSView, Node {
    let kind = "spacer"
    func apply(_ n: [String: Any], _ stage: StageView) {}
    override var intrinsicContentSize: NSSize { NSSize(width: 0, height: 0) }
}

final class CardNode: NSView, Node, Container, FillColumn {
    fileprivate var columnStack: NSStackView { inner }
    fileprivate var columnEdges: [NSLayoutConstraint] = []
    fileprivate var fillsColumnWidth = false
    let kind = "card"
    private var surface: NSView?
    private let inner = NSStackView()
    private var style = ""
    private var tint = ""

    var children: [NSView] {
        get { inner.arrangedSubviews }
        set { inner.reconcile(newValue) }
    }

    func apply(_ n: [String: Any], _ stage: StageView) {
        let t = Theme.of(stage.window)
        var s = n.str("style").isEmpty ? "fill" : n.str("style")
        if s == "glass" || s == "clear", t.material == "solid" { s = "fill" }
        let radius = CGFloat(n.num("radius", 12))
        if s != style || surface == nil {
            style = s
            surface?.removeFromSuperview()
            inner.removeFromSuperview()
            inner.translatesAutoresizingMaskIntoConstraints = false
            let host: NSView
            let content = NSView()
            if s == "glass" || s == "clear" {
                let glass = HoverGlass()
                glass.style = s == "clear" ? .clear : .regular
                glass.contentView = content
                host = glass
            } else {
                content.wantsLayer = true
                host = content
            }
            content.addSubview(inner)
            NSLayoutConstraint.activate([
                inner.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                inner.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                inner.topAnchor.constraint(equalTo: content.topAnchor),
                inner.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            ])
            host.translatesAutoresizingMaskIntoConstraints = false
            addSubview(host)
            NSLayoutConstraint.activate([
                host.leadingAnchor.constraint(equalTo: leadingAnchor),
                host.trailingAnchor.constraint(equalTo: trailingAnchor),
                host.topAnchor.constraint(equalTo: topAnchor), host.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            surface = host
        }
        if let g = surface as? NSGlassEffectView {
            g.cornerRadius = radius
        } else if let l = surface?.layer {
            l.cornerRadius = radius
            l.cornerCurve = .continuous
        }
        tint = n.str("color")
        paint()
        let axis = n.str("axis")
        inner.orientation = axis == "horizontal" || axis == "h" ? .horizontal : .vertical
        fillsColumnWidth = inner.orientation == .vertical && n.str("align") == "fill"
        if inner.orientation == .vertical {
            switch n.str("align") {
            case "center": inner.alignment = .centerX
            case "end": inner.alignment = .trailing
            case "fill": inner.alignment = .leading
            default: inner.alignment = .leading
            }
        } else {
            inner.alignment = .centerY
        }
        inner.spacing = CGFloat(n.num("gap", 8))
        inner.edgeInsets = insets(n["pad"] ?? NSNumber(value: 12))
    }

    private func paint() {
        guard let l = surface?.layer, !(surface is NSGlassEffectView) else { return }
        let t = Theme.of(window)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            l.backgroundColor = (tint.isEmpty ? t.color(style == "plain" ? "clear" : "surface") : t.color(tint)).cgColor
            l.borderColor = t.line.cgColor
            l.borderWidth = style != "plain" && t.material == "solid" && tint.isEmpty ? px : 0
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }
}

final class ScrollNode: NSScrollView, Node, Container {
    let kind = "scroll"
    private let inner = FlippedStack()
    private var fillWidths: [NSLayoutConstraint] = []

    init() {
        super.init(frame: .zero)
        inner.orientation = .vertical
        inner.alignment = .width
        inner.translatesAutoresizingMaskIntoConstraints = false
        documentView = inner
        drawsBackground = false
        hasVerticalScroller = true
        scrollerStyle = .overlay
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            inner.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            inner.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            inner.topAnchor.constraint(equalTo: contentView.topAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func contentHeight(width: CGFloat) -> CGFloat {
        setFrameSize(NSSize(width: width, height: max(1, frame.height)))
        layoutSubtreeIfNeeded()
        inner.layoutSubtreeIfNeeded()
        return ceil(inner.fittingSize.height)
    }

    var children: [NSView] {
        get { inner.arrangedSubviews }
        set {
            NSLayoutConstraint.deactivate(fillWidths)
            inner.reconcile(newValue)
            let pad = inner.edgeInsets.left + inner.edgeInsets.right
            fillWidths = newValue.map { $0.widthAnchor.constraint(equalTo: inner.widthAnchor, constant: -pad) }
            NSLayoutConstraint.activate(fillWidths)
        }
    }

    func apply(_ n: [String: Any], _ stage: StageView) {
        inner.spacing = CGFloat(n.num("gap", 8))
        inner.edgeInsets = insets(n["pad"])
        let padding = inner.edgeInsets.left + inner.edgeInsets.right
        for constraint in fillWidths where constraint.constant != -padding { constraint.constant = -padding }
    }
}

final class FlippedStack: NSStackView {
    override var isFlipped: Bool { true }
}

final class CanvasNode: NSView, Node {
    let kind = "canvas"
    let canvas: CanvasView
    private(set) var keyboard = false
    let plates = GlassPlates(frame: .zero)
    weak var stage: StageView?

    init(target: String) {
        canvas = CanvasView(target: target)
        super.init(frame: .zero)
        for v in [plates, canvas] as [NSView] {
            v.frame = bounds
            v.autoresizingMask = [.width, .height]
            addSubview(v)
        }
        canvas.plates = plates
        translatesAutoresizingMaskIntoConstraints = false
        canvas.onEvent = { [weak self] args in
            guard let self, let stage = self.stage else { return false }
            if self.keyboard, args.str("type") == "mousepressed" { stage.focusCanvas = self.canvas }
            return stage.emit(self, args.str("type"), args)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(_ n: [String: Any], _ stage: StageView) {
        self.stage = stage
        let enabled = n["enabled"] as? Bool != false
        canvas.animates = enabled && n.bool("animate")
        canvas.drops = enabled && n.bool("drops")
        canvas.trackDrag = enabled && n.bool("drag")
        canvas.wheel = enabled && n.bool("wheel")
        canvas.needsDisplay = true
        keyboard = enabled && (n.bool("keyboard") || n.bool("focus"))
        canvas.keyboard = keyboard
        if keyboard && n.bool("focus") { stage.focusCanvas = canvas }
    }

    override func menu(for event: NSEvent) -> NSMenu? { stage?.menu(for: event) }
}

final class KeyNode: NSButton, Node {
    let kind = "key"
    weak var stage: StageView?
    private var recording = false
    private var monitor: Any?
    private var resign: NSObjectProtocol?
    private var chord = ""

    func apply(_ n: [String: Any], _ stage: StageView) {
        self.stage = stage
        chord = n.str("value")
        isEnabled = n["enabled"] as? Bool != false
        if recording && (!isEnabled || n.bool("hidden")) { stop() }
        bezelStyle = Theme.of(stage.window).material == "solid" ? .push : .glass
        controlSize = .small
        target = self
        action = #selector(toggle)
        refresh()
    }

    private func refresh() {
        title = recording ? "Type shortcut" : (chord.isEmpty ? "None" : Keys.display(chord))
    }

    @objc private func toggle() {
        if recording { return stop() }
        guard let window else { return }
        recording = true
        refresh()
        Hotkeys.suspended = true
        Switcher.shared.suspendCapture(true)
        resign = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            self?.stop()
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let window = self.window, e.window === window else { return e }
            let c = Keys.chord(e)
            self.stop()
            if c == "escape" { return nil }
            self.chord = c == "delete" ? "" : c
            self.refresh()
            self.stage?.emit(self, "change", ["value": self.chord])
            return nil
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if recording, newWindow !== window { stop() }
    }

    override func viewDidHide() {
        super.viewDidHide()
        if recording { stop() }
    }

    private func stop() {
        if recording {
            Hotkeys.suspended = false
            Switcher.shared.suspendCapture(false)
        }
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        resign.map(NotificationCenter.default.removeObserver)
        resign = nil
        refresh()
    }
}

final class ColorNode: NSColorWell, Node {
    let kind = "color"
    weak var stage: StageView?

    func apply(_ n: [String: Any], _ stage: StageView) {
        self.stage = stage
        colorWellStyle = .minimal
        isEnabled = n["enabled"] as? Bool != false
        if isActive && (!isEnabled || n.bool("hidden")) { deactivate() }
        if !isActive { color = NSColor(hex: n.str("value")) ?? Theme.of(stage.window).accent }
        target = self
        action = #selector(changed)
        pin(.width, 38, \.width)
        pin(.height, 22, \.height)
    }

    @objc private func changed() {
        guard isEnabled, let c = color.usingColorSpace(.sRGB) else { return }
        func channel(_ value: CGFloat) -> Int { Int((max(0, min(1, value)) * 255).rounded()) }
        let hex = String(
            format: "#%02x%02x%02x", channel(c.redComponent), channel(c.greenComponent), channel(c.blueComponent))
        stage?.emit(self, "change", ["value": hex])
    }

    override func viewDidHide() {
        super.viewDidHide()
        if isActive { deactivate() }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if isActive && newWindow !== window { deactivate() }
        super.viewWillMove(toWindow: newWindow)
    }
}

final class StepperNode: NSStackView, Node, NSTextFieldDelegate {
    let kind: String
    weak var stage: StageView?
    var changed: ((Double) -> Void)?
    private let field = NSTextField()
    private let stepper = NSStepper()
    private let unit = NSTextField(labelWithString: "")
    private let isDuration: Bool
    private var value: Double = 0
    private var integer = true
    private var lo: Double = 0
    private var hi: Double = 1e9
    private var inc: Double = 1

    init(duration: Bool) {
        isDuration = duration
        kind = duration ? "duration" : "stepper"
        super.init(frame: .zero)
        orientation = .horizontal
        spacing = 6
        field.alignment = .right
        field.controlSize = .regular
        field.bezelStyle = .roundedBezel
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: duration ? 84 : 64).isActive = true
        unit.textColor = Theme.of(window).dim
        stepper.target = self
        stepper.action = #selector(stepped)
        stepper.valueWraps = false
        stepper.autorepeat = true
        stepper.minValue = -1
        stepper.maxValue = 1
        stepper.increment = 1
        addArrangedSubview(field)
        addArrangedSubview(unit)
        addArrangedSubview(stepper)
    }

    required init?(coder: NSCoder) { fatalError() }

    static func format(_ s: Double) -> String {
        let s = s.isFinite ? Int(min(max(s.rounded(), -1e15), 1e15)) : 0
        var out: [String] = []
        if s >= 3600 { out.append("\(s / 3600)h") }
        if s % 3600 >= 60 { out.append("\(s % 3600 / 60)m") }
        if s % 60 > 0 || out.isEmpty { out.append("\(s % 60)s") }
        return out.joined(separator: " ")
    }

    static func parse(_ text: String) -> Double? {
        let t = text.lowercased().replacingOccurrences(of: " ", with: "")
        guard !t.isEmpty else { return nil }
        if let n = Double(t), n.isFinite { return n * 60 }
        if t.contains(":") {
            let parts = t.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]),
                minutes.isFinite, seconds.isFinite, minutes >= 0, (0..<60).contains(seconds)
            else { return nil }
            return minutes * 60 + seconds
        }
        var total = 0.0, num = ""
        for c in t {
            if c.isNumber || c == "." {
                num.append(c)
                continue
            }
            guard let n = Double(num) else { return nil }
            switch c {
            case "h": total += n * 3600
            case "m": total += n * 60
            case "s": total += n
            case "d": total += n * 86400
            case "w": total += n * 604800
            default: return nil
            }
            num = ""
        }
        return num.isEmpty && total.isFinite ? total : nil
    }

    private var stepSize: Double {
        inc > 0 ? inc : Self.durationStep(value)
    }

    static func durationStep(_ value: Double) -> Double {
        value >= 3600 ? 900 : value >= 60 || value == 0 ? 60 : 5
    }

    private var formatted: String {
        isDuration
            ? Self.format(value)
            : (integer && abs(value) < 1e15 ? String(Int(value.rounded())) : String(format: "%g", value))
    }

    private func show() { field.stringValue = formatted }

    func apply(_ n: [String: Any], _ stage: StageView) {
        self.stage = stage
        configure(n)
    }

    func configure(_ n: [String: Any]) {
        lo = n.num("min", isDuration ? 0 : -1e9)
        hi = max(lo, n.num("max", 1e9))
        inc = max(n.num("step", isDuration ? 0 : 1), isDuration ? 0 : 0.0001)
        integer = n.bool("integer", inc == inc.rounded() && lo == lo.rounded() && hi == hi.rounded())
        unit.stringValue = n.str("unit")
        unit.isHidden = unit.stringValue.isEmpty
        let label = n.str("accessibilityLabel").nilIfEmpty ?? n.str("label").nilIfEmpty
        field.setAccessibilityLabel(label)
        stepper.setAccessibilityLabel(label)
        let enabled = n["enabled"] as? Bool != false
        field.isEnabled = enabled
        stepper.isEnabled = enabled
        if field.currentEditor() == nil {
            value = n.num("value")
            show()
        }
    }

    private func commit(_ v: Double) {
        guard v.isFinite else {
            show()
            return
        }
        value = min(max(integer && !isDuration ? v.rounded() : v, lo), hi)
        show()
        if let changed { changed(value) } else { stage?.emit(self, "change", ["value": value]) }
    }

    private func step(_ direction: Double) {
        let raw = (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
        if let parsed = isDuration ? Self.parse(raw) : Double(raw), parsed.isFinite { value = parsed }
        commit(value + direction * stepSize)
        if let editor = field.currentEditor() as? NSTextView {
            editor.string = formatted
            editor.selectAll(nil)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        if selector == #selector(NSResponder.moveUp(_:)) {
            step(1)
            return true
        }
        if selector == #selector(NSResponder.moveDown(_:)) {
            step(-1)
            return true
        }
        return false
    }

    @objc private func stepped() {
        let up = stepper.doubleValue > 0
        stepper.doubleValue = 0
        step(up ? 1 : -1)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        let parsed = isDuration ? Self.parse(field.stringValue) : Double(field.stringValue)
        if let p = parsed { commit(p) } else { show() }
    }
}
