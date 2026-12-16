import AppKit
import CoreServices

enum Watchers {
    private static var streams: [Int: (FSEventStreamRef, Unmanaged<Watch>)] = [:]
    private static var next = 1
    private static let queue = DispatchQueue(label: "zwei.fsevents", qos: .utility)

    final class Watch {
        let id: Int
        let root: String
        let recursive: Bool
        let names: Bool
        let files: Bool
        let hidden: Bool
        let index: Bool
        let skipNames: Set<String>
        let skipPaths: [String]
        static let noise = [".git", "node_modules", "target", ".build", "DerivedData", "Caches", ".Trash"]

        init(_ id: Int, _ a: [String: Any]) {
            self.id = id
            let raw = (a.str("path") as NSString).expandingTildeInPath
            index = a.bool("index")
            root =
                index
                ? raw
                : (realpath(raw, nil).map { p in
                    defer { free(p) }
                    return String(cString: p)
                } ?? raw)
            recursive = a.bool("recursive")
            names = a.bool("names")
            files = names || a.bool("files", true)
            hidden = a.bool("hidden", true)
            var skip = a["skip"] as? [String] ?? []
            if recursive && !index {
                skip += Self.noise
                let lib = NSHomeDirectory() + "/Library"
                if root != lib, !root.hasPrefix(lib + "/") { skip.append(lib) }
            }
            skipNames = Set(skip.filter { !$0.hasPrefix("/") && !$0.hasPrefix("~") })
            skipPaths = skip.filter { $0.hasPrefix("/") || $0.hasPrefix("~") }.map {
                ($0 as NSString).expandingTildeInPath.trimmingCharacters(in: ["/"])
            }.map { "/" + $0 }
        }

        func allows(_ p: String, _ flags: FSEventStreamEventFlags) -> Bool {
            if names,
                flags
                    & FSEventStreamEventFlags(
                        kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved
                            | kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagMustScanSubDirs) == 0
            {
                return false
            }
            if !recursive, p != root, (p as NSString).deletingLastPathComponent != root { return false }
            if skipPaths.contains(where: { p == $0 || p.hasPrefix($0 + "/") }) { return false }
            guard !skipNames.isEmpty || !hidden else { return true }
            let rel = p.hasPrefix(root) ? p.dropFirst(root.count) : Substring(p)
            return !rel.split(separator: "/").contains {
                (!hidden && $0.hasPrefix(".")) || skipNames.contains(String($0))
            }
        }
    }

    static func add(_ a: [String: Any]) -> Int {
        let id = next
        next += 1
        let w = Unmanaged.passRetained(Watch(id, a))
        var ctx = FSEventStreamContext(version: 0, info: w.toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let w = Unmanaged<Watch>.fromOpaque(info).takeUnretainedValue()
            let raw = UnsafeBufferPointer(start: paths.assumingMemoryBound(to: UnsafePointer<CChar>.self), count: count)
            var seen = Set<String>()
            var list: [String] = []
            for i in 0..<count {
                if w.index,
                    flags[i]
                        & FSEventStreamEventFlags(
                            kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged) != 0
                {
                    list = [w.root]
                    break
                }
                var p = String(cString: raw[i])
                if p.count > 1, p.hasSuffix("/") { p.removeLast() }
                if w.allows(p, flags[i]), seen.insert(p).inserted { list.append(p) }
                if w.index && list.count >= 10_000 {
                    list = [w.root]
                    break
                }
            }
            guard !list.isEmpty else { return }
            let id = w.id
            DispatchQueue.main.async {
                if Watchers.streams[id] != nil { Host.emit("fs.change", ["id": id, "paths": list]) }
            }
        }
        let watch = w.takeUnretainedValue()
        let latency: CFTimeInterval = watch.recursive ? 1 : 0.5
        let flags =
            (watch.index ? kFSEventStreamCreateFlagWatchRoot : 0)
            | (watch.files ? kFSEventStreamCreateFlagFileEvents : 0)
            | (watch.recursive ? 0 : kFSEventStreamCreateFlagNoDefer)
        guard
            let s = FSEventStreamCreate(
                nil, cb, &ctx, [watch.root] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                FSEventStreamCreateFlags(flags))
        else {
            w.release()
            return 0
        }
        FSEventStreamSetDispatchQueue(s, queue)
        guard FSEventStreamStart(s) else {
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
            queue.async { w.release() }
            return 0
        }
        streams[id] = (s, w)
        return id
    }

    static func reset() { Array(streams.keys).forEach(remove) }

    static func remove(_ id: Int) {
        guard let (s, w) = streams.removeValue(forKey: id) else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        queue.async { w.release() }
    }
}

enum Observers {
    nonisolated(unsafe) static var lastChange = NSPasteboard.general.changeCount
    private static var started: Set<String> = []
    private static var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private static var clipTimer: Timer?

    static func reset() {
        started = []
        tokens.forEach { $0.0.removeObserver($0.1) }
        tokens = []
        clipTimer?.invalidate()
        clipTimer = nil
    }

    static func start(_ name: String) {
        guard !started.contains(name) else { return }
        started.insert(name)
        let ws = NSWorkspace.shared.notificationCenter
        let dist = DistributedNotificationCenter.default()
        func app(_ n: Notification) -> [String: Any]? {
            (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication).map(Host.describe)
        }
        func observe(_ c: NotificationCenter, _ n: Notification.Name, _ data: @escaping (Notification) -> Any?) {
            tokens.append(
                (c, c.addObserver(forName: n, object: nil, queue: .main) { note in Host.emit(name, data(note)) }))
        }
        switch name {
        case "app.launch": observe(ws, NSWorkspace.didLaunchApplicationNotification, app)
        case "app.quit": observe(ws, NSWorkspace.didTerminateApplicationNotification, app)
        case "app.focus": observe(ws, NSWorkspace.didActivateApplicationNotification, app)
        case "sys.wake": observe(ws, NSWorkspace.didWakeNotification) { _ in nil }
        case "sys.sleep": observe(ws, NSWorkspace.willSleepNotification) { _ in nil }
        case "sys.lock": observe(dist, .init("com.apple.screenIsLocked")) { _ in nil }
        case "sys.unlock": observe(dist, .init("com.apple.screenIsUnlocked")) { _ in nil }
        case "sys.dark":
            observe(dist, .init("AppleInterfaceThemeChangedNotification")) { _ in
                UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
            }
        case "screen.change":
            observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { _ in nil }
        case "space.change": observe(ws, NSWorkspace.activeSpaceDidChangeNotification) { _ in nil }
        case "clip.change":
            let (timer, token) = observeClipboard(ws)
            clipTimer = timer
            tokens.append((ws, token))
        default: Sensors.start(name)
        }
    }
}
