import AppKit
import ApplicationServices
import CoreGraphics
import SwiftUI

struct SwitcherSetup: View {
    @ObservedObject private var switcher = Switcher.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            statusView
            Button("Review Permissions…", action: AppPermissions.show)
                .controlSize(.small)
        }
        .onAppear { switcher.start() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            switcher.start()
        }
    }

    @ViewBuilder private var statusView: some View {
        if let status = switcher.captureStatus {
            VStack(alignment: .leading, spacing: 6) {
                Text(status.message)
                    .foregroundStyle(.secondary)
                if status.state == .needsAccessibility {
                    if status.appPath != SwitcherCapture.canonicalPath {
                        Text(
                            "Running from \(status.appPath). If you installed Zwei in Applications, open that copy before granting access."
                        )
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    }
                }
                if status.state == .needsAccessibility || status.state == .unavailable {
                    HStack {
                        if status.state == .needsAccessibility {
                            Button("Allow Accessibility…", action: Switcher.grantAccessibility)
                        }
                        Button("Retry") { switcher.start() }
                    }
                    .buttonStyle(.bordered)
                }
            }
            .font(.callout)
        }
    }
}

struct SwitcherPreviewSetup: View {
    @State private var granted: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if granted == true {
                Text("Screen Recording access is enabled for window previews.")
                    .foregroundStyle(.secondary)
            } else if granted == false {
                Text(
                    "Window previews need Screen Recording. Enable Zwei in System Settings › Privacy & Security › Screen & System Audio Recording."
                )
                .foregroundStyle(.secondary)
                Text("Use Check Access after changing the setting. Reopen Zwei only if macOS asks.")
                    .foregroundStyle(.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack { actions }.fixedSize()
                    VStack(alignment: .leading) { actions }
                }
                .buttonStyle(.bordered)
            }
        }
        .font(.callout)
        .onAppear(perform: recheck)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            recheck()
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Allow Screen Recording…") {
            AppPermissions.requestScreenRecording()
            recheck()
        }
        Button("System Settings", action: AppPermissions.openScreenRecordingSettings)
        Button("Check Access", action: recheck)
    }

    private func recheck() { granted = CGPreflightScreenCaptureAccess() }
}
