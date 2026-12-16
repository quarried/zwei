import AppKit

enum SecretPrompt {
    private static var alerts: [Int: NSAlert] = [:]
    static var active: Bool { !alerts.isEmpty }

    static func show(_ args: [String: Any]) {
        guard let id = args["_reply"] as? NSNumber else { return }
        let alert = NSAlert()
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = args.str("placeholder")
        field.stringValue = args.str("default")
        alert.messageText = args.str("title")
        alert.accessoryView = field
        alert.addButton(withTitle: args.str("ok").ifEmpty("Confirm"))
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = field
        alerts[id.intValue] = alert
        DispatchQueue.main.async {
            let finish: (NSApplication.ModalResponse) -> Void = { response in
                let current = alerts.removeValue(forKey: id.intValue)
                let value = current === alert && response == .alertFirstButtonReturn ? field.stringValue : nil
                field.stringValue = ""
                Observers.lastChange = NSPasteboard.general.changeCount
                Host.reply(["_reply": id], value)
            }
            guard alerts[id.intValue] === alert, Launcher.shared.visible else {
                finish(.cancel)
                return
            }
            alert.beginSheetModal(for: Launcher.shared.panel, completionHandler: finish)
        }
    }

    static func cancel(_ id: Int) {
        guard let alert = alerts.removeValue(forKey: id) else { return }
        (alert.accessoryView as? NSSecureTextField)?.stringValue = ""
        Observers.lastChange = NSPasteboard.general.changeCount
        alert.window.sheetParent?.endSheet(alert.window, returnCode: .cancel)
    }

    static func dismiss() {
        for alert in alerts.values {
            alert.window.sheetParent?.endSheet(alert.window, returnCode: .cancel)
        }
    }

    static func reset() {
        for id in Array(alerts.keys) { cancel(id) }
    }
}
