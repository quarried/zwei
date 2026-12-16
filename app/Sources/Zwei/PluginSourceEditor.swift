import AppKit

final class PluginSourceEditor: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate,
    NSTextViewDelegate
{
    private static var editors: [URL: PluginSourceEditor] = [:]
    static var keyEditor: PluginSourceEditor? { editors.values.first { $0.window.isKeyWindow } }

    private struct SourceError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
        init(_ message: String) { self.message = message }
    }

    private final class Module {
        let url: URL
        let code = CodeView()
        let undo = UndoManager()
        let scroll = NSScrollView()
        var saved: Data
        let bom: Data
        var dirty = false

        init(_ url: URL, data: Data, types: URL?, editable: Bool) throws {
            self.url = url
            saved = data
            bom = data.starts(with: [0xef, 0xbb, 0xbf]) ? Data([0xef, 0xbb, 0xbf]) : Data()
            guard let source = String(data: data.dropFirst(bom.count), encoding: .utf8) else {
                throw SourceError("Convert this Lua module to UTF-8 in an external editor.")
            }
            code.luaTypes = types
            code.isEditable = editable
            code.setSource(source)
            code.setSelectedRange(NSRange(location: 0, length: 0))
            code.install(in: scroll)
        }

        var data: Data { bom + Data(code.string.utf8) }
        var matchesSaved: Bool { code.string.utf8.elementsEqual(saved.dropFirst(bom.count)) }
    }

    private let root: URL
    private let types: URL?
    private let readOnly: Bool
    private let window: NSWindow
    private let table = NSTableView()
    private let content = NSView()
    private let saveButton = NSButton(title: "Save and Reload", target: nil, action: nil)
    private let filter = NSSearchField()
    private var paths: [URL] = []
    private var files: [URL] = []
    private var scan: BlockOperation?
    private var recent: [URL] = []
    private var modules: [URL: Module] = [:]
    private var current: Module?
    private var selecting = false

    var canSave: Bool { current?.dirty == true }

    static func open(path: String, root: String) {
        do {
            guard path.hasPrefix("/"), root.hasPrefix("/") else {
                throw SourceError("Choose an absolute Lua file path and package folder.")
            }
            let folder = URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL
            let url = URL(fileURLWithPath: path).standardizedFileURL
            let resolved = folder.resolvingSymlinksInPath().standardizedFileURL
            guard try resolved.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                throw SourceError("Choose an existing package folder.")
            }
            var file = url
            if url.pathComponents.starts(with: folder.pathComponents) {
                let suffix = url.pathComponents.dropFirst(folder.pathComponents.count)
                file = suffix.reduce(resolved) { $0.appendingPathComponent($1) }
            }

            let paths = Core.dict("status").dict("paths")
            let editor = editors[resolved] ?? PluginSourceEditor(root: resolved, paths: paths)
            try editor.load(URL(fileURLWithPath: file.path, isDirectory: false))
            editors[resolved] = editor
            editor.refreshPaths()
            Windows.present(editor.window)
            editor.window.makeFirstResponder(editor.current?.code)
        } catch {
            alert("Couldn’t open Lua source", error.localizedDescription).runModal()
        }
    }

    private init(root: URL, paths: [String: Any]) {
        self.root = root
        let typesPath = paths.str("types")
        types = typesPath.isEmpty ? nil : URL(fileURLWithPath: typesPath, isDirectory: true)
        let source = URL(fileURLWithPath: paths.str("data"), isDirectory: true)
            .appendingPathComponent("source", isDirectory: true).resolvingSymlinksInPath()
        readOnly = !paths.str("data").isEmpty && root.pathComponents.starts(with: source.pathComponents)
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 630),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 590, height: 360)
        window.toolbarStyle = .unified

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("module"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .sourceList
        table.rowHeight = 26
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Lua Modules")
        let sidebar = NSScrollView()
        sidebar.documentView = table
        sidebar.hasVerticalScroller = true
        sidebar.drawsBackground = false

        filter.placeholderString = "Find Module"
        filter.setAccessibilityLabel("Find Module")
        filter.target = self
        filter.action = #selector(filterChanged)
        filter.sendsSearchStringImmediately = true
        let browser = NSView()
        for v in [filter, sidebar] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            browser.addSubview(v)
        }
        NSLayoutConstraint.activate([
            filter.leadingAnchor.constraint(equalTo: browser.leadingAnchor, constant: 10),
            filter.trailingAnchor.constraint(equalTo: browser.trailingAnchor, constant: -10),
            filter.topAnchor.constraint(equalTo: browser.safeAreaLayoutGuide.topAnchor, constant: 8),
            sidebar.topAnchor.constraint(equalTo: filter.bottomAnchor, constant: 6),
            sidebar.leadingAnchor.constraint(equalTo: browser.leadingAnchor),
            sidebar.trailingAnchor.constraint(equalTo: browser.trailingAnchor),
            sidebar.bottomAnchor.constraint(equalTo: browser.bottomAnchor),
        ])
        let split = NSSplitViewController()
        let list = NSSplitViewItem(sidebarWithViewController: NSViewController())
        list.viewController.view = browser
        list.minimumThickness = 190
        list.maximumThickness = 390
        let body = NSSplitViewItem(viewController: NSViewController())
        body.viewController.view = content
        body.minimumThickness = 360
        split.splitViewItems = [list, body]
        window.contentViewController = split
        window.setContentSize(NSSize(width: 900, height: 630))
        window.center()

        saveButton.target = self
        saveButton.action = #selector(saveFromToolbar)
        let bar = NSToolbar(identifier: "zwei.pluginSource")
        bar.delegate = self
        window.toolbar = bar
    }

    private func relative(_ url: URL) -> String {
        url.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
    }

    private func validate(_ url: URL) throws {
        guard url.pathExtension == "lua", !relative(url).isEmpty,
            url.pathComponents.starts(with: root.pathComponents),
            url.resolvingSymlinksInPath().path == url.path
        else {
            throw SourceError("Choose a Lua module inside the package folder.")
        }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw SourceError("Choose a regular Lua file.")
        }
    }

    private func load(_ url: URL, revert: Bool = false) throws {
        let module: Module
        if let old = modules[url], old.dirty, !revert {
            module = old
        } else {
            try validate(url)
            let data = try Data(contentsOf: url)
            if let old = modules[url], !revert, old.saved == data {
                module = old
            } else {
                let editable = !readOnly && FileManager.default.isWritableFile(atPath: url.path)
                module = try Module(url, data: data, types: types, editable: editable)
                modules[url] = module
                module.code.delegate = self
            }
        }
        guard module !== current else { return }
        current?.scroll.removeFromSuperview()
        current = module
        recent.removeAll { $0 == url }
        recent.append(url)
        while recent.count > 8 {
            let path = recent.removeFirst()
            if let old = modules[path], !old.dirty, !old.undo.canUndo, !old.undo.canRedo {
                modules.removeValue(forKey: path)
            }
        }
        module.scroll.frame = content.bounds
        module.scroll.autoresizingMask = [.width, .height]
        content.addSubview(module.scroll)
        updateState()
    }

    private static let scans: OperationQueue = {
        let q = OperationQueue()
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 2
        return q
    }()

    private func refreshPaths() {
        scan?.cancel()
        filter.stringValue = ""
        if let current, !files.contains(current.url) { files.append(current.url) }
        filterChanged()
        let work = BlockOperation(), root = root
        work.addExecutionBlock { [weak self, weak work] in
            guard let work, !work.isCancelled else { return }
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
            let iterator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles, .skipsPackageDescendants])
            let count = root.pathComponents.count
            var found: [(URL, String)] = []
            while let file = iterator?.nextObject() as? URL {
                if work.isCancelled { return }
                guard let values = try? file.resourceValues(forKeys: keys) else { continue }
                if values.isSymbolicLink == true {
                    iterator?.skipDescendants()
                    continue
                }
                guard values.isRegularFile == true, file.pathExtension == "lua" else { continue }
                let path = file.pathComponents.dropFirst(count).joined(separator: "/")
                found.append((URL(fileURLWithPath: file.path, isDirectory: false), path))
            }
            guard !work.isCancelled else { return }
            found.sort { a, b in
                if a.1 == "init.lua" || b.1 == "init.lua" { return a.1 == "init.lua" && a.1 != b.1 }
                return a.1.localizedStandardCompare(b.1) == .orderedAscending
            }
            let paths = found.map(\.0)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.scan === work, !work.isCancelled else { return }
                self.scan = nil
                self.files = paths
                for module in self.modules.values where module.dirty || module === self.current {
                    if !self.files.contains(module.url) { self.files.append(module.url) }
                }
                self.filterChanged()
            }
        }
        scan = work
        Self.scans.addOperation(work)
    }

    @objc private func filterChanged() {
        let term = filter.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        paths = term.isEmpty ? files : files.filter { relative($0).localizedStandardContains(term) }
        selecting = true
        defer { selecting = false }
        table.reloadData()
        selectCurrent()
    }

    private func selectCurrent() {
        guard let url = current?.url, let row = paths.firstIndex(of: url) else { return table.deselectAll(nil) }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { paths.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard paths.indices.contains(row) else { return nil }
        let url = paths[row]
        let name = relative(url)
        let dirty = modules[url]?.dirty == true
        let label = NSTextField(labelWithString: name + (dirty ? "  •" : ""))
        label.lineBreakMode = .byTruncatingHead
        label.toolTip = url.path
        label.setAccessibilityLabel(dirty ? "\(name), unsaved" : name)
        return label
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !selecting, paths.indices.contains(table.selectedRow) else { return }
        do {
            try load(paths[table.selectedRow])
        } catch {
            selecting = true
            selectCurrent()
            selecting = false
            Self.alert("Couldn’t open Lua source", error.localizedDescription).runModal()
        }
    }

    func undoManager(for view: NSTextView) -> UndoManager? {
        modules.values.first { $0.code === view }?.undo
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { current?.undo }

    func textDidChange(_ notification: Notification) {
        guard let current, notification.object as? CodeView === current.code else { return }
        let dirty = !current.matchesSaved
        if current.dirty != dirty {
            current.dirty = dirty
            updateState()
        }
    }

    private func updateState(changed: Module? = nil) {
        guard let current else { return }
        let mode = current.code.isEditable ? "" : " — Read Only"
        window.title = "\(relative(current.url)) — \(root.lastPathComponent)\(mode)"
        window.representedURL = current.url
        window.isDocumentEdited = modules.values.contains(where: \.dirty)
        saveButton.isEnabled = canSave
        window.toolbar?.validateVisibleItems()
        if let row = paths.firstIndex(of: (changed ?? current).url) {
            table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
        }
    }

    func save() {
        guard let current, current.dirty else { return }
        _ = Self.save([(self, current)])
    }

    @objc private func saveFromToolbar() { save() }

    @objc private func revert() {
        guard let current, current.dirty else { return }
        let alert = Self.alert(
            "Discard edits to \(relative(current.url))?", "The file on disk will replace this draft.")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Revert").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do { try load(current.url, revert: true) } catch {
            Self.alert("Couldn’t revert this module", error.localizedDescription).runModal()
        }
    }

    private func check(_ module: Module) throws {
        let url = module.url
        try validate(url)
        guard module.code.isEditable, FileManager.default.isWritableFile(atPath: url.path) else {
            throw SourceError("Make the Lua module writable before saving.")
        }
        guard try Data(contentsOf: url) == module.saved else {
            throw SourceError(
                "The file changed on disk. Copy your edits, then choose Revert to load the latest version.")
        }
    }

    private func write(_ module: Module) throws {
        try check(module)
        let url = module.url
        let data = module.data
        try data.write(to: url, options: .atomic)
        module.saved = data
        module.dirty = false
        updateState(changed: module)
    }

    private static func save(_ pending: [(PluginSourceEditor, Module)]) -> Bool {
        if pending.count > 1 {
            for (editor, module) in pending {
                do { try editor.check(module) } catch {
                    alert("Couldn’t save \(editor.relative(module.url))", error.localizedDescription).runModal()
                    return false
                }
            }
        }
        var saved = false
        var success = true
        for (editor, module) in pending {
            do {
                try editor.write(module)
                saved = true
            } catch {
                alert("Couldn’t save \(editor.relative(module.url))", error.localizedDescription).runModal()
                success = false
                break
            }
        }
        if saved {
            do {
                try Core.checked("reload")
                let errors = Core.dict("status")["errors"] as? [String] ?? []
                if !errors.isEmpty {
                    let alert = alert("Saved Lua source", "Zwei reported these problems during reload.")
                    let text = NSTextView.scrollableTextView()
                    text.frame.size = NSSize(width: 440, height: 140)
                    if let view = text.documentView as? NSTextView {
                        view.isEditable = false
                        view.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
                        view.string = errors.joined(separator: "\n\n")
                    }
                    alert.accessoryView = text
                    alert.runModal()
                }
            } catch {
                alert("Saved Lua source", "Reload failed. \(error.localizedDescription)").runModal()
            }
        }
        return success
    }

    private static func alert(_ title: String, _ detail: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.alertStyle = .warning
        return alert
    }

    private static func confirmClosing(_ editors: [PluginSourceEditor]) -> Bool {
        let pending = editors.flatMap { editor in
            editor.modules.values.filter(\.dirty).sorted { $0.url.path < $1.url.path }.map { (editor, $0) }
        }
        guard !pending.isEmpty else { return true }
        let names = pending.map { "\($0.0.root.lastPathComponent)/\($0.0.relative($0.1.url))" }
        let alert = alert("Save changes to Lua modules?", names.joined(separator: "\n"))
        alert.addButton(withTitle: "Save All and Reload")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Changes").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save(pending)
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    static func confirmQuit() -> Bool { confirmClosing(Array(editors.values)) }

    func windowShouldClose(_ sender: NSWindow) -> Bool { Self.confirmClosing([self]) }

    func windowWillClose(_ notification: Notification) {
        scan?.cancel()
        Self.editors.removeValue(forKey: root)
    }
}

extension PluginSourceEditor: NSToolbarDelegate, NSToolbarItemValidation {
    private static let saveItem = NSToolbarItem.Identifier("saveSource")
    private static let revertItem = NSToolbarItem.Identifier("revertSource")

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        item.itemIdentifier == Self.revertItem || item.itemIdentifier == Self.saveItem ? canSave : true
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.revertItem, Self.saveItem]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.revertItem, Self.saveItem]
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: identifier)
        if identifier == Self.revertItem {
            item.label = "Revert"
            item.image = NSImage(systemSymbolName: "arrow.uturn.backward.circle", accessibilityDescription: "Revert")
            item.toolTip = "Revert to the saved Lua source"
            item.target = self
            item.action = #selector(revert)
            return item
        }
        guard identifier == Self.saveItem else { return nil }
        item.label = saveButton.title
        item.view = saveButton
        return item
    }
}
