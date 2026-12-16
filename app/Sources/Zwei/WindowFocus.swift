import AppKit
import ApplicationServices

final class WindowFocus {
    private static let queue = DispatchQueue(label: "zwei.window-focus", qos: .userInteractive)
    private let app: NSRunningApplication
    private let pid: pid_t
    private var window: CGWindowID
    private var cached: AXUIElement?
    private let appOnly: Bool
    private let current: () -> Bool
    private let done: (Bool) -> Void
    private var previous: pid_t?

    init(
        _ app: NSRunningApplication, window: CGWindowID, cached: AXUIElement? = nil,
        appOnly: Bool = false, current: @escaping () -> Bool = { true }, done: @escaping (Bool) -> Void
    ) {
        self.app = app
        pid = app.processIdentifier
        self.window = window
        self.cached = cached
        self.appOnly = appOnly
        self.current = current
        self.done = done
        previous = NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    private var eligible: Bool {
        guard current(), !app.isTerminated else { return false }
        guard let front = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return true }
        if front == pid {
            previous = nil
            return true
        }
        return front == previous
    }

    func start() {
        request(0)
    }

    private func request(_ attempt: Int) {
        Self.queue.async { [self] in
            var id = window
            var element = AX.window(app, id: id, cached: cached)
            if element == nil, id != 0, !AX.ownsWindow(pid, id: id) { id = 0 }
            if id == 0, appOnly, attempt == 0, !app.isTerminated {
                let application = AX.app(pid, timeout: 0.12)
                element =
                    AX.element(AX.attr(application, kAXFocusedWindowAttribute))
                    ?? AX.element(AX.attr(application, kAXMainWindowAttribute))
                id = element.flatMap(AX.id) ?? Switcher.zorder().first { $0.0 == pid }?.1 ?? 0
                if id == 0 {
                    element = AX.windows(of: pid, timeout: 0.12).first {
                        AX.attr($0, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole
                    }
                    id = element.flatMap(AX.id) ?? 0
                } else if element.flatMap(AX.id) != id {
                    element = AX.window(app, id: id)
                }
            }
            DispatchQueue.main.async { [self, id, element] in
                guard eligible, id != 0 || appOnly else { return done(false) }
                window = id
                cached = element
                if app.isHidden { app.unhide() }
                if appOnly && attempt > 1 && app.isActive {
                    app.activate(options: [.activateAllWindows])
                } else if !app.isActive {
                    if NSApp.isActive { NSApp.yieldActivation(to: app) }
                    app.activate(options: [])
                }
                Self.queue.async { [self] in
                    guard !app.isTerminated else { return DispatchQueue.main.async { self.done(false) } }
                    if window != 0 {
                        AX.bringForward(app, id: window, element: element, force: attempt > 0)
                    } else {
                        AXUIElementSetAttributeValue(AX.app(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
                    }
                    check(attempt)
                }
            }
        }
    }

    private func check(_ attempt: Int) {
        Self.queue.asyncAfter(deadline: .now() + .milliseconds(WindowOrder.delays[attempt])) { [self] in
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            let raised = WindowOrder.raised(pid, window, in: list as? [[String: Any]] ?? [])
            DispatchQueue.main.async { [self] in
                guard eligible else { return done(false) }
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
                switch WindowOrder.step(attempt, active: front, raised: raised, window: window) {
                case .success: done(true)
                case .failed: done(false)
                case .raise: request(attempt + 1)
                case .activate:
                    activateExisting()
                    check(attempt + 1)
                case .wait: check(attempt + 1)
                }
            }
        }
    }

    private func activateExisting() {
        guard let url = app.bundleURL, let id = app.bundleIdentifier,
            NSRunningApplication.runningApplications(withBundleIdentifier: id).count == 1
        else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        config.allowsRunningApplicationSubstitution = false
        config.promptsUserIfNeeded = false
        config.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }
}
