import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct DesignDrag: Codable, Transferable {
    let token: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "net.computatorium.zwei.design-item"))
    }
}

private enum DesignValue: Codable, Equatable {
    case bool(Bool), number(Double), string(String), list([String])

    init(from decoder: Decoder) throws {
        let v = try decoder.singleValueContainer()
        if let x = try? v.decode(Bool.self) {
            self = .bool(x)
        } else if let x = try? v.decode(Double.self) {
            self = .number(x)
        } else if let x = try? v.decode(String.self) {
            self = .string(x)
        } else {
            self = .list(try v.decode([String].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var v = encoder.singleValueContainer()
        switch self {
        case let .bool(x): try v.encode(x)
        case let .number(x): try v.encode(x)
        case let .string(x): try v.encode(x)
        case let .list(x): try v.encode(x)
        }
    }

    var string: String {
        if case let .string(v) = self { return v }
        return ""
    }
    var number: Double {
        if case let .number(v) = self { return v }
        return 0
    }
    var bool: Bool {
        if case let .bool(v) = self { return v }
        return false
    }
    var list: [String] {
        if case let .list(v) = self { return v }
        return []
    }
}

private struct DesignNode: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var kind: String
    var props: [String: DesignValue] = [:]
    var children: [Self] = []

    func find(_ id: String) -> Self? {
        self.id == id ? self : children.lazy.compactMap { $0.find(id) }.first
    }

    func parent(of id: String) -> (node: Self, index: Int)? {
        if let i = children.firstIndex(where: { $0.id == id }) { return (self, i) }
        return children.lazy.compactMap { $0.parent(of: id) }.first
    }

    @discardableResult
    mutating func edit(_ id: String, _ update: (inout Self) -> Void) -> Bool {
        if self.id == id {
            update(&self)
            return true
        }
        for i in children.indices {
            if children[i].edit(id, update) { return true }
        }
        return false
    }

    mutating func remove(_ id: String) -> Self? {
        if let i = children.firstIndex(where: { $0.id == id }) { return children.remove(at: i) }
        for i in children.indices {
            if let node = children[i].remove(id) { return node }
        }
        return nil
    }

    func duplicate() -> Self { Self(kind: kind, props: props, children: children.map { $0.duplicate() }) }

    func json() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(self)) as? [String: Any] ?? [:]
    }

    static func read(_ source: String) throws -> Self? { try document(source).tree }

    static func document(_ source: String) throws -> (tree: Self?, empty: Bool) {
        let reply = try Core.checked("designer.read", ["source": source]) as? [String: Any] ?? [:]
        if let message = reply["error"] as? String { throw DesignError(message) }
        guard let tree = reply["tree"] as? [String: Any] else { return (nil, reply.bool("empty")) }
        return (try JSONDecoder().decode(Self.self, from: JSONSerialization.data(withJSONObject: tree)), false)
    }
}

private struct DesignError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private struct DesignProperty: Decodable, Identifiable {
    var id: String { key }
    let key: String
    let title: String
    let type: String
    let choices: [String]?
    let hint: String?
    let min: Double?
    let max: Double?
    let defaultValue: DesignValue?

    enum CodingKeys: String, CodingKey {
        case key, title, type, choices, hint, min, max
        case defaultValue = "default"
    }
}

private struct DesignComponent: Decodable, Identifiable {
    var id: String { kind }
    let kind: String
    let title: String
    let group: String
    let icon: String
    let container: Bool
    let properties: [DesignProperty]
}

final class WorkflowDesigner {
    private let model: DesignerModel
    private let dirtyChanged: (Bool) -> Void
    lazy var view: NSView = {
        let host = NSHostingView(rootView: DesignerWorkspace(model: model, dirtyChanged: dirtyChanged))
        host.sizingOptions = []
        return host
    }()

    init(
        source: @escaping () -> String, write: @escaping (String, String) throws -> Void,
        create: @escaping () -> Void, export: @escaping () -> Void, exportDraft: @escaping () -> Void,
        dirtyChanged: @escaping (Bool) -> Void
    ) {
        model = DesignerModel(source: source, write: write, create: create, export: export, exportDraft: exportDraft)
        self.dirtyChanged = dirtyChanged
    }

    var isDirty: Bool { model.dirty }

