import AppKit
import ApplicationServices
import Combine
import ScreenCaptureKit

private struct TapCfg {
    var code = 48
    var mods: CGEventFlags = .maskCommand
    var search = -1
    var type = false
    var sticky = false
    var pass: Set<String> = []
}

private struct TapState {
    var id = 0
    var active = false
    var sticky = false
    var searching = false
}

private struct Level {
    var pid: pid_t
    var wid: CGWindowID = 0
    var tabs = false
    var crumb: String
    var from: String
    var native: [SwitchItem] = []
    var privateCrumb = ""
}

final class Switcher: NSObject, ObservableObject {
    static let shared = Switcher()

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var tapLoop: CFRunLoop?
    private let lock = NSLock()
    private var tcfg = TapCfg()
    private var tstate = TapState()
    private var consumedKeys: [Int: Int] = [:]
    private var frontNames: [String] = []
    private var captureFrontPID: pid_t = 0
    private var expectedFront: (pid: pid_t, until: Date) = (0, .distantPast)
    private var frontPID: pid_t = 0
    private var captureSuspended = false
    private var captureRequested = false
    private var captureInterrupted = false
    private let isTrusted: () -> Bool
    private let makeTap: (CGEventMask, CGEventTapCallBack, UnsafeMutableRawPointer) -> CFMachPort?
    private let tapEnabled: (CFMachPort) -> Bool
    private let enableTap: (CFMachPort, Bool) -> Void
    @Published private(set) var captureStatus: SwitcherCapture?

