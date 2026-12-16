import AppKit
import ApplicationServices
import ImageIO

extension Host {
    static func installClipboard() {
        ClipboardExpiry.install()
        on("clip.get") { a in
            let pb = NSPasteboard.general
            let change = pb.changeCount
            let value: Any?
            switch a.str("kind") {
            case "files":
                value = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?
                    .map(\.path)
            case "url":
                value =
                    pb.string(forType: .URL)
                    ?? pb.string(forType: .string).flatMap { URL(string: $0)?.scheme != nil ? $0 : nil }
            case "html": value = pb.string(forType: .html)
            case "image": return ClipboardImage.read(a, change)
            default: value = pb.string(forType: .string)
            }
            return pb.changeCount == change ? value : nil
        }
        on("clip.set") { a in setClip(a) }
        on("clip.types") { _ in NSPasteboard.general.types?.map(\.rawValue) ?? [] }
        on("clip.count") { _ in NSPasteboard.general.changeCount }
        on("clip.protected") { a in Observers.checkClipboard(a, checking: true) }
        on("clip.read") { a in Observers.checkClipboard(a, checking: false) }
        on("clip.target") { a in
            PasteTarget.prepare(a)
            return nil
        }
        on("clip.secret") { a in
            PasteTarget.send(a)
            return nil
        }
        on("clip.clear_secret") { _ in ClipboardExpiry.clearSecret() }
        on("clip.paste") { a in
            let asynchronous = a["_reply"] != nil
            func finish(_ ok: Bool) -> Bool {
                if asynchronous { reply(a, ok) }
                return ok
            }
            if a["text"] != nil || a["files"] != nil || a["image"] != nil {
                guard setClip(a) else { return finish(false) }
            }
            let change = NSPasteboard.general.changeCount
            guard change == a.int("change", change), let app = NSWorkspace.shared.frontmostApplication,
                app != .current, AXIsProcessTrusted()
            else { return finish(false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                let ok = NSPasteboard.general.changeCount == change && postPaste(app)
                _ = finish(ok)
            }
            return true
        }
        on("passwords.otp") { a in
            guard let url = URL(string: a.str("url")), url.scheme?.lowercased() == "otpauth",
                ["hotp", "totp"].contains(url.host?.lowercased() ?? ""),
                let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Passwords")
            else {
                reply(a, false)
                return nil
            }
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init()) { opened, error in
                DispatchQueue.main.async { reply(a, opened != nil && error == nil) }
            }
            return nil
        }
    }

    static func resetPasteTarget() { PasteTarget.reset() }

    fileprivate static func postPaste(_ app: NSRunningApplication) -> Bool {
        let src = CGEventSource(stateID: .combinedSessionState)
        let key = CGKeyCode(Keys.code("v") ?? 9)
        guard AXIsProcessTrusted(), !app.isTerminated, NSWorkspace.shared.frontmostApplication == app,
            let down = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: true),
            let up = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: false)
        else { return false }
        for event in [down, up] {
            event.flags = .maskCommand
            event.postToPid(app.processIdentifier)
        }
        return true
    }

    static func setClip(_ a: [String: Any]) -> Bool {
        func item(_ value: String, _ type: NSPasteboard.PasteboardType) -> NSPasteboardItem? {
            let item = NSPasteboardItem()
            return item.setString(value, forType: type) ? item : nil
        }
        let items: [NSPasteboardItem]
        if let files = a["files"] as? [String] {
            guard !files.isEmpty, !files.contains("") else { return false }
            items = files.compactMap { item(url($0).absoluteString, .fileURL) }
            guard items.count == files.count else { return false }
        } else if let path = a["image"] as? String {
            guard !path.isEmpty, let data = NSImage(contentsOf: url(path))?.tiffRepresentation else { return false }
            let image = NSPasteboardItem()
            guard image.setData(data, forType: .tiff) else { return false }
            items = [image]
        } else {
            guard let value = a["text"] as? String, let text = item(value, .string) else { return false }
            items = [text]
        }
        let concealed = a.bool("concealed")
        let seconds = a.num("clear")
        let onQuit = concealed && (a["clear"] == nil || seconds != 0)
        guard seconds.isFinite, seconds >= 0 else { return false }
        let token = ClipboardExpiry.tag(items[0], seconds: seconds, concealed: concealed)
        guard token != nil || (!concealed && seconds == 0) else { return false }
        for item in items {
            if a.bool("transient") && !item.setString("", forType: .init("org.nspasteboard.TransientType")) {
                return false
            }
            if concealed && !item.setString("", forType: .init("org.nspasteboard.ConcealedType")) { return false }
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        let ok = pb.writeObjects(items)
        Observers.lastChange = pb.changeCount
        ClipboardExpiry.track(
            pb.changeCount, token: ok ? token : nil, seconds: seconds, concealed: concealed, onQuit: onQuit)
        return ok
    }
}

