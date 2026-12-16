import AppKit

final class WorkflowPane: NSObject, NSWindowDelegate {
    enum Position: String {
        case left, right, floating, hidden

        var symbol: String {
            switch self {
            case .left: return "sidebar.left"
            case .right: return "sidebar.right"
            case .floating: return "macwindow.on.rectangle"
            case .hidden: return "eye.slash"
            }
        }
    }
    let title: String
    var moved: ((Position) -> Void)?
    var shouldMove: (() -> Bool)?
    private let name: String
    private let width: CGFloat
    private let split: NSSplitViewController
    private weak var owner: NSWindow?
    private let controller = NSViewController()
    private let header: PaneHeader
    private var item: NSSplitViewItem?
    private var panel: NSPanel?
    private var monitor: Any?
    private var available = false
    private(set) var position: Position

    init(
        _ title: String, _ view: NSView, width: CGFloat, initial: Position, split: NSSplitViewController,
        owner: NSWindow
    ) {
        self.title = title
        self.name = "zwei.flows.pane." + title.lowercased()
        self.width = width
        self.split = split
        self.owner = owner
        self.position = UserDefaults.standard.string(forKey: name).flatMap(Position.init(rawValue:)) ?? initial
        header = PaneHeader(title)
        super.init()
        let host = NSView()
        controller.view = host
        host.addSubview(header)
        host.addSubview(view)
        header.translatesAutoresizingMaskIntoConstraints = false
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            header.topAnchor.constraint(equalTo: host.safeAreaLayoutGuide.topAnchor),
            header.heightAnchor.constraint(equalToConstant: 30),
            view.topAnchor.constraint(equalTo: header.bottomAnchor),
            view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
        ])
        header.pane = self
        let nc = NotificationCenter.default
        nc.addObserver(
            self, selector: #selector(resized), name: NSSplitView.didResizeSubviewsNotification, object: split.splitView
        )
        nc.addObserver(self, selector: #selector(windowResized), name: NSWindow.didResizeNotification, object: owner)
    }

    private static let minWidth: CGFloat = 200
    private var maxWidth: CGFloat { max(Self.minWidth, min(420, ((owner?.frame.width ?? 0) * 0.4).rounded())) }
    private var widthKey: String { name + ".width" }

    private var saveWidth: DispatchWorkItem?

    @objc private func resized() {
        guard let item, !item.isCollapsed else { return }
        let w = controller.view.frame.width
        guard w >= Self.minWidth else { return }
        saveWidth?.cancel()
        let work = DispatchWorkItem { [widthKey] in UserDefaults.standard.set(Double(w), forKey: widthKey) }
        saveWidth = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    @objc private func windowResized() { item?.maximumThickness = maxWidth }

    var menu: NSMenu {
        let m = NSMenu(title: title)
        for (p, label) in [
            (Position.left, "Dock Left"), (.right, "Dock Right"), (.floating, "Float"), (.hidden, "Hide"),
        ] {
            let i = m.addItem(withTitle: label, action: #selector(choose(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = p.rawValue
            i.image = NSImage(systemSymbolName: p.symbol, accessibilityDescription: nil)
            i.state = p == position ? .on : .off
        }
        return m
    }

    @objc private func choose(_ sender: NSMenuItem) {
        if let s = sender.representedObject as? String, let p = Position(rawValue: s) { move(p) }
    }

    func setAvailable(_ value: Bool) {
        guard available != value else { return }
        available = value
        place()
    }

    func move(_ p: Position) {
        guard p != position, shouldMove?() != false else { return }
        position = p
        moved?(p)
        UserDefaults.standard.set(p.rawValue, forKey: name)
        place()
    }

    private func place() {
        if let item {
            resized()
            split.removeSplitViewItem(item)
            self.item = nil
        }
        let restoreKey = panel?.isKeyWindow == true && NSApp.isActive
        let responder = panel?.firstResponder as? NSView
        if let panel {
            owner?.removeChildWindow(panel)
            panel.orderOut(nil)
            panel.contentViewController = nil
        }
        guard let owner else { return }
        defer {
            if restoreKey, position != .floating || !available {
                owner.makeKey()
                if let responder, responder.window === owner {
                    owner.makeFirstResponder(responder)
                } else if let initial = owner.initialFirstResponder {
                    owner.makeFirstResponder(initial)
                }
            }
        }
        guard available else { return }
        switch position {
        case .hidden: break
        case .floating:
            let p =
                panel
                ?? NSPanel(
                    contentRect: NSRect(x: owner.frame.minX + 60, y: owner.frame.midY - 160, width: width, height: 360),
                    styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
            if panel == nil {
                p.title = title
                p.delegate = self
                p.isReleasedWhenClosed = false
                p.minSize = NSSize(width: 155, height: 135)
                p.setFrameAutosaveName(name)
                panel = p
            }
            if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(p.frame) }) {
                p.setFrameOrigin(NSPoint(x: owner.frame.minX + 60, y: owner.frame.midY - 160))
            }
            p.contentViewController = controller
            owner.addChildWindow(p, ordered: .above)
            p.orderFront(nil)
        case .left, .right:
            let i = NSSplitViewItem(viewController: controller)
            i.minimumThickness = Self.minWidth
            i.maximumThickness = maxWidth
            i.holdingPriority = .init(255)
            let saved = CGFloat(UserDefaults.standard.double(forKey: widthKey))
            i.preferredThicknessFraction =
                min(maxWidth, max(Self.minWidth, saved > 0 ? saved : width)) / max(480, split.splitView.bounds.width)
            item = i
            let index = position == .left ? min(1, split.splitViewItems.count) : split.splitViewItems.count
            split.insertSplitViewItem(i, at: index)
        }
        header.refresh()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        move(.hidden)
        return false
    }

    func drag() {
        guard monitor == nil, let owner else { return }
        let current = NSEvent.mouseLocation
        if position != .floating {
            move(.floating)
            panel?.setFrameTopLeftPoint(NSPoint(x: current.x - 50, y: current.y + 35))
        }
        guard let panel else { return }
        let origin = panel.frame.origin
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) {
            [weak self, weak panel, weak owner] e in
            guard let self else { return e }
            guard let panel, let owner else {
                self.stopDrag()
                return e
            }
            let pt = NSEvent.mouseLocation
            if e.type == .leftMouseUp {
                self.stopDrag()
                let frame = owner.frame
                if pt.y >= frame.minY, pt.y <= frame.maxY {
                    if abs(pt.x - frame.minX) < min(72, frame.width * 0.12) {
                        self.move(.left)
                    } else if abs(pt.x - frame.maxX) < min(72, frame.width * 0.12) {
                        self.move(.right)
                    }
                }
            } else {
                panel.setFrameOrigin(NSPoint(x: origin.x + pt.x - current.x, y: origin.y + pt.y - current.y))
            }
            return nil
        }
    }

    deinit {
        stopDrag()
        NotificationCenter.default.removeObserver(self)
    }

    func stopDrag() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