    init(
        isTrusted: @escaping () -> Bool = AXIsProcessTrusted,
        makeTap: @escaping (CGEventMask, CGEventTapCallBack, UnsafeMutableRawPointer) -> CFMachPort? = {
            mask, callback, info in
            CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask, callback: callback, userInfo: info)
        },
        tapEnabled: @escaping (CFMachPort) -> Bool = { CGEvent.tapIsEnabled(tap: $0) },
        enableTap: @escaping (CFMachPort, Bool) -> Void = { CGEvent.tapEnable(tap: $0, enable: $1) }
    ) {
        self.isTrusted = isTrusted
        self.makeTap = makeTap
        self.tapEnabled = tapEnabled
        self.enableTap = enableTap
    }
    private var session = 0

    private(set) var cfg = SwitchCfg()
    private var cfgLoaded = false
    private var panel: HUDPanel?
    private var backdrop: Backdrop?
    private var presentationScreen: NSScreen?
    private var capturesPreviews = false
    private let view = SwitcherView()
    private var base: [SwitchItem] = []
    private(set) var items: [SwitchItem] = []
    private var index = 0 {
        didSet {
            if index != oldValue, nativeTabRequest != nil { cancelNativeTabRequest() }
        }
    }
    private(set) var active = false
    private var shown = false
    private var moved = false
    private var backwards = false
    private var searching = false
    private var query = ""
    private var levels: [Level] = []
    private var drill: Level? { levels.last }
    private var nativeTabRequest: DispatchWorkItem?
    private var nativeTabGeneration = 0
    private var showWork: DispatchWorkItem?
    private var mru: [pid_t] = []
    private var wmru: [CGWindowID] = []
    private var observers: [NSObjectProtocol] = []
    private var clickMonitor: Any?
    private var modTimer: Timer?
    private var refreshWork: DispatchWorkItem?
    private var refreshEpoch = 0
    private var refreshing = false
    private var refreshAgain = false
    private var refreshingBadges = false
    private var snapshotAt = Date.distantPast
    private var override: (mode: String?, layout: String?) = (nil, nil)

    private let work = DispatchQueue(label: "zwei.switcher", qos: .userInitiated)
    private let appScan = DispatchQueue(label: "zwei.switcher.apps", qos: .utility)
    private let badgeWork = DispatchQueue(label: "zwei.switcher.badges", qos: .utility)
    private let actq = DispatchQueue(label: "zwei.switcher.act", qos: .userInteractive)
    private let nativeTabQueue = DispatchQueue(label: "zwei.switcher.native-tabs", qos: .userInitiated)
    private var zorderSnapshot: [(pid_t, CGWindowID)] = []
    private var snap: [WinRec] = []
    private var badges: [String: String] = [:]
    private var tabs: [pid_t: [Tabs.Row]] = [:]
    private var tabsAt: [pid_t: Date] = [:]
    private var tabsLoading: [pid_t: (token: UUID, explicit: Bool)] = [:]
    private var tabErrors: [pid_t: String] = [:]
    struct Installed {
        let path: String
        let bundle: String
        let name: String

        init(_ url: URL) {
            path = url.path
            name = Switcher.appName(path)
            let info = CFBundleCopyInfoDictionaryForURL(url as CFURL) as? [String: Any]
            bundle = info?["CFBundleIdentifier"] as? String ?? ""
        }

        var item: SwitchItem { SwitchItem(kind: .launch, path: path, bundle: bundle, name: name, title: name) }
    }

    private var installed: [Installed] = []
    private var runningPaths = Set<String>()
    private var installedAt = Date.distantPast

    var enabled: Bool {
        if !cfgLoaded { reload(apply: false) }
        return cfg.enabled
    }

    var mode: String { override.mode ?? cfg.mode }
    var layoutKind: String { override.layout ?? cfg.layout }

    private var currentTap: CFMachPort? {
        lock.lock()
        defer { lock.unlock() }
        return tap
    }

    var capture: SwitcherCapture {
        if !cfgLoaded { reload(apply: false) }
        let trusted = isTrusted()
        lock.lock()
        let port = tapLoop != nil && !captureInterrupted ? tap : nil
        let (valid, suspended) = (tcfg.code >= 0, captureSuspended)
        lock.unlock()
        return SwitcherCapture(
            requested: cfg.enabled, trigger: cfg.trigger, valid: valid, trusted: trusted,
            suspended: suspended, attached: port.map(tapEnabled) ?? false)
    }

    private func publishCapture() {
        let status = capture
        if captureStatus != status { captureStatus = status }
    }

    static func grantAccessibility() {
        AppPermissions.requestAccessibility()
        shared.start()
    }

    func start() {
        if !cfgLoaded { reload(apply: false) }
        if observers.isEmpty { observe() }
        defer { publishCapture() }
        guard cfg.enabled, tcfg.code >= 0, isTrusted() else {
            if currentTap != nil { stop() }
            return
        }
        guard !captureSuspended else { return }
        lock.lock()
        let (existing, attached, interrupted) = (tap, tapLoop != nil, captureInterrupted)
        lock.unlock()
        if let existing {
            guard attached else { return }
            if !interrupted && tapEnabled(existing) { return }
            stop()
        }
        if let front = NSWorkspace.shared.frontmostApplication { setFront(front) }
        let mask =
            (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
        let cb: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<Switcher>.fromOpaque(refcon).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                me.interruptCapture()
                return Unmanaged.passUnretained(event)
            }
            return me.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }
        guard let t = makeTap(CGEventMask(mask), cb, Unmanaged.passUnretained(self).toOpaque()),
            let src = CFMachPortCreateRunLoopSource(nil, t, 0)
        else { return }
        lock.lock()
        tap = t
        source = src
        captureInterrupted = false
        lock.unlock()
        let thread = Thread { [weak self] in
            guard let self else { return }
            let loop = CFRunLoopGetCurrent()
            self.lock.lock()
            guard self.tap === t else {
                self.lock.unlock()
                return
            }
            CFRunLoopAddSource(loop, src, .commonModes)
            self.enableTap(t, true)
            self.tapLoop = loop
            self.lock.unlock()
            DispatchQueue.main.async { self.publishCapture() }
            CFRunLoopRun()
            withExtendedLifetime((t, src)) {}
        }
        thread.name = "zwei-switcher"
        thread.qualityOfService = .userInteractive
        thread.start()
        refreshNow(force: true)
    }

    func stop() {
        lock.lock()
        let (t, src, loop) = (tap, source, tapLoop)
        tap = nil
        source = nil
        tapLoop = nil
        captureInterrupted = false
        consumedKeys.removeAll()
        resetTapSession()
        lock.unlock()
        if let t {
            enableTap(t, false)
            CFMachPortInvalidate(t)
        }
        if let loop {
            if let src { CFRunLoopRemoveSource(loop, src, .commonModes) }
            CFRunLoopStop(loop)
        }
        if active { cancel() }
        refreshWork?.cancel()
        refreshEpoch &+= 1
        refreshing = false
        refreshingBadges = false
        refreshAgain = false
        snap = []
        zorderSnapshot = []
        badges = [:]
        clearTabs()
        Thumbs.clear()
        snapshotAt = .distantPast
    }

    var tapped: Bool { capture.capturing }

    private func resetTapSession() {
        tstate = TapState(id: tstate.id + 1)
        session = tstate.id
    }

    func suspendCapture(_ suspended: Bool) {
        lock.lock()
        captureSuspended = suspended
        if suspended { resetTapSession() }
        lock.unlock()
        if suspended {
            cancel()
            publishCapture()
        } else {
            start()
        }
    }

    func reload(apply: Bool = true) {
        let old = cfg
        cfg = SwitchCfg.load()
        let scriptsChanged = Tabs.load()
        let changed =
            old.trigger != cfg.trigger || old.sticky != cfg.sticky || old.search != cfg.search
            || old.searchKey != cfg.searchKey
        if !cfg.badges { badges = [:] }
        if old.previewStyle != cfg.previewStyle { Thumbs.clear() }
        if scriptsChanged || old.excluded != cfg.excluded || !cfg.tabs && !active {
            clearTabs()
        }
        cfgLoaded = true
        var t = TapCfg()
        let (mods, key) = Keys.split(cfg.trigger.lowercased())
        t.code =
            Set(mods).count == mods.count && mods.allSatisfy { ["cmd", "alt", "ctrl", "shift"].contains($0) }
            ? Keys.code(key) ?? -1 : -1
        t.mods = Host.flags(mods)
        t.search = cfg.search == "key" ? (Keys.code(cfg.searchKey.lowercased()) ?? -1) : -1
        t.type = cfg.search == "type"
        t.sticky = cfg.sticky
        t.pass = Set(cfg.passthrough.map { $0.lowercased() })
        lock.lock()
        tcfg = t
        captureRequested = cfg.enabled
        if changed || old.enabled != cfg.enabled { resetTapSession() }
        lock.unlock()
        guard apply else { return }
        if changed || old.enabled != cfg.enabled { cancel() }
        start()
        if active {
            if old.badges != cfg.badges { refreshNow(force: true) }
            rebuild()
            applyTheme()
        }
    }

    private func interruptCaptureLocked() {
        guard !captureInterrupted else { return }
        captureInterrupted = true
        consumedKeys.removeAll()
        tstate = TapState(id: tstate.id + 1)
        DispatchQueue.main.async { self.start() }
    }

    private func interruptCapture() {
        lock.lock()
        interruptCaptureLocked()
        lock.unlock()
    }

    private func observe() {
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(
            ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) {
                [weak self] n in
                guard let self, let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                else { return }
                self.touch(app.processIdentifier)
                guard app.isActive else { return }
                self.setFront(app)
                let pid = app.processIdentifier
                if self.currentTap != nil || self.active {
                    self.scheduleRefresh()
                    self.work.async {
                        guard AXIsProcessTrusted(),
                            let w = AX.element(AX.attr(Switcher.axApp(pid), kAXFocusedWindowAttribute)),
                            let id = AX.id(w)
                        else { return }
                        DispatchQueue.main.async {
                            guard self.frontPID == pid else { return }
                            self.touchWin(id)
                            if let i = self.zorderSnapshot.firstIndex(where: { $0.1 == id }), i > 0 {
                                self.zorderSnapshot.insert(self.zorderSnapshot.remove(at: i), at: 0)
                            }
                        }
                    }
                }
            })
        for name in [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
        ] {
            observers.append(
                ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                    if name == NSWorkspace.didTerminateApplicationNotification,
                        let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    {
                        self?.mru.removeAll { $0 == app.processIdentifier }
                        self?.tabs[app.processIdentifier] = nil
                        self?.tabsAt[app.processIdentifier] = nil
                        self?.tabsLoading[app.processIdentifier] = nil
                        self?.tabErrors[app.processIdentifier] = nil
                    }
                    if name == NSWorkspace.didLaunchApplicationNotification,
                        let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                        app.activationPolicy == .regular, let path = app.bundleURL?.path,
                        self?.installed.contains(where: { $0.path == path }) == false
                    {
                        self?.installedAt = .distantPast
                    }
                    self?.scheduleRefresh()
                })
        }
        if let front = NSWorkspace.shared.frontmostApplication { setFront(front) }
        observers.append(
            NotificationCenter.default.addObserver(forName: Icons.didLoad, object: nil, queue: .main) { [weak self] n in
                guard let self, self.shown, let specs = n.userInfo?["specs"] as? Set<String>,
                    specs.contains(where: { $0.hasPrefix("app:") })
                else { return }
                self.view.needsDisplay = true
            })
        observers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                guard let self, self.active else { return }
                self.presentationScreen = self.targetScreen()
                self.refreshNow(force: true)
                self.rebuild()
            })
    }

    @discardableResult
    private func setFront(_ app: NSRunningApplication) -> Bool {
        let pid = app.processIdentifier
        frontPID = pid
        let path = app.bundleURL?.path
        let names = [
            app.bundleIdentifier, app.localizedName, path, app.bundleURL?.deletingPathExtension().lastPathComponent,
        ]
        .compactMap { $0?.lowercased() }
        lock.lock()
        let expected = Self.anticipated(pid, expectedFront)
        if expected { expectedFront = (0, .distantPast) }
        let changed = captureFrontPID != 0 && captureFrontPID != pid && !expected
        captureFrontPID = pid
        frontNames = names
        if changed { resetTapSession() }
        let passes = frontNames.contains(where: tcfg.pass.contains)
        lock.unlock()
        if changed && active { cancel() }
        return !changed && !passes
    }

    static func anticipated(_ pid: pid_t, _ expected: (pid: pid_t, until: Date), now: Date = Date()) -> Bool {
        pid != 0 && expected.pid == pid && now < expected.until
    }

    private func expectFront(_ pid: pid_t) {
        lock.lock()
        expectedFront = (pid, Date() + 2)
        lock.unlock()
    }

    private func touch(_ pid: pid_t) {
        mru.removeAll { $0 == pid }
        mru.insert(pid, at: 0)
    }

    private func touchWin(_ id: CGWindowID) {
        wmru.removeAll { $0 == id }
        wmru.insert(id, at: 0)
        if wmru.count > 300 { wmru.removeLast() }
    }

    private func seed(_ order: [(pid_t, CGWindowID)]) {
        let seen = mru
        for (pid, _) in order.reversed() { touch(pid) }
        for (_, wid) in order.reversed() { touchWin(wid) }
        if let front = NSWorkspace.shared.frontmostApplication { touch(front.processIdentifier) }
        for pid in seen.reversed() { touch(pid) }
    }

    private func scheduleRefresh(_ delay: Double = 0.25) {
        guard active || cfg.enabled && tapped else { return }
        refreshWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.refreshNow(force: true) }
        refreshWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    static func axApp(_ pid: pid_t) -> AXUIElement { AX.app(pid, timeout: 0.15) }

    static func zorder() -> [(pid_t, CGWindowID)] {
        let list =
            CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return list.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0, let pid = w[kCGWindowOwnerPID as String] as? Int,
                let id = w[kCGWindowNumber as String] as? Int
            else { return nil }
            return (pid_t(pid), CGWindowID(id))
        }
    }

    private func refreshNow(force: Bool = false) {
        guard active || cfg.enabled && currentTap != nil else { return }
        guard AXIsProcessTrusted(), force || Date().timeIntervalSince(snapshotAt) > 1 else { return }
        if refreshing {
            refreshAgain = refreshAgain || force
            return
        }
        refreshing = true
        let epoch = refreshEpoch
        if cfg.badges && !refreshingBadges {
            refreshingBadges = true
            badgeWork.async {
                let badges = Self.dockBadges()
                DispatchQueue.main.async {
                    guard self.refreshEpoch == epoch else { return }
                    self.refreshingBadges = false
                    guard self.cfg.badges, self.active || self.currentTap != nil else { return }
                    self.badges = badges
                    if self.active { self.rebuild() }
                }
            }
        }
        work.async {
            let pids = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
                .map(\.processIdentifier).filter { $0 != getpid() }
            let records = Self.windows(pids)
            let order = Self.zorder()
            DispatchQueue.main.async {
                guard self.refreshEpoch == epoch else { return }
                self.refreshing = false
                if self.active || self.cfg.enabled && self.currentTap != nil {
                    if self.snapshotAt == .distantPast { self.seed(order) }
                    self.snap = records
                    self.zorderSnapshot = order
                    self.snapshotAt = Date()
                    if self.active { self.rebuild() }
                }
                if self.refreshAgain {
                    self.refreshAgain = false
                    self.refreshNow(force: true)
                }
            }
        }
    }

    static func windows(_ pids: [pid_t]) -> [WinRec] {
        let cg =
            CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let want = Set(pids)
        var info: [CGWindowID: (pid: pid_t, frame: CGRect, on: Bool, name: String)] = [:]
        for w in cg {
            guard (w[kCGWindowLayer as String] as? Int) == 0, let p = w[kCGWindowOwnerPID as String] as? Int,
                want.contains(pid_t(p)),
                let id = w[kCGWindowNumber as String] as? Int
            else { continue }
            var r = CGRect.zero
            if let b = w[kCGWindowBounds as String] as? NSDictionary {
                r = CGRect(dictionaryRepresentation: b) ?? .zero
            }
            if (w[kCGWindowAlpha as String] as? Double ?? 1) <= 0 { continue }
            info[CGWindowID(id)] = (
                pid_t(p), r, w[kCGWindowIsOnscreen as String] as? Bool ?? false,
                w[kCGWindowName as String] as? String ?? ""
            )
        }
        let gate = NSLock()
        var out: [WinRec] = []
        var seen = Set<CGWindowID>()
        var readable = Set<pid_t>()
        DispatchQueue.concurrentPerform(iterations: pids.count) { i in
            let pid = pids[i]
            var mine: [WinRec] = []
            for w in (AX.attr(axApp(pid), kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
                AXUIElementSetMessagingTimeout(w, 0.15)
                guard (AX.attr(w, kAXSubroleAttribute) as? String) == kAXStandardWindowSubrole as String,
                    let id = AX.id(w)
                else { continue }
                let c = info[id]
                mine.append(
                    WinRec(
                        pid: pid, wid: id, title: AX.attr(w, kAXTitleAttribute) as? String ?? "", ax: w,
                        minimized: AX.attr(w, kAXMinimizedAttribute) as? Bool ?? false, onScreen: c?.on ?? false,
                        frame: c?.frame ?? AX.frame(w) ?? .zero))
            }
            gate.lock()
            out += mine
            mine.forEach { seen.insert($0.wid) }
            if !mine.isEmpty { readable.insert(pid) }
            gate.unlock()
        }
        let named = CGPreflightScreenCaptureAccess()
        let remaining = info.filter {
            !seen.contains($0.key) && $0.value.frame.width >= 120 && $0.value.frame.height >= 80
                && (!named || !$0.value.name.isEmpty)
        }
        for (id, c) in remaining where c.on && !readable.contains(c.pid) {
            out.append(
                WinRec(pid: c.pid, wid: id, title: c.name, ax: nil, minimized: false, onScreen: true, frame: c.frame))
        }
        let others = remaining.filter { !$0.value.on }
        if !others.isEmpty, let spaces = SLS.elsewhere(Array(others.keys)) {
            for (id, c) in others where spaces.contains(id) {
                out.append(
                    WinRec(
                        pid: c.pid, wid: id, title: c.name, ax: nil, minimized: false, onScreen: false, frame: c.frame))
            }
        }
        return out
    }

    static func dockBadges() -> [String: String] {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return [:]
        }
        var out: [String: String] = [:]
        for list in (AX.attr(axApp(dock.processIdentifier), kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
            for item in (AX.attr(list, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                guard let label = AX.attr(item, "AXStatusLabel") as? String, !label.isEmpty,
                    let url = AX.attr(item, kAXURLAttribute) as? URL
                else { continue }
                out[url.standardizedFileURL.path] = label
            }
        }
        return out
    }

    private func included(_ app: NSRunningApplication) -> Bool {
        app.activationPolicy == .regular && app.processIdentifier != getpid() && (cfg.hidden || !app.isHidden)
            && !SwitchCfg.matches(cfg.excluded, app)
    }

    private func targetScreen() -> NSScreen? {
        if cfg.display == "mouse" { return Theme.mouseScreen }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if let wid = zorderSnapshot.first(where: { $0.0 == front })?.1,
            let w = snap.first(where: { $0.wid == wid }), let s = Switcher.screen(containing: w.frame)
        {
            return s
        }
        return NSScreen.main
    }

    static func screen(containing r: CGRect) -> NSScreen? {
        let h = NSScreen.screens.first?.frame.height ?? 0
        let c = CGPoint(x: r.midX, y: h - r.midY)
        return NSScreen.screens.first { $0.frame.contains(c) }
    }

    private func build() -> [SwitchItem] {
        let running = NSWorkspace.shared.runningApplications
        let apps = running.filter(included)
        if !cfg.pinned.isEmpty || !query.isEmpty && cfg.launch {
            runningPaths = Set(running.compactMap { $0.bundleURL?.path })
        }
        let byPid = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        let rank = Dictionary(mru.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let z = zorderSnapshot
        var zr: [CGWindowID: Int] = [:]
        for (i, w) in z.enumerated() where zr[w.1] == nil { zr[w.1] = i }
        let wr = Dictionary(wmru.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let onNow = Set(z.map(\.1))
        let space = cfg.scope != "all"
        let screen = cfg.display != "all" || cfg.scope == "screen" ? targetScreen() : nil

        var wins = snap.filter { w in
            guard let app = byPid[w.pid] else { return false }
            if w.minimized && !cfg.minimized { return false }
            let on = onNow.contains(w.wid)
            if space && !(on || w.minimized || app.isHidden && w.ax != nil) { return false }
            if let screen, Switcher.screen(containing: w.frame)?.frame != screen.frame { return false }
            return true
        }
        wins.sort { a, b in
            let za = zr[a.wid], zb = zr[b.wid]
            if za != nil || zb != nil { return (za ?? .max) < (zb ?? .max) }
            let ma = wr[a.wid] ?? .max, mb = wr[b.wid] ?? .max
            if ma != mb { return ma < mb }
            return (rank[a.pid] ?? .max, a.pid, a.wid) < (rank[b.pid] ?? .max, b.pid, b.wid)
        }
        var per: [pid_t: [WinRec]] = [:]
        var ordinal: [CGWindowID: Int] = [:]
        for w in wins {
            per[w.pid, default: []].append(w)
            ordinal[w.wid] = per[w.pid]?.count
        }
        let anyWin = Set(snap.map(\.pid))
        var tabN: [CGWindowID: Int] = [:], memo: [CGWindowID: String] = [:]
        for (pid, ts) in tabs {
            guard per[pid] != nil else { continue }
            let ids = Self.scripted(ts, snap.filter { $0.pid == pid })
            for t in ts {
                guard let w = ids[t.window] else { continue }
                tabN[w, default: 0] += 1
                if t.active { memo[w] = Thumbs.browserKey(pid, t) }
            }
        }

        func appItem(_ a: NSRunningApplication) -> SwitchItem {
            var it = SwitchItem(
                kind: .app, pid: a.processIdentifier, app: a, path: a.bundleURL?.path ?? "",
                bundle: a.bundleIdentifier ?? "",
                name: a.localizedName ?? "", title: a.localizedName ?? "")
            it.hidden = a.isHidden
            it.count = per[a.processIdentifier]?.count ?? 0
            it.previewWindow = per[a.processIdentifier]?.first?.wid ?? 0
            it.ax = per[a.processIdentifier]?.first?.ax
            it.minimized = per[a.processIdentifier]?.first?.minimized ?? false
            it.memo = memo[it.previewWindow] ?? ""
            if cfg.badges { it.badge = badges[it.path] ?? "" }
            return it
        }
        func winItem(_ w: WinRec, _ a: NSRunningApplication, _ depth: Int) -> SwitchItem {
            var it = appItem(a)
            it.kind = .window
            it.wid = w.wid
            it.ordinal = ordinal[w.wid] ?? 1
            it.ax = w.ax
            it.title = w.title.isEmpty ? it.name : w.title
            it.minimized = w.minimized
            it.depth = depth
            it.count = tabN[w.wid] ?? 0
            it.memo = memo[w.wid] ?? ""
            if depth > 0 { it.badge = "" }
            return it
        }
        let appsOK: (NSRunningApplication) -> Bool = { a in
            if per[a.processIdentifier] != nil { return true }
            if !anyWin.contains(a.processIdentifier) { return self.cfg.windowless }
            return false
        }
        let sortedApps = apps.filter(appsOK).sorted {
            (rank[$0.processIdentifier] ?? .max, $0.processIdentifier) < (
                rank[$1.processIdentifier] ?? .max, $1.processIdentifier
            )
        }

        if let d = drill {
            guard let a = byPid[d.pid] else { return [] }
            if !d.tabs { return (per[d.pid] ?? []).map { winItem($0, a, 0) } }
            guard d.wid == 0 || per[d.pid]?.contains(where: { $0.wid == d.wid }) == true else { return [] }
            return d.native.isEmpty ? tabItems(a, depth: 0, per[d.pid] ?? [], only: d.wid) : d.native
        }
        let inline = cfg.tabs && currentLayout == "list"
        var out: [SwitchItem] = []
        switch !query.isEmpty && mode == "apps" ? "grouped" : mode {
        case "windows":
            for w in wins { if let a = byPid[w.pid] { out.append(winItem(w, a, 0)) } }
            for a in sortedApps where per[a.processIdentifier] == nil { out.append(appItem(a)) }
        case "grouped":
            for a in sortedApps {
                out.append(appItem(a))
                if let ws = per[a.processIdentifier], ws.count > 1 || inline || !query.isEmpty {
                    out += ws.map { winItem($0, a, 1) }
                }
            }
        default:
            out = sortedApps.map(appItem)
        }
        if inline { out = withTabs(out, byPid, per) }
        return pin(out)
    }

    private var filtersWindows: Bool { cfg.scope != "all" || cfg.display != "all" || !cfg.minimized }

    private func tabItems(_ a: NSRunningApplication, depth: Int, _ wins: [WinRec], only: CGWindowID = 0) -> [SwitchItem]
    {
        let ts = tabs[a.processIdentifier] ?? []
        let ids = Self.scripted(ts, snap.filter { $0.pid == a.processIdentifier })
        let scoped = filtersWindows
        let eligible = Set(wins.map(\.wid))
        return ts.compactMap { t in
            let wid = ids[t.window] ?? 0
            if only != 0 && wid != only || scoped && !eligible.contains(wid) { return nil }
            var it = SwitchItem(
                kind: .tab, pid: a.processIdentifier, app: a, path: a.bundleURL?.path ?? "",
                bundle: a.bundleIdentifier ?? "",
                name: a.localizedName ?? "", title: t.title.isEmpty ? "Untitled" : t.title)
            it.tab = (t.windowIndex, t.index)
            it.browserTab = t
            it.tabWindow = wid
            it.depth = depth
            it.hidden = a.isHidden
            it.memo = Thumbs.browserKey(a.processIdentifier, t)
            if t.active { it.previewWindow = wid }
            return it
        }
    }

    private static func scripted(_ ts: [Tabs.Row], _ wins: [WinRec]) -> [Int: CGWindowID] {
        let windows = Dictionary(ts.map { ($0.window, $0.windowTitle) }, uniquingKeysWith: { first, _ in first })
        if windows.count == 1, let id = windows.keys.first, windows[id]?.isEmpty == true,
            wins.count == 1, let win = wins.first
        {
            return [id: win.wid]
        }
        let candidates = windows.compactMap { id, title -> (Int, CGWindowID)? in
            guard !title.isEmpty else { return nil }
            let matches = wins.filter { $0.title == title || $0.title.hasPrefix(title + " - ") }
            guard matches.count == 1, let win = matches.first else { return nil }
            return (id, win.wid)
        }
        let unique = Dictionary(grouping: candidates, by: \.1)
        return Dictionary(
            unique.values.filter { $0.count == 1 }.flatMap { $0 }, uniquingKeysWith: { first, _ in first })
    }

    private func withTabs(_ list: [SwitchItem], _ byPid: [pid_t: NSRunningApplication], _ per: [pid_t: [WinRec]])
        -> [SwitchItem]
    {
        var out: [SwitchItem] = []
        var last: [pid_t: Int] = [:]
        for (i, it) in list.enumerated() { last[it.pid] = i }
        for (i, it) in list.enumerated() {
            out.append(it)
            guard i == last[it.pid], let a = byPid[it.pid], tabs[it.pid]?.isEmpty == false else { continue }
            out += tabItems(a, depth: it.depth + 1, per[it.pid] ?? [])
        }
        return out
    }

    private func pin(_ list: [SwitchItem]) -> [SwitchItem] {
        guard !cfg.pinned.isEmpty, drill == nil else { return list }
        var groups = [[SwitchItem]](repeating: [], count: cfg.pinned.count)
        var rest: [SwitchItem] = []
        for var item in list {
            if let position = cfg.pinned.firstIndex(where: {
                SwitchCfg.matches($0, bundle: item.bundle, name: item.name, path: item.path)
            }) {
                item.pinned = true
                groups[position].append(item)
            } else {
                rest.append(item)
            }
        }
        var head: [SwitchItem] = []
        var seen = Set(list.map(\.path))
        for (index, p) in cfg.pinned.enumerated() {
            if !groups[index].isEmpty {
                head.append(contentsOf: groups[index])
            } else if let pin = Switcher.resolve(p), seen.insert(pin.path).inserted,
                canLaunch(pin, running: runningPaths)
            {
                var it = pin.item
                it.pinned = true
                head.append(it)
            }
        }
        return head + rest
    }

    private func canLaunch(_ it: Installed, running: Set<String>) -> Bool {
        !running.contains(it.path)
            && !cfg.excluded.contains { SwitchCfg.matches($0, bundle: it.bundle, name: it.name, path: it.path) }
    }

    static func appName(_ path: String) -> String {
        let name = FileManager.default.displayName(atPath: path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    private static var resolved: [String: (app: Installed, at: Date)] = [:]

    private static func resolve(_ s: String) -> Installed? {
        if let hit = resolved[s], Date().timeIntervalSince(hit.at) < 5,
            FileManager.default.fileExists(atPath: hit.app.path)
        {
            return hit.app
        }
        resolved[s] = nil
        guard let url = Host.appURL(s), FileManager.default.fileExists(atPath: url.path) else { return nil }
        let app = Installed(url)
        if resolved.count >= 128 { resolved.removeAll() }
        resolved[s] = (app, Date())
        return app
    }

    private func initial(_ list: [SwitchItem], back: Bool) -> Int {
        guard list.count > 1 else { return 0 }
        if back { return list.count - 1 }
        let front = frontPID
        let perWindow = mode == "windows"
        let ar = Dictionary(mru.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        if !perWindow {
            return list.indices.lazy.filter {
                let item = list[$0]
                return item.pid != front && item.kind != .launch && item.depth == 0
            }.min { (ar[list[$0].pid] ?? .max) < (ar[list[$1].pid] ?? .max) } ?? 1
        }

        let z = zorderSnapshot
        let top = z.first { $0.0 == front }?.1
        let zr = Dictionary(z.enumerated().map { ($1.1, $0) }, uniquingKeysWith: { a, _ in a })
        let wr = Dictionary(wmru.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        func rec(_ it: SwitchItem) -> Int {
            let a = ar[it.pid] ?? 9_999
            if it.wid != 0 { return zr[it.wid] ?? wr[it.wid].map { 10_000 + $0 } ?? 20_000 + a }
            return 30_000 + a
        }
        return list.indices.lazy.filter {
            let it = list[$0]
            return it.kind != .launch && !(it.pid == front && (it.kind == .app || it.wid == top))
        }.min { rec(list[$0]) < rec(list[$1]) } ?? 1
    }

    private static let modifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
    private static let actionKeys: Set<String> = ["q", "h", "w", "m", "n", "f"]

    private static func printable(_ chars: String) -> Bool {
        !chars.isEmpty && chars.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }

    private static func startsSearch(_ code: Int, _ flags: CGEventFlags, _ chars: String, _ cfg: TapCfg) -> Bool {
        if cfg.search >= 0 && code == cfg.search { return true }
        let key = Keys.name(code)
        return cfg.type && (cfg.code < 0 || code != cfg.code) && !["`", "\\"].contains(key) && printable(chars)
            && !flags.contains(.maskAlternate) && !(flags.contains(.maskShift) && actionKeys.contains(key))
    }

    private func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if type == .keyUp {
            let code = Int(e.getIntegerValueField(.keyboardEventKeycode))
            let matched = consumedKeys.removeValue(forKey: code) != nil
            return matched && captureAcceptsInputLocked && canConsume()
        }
        guard captureAcceptsInputLocked else { return false }
        let c = tcfg
        let id = tstate.id
        let foreground = captureFrontPID
        let flags = e.flags
        let have = flags.intersection(Self.modifiers)
        if type == .flagsChanged {
            if tstate.active && !tstate.sticky && !have.isSuperset(of: c.mods), canConsume() {
                tstate.active = false
                DispatchQueue.main.async { if self.ownsSession(id, foreground: foreground) { self.commit() } }
            }
            return false
        }
        guard type == .keyDown else { return false }
        let code = Int(e.getIntegerValueField(.keyboardEventKeycode))
        let repeatKey = e.getIntegerValueField(.keyboardEventAutorepeat) != 0
        if repeatKey {
            guard let owner = consumedKeys[code], canConsume() else { return false }
            if !tstate.active || owner != id { return true }
        } else if !tstate.active {
            let triggerMods = c.mods.contains(.maskShift) ? have : have.subtracting(.maskShift)
            guard code == c.code, triggerMods == c.mods,
                !frontNames.contains(where: c.pass.contains), canConsume()
            else { return false }
            let next = id + 1
            consumedKeys[code] = next
            tstate = TapState(id: next, active: true, sticky: c.sticky || c.mods.isEmpty)
            let back = !c.mods.contains(.maskShift) && flags.contains(.maskShift)
            DispatchQueue.main.async {
                guard self.session < next, self.captureAcceptsInput,
                    self.checkForeground(foreground)
                else { return }
                self.session = next
                self.begin(back: back)
            }
            return true
        } else {
            guard canConsume() else { return false }
            consumedKeys[code] = id
        }
        var chars = ""
        if code != c.code || tstate.searching {
            var len = 0
            var buf = [UniChar](repeating: 0, count: 16)
            e.keyboardGetUnicodeString(maxStringLength: buf.count, actualStringLength: &len, unicodeString: &buf)
            chars = String(utf16CodeUnits: buf, count: min(len, buf.count))
        }
        if !tstate.searching && Self.startsSearch(code, flags, chars, c) {
            tstate.searching = true
            tstate.sticky = true
        }
        DispatchQueue.main.async {
            if self.ownsSession(id, foreground: foreground) { self.key(code, flags, chars, repeatKey: repeatKey) }
        }
        return true
    }

    private func canConsume() -> Bool {
        if isTrusted() { return true }
        interruptCaptureLocked()
        return false
    }

    private var captureAcceptsInput: Bool {
        lock.lock()
        defer { lock.unlock() }
        return captureAcceptsInputLocked
    }

    private var captureAcceptsInputLocked: Bool {
        captureRequested && tcfg.code >= 0 && tapLoop != nil && !captureSuspended && !captureInterrupted
    }

    private func ownsSession(_ id: Int, foreground: pid_t) -> Bool {
        lock.lock()
        let current = session == id && captureAcceptsInputLocked && captureFrontPID == foreground
        lock.unlock()
        return current && checkForeground(foreground)
    }

    private func checkForeground(_ expected: pid_t) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != expected else { return true }
        return setFront(app)
    }

    private func checkMods() {
        guard active else { return }
        let have = CGEventSource.flagsState(.combinedSessionState).intersection(Self.modifiers)
        lock.lock()
        let release =
            tstate.id == session && tstate.active && !tstate.sticky && !have.isSuperset(of: tcfg.mods) && canConsume()
        if release { tstate.active = false }
        let foreground = captureFrontPID
        lock.unlock()
        if release && checkForeground(foreground) { commit() }
    }

    func show(
        mode m: String? = nil, layout l: String? = nil, search: Bool = false, query q: String = "", back: Bool = false
    ) {
        if active { finish() }
        override = (m, l)
        lock.lock()
        session = tstate.id + 1
        tstate = TapState(id: session, active: true, sticky: true, searching: search || !q.isEmpty)
        lock.unlock()
        begin(back: back, sticky: true, search: search || !q.isEmpty)
        if !q.isEmpty { setQuery(q) }
        present()
    }

    private func begin(back: Bool, sticky: Bool = false, search: Bool = false) {
        if !cfgLoaded { reload() }
        if !sticky { override = (nil, nil) }
        active = true
        shown = false
        moved = false
        presentationScreen = nil
        backwards = back
        searching = search
        query = ""
        levels = []
        if !tabsAt.isEmpty, tabsAt.values.contains(where: { Date().timeIntervalSince($0) > 5 }) { clearTabs() }
        base = build()
        items = base
        if items.isEmpty { refreshNow(force: true) }
        index = initial(items, back: back)
        showWork?.cancel()
        if !sticky {
            let owner = session
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.session == owner else { return }
                self.present()
            }
            showWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, cfg.delay), execute: work)
            modTimer?.invalidate()
            modTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.checkMods() }
        }
        if !items.isEmpty { refreshNow() }
    }

    private var thumbWidth: CGFloat { max(160, cfg.size * 2.6) }
    private var currentLayout: String { searching ? "list" : layoutKind }

    private func rebuild() {
        let chosen = items.indices.contains(index) ? items[index] : nil
        base = build()
        apply(keep: shown || moved || !query.isEmpty || drill != nil ? chosen?.key : nil)
    }

    private func capturePreviews() {
        guard shown, capturesPreviews else { return }
        capture(view.previewIDs())
    }

    private func capture(_ ids: [CGWindowID]) {
        let scale = (presentationScreen ?? targetScreen())?.backingScaleFactor ?? 2
        let visible = Set(ids)
        let memos = Dictionary(
            items.lazy.filter { !$0.memo.isEmpty && visible.contains($0.previewID) }
                .map { ($0.previewID, $0.memo) }, uniquingKeysWith: { first, _ in first })
        Thumbs.capture(
            ids, memos: memos, width: cfg.previewStyle.captureWidth(thumbWidth * scale), style: cfg.previewStyle
        ) { [weak self] ids in
            guard let self, self.active else { return }
            if self.shown { self.view.previewArrived(ids) }
        }
    }

    private func apply(keep: String?) {
        let previous = items.indices.contains(index) ? items[index] : nil
        if query.isEmpty {
            items = base
        } else {
            let search = SwitcherSearch(query)
            var scored: [(Int, Int, SwitchItem)] = []
            for (i, it) in base.enumerated() {
                let label = it.title(for: cfg.previewStyle, titles: cfg.titles)
                let windowOnly = mode == "apps" && drill == nil && it.kind == .window
                if let score = search.score(title: label, name: it.name, windowOnly: windowOnly) {
                    scored.append((score, i, it))
                }
            }
            scored.sort { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1 }
            items = scored.map {
                var it = $0.2
                it.depth = 0
                return it
            }
            if cfg.launch && drill == nil {
                let running = runningPaths.union(base.map(\.path))
                var extra: [(Int, Installed)] = []
                for it in installedApps() where canLaunch(it, running: running) {
                    if let s = search.score(it.name) { extra.append((s, it)) }
                }
                items += extra.sorted { $0.0 > $1.0 }.prefix(6).map { $0.1.item }
            }
        }
        if let keep, let i = items.firstIndex(where: { $0.key == keep }) {
            index = i
        } else if let keep, let previous, previous.key == keep {
            index = min(index, items.count)
            items.insert(SwitchItem(kind: previous.kind, missingKey: keep), at: index)
        } else if !query.isEmpty || drill != nil {
            index = query.isEmpty ? Self.front(items) : 0
        } else {
            index = min(index, max(0, items.count - 1))
            if !moved { index = initial(items, back: backwards) }
        }
        render()
    }

    private func installedApps() -> [Installed] {
        if Date().timeIntervalSince(installedAt) > 300 {
            installedAt = Date()
            appScan.async {
                let list = Switcher.scanApps()
                DispatchQueue.main.async {
                    self.installed = list
                    if self.active && !self.query.isEmpty {
                        self.apply(keep: self.items.indices.contains(self.index) ? self.items[self.index].key : nil)
                    }
                }
            }
        }
        return installed
    }

    static func scanApps() -> [Installed] {
        let fm = FileManager.default
        var out: [Installed] = []
        var seen = Set<String>()
        func scan(_ dir: String, _ depth: Int) {
            for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where !name.hasPrefix(".") {
                let p = dir + "/" + name
                if name.hasSuffix(".app") {
                    let n = String(name.dropLast(4))
                    if seen.insert(n).inserted { out.append(Installed(URL(fileURLWithPath: p))) }
                } else if depth > 0 {
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue { scan(p, depth - 1) }
                }
            }
        }
        for d in [
            "/Applications", "/System/Applications", NSHomeDirectory() + "/Applications",
            "/System/Library/CoreServices/Applications",
        ] {
            scan(d, 1)
        }
        return out.sorted { $0.name < $1.name }
    }

    private func startSearch() {
        cancelNativeTabRequest()
        searching = true
        lock.lock()
        if tstate.id == session {
            tstate.searching = true
            tstate.sticky = true
        }
        lock.unlock()
        if cfg.tabs && layoutKind != "list" { rebuild() }
        present()
        watchClicks()
    }

    private func setQuery(_ q: String) {
        if !searching { startSearch() }
        let needsBuild = query.isEmpty != q.isEmpty
        query = String(q.unicodeScalars.prefix(256))
        moved = false
        if needsBuild { base = build() }
        apply(keep: nil)
        if !shown { present() }
    }

    private func key(_ code: Int, _ f: CGEventFlags, _ chars: String, repeatKey: Bool = false) {
        guard active else { return }
        let k = Keys.name(code)
        let shift = f.contains(.maskShift), alt = f.contains(.maskAlternate)
        if repeatKey {
            let navigation = ["tab", "left", "right", "up", "down", "pageup", "pagedown", "home", "end", "`"]
            let emacs = f.contains(.maskControl) && (k == "n" || k == "p")
            let typing = searching && (k == "delete" || Self.printable(chars)) && !f.contains(.maskCommand)
            guard code == tcfg.code || navigation.contains(k) || emacs || typing else { return }
        }
        let wasSearching = searching
        if !searching && Self.startsSearch(code, f, chars, tcfg) {
            startSearch()
            if code == tcfg.search { return }
        }
        if code >= 0 && code == tcfg.code && !(searching && k.count == 1) {
            step(shift && !tcfg.mods.contains(.maskShift) ? -1 : 1)
            return
        }
        if f.contains(.maskControl), k == "n" || k == "p" {
            step(k == "n" ? 1 : -1)
            return
        }
        if wasSearching, f.contains(.maskCommand), k == "v", let s = NSPasteboard.general.string(forType: .string) {
            let line = String(s.unicodeScalars.prefix(256)).prefix { !$0.isNewline }
            if !line.isEmpty { setQuery(query + line) }
            return
        }
        switch k {
        case "escape":
            if !query.isEmpty { setQuery("") } else if drill != nil { back() } else { cancel() }
        case "enter": if !retryTabs(all: alt) { commit() }
        case "left": move(dx: -1, dy: 0)
        case "right": move(dx: 1, dy: 0)
        case "up": move(dx: 0, dy: -1)
        case "down":
            if !repeatKey, cfg.windowDrill, !searching, currentLayout != "list", navigationColumns >= items.count,
                deeper()
            {
                return
            }
            move(dx: 0, dy: 1)
        case "pageup": step(-5)
        case "pagedown": step(5)
        case "home": select(0)
        case "end": select(items.count - 1)
        case "`" where !searching: sameApp(shift ? -1 : 1)
        case "\\" where !searching: deeper()
        case "delete":
            guard !query.isEmpty else { break }
            if alt || f.contains(.maskCommand) {
                var q = alt ? query : ""
                while q.last == " " { q.removeLast() }
                while let c = q.last, c != " " { q.removeLast() }
                setQuery(q)
            } else {
                setQuery(String(query.dropLast()))
            }
        default:
            let text = Self.printable(chars)
            if searching {
                if text { setQuery(query + chars) }
            } else if Self.actionKeys.contains(k) {
                act(k, force: alt)
            } else if let n = Int(k), n >= 1, n <= items.count {
                index = n - 1
                commit()
            } else if text, let c = chars.lowercased().first {
                let order = items.indices.map { (index + 1 + $0) % items.count }
                if let i = order.first(where: {
                    items[$0].title(for: cfg.previewStyle, titles: cfg.titles).lowercased().first == c
                }) {
                    select(i)
                }
            }
        }
    }

    func send(_ chord: String) -> Bool {
        let (mods, k) = Keys.split(chord)
        let code = Keys.code(k) ?? -1
        let chars = k.count == 1 ? (mods.contains("shift") ? k.uppercased() : k) : k == "space" ? " " : ""
        key(code, Host.flags(mods), chars)
        return active
    }

    func step(_ d: Int) {
        guard !items.isEmpty else { return }
        moved = true
        let count = items.count
        index = (index + d % count + count) % count
        if shown {
            _ = view.select(index)
            capturePreviews()
        }
    }

    func select(_ i: Int) {
        guard items.indices.contains(i) else { return }
        moved = true
        index = i
        if shown {
            _ = view.select(index)
            capturePreviews()
        }
    }

    private var navigationColumns: Int {
        if currentLayout == "list" { return 1 }
        if shown { return view.columns }
        let width = (targetScreen()?.visibleFrame.width ?? 1200) - 80
        return view.gridColumns(
            items, layout: currentLayout, size: cfg.size, thumb: thumbWidth,
            titles: cfg.titles, style: cfg.previewStyle, width: width)
    }

    private func move(dx: Int, dy: Int) {
        let cols = navigationColumns
        if dy < 0, drill != nil, !searching, index < cols {
            back()
            return
        }
        guard !items.isEmpty else { return }
        if cols == 1 || dy == 0 {
            step(dx + dy)
            return
        }
        moved = true
        let row = index / cols + dy
        guard row >= 0, row * cols < items.count else { return }
        select(min(items.count - 1, row * cols + index % cols))
    }

    @discardableResult private func deeper(_ direction: Int = 1) -> Bool {
        guard items.indices.contains(index), !items[index].unavailable, let app = items[index].app, !app.isTerminated
        else { return false }
        let it = items[index]
        switch it.kind {
        case .app where it.count > 1: push(Level(pid: it.pid, crumb: it.name, from: it.key), direction)
        case .app where it.count == 1, .window: return tabsOf(it, app)
        default: return false
        }
        return true
    }

    private func tabsOf(_ it: SwitchItem, _ app: NSRunningApplication) -> Bool {
        let wid = it.kind == .window ? it.wid : it.previewWindow
        guard wid != 0 else { return false }
        let w = snap.first { $0.wid == wid && $0.pid == it.pid }
        let title = w?.title ?? it.title
        let name = title.range(of: " - " + it.name).map { String(title[..<$0.lowerBound]) } ?? title
        let crumb = (drill?.crumb ?? it.name) + " › " + (name.isEmpty ? "Window" : name)
        let privateCrumb = it.name + " › Window \(max(1, it.ordinal))"
        guard Tabs.kind(it.bundle) != nil else {
            guard let ax = it.kind == .window ? it.ax : w?.ax, AXIsProcessTrusted() else { return false }
            nativeTabs(it, app, wid, ax: ax, crumb, privateCrumb)
            return true
        }
        fetchTabs(app, explicit: true)
        push(Level(pid: it.pid, wid: wid, tabs: true, crumb: crumb, from: it.key, privateCrumb: privateCrumb))
        return true
    }

    private func push(_ level: Level, _ direction: Int = 1) {
        cancelNativeTabRequest()
        let wasShown = shown
        levels.append(level)
        query = ""
        base = build()
        items = base
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        index =
            level.tabs
            ? Self.front(items)
            : direction < 0 ? max(0, items.count - 1) : items.count > 1 && level.pid == front ? 1 : 0
        present()
        if wasShown { Motion.slide(view.layer, 1) }
    }

    private func back() {
        guard let level = levels.popLast() else { return }
        cancelNativeTabRequest()
        base = build()
        items = base
        index = items.firstIndex { $0.key == level.from } ?? (levels.isEmpty ? initial(items, back: backwards) : 0)
        moved = true
        render()
        Motion.slide(view.layer, -1)
    }

    private static func front(_ list: [SwitchItem]) -> Int {
        list.firstIndex { $0.kind == .tab && $0.previewWindow != 0 } ?? 0
    }

    private func sameApp(_ d: Int) {
        guard items.indices.contains(index) else { return }
        let it = items[index]
        if mode == "apps", drill == nil, it.kind == .app, it.count > 0 {
            push(Level(pid: it.pid, crumb: it.name, from: it.key), d)
            return
        }
        let same = items.indices.filter { items[$0].pid == it.pid && items[$0].kind != .app }
        guard !same.isEmpty else { return }
        let pos = same.firstIndex(of: index) ?? (d > 0 ? -1 : 0)
        select(same[(pos + d + same.count) % same.count])
    }

    private func cancelNativeTabRequest() {
        nativeTabRequest?.cancel()
        nativeTabRequest = nil
        nativeTabGeneration += 1
    }

    private func nativeTabs(
        _ it: SwitchItem, _ app: NSRunningApplication, _ wid: CGWindowID, ax: AXUIElement?, _ crumb: String,
        _ privateCrumb: String
    ) {
        cancelNativeTabRequest()
        let generation = nativeTabGeneration
        let request = DispatchWorkItem { [weak self] in
            let group = ax.flatMap {
                AXIsProcessTrusted() && !app.isTerminated && AX.id($0) == wid ? SwitcherNativeTabs.group(in: $0) : nil
            }
            DispatchQueue.main.async {
                guard let self, self.active, self.nativeTabGeneration == generation else { return }
                self.nativeTabRequest = nil
                guard let group, !app.isTerminated, self.items.indices.contains(self.index),
                    self.items[self.index].key == it.key, self.items[self.index].previewID == wid
                else { return }
                let rows = group.tabs.enumerated().map { i, tab in
                    var row = SwitchItem(
                        kind: .tab, pid: it.pid, app: app, path: it.path, bundle: it.bundle,
                        name: it.name, title: tab.title.isEmpty ? "Untitled" : tab.title)
                    row.tab = (Int(wid), i + 1)
                    row.tabWindow = wid
                    row.nativeTab = group
                    row.hidden = it.hidden
                    row.memo = Thumbs.tabKey(it.pid, wid, i + 1, tab.title)
                    if tab.selected { row.previewWindow = wid }
                    return row
                }
                self.push(
                    Level(
                        pid: it.pid, wid: wid, tabs: true, crumb: crumb, from: it.key, native: rows,
                        privateCrumb: privateCrumb))
            }
        }
        nativeTabRequest = request
        nativeTabQueue.async(execute: request)
    }

    private func fetchInlineTabs() {
        guard cfg.tabs, drill == nil, currentLayout == "list" else { return }
        var seen = Set<pid_t>()
        for it in base where seen.insert(it.pid).inserted {
            guard let app = it.app, Tabs.kind(it.bundle) != nil,
                Date().timeIntervalSince(tabsAt[it.pid] ?? .distantPast) > 5
            else { continue }
            fetchTabs(app, explicit: false)
        }
    }

    private func fetchTabs(_ app: NSRunningApplication, explicit: Bool) {
        let pid = app.processIdentifier, id = app.bundleIdentifier ?? ""
        guard !app.isTerminated, included(app), Tabs.kind(id) != nil else { return }
        if let pending = tabsLoading[pid], pending.explicit || !explicit { return }
        Tabs.prepare()
        let token = UUID()
        tabsLoading[pid] = (token, explicit)
        tabErrors[pid] = nil
        if explicit { tabs[pid] = nil }
        let request = BlockOperation {
            let result: Result<[Tabs.Row], Tabs.Failure> =
                app.isTerminated ? .failure(.read) : Tabs.list(id, ask: explicit)
            DispatchQueue.main.async {
                guard self.tabsLoading[pid]?.token == token else { return }
                self.tabsLoading[pid] = nil
                guard !app.isTerminated, self.included(app) else {
                    self.tabs[pid] = nil
                    return
                }
                self.tabsAt[pid] = Date()
                switch result {
                case .success(let rows): self.tabs[pid] = rows
                case .failure(let error):
                    self.tabs[pid] = nil
                    self.tabErrors[pid] = error.rawValue
                }
                if self.active { self.rebuild() }
            }
        }
        if explicit {
            DispatchQueue.global(qos: .userInitiated).async { request.start() }
        } else {
            Tabs.background.addOperation(request)
        }
    }

    private func clearTabs() {
        cancelTabReads()
        tabs = [:]
        tabsAt = [:]
        tabErrors = [:]
    }

    private func cancelTabReads() {
        Tabs.background.cancelAllOperations()
        tabsLoading = [:]
    }

    private func retryTabs(all: Bool) -> Bool {
        guard let d = drill, d.tabs, d.native.isEmpty, items.isEmpty, query.isEmpty,
            let app = NSRunningApplication(processIdentifier: d.pid)
        else { return false }
        if all, !filtersWindows, tabs[d.pid]?.isEmpty == false {
            let name = (app.localizedName ?? "Browser") + " › All Tabs"
            levels[levels.count - 1] = Level(pid: d.pid, tabs: true, crumb: name, from: d.from, privateCrumb: name)
            rebuild()
        } else {
            fetchTabs(app, explicit: true)
            render()
        }
        return true
    }

    private typealias Action = (title: String, key: String, icon: String)

    private func actions(_ it: SwitchItem) -> [Action] {
        guard !it.unavailable, let app = it.app, !app.isTerminated else { return [] }
        var choices: [Action] = [
            ("New Window", "n", "plus.rectangle"),
            it.hidden ? ("Show App", "h", "eye") : ("Hide App", "h", "eye.slash"),
        ]
        if it.kind != .tab, it.previewID != 0 {
            choices.append(it.minimized ? ("Restore", "m", "macwindow") : ("Minimize", "m", "minus"))
            choices.append(("Toggle Full Screen", "f", "arrow.up.left.and.arrow.down.right"))
            choices.append(("Close Window", "w", "xmark"))
        }
        choices.append(("Quit App", "q", "xmark.circle"))
        return choices
    }

    private static func windowAction(_ k: String, _ it: SwitchItem, _ app: NSRunningApplication) -> Bool {
        let wid = it.previewID
        guard wid != 0, AXIsProcessTrusted(), !app.isTerminated else { return false }
        guard let w = AX.window(app, id: wid, cached: it.ax), !app.isTerminated else { return false }
        if k == "w" {
            guard let b = AX.element(AX.attr(w, kAXCloseButtonAttribute)) else { return false }
            return AXUIElementPerformAction(b, kAXPressAction as CFString) == .success
        }
        let attribute = k == "m" ? kAXMinimizedAttribute as String : "AXFullScreen"
        guard let on = AX.attr(w, attribute) as? Bool else { return false }
        return AXUIElementSetAttributeValue(w, attribute as CFString, on ? kCFBooleanFalse : kCFBooleanTrue) == .success
    }

    private func act(_ k: String, force: Bool) {
        guard items.indices.contains(index) else { return }
        let it = items[index]
        guard let app = it.app, actions(it).contains(where: { $0.key == k }) else {
            Toast.show("Choose an available app or window", kind: "error")
            return
        }
        moved = true
        switch k {
        case "q":
            if !(force ? app.forceTerminate() : app.terminate()) { Toast.show("Couldn’t quit this app", kind: "error") }
        case "h":
            if !(app.isHidden ? app.unhide() : app.hide()) {
                Toast.show("Couldn’t change app visibility", kind: "error")
            }
        case "n":
            finish()
            commitItem(it, newWindow: true)
            return
        default:
            actq.async {
                let ok = Self.windowAction(k, it, app)
                DispatchQueue.main.async {
                    if !ok {
                        Toast.show(
                            AXIsProcessTrusted()
                                ? "Window unavailable. Reopen the switcher and try again"
                                : "Allow Accessibility in System Settings", kind: "error")
                    }
                    self.scheduleRefresh(0.15)
                }
            }
            return
        }
        scheduleRefresh(0.2)
    }

    private func present() {
        guard active else { return }
        showWork?.cancel()
        let p = panel ?? makePanel()
        panel = p
        let fresh = !shown
        if fresh { presentationScreen = targetScreen() }
        shown = true
        if fresh { applyTheme() } else { render() }
        if fresh {
            Motion.present(p, backdrop?.layer, anchor: CGPoint(x: p.frame.width / 2, y: p.frame.height / 2))
            if !tapped { p.makeKeyAndOrderFront(nil) } else { p.orderFrontRegardless() }
            NSAccessibility.post(element: view, notification: .layoutChanged)
            view.armHover()
            refreshNow()
            lock.lock()
            let sticky = tstate.sticky
            lock.unlock()
            if sticky { watchClicks() }
            Host.emit("switcher.open", ["count": items.count])
        }
    }

    func applyTheme() {
        guard let p = panel else { return }
        backdrop?.apply(Theme.current)
        p.hasShadow = Theme.current.shadow
        p.invalidateShadow()
        if shown { render() }
    }

    private func render() {
        guard shown, let p = panel else { return }
        fetchInlineTabs()
        let screen = presentationScreen ?? targetScreen() ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        let layout = currentLayout
        let wantsPreviews = layout == "previews" && cfg.previewStyle.needsScreenRecording
        let available = wantsPreviews && CGPreflightScreenCaptureAccess()
        if wantsPreviews && !available { Thumbs.clear() } else if capturesPreviews && !available { Thumbs.end() }
        capturesPreviews = available
        view.configure(
            layout: layout, size: cfg.size, thumb: thumbWidth, previewStyle: cfg.previewStyle, titles: cfg.titles,
            query: query, searching: searching || !query.isEmpty,
            hint: wantsPreviews && !available ? "Window previews need Screen Recording" : nil,
            max: NSSize(width: area.width - 80, height: area.height - 80))
        view.items = items
        if let d = drill, d.tabs, !cfg.titles || cfg.previewStyle != .clear {
            view.crumb = d.privateCrumb
        } else {
            view.crumb = drill?.crumb ?? ""
        }
        if let d = drill, d.tabs {
            if tabsLoading[d.pid] != nil {
                view.empty = "Loading tabs…"
            } else if let error = tabErrors[d.pid] {
                view.empty = error
            } else if tabs[d.pid]?.isEmpty == false {
                view.empty =
                    filtersWindows
                    ? "Can’t match this window. Press Return to retry" : "Can’t match this window. ⌥Return for all tabs"
            } else {
                view.empty = "No tabs. Press Return to retry"
            }
        } else {
            view.empty = refreshing ? "Loading windows…" : "No windows"
        }
        let size = view.measure()
        let y = min(area.maxY - size.height, area.midY - size.height / 2 + min(area.height * 0.06, 60))
        let frame = NSRect(
            x: (area.midX - size.width / 2).rounded(), y: y.rounded(), width: size.width, height: size.height)
        view.frame = NSRect(origin: .zero, size: size)
        if p.frame != frame { p.setFrame(frame, display: false) }
        _ = view.select(index)
        view.needsDisplay = true
        capturePreviews()
    }

    private func makePanel() -> HUDPanel {
        let p = HUDPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.setAccessibilityLabel("App switcher")
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .popUpMenu
        p.hasShadow = Theme.current.shadow
        p.hidesOnDeactivate = false
        p.acceptsMouseMovedEvents = true
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let b = Backdrop(frame: .zero)
        b.autoresizingMask = [.width, .height]
        view.wantsLayer = true
        b.content.addSubview(view)
        backdrop = b
        p.contentView = b
        view.onPick = { [weak self] i in
            self?.index = i
            self?.commit()
        }
        view.onMenu = { [weak self] i in self?.contextMenu(at: i) }
        view.onHover = { [weak self] i in
            self?.moved = true
            self?.index = i
            self?.capturePreviews()
        }
        view.onScroll = { [weak self] d in self?.step(d) }
        view.onBack = { [weak self] in self?.back() }
        view.onFix = { [weak self] in
            self?.cancel()
            AppPermissions.requestScreenRecording()
        }
        view.onKey = { [weak self] e in
            var f = CGEventFlags()
            if e.modifierFlags.contains(.shift) { f.insert(.maskShift) }
            if e.modifierFlags.contains(.option) { f.insert(.maskAlternate) }
            if e.modifierFlags.contains(.command) { f.insert(.maskCommand) }
            if e.modifierFlags.contains(.control) { f.insert(.maskControl) }
            self?.key(Int(e.keyCode), f, e.characters ?? "", repeatKey: e.isARepeat)
        }
        view.icon = { it, size in
            if it.unavailable { return nil }
            if !it.path.isEmpty, let icon = Icons.cached("app:" + it.path, size: size) { return icon }
            return it.app?.icon
        }
        view.thumb = { Thumbs.get($0.previewID, memo: $0.memo, tab: $0.kind == .tab, style: $1) }
        return p
    }

    private func contextMenu(at i: Int) -> NSMenu? {
        guard active, items.indices.contains(i), !items[i].unavailable else { return nil }
        let selected = items[i]
        index = i
        _ = view.select(i, reveal: false)
        lock.lock()
        if tstate.id == session { tstate.sticky = true }
        lock.unlock()
        watchClicks()
        let choices: [Action] = [("Switch To", "", "arrowshape.turn.up.forward")] + actions(selected)
        let key = selected.key, owner = session
        let menuItems = choices.map { action -> [String: Any] in
            let chord = action.key.isEmpty || searching ? "" : (cfg.search == "type" ? "shift+" : "") + action.key
            return ["name": action.title, "icon": "symbol:" + action.icon, "key": chord]
        }
        return Menus.build(menuItems) { [weak self] path in
            guard let self, self.active, self.session == owner, let action = path.first,
                choices.indices.contains(action),
                let row = self.items.firstIndex(where: {
                    $0.key == key && !$0.unavailable && $0.previewID == selected.previewID
                })
            else { return }
            self.index = row
            let command = choices[action].1
            if command.isEmpty { self.commit() } else { self.act(command, force: false) }
        }
    }

    private func watchClicks() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.active, let p = self.panel, !p.frame.contains(NSEvent.mouseLocation) else { return }
            self.cancel()
        }
    }

    private func finish() {
        cancelNativeTabRequest()
        if cfg.tabs && !tabsAt.isEmpty {
            cancelTabReads()
            let token = session
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self, !self.active, self.session == token else { return }
                self.clearTabs()
            }
        } else {
            clearTabs()
        }
        levels = []
        active = false
        shown = false
        searching = false
        query = ""
        override = (nil, nil)
        presentationScreen = nil
        lock.lock()
        if tstate.id == session { tstate = TapState(id: session) }
        lock.unlock()
        showWork?.cancel()
        modTimer?.invalidate()
        modTimer = nil
        if let m = clickMonitor {
            NSEvent.removeMonitor(m)
            clickMonitor = nil
        }
        if let panel {
            Fader.cancel(panel)
            panel.orderOut(nil)
        }
        view.layer?.removeAllAnimations()
        backdrop?.layer?.removeAnimation(forKey: "present")
        view.items = []
        view.crumb = ""
        _ = view.select(0)
        base = []
        items = []
        index = 0
        capturesPreviews = false
        Thumbs.end()
    }

    func commit() {
        guard active else { return }
        let it = items.indices.contains(index) ? items[index] : nil
        finish()
        guard let it, !it.unavailable else {
            Host.emit("switcher.close", nil)
            return
        }
        commitItem(it)
    }

    func cancel() {
        guard active else { return }
        finish()
        Host.emit("switcher.close", nil)
    }

    private func commitItem(_ it: SwitchItem, newWindow: Bool = false) {
        if it.kind != .launch {
            guard it.app?.isTerminated == false else {
                Toast.show("That app has quit", kind: "error")
                return
            }
            if it.pid != frontPID { expectFront(it.pid) }
        }
        switch it.kind {
        case .launch:
            let c = NSWorkspace.OpenConfiguration()
            c.promptsUserIfNeeded = false
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: it.path), configuration: c) { app, error in
                DispatchQueue.main.async {
                    if app != nil && error == nil {
                        Host.emit("switcher.pick", it.dict)
                    } else {
                        Self.resolved = [:]
                        self.installedAt = .distantPast
                        self.installed.removeAll { $0.path == it.path }
                        Toast.show("Couldn’t open \(it.name). Check the app’s location", kind: "error")
                    }
                }
            }
            return
        case .app, .window:
            bringForward(it, newWindow: newWindow)
        case .tab:
            guard let app = it.app, !app.isTerminated else { return }
            guard let group = it.nativeTab else { return selectTab(it, app, newWindow: newWindow) }
            let owner = session
            let current = { [weak self] in self?.session == owner && self?.active == false }
            WindowFocus(app, window: it.tabWindow, cached: group.window, current: current) { [self] ok in
                guard current() else { return }
                if ok { selectTab(it, app, newWindow: newWindow) } else { switchFailed(it) }
            }.start()
        }
    }

    private func selectTab(_ it: SwitchItem, _ app: NSRunningApplication, newWindow: Bool) {
        let owner = session
        if it.browserTab != nil { Tabs.prepare() }
        let queue = it.nativeTab == nil ? Tabs.queue : actq
        queue.async {
            let selected: Bool
            if let group = it.nativeTab {
                selected = SwitcherNativeTabs.select(it.tab.1 - 1, in: group, app: app)
            } else if let row = it.browserTab {
                selected = !app.isTerminated && Tabs.select(app.bundleIdentifier ?? "", row: row)
            } else {
                selected = false
            }
            DispatchQueue.main.async {
                guard self.session == owner, !self.active else { return }
                if selected {
                    self.bringForward(it, newWindow: newWindow)
                } else {
                    self.clearTabs()
                    Toast.show("Couldn’t switch to that tab. Search again.", kind: "error")
                }
            }
        }
    }

    private func switchFailed(_ it: SwitchItem) {
        Toast.show("Couldn’t bring \(it.name) forward", kind: "error")
        scheduleRefresh(0)
    }

    private func bringForward(_ it: SwitchItem, newWindow: Bool) {
        guard let app = it.app else { return }
        let owner = session
        let current = { [weak self] in self?.session == owner && self?.active == false }
        let id = it.nativeTab != nil ? 0 : it.kind == .tab ? it.tabWindow : it.previewID
        WindowFocus(app, window: id, cached: it.ax, appOnly: it.kind == .app || id == 0, current: current) {
            [self] ok in
            guard current() else { return }
            guard ok else { return switchFailed(it) }
            touch(it.pid)
            if id != 0 { touchWin(id) }
            if newWindow && (!app.isActive || app.isTerminated || !Host.tap("cmd+n", pid: it.pid)) {
                Toast.show("Switch to the app and press ⌘N", kind: "error")
            }
            Host.emit("switcher.pick", it.dict)
        }.start()
    }

    private func stale(fresh: Bool) -> [pid_t]? {
        if active { return nil }
        if !cfgLoaded { reload() }
        guard fresh && Date().timeIntervalSince(snapshotAt) > 0.5 || snap.isEmpty else { return nil }
        return NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(
            \.processIdentifier)
    }

    private func adopt(_ w: [WinRec], _ order: [(pid_t, CGWindowID)]) {
        snap = w
        zorderSnapshot = order
        snapshotAt = Date()
    }

    func describe(_ a: [String: Any]) -> Any? {
        let pids = stale(fresh: a.bool("fresh")), m = a["mode"] as? String
        guard a["_reply"] != nil else {
            if let pids { adopt(Switcher.windows(pids), Self.zorder()) }
            return built(m)
        }
        AX.q.async {
            let w = pids.map { (Switcher.windows($0), Self.zorder()) }
            DispatchQueue.main.async {
                if let w { self.adopt(w.0, w.1) }
                Host.reply(a, self.built(m))
            }
        }
        return nil
    }

    private func built(_ m: String?) -> [[String: Any]] {
        if active { return items.map(\.dict) }
        let saved = override
        override = (m, nil)
        defer { override = saved }
        return build().map(\.dict)
    }

    var state: [String: Any] {
        lock.lock()
        let s = tstate
        lock.unlock()
        let capture = capture
        return [
            "active": active, "visible": shown, "enabled": capture.requested, "tap": capture.capturing,
            "index": index + 1, "count": items.count,
            "query": query, "searching": searching, "sticky": s.sticky, "mode": mode, "layout": layoutKind,
            "trigger": cfg.trigger,
            "selected": items.indices.contains(index) && !items[index].unavailable ? items[index].dict : NSNull(),
            "accessibility": capture.trusted, "screen": CGPreflightScreenCaptureAccess(),
        ]
    }

    var recent: [[String: Any]] {
        mru.compactMap { NSRunningApplication(processIdentifier: $0) }.filter { $0.activationPolicy == .regular }.map(
            Host.describe)
    }

    static func install() {
        Host.on("switcher.show") { a in
            Switcher.shared.show(
                mode: a["mode"] as? String, layout: a["layout"] as? String, search: a.bool("search"),
                query: a.str("query"), back: a.bool("back"))
            return Switcher.shared.active
        }
        Host.on("switcher.hide") { _ in
            Switcher.shared.cancel()
            return nil
        }
        Host.on("switcher.state") { _ in Switcher.shared.state }
        Host.on("switcher.items") { a in Switcher.shared.describe(a) }
        Host.on("switcher.mru") { _ in Switcher.shared.recent }
        Host.on("switcher.step") { a in
            let s = Switcher.shared
            if let to = a["to"] as? NSNumber {
                if to.intValue > 0 { s.select(to.intValue - 1) }
            } else {
                s.step(a.int("by", 1))
            }
            return s.active ? s.index + 1 : nil
        }
        Host.on("switcher.key") { a in Switcher.shared.send(a.str("key")) }
        Host.on("switcher.query") { a in
            guard Switcher.shared.active else { return false }
            Switcher.shared.setQuery(a.str("text"))
            return true
        }
        Host.on("switcher.activate") { a in
            let s = Switcher.shared
            guard s.active else { return false }
            if let i = a["index"] as? NSNumber {
                guard i.intValue > 0, s.items.indices.contains(i.intValue - 1) else { return false }
                s.select(i.intValue - 1)
            }
            guard s.items.indices.contains(s.index), !s.items[s.index].unavailable else { return false }
            s.commit()
            return true
        }
        Host.on("switcher.reload") { _ in
            Switcher.shared.reload()
            return nil
        }
        Host.on("switcher.snapshot") { a in Switcher.shared.snapshot(a.str("path")) }
    }

    func snapshot(_ path: String) -> Bool {
        guard active, shown, let p = panel, p.isVisible, let id = CGWindowID(exactly: p.windowNumber),
            !path.isEmpty, CGPreflightScreenCaptureAccess()
        else { return false }
        let requestedSession = session
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        Task { @MainActor in
            @MainActor func stillVisible() -> Bool {
                self.session == requestedSession && self.active && self.shown && self.panel === p && p.isVisible
            }
            guard let content = try? await SCShareableContent.currentProcess, stillVisible(),
                let window = content.windows.first(where: {
                    $0.windowID == id && $0.owningApplication?.processID == getpid()
                })
            else { return }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let scale = CGFloat(filter.pointPixelScale)
            let cfg = SCStreamConfiguration()
            cfg.width = max(1, Int((window.frame.width * scale).rounded()))
            cfg.height = max(1, Int((window.frame.height * scale).rounded()))
            cfg.ignoreShadowsSingleWindow = true
            cfg.includeChildWindows = false
            cfg.showsCursor = false
            guard let img = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg),
                stillVisible(), let data = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
            else { return }
            try? data.write(to: url, options: .atomic)
        }
        return true
    }
}