private enum ClipboardImage {
    private static let queue = DispatchQueue(label: "zwei.clip.image", qos: .userInitiated)
    private static var files: [(change: Int, url: URL, bytes: Int)] = []
    private static let dir: URL? = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("zwei-clip-" + UUID().uuidString)
        do {
            try FileManager.default.createDirectory(
                at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            return url
        } catch { return nil }
    }()
    private static let types: [NSPasteboard.PasteboardType] = [.png, .tiff] + NSImage.imageTypes.map { .init($0) }

    static func read(_ a: [String: Any], _ change: Int) -> String? {
        if let last = files.last, last.change == change, FileManager.default.fileExists(atPath: last.url.path) {
            if a["_reply"] != nil { Host.reply(a, last.url.path) }
            return last.url.path
        }
        func input() -> Data? {
            let pb = NSPasteboard.general
            guard pb.changeCount == change, let type = pb.availableType(from: types),
                let data = pb.data(forType: type), pb.changeCount == change, data.count <= 64 << 20
            else { return nil }
            return data
        }
        func finish(_ image: (URL, Int)?) -> String? {
            guard let (url, bytes) = image else { return nil }
            guard NSPasteboard.general.changeCount == change else {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            files.append((change, url, bytes))
            while files.count > 8 || files.reduce(0, { $0 + $1.bytes }) > 128 << 20 {
                try? FileManager.default.removeItem(at: files.removeFirst().url)
            }
            return url.path
        }
        guard a["_reply"] != nil else { return finish(input().flatMap(save)) }
        queue.async {
            let image = DispatchQueue.main.sync(execute: input).flatMap(save)
            DispatchQueue.main.async { Host.reply(a, finish(image)) }
        }
        return nil
    }

    private static func save(_ data: Data) -> (URL, Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
            w > 0, h > 0, w <= 24_000_000 / h, let dir
        else { return nil }
        let png: Data
        if CGImageSourceGetType(source) as String? == "public.png" {
            png = data
        } else {
            let bytes = NSMutableData()
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                let dest = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(dest, image, nil)
            guard CGImageDestinationFinalize(dest), bytes.length <= 64 << 20 else { return nil }
            png = bytes as Data
        }
        let file = dir.appendingPathComponent(UUID().uuidString + ".png")
        do {
            try png.write(to: file, options: .withoutOverwriting)
            return (file, png.count)
        } catch { return nil }
    }

    static func clear() {
        if !files.isEmpty, let dir { try? FileManager.default.removeItem(at: dir) }
        files = []
    }
}

private struct PasteTarget {
    let app: NSRunningApplication
    let window: AXUIElement
    let field: AXUIElement
    let change: Int
    private static var ticket = 0
    private static var current: PasteTarget?

    static func reset() {
        ticket &+= 1
        current = nil
    }

    static func prepare(_ a: [String: Any]) {
        reset()
        guard let app = NSWorkspace.shared.frontmostApplication, app != .current, AXIsProcessTrusted() else {
            return Host.reply(a, nil)
        }
        let id = ticket, change = NSPasteboard.general.changeCount
        AX.q.async {
            let field = AX.focused(app.processIdentifier)
            let window = field.flatMap { AX.element(AX.attr($0, kAXWindowAttribute)) }
            DispatchQueue.main.async {
                guard let field, let window, ticket == id, NSWorkspace.shared.frontmostApplication == app,
                    NSPasteboard.general.changeCount == change
                else { return Host.reply(a, nil) }
                current = PasteTarget(app: app, window: window, field: field, change: change)
                DispatchQueue.main.asyncAfter(deadline: .now() + 45) { if ticket == id { reset() } }
                Host.reply(a, id)
            }
        }
    }

