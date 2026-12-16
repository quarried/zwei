import AppKit
import UserNotifications

enum Notifier {
    private final class Delivery {
        let id: String
        let content: UNMutableNotificationContent
        let actions: [String]
        var cancelled = false

        init(id: String, content: UNMutableNotificationContent, actions: [String]) {
            self.id = id
            self.content = content
            self.actions = actions
        }

        func fallback() {
            guard !cancelled else { return }
            let message = [content.title, content.subtitle, content.body].filter { !$0.isEmpty }.joined(
                separator: " · ")
            Toast.show(message, icon: "symbol:bell", secs: 3)
        }
    }

    private static let delegate = NotificationDelegate()
    private static var waiting: [Delivery] = []
    private static var current: Delivery?
    private(set) static var permission = "unknown"

    static func start() {
        guard let c = center else { return }
        c.delegate = delegate
        refresh()
    }

    static func refresh(_ done: @escaping () -> Void = {}) {
        guard let c = center else { return }
        Task { @MainActor in
            _ = await allowed(c, ask: false)
            done()
        }
    }

    private static var center: UNUserNotificationCenter? { Bundle.main.bundleIdentifier == nil ? nil : .current() }

    @MainActor private static func allowed(_ c: UNUserNotificationCenter, ask: Bool) async -> Bool {
        var status = await c.notificationSettings().authorizationStatus
        if ask && status == .notDetermined {
            do { _ = try await c.requestAuthorization(options: [.alert, .sound]) } catch { return false }
            status = await c.notificationSettings().authorizationStatus
        }
        let ok = status == .authorized || status == .provisional
        permission = ok ? "granted" : status == .denied ? "denied" : "unknown"
        return ok
    }

    static func request() {
        guard let c = center else { return }
        Task { @MainActor in _ = await allowed(c, ask: true) }
    }

    static func clear(_ id: String?) {
        if let id {
            waiting.removeAll { $0.id == id }
            if current?.id == id { current?.cancelled = true }
            center?.removePendingNotificationRequests(withIdentifiers: [id])
            center?.removeDeliveredNotifications(withIdentifiers: [id])
        } else {
            waiting.removeAll()
            current?.cancelled = true
            center?.removeAllPendingNotificationRequests()
            center?.removeAllDeliveredNotifications()
        }
    }

    private static func deliver() {
        guard current == nil, !waiting.isEmpty else { return }
        let item = waiting.removeFirst()
        current = item
        Task { @MainActor in
            defer {
                current = nil
                deliver()
            }
            guard !item.cancelled, let c = center, await allowed(c, ask: true) else { return item.fallback() }
            if !item.actions.isEmpty && !item.cancelled {
                let cat = "zwei.actions." + item.actions.joined(separator: "\u{1f}")
                let categories = await c.notificationCategories()
                if !categories.contains(where: { $0.identifier == cat }) {
                    let actions = item.actions.map { UNNotificationAction(identifier: $0, title: $0) }
                    let new = UNNotificationCategory(
                        identifier: cat, actions: actions, intentIdentifiers: [], options: [.customDismissAction])
                    c.setNotificationCategories(categories.union([new]))
                }
                item.content.categoryIdentifier = cat
            }
            guard !item.cancelled else { return }
            do {
                try await c.add(UNNotificationRequest(identifier: item.id, content: item.content, trigger: nil))
                if item.cancelled {
                    c.removePendingNotificationRequests(withIdentifiers: [item.id])
                    c.removeDeliveredNotifications(withIdentifiers: [item.id])
                }
            } catch { item.fallback() }
        }
    }

    static func post(id: String, title: String, subtitle: String, body: String, sound: String, actions: [String] = []) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.body = body
        if !sound.isEmpty { content.sound = .default }
        if current?.id == id { current?.cancelled = true }
        waiting.removeAll { $0.id == id }
        waiting.append(Delivery(id: id, content: content, actions: actions))
        deliver()
    }
}

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let id = response.notification.request.identifier
        let action =
            [UNNotificationDefaultActionIdentifier, UNNotificationDismissActionIdentifier].contains(
                response.actionIdentifier)
            ? "" : response.actionIdentifier
        let text = (response as? UNTextInputNotificationResponse)?.userText ?? ""
        let dismissed = response.actionIdentifier == UNNotificationDismissActionIdentifier
        DispatchQueue.main.async {
            Core.call("notify.click", ["id": id, "action": action, "text": text, "dismissed": dismissed])
        }
        completionHandler()
    }
}
