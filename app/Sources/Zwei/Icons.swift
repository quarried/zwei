import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import os

enum Icons {
    private final class Artwork {
        let image: NSImage?
        let cachedAt = CACurrentMediaTime()
        var fresh: Bool { CACurrentMediaTime() - cachedAt <= 5 }

        init(_ image: NSImage?) { self.image = image }
    }

    private static let cache: NSCache<NSString, Artwork> = {
        let c = NSCache<NSString, Artwork>()
        c.countLimit = 400
        c.totalCostLimit = 24 * 1024 * 1024
        return c
    }()

    private static func cacheKey(_ spec: String, _ size: CGFloat) -> NSString {
        "\(spec)@\(size)@\(scale)" as NSString
    }

    private static func iconSize(_ size: CGFloat) -> CGFloat { size.isFinite ? min(max(size, 1), 1024) : 16 }

    private static func store(_ image: NSImage?, for key: NSString) {
        let bytes = image.map { $0.size.width * $0.size.height * scale * scale * 4 } ?? 0
        guard bytes.isFinite, bytes >= 0, bytes <= CGFloat(cache.totalCostLimit) else { return }
        cache.setObject(Artwork(image), forKey: key, cost: Int(bytes))
    }

    static func image(_ spec: String, size: CGFloat) -> NSImage? {
        guard !spec.isEmpty else { return nil }
        let size = iconSize(size)
        let key = cacheKey(spec, size)
        if let hit = cache.object(forKey: key) {
            if hit.fresh || !slow(spec) { return hit.image }
            if Thread.isMainThread {
                load(spec, size, key)
                return hit.image
            }
        }
        let tt = CACurrentMediaTime()
        let made = make(spec, size: size)
        if Trace.on {
            let d = (CACurrentMediaTime() - tt) * 1000
            if d > 0.5 { Trace.log(String(format: "icon %@ %.2f ms", spec, d)) }
        }
        store(made, for: key)
        return made
    }

    static func purge() {
        lock.lock()
        let pending = Array(loading.values)
        pending.forEach { $0.operation.cancel() }
        loading.removeAll(keepingCapacity: true)
        cache.removeAllObjects()
        lock.unlock()
        tiles.removeAllObjects()
        tinted.removeAllObjects()
        for request in pending where !request.callbacks.isEmpty {
            load(request.spec, request.size, cacheKey(request.spec, request.size), callbacks: request.callbacks)
        }
    }

    private static let loader: OperationQueue = {
        let q = OperationQueue()
        q.name = "zwei.icons"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 4
        return q
    }()
    private static let lock = NSLock()
    private struct Request {
        let spec: String
        let size: CGFloat
        let ticket: Int
        let operation: BlockOperation
        var callbacks: [(NSImage?) -> Void]
    }
    private static var loading: [NSString: Request] = [:]
    private static var ticket = 0
    private static var changed: Set<String> = []
    static var onLoad: (() -> Void)?
    private static let backingScale = OSAllocatedUnfairLock(initialState: CGFloat(2))
    static var scale: CGFloat { backingScale.withLock { $0 } }
    private static var screens: NSObjectProtocol?

    static let didLoad = Notification.Name("zwei.icons.didLoad")

    fileprivate static func slow(_ spec: String) -> Bool {
        ["app:", "file:", "folder:", "bundle:", "type:", "image:", "/", "~/"].contains { spec.hasPrefix($0) }
    }

    static func cached(_ spec: String, size: CGFloat) -> NSImage? {
        guard slow(spec) else { return image(spec, size: size) }
        let size = iconSize(size)
        let key = cacheKey(spec, size)
        let hit = cache.object(forKey: key)
        if hit?.fresh != true { load(spec, size, key) }
        return hit?.image
    }

    static func artwork(_ spec: String, size: CGFloat, fallback: String) -> NSImage? {
        if let image = cached(spec, size: size) { return image }
        let name: String
        switch split(spec).0 {
        case "app", "bundle": name = "app"
        case "folder": name = "folder"
        case "file", "type": name = "doc"
        default: name = fallback
        }
        return image("symbol:" + name, size: size)
    }

    @discardableResult
    static func resolve(_ spec: String, size: CGFloat, fallback: String, set: @escaping (NSImage?) -> Void) -> Bool {
        let size = iconSize(size)
        let key = cacheKey(spec, size)
        let hit = cache.object(forKey: key)
        if !slow(spec) || hit?.fresh == true {
            set(artwork(spec, size: size, fallback: fallback))
            return true
        }
        let placeholder = image("symbol:" + fallback, size: size)
        set(hit?.image ?? placeholder)
        return load(spec, size, key, callbacks: [{ set($0 ?? placeholder) }])
    }