    func load(_ path: String?, reset: Bool = false) { model.load(path, reset: reset) }
    func show() { model.refresh() }
    func stopPreview() { model.stopPreview() }
    func problem(_ message: String?) { if model.documentError != message { model.documentError = message } }
    func draft() throws -> Data? {
        guard model.dirty, let tree = model.tree else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(tree)
    }
    static func starter(_ name: String = "Details") throws -> [String: Any] {
        guard let reply = try Core.checked("designer.read", ["starter": true, "name": name]) as? [String: Any],
            let tree = reply["tree"] as? [String: Any]
        else {
            throw DesignError("Could not initialize the form.")
        }
        return tree
    }
    func finishEditing() -> Bool { !model.dirty || model.save() }

    static func scaffold(name: String) throws -> String {
        let args: [String: Any] = ["source": "", "tree": try starter(name), "scaffold": true, "name": name]
        let reply = try Core.checked("designer.write", args) as? [String: Any] ?? [:]
        guard let source = reply["source"] as? String else {
            throw DesignError(reply["error"] as? String ?? "Could not create the form workflow.")
        }
        return source
    }
}

private final class DesignerModel: ObservableObject {
    struct Row: Identifiable {
        var id: String { node.id }
        let node: DesignNode
        let depth: Int
    }

    @Published private(set) var tree: DesignNode?
    @Published private(set) var catalog: [DesignComponent] = []
    @Published private(set) var error: String?
    @Published private(set) var status = ""
    @Published private(set) var empty = false
    @Published var selected: String?
    @Published var collapsed = Set<String>()
    @Published private var saved: DesignNode?
    @Published private var history: [DesignNode] = []
    @Published private var recovered: [DesignNode] = []
    private var path: String?
    private var previewTimer: Timer?
    private let source: () -> String
    private let write: (String, String) throws -> Void
    let create: () -> Void
    private let export: () -> Void
    let exportDraft: () -> Void

    init(
        source: @escaping () -> String, write: @escaping (String, String) throws -> Void,
        create: @escaping () -> Void, export: @escaping () -> Void, exportDraft: @escaping () -> Void
    ) {
        self.source = source
        self.write = write
        self.create = create
        self.export = export
        self.exportDraft = exportDraft
    }

    deinit { previewTimer?.invalidate() }

    func stopPreview() {
        previewTimer?.invalidate()
        previewTimer = nil
    }

