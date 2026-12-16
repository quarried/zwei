import AppKit
import ApplicationServices
import SwiftUI

final class AppPermissions: NSObject, NSWindowDelegate {
    private static let shared = AppPermissions()
    private static let signature = FileInfo.codesign(Bundle.main.bundleURL)
    private static let identity = signature.team ?? signature.hash?.base64EncodedString() ?? "local"
    static let hasTeam = signature.team != nil
    private var window: NSWindow?

    static func welcome() {
        guard Bundle.main.bundleIdentifier != nil, Permission.shouldWelcome(.standard) else { return }
        show()
    }

    static func show() {
        if let window = shared.window { return Windows.present(window) }
        let size = NSSize(width: 600, height: min(770, (NSScreen.main?.visibleFrame.height ?? 850) - 80))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.title = "Zwei Permissions"
        window.isReleasedWhenClosed = false
        window.delegate = shared
        let view = NSHostingView(
            rootView: PermissionsView(welcome: Permission.shouldWelcome(.standard)) { [weak window] in
                window?.performClose(nil)
            })
        view.sizingOptions = []
        window.contentView = view
        window.minSize = NSSize(width: 490, height: 410)
        window.setContentSize(size)
        window.center()
        shared.window = window
        Windows.present(window)
    }

    func windowWillClose(_ notification: Notification) {
        UserDefaults.standard.set(true, forKey: Permission.welcomeKey)
        window = nil
    }

    static func requestAccessibility() {
        guard !AXIsProcessTrusted() else { return }
        guard firstAsk(.accessibility) else { return settings(.accessibility) }
        _ = AXIsProcessTrustedWithOptions(
            [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    static func requestScreenRecording() {
        guard !CGPreflightScreenCaptureAccess() else { return }
        guard firstAsk(.screen) else { return settings(.screen) }
        _ = CGRequestScreenCaptureAccess()
    }

    private static func firstAsk(_ permission: Permission) -> Bool {
        if permission.wasAsked(identity) { return false }
        UserDefaults.standard.set(identity, forKey: permission.promptKey)
        return true
    }

    static func openScreenRecordingSettings() { settings(.screen) }

    static func openPrivacyPane(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    static func settings(_ permission: Permission) {
        if permission == .notifications {
            let id = Bundle.main.bundleIdentifier ?? ""
            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
                NSWorkspace.shared.open(url)
            }
        } else {
            openPrivacyPane(permission.info.pane)
        }
    }

    static func state(_ permission: Permission) -> Permission.State {
        switch permission {
        case .accessibility:
            if AXIsProcessTrusted() { return .granted }
            return permission.wasAsked(identity) ? .denied : .ask
        case .screen:
            if CGPreflightScreenCaptureAccess() { return .granted }
            return permission.wasAsked(identity) ? .denied : .ask
        case .clipboard:
            switch NSPasteboard.general.accessBehavior {
            case .alwaysAllow: return .granted
            case .alwaysDeny: return .denied
            case .default: return .onUse
            default: return .manual
            }
        case .automation, .folders, .disk: return .manual
        case .notifications, .calendar, .reminders, .contacts:
            let value =
                permission == .notifications
                ? Notifier.permission : PIM.status(permission.rawValue, distinguishLimited: true)
            return Permission.State(rawValue: value) ?? .ask
        }
    }

    static func request(_ permission: Permission) {
        guard state(permission) == .ask else { return settings(permission) }
        switch permission {
        case .accessibility: Switcher.grantAccessibility()
        case .screen: requestScreenRecording()
        case .notifications: Notifier.request()
        case .calendar, .reminders, .contacts:
            if !PIM.ask(permission.rawValue) { settings(permission) }
        default: settings(permission)
        }
    }
}

private struct PermissionsView: View {
    let welcome: Bool
    let dismiss: () -> Void
    @State private var states: [Permission: Permission.State] = [:]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: Logo.appIcon(128)).resizable().frame(width: 62, height: 62).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(welcome ? "Welcome to Zwei" : "Permissions").font(.title.bold())
                    Text("Choose the features you use. All permissions are optional.")
                    if welcome, let chord = LauncherShortcut.shared.status.active {
                        Text("Press \(Keys.display(chord)) to open Zwei.").foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }.padding(.horizontal, 20).padding(.vertical, 15)
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Permission.allCases, id: \.self) { permission in
                        if permission != .accessibility { Divider().padding(.leading, 40) }
                        row(permission, states[permission] ?? .manual)
                    }
                }.padding(.horizontal, 24)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if !AppPermissions.hasTeam {
                    Text("This copy was built locally. macOS may ask for access again after an update.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                        .help(Bundle.main.bundlePath)
                    Button("Check Again") { refresh() }
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }.padding(.horizontal, 22).padding(.vertical, 14)
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in check() }
    }

    private func row(_ permission: Permission, _ state: Permission.State) -> some View {
        let info = permission.info
        return HStack(spacing: 12) {
            Image(systemName: info.icon).font(.title2).foregroundStyle(.tint).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.title).font(.headline)
                Text(info.detail).font(.callout).foregroundStyle(.secondary).fixedSize(
                    horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if state == .onUse {
                Text(state.action).foregroundStyle(.secondary)
            } else {
                Button {
                    AppPermissions.request(permission)
                    check()
                } label: {
                    if state == .granted {
                        Label(state.action, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Text(state.action).frame(minWidth: 76)
                    }
                }
                .accessibilityLabel(
                    state == .ask ? "Allow \(info.title)" : "Open \(info.title) settings, \(state.action)")
            }
        }.padding(.vertical, 8)
    }

    private func refresh() {
        check()
        Notifier.refresh { check() }
    }

    private func check() {
        let next = Dictionary(uniqueKeysWithValues: Permission.allCases.map { ($0, AppPermissions.state($0)) })
        guard next != states else { return }
        states = next
        Switcher.shared.start()
        Core.call("permissions.changed")
    }
}
