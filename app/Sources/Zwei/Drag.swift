import AppKit

enum Drag {
    static func writers(_ spec: [String: Any]) -> [NSPasteboardWriting] {
        if let files = spec["files"] as? [String], !files.isEmpty {
            return files.filter { !$0.isEmpty }.map(fileWriter)
        }
        for key in ["file", "image"] {
            let path = spec.str(key)
            if !path.isEmpty { return [fileWriter(path)] }
        }
        let url = spec.str("url")
        if !url.isEmpty, let u = URL(string: url), u.scheme != nil { return [u.absoluteURL as NSURL] }
        let text = spec.str("text")
        return text.isEmpty ? [] : [text as NSString]
    }

    private static func fileWriter(_ path: String) -> NSURL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).absoluteURL as NSURL
    }

    static func payload(_ pb: NSPasteboard) -> [String: Any] {
        var out: [String: Any] = [:]
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
            !urls.isEmpty
        {
            out["files"] = urls.map(\.path)
        } else if let urls = pb.readObjects(forClasses: [NSURL.self]) as? [URL], let u = urls.first {
            out["url"] = u.absoluteString
        }
        if let s = pb.string(forType: .string), out["files"] == nil { out["text"] = s }
        return out
    }

    nonisolated(unsafe) static var active = false

    static let threshold: CGFloat = 4

    final class Source: NSObject, NSDraggingSource {
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
            -> NSDragOperation
        {
            context == .outsideApplication ? [.copy, .link, .generic] : [.copy, .generic]
        }

        func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) { Drag.began() }
        func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) { Drag.moved(screenPoint) }
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            Drag.ended(operation)
        }
    }

    final class Handle: NSObject {
        private let source = Source()
        weak var view: NSView?
        let file: (NSPoint) -> String?
        private var down: (point: NSPoint, path: String)?
        private var monitor: Any?

        init(_ view: NSView, file: @escaping (NSPoint) -> String?) {
            self.view = view
            self.file = file
            super.init()
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) {
                [weak self] e in
                guard let self else { return e }
                return self.track(e)
            }
        }

        deinit { monitor.map(NSEvent.removeMonitor) }

        private func track(_ e: NSEvent) -> NSEvent? {
            if e.type == .leftMouseUp {
                down = nil
                return e
            }
            guard let view, !view.isHiddenOrHasHiddenAncestor, let window = view.window, e.window === window else {
                down = nil
                return e
            }
            let p = view.convert(e.locationInWindow, from: nil)
            switch e.type {
            case .leftMouseDown:
                down = view.bounds.contains(p) ? file(p).map { (p, $0) } : nil
            case .leftMouseDragged:
                guard let start = down, hypot(p.x - start.point.x, p.y - start.point.y) >= Drag.threshold else {
                    return e
                }
                down = nil
                guard file(start.point) == start.path else { return e }
                view.beginDraggingSession(
                    with: [Drag.item(Drag.fileWriter(start.path), at: start.point)], event: e, source: source)
                return nil
            default:
                down = nil
            }
            return e
        }
    }

    static func icon(_ item: Any) -> NSImage? {
        if let url = item as? NSURL, url.isFileURL, let path = url.path {
            return Icons.artwork("file:" + path, size: 48, fallback: "doc")
        }
        return NSImage(systemSymbolName: item is NSURL ? "link" : "text.alignleft", accessibilityDescription: nil)
    }

    static func frame(at p: NSPoint) -> NSRect { NSRect(x: p.x - 24, y: p.y - 24, width: 48, height: 48) }

    static func item(_ writer: NSPasteboardWriting, at p: NSPoint) -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: writer)
        item.setDraggingFrame(frame(at: p), contents: icon(writer))
        return item
    }

    static func began() {
        active = true
    }

    static func moved(_ p: NSPoint) {
        let panel = Launcher.shared.panel
        guard active, panel.isVisible else { return }
        let away = !panel.frame.contains(p)
        if away != panel.ignoresMouseEvents {
            panel.ignoresMouseEvents = away
            panel.animator().alphaValue = away ? 0 : 1
        }
    }

    static func ended(_ op: NSDragOperation) {
        active = false
        let launcher = Launcher.shared
        let panel = launcher.panel
        panel.ignoresMouseEvents = false
        panel.alphaValue = 1
        guard launcher.visible else { return }
        if op != [] {
            launcher.hide()
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    static func accept(_ info: NSDraggingInfo) -> Bool {
        guard !(info.draggingSource is Source) else { return false }
        let p = payload(info.draggingPasteboard)
        guard !p.isEmpty else { return false }
        DispatchQueue.main.async {
            Core.call("drop", p)
            if Launcher.shared.visible { Launcher.shared.syncView() }
        }
        return true
    }
}
