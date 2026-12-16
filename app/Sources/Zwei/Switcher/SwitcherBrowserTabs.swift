import AppKit
import ApplicationServices

enum Tabs {
    struct Row: Decodable {
        let window: Int
        let windowIndex: Int
        let index: Int
        let tabID: String?
        let active: Bool
        let windowTitle: String
        let title: String
        let url: String

        enum CodingKeys: String, CodingKey {
            case window, index, active, title, url
            case windowIndex = "window_index", tabID = "tab_id", windowTitle = "window_title"
        }

        var key: String {
            if let tabID { return "\(window):id:\(tabID)" }
            return "\(window):row:\(index):\(title.utf8.count):\(title)\(url)"
        }
    }

    static let queue = DispatchQueue(label: "zwei.switcher.tabs", qos: .userInitiated)
    static let background: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "zwei.switcher.tab-list"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 2
        return queue
    }()
    private static var asked = Set<String>()

    private static let lock = NSLock()
    private static var families: [String: String] = [:]

    private static var listScript = ""
    private static var selectScripts: [String: String] = [:]
    private static var includePrivate = false

    static func load() -> Bool {
        let map = Core.dict("browsers.scripting").compactMapValues { $0 as? String }
        let showPrivate = Core.option("browsers.private_tabs") as? Bool ?? false
        return lock.withLock {
            let changed = includePrivate != showPrivate || families != map
            families = map
            includePrivate = showPrivate
            listScript = ""
            selectScripts = [:]
            return changed
        }
    }

    static func prepare() {
        guard lock.withLock({ listScript.isEmpty }) else { return }
        let scripts = Core.dict("browsers.scripts")
        lock.withLock {
            listScript = scripts.str("list")
            selectScripts = scripts["select"] as? [String: String] ?? [:]
        }
    }

    static func kind(_ id: String) -> String? { lock.withLock { families[id] } }

    static func allowed(_ id: String, ask: Bool) -> Bool {
        let target = NSAppleEventDescriptor(bundleIdentifier: id)
        return withExtendedLifetime(target) {
            guard let d = target.aeDesc else { return false }
            func check(_ prompt: Bool) -> OSStatus {
                AEDeterminePermissionToAutomateTarget(d, AEEventClass(typeWildCard), AEEventID(typeWildCard), prompt)
            }
            let ok = check(false)
            if ok == noErr { return true }
            guard ask, ok == OSStatus(errAEEventWouldRequireUserConsent),
                lock.withLock({ asked.insert(id).inserted })
            else { return false }
            return check(true) == noErr
        }
    }

    enum Failure: String, Error {
        case permission = "Allow Automation in System Settings, then press Return"
        case stale = "Tabs changed. Press Return to retry"
        case read = "Couldn’t read tabs. Press Return to retry"
    }

    static func list(_ id: String, ask: Bool) -> Result<[Row], Failure> {
        guard let family = kind(id), id.range(of: "^[A-Za-z0-9.-]+$", options: .regularExpression) != nil else {
            return .failure(.read)
        }
        guard allowed(id, ask: ask) else { return .failure(.permission) }
        let (script, showPrivate) = lock.withLock { (listScript, includePrivate) }
        let source = script.replacingOccurrences(of: "Application(argv[0])", with: "Application(\"\(id)\")")
        guard !source.isEmpty, let json = run(source, js: true, args: [id, family, String(showPrivate)]) else {
            return .failure(.read)
        }
        if json == "stale" { return .failure(.stale) }
        guard let rows = try? JSONDecoder().decode([Row].self, from: Data(json.utf8)) else { return .failure(.read) }
        return .success(rows)
    }

    static func select(_ id: String, row: Row) -> Bool {
        guard let family = kind(id), allowed(id, ask: false) else { return false }
        guard id.range(of: "^[A-Za-z0-9.-]+$", options: .regularExpression) != nil,
            let template = lock.withLock({ selectScripts[family] })
        else { return false }
        let script = template.replacingOccurrences(of: "APP", with: id)
        let args = [String(row.window), String(row.index), row.tabID ?? "", row.url, row.title, "snapshot"]
        return run(script, js: false, args: args) == "ok"
    }

    private static func run(_ script: String, js: Bool, args: [String]) -> String? {
        let lane = OSA.lane(script)
        return lane.q.sync { try? OSA.run(script, js: js, args: args, lane: lane) }
    }
}
