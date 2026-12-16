import AppKit
import ApplicationServices

enum AX {
    static let q = DispatchQueue(label: "zwei.ax", qos: .userInitiated)
    typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    static let getWindow: GetWindow? = {
        guard let h = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY),
            let s = dlsym(h, "_AXUIElementGetWindow")
        else { return nil }
        return unsafeBitCast(s, to: GetWindow.self)
    }()

    static func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    static func id(_ w: AXUIElement) -> CGWindowID? {
        var wid: CGWindowID = 0
        return getWindow?(w, &wid) == .success ? wid : nil
    }

    static func frame(_ w: AXUIElement) -> CGRect? {
        guard let p = value(attr(w, kAXPositionAttribute)), let s = value(attr(w, kAXSizeAttribute)) else { return nil }
        var pos = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p, .cgPoint, &pos)
        AXValueGetValue(s, .cgSize, &size)
        return CGRect(origin: pos, size: size)
    }

    static func app(_ pid: pid_t, timeout: Float = 0.3) -> AXUIElement {
        let e = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(e, timeout)
        return e
    }

    static func element(_ v: AnyObject?) -> AXUIElement? {
        guard let v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func value(_ v: AnyObject?) -> AXValue? {
        guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        return (v as! AXValue)
    }

    static func windows(of pid: pid_t, timeout: Float = 0.3) -> [AXUIElement] {
        let ws = (attr(app(pid, timeout: timeout), kAXWindowsAttribute) as? [AXUIElement]) ?? []
        ws.forEach { AXUIElementSetMessagingTimeout($0, timeout) }
        return ws
    }

    static func describe(_ w: AXUIElement, _ app: NSRunningApplication) -> [String: Any] {
        var d = Host.describe(app)
        d["app"] = app.localizedName ?? ""
        d["app_id"] = d.removeValue(forKey: "id")
        d["title"] = attr(w, kAXTitleAttribute) as? String ?? ""
        d["minimized"] = attr(w, kAXMinimizedAttribute) as? Bool ?? false
        if let id = id(w), id != kCGNullWindowID { d["id"] = Int(id) }
        if let f = frame(w) { d["frame"] = ["x": f.minX, "y": f.minY, "w": f.width, "h": f.height] }
        return d
    }

    static func windows(pid: pid_t?, layout: Bool = false) -> [[String: Any]] {
        let me = getpid()
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != me && (pid == nil || $0.processIdentifier == pid)
        }
        let byPid = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        var rank: [CGWindowID: Int] = [:]
        for (i, w) in Switcher.zorder().enumerated() where rank[w.1] == nil { rank[w.1] = i }
        let wins = Switcher.windows(Array(byPid.keys)).sorted {
            (rank[$0.wid] ?? .max, $0.pid, $0.wid) < (rank[$1.wid] ?? .max, $1.pid, $1.wid)
        }
        return wins.compactMap { w in
            guard let app = byPid[w.pid] else { return nil }
            var d = Host.describe(app)
            d["app"] = app.localizedName ?? ""
            d["app_id"] = d.removeValue(forKey: "id")
            d["title"] = w.title
            d["minimized"] = w.minimized
            d["onscreen"] = w.onScreen
            if layout, w.onScreen, let element = w.ax {
                d["fullscreen"] = attr(element, "AXFullScreen") as? Bool
            }
            d["id"] = Int(w.wid)
            d["frame"] = ["x": w.frame.minX, "y": w.frame.minY, "w": w.frame.width, "h": w.frame.height]
            return d
        }
    }

    static func frontWindow() -> [String: Any]? {
        guard let app = NSWorkspace.shared.frontmostApplication,
            let w = element(attr(self.app(app.processIdentifier), kAXFocusedWindowAttribute))
        else { return nil }
        AXUIElementSetMessagingTimeout(w, 0.3)
        return describe(w, app)
    }

    static func target(_ a: [String: Any]) -> (NSRunningApplication, CGWindowID)? {
        guard let pid = a["pid"] as? NSNumber, let id = a["id"] as? NSNumber,
            let wid = CGWindowID(exactly: id.int64Value), wid != kCGNullWindowID,
            let running = Host.running([
                "pid": pid, "id": a.str("app_id"),
                "path": a.str("path"), "_started": a["_started"] ?? NSNull(),
            ])
        else { return nil }
        return (running, wid)
    }

    static func withWindow(_ a: [String: Any], _ body: (AXUIElement, pid_t) -> Bool) -> Bool {
        guard let (app, wid) = target(a) else { return false }
        let pid = app.processIdentifier
        guard let w = windows(of: pid).first(where: { id($0) == wid }), !app.isTerminated else { return false }
        return body(w, pid)
    }

    static func window(_ running: NSRunningApplication, id wid: CGWindowID, cached: AXUIElement? = nil) -> AXUIElement?
    {
        guard wid != 0, !running.isTerminated else { return nil }
        let pid = running.processIdentifier
        var owner: pid_t = 0
        if let cached, AXUIElementGetPid(cached, &owner) == .success, owner == pid, id(cached) == wid { return cached }
        return windows(of: pid, timeout: 0.15).first { id($0) == wid }
    }

    static func ownsWindow(_ pid: pid_t, id wid: CGWindowID) -> Bool {
        let info =
            CGWindowListCopyWindowInfo([.optionIncludingWindow, .excludeDesktopElements], wid) as? [[String: Any]]
        return info?.contains {
            ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == wid
                && ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid
                && ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0
        } == true
    }

    static func raise(_ window: AXUIElement, in app: AXUIElement) -> Bool {
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(app, kAXFocusedWindowAttribute as CFString, window)
        return AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
    }

    @discardableResult
    static func bringForward(_ running: NSRunningApplication, id wid: CGWindowID, element: AXUIElement?, force: Bool)
        -> Bool
    {
        guard !running.isTerminated else { return false }
        let pid = running.processIdentifier
        if let element { AXUIElementSetMessagingTimeout(element, 0.15) }
        if let element, attr(element, kAXMinimizedAttribute) as? Bool == true,
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse) != .success
        {
            return false
        }
        let front = (force || element == nil) && ownsWindow(pid, id: wid) && SLS.front(pid, wid, all: false)
        guard let element else { return front }
        if raise(element, in: app(pid, timeout: 0.15)) || front { return true }
        return !force && ownsWindow(pid, id: wid) && SLS.front(pid, wid, all: false)
    }

    static func focus(_ a: [String: Any]) -> Bool {
        guard let (running, wid) = target(a) else { return false }
        let selected = window(running, id: wid)
        guard selected != nil || ownsWindow(running.processIdentifier, id: wid) else { return false }
        if running.isHidden { running.unhide() }
        running.activate(options: [])
        return bringForward(running, id: wid, element: selected, force: false)
    }

    private static func set(_ w: AXUIElement, _ r: CGRect, from previous: CGRect) -> Bool {
        var pos = r.origin, size = r.size
        let resizing = size != previous.size, moving = pos != previous.origin
        let s = resizing ? AXValueCreate(.cgSize, &size) : nil
        let p = moving ? AXValueCreate(.cgPoint, &pos) : nil
        if let s, moving { AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, s) }
        let moved =
            p.map { AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, $0) == .success } ?? !moving
        let resized =
            s.map { AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, $0) == .success } ?? !resizing
        return moved && resized
    }

    static func screens() -> [CGRect] {
        let main = NSScreen.screens.first?.frame.height ?? 0
        return NSScreen.screens.map { s in
            let v = s.visibleFrame
            return CGRect(x: v.minX, y: main - v.maxY, width: v.width, height: v.height)
        }
    }

    static func move(_ w: AXUIElement, _ a: [String: Any], _ screens: [CGRect], from cur: CGRect, animate: Bool) -> Bool
    {
        guard !screens.isEmpty else { return false }
        let center = CGPoint(x: cur.midX, y: cur.midY)
        let here = screens.firstIndex { $0.contains(center) } ?? 0
        let gap = CGFloat(a.num("gap", 0))
        guard gap.isFinite else { return false }
        let preset = a.str("preset")
        let target: CGRect
        switch preset {
        case "next", "prev":
            let idx = (here + (preset == "next" ? 1 : screens.count - 1)) % screens.count
            let from = screens[here], to = screens[idx]
            let size = CGSize(width: min(cur.width, to.width), height: min(cur.height, to.height))
            let x = to.minX + (cur.minX - from.minX) / from.width * to.width
            let y = to.minY + (cur.minY - from.minY) / from.height * to.height
            target = CGRect(
                x: max(to.minX, min(x, to.maxX - size.width)), y: max(to.minY, min(y, to.maxY - size.height)),
                width: size.width, height: size.height)
        case "max-width":
            let v = screens[here]
            guard gap < v.width else { return false }
            target = CGRect(x: v.minX + gap / 2, y: cur.minY, width: v.width - gap, height: cur.height)
        case "max-height":
            let v = screens[here]
            guard gap < v.height else { return false }
            target = CGRect(x: cur.minX, y: v.minY + gap / 2, width: cur.width, height: v.height - gap)
        case "center":
            let v = screens[here]
            target = CGRect(x: v.midX - cur.width / 2, y: v.midY - cur.height / 2, width: cur.width, height: cur.height)
        default:
            guard let f = a["frame"] as? [NSNumber], f.count == 4 else { return false }
            let n = f.map { CGFloat($0.doubleValue) }
            guard n.allSatisfy(\.isFinite), n[2] > 0, n[3] > 0 else { return false }
            let v = screens[here]
            let r =
                a.bool("unit")
                ? CGRect(
                    x: v.minX + v.width * n[0], y: v.minY + v.height * n[1], width: v.width * n[2],
                    height: v.height * n[3]
                ).insetBy(dx: gap / 2, dy: gap / 2)
                : CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
            guard !r.isNull, !r.isInfinite, r.width > 0, r.height > 0 else { return false }
            target = r
        }
        guard animate, target != cur, preset != "next", preset != "prev" else { return set(w, target, from: cur) }
        var previous = cur
        let start = CACurrentMediaTime()
        for step in 1...5 {
            let wait = start + Double(step - 1) * 0.025 - CACurrentMediaTime()
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            let t = CGFloat(step) / 6
            let progress = 1 - (1 - t) * (1 - t)
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { (a + (b - a) * progress).rounded() }
            let next = CGRect(
                x: mix(cur.minX, target.minX), y: mix(cur.minY, target.minY),
                width: mix(cur.width, target.width), height: mix(cur.height, target.height))
            guard set(w, next, from: previous) else { return set(w, target, from: cur) }
            previous = next
        }
        return set(w, target, from: previous)
    }

    static func focused(_ pid: pid_t) -> AXUIElement? {
        let sys = AXUIElementCreateSystemWide()
        var owner: pid_t = 0
        guard let field = element(attr(sys, kAXFocusedUIElementAttribute)),
            AXUIElementGetPid(field, &owner) == .success, owner == pid
        else { return nil }
        return field
    }

    static func selectedText(_ pid: pid_t) -> String? {
        guard let field = focused(pid),
            attr(field, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole as String,
            attr(field, "AXProtectedContent") as? Bool != true
        else { return nil }
        let s = attr(field, kAXSelectedTextAttribute) as? String
        return (s?.isEmpty ?? true) ? nil : s
    }

    static func menuItems(pid: pid_t) -> [[String: Any]] {
        guard let bar = element(attr(app(pid), kAXMenuBarAttribute)) else { return [] }
        var out: [[String: Any]] = []
        func walk(_ e: AXUIElement, _ path: [String], _ depth: Int) {
            guard depth < 5, out.count < 1500 else { return }
            for child in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                let title = attr(child, kAXTitleAttribute) as? String ?? ""
                let role = attr(child, kAXRoleAttribute) as? String ?? ""
                if role == kAXMenuRole as String {
                    walk(child, path, depth + 1)
                    continue
                }
                guard !title.isEmpty else { continue }
                let p = path + [title]
                let kids = (attr(child, kAXChildrenAttribute) as? [AXUIElement]) ?? []
                if kids.isEmpty {
                    var item: [String: Any] = [
                        "title": title, "path": p, "enabled": attr(child, kAXEnabledAttribute) as? Bool ?? true,
                    ]
                    if let ch = attr(child, kAXMenuItemCmdCharAttribute) as? String, !ch.isEmpty {
                        let mods = attr(child, kAXMenuItemCmdModifiersAttribute) as? Int ?? 0
                        var chord = ""
                        if mods & 4 != 0 { chord += "ctrl+" }
                        if mods & 2 != 0 { chord += "alt+" }
                        if mods & 1 != 0 { chord += "shift+" }
                        if mods & 8 == 0 { chord += "cmd+" }
                        item["key"] = chord + ch.lowercased()
                    }
                    out.append(item)
                } else {
                    walk(child, p, depth + 1)
                }
            }
        }
        let tops = (attr(bar, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        for top in tops.dropFirst() {
            walk(top, [attr(top, kAXTitleAttribute) as? String ?? ""], 0)
        }
        return out
    }

    static func press(pid: pid_t, path: [String]) -> Bool {
        guard var cur = element(attr(app(pid), kAXMenuBarAttribute)) else { return false }
        for name in path {
            var found: AXUIElement?
            var queue = (attr(cur, kAXChildrenAttribute) as? [AXUIElement]) ?? []
            while !queue.isEmpty, found == nil {
                let e = queue.removeFirst()
                if (attr(e, kAXTitleAttribute) as? String) == name {
                    found = e
                    break
                }
                if (attr(e, kAXRoleAttribute) as? String) == kAXMenuRole as String {
                    queue.append(contentsOf: (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [])
                }
            }
            guard let f = found else { return false }
            cur = f
        }
        return AXUIElementPerformAction(cur, kAXPressAction as CFString) == .success
    }
}

enum MenuCache {
    typealias Done = ([[String: Any]]) -> Void
    private static let queue = DispatchQueue(label: "zwei.menus", qos: .userInitiated)
    private static var entries: [pid_t: (at: Date, items: [[String: Any]])] = [:]
    private static var waiters: [pid_t: [Done]] = [:]
    private static var observers: [NSObjectProtocol] = []

    static func get(_ pid: pid_t, _ done: @escaping Done) {
        if observers.isEmpty {
            let nc = NSWorkspace.shared.notificationCenter
            for n in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
                observers.append(
                    nc.addObserver(forName: n, object: nil, queue: .main) { note in
                        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                        else { return }
                        entries[app.processIdentifier] = nil
                        if n == NSWorkspace.didActivateApplicationNotification, app.processIdentifier != getpid() {
                            start(app.processIdentifier)
                        }
                    })
            }
        }
        guard let e = entries[pid] else { return start(pid, done) }
        if Date().timeIntervalSince(e.at) >= 10 { start(pid) }
        done(e.items)
    }

    private static func start(_ pid: pid_t, _ done: Done? = nil) {
        let busy = waiters[pid] != nil
        waiters[pid, default: []] += done.map { [$0] } ?? []
        guard !busy else { return }
        queue.async {
            let items = AX.menuItems(pid: pid)
            DispatchQueue.main.async {
                entries[pid] = (Date(), items)
                waiters.removeValue(forKey: pid)?.forEach { $0(items) }
            }
        }
    }
}
