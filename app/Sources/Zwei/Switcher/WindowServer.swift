import AppKit
import ApplicationServices

enum SLS {
    private static let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static func sym<T>(_ name: String, _ t: T.Type) -> T? {
        guard let s = dlsym(h, name) ?? dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(s, to: t)
    }

    typealias Conn = @convention(c) () -> Int32
    typealias SpacesFor = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    typealias Managed = @convention(c) (Int32) -> Unmanaged<CFArray>?
    typealias SetFront = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> CGError
    typealias Post = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> CGError
    typealias PSN = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus

    private static let conn = sym("SLSMainConnectionID", Conn.self)?() ?? 0
    private static let spacesFor = sym("SLSCopySpacesForWindows", SpacesFor.self)
    private static let managed = sym("SLSCopyManagedDisplaySpaces", Managed.self)
    private static let setFront = sym("_SLPSSetFrontProcessWithOptions", SetFront.self)
    private static let post = sym("SLPSPostEventRecordTo", Post.self)
    private static let psn = sym("GetProcessForPID", PSN.self)

    static func elsewhere(_ ids: [CGWindowID]) -> Set<CGWindowID>? {
        guard let spacesFor, let managed, conn != 0,
            let displays = managed(conn)?.takeRetainedValue() as? [[String: Any]]
        else { return nil }
        let shown = Set(displays.compactMap { ($0["Current Space"] as? [String: Any])?["id64"] as? Int })
        guard !shown.isEmpty else { return nil }
        var out = Set<CGWindowID>()
        for id in ids {
            guard let r = spacesFor(conn, 0x7, [NSNumber(value: id)] as CFArray)?.takeRetainedValue() as? [Int],
                !r.isEmpty,
                shown.isDisjoint(with: r)
            else { continue }
            out.insert(id)
        }
        return out
    }

    static func front(_ pid: pid_t, _ wid: CGWindowID, all: Bool) -> Bool {
        guard let setFront, let post, let psn else { return false }
        var p = ProcessSerialNumber()
        guard psn(pid, &p) == noErr, setFront(&p, wid, all ? 0x100 : 0x200) == .success else { return false }
        var bytes = [UInt8](repeating: 0, count: 0xf8)
        bytes[0x04] = 0xf8
        bytes[0x3a] = 0x10
        var w = wid
        withUnsafeBytes(of: &w) { for i in 0..<4 { bytes[0x3c + i] = $0[i] } }
        for i in 0x20..<0x30 { bytes[i] = 0xff }
        bytes[0x08] = 0x01
        _ = post(&p, &bytes)
        bytes[0x08] = 0x02
        _ = post(&p, &bytes)
        return true
    }
}