    func initialize() {
        do {
            let data = try JSONSerialization.data(withJSONObject: WorkflowDesigner.starter())
            tree = try JSONDecoder().decode(DesignNode.self, from: data)
            selected = tree?.id
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    @Published var documentError: String?

    private func show(_ problem: Error) {
        let message = problem.localizedDescription
        guard let id = message.split(separator: ":", maxSplits: 1).first.map(String.init),
            let node = tree?.find(id)
        else {
            error = message
            return
        }
        selected = id
        var parent = tree?.parent(of: id)
        while let p = parent {
            collapsed.remove(p.node.id)
            parent = tree?.parent(of: p.node.id)
        }
        error = title(node) + message.dropFirst(id.count)
    }

    var dirty: Bool { tree != saved }
    var canUndo: Bool { !history.isEmpty }
    var canRedo: Bool { !recovered.isEmpty }
    var picked: DesignNode? { selected.flatMap { tree?.find($0) } }

    func component(_ kind: String) -> DesignComponent? { catalog.first { $0.kind == kind } }

    func title(_ node: DesignNode) -> String {
        for key in ["label", "title", "text"] {
            if let text = node.props[key]?.string, !text.isEmpty { return text }
        }
        return component(node.kind)?.title ?? node.kind
    }

    func value(_ key: String, of node: DesignNode) -> DesignValue? {
        node.props[key] ?? component(node.kind)?.properties.first { $0.key == key }?.defaultValue
    }

    var rows: [Row] {
        func visit(_ node: DesignNode, depth: Int) -> [Row] {
            [Row(node: node, depth: depth)]
                + (collapsed.contains(node.id) ? [] : node.children.flatMap { visit($0, depth: depth + 1) })
        }
        return tree.map { visit($0, depth: 0) } ?? []
    }

    func load(_ path: String?, reset: Bool = false) {
        if reset || self.path != path {
            self.path = path
            empty = false
            tree = nil
            saved = nil
            history = []
            recovered = []
            selected = nil
            collapsed = []
            status = ""
            error = nil
            previewTimer?.invalidate()
        }
        refresh()
    }

    func refresh() {
        guard path != nil, !dirty else { return }
        do {
            if catalog.isEmpty {
                guard let raw = try Core.checked("designer.catalog") as? [[String: Any]], !raw.isEmpty else {
                    throw DesignError("Could not load form components.")
                }
                catalog = try JSONDecoder().decode(
                    [DesignComponent].self, from: JSONSerialization.data(withJSONObject: raw))
            }
            let doc = try DesignNode.document(source())
            let current = doc.tree
            empty = doc.empty
            if tree != current {
                tree = current
                saved = current
                selected = current?.id
                history = []
                recovered = []
            }
            error = nil
        } catch {
            tree = nil
            saved = nil
            empty = false
            selected = nil
            history = []
            recovered = []
            self.error = error.localizedDescription
        }
    }

    private func update(_ edit: (inout DesignNode) -> Void) {
        guard let tree else { return }
        var next = tree
        edit(&next)
        guard next != tree else { return }
        history.append(tree)
        if history.count > 100 { history.removeFirst() }
        recovered = []
        self.tree = next
        error = nil
        if let selected, next.find(selected) == nil { self.selected = next.id }
    }

    func set(_ key: String, value: DesignValue?, on node: DesignNode) {
        update { root in
            root.edit(node.id) { component in
                if key == "choices", let choices = value?.list, let previous = component.props["value"]?.string,
                    !choices.contains(previous), let old = component.props["choices"]?.list.firstIndex(of: previous)
                {
                    component.props["value"] = (choices[safe: old] ?? choices.first).map(DesignValue.string)
                }
                component.props[key] = value
            }
        }
    }

    private func insertion(at id: String) -> (parent: String, index: Int)? {
        guard let tree, let target = tree.find(id) else { return nil }
        if component(target.kind)?.container == true { return (id, target.children.count) }
        return tree.parent(of: id).map { ($0.node.id, $0.index + 1) }
    }

    func add(_ kind: String, at id: String? = nil) {
        guard let tree, component(kind) != nil, let slot = insertion(at: id ?? selected ?? tree.id) else { return }
        var node = DesignNode(kind: kind)
        if kind == "button" { node.props["on_click"] = .string("submit") }
        if kind == "field" { node.props["on_submit"] = .string("submit") }
        update { $0.edit(slot.parent) { $0.children.insert(node, at: slot.index) } }
        collapsed.remove(slot.parent)
        selected = node.id
    }

    func duplicate(_ id: String) {
        guard let tree, let original = tree.find(id), let p = tree.parent(of: id) else { return }
        let copy = original.duplicate()
        update { $0.edit(p.node.id) { $0.children.insert(copy, at: p.index + 1) } }
        selected = copy.id
    }

    func delete(_ id: String) {
        guard let p = tree?.parent(of: id) else { return }
        update { _ = $0.remove(id) }
        selected = p.node.id
    }

    func canStep(_ id: String, _ delta: Int) -> Bool {
        guard let p = tree?.parent(of: id) else { return false }
        return p.node.children.indices.contains(p.index + delta)
    }

    func step(_ id: String, _ delta: Int) {
        guard let p = tree?.parent(of: id), canStep(id, delta) else { return }
        update {
            $0.edit(p.node.id) {
                let node = $0.children.remove(at: p.index)
                $0.children.insert(node, at: p.index + delta)
            }
        }
    }

    func nestTarget(_ id: String) -> DesignNode? {
        guard let p = tree?.parent(of: id), p.index > 0 else { return nil }
        let prior = p.node.children[p.index - 1]
        return component(prior.kind)?.container == true ? prior : nil
    }

    func outerTarget(_ id: String) -> (node: DesignNode, index: Int)? {
        tree?.parent(of: id).flatMap { tree?.parent(of: $0.node.id) }
    }

    @discardableResult
    func move(_ id: String, to parent: String, index: Int) -> Bool {
        guard let tree, let p = tree.parent(of: id), let node = tree.find(id), node.find(parent) == nil,
            let destination = tree.find(parent), component(destination.kind)?.container == true
        else { return false }
        let position = p.node.id == parent && p.index < index ? index - 1 : index
        update { draft in
            guard let moving = draft.remove(id) else { return }
            draft.edit(parent) { $0.children.insert(moving, at: min(max(0, position), $0.children.count)) }
        }
        collapsed.remove(parent)
        selected = id
        return true
    }

    func drop(_ token: String, on target: String) -> Bool {
        guard let slot = insertion(at: target) else { return false }
        if token.hasPrefix("zwei.component:") {
            let kind = String(token.dropFirst("zwei.component:".count))
            guard component(kind) != nil else { return false }
            add(kind, at: target)
            return true
        }
        guard token.hasPrefix("zwei.node:") else { return false }
        let id = String(token.dropFirst("zwei.node:".count))
        return id != target && move(id, to: slot.parent, index: slot.index)
    }

    func undo() {
        guard let current = tree, let previous = history.popLast() else { return }
        recovered.append(current)
        tree = previous
        if let selected, previous.find(selected) == nil { self.selected = previous.id }
    }

    func redo() {
        guard let current = tree, let next = recovered.popLast() else { return }
        history.append(current)
        tree = next
        if let selected, next.find(selected) == nil { self.selected = next.id }
    }

    func revert() {
        tree = saved
        selected = saved?.id
        history = []
        recovered = []
        error = nil
        refresh()
    }

    @discardableResult
    func save() -> Bool {
        guard let tree, dirty else { return true }
        let previous = source()
        do {
            guard try DesignNode.read(previous) == saved else {
                throw DesignError("The design changed in Lua. Revert the draft to reload it.")
            }
            let reply =
                try Core.checked("designer.write", ["source": previous, "tree": try tree.json()]) as? [String: Any]
                ?? [:]
            guard let updated = reply["source"] as? String else {
                throw DesignError(reply["error"] as? String ?? "Could not save the design.")
            }
            try write(previous, updated)
            saved = tree
            error = nil
            return true
        } catch {
            show(error)
            return false
        }
    }

    func exportSource() { if save() { export() } }

    func preview() {
        guard let tree else { return }
        do {
            let reply = try Core.checked("designer.preview", ["tree": try tree.json()]) as? [String: Any] ?? [:]
            guard reply.bool("opened"), reply.int("app") > 0 else {
                throw DesignError(reply["error"] as? String ?? "Could not open the preview.")
            }
            status = ""
            error = nil
            previewTimer?.invalidate()
            let app = reply.int("app")
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] timer in
                guard let self else {
                    timer.invalidate()
                    return
                }
                let result = Core.dict("designer.result", ["app": app])
                switch result.str("status") {
                case "open": return
                case "submitted":
                    let count = result.dict("values").count
                    self.status = count == 1 ? "Preview submitted 1 value" : "Preview submitted \(count) values"
                case "cancelled": self.status = "Preview cancelled"
                default: self.status = ""
                }
                timer.invalidate()
            }
            RunLoop.main.add(timer, forMode: .common)
            previewTimer = timer
        } catch { show(error) }
    }
}

