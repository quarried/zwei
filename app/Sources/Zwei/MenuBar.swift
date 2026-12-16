import AppKit
import CZwei
import IOKit
import IOKit.ps

final class MenuBar: NSObject, NSMenuDelegate, NSPopoverDelegate {
    static let shared = MenuBar()
    private var items: [String: NSStatusItem] = [:]
    private var specs: [String: [String: Any]] = [:]
    private var iconSpecs: [String: String] = [:]
    private var shots: [String: [Int: NSImage]] = [:]
    private var loops: [String: [Int: NSImage]] = [:]
    private var more: [String: Bool] = [:]
    private var anim: [String: CFTimeInterval] = [:]
    private var ticker: Timer?
    private var rate = 0.0
    private var kvo: [String: NSKeyValueObservation] = [:]
    private var quiet = false
    private var monitor: Any?
    private var popover: NSPopover?
    private var popID = ""
    private var pops: [ObjectIdentifier: String] = [:]
    private var scrolls: [String: CGFloat] = [:]
    private var panel: StageView?
    private var closed: (String, CFTimeInterval) = ("", 0)
    private var stages: [StageView] = []
    private var menuID = ""
    private var menuSession = ""
    private var menuRows: [[String: Any]] = []
    private var menuRefreshQueued = false
    private weak var menu: NSMenu?

    static var fontSize: CGFloat { NSFont.menuBarFont(ofSize: 0).pointSize }

