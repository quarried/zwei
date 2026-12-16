import AppKit
import SwiftUI

final class FlowEditor: NSObject, NSWindowDelegate, NSTextViewDelegate {
    static var shared: FlowEditor?

    let window: NSWindow
    let list = FlowList()
    let canvas = FlowCanvas()
    let toolbox = Toolbox()
    let code = CodeView()
    let inspector = InspectorModel()
    let mode = NSSegmentedControl(labels: ["", "", ""], trackingMode: .selectAny, target: nil, action: nil)
    let stage = StageArea()
    private let split = NSSplitViewController()
    private var mainItem = NSSplitViewItem()
    private var codeItem = NSSplitViewItem()
    private let workspace = NSView()
    private var name = "" {
        didSet {
            window.subtitle = name
            stage.title.stringValue = name
            stage.needsLayout = true
        }
    }
    private let backdrop = Backdrop(frame: .zero)
    private var designing = false
    private lazy var designer = WorkflowDesigner(
        source: { [weak self] in self?.code.string ?? "" },
        write: { [weak self] before, after in
            guard let self else { throw CocoaError(.fileNoSuchFile) }
            try self.writeDesign(before: before, after: after)
        },
        create: { [weak self] in self?.newFormWorkflow() },
        export: { [weak self] in if let self, let path = self.path { self.exportFlow(path) } },
        exportDraft: { [weak self] in self?.exportFormDraft() },
        dirtyChanged: { [weak self] formDirty in
            if let self { self.window.isDocumentEdited = self.dirty || formDirty }
        }
    )
    private let codeScroll = NSScrollView()
    private let codePane = CodePane()
    private let inspectorPanel = NSView()
    private lazy var toolsPane = WorkflowPane(
        "Toolbox", toolbox, width: 240, initial: .left, split: split, owner: window)
    private lazy var detailsPane = WorkflowPane(
        "Inspector", inspectorPanel, width: 260, initial: .right, split: split, owner: window)

    var kinds: [String: Kind] = [:]
    var ordered: [Kind] = []
    var groups: [(String, String)] = []
    var entries: [Entry] = []
    var graph = Graph()
    var path: String?
    private var undo: [(graph: Graph, source: String)] = []
    private var redo: [(graph: Graph, source: String)] = []
    private var committed = ""
    private var saveWork: DispatchWorkItem?
    private var parseWork: DispatchWorkItem?
    private var writing = false
    private var revision: String?
    private var dirty = false { didSet { window.isDocumentEdited = dirty || designer.isDirty } }
    private var allowDraft = false
    private var saveFailure: String?
    private var savedDiagnostic: String?

    private struct DocumentError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func open(_ path: String?) {
        let e = shared ?? FlowEditor()
        shared = e
        let reopening = !e.window.isVisible
        Windows.present(e.window)
        if e.code.luaTypes == nil {
            let types = Core.dict("status").dict("paths").str("types")
            if !types.isEmpty { e.code.luaTypes = URL(fileURLWithPath: types, isDirectory: true) }
        }
        FlowPrefs.reload()
        if reopening || e.kinds.isEmpty { e.reloadKinds() }
        e.list.reload()
        if let path {
            e.load(path)
        } else if reopening, let current = e.path, !e.dirty, !e.designer.isDirty {
            if !FileManager.default.fileExists(atPath: current) {
                e.discardDocument()
            } else if (try? e.snapshot(current).revision) != e.revision {
                e.loadRevision(current)
            }
        }
        if path == nil, e.path == nil, let first = e.list.flows.first { e.load(first.str("path")) }
        e.placeholder()
        e.updatePanes()
        if !e.designing { e.window.makeFirstResponder(e.mode.isSelected(forSegment: 0) ? e.canvas : e.code) }
        e.updateTrace()
    }

    static func reloadPreferences() {
        FlowPrefs.reload()
        shared?.canvas.refreshGeometry()
    }

    private func updateTrace() {
        guard let path, window.isVisible else { return }
        Core.call("flow.trace", ["on": true, "path": path, "source": committed])
    }

    static func trace(_ a: [String: Any]) {
        guard let e = shared, e.window.isVisible, a.str("flow") == e.path else { return }
        let i = a.int("node") - 1
        guard !e.dirty, i >= 0, i < e.graph.nodes.count, e.graph.nodes[i].kind == a.str("kind"),
            a.int("count") == e.graph.nodes.count
        else { return }
        let revision = e.revision
        let id = e.graph.nodes[i].id
        DispatchQueue.main.async {
            guard e.window.isVisible, !e.dirty, e.revision == revision, e.path == a.str("flow"),
                e.graph.nodes[safe: i]?.id == id
            else { return }
            e.canvas.pulse(node: id, state: a.str("state"), value: a.str("value"), port: a.str("port"))
            if a.str("state") == "error" {
                e.problem("\(id): " + (a.str("value").split(separator: "\n").first.map(String.init) ?? ""))
            }
        }
    }

    func problem(_ s: String?) {
        let message = s ?? saveFailure
        stage.banner.message = message
        codePane.banner.message = message
        if designing { designer.problem(message) }
    }