    static func send(_ a: [String: Any]) {
        let id = a.int("target")
        guard ticket == id, let target = current else { return Host.reply(a, false) }
        current = nil
        AX.q.async {
            let field = AX.focused(target.app.processIdentifier)
            let window = field.flatMap { AX.element(AX.attr($0, kAXWindowAttribute)) }
            DispatchQueue.main.async {
                guard ticket == id, let field, let window, CFEqual(field, target.field), CFEqual(window, target.window),
                    NSWorkspace.shared.frontmostApplication == target.app, !target.app.isTerminated,
                    NSPasteboard.general.changeCount == target.change, AXIsProcessTrusted(),
                    a.bool("concealed"), a.bool("transient"), Host.setClip(a)
                else { return Host.reply(a, false) }
                let sent = Host.postPaste(target.app)
                if !sent { _ = ClipboardExpiry.clearSecret() }
                Host.reply(a, sent)
            }
        }
    }
}

private enum ClipboardExpiry {
    private static let type = NSPasteboard.PasteboardType("local.zwei.clip-expiry")
    private static var timer: Timer?
    private static var owner: (change: Int, token: String, concealed: Bool, onQuit: Bool)?
    private static var termination: NSObjectProtocol?

    static func install() {
        guard termination == nil else { return }
        termination = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { _ in
            if owner?.onQuit == true { expire() }
            ClipboardImage.clear()
        }
    }

    static func tag(_ item: NSPasteboardItem, seconds: Double, concealed: Bool) -> String? {
        guard seconds > 0 || concealed else { return nil }
        let token = UUID().uuidString
        return item.setString(token, forType: type) ? token : nil
    }

    static func track(_ change: Int, token: String?, seconds: Double, concealed: Bool, onQuit: Bool) {
        timer?.invalidate()
        timer = nil
        owner = token.map { (change, $0, concealed, onQuit) }
        guard let token, seconds > 0 else { return }
        let t = Timer(timeInterval: seconds, repeats: false) { _ in
            if owner?.token == token { expire() }
        }
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }

    static func clearSecret() -> Bool { owner?.concealed == true && expire() }

    @discardableResult
    private static func expire() -> Bool {
        let pb = NSPasteboard.general
        defer {
            timer?.invalidate()
            timer = nil
            owner = nil
        }
        guard let owner, owner.change == pb.changeCount,
            pb.pasteboardItems?.first?.string(forType: type) == owner.token,
            owner.change == pb.changeCount
        else { return false }
        pb.clearContents()
        Observers.lastChange = pb.changeCount
        return true
    }
}

extension Observers {
    private typealias Source = (name: String, id: String)
    private static var origin: (change: Int, app: Source)?
    private static var front: Source {
        let app = NSWorkspace.shared.frontmostApplication
        return (app?.localizedName ?? "", app?.bundleIdentifier ?? "")
    }

