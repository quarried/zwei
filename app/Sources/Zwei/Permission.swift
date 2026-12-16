import Foundation

enum Permission: String, CaseIterable {
    case accessibility, screen, clipboard, notifications, calendar, reminders, contacts
    case automation, folders, disk

    var info: (title: String, icon: String, detail: String, pane: String) {
        switch self {
        case .accessibility:
            return (
                "Accessibility", "accessibility",
                "Switch and move windows, read selected text and paste into other apps.", "Privacy_Accessibility"
            )
        case .screen:
            return (
                "Screen Recording", "rectangle.dashed.badge.record",
                "Show window previews, take screenshots and recognize text on screen.", "Privacy_ScreenCapture"
            )
        case .clipboard:
            return (
                "Paste from Other Apps", "doc.on.clipboard",
                "Read copied items for clipboard history. macOS can ask the first time.", "Privacy_Pasteboard"
            )
        case .notifications:
            return ("Notifications", "bell", "Show timer alerts, workflow messages and update notices.", "")
        case .calendar:
            return (
                "Calendars", "calendar", "Show upcoming events in Agenda and create events you request.",
                "Privacy_Calendars"
            )
        case .reminders:
            return ("Reminders", "list.bullet", "List your reminders and add or complete tasks.", "Privacy_Reminders")
        case .contacts:
            return (
                "Contacts", "person.crop.circle", "Find people and use their phone numbers or email addresses.",
                "Privacy_Contacts"
            )
        case .automation:
            return (
                "Automation", "app.connected.to.app.below.fill",
                "Control apps like Finder and Safari. macOS asks separately for each app when you use it.",
                "Privacy_Automation"
            )
        case .folders:
            return (
                "Files and Folders", "folder",
                "Search selected locations. macOS asks when Zwei first needs a protected folder.",
                "Privacy_FilesAndFolders"
            )
        case .disk:
            return (
                "Full Disk Access", "internaldrive",
                "Read protected data for features like Focus status. This gives broad file access. Leave it off unless needed.",
                "Privacy_AllFiles"
            )
        }
    }

    enum State: String {
        case ask, granted, denied, limited, manual, onUse

        var action: String {
            switch self {
            case .ask: return "Allow…"
            case .granted: return "Allowed"
            case .limited: return "Limited…"
            case .onUse: return "On first use"
            case .manual, .denied: return "Settings…"
            }
        }
    }

    static let welcomeKey = "zwei.permissionsPresented"

    static func shouldWelcome(_ defaults: UserDefaults) -> Bool {
        !defaults.bool(forKey: welcomeKey)
    }

    var promptKey: String { "zwei.permissions.\(rawValue).asked" }

    func wasAsked(_ identity: String, in defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: promptKey) == identity
    }
}