    override init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        super.init()
        window.title = "Workflows"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 760, height: 480)

        canvas.editor = self
        toolbox.editor = self
        detailsPane.shouldMove = { [weak self] in self?.inspector.commitPending() ?? true }
        toolsPane.moved = { [weak self] in
            if $0 == .hidden { self?.toolbox.cancelQuickAdd() }
        }
        list.editor = self
        inspector.editor = self
        code.delegate = self

        code.install(in: codeScroll)
        codeScroll.drawsBackground = false
        codePane.scroll = codeScroll

        let host = NSHostingView(rootView: InspectorView(model: inspector))
        host.autoresizingMask = [.width, .height]
        inspectorPanel.addSubview(host)

        stage.canvas = canvas
        stage.model.new = { [weak self] in self?.newFlow() }
        stage.model.browse = { [weak self] in self?.browseTemplates() }
        for v in [canvas, stage.host] as [NSView] { stage.addSubview(v) }

        func vc(_ v: NSView) -> NSViewController {
            let c = NSViewController()
            c.view = v
            return c
        }
        let side = NSSplitViewItem(sidebarWithViewController: vc(list.view))
        side.minimumThickness = 220
        side.maximumThickness = 340
        stage.frame = workspace.bounds
        workspace.addSubview(stage)
        stage.autoresizingMask = [.width, .height]
        mainItem = NSSplitViewItem(viewController: vc(workspace))
        mainItem.canCollapse = true
        mainItem.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
        mainItem.minimumThickness = 320
        codeItem = NSSplitViewItem(viewController: vc(codePane))
        codeItem.canCollapse = true
        codeItem.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
        codeItem.minimumThickness = 320
        split.splitViewItems = [side, mainItem, codeItem]
        split.splitView.autosaveName = "zwei.flows.split3"
        window.isOpaque = false
        window.backgroundColor = .clear
        let root = NSViewController()
        root.view = backdrop
        root.addChild(split)
        let v = split.view
        v.translatesAutoresizingMaskIntoConstraints = false
        backdrop.content.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: backdrop.content.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: backdrop.content.trailingAnchor),
            v.topAnchor.constraint(equalTo: backdrop.content.topAnchor),
            v.bottomAnchor.constraint(equalTo: backdrop.content.bottomAnchor),
        ])
        window.contentViewController = root
        window.setContentSize(NSSize(width: 1180, height: 760))
        window.center()
        window.setFrameAutosaveName("zwei.flows")

        let toolbar = NSToolbar(identifier: "zwei.flows")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        mode.setImage(
            NSImage(systemSymbolName: "point.3.connected.trianglepath.dotted", accessibilityDescription: "Graph"),
            forSegment: 0)
        mode.setImage(NSImage(systemSymbolName: "curlybraces", accessibilityDescription: "Lua"), forSegment: 1)
        mode.setImage(
            NSImage(systemSymbolName: "rectangle.and.pencil.and.ellipsis", accessibilityDescription: "Design"),
            forSegment: 2)
        mode.setToolTip("Graph", forSegment: 0)
        mode.setToolTip("Lua", forSegment: 1)
        mode.setToolTip("Design", forSegment: 2)
        mode.setSelected(true, forSegment: 0)
        mode.target = self
        mode.action = #selector(modeChanged)
        let view = Core.option("flows.split") as? String ?? "graph"
        mode.setSelected(view != "code", forSegment: 0)
        mode.setSelected(view != "graph", forSegment: 1)
        modeChanged()
    }

    @objc func modeChanged() {
        if !inspector.commitPending() {
            mode.setSelected(!mainItem.isCollapsed, forSegment: 0)
            mode.setSelected(!codeItem.isCollapsed, forSegment: 1)
            mode.setSelected(false, forSegment: 2)
            return
        }
        let wasDesigning = designing
        if mode.isSelected(forSegment: 2), mode.isSelected(forSegment: 0) {
            if designing { mode.setSelected(false, forSegment: 2) } else { mode.setSelected(false, forSegment: 0) }
        }
        if designing, !mode.isSelected(forSegment: 2), !designer.finishEditing() {
            mode.setSelected(true, forSegment: 2)
            mode.setSelected(false, forSegment: 0)
        }
        if !designing, mode.isSelected(forSegment: 2), !finishDocument() {
            mode.setSelected(false, forSegment: 2)
        }
        designing = mode.isSelected(forSegment: 2)
        if !designing, !mode.isSelected(forSegment: 0), !mode.isSelected(forSegment: 1) {
            mode.setSelected(true, forSegment: 0)
        }
        let frame = window.frame
        if designing && !wasDesigning {
            designer.problem(saveFailure ?? savedDiagnostic)
            designer.load(path)
            if designer.view.superview == nil {
                designer.view.frame = workspace.bounds
                designer.view.autoresizingMask = [.width, .height]
                workspace.addSubview(designer.view)
            }
        }
        stage.isHidden = designing
        if designing || !mode.isSelected(forSegment: 0) { canvas.stopAnimation() }
        if designing || wasDesigning { designer.view.isHidden = !designing }
        let showMain = designing || mode.isSelected(forSegment: 0)
        let showCode = mode.isSelected(forSegment: 1)
        mainItem.canCollapse = true
        codeItem.canCollapse = true
        if showMain { mainItem.isCollapsed = false }
        if showCode { codeItem.isCollapsed = false }
        mainItem.isCollapsed = !showMain
        codeItem.isCollapsed = !showCode
        mainItem.canCollapse = !showMain
        codeItem.canCollapse = !showCode
        updatePanes()
        if window.frame != frame { window.setFrame(frame, display: true) }
    }

    private func updatePanes() {
        let active = path != nil && !designing && mode.isSelected(forSegment: 0)
        if !active { toolbox.cancelQuickAdd() }
        toolsPane.setAvailable(active)
        detailsPane.setAvailable(active)
    }

    func reloadKinds() {
        Suggestions.cache.removeAll()
        guard let catalog = Core.call("flow.kinds", ["refresh": true]) as? [[String: Any]], !catalog.isEmpty else {
            problem("Could not load workflow blocks. Reopen the editor to retry.")
            return
        }
        ordered = catalog.map(Kind.init)
        kinds = Dictionary(ordered.map { ($0.kind, $0) }, uniquingKeysWith: { a, _ in a })
        groups = (Core.call("flow.groups") as? [[String: Any]] ?? []).map { ($0.str("name"), $0.str("icon")) }
        if groups.isEmpty {
            groups = ordered.reduce(into: []) { g, k in
                if !g.contains(where: { $0.0 == k.group }) { g.append((k.group, k.icon)) }
            }
        }
        entries = ordered.flatMap { k in [Entry(k)] + k.presets.map { Entry(k, preset: $0) } }
        toolbox.groups = groups.map(\.0)
        toolbox.entries = entries
        list.invalidate()
        canvas.reload()
    }

    func ports(_ n: FNode) -> [String] { kinds[n.kind]?.ports(n) ?? ["out"] }

    private func snapshot(_ p: String) throws -> (source: String, revision: String) {
        guard let r = try Core.checked("flow.read", ["path": p]) as? [String: Any],
            let source = r["source"] as? String, let revision = r["revision"] as? String
        else {
            throw DocumentError(message: "Zwei could not read this workflow.")
        }
        return (source, revision)
    }

    func load(_ p: String) {
        guard finishDocument() else {
            list.selection = path
            return
        }
        loadRevision(p)
    }

    private func loadRevision(_ p: String, discardForm: Bool = false) {
        do {
            let doc = try snapshot(p)
            guard let parsed = try Core.checked("flow.parse", ["source": doc.source]) as? [String: Any] else {
                throw DocumentError(message: "Zwei could not read the workflow graph.")
            }
            parseWork?.cancel()
            parseWork = nil
            saveWork?.cancel()
            saveWork = nil
            dirty = false
            saveFailure = nil
            allowDraft = false
            inspector.discardDrafts()
            select(.none)
            canvas.resetTrace()
            path = p
            revision = doc.revision
            graph = Graph(parsed)
            undo = []
            redo = []
            committed = doc.source
            updateTrace()
            name = graph.meta.str("name").isEmpty ? (p as NSString).lastPathComponent : graph.meta.str("name")
            writing = true
            code.setSource(doc.source)
            writing = false
            canvas.reload()
            DispatchQueue.main.async { self.canvas.fit(animated: false, automatic: true) }
            select(.none)
            list.select(p)
            placeholder()
            if designing { designer.load(p, reset: discardForm) }
            let broken = list.flows.first { $0.str("path") == p }?.bool("broken") == true
            let syntax = (Core.call("flow.check", ["source": doc.source, "path": p]) as? [String])?.first
            savedDiagnostic = syntax ?? (broken ? (Core.call("flow.check", ["path": p]) as? [String])?.first : nil)
            problem(savedDiagnostic)
        } catch {
            list.selection = path
            saveFailure = error.localizedDescription
            problem(nil)
        }
    }

    @discardableResult
    func select(_ s: Selection, group: [String] = []) -> Bool {
        let id: String?
        if case let .node(node) = s { id = node } else { id = nil }
        guard inspector.id == id || inspector.commitPending() else { return false }
        canvas.group = group
        canvas.selected = s
        inspector.select(id)
        stage.needsLayout = true
        updatePanes()
        return true
    }

    private func flushParse() {
        guard let pending = parseWork else { return }
        pending.perform()
        pending.cancel()
    }

    @discardableResult
    func change(when valid: (Graph) -> Bool = { _ in true }, _ fn: (inout Graph) -> Void) -> Bool {
        flushParse()
        if dirty, allowDraft, !savePending() { return false }
        if let diagnostic = savedDiagnostic {
            problem(diagnostic)
            return false
        }
        guard let path, valid(graph) else { return false }
        var g = graph
        fn(&g)
        let json = g.json()
        let before = code.string
        let source: String
        do {
            guard let rendered = try Core.checked("flow.render", ["graph": json, "source": before]) as? String else {
                throw DocumentError(message: "Zwei could not render the workflow graph.")
            }
            guard !rendered.utf8.elementsEqual(before.utf8) else { return false }
            try checkSyntax(rendered, at: path)
            guard let parsed = try Core.checked("flow.parse", ["source": rendered]) as? [String: Any] else {
                throw DocumentError(message: "Zwei could not read the rendered graph.")
            }
            g = Graph(parsed)
            source = rendered
        } catch {
            problem(error.localizedDescription)
            return false
        }
        remember(before)
        let wire = canvas.selectedWire
        graph = g
        setGraphSource(source)
        canvas.reload()
        if let wire { select(canvas.wireSelection(wire)) }
        inspector.refresh()
        return true
    }

    private func remember(_ source: String) {
        undo.append((graph, source))
        redo.removeAll()
        var bytes = 0
        for i in undo.indices.reversed() {
            let item = undo[i]
            bytes += item.source.utf8.count + item.graph.nodes.count * 384 + item.graph.wires.count * 128
            if undo.count - i > 200 || (bytes > 16 * 1024 * 1024 && i < undo.count - 1) {
                undo.removeFirst(i + 1)
                break
            }
        }
    }

    var canUndo: Bool { !undo.isEmpty }
    var canRedo: Bool { !redo.isEmpty }

    func undoLast() { travel(back: true) }
    func redoLast() { travel(back: false) }

    private func travel(back: Bool) {
        guard inspector.commitPending() else { return }
        flushParse()
        guard let target = back ? undo.popLast() : redo.popLast() else { return NSSound.beep() }
        if back { redo.append((graph, code.string)) } else { undo.append((graph, code.string)) }
        let ids = Set(target.graph.nodes.map(\.id))
        let keep = canvas.selection.filter(ids.contains)
        let wire = canvas.selectedWire
        graph = target.graph
        setGraphSource(target.source, draft: true)
        canvas.reload()
        select(wire.map(canvas.wireSelection) ?? (keep.last.map(Selection.node) ?? .none), group: keep)
    }

    private func checkSyntax(_ source: String, at path: String) throws {
        guard let problems = try Core.checked("flow.check", ["source": source, "path": path]) as? [String] else {
            throw DocumentError(message: "Zwei could not check the workflow source.")
        }
        if let first = problems.first { throw DocumentError(message: first) }
    }

    private func setGraphSource(_ src: String, draft: Bool = false) {
        committed = src
        writing = true
        code.setSource(src)
        writing = false
        allowDraft = draft
        scheduleSave()
    }

    private func save(_ args: [String: Any]) throws -> (revision: String, diagnostic: String?) {
        guard let r = try Core.checked("flow.save", args) as? [String: Any],
            let revision = r["revision"] as? String
        else {
            throw DocumentError(message: "Zwei could not confirm the workflow was saved.")
        }
        return (revision, r["error"] as? String)
    }

    private func scheduleSave() {
        guard path != nil else { return }
        dirty = true
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in _ = self?.savePending() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func savePending() -> Bool {
        saveWork?.cancel()
        saveWork = nil
        guard dirty, let path else { return true }
        guard let revision else { return false }
        do {
            let result = try save(["path": path, "source": code.string, "revision": revision, "draft": allowDraft])
            self.revision = result.revision
            dirty = false
            saveFailure = nil
            savedDiagnostic = result.diagnostic
            updateTrace()
            problem(result.diagnostic)
            list.reload(changed: path)
            return true
        } catch {
            saveFailure = "Could not save workflow. " + error.localizedDescription
            problem(nil)
            return false
        }
    }

    func textShouldBeginEditing(_ textObject: NSText) -> Bool { inspector.commitPending() }

    func textDidChange(_ notification: Notification) {
        guard !writing, path != nil else { return }
        if parseWork == nil {
            remember(committed)
        }
        dirty = true
        allowDraft = true
        saveWork?.cancel()
        saveWork = nil
        let src = code.string
        let editingPath = path
        parseWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.parseWork = nil
            guard self.path == editingPath, self.code.string == src else { return }
            var g = Graph(Core.dict("flow.parse", ["source": src]))
            let positions = Dictionary(
                self.graph.nodes.map { ($0.id, $0.pos) }, uniquingKeysWith: { first, _ in first })
            for i in g.nodes.indices where g.nodes[i].unplaced {
                if let pos = positions[g.nodes[i].id] { g.nodes[i].pos = pos }
            }
            self.committed = src
            let wire = self.canvas.selectedWire
            self.graph = g
            self.canvas.reload()
            if let wire {
                self.select(self.canvas.wireSelection(wire))
            } else {
                let ids = Set(g.nodes.map(\.id))
                let group = self.canvas.selection.filter(ids.contains)
                if group != self.canvas.selection {
                    self.select(group.last.map(Selection.node) ?? .none, group: group)
                }
            }
            self.inspector.refresh()
            if self.designing { self.designer.show() }
            self.scheduleSave()
        }
        parseWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    private func finishSaving(formSource: String? = nil) -> Bool {
        if let pending = parseWork {
            pending.perform()
            pending.cancel()
        }
        if savePending() { return true }
        offerRecovery(formSource: formSource)
        return false
    }

    private func finishDocument() -> Bool {
        inspector.commitPending() && finishSaving() && designer.finishEditing()
    }

    private func offerRecovery(formSource: String? = nil) {
        guard let path, window.isVisible, window.attachedSheet == nil else { return }
        let draft = formSource ?? (dirty ? code.string : nil)
        let alert = NSAlert()
        alert.messageText = "Could Not Continue"
        let form = designer.isDirty && formSource == nil
        alert.informativeText =
            (saveFailure ?? "")
            + (draft != nil || form ? "\n\nReloading or closing discards all unsaved Lua and form changes." : "")
        alert.addButton(withTitle: "Keep Editing")
        alert.addButton(withTitle: "Reload from Disk").hasDestructiveAction = draft != nil || form
        alert.addButton(withTitle: "Close and Discard").hasDestructiveAction = true
        if draft != nil { alert.addButton(withTitle: "Save Draft Copy…") }
        if form { alert.addButton(withTitle: "Save Form as JSON…") }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, self.path == path else { return }
            if response == .alertSecondButtonReturn {
                self.loadRevision(path, discardForm: true)
            } else if response == .alertThirdButtonReturn {
                self.discardDocument()
                self.window.close()
            } else if response.rawValue == NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + 3, let draft {
                self.exportSnapshot(Data(draft.utf8), from: path, draft: true)
            } else if form, response.rawValue > NSApplication.ModalResponse.alertThirdButtonReturn.rawValue {
                self.exportFormDraft()
            }
        }
    }

    private func exportFormDraft() {
        guard let path else { return }
        do {
            if let data = try designer.draft() { exportSnapshot(data, from: path, draft: true, form: true) }
        } catch { NSAlert(error: error).beginSheetModal(for: window) }
    }

    private func discardDocument() {
        parseWork?.cancel()
        parseWork = nil
        saveWork?.cancel()
        saveWork = nil
        inspector.discardDrafts()
        path = nil
        designer.load(nil, reset: true)
        dirty = false
        revision = nil
        savedDiagnostic = nil
        saveFailure = nil
        committed = ""
        problem(nil)
        graph = Graph()
        undo.removeAll()
        redo.removeAll()
        canvas.resetTrace()
        canvas.reload()
        code.setSource("")
        name = ""
        list.selection = nil
        select(.none)
        placeholder()
    }

    private func currentSnapshot(_ p: String) throws -> (source: String, revision: String) {
        let doc = try snapshot(p)
        if p == path, doc.revision != revision {
            throw DocumentError(message: "The workflow changed on disk. Reload it before continuing.")
        }
        return doc
    }

    private func uniqueID(for kind: String) -> String {
        let base = Self.idStem(kind)
        var id = base
        var n = 2
        let taken = Set(graph.nodes.map(\.id) + [graph.v, graph.module])
        while taken.contains(id) {
            id = "\(base)\(n)"
            n += 1
        }
        return id
    }

    private static func idStem(_ kind: String) -> String {
        kind == "command" ? "trigger" : (kind.isEmpty ? "step" : kind)
    }

    func defaults(_ kind: Kind) -> [[String: Any]] {
        kind.fields.compactMap { f in
            let def = f["default"] ?? ""
            if let key = f["key"] as? String {
                if (def as? String) == ""
                    || (def as? NSNumber).map({ CFGetTypeID($0) == CFBooleanGetTypeID() && !$0.boolValue }) == true
                {
                    return nil
                }
                if (def as? [Any])?.isEmpty == true || (def as? [String: Any])?.isEmpty == true { return nil }
                return ["key": key, "value": def]
            }
            if f.str("type") == "code" {
                let s = def as? String ?? ""
                return ["code": s.isEmpty ? "function(input) return input end" : s]
            }
            return ["value": def]
        }
    }

    @discardableResult
    func addNode(
        kind: String, at p: CGPoint, from: (String, String)? = nil, args preset: [[String: Any]]? = nil,
        name: String? = nil, replacing old: FWire? = nil, inserting: Bool = false
    ) -> String? {
        guard inspector.commitPending() else { return nil }
        flushParse()
        guard let k = kinds[kind] else { return nil }
        let id = uniqueID(for: name.map(Self.ident) ?? kind)
        let grid = CGFloat(Double(FlowPrefs.grid))
        let pos = FlowPrefs.snap ? CGPoint(x: (p.x / grid).rounded() * grid, y: (p.y / grid).rounded() * grid) : p
        var args = preset ?? defaults(k)
        if kind == "designer_form" {
            guard !graph.nodes.contains(where: { $0.kind == kind }) else {
                problem("This workflow already has a form. Choose Design to edit it.")
                return nil
            }
            do { args = [["key": "design", "value": try WorkflowDesigner.starter()]] } catch {
                problem(error.localizedDescription)
                return nil
            }
        }
        let node = FNode(id: id, kind: kind, args: args, comment: "", pos: pos)
        let output = k.ports(node).first
        guard
            change(
                when: { g in
                    g.node(id) == nil && (!inserting || output != nil)
                        && (old.map { !k.trigger && !k.passive && g.wires.contains($0) } ?? true)
                },
                { g in
                    g.nodes.append(node)
                    if let old, let i = g.wires.lastIndex(of: old) {
                        g.wires[i].to = id
                        if inserting, let output {
                            g.wires[i].points = []
                            g.wires.insert(FWire(from: id, port: output, to: old.to), at: i + 1)
                        }
                    } else if let (src, port) = from, g.node(src) != nil, !k.trigger, !k.passive {
                        g.wires.append(FWire(from: src, port: port, to: id))
                    }
                })
        else { return nil }
        select(.node(id))
        return id
    }

    static func ident(_ s: String) -> String {
        let t = s.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        let skip: Set<Substring> = ["a", "an", "the", "in", "to", "from", "of", "with", "for", "on", "at"]
        let words = t.split(separator: "_").filter { !skip.contains($0) }.prefix(3).joined(separator: "_")
        guard let c = words.first, c.isLetter else { return "step" }
        return safeIdentifier(words)
    }

    private static func safeIdentifier(_ value: String) -> String {
        LuaLexer.keywords.contains(value) ? value + "_" : value
    }

    @discardableResult
    func add(_ e: Entry, at p: CGPoint, from: (String, String)? = nil, replacing old: FWire? = nil) -> Bool {
        guard e.disabled.isEmpty else { return false }
        return addNode(
            kind: e.kind, at: p, from: from, args: e.args,
            name: e.args == nil ? nil : (e.sub.isEmpty ? e.title : e.sub + " " + e.title), replacing: old) != nil
    }

    func duplicate(_ ids: [String]) {
        guard let d = clip(ids) else { return }
        let step = CGFloat(Double(FlowPrefs.grid))
        paste(d, by: CGPoint(x: step * 2, y: step * 4))
    }

    func deleteNode(_ id: String) { delete([id]) }

    func delete(_ ids: [String]) {
        guard inspector.commitPending() else { return }
        let set = Set(ids)
        if change({ g in
            g.nodes.removeAll { set.contains($0.id) }
            g.wires.removeAll { set.contains($0.from) || set.contains($0.to) }
        }) {
            select(.none)
        }
    }

    func clip(_ ids: [String]) -> [String: Any]? {
        guard inspector.commitPending() else { return nil }
        flushParse()
        let set = Set(ids)
        let ns = graph.nodes.filter { set.contains($0.id) }
        guard !ns.isEmpty else { return nil }
        var g = graph
        g.nodes = ns
        g.wires = graph.wires.filter { set.contains($0.from) && set.contains($0.to) }
        g.code = []
        return g.json()
    }

    func paste(_ d: [String: Any], by offset: CGPoint) {
        guard inspector.commitPending() else { return }
        flushParse()
        guard let src = Graph.clipboard(d), !src.nodes.isEmpty else { return NSSound.beep() }
        if src.nodes.contains(where: { $0.kind == "designer_form" }),
            (graph.nodes + src.nodes).filter({ $0.kind == "designer_form" }).count > 1
        {
            problem("Use one Designed Form per workflow.")
            return
        }
        var names: [String: String] = [:]
        var added: [FNode] = []
        var taken = Set(graph.nodes.map(\.id) + [graph.v, graph.module])
        var next = [String: Int]()
        for n in src.nodes {
            var m = n
            let base = Self.safeIdentifier(
                Self.idStem(n.id.replacingOccurrences(of: "[0-9]+$", with: "", options: .regularExpression)))
            var i = next[base, default: 2]
            m.id = base
            while !taken.insert(m.id).inserted {
                m.id = "\(base)\(i)"
                i += 1
            }
            next[base] = i
            m.pos = CGPoint(x: n.pos.x + offset.x, y: n.pos.y + offset.y)
            names[n.id] = m.id
            added.append(m)
        }
        let wires = src.wires.compactMap { w -> FWire? in
            guard let a = names[w.from], let b = names[w.to] else { return nil }
            return FWire(
                from: a, port: w.port, to: b, tension: w.tension,
                points: w.points.map { CGPoint(x: $0.x + offset.x, y: $0.y + offset.y) })
        }
        guard
            change({ g in
                g.nodes += added
                g.wires += wires
            })
        else { return }
        let ids = added.map(\.id)
        select(.node(ids[ids.count - 1]), group: ids)
    }

    func connect(from: String, port: String, to: String, replacing old: FWire? = nil) {
        guard from != to, old?.to != to else { return }
        change(when: { g in
            guard g.node(from) != nil, let node = g.node(to),
                kinds[node.kind]?.trigger != true, kinds[node.kind]?.passive != true
            else { return false }
            return (old.map { g.wires.contains($0) } ?? true)
                && !g.wires.contains { $0.from == from && $0.port == port && $0.to == to }
        }) { g in
            if let old, let i = g.wires.lastIndex(of: old) {
                g.wires[i].to = to
            } else {
                g.wires.append(FWire(from: from, port: port, to: to))
            }
        }
    }

    func rename(_ old: String, _ new: String) -> Bool {
        flushParse()
        let clean = Self.safeIdentifier(
            new.lowercased().replacingOccurrences(of: "[^a-z0-9_]", with: "_", options: .regularExpression))
        if clean == old { return true }
        guard let first = clean.first, first.isLetter || first == "_", graph.node(clean) == nil,
            clean != graph.v, clean != graph.module
        else {
            problem("Choose a unique Lua name for this block.")
            return false
        }
        guard
            change(
                when: { $0.node(old) != nil },
                { g in
                    for i in g.nodes.indices where g.nodes[i].id == old { g.nodes[i].id = clean }
                    for i in g.wires.indices {
                        if g.wires[i].from == old { g.wires[i].from = clean }
                        if g.wires[i].to == old { g.wires[i].to = clean }
                    }
                })
        else { return false }
        select(.node(clean))
        return true
    }

    func autoLayout() {
        guard inspector.commitPending() else { return }
        flushParse()
        let ids = graph.nodes.map(\.id)
        var incoming = Dictionary(ids.map { ($0, 0) }, uniquingKeysWith: { a, _ in a })
        let edges = graph.wires.filter { incoming[$0.from] != nil && incoming[$0.to] != nil }
        let outgoing = Dictionary(grouping: edges, by: \.from)
        for edge in edges { incoming[edge.to, default: 0] += 1 }
        var queue = ids.filter { incoming[$0] == 0 }
        for id in queue { incoming[id] = nil }
        var rank: [String: Int] = [:]
        var index = 0, next = 0
        while index < queue.count || !incoming.isEmpty {
            if index == queue.count {
                while incoming[ids[next]] == nil { next += 1 }
                let id = ids[next]
                queue.append(id)
                incoming[id] = nil
            }
            let id = queue[index]
            let level = rank[id, default: 0] + 1
            index += 1
            for edge in outgoing[id, default: []] {
                guard let count = incoming[edge.to] else { continue }
                rank[edge.to] = max(level, rank[edge.to, default: 0])
                if count == 1 {
                    incoming[edge.to] = nil
                    queue.append(edge.to)
                } else {
                    incoming[edge.to] = count - 1
                }
            }
        }
        var rows: [Int: Int] = [:]
        change { g in
            for i in g.nodes.indices {
                let r = rank[g.nodes[i].id] ?? 0
                let row = rows[r, default: 0]
                rows[r] = row + 1
                g.nodes[i].pos = CGPoint(x: 80 + CGFloat(r) * 280, y: 80 + CGFloat(row) * 110)
            }
            for i in g.wires.indices { g.wires[i].points = [] }
        }
        canvas.fit(animated: true)
    }

    @objc func run() { if let path { runFlow(path) } }

    func runFlow(_ path: String) {
        if path == self.path {
            guard finishDocument(), savedDiagnostic == nil else { return }
        }
        do {
            let doc = try currentSnapshot(path)
            saveFailure = nil
            updateTrace()
            try Core.checked("flow.run", ["path": path, "revision": doc.revision])
            problem(nil)
        } catch {
            saveFailure = "Could not run workflow. " + error.localizedDescription
            problem(nil)
            if path == self.path { offerRecovery() }
        }
    }

    func reloadFlow(_ p: String) {
        guard p == path else { return load(p) }
        guard finishDocument() else { return }
        reloadKinds()
        list.reload()
        loadRevision(p)
    }

    private func ask(_ title: String, _ value: String, _ ok: String, _ done: @escaping (String) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(string: value)
        field.placeholderString = "Name"
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 22)
        alert.accessoryView = field
        alert.addButton(withTitle: ok)
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { r in
            let s = field.stringValue.trimmingCharacters(in: .whitespaces)
            if r == .alertFirstButtonReturn, !s.isEmpty { done(s) }
        }
    }

    private func freePath(_ name: String) -> String {
        var slug = name.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if slug.isEmpty { slug = "workflow" }
        let dir = (Core.dict("status").dict("paths").str("config") as NSString).appendingPathComponent("flows")
        var file = (dir as NSString).appendingPathComponent("\(slug).lua")
        var n = 2
        while FileManager.default.fileExists(atPath: file) {
            file = (dir as NSString).appendingPathComponent("\(slug)-\(n).lua")
            n += 1
        }
        return file
    }

    @objc func newFlow() {
        ask("New Workflow", "", "Create") { [weak self] name in
            guard let self, self.finishDocument() else { return }
            let file = self.freePath(name)
            var g = Graph()
            g.meta = ["name": name, "icon": "point.3.connected.trianglepath.dotted"]
            g.nodes = [
                FNode(
                    id: "trigger", kind: "command", args: [["value": name]], comment: "", pos: CGPoint(x: 100, y: 160)),
                FNode(
                    id: "done", kind: "toast", args: [["value": "Hello from {input}"]], comment: "",
                    pos: CGPoint(x: 400, y: 160)),
            ]
            g.wires = [FWire(from: "trigger", port: "out", to: "done")]
            do {
                _ = try self.save(["path": file, "graph": g.json(), "revision": NSNull()])
                self.list.reload()
                self.load(file)
            } catch { self.problem(error.localizedDescription) }
        }
    }

    @objc private func newFormWorkflow() {
        guard finishDocument() else { return }
        ask("New Form Workflow", "", "Create") { [weak self] name in
            guard let self, self.finishDocument() else { return }
            do {
                let source = try WorkflowDesigner.scaffold(name: name)
                let file = self.freePath(name)
                _ = try self.save(["path": file, "source": source, "revision": NSNull()])
                self.list.reload()
                self.loadRevision(file)
                self.mode.setSelected(false, forSegment: 0)
                self.mode.setSelected(true, forSegment: 2)
                self.modeChanged()
            } catch { NSAlert(error: error).beginSheetModal(for: self.window) }
        }
    }

    private func writeDesign(before: String, after: String) throws {
        guard let path, code.string == before else {
            throw DocumentError(message: "The Lua buffer changed before the form could be saved.")
        }
        guard finishSaving(formSource: after), let revision else {
            throw DocumentError(
                message: saveFailure ?? savedDiagnostic ?? "Save the Lua workflow before editing its form.")
        }

        do {
            let result = try save(["path": path, "source": after, "revision": revision])
            self.revision = result.revision
            dirty = false
            allowDraft = false
            saveFailure = nil
            savedDiagnostic = result.diagnostic
            writing = true
            code.setSource(after)
            writing = false
            var next = Graph(Core.dict("flow.parse", ["source": after]))
            let positions = Dictionary(graph.nodes.map { ($0.id, $0.pos) }, uniquingKeysWith: { first, _ in first })
            for i in next.nodes.indices {
                if let pos = positions[next.nodes[i].id] { next.nodes[i].pos = pos }
            }
            graph = next
            undo = []
            redo = []
            committed = after
            updateTrace()
            canvas.reload()
            inspector.refresh()
            problem(savedDiagnostic)
            list.reload()
        } catch {
            saveFailure = "Could not save the form. " + error.localizedDescription
            problem(nil)
            offerRecovery(formSource: after)
            throw error
        }
    }

    private func metadata(_ source: String, _ key: String, _ value: Any) throws -> String {
        guard let result = try Core.checked("flow.metadata", ["source": source, "key": key, "value": value]) as? String
        else {
            throw DocumentError(message: "Edit this workflow setting in Lua.")
        }
        return result
    }

    @discardableResult
    private func edit(_ p: String, _ key: String, _ value: Any) -> Bool {
        guard finishDocument(), p != path || savedDiagnostic == nil else { return false }
        do {
            let doc = try currentSnapshot(p)
            let source = try metadata(doc.source, key, value)
            let result = try save(["path": p, "source": source, "revision": doc.revision])
            list.reload()
            guard p == path else { return true }
            revision = result.revision
            savedDiagnostic = result.diagnostic
            graph.meta = Graph(Core.dict("flow.parse", ["source": source])).meta
            committed = source
            updateTrace()
            writing = true
            code.setSource(source)
            writing = false
            undo = []
            redo = []
            name = graph.meta.str("name").isEmpty ? (p as NSString).lastPathComponent : graph.meta.str("name")
            inspector.refresh()
            problem(savedDiagnostic)
            return true
        } catch {
            problem(error.localizedDescription)
            return false
        }
    }

    func editMetadata(_ key: String, _ value: String) -> Bool {
        guard let path else { return false }
        return edit(path, key, value)
    }

    func renameFlow(_ p: String) {
        let old = list.flows.first { $0.str("path") == p }?.str("name") ?? ""
        ask("Rename Workflow", old, "Rename") { [weak self] name in self?.edit(p, "name", name) }
    }

    func duplicateFlow(_ p: String) {
        guard finishDocument(), p != path || savedDiagnostic == nil else { return }
        do {
            let doc = try currentSnapshot(p)
            guard let parsed = try Core.checked("flow.parse", ["source": doc.source]) as? [String: Any] else {
                throw DocumentError(message: "Zwei could not read the workflow graph.")
            }
            let g = Graph(parsed)
            let base =
                g.meta.str("name").isEmpty
                ? ((p as NSString).lastPathComponent as NSString).deletingPathExtension : g.meta.str("name")
            let source = try metadata(doc.source, "name", base + " Copy")
            let file = freePath(base + " copy")
            _ = try save(["path": file, "source": source, "revision": NSNull()])
            list.reload()
            load(file)
        } catch { problem(error.localizedDescription) }
    }

    func setEnabled(_ p: String, _ on: Bool) {
        edit(p, "disabled", !on)
    }

    func deleteFlow(_ p: String) {
        if p == path, !finishDocument() { return }
        let expected: String
        do { expected = try currentSnapshot(p).revision } catch {
            problem(error.localizedDescription)
            return
        }
        let name = list.flows.first { $0.str("path") == p }?.str("name") ?? "this workflow"
        let alert = NSAlert()
        alert.messageText = "Delete “\(name)”?"
        alert.informativeText = "The workflow file moves to the Trash."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] r in
            guard let self, r == .alertFirstButtonReturn else { return }
            if p == self.path, !self.finishDocument() { return }
            do {
                guard try self.currentSnapshot(p).revision == expected else {
                    throw DocumentError(message: "This workflow changed. Review the new version before deleting it.")
                }
                try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil)
            } catch {
                self.problem(error.localizedDescription)
                return
            }
            Core.call("flow.reload", ["path": p])
            self.list.reload()
            guard p == self.path else { return }
            self.discardDocument()
            if let first = self.list.flows.first { self.load(first.str("path")) }
        }
    }

    func placeholder() {
        let empty = graph.nodes.isEmpty && graph.code.isEmpty
        let s: StageModel.State = path == nil ? (list.rows.isEmpty ? .noFlows : .noSelection) : empty ? .blank : .none
        stage.setEmpty(s)
        updatePanes()
    }

    @objc func browseTemplates() {
        guard let templates = Core.call("flow.templates") as? [[String: Any]], !templates.isEmpty else {
            problem("Could not load workflow templates. Reopen Templates to retry.")
            return
        }
        let items = templates.map {
            Template(id: $0.str("id"), name: $0.str("name"), icon: $0.str("icon"), summary: $0.str("summary"))
        }
        let sheet = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 540), styleMask: [.titled, .fullSizeContentView],
            backing: .buffered, defer: false)
        sheet.titlebarAppearsTransparent = true
        sheet.contentViewController = NSHostingController(
            rootView: TemplateGallery(items: items) { [weak self, weak sheet] id in
                guard let self else { return }
                if let sheet { self.window.endSheet(sheet) }
                guard let id, self.finishDocument() else { return }
                if id.isEmpty {
                    DispatchQueue.main.async { self.newFlow() }
                    return
                }
                do {
                    let r = try Core.checked("flow.create", ["id": id]) as? [String: Any]
                    guard let p = r?["path"] as? String else {
                        throw DocumentError(message: r?["error"] as? String ?? "Could not create this workflow.")
                    }
                    self.list.reload()
                    self.load(p)
                } catch { NSAlert(error: error).beginSheetModal(for: self.window) }
            })
        window.beginSheet(sheet)
    }

    func exportFlow(_ p: String) {
        if p == path, !finishDocument() { return }
        do {
            let doc = try currentSnapshot(p)
            saveFailure = nil
            problem(savedDiagnostic)
            exportSnapshot(Data(doc.source.utf8), from: p)
        } catch {
            saveFailure = "Could not export workflow. " + error.localizedDescription
            problem(nil)
            if p == path { offerRecovery() }
        }
    }

    private func exportSnapshot(_ data: Data, from p: String, draft: Bool = false, form: Bool = false) {
        let panel = NSSavePanel()
        let source = URL(fileURLWithPath: p)
        panel.nameFieldStringValue =
            draft ? source.deletingPathExtension().lastPathComponent + "-draft.lua" : source.lastPathComponent
        panel.message =
            draft ? "Save a copy of the unsaved Lua draft." : "Export the workflow as a Lua file you can share."
        if form {
            panel.nameFieldStringValue = source.deletingPathExtension().lastPathComponent + "-form.json"
            panel.message = "Save the unsaved form tree separately from the Lua source."
        }
        panel.beginSheetModal(for: window) { r in
            guard r == .OK, let url = panel.url else { return }
            do {
                if draft, Self.sameFile(source, url) {
                    throw DocumentError(message: "Choose a different file for the draft copy.")
                }
                try Self.export(data, from: source, to: url)
            } catch { NSAlert(error: error).runModal() }
        }
    }

    private static func sameFile(_ a: URL, _ b: URL) -> Bool {
        let a = a.standardizedFileURL.resolvingSymlinksInPath()
        let b = b.standardizedFileURL.resolvingSymlinksInPath()
        if a == b { return true }
        let keys: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let lhs = (try? a.resourceValues(forKeys: keys))?.fileResourceIdentifier as? NSObject,
            let rhs = (try? b.resourceValues(forKeys: keys))?.fileResourceIdentifier as? NSObject
        else { return false }
        return lhs.isEqual(rhs)
    }

    private static func export(_ data: Data, from source: URL, to destination: URL) throws {
        if !sameFile(source, destination) { try data.write(to: destination, options: .atomic) }
    }

    func showCode(_ raw: String, occurrence: Int = 0) {
        if !mode.isSelected(forSegment: 1) {
            mode.setSelected(true, forSegment: 1)
            modeChanged()
        }
        let source = code.string as NSString
        var offset = 0
        for index in 0...occurrence {
            let at = source.range(
                of: raw, options: [], range: NSRange(location: offset, length: source.length - offset))
            guard at.location != NSNotFound else { break }
            if index == occurrence { code.reveal(line: code.line(of: at.location) + 1) }
            offset = NSMaxRange(at)
        }
        window.makeFirstResponder(code)
    }

    @objc func fit() { canvas.fit(animated: true) }
    @objc func layout() { autoLayout() }

    func windowShouldClose(_ sender: NSWindow) -> Bool { finishDocument() }

    func windowDidResignKey(_ notification: Notification) {
        BlockTip.shared.hide()
        canvas.cancelWireDrag()
        canvas.cancelNodeDrag()
        canvas.stopAnimation()
        toolbox.cancelQuickAdd()
    }

    func applyTheme() {
        backdrop.apply(Theme.current)
        canvas.needsDisplay = true
    }

    func windowWillClose(_ notification: Notification) {
        BlockTip.shared.hide()
        canvas.cancelWireDrag()
        canvas.cancelNodeDrag()
        canvas.stopAnimation()
        canvas.resetTrace()
        designer.stopPreview()
        toolbox.cancelQuickAdd()
        for pane in [toolsPane, detailsPane] {
            pane.stopDrag()
            pane.setAvailable(false)
        }
        Core.call("flow.trace", ["on": false])
    }
}

