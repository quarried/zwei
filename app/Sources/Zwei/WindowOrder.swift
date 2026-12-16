import CoreGraphics
import Foundation

enum WindowOrder {
    enum Step { case success, failed, raise, activate, wait }
    static let delays = [24, 56, 112, 240, 420]

    static func step(_ attempt: Int, active: Bool, raised: Bool, window: CGWindowID) -> Step {
        if active && raised { return .success }
        if attempt >= delays.count - 1 { return .failed }
        if attempt == 0 || attempt == 2 && active && window != 0 { return .raise }
        if attempt == 1 && !active { return .activate }
        return .wait
    }

    static func raised(_ pid: pid_t, _ id: CGWindowID, in list: [[String: Any]]) -> Bool {
        var above: [CGRect] = []
        for item in list {
            guard item[kCGWindowLayer as String] as? Int == 0,
                (item[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                let n = item[kCGWindowNumber as String] as? NSNumber,
                let owner = item[kCGWindowOwnerPID as String] as? NSNumber,
                let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty
            else { continue }
            if owner.int32Value == pid && (id == 0 || id == n.uint32Value) {
                return !above.contains { $0.intersects(frame) }
            }
            if frame.width >= 40 && frame.height >= 40 { above.append(frame) }
        }
        return id == 0
    }
}
