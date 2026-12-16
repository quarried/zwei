import AppKit
import CoreImage
import ScreenCaptureKit

enum Thumbs {
    private enum Key: Hashable {
        case window(CGWindowID)
        case tab(String)
    }

    private final class Image {
        let image: NSImage
        let cost: Int
        let session: Int
        let memo: String
        var aliases = 0

        init(_ cg: CGImage, session: Int, memo: String) {
            image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            image.cacheMode = .never
            cost = cg.bytesPerRow * cg.height
            self.session = session
            self.memo = memo
        }
    }

    private static let limit = 48
    private static let byteLimit = 16 * 1024 * 1024
    private static var images: [Key: Image] = [:]
    private static var recency: [Key] = []
    private static var bytes = 0
    private static var windows: [CGWindowID: SCWindow] = [:]
    private static var windowSession = -1
    private static var style: PreviewStyle?
    private static var width: CGFloat = 0
    private static var pending: (() -> Void)?
    private static var generation = 0
    private static var batch = 0
    private static var busy = false
    private static var idle = 0
    private static let blurWork = DispatchQueue(label: "zwei.switcher.thumbnails", qos: .userInitiated)
    private static let context = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])

    static func clear() {
        end()
        purge()
        style = nil
    }

    private static func purge() {
        images.removeAll()
        recency.removeAll()
        bytes = 0
        windows.removeAll()
        windowSession = -1
    }

    static func end() {
        generation += 1
        pending = nil
        idle += 1
        let token = idle
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            guard idle == token else { return }
            purge()
        }
    }

    static func tabKey(_ pid: pid_t, _ wid: CGWindowID, _ index: Int, _ title: String) -> String {
        "\(pid)\t\(wid)\t\(index)\t\(title)"
    }

    static func browserKey(_ pid: pid_t, _ row: Tabs.Row) -> String { "\(pid)\t\(row.key)" }

    static func get(_ id: CGWindowID, memo: String, tab: Bool, style: PreviewStyle) -> NSImage? {
        guard self.style == style else { return nil }
        if id != 0, let hit = images[.window(id)], !tab || hit.memo == memo {
            touch(.window(id))
            return hit.image
        }
        guard !memo.isEmpty, let hit = images[.tab(memo)] else { return nil }
        touch(.tab(memo))
        return hit.image
    }

    private static func touch(_ key: Key) {
        if recency.last == key { return }
        recency.removeAll { $0 == key }
        recency.append(key)
    }

    private static func remove(_ key: Key) {
        guard let previous = images.removeValue(forKey: key) else { return }
        previous.aliases -= 1
        if previous.aliases == 0 { bytes -= previous.cost }
        recency.removeAll { $0 == key }
    }

    private static func store(_ image: Image, for key: Key) {
        remove(key)
        images[key] = image
        if image.aliases == 0 { bytes += image.cost }
        image.aliases += 1
        touch(key)
        while (images.count > limit || bytes > byteLimit), let oldest = recency.first {
            remove(oldest)
        }
    }

    static func visibleIDs(_ ids: some Sequence<CGWindowID>, selected: CGWindowID) -> [CGWindowID] {
        var seen = Set<CGWindowID>()
        var result: [CGWindowID] = []
        if selected != 0 {
            seen.insert(selected)
            result.append(selected)
        }
        for id in ids where id != 0 && seen.insert(id).inserted {
            result.append(id)
            if result.count >= 24 { break }
        }
        return result
    }

    static func capture(
        _ ids: [CGWindowID], memos: [CGWindowID: String], width: CGFloat, style: PreviewStyle,
        arrived: @escaping (Set<CGWindowID>) -> Void
    ) {
        guard style.needsScreenRecording else {
            clear()
            return
        }
        if self.style != style || self.width != width {
            clear()
            self.style = style
            self.width = width
        }
        guard !ids.isEmpty else {
            pending = nil
            return
        }
        if busy {
            pending = { capture(ids, memos: memos, width: width, style: style, arrived: arrived) }
            return
        }
        let session = generation
        let missing = ids.filter { id in
            guard let prior = images[.window(id)] else { return true }
            return prior.session != session || prior.memo != (memos[id] ?? "")
        }
        guard !missing.isEmpty else { return }
        busy = true
        idle += 1
        batch += 1
        let run = batch
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { finish(run) }
        if windowSession == session && missing.allSatisfy({ windows[$0] != nil }) {
            shoot(missing.compactMap { windows[$0] }, memos, session, run, arrived)
            return
        }
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: false) { content, _ in
            DispatchQueue.main.async {
                guard busy, run == batch, session == generation, let content else {
                    finish(run)
                    return
                }
                let owners = content.windows.filter { $0.owningApplication != nil }
                windows = Dictionary(owners.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
                for key in recency {
                    if case .window(let id) = key, windows[id] == nil { remove(key) }
                }
                windowSession = session
                shoot(missing.compactMap { windows[$0] }, memos, session, run, arrived)
            }
        }
    }

    private static func shoot(
        _ wins: [SCWindow], _ memos: [CGWindowID: String], _ session: Int, _ run: Int,
        _ arrived: @escaping (Set<CGWindowID>) -> Void
    ) {
        let (width, style) = (self.width, self.style)
        var ready = Set<CGWindowID>()
        var held = true
        func flush() {
            guard busy, run == batch, session == generation, !ready.isEmpty else { return }
            let ids = ready
            ready.removeAll()
            arrived(ids)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            held = false
            flush()
        }
        let group = DispatchGroup()
        for w in wins.prefix(3) where w.frame.width > 1 && w.frame.height > 1 {
            group.enter()
            let c = SCStreamConfiguration()
            let scale = min(1, width / max(w.frame.width, w.frame.height))
            c.width = max(16, Int(w.frame.width * scale))
            c.height = max(16, Int(w.frame.height * scale))
            c.showsCursor = false
            c.ignoreShadowsSingleWindow = true
            c.preservesAspectRatio = true
            let id = w.windowID
            SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: c
            ) { img, _ in
                func deliver(_ cg: CGImage?) {
                    DispatchQueue.main.async {
                        defer { group.leave() }
                        guard busy, run == batch, session == generation, let cg else { return }
                        let memo = memos[id] ?? ""
                        let image = Image(cg, session: session, memo: memo)
                        if !memo.isEmpty { store(image, for: .tab(memo)) }
                        store(image, for: .window(id))
                        ready.insert(id)
                        if !held { flush() }
                    }
                }
                if style == .blurred, let img { blurWork.async { deliver(blur(img)) } } else { deliver(img) }
            }
        }
        group.notify(queue: .main) {
            flush()
            if busy, run == batch, session == generation, pending == nil, wins.count > 3 {
                shoot(Array(wins.dropFirst(3)), memos, session, run, arrived)
            } else {
                finish(run)
            }
        }
    }

    private static func blur(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let scale = min(1, 24 / max(input.extent.width, input.extent.height))
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blurred = small.clampedToExtent().applyingGaussianBlur(sigma: 6)
        return context.createCGImage(blurred, from: small.extent.integral)
    }

    private static func finish(_ run: Int) {
        guard busy, run == batch else { return }
        busy = false
        let next = pending
        pending = nil
        next?()
    }
}
