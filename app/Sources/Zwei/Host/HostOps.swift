import AppKit
import ApplicationServices
import CoreAudio
import UniformTypeIdentifiers

extension Host {
    private static var quickLookSession: Process?
    private static let stopQuickLook = NotificationCenter.default.addObserver(
        forName: NSApplication.willTerminateNotification, object: nil, queue: .main
    ) { _ in
        if let p = quickLookSession, p.isRunning { p.terminate() }
        quickLookSession = nil
    }

    static func quicklook(_ path: String) {
        guard !path.isEmpty else { return }
        _ = stopQuickLook
        let args = ["-p", url(path).path]
        if let current = quickLookSession, current.isRunning {
            quickLookSession = nil
            current.terminate()
            if current.arguments == args { return }
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { session in
            DispatchQueue.main.async {
                guard quickLookSession === session else { return }
                quickLookSession = nil
                if session.terminationReason == .exit, session.terminationStatus != 0 {
                    Toast.show("Quick Look couldn't open this file", kind: "error")
                }
            }
        }
        do {
            try p.run()
            quickLookSession = p
        } catch { Toast.show(error.localizedDescription, kind: "error") }
    }

    static func emit(_ name: String, _ data: Any? = nil) {
        var args: [String: Any] = ["name": name]
        if let data { args["data"] = data }
        Core.call("event", args)
    }

    static func reply(_ args: [String: Any], _ value: Any?) {
        guard let id = args["_reply"] as? NSNumber else { return }
        Core.call("host.reply", ["id": id, "value": value ?? NSNull()])
    }

    static func off(_ a: [String: Any], _ q: DispatchQueue = AX.q, _ work: @escaping () -> Any?) -> Any? {
        guard a["_reply"] != nil else { return work() }
        q.async {
            let r = work()
            DispatchQueue.main.async { reply(a, r) }
        }
        return nil
    }

    static func install() {
        installUI()
        installApps()
        installWindows()
        installInput()
        installSystem()
        installFiles()
        installFileOps()
        installNL()
        PIM.install()
        Switcher.install()
        installLib()
    }

    private static func installUI() {
        on("ui.secret") { a in
            SecretPrompt.show(a)
            return nil
        }
        on("ui.secret.cancel") { a in
            SecretPrompt.cancel(a.int("id"))
            return nil
        }
        on("ui.show") { a in
            Launcher.shared.show(query: a["query"] as? String, keep: a.bool("keep"))
            return nil
        }
        on("ui.hide") { a in
            if a.bool("instant") { _ = Launcher.shared.hideForWindow() } else { Launcher.shared.hide() }
            return nil
        }
        on("ui.visible") { _ in Launcher.shared.visible }
        on("ui.toggle") { _ in
            Launcher.shared.toggle()
            return nil
        }
        on("ui.query") { a in
            Launcher.shared.header.field.stringValue = a.str("text")
            Launcher.shared.scheduleRefresh(view: false)
            return nil
        }
        on("ui.search") { a in
            Launcher.shared.restoreSearch(a.str("text"))
            return nil
        }
        on("ui.refresh") { a in
            Launcher.shared.scheduleRefresh(view: a.bool("view"))
            return nil
        }
        on("ui.reduceMotion") { _ in NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        on("ui.fonts") { _ in Fonts.families }
        on("ui.redraw") { a in
            Redraw.request(menu: a["menu"] as? String, tree: a.bool("tree"))
            return nil
        }
        later("ui.toast") { a in
            Toast.show(a.str("text"), icon: a.str("icon"), kind: a.str("kind"), secs: a.num("secs", 0))
        }
        later("ui.largetype") { a in LargeType.show(a.str("text")) }
        on("emoji.list") { a in off(a, .global(qos: .userInitiated)) { EmojiCatalog.text } }
        on("text.definition") { a in
            off(a, .global(qos: .userInitiated)) { Preview.definition(a.str("word")) }
        }
        on("text.measure") { a in
            let font = UI.textStyle(
                a.str("style"), size: CGFloat(a.num("size", 0)), weight: a.str("weight"), design: a.str("design")
            ).font
            let s = NSAttributedString(string: a.str("text"), attributes: [.font: font])
            let w = a.num("w", 0)
            let r = s.boundingRect(
                with: CGSize(width: w > 0 ? w : 10_000, height: 10_000),
                options: [.usesLineFragmentOrigin, .usesFontLeading])
            return ["w": ceil(r.width), "h": ceil(r.height)]
        }
        later("settings.open") { a in Settings.shared.show(page: a["page"] as? String, focus: a["focus"] as? String) }
        later("flows.open") { a in FlowEditor.open(a["path"] as? String) }
        later("flows.source") { a in PluginSourceEditor.open(path: a.str("path"), root: a.str("root")) }
        on("flow.trace") { a in
            FlowEditor.trace(a)
            return nil
        }
        on("menu.add") { a in
            MenuBar.shared.add(a)
            return nil
        }
        on("menu.set") { a in
            MenuBar.shared.set(a)
            return nil
        }
        on("menu.remove") { a in
            MenuBar.shared.remove(a.str("id"))
            return nil
        }
        on("bar") { a in MenuBar.shared.op(a) }
        on("reset") { _ in
            SecretPrompt.reset()
            resetPasteTarget()
            Hotkeys.reset()
            MenuBar.shared.reset()
            Observers.reset()
            Events.reset()
            NLKit.reset()
            Watchers.reset()
            return nil
        }
        later("config.changed") { a in AppDelegate.shared?.configChanged(a.str("key")) }
        later("commands.changed") { _ in Commands.invalidate() }
        on("core.call") { a in Core.call(a.str("method"), a.dict("args")) }
        on("app.bundle") { _ in Bundle.main.bundleIdentifier == nil ? nil : Bundle.main.bundlePath }
        later("app.terminate") { _ in NSApp.terminate(nil) }
        on("login.unregister") { _ in (try? AppDelegate.login(false)) != nil }
        on("status") { _ in
            let shortcut = LauncherShortcut.shared.status
            let capture = Switcher.shared.capture
            return [
                "accessibility": capture.trusted ? "granted" : "missing",
                "launcher_shortcut": shortcut.active ?? "", "requested_shortcut": shortcut.requested,
                "macos": ProcessInfo.processInfo.operatingSystemVersionString,
                "memory_mb": Double(Self.residentMemory()) / 1_048_576,
            ].merging(capture.diagnostics) { _, new in new }
        }
        on("observe") { a in
            Observers.start(a.str("name"))
            return nil
        }
        on("edit") { a in
            let path = a.str("path")
            let line = a.int("line", 0)
            let at = "\(path):\(max(line, 1))"
            for (cli, args) in [("zed", [at]), ("code", ["-g", at])] {
                if let bin = which(cli) {
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: bin)
                    p.arguments = args
                    if (try? p.run()) != nil { return true }
                }
            }
            NSWorkspace.shared.open(
                [URL(fileURLWithPath: path)],
                withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                configuration: NSWorkspace.OpenConfiguration())
            return true
        }
        on("quicklook") { a in
            quicklook(a.str("path"))
            return nil
        }
    }

    static func which(_ name: String) -> String? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return
            (path.split(separator: ":").map(String.init) + [
                "/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin",
            ])
            .map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func residentMemory() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? info.resident_size : 0
    }

