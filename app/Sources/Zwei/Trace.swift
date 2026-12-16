import AppKit

enum Trace {
    static let on = ProcessInfo.processInfo.environment["ZWEI_TRACE"] != nil
    static let start: Double = {
        var kp = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&mib, 4, &kp, &size, nil, 0)
        let tv = kp.kp_proc.p_starttime
        return Double(tv.tv_sec) + Double(tv.tv_usec) / 1e6
    }()
    static func now() -> Double { Date().timeIntervalSince1970 }
    static func ms() -> Double { (now() - start) * 1000 }
    static func log(_ s: String) {
        guard on else { return }
        FileHandle.standardError.write(Data(String(format: "[%8.1f] %@\n", ms(), s).utf8))
    }
    @discardableResult
    static func span<T>(_ label: String, _ f: () -> T) -> T {
        guard on else { return f() }
        let t = CACurrentMediaTime()
        let r = f()
        log(String(format: "%@ %.2f ms", label, (CACurrentMediaTime() - t) * 1000))
        return r
    }
    static var iter = 0.0
    static var keyAt = 0.0, draws = 0, drawMs = 0.0
    static func key(_ t: Double) {
        if on, keyAt == 0 {
            keyAt = t
            draws = 0
            drawMs = 0
        }
    }
    static func observe() {
        guard on else { return }
        let obs = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.allActivities.rawValue, true, 0) { _, act in
            if act == .afterWaiting { iter = CACurrentMediaTime() }
            if act == .beforeWaiting, iter > 0 {
                let d = (CACurrentMediaTime() - iter) * 1000
                if d > 8 { log(String(format: "STALL main busy %.1f ms", d)) }
                iter = 0
            }
            if act == .beforeWaiting, keyAt > 0 {
                log(
                    String(
                        format: "KEY→idle %.2f ms draws %d %.2f ms", (CACurrentMediaTime() - keyAt) * 1000, draws,
                        drawMs))
                keyAt = 0
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), obs, .commonModes)
    }
}
