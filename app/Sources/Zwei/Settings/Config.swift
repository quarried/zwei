import AppKit
import Combine
import SwiftUI

final class InitSource: ObservableObject {
    let code = CodeView()
    let scroll = NSScrollView()
    @Published private(set) var dirty = false
    @Published private(set) var errors: [String] = []
    @Published var failure: String?
    private(set) var path = ""
    private var saved: Data?
    private var savedText = ""
    private var savedTarget: URL?
    private var bom = Data()
    private var line = 0

    init() {
        let types = Config.paths.str("types")
        code.luaTypes = types.isEmpty ? nil : URL(fileURLWithPath: types, isDirectory: true)
        code.install(in: scroll)
        scroll.drawsBackground = false
        code.onSave = { [weak self] in self?.save() }
        NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: code, queue: .main) {
            [weak self] _ in
            guard let self else { return }
            let d = !self.code.string.utf16.elementsEqual(self.savedText.utf16)
            if d != self.dirty { self.setDirty(d) }
        }
    }

    private func setDirty(_ value: Bool) {
        dirty = value
        Settings.shared.markSourceEdited(value)
    }

    private var target: URL { URL(fileURLWithPath: path).resolvingSymlinksInPath() }

    func owns(_ file: String) -> Bool {
        file.isEmpty || file == path || URL(fileURLWithPath: file).resolvingSymlinksInPath() == target
    }

    func load(discarding: Bool = false) {
        guard !dirty || discarding else { return refreshErrors() }
        let name = Config.paths.str("init")
        if !dirty { path = name }
        do {
            guard !name.isEmpty else { throw CocoaError(.fileNoSuchFile) }
            let url = URL(fileURLWithPath: name).resolvingSymlinksInPath()
            let data = try read(url)
            let bytes = data ?? Data()
            let prefix = bytes.starts(with: [0xef, 0xbb, 0xbf]) ? Data([0xef, 0xbb, 0xbf]) : Data()
            guard let text = String(data: bytes.dropFirst(prefix.count), encoding: .utf8) else {
                throw CocoaError(.fileReadInapplicableStringEncoding)
            }
            path = name
            saved = data
            savedText = text
            savedTarget = url
            bom = prefix
            code.setSource(text)
            code.isEditable = true
            setDirty(false)
            failure = nil
        } catch {
            if !dirty {
                savedTarget = nil
                code.isEditable = false
            }
            failure = "Couldn’t read init.lua. \(error.localizedDescription)"
        }
        refreshErrors()
    }

    private func read(_ url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil { throw error }
            return nil
        }
    }

    func refresh() {
        load()
    }

    func revert() {
        load(discarding: true)
    }

    private func refreshErrors() {
        let name = (path as NSString).lastPathComponent
        let e = (Core.dict("status")["errors"] as? [String] ?? []).filter {
            $0.hasPrefix(name + ":") || (!path.isEmpty && ($0.contains(path) || $0.contains(target.path)))
        }
        if e != errors { errors = e }
    }

    func reveal(_ n: Int) {
        line = n
        DispatchQueue.main.async { [weak self] in
            guard let self, self.line > 0, self.scroll.window != nil else { return }
            self.code.reveal(line: self.line)
        }
    }

    func revealPending() { reveal(line) }

    func line(of error: String) -> Int? {
        for p in [path, target.path, (path as NSString).lastPathComponent] where !p.isEmpty {
            guard let r = error.range(of: p + ":") else { continue }
            let n = error[r.upperBound...].prefix { $0.isNumber }
            if let i = Int(n) { return i }
        }
        return nil
    }

    @discardableResult
    func save() -> Bool {
        guard dirty else { return true }
        let url = target
        do {
            guard url == savedTarget else {
                throw NSError(
                    domain: "zwei", code: 1,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "The init.lua link changed. Copy your edits, choose Revert, then paste them back."
                    ])
            }
            let text = code.string
            let data = bom + Data(text.utf8)
            var args: [String: Any] = ["target": url.path, "text": String(decoding: data, as: UTF8.self)]
            if let saved { args["expected"] = String(decoding: saved, as: UTF8.self) }
            try Core.checked("config.source", args)
            saved = data
            savedText = text
            setDirty(false)
            failure = nil
        } catch {
            failure = error.localizedDescription
            return false
        }
        refreshErrors()
        return errors.isEmpty
    }
}