    static func describe(_ app: NSRunningApplication) -> [String: Any] {
        var d: [String: Any] = [
            "pid": Int(app.processIdentifier), "name": app.localizedName ?? "",
            "active": app.isActive, "hidden": app.isHidden, "regular": app.activationPolicy == .regular,
        ]
        if let id = app.bundleIdentifier { d["id"] = id }
        if let p = app.bundleURL?.path { d["path"] = p }
        if let launched = app.launchDate { d["_started"] = launched.timeIntervalSince1970 }
        return d
    }

    static func appURL(_ target: String) -> URL? {
        guard !target.isEmpty else { return nil }
        let t = (target as NSString).expandingTildeInPath
        if t.hasPrefix("/") { return FileManager.default.fileExists(atPath: t) ? URL(fileURLWithPath: t) : nil }
        guard !target.contains("/") else { return nil }
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target),
            FileManager.default.fileExists(atPath: u.path)
        {
            return u
        }
        let name = t.lowercased().hasSuffix(".app") ? t : t + ".app"
        for dir in [
            "/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities",
            NSHomeDirectory() + "/Applications", "/System/Library/CoreServices",
        ] {
            let p = "\(dir)/\(name)"
            if FileManager.default.fileExists(atPath: p) { return URL(fileURLWithPath: p) }
        }
        return nil
    }

    static func running(_ a: [String: Any]) -> NSRunningApplication? {
        let id = a.str("id")
        let path = ((a["bundle_path"] as? String ?? a.str("path")) as NSString).expandingTildeInPath
        let expectedURL = path.isEmpty ? nil : URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let started = (a["_started"] as? NSNumber)?.doubleValue
        func matches(_ app: NSRunningApplication) -> Bool {
            !app.isTerminated
                && (id.isEmpty || app.bundleIdentifier == id)
                && (expectedURL == nil || app.bundleURL?.resolvingSymlinksInPath() == expectedURL)
                && (started == nil || abs((app.launchDate?.timeIntervalSince1970 ?? 0) - started!) < 0.001)
        }
        if let number = a["pid"] as? NSNumber {
            guard let pid = pid_t(exactly: number.int64Value), pid > 0,
                let app = NSRunningApplication(processIdentifier: pid), matches(app)
            else { return nil }
            return app
        }
        guard !id.isEmpty || expectedURL != nil else { return nil }
        return NSWorkspace.shared.runningApplications.first(where: matches)
    }

    private static func installApps() {
        on("app.running") { _ in
            NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(describe)
        }
        on("app.running.one") { a in running(a).map { Int($0.processIdentifier) } }
        on("app.front") { _ in NSWorkspace.shared.frontmostApplication.map(describe) }
        on("app.path") { a in NSWorkspace.shared.urlForApplication(withBundleIdentifier: a.str("id"))?.path }
        on("app.paths") { a in NSWorkspace.shared.urlsForApplications(withBundleIdentifier: a.str("id")).map(\.path) }
        on("app.open") { a in
            let target = a.str("target")
            let files = (a["files"] as? [String] ?? []).map {
                URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath)
            }
            guard let url = appURL(target) else {
                reply(a, ["error": "No app named \(target)"])
                return nil
            }
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = !a.bool("hide")
            cfg.createsNewApplicationInstance = a.bool("new")
            if let args = a["args"] as? [String] { cfg.arguments = args }
            let done: (NSRunningApplication?, Error?) -> Void = { app, err in
                DispatchQueue.main.async {
                    reply(a, app.map(describe) ?? ["error": err?.localizedDescription ?? "Could not open"])
                }
            }
            if files.isEmpty {
                NSWorkspace.shared.openApplication(at: url, configuration: cfg, completionHandler: done)
            } else {
                NSWorkspace.shared.open(files, withApplicationAt: url, configuration: cfg, completionHandler: done)
            }
            return nil
        }
        on("app.quit") { a in
            guard let app = running(a) else { return false }
            return a.bool("arg") ? app.forceTerminate() : app.terminate()
        }
        on("app.hide") { a in running(a)?.hide() ?? false }
        on("app.show") { a in running(a)?.unhide() ?? false }
        on("app.focus") { a in
            guard let app = running(a) else {
                if a["_reply"] != nil { DispatchQueue.main.async { reply(a, false) } }
                return false
            }
            let async = a["_reply"] != nil
            WindowFocus(app, window: 0, appOnly: true) { if async { reply(a, $0) } }.start()
            return async ? nil : true
        }
        on("app.menu") { a in
            guard let pid = running(a)?.processIdentifier else {
                reply(a, [])
                return []
            }
            let sync = a["_reply"] == nil
            var now: [[String: Any]]?, later = false
            MenuCache.get(pid) { items in
                if !sync {
                    reply(a, items)
                } else if later {
                    Launcher.shared.scheduleRefresh(view: false)
                } else {
                    now = items
                }
            }
            later = true
            return sync ? now ?? [] : nil
        }
        on("app.click") { a in
            let pid = running(a)?.processIdentifier, path = a["path"] as? [String]
            return off(a) { pid.flatMap { pid in path.map { AX.press(pid: pid, path: $0) } } ?? false }
        }
        on("open") { a in
            let async = a["_reply"] != nil
            func result(_ value: Bool) -> Bool? {
                if !async { return value }
                DispatchQueue.main.async { reply(a, value) }
                return nil
            }
            let target = (a.str("target") as NSString).expandingTildeInPath
            let url: URL
            if target.hasPrefix("/") {
                url = URL(fileURLWithPath: target)
            } else if let u = URL(string: target), u.scheme != nil {
                url = u
            } else if let app = appURL(target) {
                url = app
            } else {
                return result(false)
            }
            if !async && url.isFileURL && !FileManager.default.fileExists(atPath: url.path) { return result(false) }
            if a.bool("reveal") {
                guard url.isFileURL else { return result(false) }
                NSWorkspace.shared.activateFileViewerSelecting([url])
                return result(true)
            }
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = !a.bool("background")
            let done: (NSRunningApplication?, Error?) -> Void = { _, error in
                if async {
                    _ = result(error == nil)
                } else if error != nil {
                    DispatchQueue.main.async {
                        Toast.show("Couldn’t open the destination. Check the link or app.", kind: "error")
                    }
                }
            }
            if let with = a["with"] as? String, !with.isEmpty {
                guard let app = appURL(with) else { return result(false) }
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: cfg, completionHandler: done)
            } else {
                NSWorkspace.shared.open(url, configuration: cfg, completionHandler: done)
            }
            return async ? nil : true
        }
        on("selection") { a in
            guard let front = NSWorkspace.shared.frontmostApplication else {
                reply(a, nil)
                return nil
            }
            func finish(_ value: Any?) {
                DispatchQueue.main.async {
                    reply(a, !front.isTerminated && NSWorkspace.shared.frontmostApplication == front ? value : nil)
                }
            }
            if front.bundleIdentifier == "com.apple.finder" {
                let script = """
                    function run() {
                      var finder = Application("Finder");
                      return JSON.stringify(finder.running() ? finder.selection().map(function (item) { return item.url() }) : []);
                    }
                    """
                let lane = OSA.lane(script)
                lane.q.async {
                    guard let out = try? OSA.run(script, js: true, args: [], lane: lane),
                        let urls = JSON.parse(out) as? [String]
                    else {
                        return finish([
                            "error":
                                "Allow Zwei to control Finder in System Settings › Privacy & Security › Automation."
                        ])
                    }
                    let files = urls.compactMap { URL(string: $0) }.filter(\.isFileURL).map(\.path)
                    finish(files.isEmpty ? nil : ["files": files])
                }
                return nil
            }
            AX.q.async {
                guard AXIsProcessTrusted() else {
                    return finish(["error": "Allow Zwei in System Settings › Privacy & Security › Accessibility."])
                }
                finish(AX.selectedText(front.processIdentifier).map { ["text": $0] })
            }
            return nil
        }
    }

    private static func installWindows() {
        on("win.list") { a in
            off(a) {
                AX.windows(pid: (a["pid"] as? NSNumber).map { pid_t($0.intValue) }, layout: a.bool("layout"))
            }
        }
        on("win.front") { a in off(a) { AX.frontWindow() } }
        on("win.focus") { a in
            guard a["_reply"] != nil else { return AX.focus(a) }
            guard let (app, wid) = AX.target(a) else {
                DispatchQueue.main.async { reply(a, false) }
                return nil
            }
            WindowFocus(app, window: wid) { reply(a, $0) }.start()
            return nil
        }
        on("win.close") { a in
            off(a) {
                AX.withWindow(a) { w, _ in
                    guard let b = AX.element(AX.attr(w, kAXCloseButtonAttribute)) else { return false }
                    return AXUIElementPerformAction(b, kAXPressAction as CFString) == .success
                }
            }
        }
        on("win.minimize") { a in
            off(a) {
                AX.withWindow(a) { w, _ in
                    AXUIElementSetAttributeValue(
                        w, kAXMinimizedAttribute as CFString, (a.bool("on", true) ? kCFBooleanTrue : kCFBooleanFalse))
                        == .success
                }
            }
        }
        on("win.fullscreen") { a in
            off(a) {
                AX.withWindow(a) { w, _ in
                    AXUIElementSetAttributeValue(
                        w, "AXFullScreen" as CFString, (a.bool("on", true) ? kCFBooleanTrue : kCFBooleanFalse))
                        == .success
                }
            }
        }
        on("win.move") { a in
            let screens = AX.screens()
            let animate =
                a["_reply"] != nil && a.bool("animate") && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            return off(a) {
                let track = a.bool("_track")
                var before: [CGFloat]?
                let ok = AX.withWindow(a) { w, _ in
                    guard let cur = AX.frame(w) else { return false }
                    let moved = AX.move(w, a, screens, from: cur, animate: animate)
                    if track, let after = AX.frame(w), after != cur {
                        before = [cur.minX, cur.minY, cur.width, cur.height]
                    }
                    return moved
                }
                guard track else { return ok }
                var result: [String: Any] = ["ok": ok]
                result["before"] = before
                return result
            }
        }
        on("screen.list") { _ in
            let main = NSScreen.screens.first?.frame.height ?? 0
            return NSScreen.screens.map { s -> [String: Any] in
                func flip(_ r: NSRect) -> [String: Any] {
                    ["x": r.minX, "y": main - r.maxY, "w": r.width, "h": r.height]
                }
                var info: [String: Any] = [
                    "name": s.localizedName, "frame": flip(s.frame), "visible": flip(s.visibleFrame),
                    "scale": s.backingScaleFactor,
                ]
                if let number = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                    let display = number.uint32Value
                    info["builtin"] = CGDisplayIsBuiltin(display) != 0
                    if let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() {
                        info["id"] = CFUUIDCreateString(nil, uuid) as String
                    }
                }
                return info
            }
        }
    }

    @discardableResult
    static func post(_ code: Int, _ flags: CGEventFlags, pid: pid_t? = nil) -> Bool {
        let src = CGEventSource(stateID: .combinedSessionState)
        guard let key = CGKeyCode(exactly: code),
            let down = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: true),
            let up = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: false)
        else { return false }
        for event in [down, up] {
            event.flags = flags
            if let pid { event.postToPid(pid) } else { event.post(tap: .cghidEventTap) }
        }
        return true
    }

    static func flags(_ mods: [String]) -> CGEventFlags {
        var f: CGEventFlags = []
        for m in mods {
            switch m {
            case "cmd": f.insert(.maskCommand)
            case "alt": f.insert(.maskAlternate)
            case "ctrl": f.insert(.maskControl)
            case "shift": f.insert(.maskShift)
            default: break
            }
        }
        return f
    }

    static func tap(_ chord: String, pid: pid_t? = nil) -> Bool {
        let (mods, key) = Keys.split(chord)
        guard let code = Keys.code(key) else { return false }
        return post(code, flags(mods), pid: pid)
    }

    private static func installInput() {
        installClipboard()
        on("key.check") { a in Hotkeys.conflict(a.str("chord"), except: a.str("id")) }
        on("key.bind") { a in Hotkeys.bind(a.str("id"), a.str("chord")) }
        on("key.unbind") { a in
            Hotkeys.unbind(a.str("id"))
            return nil
        }
        on("key.tap") { a in
            guard a["pid"] != nil else { return tap(a.str("chord")) }
            guard let app = running(a),
                NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
            else { return false }
            return tap(a.str("chord"), pid: app.processIdentifier)
        }
        on("key.type") { a in
            let text = Array(a.str("text").utf16)
            let src = CGEventSource(stateID: .combinedSessionState)
            var chunk = 0
            while chunk < text.count {
                var end = min(chunk + 20, text.count)
                if end < text.count && UTF16.isLeadSurrogate(text[end - 1]) { end -= 1 }
                let part = Array(text[chunk..<end])
                chunk = end
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
                    e?.keyboardSetUnicodeString(stringLength: part.count, unicodeString: part)
                    e?.post(tap: .cghidEventTap)
                }
            }
            return true
        }
        on("key.mods") { _ in
            let m = NSEvent.modifierFlags
            return [
                "cmd": m.contains(.command), "alt": m.contains(.option), "ctrl": m.contains(.control),
                "shift": m.contains(.shift), "fn": m.contains(.function),
            ]
        }
        on("mouse.pos") { _ in
            let p = CGEvent(source: nil)?.location ?? .zero
            return ["x": p.x, "y": p.y]
        }
        on("mouse.move") { a in
            CGWarpMouseCursorPosition(CGPoint(x: a.num("x"), y: a.num("y")))
            return true
        }
        on("mouse.click") { a in
            func number(_ key: String, _ fallback: Double = .nan) -> Double {
                guard let value = a[key] else { return fallback }
                guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return .nan }
                return n.doubleValue
            }
            guard let count = Int(exactly: number("clicks", 1)), (1...32).contains(count) else { return false }
            let button: CGMouseButton, down: CGEventType, up: CGEventType
            switch number("button", 1) {
            case 1: (button, down, up) = (.left, .leftMouseDown, .leftMouseUp)
            case 2: (button, down, up) = (.right, .rightMouseDown, .rightMouseUp)
            case 3: (button, down, up) = (.center, .otherMouseDown, .otherMouseUp)
            default: return false
            }
            let p: CGPoint
            if a["x"] == nil && a["y"] == nil {
                guard let point = CGEvent(source: nil)?.location else { return false }
                p = point
            } else {
                p = CGPoint(x: number("x"), y: number("y"))
                guard p.x.isFinite, p.y.isFinite else { return false }
            }
            for n in 1...count {
                guard
                    let press = CGEvent(
                        mouseEventSource: nil, mouseType: down, mouseCursorPosition: p, mouseButton: button),
                    let release = CGEvent(
                        mouseEventSource: nil, mouseType: up, mouseCursorPosition: p, mouseButton: button)
                else { return false }
                for event in [press, release] {
                    event.setIntegerValueField(.mouseEventClickState, value: Int64(n))
                    event.post(tap: .cghidEventTap)
                }
            }
            return true
        }
        on("mouse.scroll") { a in
            CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                wheel1: Int32(max(-1e4, min(1e4, a.num("dy")))), wheel2: Int32(max(-1e4, min(1e4, a.num("dx")))),
                wheel3: 0)?
                .post(tap: .cghidEventTap)
            return true
        }
        on("notify") { a in
            Notifier.post(
                id: a.str("id"), title: a.str("title"), subtitle: a.str("subtitle"), body: a.str("body"),
                sound: a.str("sound"),
                actions: a["actions"] as? [String] ?? [])
            return a.str("id")
        }
        on("notify.clear") { a in
            Notifier.clear(a["id"] as? String)
            return nil
        }
    }

    private static func installSystem() {
        later("permissions.open") { _ in AppPermissions.show() }
        on("os.version") { _ in
            let v = ProcessInfo.processInfo.operatingSystemVersion
            return "\(v.majorVersion).\(v.minorVersion)"
        }
        on("perm") { a in
            switch a.str("name").split(separator: ":").first.map(String.init) ?? "" {
            case "accessibility": return AXIsProcessTrusted() ? "granted" : "denied"
            case "screen": return CGPreflightScreenCaptureAccess() ? "granted" : "denied"
            case "notifications": return Notifier.permission
            case "disk":
                return FileManager.default.isReadableFile(atPath: NSHomeDirectory() + "/Library/Safari/Bookmarks.plist")
                    ? "granted" : "denied"
            case let n: return libPerm(n)
            }
        }
        on("perm.ask") { a in
            let name = a.str("name")
            if name == "accessibility" {
                AppPermissions.requestAccessibility()
                return nil
            } else if name == "screen" {
                if CGPreflightScreenCaptureAccess() { return nil }
                AppPermissions.requestScreenRecording()
                return nil
            } else if name == "notifications" {
                AppPermissions.request(.notifications)
                return nil
            } else if libAsk(name) {
                return nil
            }
            if let pane = a["pane"] as? String { AppPermissions.openPrivacyPane(pane) }
            return nil
        }
        on("sys.thermal") { _ in
            switch ProcessInfo.processInfo.thermalState {
            case .fair: return "fair"
            case .serious: return "serious"
            case .critical: return "critical"
            default: return "nominal"
            }
        }
        on("sys.lock") { _ in
            if let h = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
                let sym = dlsym(h, "SACLockScreenImmediate")
            {
                typealias Lock = @convention(c) () -> Int32
                _ = unsafeBitCast(sym, to: Lock.self)()
                return true
            }
            return false
        }
        on("sound.play") { a in
            let name = a.str("name")
            let s = Sounds.cached(name)
            s?.stop()
            s?.volume = Float(a.num("volume", 1))
            return s?.play() ?? false
        }
        on("media.key") { a in
            let keys: [String: Int32] = [
                "toggle": 16, "play": 16, "pause": 16, "next": 17, "prev": 18, "brightup": 2, "brightdown": 3,
            ]
            guard let k = keys[a.str("key")] else { return false }
            for down in [true, false] {
                let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
                let data1 = Int((k << 16) | ((down ? 0xa : 0xb) << 8))
                NSEvent.otherEvent(
                    with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                    context: nil, subtype: 8, data1: data1, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
            }
            return true
        }
        on("audio.devices") { a in AudioDevices.list(output: a.str("kind") != "input") }
        on("audio.mic") { a in
            guard let mute = a["mute"] as? Bool else { return false }
            return AudioDevices.muteInput(mute)
        }
        on("audio.device") { a in
            if let id = a["id"] as? NSNumber {
                return AudioDevices.setDefault(AudioDeviceID(id.uint32Value), output: a.str("kind") != "input")
            }
            return AudioDevices.list(output: a.str("kind") != "input").first { $0.bool("current") }
        }
    }

    private static func installFiles() {
        on("fs.trash") { a in
            do {
                try FileManager.default.trashItem(at: url(a.str("path")), resultingItemURL: nil)
                return true
            } catch {
                Log.warn("fs.trash: \(error.localizedDescription)")
                return false
            }
        }
        on("fs.kind") { a in
            let type = UTType(filenameExtension: (a.str("path") as NSString).pathExtension) ?? .data
            guard let kinds = a["matches"] as? [String] else { return type.identifier }
            return kinds.map { kind in
                type.identifier.hasPrefix(kind) || UTType(kind).map { type.conforms(to: $0) } == true
            }
        }
        on("fs.watch") { a in Watchers.add(a) }
        on("fs.unwatch") { a in
            Watchers.remove(a.int("id"))
            return nil
        }
    }
}
