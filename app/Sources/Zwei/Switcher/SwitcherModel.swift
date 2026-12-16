import AppKit

struct SwitchItem {
    enum Kind: String { case app, window, tab, launch }
    var kind: Kind
    var pid: pid_t = 0
    var app: NSRunningApplication?
    var path = ""
    var bundle = ""
    var name = ""
    var title = ""
    var wid: CGWindowID = 0
    var previewWindow: CGWindowID = 0
    var tabWindow: CGWindowID = 0
    var ax: AXUIElement?
    var minimized = false
    var hidden = false
    var depth = 0
    var badge = ""
    var pinned = false
    var count = 0
    var tab = (0, 0)
    var browserTab: Tabs.Row?
    var nativeTab: SwitcherNativeTabs.Group?
    var memo = ""
    var missingKey: String?
    var unavailable: Bool { missingKey != nil }
    var ordinal = 0

    var key: String { missingKey ?? "\(kind.rawValue):\(pid):\(wid):\(browserTab?.key ?? "\(tab.0).\(tab.1)"):\(path)" }
    var previewID: CGWindowID { unavailable ? 0 : wid == 0 ? previewWindow : wid }
    var dim: Bool { unavailable || minimized || hidden || kind == .launch }

    var subtitle: String {
        switch kind {
        case .app: return hidden ? "Hidden" : count > 1 ? "\(count) windows" : ""
        case .window:
            let n = count > 1 ? "\(name) · \(count) tabs" : name
            return minimized ? "\(n) · Minimized" : hidden ? "\(n) · Hidden" : n
        case .tab: return "\(name) · Tab"
        case .launch: return "Open"
        }
    }

    func title(for style: PreviewStyle, titles: Bool = true) -> String {
        if unavailable { return "No longer available" }
        guard kind == .window || kind == .tab, style != .clear || !titles else { return title }
        return name.isEmpty ? (kind == .window ? "Window" : "Tab") : name
    }

    func subtitle(for style: PreviewStyle, titles: Bool = true) -> String {
        if unavailable { return "Choose another item" }
        guard kind == .window || kind == .tab, style != .clear || !titles else { return subtitle }
        if kind == .tab { return "Tab \(tab.1)" }
        let state = minimized ? " · Minimized" : hidden ? " · Hidden" : ""
        return "Window \(ordinal)" + state
    }

    var dict: [String: Any] {
        var d: [String: Any] = [
            "kind": kind.rawValue, "title": title, "app": name, "pid": Int(pid), "path": path,
            "minimized": minimized, "hidden": hidden, "pinned": pinned,
        ]
        if unavailable {
            d["title"] = "No longer available"
            return d
        }
        if !bundle.isEmpty { d["id"] = bundle }
        if wid != 0 { d["wid"] = Int(wid) }
        if !badge.isEmpty { d["badge"] = badge }
        if kind == .tab { d["tab"] = [tab.0, tab.1] }
        return d
    }
}

enum PreviewStyle: String {
    case clear, blurred, glass

    var needsScreenRecording: Bool { self != .glass }
    func captureWidth(_ width: CGFloat) -> CGFloat { self == .blurred ? 24 : min(width, 512) }
}

struct SwitchCfg {
    var enabled = true, trigger = "cmd+tab", mode = "apps", layout = "grid", scope = "all", display = "all"
    var hidden = true, minimized = true, windowless = true, sticky = false, titles = true, badges = false
    var windowDrill = true, tabs = false, launch = true, delay = 0.12, size: CGFloat = 60, search = "key",
        searchKey = "/"
    var previewStyle: PreviewStyle = .clear
    var pinned: [String] = [], excluded: [String] = [], passthrough: [String] = []