struct InitCodeEditor: View {
    @ObservedObject var source: InitSource

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("init.lua", systemImage: "doc.text").font(.headline)
                    .help(source.path)
                Spacer()
                Button("Save and Reload") { source.save() }.disabled(!source.dirty)
            }
            .padding(.horizontal, UI.Space.m)
            .padding(.vertical, UI.Space.s)
            Divider()
            ForEach(Array(source.errors.enumerated()), id: \.offset) { _, e in
                bar(e, systemImage: "exclamationmark.triangle.fill", line: source.line(of: e))
            }
            if let f = source.failure { bar(f, systemImage: "xmark.octagon.fill", line: nil, dismiss: true) }
            EditorHost(source: source)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { source.revealPending() }
    }

    private func bar(_ text: String, systemImage: String, line: Int?, dismiss: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: UI.Space.s) {
            Image(systemName: systemImage).foregroundStyle(.orange)
            Text(text).font(.callout).textSelection(.enabled).lineLimit(3).frame(
                maxWidth: .infinity, alignment: .leading)
            if let line { Button("Line \(line)") { source.reveal(line) }.buttonStyle(.link).font(.callout) }
            if dismiss {
                Button("Revert") { source.revert() }.buttonStyle(.link).font(.callout).disabled(!source.dirty)
                Button {
                    source.failure = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless).accessibilityLabel("Dismiss")
            }
        }
        .padding(.horizontal, UI.Space.m).padding(.vertical, UI.Space.s)
        .background(Color.orange.opacity(0.12))
        .overlay(alignment: .bottom) { Divider() }
    }

    private struct EditorHost: NSViewRepresentable {
        let source: InitSource

        func makeNSView(context: Context) -> NSView {
            let box = NSView()
            source.scroll.removeFromSuperview()
            source.scroll.frame = box.bounds
            source.scroll.autoresizingMask = [.width, .height]
            box.addSubview(source.scroll)
            return box
        }

        func updateNSView(_ box: NSView, context: Context) {}
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

enum OpenIn {
    struct Target {
        let name: String
        let icon: String
        let ok: Bool
    }

    nonisolated(unsafe) static var cached: [Target]?

    static var targets: [Target] {
        if let cached { return cached }
        let code = """
            (function()
              local out = {}
              for _, it in ipairs(require("zwei.builtin.develop").menu(zwei.paths.config)) do
                if it[1] then out[#out + 1] = { name = it[1], icon = it.icon, enabled = not it.disabled } end
              end
              return zwei.json.encode(out) end)()
            """
        let raw = (Core.call("eval", ["code": code]) as? [Any])?.first as? String ?? "[]"
        let t = (JSON.parse(raw) as? [[String: Any]] ?? []).map { a in
            Target(name: a.str("name"), icon: a.str("icon"), ok: a.bool("enabled"))
        }
        Icons.prefetch(t.map(\.icon), size: 18)
        cached = t
        return t
    }

    static func open(_ name: String, _ dir: String) {
        let n = Lua.literal(name), d = Lua.literal(dir)
        Core.call("eval", ["code": "require('zwei.builtin.develop').open(\(n), \(d))"])
    }
}

enum Config {
    static var paths: [String: Any] { Core.dict("status").dict("paths") }

    static func openFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: paths.str("config")))
    }

    static func revealBackup() {
        let file = URL(fileURLWithPath: paths.str("init")).resolvingSymlinksInPath()
        let backup = file.deletingPathExtension().appendingPathExtension("lua.bak")
        guard FileManager.default.fileExists(atPath: backup.path) else {
            Toast.show("No backup yet. Zwei makes one before the first edit.", kind: "info")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([backup])
    }

    static func newPackage(in window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = "New Package"
        alert.informativeText = "Creates a package folder with an init.lua to start from."
        let field = NSTextField(string: "")
        field.placeholderString = "Name, e.g. weather"
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 22)
        alert.accessoryView = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        let done: (NSApplication.ModalResponse) -> Void = { r in
            let name = field.stringValue.trimmingCharacters(in: .whitespaces)
            guard r == .alertFirstButtonReturn, !name.isEmpty else { return }
            let res = Core.dict("pkg.new", ["name": name])
            guard let dir = res["path"] as? String else { return Toast.show("Couldn’t create \(name)", kind: "error") }
            Core.call(
                "eval", ["code": "zwei.edit(\(Lua.literal((dir as NSString).appendingPathComponent("init.lua"))))"])
            Core.call("reload")
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: done) } else { done(alert.runModal()) }
    }
}