extension FlowEditor: NSToolbarDelegate {
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, .init("new"), .init("layout"), .init("fit"),
            .init("panes"), .init("mode"), .init("run"),
        ]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        func button(_ symbol: String, _ label: String, _ action: Selector) {
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            item.label = label
            item.toolTip = label
            item.target = self
            item.action = action
            item.isBordered = true
        }
        switch id.rawValue {
        case "panes":
            let m = NSMenuToolbarItem(itemIdentifier: id)
            m.image = NSImage(systemSymbolName: "rectangle.split.3x1", accessibilityDescription: "Editor Panes")
            m.label = "Editor Panes"
            m.toolTip = "Dock, float or hide editor panes"
            m.menu = NSMenu()
            m.menu.delegate = self
            return m
        case "new":
            let m = NSMenuToolbarItem(itemIdentifier: id)
            m.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New Workflow")
            m.label = "New Workflow"
            m.toolTip = "New Workflow"
            m.target = self
            m.action = #selector(newFlow)
            let menu = NSMenu()
            menu.addItem(withTitle: "New Workflow…", action: #selector(newFlow), keyEquivalent: "").target = self
            menu.addItem(withTitle: "New from Template…", action: #selector(browseTemplates), keyEquivalent: "")
                .target = self
            menu.addItem(withTitle: "New Form Workflow…", action: #selector(newFormWorkflow), keyEquivalent: "")
                .target = self
            menu.items[0].image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
            menu.items[1].image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
            menu.items[2].image = NSImage(
                systemSymbolName: "rectangle.and.pencil.and.ellipsis", accessibilityDescription: nil)
            m.menu = menu
            return m
        case "run":
            button("play.fill", "Run", #selector(run))
            item.style = .prominent
        case "fit": button("arrow.up.left.and.arrow.down.right", "Zoom to Fit", #selector(fit))
        case "layout": button("rectangle.3.group", "Tidy Up", #selector(layout))
        case "mode":
            item.view = mode
            item.label = "View"
        default: return nil
        }
        return item
    }
}

extension FlowEditor: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for pane in [toolsPane, detailsPane] {
            let item = menu.addItem(withTitle: pane.title, action: nil, keyEquivalent: "")
            item.submenu = pane.menu
        }
    }
}
