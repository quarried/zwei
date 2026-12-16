import Combine

final class LauncherShortcut: ObservableObject {
    enum Conflict: Equatable {
        case system
        case unavailable
    }

    struct Status: Equatable {
        var requested = ""
        var active: String?
        var conflict: Conflict?
    }

    static let shared = LauncherShortcut()
    static let commandSpace = "cmd+space"
    static let defaultChord = commandSpace
    static let fallbackChord = "alt+space"
    @Published private(set) var status = Status()

    func apply(_ requested: String) {
        var next = Status(requested: requested)
        defer { if status != next { status = next } }
        guard !requested.isEmpty else {
            Hotkeys.unbind("launcher")
            return
        }
        if Hotkeys.systemUses(requested) {
            next.conflict = .system
        } else if Hotkeys.bind("launcher", requested, exclusive: true) {
            next.active = requested
            return
        } else {
            next.conflict = .unavailable
        }
        var tried: Set<String> = [requested]
        for chord in [status.active, Self.fallbackChord, "alt+shift+space"].compactMap({ $0 }) {
            if tried.insert(chord).inserted, !Hotkeys.systemUses(chord),
                Hotkeys.bind("launcher", chord, exclusive: true)
            {
                next.active = chord
                return
            }
        }
        Hotkeys.unbind("launcher")
    }
}