    static func prefetch(_ specs: [String], size: CGFloat) {
        let size = iconSize(size)
        for spec in specs where slow(spec) {
            let key = cacheKey(spec, size)
            if cache.object(forKey: key) == nil { load(spec, size, key) }
        }
    }

    static func cancelQueued() {
        lock.lock()
        for (key, request) in loading where request.callbacks.isEmpty {
            request.operation.cancel()
            loading.removeValue(forKey: key)
        }
        lock.unlock()
    }

    static func warm() {
        let current = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        backingScale.withLock { $0 = current }
        if screens == nil {
            screens = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { _ in
                let next = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
                guard next != scale else { return }
                backingScale.withLock { $0 = next }
                purge()
            }
        }
        loader.addOperation { _ = raster(NSWorkspace.shared.icon(for: .application), 26) }
    }

    @discardableResult
    private static func load(_ spec: String, _ size: CGFloat, _ key: NSString, callbacks: [(NSImage?) -> Void] = [])
        -> Bool
    {
        lock.lock()
        if loading[key] != nil {
            loading[key]?.callbacks += callbacks
            if !callbacks.isEmpty { loading[key]?.operation.queuePriority = .high }
            lock.unlock()
            return true
        }
        if !callbacks.isEmpty, let hit = cache.object(forKey: key), hit.fresh {
            lock.unlock()
            callbacks.forEach { $0(hit.image) }
            return true
        }
        if loading.count >= 64, !callbacks.isEmpty,
            let queued = loading.first(where: { $0.value.callbacks.isEmpty && !$0.value.operation.isExecuting })
        {
            queued.value.operation.cancel()
            loading.removeValue(forKey: queued.key)
        }
        guard loading.count < (callbacks.isEmpty ? 48 : 64) else {
            lock.unlock()
            return false
        }
        ticket += 1
        let id = ticket
        let operation = BlockOperation {
            let tt = CACurrentMediaTime()
            let img = make(spec, size: size)
            if Trace.on {
                Trace.log(
                    String(
                        format: "iconbg %@ %.2f ms%@", spec, (CACurrentMediaTime() - tt) * 1000,
                        img == nil ? " NIL" : ""))
            }
            lock.lock()
            guard let request = loading[key], request.ticket == id else {
                lock.unlock()
                return
            }
            store(img, for: key)
            loading.removeValue(forKey: key)
            let fire = changed.isEmpty
            changed.insert(spec)
            lock.unlock()
            if !request.callbacks.isEmpty {
                DispatchQueue.main.async { request.callbacks.forEach { $0(img) } }
            }
            guard fire else { return }
            DispatchQueue.main.async {
                lock.lock()
                let specs = changed
                changed.removeAll()
                lock.unlock()
                onLoad?()
                NotificationCenter.default.post(name: didLoad, object: nil, userInfo: ["specs": specs])
            }
        }
        if !callbacks.isEmpty { operation.queuePriority = .high }
        loading[key] = Request(spec: spec, size: size, ticket: id, operation: operation, callbacks: callbacks)
        loader.addOperation(operation)
        lock.unlock()
        return true
    }