    private static func sourceName(_ id: String) -> String? {
        if let name = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName {
            return name
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let bundle = Bundle(url: url)
        return (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
    }

    static func observeClipboard(_ center: NotificationCenter) -> (Timer, NSObjectProtocol) {
        lastChange = NSPasteboard.general.changeCount
        let keys = ["clipboard.ignore_apps", "clipboard.max_length", "clipboard.concealed", "clipboard.files"]
        var previous = front
        let token = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { _ in
            let change = NSPasteboard.general.changeCount
            if change != lastChange && origin?.change != change { origin = (change, previous) }
            previous = front
        }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { _ in
            let pb = NSPasteboard.general
            let change = pb.changeCount
            guard change != lastChange else { return }
            lastChange = change
            guard !SecretPrompt.active else { return }
            if origin?.change != change { origin = (change, front) }
            let options = Core.dict("config.get", ["keys": keys])
            guard
                let payload = clipboardPayload(
                    pb, change: change, options: options,
                    front: origin?.app ?? front, sourceName: sourceName)
            else { return }
            Host.emit("clip.change", payload)
        }
        timer.tolerance = 0.08
        return (timer, token)
    }

    private static func verificationURL(_ text: String) -> Bool {
        text.drop(while: \.isWhitespace).prefix(10).lowercased() == "otpauth://"
    }

    static func checkClipboard(_ args: [String: Any], checking: Bool) -> Any? {
        let pb = NSPasteboard.general
        let change = pb.changeCount
        let types = Set(pb.types ?? [])
        let app = origin?.change == change ? origin?.app ?? front : front
        let ignored = args["ignore"] as? [String] ?? []
        let blocked: Any? = checking ? true : nil
        guard !SecretPrompt.active, source(pb, change, types, ignored, false, app, sourceName) != nil else {
            return blocked
        }
        let text = types.contains(.string) ? pb.string(forType: .string) : nil
        let url = types.contains(.URL) ? pb.string(forType: .URL) : nil
        guard pb.changeCount == change else { return blocked }
        let otp = [text, url].compactMap { $0 }.first(where: verificationURL)
        if checking { return otp != nil }
        if args.bool("otp") { return otp }
        return otp == nil ? text : nil
    }

    private static func source(
        _ pb: NSPasteboard, _ change: Int, _ types: Set<NSPasteboard.PasteboardType>,
        _ ignored: [String], _ allowConcealed: Bool, _ front: Source,
        _ sourceName: (String) -> String?
    ) -> Source? {
        guard !types.contains(.init("org.nspasteboard.TransientType")),
            !types.contains(.init("org.nspasteboard.AutoGeneratedType")),
            allowConcealed || !types.contains(.init("org.nspasteboard.ConcealedType")),
            pb.changeCount == change
        else { return nil }
        let blocked = Set(ignored.filter { !$0.isEmpty }.map { $0.lowercased() })
        let source = NSPasteboard.PasteboardType("org.nspasteboard.source")
        let hint = types.contains(source) ? pb.string(forType: source) : nil
        var app = front
        if let hint, !hint.isEmpty {
            guard !blocked.contains(hint.lowercased()) else { return nil }
            app = (hint.caseInsensitiveCompare(front.id) == .orderedSame ? front.name : sourceName(hint) ?? hint, hint)
        }
        guard !blocked.contains(app.name.lowercased()), !blocked.contains(app.id.lowercased()),
            pb.changeCount == change
        else { return nil }

        return app
    }

    static func clipboardPayload(
        _ pb: NSPasteboard, change: Int, options: [String: Any],
        front: (name: String, id: String), sourceName: (String) -> String?
    ) -> [String: Any]? {
        let types = Set(pb.types ?? [])
        guard let ignored = options["clipboard.ignore_apps"] as? [String],
            let maxLength = options["clipboard.max_length"] as? Int,
            let app = source(
                pb, change, types, ignored, options["clipboard.concealed"] as? Bool == true, front, sourceName)
        else { return nil }
        let allowsFiles = options["clipboard.files"] as? Bool == true
        let hasFiles = types.contains(.fileURL) || types.contains(.init("NSFilenamesPboardType"))
        guard allowsFiles || !hasFiles else { return nil }
        var payload: [String: Any] = ["kind": "text", "app": app.name, "app_id": app.id]
        if types.contains(.init("org.nspasteboard.ConcealedType")) { payload["concealed"] = true }
        var urls: [URL] = []
        if hasFiles || types.contains(.URL) {
            urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        }
        if urls.isEmpty, types.contains(.URL), pb.changeCount == change {
            if let url = pb.string(forType: .URL), verificationURL(url) { return nil }
            urls = (pb.pasteboardItems ?? []).compactMap { item in
                guard let value = item.string(forType: .URL), let url = URL(string: value), url.isFileURL else {
                    return nil
                }
                return url
            }
        }
        let text: String
        if let first = urls.first {
            guard allowsFiles else { return nil }
            let paths = urls.map(\.path)
            payload["kind"] = "file"
            payload["file"] = first.path
            payload["files"] = paths
            text = paths.joined(separator: "\n")
        } else {
            guard types.contains(.string), pb.changeCount == change,
                let value = pb.string(forType: .string)
            else { return nil }
            text = value
        }
        guard !text.isEmpty, text.utf8.count <= maxLength, !verificationURL(text), pb.changeCount == change else {
            return nil
        }
        payload["text"] = text
        return payload
    }
}