    static func load() -> SwitchCfg {
        let o = Core.dict("config.get", ["prefix": "windows.switcher."])
        var c = SwitchCfg()
        func s(_ k: String, _ d: String) -> String {
            return o["windows.switcher." + k] as? String ?? d
        }
        func b(_ k: String, _ d: Bool) -> Bool { o.bool("windows.switcher." + k, d) }
        func l(_ k: String) -> [String] {
            (o["windows.switcher." + k] as? [Any] ?? []).map { "\($0)" }.filter { !$0.isEmpty }
        }
        c.enabled = b("enabled", true)
        c.trigger = s("trigger", "cmd+tab")
        c.mode = s("mode", "apps")
        c.layout = s("layout", "grid")
        c.previewStyle = PreviewStyle(rawValue: s("preview_style", "clear")) ?? .clear
        c.scope = s("scope", "all")
        c.display = s("display", "all")
        c.hidden = b("hidden", true)
        c.minimized = b("minimized", true)
        c.windowless = b("windowless", true)
        c.sticky = b("sticky", false)
        c.titles = b("titles", true)
        c.badges = b("badges", false)
        c.windowDrill = b("window_drill", true)
        c.tabs = b("tabs", false)
        c.launch = b("launch", true)
        c.delay = o.num("windows.switcher.delay", 0.12)
        c.size = CGFloat(o.num("windows.switcher.size", 60))
        c.search = s("search", "key")
        c.searchKey = s("search_key", "/")
        c.pinned = l("pinned")
        c.excluded = l("excluded")
        c.passthrough = l("passthrough")
        return c
    }

    static func matches(_ list: [String], _ app: NSRunningApplication) -> Bool {
        list.contains {
            matches(
                $0, bundle: app.bundleIdentifier ?? "", name: app.localizedName ?? "", path: app.bundleURL?.path ?? "")
        }
    }

    static func matches(_ e: String, bundle: String, name: String, path: String) -> Bool {
        let e = e.lowercased()
        return e == bundle.lowercased() || e == name.lowercased() || e == path.lowercased()
            || (!path.isEmpty
                && e == ((path as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased())
    }
}

struct SwitcherCapture: Equatable {
    enum State: String {
        case off, noShortcut = "no_shortcut", invalidShortcut = "invalid_shortcut"
        case needsAccessibility = "needs_accessibility", suspended, unavailable, ready
    }

    static let canonicalPath = "/Applications/Zwei.app"
    let requested: Bool
    let trigger: String
    let trusted: Bool
    let state: State
    let appPath: String

    init(
        requested: Bool, trigger: String, valid: Bool, trusted: Bool, suspended: Bool, attached: Bool,
        appPath: String = Bundle.main.bundleURL.standardizedFileURL.path
    ) {
        self.requested = requested
        self.trigger = trigger
        self.trusted = trusted
        self.appPath = appPath
        if !requested {
            state = .off
        } else if trigger.isEmpty {
            state = .noShortcut
        } else if !valid {
            state = .invalidShortcut
        } else if !trusted {
            state = .needsAccessibility
        } else if suspended {
            state = .suspended
        } else {
            state = attached ? .ready : .unavailable
        }
    }

    var capturing: Bool { state == .ready }

    var message: String {
        switch state {
        case .off: return "Shortcut replacement is off."
        case .noShortcut: return "Set a shortcut to enable capture. Use ⌘⇥ to replace Command-Tab."
        case .invalidShortcut: return "Choose a valid shortcut in Switcher settings."
        case .needsAccessibility:
            return
                "Allow Zwei in System Settings › Privacy & Security › Accessibility, then return to Zwei or choose Retry."
        case .suspended: return "Finish recording the shortcut to resume capture."
        case .unavailable:
            return
                "Keyboard capture is unavailable. Turn off Secure Keyboard Entry if active, then retry in Zwei › Settings › Switcher."
        case .ready: return "Capturing \(Keys.display(trigger))."
        }
    }

    var diagnostics: [String: Any] {
        var result: [String: Any] = [
            "switcher_requested": requested, "switcher_trigger": trigger,
            "switcher_capturing": capturing, "switcher_status": state.rawValue, "switcher_message": message,
        ]
        if appPath != Self.canonicalPath {
            result["switcher_running_app"] = appPath
            result["switcher_canonical_app"] = Self.canonicalPath
            result["switcher_app_location_help"] =
                "Open the installed copy in /Applications before granting Accessibility."
        }
        return result
    }
}

struct WinRec {
    var pid: pid_t
    var wid: CGWindowID
    var title: String
    var ax: AXUIElement?
    var minimized: Bool
    var onScreen: Bool
    var frame: CGRect
}
