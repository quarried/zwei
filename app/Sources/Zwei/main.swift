import AppKit
import CZwei
import Darwin
import ServiceManagement

@objc protocol EditActions {
    func undo(_ sender: Any?)
    func redo(_ sender: Any?)
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    nonisolated(unsafe) static weak var shared: AppDelegate?
    private var status: NSStatusItem?
    private weak var launcherMenuItem: NSMenuItem?
    private weak var accessibilityMenuItem: NSMenuItem?
    private weak var accessibilitySeparator: NSMenuItem?
    private var iconScheme = ""
    private let loginQueue = DispatchQueue(label: "zwei.login", qos: .utility)

    func applicationDidFinishLaunching(_ notification: Notification) {
        Trace.log("didFinishLaunching")
        Trace.observe()
        AppDelegate.shared = self
        Keys.loadLayout()
        Trace.span("Host.install") { Host.install() }
        switch Trace.span("zwei_init", { zwei_init(Host.callback) }) {
        case 1:
            NSApp.terminate(nil)
            return
        case let status where status != 0:
            let a = NSAlert()
            a.messageText = status == 3 ? "The running copy of Zwei didn’t respond" : "Zwei could not start"
            a.informativeText = "See " + (Core.logPath as NSString).abbreviatingWithTildeInPath
            a.runModal()
            NSApp.terminate(nil)
            return
        default: break
        }
        Notifier.start()
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.3)
        Trace.span("installMenu") { installMenu() }
        Trace.span("configChanged") { configChanged("") }
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            if Switcher.shared.enabled { Switcher.shared.start() }
        }
        DispatchQueue.main.async { Trace.span("prewarm") { Launcher.shared.prewarm() } }
        Trace.log("didFinishLaunching end")
        if ProcessInfo.processInfo.environment["ZWEI_SHOW"] != nil {
            Launcher.shared.show()
        } else {
            AppPermissions.welcome()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if AppDelegate.shared === self { Switcher.shared.start() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !Settings.shared.confirmQuit() { return .terminateCancel }
        if let editor = FlowEditor.shared, !editor.windowShouldClose(editor.window) { return .terminateCancel }
        return PluginSourceEditor.confirmQuit() ? .terminateNow : .terminateCancel
    }

    private func installMenu() {
        let main = NSMenu()
        func sub(_ title: String, _ items: [(String, String, NSEvent.ModifierFlags, Selector?)]) {
            let holder = NSMenuItem()
            let m = NSMenu(title: title)
            for (name, key, mods, action) in items {
                if name == "-" {
                    m.addItem(.separator())
                    continue
                }
                let i = NSMenuItem(title: name, action: action, keyEquivalent: key)
                i.keyEquivalentModifierMask = mods
                m.addItem(i)
            }
            holder.submenu = m
            main.addItem(holder)
        }
        sub(
            "Zwei",
            [
                ("Settings…", ",", .command, #selector(openSettings)), ("-", "", [], nil),
                ("Hide Zwei", "h", .command, #selector(NSApplication.hide(_:))),
                ("Quit Zwei", "q", .command, #selector(quit)),
            ])
        sub("File", [("Save and Reload", "s", .command, #selector(saveSource))])
        sub(
            "Edit",
            [
                ("Undo", "z", .command, #selector(EditActions.undo(_:))),
                ("Redo", "z", [.command, .shift], #selector(EditActions.redo(_:))), ("-", "", [], nil),
                ("Cut", "x", .command, #selector(NSText.cut(_:))), ("Copy", "c", .command, #selector(NSText.copy(_:))),
                ("Paste", "v", .command, #selector(NSText.paste(_:))),
                (
                    "Paste and Match Style", "v", [.command, .option, .shift],
                    #selector(NSTextView.pasteAsPlainText(_:))
                ),
                ("Delete", "", [], #selector(NSText.delete(_:))),
                ("Select All", "a", .command, #selector(NSText.selectAll(_:))),
                ("-", "", [], nil), ("Find in Settings", "f", .command, #selector(findSettings)),
            ])
        sub(
            "Window",
            [
                ("Close", "w", .command, #selector(NSWindow.performClose(_:))),
                ("Minimize", "m", .command, #selector(NSWindow.performMiniaturize(_:))),
            ])
        for item in main.items {
            item.submenu?.items.forEach {
                if $0.target == nil
                    && [#selector(openSettings), #selector(quit), #selector(saveSource), #selector(findSettings)]
                        .contains($0.action)
                {
                    $0.target = self
                }
            }
        }
        let help = NSMenuItem()
        help.submenu = Help.menu()
        main.addItem(help)
        NSApp.mainMenu = main
        NSApp.helpMenu = help.submenu
        Help.install()
    }

    @objc private func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let url = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue else { return }
        let pid = event.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value ?? 0
        Core.call("url", ["url": url, "from": NSRunningApplication(processIdentifier: pid)?.localizedName ?? ""])
    }

    func configChanged(_ key: String) {
        if key.isEmpty
            || ["appearance", "launcher.", "keys.", "toast.", "largetype.", "files.preview.", "advanced."].contains(
                where: key.hasPrefix)
        {
            let preview = Theme.launcher.previewKey
            Trace.span("Theme.reload") { Theme.reload() }
            NSApp.appearance = Theme.current.appearance
            let scheme =
                (Theme.current.appearance ?? NSApp.effectiveAppearance).bestMatch(from: [.aqua, .darkAqua])?.rawValue
                ?? ""
            if key.isEmpty || scheme != iconScheme { Icons.purge() }
            iconScheme = scheme
            Trace.span("Launcher.init") { _ = Launcher.shared }
            Trace.span("applyTheme") {
                Launcher.shared.applyTheme()
                Switcher.shared.applyTheme()
                FlowEditor.shared?.applyTheme()
            }
            if key.isEmpty || key.hasPrefix("files.preview.") || Theme.launcher.previewKey != preview {
                Launcher.shared.preview.reloadOptions()
            }
        }
        if key == "launcher.max_results" { Launcher.shared.scheduleRefresh(view: false) }
        if key.isEmpty || key == "launcher.hotkey" {
            refreshLauncherShortcut()
        }
        if key.isEmpty || key == "launcher.menu" { Trace.span("updateStatus") { updateStatus() } }
        if key.isEmpty || key == "launcher.login" {
            let want = Core.option("launcher.login") as? Bool ?? true
            loginQueue.async {
                do { try Self.login(want) } catch {
                    Log.warn("Open at Login: \(error.localizedDescription)")
                    if !key.isEmpty {
                        DispatchQueue.main.async {
                            guard Core.option("launcher.login") as? Bool == want else { return }
                            Toast.show("Could not change Open at Login. \(error.localizedDescription)", kind: "warn")
                        }
                    }
                }
            }
        }
        if key.isEmpty || key.hasPrefix("windows.switcher.") || key == "browsers.private_tabs" {
            Switcher.shared.reload()
        }
        if key.isEmpty || key.hasPrefix("flows.") { FlowEditor.reloadPreferences() }
        Settings.shared.changed(key)
    }

    static func login(_ on: Bool) throws {
        let svc = SMAppService.mainApp, key = "zwei.loginPath", here = Bundle.main.bundlePath
        let moved = UserDefaults.standard.string(forKey: key).map { $0 != here } ?? false
        if on {
            if svc.status == .enabled, moved { try? svc.unregister() }
            if svc.status != .enabled || moved { try svc.register() }
            UserDefaults.standard.set(here, forKey: key)
        } else {
            if svc.status == .enabled || svc.status == .requiresApproval { try svc.unregister() }
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    func refreshLauncherShortcut() {
        let chord = Core.option("launcher.hotkey") as? String ?? LauncherShortcut.defaultChord
        LauncherShortcut.shared.apply(chord)
        let status = LauncherShortcut.shared.status
        launcherMenuItem?.subtitle = status.active.map { "\(Keys.display($0)) global shortcut" } ?? ""
        let notice = status.conflict == nil ? "" : [chord, status.active ?? ""].joined(separator: "/")
        let defaults = UserDefaults.standard
        guard (defaults.string(forKey: "zwei.shortcutNotice") ?? "") != notice else { return }
        defaults.set(notice, forKey: "zwei.shortcutNotice")
        guard !notice.isEmpty else { return }
        let hint =
            status.active.map { "Use \(Keys.display($0)) to open Zwei." } ?? "Choose a shortcut in General settings."
        Toast.show("\(Keys.display(chord)) is in use. \(hint)", kind: "warn", secs: 5)
    }

    private func updateStatus() {
        let show = Core.option("launcher.menu") as? Bool ?? true
        if show, status == nil {
            let s = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            s.autosaveName = "zwei.main"
            s.button?.image = Logo.image(size: 18)
            s.menu = mainMenu()
            status = s
        } else if !show, let s = status {
            NSStatusBar.system.removeStatusItem(s)
            status = nil
        }
    }

    private func mainMenu() -> NSMenu {
        let m = NSMenu()
        m.delegate = self
        func item(_ title: String, _ symbol: String, _ key: String = "", _ action: Selector) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self
            i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            m.addItem(i)
        }
        item("Open Zwei", "magnifyingglass", "", #selector(openLauncher))
        launcherMenuItem = m.items.last
        let status = LauncherShortcut.shared.status
        launcherMenuItem?.subtitle = status.active.map { "\(Keys.display($0)) global shortcut" } ?? ""
        m.addItem(.separator())
        item("Workflows", "point.3.connected.trianglepath.dotted", "", #selector(openFlows))
        item("Settings…", "gearshape", ",", #selector(openSettings))
        item("Permissions…", "hand.raised", "", #selector(openPermissions))
        item("Launcher Shortcut…", "keyboard", "", #selector(openLauncherShortcut))
        item("Edit init.lua", "curlybraces", "", #selector(editConfig))
        item("Reload", "arrow.clockwise", "r", #selector(reload))
        item("Zwei Help", "questionmark.circle", "", #selector(openHelp))
        item("Check for Updates…", "arrow.down.circle", "", #selector(checkForUpdates))
        let separator = NSMenuItem.separator()
        m.addItem(separator)
        accessibilitySeparator = separator
        item("Allow Accessibility…", "hand.raised", "", #selector(grantAccess))
        accessibilityMenuItem = m.items.last
        accessibilityMenuItem?.subtitle = "For switcher shortcuts and window controls"
        m.addItem(.separator())
        item("Quit Zwei", "power", "q", #selector(quit))
        return m
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let trusted = AXIsProcessTrusted()
        accessibilityMenuItem?.isHidden = trusted
        accessibilitySeparator?.isHidden = trusted
    }

    @objc private func openLauncher() { Launcher.shared.show() }
    @objc private func openFlows() { FlowEditor.open(nil) }
    @objc private func openHelp() { Help.open() }
    @objc private func checkForUpdates() {
        Launcher.shared.show()
        Core.call("run", ["name": "zwei.check_for_updates"])
    }
    @objc private func openSettings() { Settings.shared.show(page: nil) }
    @objc private func openPermissions() { AppPermissions.show() }
    @objc private func openLauncherShortcut() { Settings.shared.show(page: "launcher", focus: "launcher.hotkey") }
    @objc private func editConfig() { Settings.openConfig() }
    @objc private func saveSource() {
        if Settings.shared.sourceIsKey {
            Settings.shared.model.source?.save()
        } else {
            PluginSourceEditor.keyEditor?.save()
        }
    }
    @objc private func findSettings() { Settings.shared.model.searchRequest += 1 }
    @objc private func reload() { Core.call("reload") }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func grantAccess() {
        Switcher.grantAccessibility()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !Windows.consumeReopen() { Launcher.shared.show() }
        return false
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(findSettings) { return Settings.shared.isKey }
        guard menuItem.action == #selector(saveSource) else { return true }
        if Settings.shared.sourceIsKey { return Settings.shared.model.source?.dirty == true }
        return PluginSourceEditor.keyEditor?.canSave == true
    }

    func applicationWillTerminate(_ notification: Notification) {
        zwei_shutdown()
    }
}

private func writeIconset(_ dir: String) throws {
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let px = CGFloat(base * scale)
            guard
                let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(px), pixelsHigh: Int(px), bitsPerSample: 8,
                    samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            else {
                throw CocoaError(.fileWriteUnknown)
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            Logo.appIcon(px).draw(in: NSRect(x: 0, y: 0, width: px, height: px))
            NSGraphicsContext.restoreGraphicsState()
            let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
            guard let png = rep.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try png.write(to: URL(fileURLWithPath: dir + "/" + name), options: .atomic)
        }
    }
}

if let i = CommandLine.arguments.firstIndex(of: "--iconset") {
    guard i + 1 < CommandLine.arguments.count else { exit(2) }
    do {
        try writeIconset(CommandLine.arguments[i + 1])
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("Could not write iconset. \(error.localizedDescription)\n".utf8))
        exit(1)
    }
}

Trace.log("main")
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