    private static func raster(_ img: NSImage, _ size: CGFloat) -> NSImage {
        let px = Int((size * scale).rounded())
        guard px > 0,
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let ctx = NSGraphicsContext(bitmapImageRep: rep)
        else {
            img.size = NSSize(width: size, height: size)
            return img
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        ctx.cgContext.clear(CGRect(x: 0, y: 0, width: px, height: px))
        let factor = CGFloat(px) / max(1, img.size.width, img.size.height)
        let w = img.size.width * factor, h = img.size.height * factor
        let rect = NSRect(x: (CGFloat(px) - w) / 2, y: (CGFloat(px) - h) / 2, width: w, height: h)
        img.draw(in: rect, from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        rep.size = NSSize(width: size, height: size)
        let out = NSImage(size: NSSize(width: size, height: size))
        out.addRepresentation(rep)
        return out
    }

    private static let tiles: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 300
        return c
    }()

    static let palette: [NSColor] = [
        .systemBlue, .systemIndigo, .systemPurple, .systemPink, .systemRed, .systemOrange,
        .systemYellow, .systemGreen, .systemMint, .systemTeal, .systemCyan, .systemBrown, .systemGray,
    ]

    static func color(for name: String) -> NSColor {
        var h: UInt32 = 2166136261
        for b in name.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return palette[Int(h % UInt32(palette.count))]
    }

    static func tile(_ symbolName: String, size: CGFloat, color: NSColor? = nil) -> NSImage? {
        let size = iconSize(size)
        let key = "\(symbolName)@\(Int(size))|\(color?.description ?? "")" as NSString
        if let hit = tiles.object(forKey: key) { return hit }
        let config = NSImage.SymbolConfiguration(pointSize: size * 0.5, weight: .semibold)
            .applying(.init(paletteColors: [.white]))
        guard
            let glyph = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(
                config)
        else { return nil }
        let base = color ?? Self.color(for: symbolName)
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let r = rect.insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: r, xRadius: size * 0.24, yRadius: size * 0.24)
            let top = base.blended(withFraction: 0.18, of: .white) ?? base
            let bottom = base.blended(withFraction: 0.12, of: .black) ?? base
            NSGradient(starting: top, ending: bottom)?.draw(in: path, angle: -90)
            NSColor.white.withAlphaComponent(0.18).setStroke()
            path.lineWidth = 0.5
            path.stroke()
            let s = glyph.size
            glyph.draw(
                in: NSRect(
                    x: (rect.midX - s.width / 2).rounded(), y: (rect.midY - s.height / 2).rounded(), width: s.width,
                    height: s.height))
            return true
        }
        tiles.setObject(img, forKey: key)
        return img
    }

    private static func make(_ spec: String, size: CGFloat) -> NSImage? {
        let (kind, rest) = split(spec)
        switch kind {
        case "app", "file", "folder":
            return fileArtwork(rest, size: size, thumbnail: kind == "file", folder: kind == "folder")
        case "bundle":
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rest) else { return nil }
            return make("app:" + url.path, size: size)
        case "type":
            let type = UTType(rest) ?? UTType(filenameExtension: rest) ?? .data
            return raster(NSWorkspace.shared.icon(for: type), size)
        case "symbol":
            return symbol(rest, size)
        case "zwei":
            return Logo.image(size: size * 0.86)
        case "color":
            return swatch(NSColor(hex: rest) ?? .gray, size)
        case "emoji":
            return glyph(rest, size)
        case "image":
            return customImage(rest, size: size)
        default:
            if spec.hasPrefix("/") || spec.hasPrefix("~") {
                return customImage(spec, size: size)
            }
            return symbol(spec, size)
        }
    }

    private static func customImage(_ path: String, size: CGFloat) -> NSImage? {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard localFile(url) else { return nil }
        if let image = imageThumbnail(at: url, size: size) { return image }
        guard let image = NSImage(contentsOf: url), image.size.width * image.size.height <= 16_000_000 else {
            return nil
        }
        return raster(image, size)
    }

    static func downloaded(_ values: URLResourceValues, _ info: stat) -> Bool {
        info.st_flags & UInt32(SF_DATALESS) == 0 && values.ubiquitousItemDownloadingStatus != .notDownloaded
    }

    static func localFile(_ url: URL, directories: Bool = false) -> Bool {
        var info = stat()
        guard stat(url.path, &info) == 0,
            info.st_mode & S_IFMT == S_IFREG || directories && info.st_mode & S_IFMT == S_IFDIR,
            let values = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
        else { return false }
        return downloaded(values, info)
    }

    private static func fileArtwork(_ path: String, size: CGFloat, thumbnail: Bool, folder: Bool) -> NSImage? {
        let original = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        let keys: Set<URLResourceKey> = [
            .isAliasFileKey, .isDirectoryKey, .contentTypeKey, .ubiquitousItemDownloadingStatusKey,
        ]
        guard let metadata = try? original.resourceValues(forKeys: keys) else {
            return folder
                ? raster(NSWorkspace.shared.icon(for: .folder), size) : symbol("questionmark.app.dashed", size)
        }
        var info = stat()
        guard stat(original.path, &info) == 0, downloaded(metadata, info),
            info.st_mode & S_IFMT == S_IFREG || info.st_mode & S_IFMT == S_IFDIR
        else {
            return raster(NSWorkspace.shared.icon(for: metadata.contentType ?? .data), size)
        }
        if thumbnail && metadata.isDirectory != true {
            let resolved =
                metadata.isAliasFile == true
                ? (try? URL(resolvingAliasFileAt: original, options: [.withoutUI, .withoutMounting])) ?? original
                : original.resolvingSymlinksInPath()
            let type =
                resolved == original
                ? metadata.contentType : (try? resolved.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            if type?.conforms(to: .image) == true, resolved == original || localFile(resolved),
                let image = imageThumbnail(at: resolved, size: size)
            {
                return image
            }
            if metadata.isAliasFile == true,
                (try? resolved.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            {
                return raster(NSWorkspace.shared.icon(forFile: resolved.path), size)
            }
        }
        return raster(NSWorkspace.shared.icon(forFile: original.path), size)
    }

    private static func imageThumbnail(at url: URL, size: CGFloat) -> NSImage? {
        let scale = Self.scale
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(1, Int((size * scale).rounded())),
                ] as CFDictionary)
        else { return nil }
        return NSImage(
            cgImage: image, size: NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
    }

    private static func split(_ spec: String) -> (String, String) {
        guard let i = spec.firstIndex(of: ":") else { return ("", spec) }
        return (String(spec[..<i]), String(spec[spec.index(after: i)...]))
    }

    private final class Tinted {
        let source: NSImage, image: NSImage
        init(_ source: NSImage, _ image: NSImage) {
            self.source = source
            self.image = image
        }
    }

    private static let tinted: NSCache<NSString, Tinted> = {
        let c = NSCache<NSString, Tinted>()
        c.countLimit = 300
        return c
    }()

    static func tint(_ img: NSImage, _ color: NSColor) -> NSImage {
        let c = color.usingColorSpace(.sRGB) ?? color
        let key =
            "\(ObjectIdentifier(img).hashValue)|\(c.redComponent),\(c.greenComponent),\(c.blueComponent),\(c.alphaComponent)"
            as NSString
        if let hit = tinted.object(forKey: key), hit.source === img { return hit.image }
        let out = NSImage(size: img.size, flipped: false) { rect in
            img.draw(in: rect)
            c.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.setObject(Tinted(img, out), forKey: key)
        return out
    }

    static func draw(_ img: NSImage, in r: NSRect, tint color: NSColor?, alpha: CGFloat) {
        guard img.size.width > 0, img.size.height > 0, r.width > 0, r.height > 0 else { return }
        let fit = min(r.width / img.size.width, r.height / img.size.height)
        let scale = img.isTemplate ? min(fit, 1) : fit
        let size = NSSize(width: img.size.width * scale, height: img.size.height * scale)
        let target = NSRect(
            x: (r.midX - size.width / 2).rounded(), y: (r.midY - size.height / 2).rounded(), width: size.width,
            height: size.height)
        let source = color.map { tint(img, $0) } ?? img
        source.draw(in: target, from: .zero, operation: .sourceOver, fraction: alpha, respectFlipped: true, hints: nil)
    }

    static func symbol(_ name: String, _ size: CGFloat) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: size * 0.62, weight: .medium)
        guard
            let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(config)
        else { return nil }
        img.isTemplate = true
        return img
    }

    private static func glyph(_ text: String, _ size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size * 0.78)]
            let s = NSAttributedString(string: text, attributes: attrs)
            let b = s.size()
            s.draw(at: NSPoint(x: rect.midX - b.width / 2, y: rect.midY - b.height / 2))
            return true
        }
    }

    private static func swatch(_ color: NSColor, _ size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let r = rect.insetBy(dx: size * 0.14, dy: size * 0.14)
            color.setFill()
            NSBezierPath(roundedRect: r, xRadius: size * 0.2, yRadius: size * 0.2).fill()
            return true
        }
    }
}

struct ArtworkIcon: View {
    let spec: String
    let size: CGFloat
    var fallback = "command"
    @State private var loaded: (spec: String, size: CGFloat, image: NSImage)?

    private var image: some View {
        let artwork =
            loaded?.spec == spec && loaded?.size == size
            ? loaded?.image : Icons.artwork(spec, size: size, fallback: fallback)
        return Group {
            if let artwork {
                Image(nsImage: artwork).resizable().renderingMode(artwork.isTemplate ? .template : .original)
                    .scaledToFit().padding(artwork.isTemplate ? size * 0.14 : 0)
            }
        }
        .frame(width: size, height: size)
    }

    var body: some View {
        if Icons.slow(spec) {
            image.onReceive(NotificationCenter.default.publisher(for: Icons.didLoad)) { event in
                guard (event.userInfo?["specs"] as? Set<String>)?.contains(spec) != false else { return }
                let next = Icons.cached(spec, size: size)
                if let next, next !== loaded?.image {
                    loaded = (spec, size, next)
                } else if next == nil, loaded != nil {
                    loaded = nil
                }
            }
        } else {
            image
        }
    }
}