    func add(_ a: [String: Any]) {
        let id = a.str("id")
        specs[id] = a
        if items[id] == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = "zwei.\(id)"
            item.behavior = .removalAllowed
            if let b = item.button {
                b.target = self
                b.action = #selector(clicked(_:))
                b.sendAction(on: [.leftMouseDown, .rightMouseDown])
                b.identifier = NSUserInterfaceItemIdentifier(id)
            }
            kvo[id] = item.observe(\.isVisible, options: [.new]) { [weak self] it, _ in
                guard let self, !self.quiet, !it.isVisible else { return }
                DispatchQueue.main.async { Core.call("bar.visible", ["id": id, "on": false]) }
            }
            items[id] = item
        }
        apply(id, redraw: true)
        if a.bool("scroll") { installScroll() }
    }

    func set(_ a: [String: Any]) {
        let id = a.str("id")
        guard var s = specs[id] else { return }
        for (k, v) in a { s[k] = v }
        specs[id] = s
        let shape = ["w", "template", "frames", "fps", "drawn"].contains { a[$0] != nil }
        if shape {
            shots[id] = nil
            loops[id] = nil
        }
        apply(id, redraw: shape || a["hidden"] as? Bool == false)
        if a["scroll"] != nil || (s.bool("scroll") && a["hidden"] != nil) { installScroll() }
        if menuID == id { scheduleMenuRefresh() }
    }

    func remove(_ id: String) {
        if menuID == id { menu?.cancelTracking() }
        kvo[id] = nil
        if let item = items.removeValue(forKey: id) {
            quiet = true
            NSStatusBar.system.removeStatusItem(item)
            quiet = false
        }
        specs[id] = nil
        iconSpecs[id] = nil
        shots[id] = nil
        loops[id] = nil
        more[id] = nil
        scrolls[id] = nil
        animate(id, false)
        installScroll()
    }

    func reset() {
        popover?.close()
        Array(items.keys).forEach(remove)
        Sensors.reset()
    }

    private func apply(_ id: String, redraw: Bool) {
        guard let item = items[id], let s = specs[id], let b = item.button else { return }
        let hidden = s.bool("hidden")
        if item.isVisible == hidden {
            quiet = true
            item.isVisible = !hidden
            quiet = false
        }
        if hidden {
            if menuID == id { menu?.cancelTracking() }
            scrolls[id] = nil
            loops[id] = nil
            shots[id] = nil
            return animate(id, false)
        }
        let tip = s.str("tooltip")
        b.toolTip = tip.isEmpty ? nil : tip
        b.setAccessibilityLabel([s.str("name"), s.str("title")].filter { !$0.isEmpty }.joined(separator: ", "))
        if s.bool("drawn") {
            iconSpecs[id] = nil
            if redraw || b.image == nil { draw(id, frame: nil) }
        } else {
            if anim[id] != nil { animate(id, false) }
            let spec = s.str("icon")
            if iconSpecs[id] != spec {
                iconSpecs[id] = spec
                setIcon(b, spec, id: id)
            }
        }
        title(id)
    }

    private func title(_ id: String) {
        guard let s = specs[id], let b = items[id]?.button else { return }
        let text = s.str("title")
        let img = (b.image?.size.width ?? 0) > 0
        let font =
            s.bool("mono", true)
            ? NSFont.monospacedDigitSystemFont(ofSize: Self.fontSize, weight: .regular) : NSFont.menuBarFont(ofSize: 0)
        let shown = text.isEmpty ? "" : (img ? " " : "") + text
        let old = b.attributedTitle
        if old.string != shown
            || (old.length > 0 && old.attribute(.font, at: 0, effectiveRange: nil) as? NSFont != font)
        {
            b.attributedTitle = NSAttributedString(string: shown, attributes: [.font: font])
        }
        b.imagePosition = text.isEmpty ? .imageOnly : img ? .imageLeading : .noImage
    }

    func redraw(_ id: String) { draw(id, frame: nil) }

    private func fps(_ s: [String: Any]) -> Double {
        let rate = s.num("fps", 30)
        return rate.isFinite ? min(60, max(1, rate)) : 30
    }

    private func phase(_ s: [String: Any]) -> Int {
        Int(CACurrentMediaTime() * fps(s)) % max(1, s.int("frames"))
    }

    private func draw(_ id: String, frame: Int?) {
        guard let item = items[id], item.isVisible, let s = specs[id], s.bool("drawn"), let b = item.button else {
            return
        }
        let w = CGFloat(min(max(s.num("w", 22), 0), 400)), h = NSStatusBar.system.thickness
        let loop = s.int("frames") > 0
        var img: NSImage?
        if loop, let f = frame, let hit = loops[id]?[f] {
            img = hit
        } else {
            if frame == nil { loops[id] = nil }
            let f = loop ? frame ?? phase(s) : -1
            var len = 0
            var m = false
            let p = zwei_draw(loop ? "bar:\(id):\(f)" : "bar:\(id)", Double(max(w, 1)), Double(h), 0, &len, &m)
            more[id] = m
            if w >= 1, let p, len > 0 {
                img = image(id, Data(bytes: p, count: len), w, h, s.bool("template", true))
                if loop && s.int("frames") <= 96 { loops[id, default: [:]][f] = img }
            }
        }
        if b.image !== img {
            let had = b.image != nil
            b.image = img
            if had != (img != nil) { title(id) }
        }
        animate(id, more[id] ?? false)
    }

    private func image(_ id: String, _ data: Data, _ w: CGFloat, _ h: CGFloat, _ template: Bool) -> NSImage {
        var hs = Hasher()
        hs.combine(data)
        hs.combine(w)
        hs.combine(h)
        hs.combine(template)
        let key = hs.finalize()
        if let hit = shots[id]?[key] { return hit }
        let img = NSImage(size: NSSize(width: w, height: h), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var list = DisplayList(base, raw.count)
                _ = list.draw(in: ctx, theme: Theme.current)
            }
            return true
        }
        img.isTemplate = template
        img.cacheMode = .never
        if (shots[id]?.count ?? 0) >= 96 { shots[id] = [:] }
        shots[id, default: [:]][key] = img
        return img
    }

    private func animate(_ id: String, _ on: Bool) {
        if on {
            if anim[id] == nil { anim[id] = CACurrentMediaTime() }
        } else {
            anim[id] = nil
        }
        let r = anim.keys.compactMap { specs[$0].map(fps) }.max() ?? 0
        guard r != rate else { return }
        rate = r
        ticker?.invalidate()
        ticker = nil
        guard r > 0 else { return }
        let t = Timer(timeInterval: 1 / r, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 0.2 / r
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func tick() {
        let now = CACurrentMediaTime()
        for (id, last) in anim {
            guard let s = specs[id] else { continue }
            guard now - last >= 1 / fps(s) - 0.008 else { continue }
            anim[id] = now
            draw(id, frame: s.int("frames") > 0 ? phase(s) : nil)
        }
    }

    private func setIcon(_ b: NSStatusBarButton, _ spec: String, id: String) {
        let bare = !spec.contains(":") && !spec.hasPrefix("/") && !spec.hasPrefix("~")
        guard let name = spec.hasPrefix("symbol:") ? String(spec.dropFirst(7)) : bare ? spec : nil else {
            Icons.resolve(spec, size: 18, fallback: "") { [weak self, weak b] image in
                guard let self, let b, self.items[id]?.button === b, self.iconSpecs[id] == spec else { return }
                b.image = image
                self.title(id)
            }
            return
        }
        let img =
            name.isEmpty
            ? nil
            : NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        img?.isTemplate = true
        b.image = img
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        guard let id = sender.identifier?.rawValue else { return }
        let e = NSApp.currentEvent
        let right = e?.type == .rightMouseDown || e?.modifierFlags.contains(.control) == true
        if popover?.isShown == true {
            let same = popID == id
            popover?.performClose(nil)
            if same && !right { return }
        } else if closed.0 == id, CACurrentMediaTime() - closed.1 < 0.25, !right {
            return
        }
        route(id, ["button": right ? "right" : "left", "alt": e?.modifierFlags.contains(.option) == true])
    }

    func open(_ id: String) {
        if popover?.isShown == true { popover?.performClose(nil) }
        route(id, ["force": true])
    }

    private func route(_ id: String, _ args: [String: Any]) {
        let session = UUID().uuidString
        let r = Core.dict("bar.click", args.merging(["id": id, "session": session]) { _, new in new })
        if let m = r["menu"] as? [[String: Any]], !m.isEmpty {
            show(id, m, session: session)
        } else if let app = (r["panel"] as? NSNumber)?.intValue {
            pop(id, app)
        }
    }

    private func show(_ id: String, _ list: [[String: Any]], session: String) {
        guard let item = items[id], item.isVisible else {
            Core.call("bar.closed", ["id": id, "session": session, "menu": true])
            return
        }
        menu?.cancelTracking()
        let m = NSMenu()
        fill(m, list, id, session: session)
        m.delegate = self
        menuID = id
        menuSession = session
        menuRows = list
        menu = m
        item.menu = m
        item.button?.performClick(nil)
        if item.menu === m { item.menu = nil }
        menuDidClose(m)
    }

    func menuDidClose(_ m: NSMenu) {
        guard m === menu else { return }
        let args: [String: Any] = ["id": menuID, "session": menuSession, "menu": true]
        menuID = ""
        menuSession = ""
        menuRows = []
        menuRefreshQueued = false
        menu = nil
        stages.removeAll()
        DispatchQueue.main.async { Core.call("bar.closed", args) }
    }

    private func fill(_ m: NSMenu, _ list: [[String: Any]], _ id: String, session: String) {
        m.autoenablesItems = false
        for a in list {
            if a.bool("separator") {
                m.addItem(.separator())
            } else if !a.str("header").isEmpty {
                m.addItem(.sectionHeader(title: a.str("header")))
            } else if let app = (a["view"] as? NSNumber)?.intValue {
                m.addItem(viewItem(app, a.num("w")))
            } else if a["slider"] != nil {
                let it = NSMenuItem()
                let ref = a.str("ref")
                it.view = BarSlider(a) { v in
                    Core.call("bar.slide", ["id": id, "session": session, "ref": ref, "value": v])
                }
                m.addItem(it)
            } else {
                let it = NSMenuItem(title: "", action: #selector(picked(_:)), keyEquivalent: "")
                Menus.key(it, a.str("key"))
                it.target = self
                it.representedObject = [id, session, a.str("ref")]
                Menus.apply(it, a)
                let kids = a.list("children")
                if !kids.isEmpty {
                    let sub = NSMenu()
                    fill(sub, kids, id, session: session)
                    it.submenu = sub
                }
                m.addItem(it)
            }
        }
    }

    private func scheduleMenuRefresh() {
        guard let m = menu, !menuRefreshQueued else { return }
        menuRefreshQueued = true
        RunLoop.main.perform(inModes: [.common, .eventTracking]) { [weak self, weak m] in
            guard let self, let m, self.menu === m else { return }
            self.menuRefreshQueued = false
            let args: [String: Any] = ["id": self.menuID, "session": self.menuSession]
            let r = Core.dict("bar.menu", args)
            guard let list = r["menu"] as? [[String: Any]] else { return }
            let accept = self.menu === m && self.canPatch(self.menuRows, list)
            let ok = Core.call("bar.menu.commit", args.merging(["accept": accept]) { _, new in new }) as? Bool == true
            if accept, ok, self.menu === m {
                self.patch(m, list)
                self.menuRows = list
            }
        }
    }

    private func canPatch(_ old: [[String: Any]], _ next: [[String: Any]]) -> Bool {
        guard old.count == next.count else { return false }
        var identities: Set<String> = []
        for (a, b) in zip(old, next) {
            if a.bool("separator") || b.bool("separator") {
                guard a.bool("separator") == b.bool("separator") else { return false }
            } else if !a.str("header").isEmpty || !b.str("header").isEmpty {
                guard !a.str("header").isEmpty, !b.str("header").isEmpty else { return false }
            } else {
                let identity = a.str("identity")
                guard !identity.isEmpty, identity == b.str("identity"), identities.insert(identity).inserted,
                    a.str("ref") == b.str("ref"), a["view"] == nil, b["view"] == nil,
                    (a["slider"] == nil) == (b["slider"] == nil),
                    canPatch(a.list("children"), b.list("children"))
                else { return false }
                if a["slider"] != nil,
                    ["name", "icon"].contains(where: { a.str($0) != b.str($0) })
                        || ["min", "max", "step"].contains(where: { a.num($0) != b.num($0) })
                {
                    return false
                }
            }
        }
        return true
    }

    private func patch(_ m: NSMenu, _ list: [[String: Any]]) {
        for (it, a) in zip(m.items, list) {
            if !a.str("header").isEmpty {
                it.title = a.str("header")
            } else if a["ref"] == nil {
                continue
            } else if let slider = it.view as? BarSlider {
                slider.apply(a)
            } else {
                Menus.key(it, a.str("key"))
                Menus.apply(it, a)
                if let sub = it.submenu { patch(sub, a.list("children")) }
            }
        }
    }

    @objc private func picked(_ sender: NSMenuItem) {
        guard let r = sender.representedObject as? [String], r.count == 3 else { return }
        Core.call("bar.pick", ["id": r[0], "session": r[1], "ref": r[2]])
    }

    private func viewItem(_ app: Int, _ w: Double) -> NSMenuItem {
        let st = StageView(frame: .zero)
        st.show(app: app)
        var size = st.preferredSize(view: [:])
        if w > 0 { size.width = CGFloat(w) }
        st.frame = NSRect(origin: .zero, size: size)
        stages.append(st)
        let it = NSMenuItem()
        it.view = st
        return it
    }

    private func pop(_ id: String, _ app: Int) {
        guard let b = items[id]?.button else { return }
        let st = StageView(frame: .zero)
        st.show(app: app)
        let size = st.preferredSize(view: [:])
        st.frame = NSRect(origin: .zero, size: size)
        let vc = NSViewController()
        vc.view = st
        let t = Theme.current
        if t.material == "solid", let bg = t.background {
            st.wantsLayer = true
            st.layer?.backgroundColor = bg.withAlphaComponent(1).cgColor
        }
        let p = NSPopover()
        p.appearance = t.appearance
        p.contentViewController = vc
        p.contentSize = size
        p.behavior = .transient
        p.animates = Motion.on && !t.reduceMotion
        p.delegate = self
        st.onClose = { [weak p] in p?.performClose(nil) }
        popover = p
        popID = id
        pops[ObjectIdentifier(p)] = id
        panel = st
        NSApp.activate()
        p.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        b.highlight(true)
    }

    func popoverDidClose(_ n: Notification) {
        guard let p = n.object as? NSPopover, let id = pops.removeValue(forKey: ObjectIdentifier(p)) else { return }
        if p === popover {
            popover = nil
            panel = nil
            popID = ""
        }
        if popID != id { items[id]?.button?.highlight(false) }
        if p !== popover, popID == id { return }
        closed = (id, CACurrentMediaTime())
        Core.call("bar.closed", ["id": id, "panel": true])
    }

    func repaint(tree: Bool) {
        for st in stages + [panel].compactMap({ $0 }) { tree ? st.redraw() : st.repaint() }
        if tree, let p = popover, let st = panel {
            let size = st.preferredSize(view: [:])
            if p.contentSize != size { p.contentSize = size }
        }
    }

    func op(_ a: [String: Any]) -> Any? {
        switch a.str("op") {
        case "clock": return Date().timeIntervalSince1970
        case "ampm":
            return DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .autoupdatingCurrent)?.contains("a")
                ?? false
        case "decimal": return Locale.autoupdatingCurrent.decimalSeparator ?? "."
        case "dark": return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        case "open": DispatchQueue.main.async { self.open(a.str("id")) }
        case "close": DispatchQueue.main.async { if self.popID == a.str("id") { self.popover?.performClose(nil) } }
        case "stats": return Sensors.stats()
        case "battery": return Sensors.battery()
        case "focus": return Sensors.focus()
        case "zones": return Sensors.zones(a["ids"] as? [String] ?? [])
        default: break
        }
        return nil
    }

    private func installScroll() {
        if !specs.values.contains(where: { $0.bool("scroll") && !$0.bool("hidden") }) {
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
            return
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            guard let self, let window = e.window else { return e }
            for (id, item) in self.items
            where item.isVisible && item.button?.window === window && self.specs[id]?.bool("scroll") == true {
                let dy = e.scrollingDeltaY
                guard dy != 0 else { return nil }
                if self.scrolls[id] == nil {
                    DispatchQueue.main.async {
                        guard let dy = self.scrolls.removeValue(forKey: id) else { return }
                        Core.call("bar.scroll", ["id": id, "dy": dy])
                    }
                }
                self.scrolls[id, default: 0] += dy
                return nil
            }
            return e
        }
    }
}

final class BarSlider: NSView {
    private let slider = NSSlider()
    private let change: (Double) -> Void
    private let step: Double

    init(_ a: [String: Any], change: @escaping (Double) -> Void) {
        self.change = change
        let increment = a.num("step")
        step = increment.isFinite ? max(0, increment) : 0
        let label = a.str("name")
        super.init(frame: NSRect(x: 0, y: 0, width: 260, height: label.isEmpty ? 30 : 50))
        let minValue = a.num("min"), maxValue = a.num("max", 1)
        slider.minValue = minValue.isFinite ? minValue : 0
        slider.maxValue = maxValue.isFinite ? max(slider.minValue, maxValue) : max(slider.minValue, 1)
        slider.setAccessibilityLabel(label)
        apply(a)
        slider.isContinuous = true
        slider.controlSize = .small
        slider.target = self
        slider.action = #selector(moved)
        let intervals = step > 0 ? (slider.maxValue - slider.minValue) / step : 0
        if intervals >= 1, intervals <= 12, abs(intervals - intervals.rounded()) < 0.000001 {
            slider.numberOfTickMarks = Int(intervals.rounded()) + 1
            slider.allowsTickMarkValuesOnly = true
        }
        var row: [NSView] = []
        if let img = Icons.image(a.str("icon"), size: 18) {
            let iv = NSImageView(image: img)
            iv.contentTintColor = .secondaryLabelColor
            row.append(iv)
        }
        row.append(slider)
        let h = NSStackView(views: row)
        h.spacing = 8
        let v = NSStackView(views: label.isEmpty ? [h] : [Self.text(label), h])
        v.orientation = .vertical
        v.alignment = .leading
        v.spacing = 4
        v.edgeInsets = NSEdgeInsets(top: 6, left: 14, bottom: 6, right: 14)
        v.frame = bounds
        v.autoresizingMask = [.width, .height]
        h.translatesAutoresizingMaskIntoConstraints = false
        addSubview(v)
        h.widthAnchor.constraint(equalTo: v.widthAnchor, constant: -28).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(_ a: [String: Any]) {
        let reason = a.str("disabled")
        slider.isEnabled = reason.isEmpty
        slider.toolTip = reason.isEmpty ? nil : reason
        let value = a.num("slider")
        guard value.isFinite else { return }
        let next = min(slider.maxValue, max(slider.minValue, value))
        if next != slider.doubleValue { slider.doubleValue = next }
    }

    private static func text(_ s: String) -> NSTextField {
        let t = NSTextField(labelWithString: s)
        t.font = .menuFont(ofSize: 0)
        t.textColor = .secondaryLabelColor
        return t
    }

    @objc private func moved() {
        guard slider.isEnabled else { return }
        var v = slider.doubleValue
        let min = slider.minValue, max = slider.maxValue
        if step > 0, v > min, v < max {
            let steps = (v - min) / step
            if steps.isFinite { v = Swift.min(max, steps.rounded() * step + min) }
        }
        change(v)
    }
}

enum Sensors {
    private static var started: Set<String> = []
    private static var tokens: [NSObjectProtocol] = []
    private static var power: CFRunLoopSource?
    private static var focusWatch: DispatchSourceFileSystemObject?
    private static var cpu: (UInt64, UInt64)?
    private static var net: (UInt64, UInt64, CFTimeInterval)?

    static func reset() {
        tokens.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        tokens = []
        if let power { CFRunLoopRemoveSource(CFRunLoopGetMain(), power, .commonModes) }
        power = nil
        focusWatch?.cancel()
        focusWatch = nil
        started = []
    }

    static func start(_ name: String) {
        guard !started.contains(name) else { return }
        switch name {
        case "media.change":
            let dist = DistributedNotificationCenter.default()
            for (n, app) in [
                ("com.apple.Music.playerInfo", "Music"), ("com.spotify.client.PlaybackStateChanged", "Spotify"),
            ] {
                tokens.append(
                    dist.addObserver(forName: .init(n), object: nil, queue: .main) { note in
                        Host.emit("media.change", media(note.userInfo ?? [:], app))
                    })
            }
        case "power.change":
            guard
                let src = IOPSNotificationCreateRunLoopSource({ _ in Host.emit("power.change") }, nil)?
                    .takeRetainedValue()
            else { return }
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
            power = src
        case "focus.change":
            let fd = open(NSHomeDirectory() + "/Library/DoNotDisturb/DB", O_EVTONLY)
            guard fd >= 0 else { return }
            let src = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend], queue: .main)
            src.setEventHandler { Host.emit("focus.change") }
            src.setCancelHandler { close(fd) }
            src.resume()
            focusWatch = src
        default:
            if !Events.start(name) { return }
        }
        started.insert(name)
    }

    private static func media(_ u: [AnyHashable: Any], _ app: String) -> [String: Any] {
        func s(_ k: String) -> String { u[k] as? String ?? "" }
        let state = s("Player State")
        var d: [String: Any] = [
            "app": app, "title": s("Name"), "artist": s("Artist"), "album": s("Album"),
            "state": state.lowercased(), "playing": state == "Playing",
        ]
        if let ms = (u["Total Time"] as? NSNumber) ?? (u["Duration"] as? NSNumber) { d["len"] = ms.doubleValue / 1000 }
        if let pos = u["Playback Position"] as? NSNumber { d["pos"] = pos.doubleValue }
        if let id = (u["Track ID"] as? String) ?? (u["PersistentID"] as? NSNumber)?.stringValue { d["id"] = id }
        return d
    }

    static func stats() -> [String: Any] {
        var out: [String: Any] = [:]
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var load = host_cpu_load_info()
        var n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let ok = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &n)
            }
        }
        if ok == KERN_SUCCESS {
            let t = load.cpu_ticks
            let busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3), total = busy + UInt64(t.2)
            if let (b0, t0) = cpu, total > t0, busy >= b0 { out["cpu"] = Double(busy - b0) / Double(total - t0) }
            cpu = (busy, total)
        }
        var vm = vm_statistics64()
        var m = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let ok2 = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(m)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &m)
            }
        }
        if ok2 == KERN_SUCCESS {
            let page = Double(vm_kernel_page_size)
            let app = Double(vm.internal_page_count) - Double(vm.purgeable_count)
            let used = (app + Double(vm.wire_count) + Double(vm.compressor_page_count)) * page
            let total = Double(ProcessInfo.processInfo.physicalMemory)
            out["mem"] = min(1, used / total)
            out["used"] = used
            out["total"] = total
        }
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        if sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 {
            var buf = [UInt8](repeating: 0, count: len)
            if sysctl(&mib, 6, &buf, &len, nil, 0) == 0 {
                var rx: UInt64 = 0, tx: UInt64 = 0, off = 0
                buf.withUnsafeBytes { raw in
                    while off + MemoryLayout<if_msghdr>.size <= len {
                        let h = raw.loadUnaligned(fromByteOffset: off, as: if_msghdr.self)
                        if Int32(h.ifm_type) == RTM_IFINFO2, off + MemoryLayout<if_msghdr2>.size <= len {
                            let h2 = raw.loadUnaligned(fromByteOffset: off, as: if_msghdr2.self)
                            if h2.ifm_data.ifi_type != 0x18 {
                                rx += h2.ifm_data.ifi_ibytes
                                tx += h2.ifm_data.ifi_obytes
                            }
                        }
                        guard h.ifm_msglen > 0 else { break }
                        off += Int(h.ifm_msglen)
                    }
                }
                let now = CACurrentMediaTime()
                if let (r0, t0, n0) = net, now > n0 {
                    out["rx"] = Double(rx >= r0 ? rx - r0 : 0) / (now - n0)
                    out["tx"] = Double(tx >= t0 ? tx - t0 : 0) / (now - n0)
                }
                net = (rx, tx, now)
            }
        }
        return out
    }

    static func battery() -> [String: Any]? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
            else { continue }
            guard let cur = d[kIOPSCurrentCapacityKey] as? Int, cur >= 0 else { continue }
            let cap = d[kIOPSMaxCapacityKey] as? Int ?? 100
            guard cap > 0 else { continue }
            var out: [String: Any] = [
                "percent": Int((Double(min(cur, cap)) / Double(cap) * 100).rounded()),
                "charging": d[kIOPSIsChargingKey] as? Bool ?? false,
                "charged": d[kIOPSIsChargedKey] as? Bool ?? false,
                "plugged": d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
            ]
            if let t = d[kIOPSTimeToEmptyKey] as? Int, t > 0 { out["empty"] = t }
            if let t = d[kIOPSTimeToFullChargeKey] as? Int, t > 0 { out["full"] = t }
            if let c = d[kIOPSBatteryHealthConditionKey] as? String { out["condition"] = c }
            let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            if svc != 0 {
                defer { IOObjectRelease(svc) }
                func reg(_ k: String) -> Int? {
                    (IORegistryEntryCreateCFProperty(svc, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
                        as? NSNumber)?.intValue
                }
                if let c = reg("CycleCount") { out["cycles"] = c }
                if let design = reg("DesignCapacity"),
                    let full = reg("AppleRawMaxCapacity") ?? reg("NominalChargeCapacity"), design > 0
                {
                    out["health"] = min(1, Double(full) / Double(design))
                }
                if let t = reg("Temperature") { out["temp"] = Double(t) / 100 }
            }
            return out
        }
        return nil
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    static func zones(_ ids: [String]) -> [[String: Any]] {
        let now = Date()
        let here = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
        return ids.compactMap { id in
            guard let tz = TimeZone(identifier: id) else { return nil }
            clock.timeZone = tz
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = tz
            let c = cal.dateComponents([.year, .month, .day, .hour], from: now)
            let there = (c.year ?? 0, c.month ?? 0, c.day ?? 0), mine = (here.year ?? 0, here.month ?? 0, here.day ?? 0)
            let day = there == mine ? 0 : there > mine ? 1 : -1
            let city = id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? id
            return [
                "id": id, "city": city, "time": clock.string(from: now), "abbr": tz.abbreviation(for: now) ?? "",
                "offset": tz.secondsFromGMT(for: now) - TimeZone.current.secondsFromGMT(for: now),
                "day": day, "hour": c.hour ?? 0,
            ]
        }
    }

    static func focus() -> [String: Any] {
        let dir = NSHomeDirectory() + "/Library/DoNotDisturb/DB/"
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: dir + "Assertions.json"))
        } catch CocoaError.fileReadNoPermission {
            return ["error": "Needs Full Disk Access"]
        } catch {
            return ["error": "Could not read Focus status"]
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let groups = json["data"] as? [[String: Any]], !groups.isEmpty
        else { return ["error": "Could not read Focus status"] }
        let lists = groups.compactMap { $0["storeAssertionRecords"] as? [[String: Any]] }
        guard lists.count == groups.count else { return ["error": "Unknown Focus status format"] }
        guard let rec = lists.lazy.flatMap({ $0 }).first else { return ["on": false] }
        guard let mode = (rec["assertionDetails"] as? [String: Any])?["assertionDetailsModeIdentifier"] as? String,
            !mode.isEmpty
        else { return ["error": "Unknown Focus mode"] }
        var out: [String: Any] = ["on": true, "mode": mode, "name": "Focus", "symbol": "moon.fill"]
        if let cfg = FileManager.default.contents(atPath: dir + "ModeConfigurations.json"),
            let j = (try? JSONSerialization.jsonObject(with: cfg)) as? [String: Any],
            let modes = (j["data"] as? [[String: Any]])?.first?["modeConfigurations"] as? [String: Any],
            let m = (modes[mode] as? [String: Any])?["mode"] as? [String: Any]
        {
            out["name"] = m["name"] as? String ?? "Focus"
            out["symbol"] = m["symbolImageName"] as? String ?? "moon.fill"
        }
        return out
    }
}