private final class PaneHeader: NSView {
    weak var pane: WorkflowPane?
    let label: NSTextField
    let options = NSPopUpButton(frame: .zero, pullsDown: true)
    private var down: NSPoint?

    init(_ title: String) {
        label = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        label.font = .systemFont(ofSize: UI.Size.body, weight: .semibold)
        options.isBordered = false
        (options.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        options.setAccessibilityLabel(title + " Position")
        addSubview(label)
        addSubview(options)
        toolTip = "Drag to float. Drop at an editor edge to dock."
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        label.frame = NSRect(x: 12, y: 7, width: max(0, bounds.width - 52), height: 17)
        options.frame = NSRect(x: bounds.width - 36, y: 3, width: 28, height: 24)
    }
    func refresh() {
        guard let menu = pane?.menu else { return }
        let title = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        title.image = NSImage(systemSymbolName: pane?.position.symbol ?? "sidebar.left", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        menu.insertItem(title, at: 0)
        options.menu = menu
        options.toolTip = label.stringValue + " Position"
    }
    override func hitTest(_ p: NSPoint) -> NSView? {
        let hit = super.hitTest(p)
        return hit === label ? self : hit
    }
    override func mouseDown(with event: NSEvent) { down = NSEvent.mouseLocation }
    override func mouseDragged(with event: NSEvent) {
        guard let down, hypot(NSEvent.mouseLocation.x - down.x, NSEvent.mouseLocation.y - down.y) >= 4 else { return }
        self.down = nil
        pane?.drag()
    }
    override func mouseUp(with event: NSEvent) { down = nil }
}