private struct DesignerWorkspace: View {
    @ObservedObject var model: DesignerModel
    let dirtyChanged: (Bool) -> Void
    @State private var search = ""
    @State private var detail: Pane = .preview

    private enum Pane { case components, preview, inspector }

    private var palette: [DesignComponent] {
        model.catalog.filter { item in
            search.isEmpty
                || [item.title, item.group, item.kind].contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        Group {
            if let root = model.tree {
                VStack(spacing: 0) {
                    toolbar
                    Divider()
                    GeometryReader { geometry in
                        if geometry.size.width >= 680 {
                            HSplitView {
                                navigator.frame(minWidth: 150, idealWidth: 170, maxWidth: 230)
                                preview(root).frame(minWidth: 200)
                                inspector.frame(minWidth: 220, idealWidth: 240, maxWidth: 310)
                            }
                        } else if geometry.size.width >= 450 {
                            HSplitView {
                                navigator.frame(minWidth: 140, idealWidth: 160, maxWidth: 200)
                                compactDetail(root, showComponents: false).frame(minWidth: 230)
                            }
                        } else {
                            compactDetail(root, showComponents: true)
                        }
                    }
                    if let error = model.error {
                        banner(error, failed: true)
                    } else if let problem = model.documentError {
                        banner(problem, failed: true)
                    } else if !model.status.isEmpty {
                        banner(model.status, failed: false)
                    }
                }
            } else {
                ContentUnavailableView {
                    Label(
                        model.error == nil ? "No Designed Form" : "Form Unavailable",
                        systemImage: "rectangle.and.pencil.and.ellipsis")
                } description: {
                    Text(
                        model.error ?? model.documentError
                            ?? (model.empty
                                ? "Start with a text field and Submit and Cancel buttons."
                                : "Add a Designed Form block in Graph or create a form workflow."))
                } actions: {
                    if model.empty {
                        Button("Initialize Form", action: model.initialize).buttonStyle(.borderedProminent)
                    } else if model.error != nil {
                        Button("Retry", action: model.refresh)
                    }
                    Button("New Form Workflow…", action: model.create)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: model.dirty) { _, value in dirtyChanged(value) }
    }

    private func preview(_ root: DesignNode) -> some View {
        ScrollView([.vertical, .horizontal]) {
            DesignerComponentPreview(node: root, model: model)
                .frame(idealWidth: root.props["width"]?.number ?? 480, alignment: .leading)
                .padding(16)
                .frame(minWidth: 150, maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func compactDetail(_ root: DesignNode, showComponents: Bool) -> some View {
        let selected = !showComponents && detail == .components ? Pane.preview : detail
        return VStack(spacing: 0) {
            Picker("Design Pane", selection: Binding(get: { selected }, set: { detail = $0 })) {
                if showComponents { Text("Components").tag(Pane.components) }
                Text("Preview").tag(Pane.preview)
                Text("Inspector").tag(Pane.inspector)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(6)
            Divider()
            switch selected {
            case .components: navigator
            case .preview: preview(root)
            case .inspector: inspector
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var toolbar: some View {
        HStack(spacing: 7) {
            Button("Undo", systemImage: "arrow.uturn.backward", action: model.undo)
                .labelStyle(.iconOnly)
                .keyboardShortcut("z", modifiers: .command).disabled(!model.canUndo)
            Button("Redo", systemImage: "arrow.uturn.forward", action: model.redo)
                .labelStyle(.iconOnly)
                .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo)
            Spacer()
            Button("Preview", systemImage: "play.rectangle", action: model.preview)
            Menu {
                Button("Export Lua…", systemImage: "square.and.arrow.up", action: model.exportSource)
                Button("Save Form Draft as JSON…", systemImage: "doc.badge.arrow.up", action: model.exportDraft)
                    .disabled(!model.dirty)
                Button("Revert Unsaved Changes", systemImage: "arrow.counterclockwise", action: model.revert)
                    .disabled(!model.dirty)
            } label: {
                Label("Design Actions", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            Button("Save Design") { _ = model.save() }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent).disabled(!model.dirty)
        }
        .lineLimit(1).controlSize(.small).padding(.horizontal, 10).padding(.vertical, 7)
    }

    private var navigator: some View {
        VSplitView {
            List(selection: $model.selected) {
                Section("Hierarchy") {
                    ForEach(model.rows) { row in hierarchy(row) }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .onDeleteCommand { if let id = model.selected { model.delete(id) } }
            .frame(minHeight: 115)
            VStack(spacing: 0) {
                SearchField(text: $search, prompt: "Search Components")
                    .padding(.horizontal, 10).padding(.vertical, 8)
                List {
                    ForEach(Set(palette.map(\.group)).sorted(), id: \.self) { group in
                        Section(group) {
                            ForEach(palette.filter { $0.group == group }) { item in
                                Button {
                                    model.add(item.kind)
                                } label: {
                                    Label(item.title, systemImage: item.icon)
                                }
                                .buttonStyle(.plain)
                                .draggable(DesignDrag(token: "zwei.component:" + item.kind))
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
            }
            .frame(minHeight: 110)
        }
    }

    private func hierarchy(_ row: DesignerModel.Row) -> some View {
        let node = row.node
        let closed = model.collapsed.contains(node.id)
        return HStack(spacing: 4) {
            if !node.children.isEmpty {
                Button {
                    if closed { model.collapsed.remove(node.id) } else { model.collapsed.insert(node.id) }
                } label: {
                    Image(systemName: closed ? "chevron.right" : "chevron.down").font(.caption2).frame(width: 11)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(closed ? "Expand" : "Collapse")
            } else {
                Color.clear.frame(width: 11, height: 1)
            }
            Label(model.title(node), systemImage: model.component(node.kind)?.icon ?? "square.dashed")
                .lineLimit(1)
        }
        .padding(.leading, CGFloat(row.depth) * 12)
        .tag(node.id)
        .draggable(DesignDrag(token: "zwei.node:" + node.id))
        .dropDestination(for: DesignDrag.self) { (values: [DesignDrag], _: CGPoint) -> Bool in
            values.first.map { model.drop($0.token, on: node.id) } ?? false
        }
        .contextMenu {
            Button("Move Up", systemImage: "arrow.up") { model.step(node.id, -1) }.disabled(!model.canStep(node.id, -1))
            Button("Move Down", systemImage: "arrow.down") { model.step(node.id, 1) }.disabled(
                !model.canStep(node.id, 1))
            Button("Nest Under Previous", systemImage: "arrow.turn.down.right") {
                if let p = model.nestTarget(node.id) { model.move(node.id, to: p.id, index: p.children.count) }
            }
            .disabled(model.nestTarget(node.id) == nil)
            Button("Move Out", systemImage: "arrow.turn.up.left") {
                if let p = model.outerTarget(node.id) { model.move(node.id, to: p.node.id, index: p.index + 1) }
            }
            .disabled(model.outerTarget(node.id) == nil)
            Divider()
            Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicate(node.id) }.disabled(
                row.depth == 0)
            Button("Delete", systemImage: "trash", role: .destructive) { model.delete(node.id) }.disabled(
                row.depth == 0)
        }
    }

    @ViewBuilder private var inspector: some View {
        if let node = model.picked, let definition = model.component(node.kind) {
            Form {
                Section(definition.title) {
                    ForEach(
                        definition.properties.filter {
                            !$0.key.hasPrefix("on_")
                                && (node.id == model.tree?.id || !["width", "height", "title"].contains($0.key))
                        }
                    ) { property in
                        edit(property, node)
                    }
                    if definition.properties.isEmpty { Text("No editable properties").foregroundStyle(.secondary) }
                }
                let events = definition.properties.filter { $0.key.hasPrefix("on_") }
                if !events.isEmpty { Section("Events") { ForEach(events) { property in edit(property, node) } } }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        } else {
            ContentUnavailableView("No Component Selected", systemImage: "square.dashed")
        }
    }

    @ViewBuilder private func edit(_ property: DesignProperty, _ node: DesignNode) -> some View {
        let read = { model.value(property.key, of: model.tree?.find(node.id) ?? node) }
        let write = { (value: DesignValue) in model.set(property.key, value: value, on: node) }
        if property.key == "value", let choices = model.value("choices", of: node)?.list, !choices.isEmpty {
            Picker(
                property.title, selection: Binding(get: { read()?.string ?? choices[0] }, set: { write(.string($0)) })
            ) {
                ForEach(choices.indices, id: \.self) { i in Text(choices[i]).tag(choices[i]) }
            }
        } else {
            propertyEditor(property, node, read: read, write: write)
        }
    }

    @ViewBuilder private func propertyEditor(
        _ property: DesignProperty, _ node: DesignNode,
        read: @escaping () -> DesignValue?, write: @escaping (DesignValue) -> Void
    ) -> some View {
        switch property.type {
        case "bool":
            Toggle(property.title, isOn: Binding(get: { read()?.bool ?? false }, set: { write(.bool($0)) }))
        case "enum":
            Picker(
                property.title,
                selection: Binding(
                    get: { read()?.string ?? property.choices?.first ?? "" },
                    set: { write(.string($0)) })
            ) {
                ForEach(property.choices ?? [], id: \.self) { Text($0.capitalized).tag($0) }
            }
        case "number":
            let style = FloatingPointFormatStyle<Double>.number.grouping(.never)
            DesignerPropertyField(title: property.title, value: read()?.number.formatted(style) ?? "") { text in
                if text.isEmpty {
                    model.set(property.key, value: nil, on: node)
                    return true
                }
                guard let n = Double(text) ?? (try? Double(text, format: style)), n.isFinite else { return false }
                write(.number(min(property.max ?? .infinity, max(property.min ?? -.infinity, n))))
                return true
            }
            .id(node.id + ":" + property.key)
        case "list":
            let items = read()?.list ?? []
            VStack(alignment: .leading) {
                Text(property.title).font(.caption).foregroundStyle(.secondary)
                ForEach(items.indices, id: \.self) { i in
                    HStack {
                        TextField(
                            "Choice",
                            text: Binding(
                                get: { read()?.list[safe: i] ?? "" },
                                set: { text in
                                    guard var values = read()?.list, values.indices.contains(i) else { return }
                                    values[i] = text
                                    write(.list(values))
                                }))
                        Button("Remove Choice", systemImage: "minus.circle") {
                            var values = items
                            values.remove(at: i)
                            write(.list(values))
                        }.labelStyle(.iconOnly).buttonStyle(.borderless).disabled(items.count == 1)
                    }
                }
                Button("Add Choice", systemImage: "plus") { write(.list(items + [""])) }
                    .disabled(items.count >= 100)
            }
        default:
            TextField(
                property.title, text: Binding(get: { read()?.string ?? "" }, set: { write(.string($0)) }),
                prompt: property.hint.map { Text($0) })
        }
    }

    private func banner(_ text: String, failed: Bool) -> some View {
        Label(text, systemImage: failed ? "exclamationmark.triangle" : "checkmark.circle")
            .textSelection(.enabled)
            .font(.caption).foregroundStyle(failed ? Color.red : Color.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 7)
    }
}

private struct DesignerPropertyField: View {
    let title: String
    let value: String
    let commit: (String) -> Bool
    @State private var text = ""
    @FocusState private var editing: Bool

    var body: some View {
        TextField(title, text: $text)
            .focused($editing)
            .onAppear { text = value }
            .onChange(of: value) { _, _ in if !editing { text = value } }
            .onChange(of: text) { _, text in
                if editing && text != value { _ = commit(text) }
            }
            .onChange(of: editing) { _, focused in if !focused { finish() } }
            .onSubmit { finish() }
    }

    private func finish() {
        if text != value { _ = commit(text) }
        text = value
    }
}

private struct DesignerComponentPreview: View {
    let node: DesignNode
    @ObservedObject var model: DesignerModel
    var parent: Axis? = nil
    var fill = false

    private func value(_ key: String) -> DesignValue? { model.value(key, of: node) }
    private var title: String { model.title(node) }
    private var grows: Bool { node.kind == "spacer" || value("grow")?.bool == true }
    private var wide: Bool { parent == nil || fill || (grows && parent == .horizontal) }
    private var tall: Bool { grows && parent == .vertical }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if parent == nil, let heading = node.props["title"]?.string, !heading.isEmpty {
                Text(heading).font(.headline)
            }
            if value("hidden")?.bool == true {
                Label(title, systemImage: "eye.slash").font(.caption).foregroundStyle(.secondary)
            } else {
                content
                    .disabled(value("enabled")?.bool == false || value("editable")?.bool == false)
                    .opacity(value("opacity")?.number ?? 1)
                    .frame(
                        width: value("w").map { CGFloat($0.number) }, height: value("h").map { CGFloat($0.number) },
                        alignment: .leading)
            }
        }
        .padding(4)
        .frame(
            minWidth: 30, maxWidth: wide ? .infinity : nil, minHeight: 20, maxHeight: tall ? .infinity : nil,
            alignment: .leading
        )
        .background {
            if model.selected == node.id {
                RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.08))
            }
        }
        .overlay {
            if model.selected == node.id {
                RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 1).allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { model.selected = node.id }
        .dropDestination(for: DesignDrag.self) { (values: [DesignDrag], _: CGPoint) -> Bool in
            values.first.map { model.drop($0.token, on: node.id) } ?? false
        }
    }

    @ViewBuilder private func children(_ axis: Axis, fill: Bool = false) -> some View {
        if node.children.isEmpty {
            Text("Add a component").foregroundStyle(.secondary).font(.caption)
        } else {
            ForEach(node.children) { DesignerComponentPreview(node: $0, model: model, parent: axis, fill: fill) }
        }
    }

    private var fills: Bool { (value("align")?.string ?? "fill") == "fill" }

    @ViewBuilder private var content: some View {
        switch node.kind {
        case "col":
            VStack(alignment: .leading, spacing: value("gap")?.number ?? 8) { children(.vertical, fill: fills) }
                .padding(value("pad")?.number ?? 0)
        case "row":
            if value("wrap")?.bool == true {
                DesignerWrappedRow(
                    gap: value("gap")?.number ?? 8, equal: value("equal")?.bool ?? false,
                    buttons: node.children.allSatisfy { $0.kind == "button" }
                ) { children(.horizontal) }
                .padding(value("pad")?.number ?? 0)
            } else {
                HStack(spacing: value("gap")?.number ?? 8) { children(.horizontal) }.padding(value("pad")?.number ?? 0)
                    .fixedSize(horizontal: !wide, vertical: false)
            }
        case "card":
            GroupBox {
                if value("axis")?.string == "horizontal" {
                    HStack(spacing: value("gap")?.number ?? 6) { children(.horizontal) }.padding(
                        value("pad")?.number ?? 0)
                } else {
                    VStack(alignment: .leading, spacing: value("gap")?.number ?? 6) { children(.vertical, fill: fills) }
                        .padding(value("pad")?.number ?? 0)
                }
            }
        case "scroll":
            ScrollView { VStack(alignment: .leading, spacing: 6) { children(.vertical) } }.frame(
                minHeight: 48, maxHeight: 160)
        case "button": Button(title) {}.lineLimit(1).allowsHitTesting(false)
        case "toggle": Toggle(title, isOn: .constant(value("value")?.bool ?? false)).allowsHitTesting(false)
        case "field":
            VStack(alignment: .leading, spacing: 3) {
                if let label = value("label")?.string, !label.isEmpty { Text(label).font(.caption) }
                TextField(value("placeholder")?.string ?? "", text: .constant(value("value")?.string ?? ""))
                    .textFieldStyle(.roundedBorder)
            }.allowsHitTesting(false)
        case "editor":
            TextEditor(text: .constant(value("value")?.string ?? "")).frame(minWidth: 110, minHeight: 54)
                .allowsHitTesting(false)
        case "picker", "segmented":
            let options = value("options")?.list ?? value("choices")?.list ?? []
            let initial = value("value")?.string ?? ""
            let picker = Picker(
                title, selection: .constant(options.contains(initial) ? initial : (options.first ?? ""))
            ) {
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in Text(option).tag(option) }
            }
            if node.kind == "segmented" {
                picker.pickerStyle(.segmented).allowsHitTesting(false)
            } else {
                picker.allowsHitTesting(false)
            }
        case "slider":
            let lo = value("min")?.number ?? 0, hi = value("max")?.number ?? 1
            let val = value("value")?.number ?? lo
            let fraction = hi > lo ? max(0, min(1, (val - lo) / (hi - lo))) : 0
            Slider(value: .constant(fraction)) { Text(title) }.frame(minWidth: 90).allowsHitTesting(false)
        case "stepper":
            Stepper("\(title)  \((value("value")?.number ?? 0).formatted())", value: .constant(0)).allowsHitTesting(
                false)
        case "progress": ProgressView(value: value("value")?.number ?? 0).frame(minWidth: 90)
        case "divider": Divider().frame(minWidth: 70)
        case "spacer": Color.clear.frame(minWidth: 18, minHeight: 18)
        case "icon": Image(systemName: value("icon")?.string ?? "star").font(.system(size: value("size")?.number ?? 18))
        case "section":
            VStack(alignment: .leading, spacing: value("gap")?.number ?? 8) {
                Text(value("label")?.string ?? "").font(.headline)
                children(.vertical, fill: true)
            }
        case "duration":
            LabeledContent(
                title, value: Duration.seconds(value("value")?.number ?? 0).formatted(.time(pattern: .hourMinuteSecond))
            )
        case "color":
            HStack {
                let hex = value("value")?.string ?? "#808080"
                let rgb = Int(hex.dropFirst(), radix: 16) ?? 0
                Circle().fill(
                    Color(
                        red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255,
                        blue: Double(rgb & 255) / 255)
                ).frame(width: 16, height: 16)
                Text(hex).monospaced()
            }
        default:
            if model.component(node.kind)?.container == true {
                VStack(alignment: .leading, spacing: 6) { children(.vertical) }
            } else {
                Text(value("text")?.string ?? title)
            }
        }
    }
}

private struct DesignerWrappedRow: Layout {
    let gap: CGFloat
    let equal: Bool
    let buttons: Bool

    private func frames(_ subviews: Subviews, width: CGFloat?) -> [CGRect] {
        wrappedFrames(
            subviews.map { $0.sizeThatFits(.unspecified) }, width: width ?? .greatestFiniteMagnitude,
            gap: gap, equal: equal, sameHeight: buttons)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(subviews, width: proposal.width)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }
}
