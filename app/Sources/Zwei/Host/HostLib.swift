import AppKit
import Carbon
import OSAKit
import Security

extension Host {
    static func installLib() {
        Keychain.install()
    }

    static func libPerm(_ name: String) -> String {
        switch name {
        case "calendar", "reminders", "contacts": return PIM.status(name)
        default: return "unknown"
        }
    }

    static func libAsk(_ name: String) -> Bool {
        switch name {
        case "calendar", "reminders", "contacts": return PIM.ask(name)
        default: return false
        }
    }
}

struct Fail: LocalizedError {
    let msg: String
    init(_ m: String) { msg = m }
    var errorDescription: String? { msg }
}

enum OSA {
    final class Lane {
        let q: DispatchQueue
        var langs: [String: OSALanguageInstance] = [:]
        var scripts: [String: OSAScript] = [:]
        init(_ name: String) { q = DispatchQueue(label: "zwei.osa." + name, qos: .userInitiated) }
    }

    private static var lanes: [String: Lane] = [:]
    private static let lock = NSLock()
    private static let target = try! NSRegularExpression(
        pattern: #"application\s+(?:id\s+)?"([^"]+)"|Application\(\s*["']([^"']+)"#)

    static func lane(_ src: String) -> Lane {
        let ns = src as NSString
        var key = "any"
        if let m = target.firstMatch(in: src, range: NSRange(location: 0, length: min(ns.length, 4000))) {
            for i in 1...2 where m.range(at: i).location != NSNotFound {
                key = ns.substring(with: m.range(at: i)).lowercased()
            }
        }
        lock.lock()
        defer { lock.unlock() }
        if let l = lanes[key] { return l }
        if lanes.count >= 24 || key.utf8.count > 256 {
            key = "any"
            if let l = lanes[key] { return l }
        }
        let l = Lane(key)
        lanes[key] = l
        return l
    }

    static func text(_ d: NSAppleEventDescriptor?) -> String {
        guard let d else { return "" }
        switch d.descriptorType {
        case typeAEList: return (0..<d.numberOfItems).map { text(d.atIndex($0 + 1)) }.joined(separator: ", ")
        case typeTrue, typeFalse, typeBoolean: return d.booleanValue ? "true" : "false"
        case typeNull: return ""
        case typeType where d.typeCodeValue == 0x6D736E67: return ""
        default: return d.stringValue ?? ""
        }
    }

    static func run(_ src: String, js: Bool, args: [String], lane l: Lane) throws -> String {
        let lang = js ? "JavaScript" : "AppleScript"
        let li: OSALanguageInstance
        if let instance = l.langs[lang] {
            li = instance
        } else {
            guard let language = OSALanguage(forName: lang) else { throw Fail("Could not load " + lang) }
            li = OSALanguageInstance(language: language)
            l.langs[lang] = li
        }
        var err: NSDictionary?
        let reusable = !js || src.contains("function run")
        let key = (js ? "j" : "a") + src
        let s: OSAScript
        if reusable, let c = l.scripts[key] {
            s = c
        } else {
            s = OSAScript(source: src, from: nil, languageInstance: li, using: [])
            guard s.compileAndReturnError(&err) else { throw Fail(message(err)) }
            if reusable, src.utf8.count <= 32_768 {
                if l.scripts.count >= 32, let old = l.scripts.keys.first { l.scripts[old] = nil }
                l.scripts[key] = s
            }
        }
        let list = NSAppleEventDescriptor.list()
        for (i, a) in args.enumerated() { list.insert(NSAppleEventDescriptor(string: a), at: i + 1) }
        let ev = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        ev.setParam(list, forKeyword: keyDirectObject)
        let r = reusable ? s.executeAppleEvent(ev, error: &err) : s.executeAndReturnError(&err)
        if r == nil, let err { throw Fail(message(err)) }
        return text(r)
    }

    static func message(_ e: NSDictionary?) -> String {
        let m = e?[OSAScriptErrorMessageKey] as? String ?? e?["NSAppleScriptErrorMessage"] as? String ?? "script failed"
        let n = (e?[OSAScriptErrorNumberKey] as? NSNumber)?.intValue
        return n.map { "\(m) (\($0))" } ?? m
    }
}

enum Keychain {
    static func query(_ a: [String: Any]) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: a.str("service"),
            kSecAttrAccount as String: a.str("account"),
        ]
    }

    private static let lane = DispatchQueue(label: "zwei.keychain", qos: .userInitiated)

    static func install() {
        Host.on("kc.get") { a in Host.off(a, lane) { get(a) } }
        Host.on("kc.set") { a in Host.off(a, lane) { set(a) } }
    }

    private static func get(_ a: [String: Any]) -> Any? {
        var q = query(a)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    private static func set(_ a: [String: Any]) -> Any? {
        let q = query(a), data = Data(a.str("value").utf8)
        var st = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if st == errSecItemNotFound {
            var add = q
            add[kSecValueData as String] = data
            if let l = a["label"] as? String { add[kSecAttrLabel as String] = l }
            st = SecItemAdd(add as CFDictionary, nil)
        }
        return st == errSecSuccess
    }
}
