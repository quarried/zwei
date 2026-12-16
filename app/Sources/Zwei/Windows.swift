import AppKit

enum Windows {
    private static let shown = NSHashTable<NSWindow>.weakObjects()
    private static weak var requested: NSWindow?
    private static var request = 0
    private static var reopenUntil = DispatchTime(uptimeNanoseconds: 0)

    private static let observers: [NSObjectProtocol] = [
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            guard DispatchTime.now() <= reopenUntil, let window = requested, shown.contains(window) else { return }
            requested = nil
            bringForward(window)
        },
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) {
            event in
            if let window = event.object as? NSWindow { dismiss(window) }
        },
    ]

    static func present(_ window: NSWindow, dismissLauncher: Bool = true) {
        _ = observers
        shown.add(window)
        request += 1
        let current = request
        if dismissLauncher, Launcher.shared.hideForWindow() {
            DispatchQueue.main.async { [weak window] in
                guard request == current, let window, shown.contains(window) else { return }
                foreground(window)
            }
        } else {
            foreground(window)
        }
    }

    private static func foreground(_ window: NSWindow) {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if window.isMiniaturized { window.deminiaturize(nil) }

        if NSApp.isActive {
            requested = nil
            bringForward(window)
            return
        }

        let pending = requested != nil && DispatchTime.now() <= reopenUntil
        requested = window
        reopenUntil = .now() + 2
        bringForward(window)
        if pending { return }

        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else {
            NSApp.activate()
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.addsToRecentItems = false
        config.allowsRunningApplicationSubstitution = false
        config.promptsUserIfNeeded = false
        NSWorkspace.shared.openApplication(at: bundle, configuration: config) { _, error in
            if let error { Trace.log("window activation: \(error.localizedDescription)") }
        }
    }

    static func consumeReopen() -> Bool {
        guard DispatchTime.now() <= reopenUntil else { return false }
        if NSApp.isActive, let window = requested, shown.contains(window) {
            bringForward(window)
        }
        return true
    }

    static func dismiss(_ window: NSWindow) {
        guard shown.contains(window) else { return }
        shown.remove(window)
        if requested === window { requested = nil }
        DispatchQueue.main.async {
            if shown.allObjects.isEmpty { NSApp.setActivationPolicy(.accessory) }
        }
    }

    private static func bringForward(_ window: NSWindow) {
        let behavior = window.collectionBehavior
        if window.isVisible, !window.isOnActiveSpace,
            !behavior.contains(.canJoinAllSpaces), !behavior.contains(.moveToActiveSpace)
        {
            window.collectionBehavior.insert(.moveToActiveSpace)
            DispatchQueue.main.async { window.collectionBehavior = behavior }
        }
        window.makeKeyAndOrderFront(nil)
    }
}
