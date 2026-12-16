import AppKit
import CZwei

enum Core {
    private struct CallError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    @discardableResult
    static func call(_ method: String, _ args: [String: Any] = [:]) -> Any? {
        do { return try checked(method, args) } catch {
            if method != "ui.event" { Log.warn("\(method): \(error.localizedDescription)") }
            return nil
        }
    }

    @discardableResult
    static func checked(_ method: String, _ args: [String: Any] = [:]) throws -> Any? {
        let tt = CACurrentMediaTime()
        guard let json = args.isEmpty ? "null" : JSON.string(args) else {
            throw CallError("Zwei could not read this value.")
        }
        guard let p = zwei_call(method, json) else { throw CallError("Zwei’s engine is unavailable.") }
        defer { zwei_free(p) }
        let te = CACurrentMediaTime()
        let size = strlen(p)
        guard let reply = JSON.parse(p, count: size) as? [String: Any] else {
            throw CallError("Zwei’s engine returned an invalid response.")
        }
        if Trace.on {
            let d = (CACurrentMediaTime() - tt) * 1000
            if d > 1 {
                Trace.log(
                    String(
                        format: "call %@ %@ %.2f ms (ffi %.2f, %d bytes) thread=%@", method,
                        (args["key"] as? String) ?? "", d, (te - tt) * 1000, size, Thread.isMainThread ? "main" : "bg"))
            }
        }
        guard reply["ok"] as? Bool == true else {
            throw CallError(reply["error"] as? String ?? "Zwei could not complete the request.")
        }
        return reply["result"]
    }

    static func dict(_ method: String, _ args: [String: Any] = [:]) -> [String: Any] {
        call(method, args) as? [String: Any] ?? [:]
    }

    static let dataDir: String = {
        let env = ProcessInfo.processInfo.environment
        return env["ZWEI_DATA_DIR"].flatMap { $0.isEmpty ? nil : $0 }
            ?? env["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 + "/zwei" }
            ?? NSHomeDirectory() + "/.local/share/zwei"
    }()

    static var socketPath: String { dataDir + "/zwei.sock" }
    static var logPath: String { dataDir + "/zwei.log" }

    static func option(_ key: String) -> Any? {
        dict("config.get", ["key": key])["value"]
    }
}

enum Log {
    private static let fd = open(Core.logPath, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)

    static func warn(_ s: String) {
        let line = "\(Int(Date().timeIntervalSince1970)) warn  app: \(s)\n"
        #if DEBUG
            FileHandle.standardError.write(Data(line.utf8))
        #endif
        guard fd >= 0 else { return }
        _ = line.withCString { write(fd, $0, strlen($0)) }
    }
}

enum JSON {
    static func string(_ value: Any, sorted: Bool = false) -> String? {
        guard JSONSerialization.isValidJSONObject(value),
            let data = try? JSONSerialization.data(withJSONObject: value, options: sorted ? [.sortedKeys] : [])
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func parse(_ bytes: UnsafePointer<CChar>, count: Int) -> Any? {
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: bytes), count: count, deallocator: .none)
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    static func parse(_ text: String) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
    }
}

typealias HostOp = ([String: Any]) -> Any?

enum Host {
    private static var ops: [String: HostOp] = [:]
    private static var wakePending = false
    private static let wakeLock = NSLock()

    static func on(_ op: String, _ handler: @escaping HostOp) { ops[op] = handler }

    static func later(_ op: String, _ handler: @escaping ([String: Any]) -> Void) {
        ops[op] = { args in
            DispatchQueue.main.async { handler(args) }
            return nil
        }
    }

    static let callback: zwei_host_fn = { op, args in
        guard let op else { return nil }
        if strcmp(op, "wake") == 0 {
            wakeLock.lock()
            let schedule = !wakePending
            wakePending = true
            wakeLock.unlock()
            if schedule {
                DispatchQueue.main.async {
                    wakeLock.lock()
                    wakePending = false
                    wakeLock.unlock()
                    Trace.on
                        ? {
                            let t = CACurrentMediaTime()
                            zwei_pump()
                            let d = (CACurrentMediaTime() - t) * 1000
                            if d > 2 { Trace.log(String(format: "pump %.2f ms", d)) }
                        }() : zwei_pump()
                }
            }
            return nil
        }
        guard let handler = ops[String(cString: op)] else {
            Log.warn("no host op \(String(cString: op))")
            return nil
        }
        let parsed = args.flatMap { JSON.parse($0, count: strlen($0)) } as? [String: Any] ?? [:]
        let th = CACurrentMediaTime()
        let res = handler(parsed)
        if Trace.on {
            let d = (CACurrentMediaTime() - th) * 1000
            if d > 1 {
                Trace.log(String(format: "hostop %s %.2f ms thread=%@", op, d, Thread.isMainThread ? "main" : "bg"))
            }
        }
        guard let result = res else { return nil }
        let text: String?
        switch result {
        case let s as String: text = JSON.string([s]).map { String($0.dropFirst().dropLast()) }
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): text = n.boolValue ? "true" : "false"
        case let n as NSNumber: text = n.stringValue
        default: text = JSON.string(result)
        }
        return text.flatMap { strdup($0) }
    }
}
