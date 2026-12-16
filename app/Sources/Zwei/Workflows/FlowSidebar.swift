import AppKit
import SwiftUI

struct FlowRow: Identifiable, Equatable {
    let path: String
    let name: String
    let icon: String
    let off: Bool
    let broken: Bool
    let trigger: String
    let badge: String
    let symbol: String
    let date: Date
    var id: String { path }
}

struct FlowSection: Identifiable {
    let title: String
    let rows: [FlowRow]
    var id: String { title }
}

final class FlowList: ObservableObject {
    weak var editor: FlowEditor?
    var flows: [[String: Any]] = []
    @Published var rows: [FlowRow] = []
    @Published var selection: String?
    @Published var search = ""
    @Published var favs = UserDefaults.standard.stringArray(forKey: "zwei.flows.favs") ?? [] {
        didSet { UserDefaults.standard.set(favs, forKey: "zwei.flows.favs") }
    }
    @Published var group = UserDefaults.standard.object(forKey: "zwei.flows.group") as? Bool ?? true {
        didSet { UserDefaults.standard.set(group, forKey: "zwei.flows.group") }
    }
    @Published var sort = UserDefaults.standard.string(forKey: "zwei.flows.sort") ?? "name" {
        didSet { UserDefaults.standard.set(sort, forKey: "zwei.flows.sort") }
    }

    lazy var view: NSView = NSHostingView(rootView: FlowSidebar(list: self))

    func reload(changed path: String? = nil) {
        guard let current = Core.call("flow.list") as? [[String: Any]] else {
            editor?.problem("Could not load workflows. Reopen the editor to retry.")
            return
        }
        flows = current
        var next: [String: FlowRow] = [:]
        rows = flows.map { f in
            let p = f.str("path")
            if let path, path != p, let row = cache[p] {
                next[p] = row
                return row
            }
            let date =
                (try? FileManager.default.attributesOfItem(atPath: p)[.modificationDate] as? Date) ?? .distantPast
            let hit = cache[p].flatMap {
                $0.date == date && $0.name == f.str("name") && $0.icon == f.str("icon")
                    && $0.off == f.bool("disabled") && $0.broken == f.bool("broken") ? $0 : nil
            }
            let r = hit ?? row(f, date)
            next[p] = r
            return r
        }
        cache = next
        if let p = editor?.path { select(p) }
    }

    func select(_ path: String) { if selection != path { selection = path } }

    func pick(_ p: String?) {
        selection = p
        guard let p, p != editor?.path else { return }
        editor?.load(p)
    }

    func toggleFav(_ p: String) {
        if let i = favs.firstIndex(of: p) { favs.remove(at: i) } else { favs.append(p) }
    }

    private static let groups: [(String, [String])] = [
        ("Hotkeys", ["hotkey"]), ("Commands", ["command"]), ("Scheduled", ["schedule", "at"]),
        ("Events", ["event", "appevent"]),
        ("Clipboard", ["copied"]), ("Folder Actions", ["watch"]), ("Links", ["link"]),
    ]

    var sections: [FlowSection] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        var rs = rows.filter { q.isEmpty || $0.name.lowercased().contains(q) || $0.badge.lowercased().contains(q) }
        if sort == "date" {
            rs.sort { $0.date > $1.date }
        } else {
            rs.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        if !q.isEmpty { return rs.isEmpty ? [] : [FlowSection(title: "Results", rows: rs)] }
        let fav = favs.compactMap { cache[$0] }
        let favoritePaths = Set(favs)
        let rest = rs.filter { !favoritePaths.contains($0.path) }
        var out = fav.isEmpty ? [] : [FlowSection(title: "Favorites", rows: fav)]
        if group {
            for (title, kinds) in Self.groups {
                out.append(FlowSection(title: title, rows: rest.filter { kinds.contains($0.trigger) }))
            }
            let known = Set(Self.groups.flatMap(\.1))
            out.append(FlowSection(title: "Manual", rows: rest.filter { !known.contains($0.trigger) }))
        } else {
            out.append(FlowSection(title: sort == "date" ? "Recent" : "All Workflows", rows: rest))
        }
        return out.filter { !$0.rows.isEmpty }
    }

    private var cache: [String: FlowRow] = [:]

    func invalidate() { cache = [:] }

    private func row(_ f: [String: Any], _ date: Date) -> FlowRow {
        let p = f.str("path"), broken = f.bool("broken")
        let kinds = editor?.kinds ?? [:]
        let nodes = broken ? [] : Core.dict("flow.parse", ["path": p]).list("nodes")
        let trig = nodes.filter { kinds[$0.str("kind")]?.trigger == true }
        let k = trig.first.flatMap { kinds[$0.str("kind")] }
        var badge = trig.first.map { Self.badge($0, k) } ?? "Runs Manually"
        if trig.count > 1 { badge += " +\(trig.count - 1)" }
        return FlowRow(
            path: p, name: f.str("name"), icon: f.str("icon"), off: f.bool("disabled"), broken: broken,
            trigger: trig.first?.str("kind") ?? "start", badge: broken ? "Couldn’t load" : badge,
            symbol: broken ? "exclamationmark.triangle.fill" : k?.icon ?? "hand.tap", date: date)
    }

    static func badge(_ n: [String: Any], _ k: Kind?) -> String {
        let args = n.list("args")
        let pos = args.first { $0["key"] == nil }.flatMap { $0["value"] }.map { "\($0)" } ?? ""
        func key(_ s: String) -> String {
            args.first { $0.str("key") == s }.flatMap { $0["value"] }.map { "\($0)" } ?? ""
        }
        switch n.str("kind") {
        case "hotkey": return pos.isEmpty ? "No Shortcut" : Keys.display(pos)
        case "command": return "Command"
        case "schedule": return "Every " + (key("every").isEmpty ? "1h" : key("every"))
        case "at":
            let t = pos.isEmpty ? "09:00" : pos
            switch key("days") {
            case "weekdays": return "Weekdays at \(t)"
            case "weekends": return "Weekends at \(t)"
            default: return "Daily at \(t)"
            }
        case "event":
            if let p = k?.presets.first(where: { $0.list("args").first?["value"] as? String == pos }) {
                return p.str("title")
            }
            return pos.isEmpty ? "Event" : pos
        default: return k?.title ?? "Manual"
        }
    }
}

struct FlowSidebar: View {
    @ObservedObject var list: FlowList

    var body: some View {
        let secs = list.sections
        List(selection: Binding(get: { list.selection }, set: { list.pick($0) })) {
            ForEach(secs) { s in
                Section(s.title) {
                    ForEach(s.rows) { r in FlowRowView(row: r, list: list).tag(r.path) }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .overlay {
            if list.rows.isEmpty {
                VStack(spacing: UI.Space.xs) {
                    Text("No Workflows").font(.headline).foregroundStyle(.secondary)
                    Text("Workflows you create appear here.").font(.caption).foregroundStyle(.tertiary)
                }
                .multilineTextAlignment(.center)
                .padding()
            } else if secs.isEmpty {
                ContentUnavailableView.search(text: list.search)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 6) {
                SearchField(text: $list.search, prompt: "Search Workflows")
                Menu {
                    options
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("View Options")
                .accessibilityLabel("View Options")
            }
            .padding(.horizontal, 10)
            .padding(.bottom, UI.Space.s)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let p = ids.first { menu(p) } else { blank }
        } primaryAction: { ids in
            if let p = ids.first { list.editor?.renameFlow(p) }
        }
        .onDeleteCommand { if let p = list.selection { list.editor?.deleteFlow(p) } }
        .onKeyPress(.return) {
            guard let p = list.selection else { return .ignored }
            list.editor?.renameFlow(p)
            return .handled
        }
        .onKeyPress(keys: ["d"]) { k in
            guard k.modifiers == .command, let p = list.selection else { return .ignored }
            list.editor?.duplicateFlow(p)
            return .handled
        }
    }

    @ViewBuilder private var options: some View {
        Toggle("Group by Trigger", isOn: $list.group)
        Picker("Sort By", selection: $list.sort) {
            Text("Name").tag("name")
            Text("Date Modified").tag("date")
        }
    }

    @ViewBuilder private var blank: some View {
        Button("New Workflow…", systemImage: "plus") { list.editor?.newFlow() }
        Button("New from Template…", systemImage: "square.grid.2x2") { list.editor?.browseTemplates() }
        Divider()
        options
    }

    @ViewBuilder private func menu(_ p: String) -> some View {
        let r = list.rows.first { $0.path == p }
        let off = r?.off == true, fav = list.favs.contains(p)
        Button("Run", systemImage: "play") { list.editor?.runFlow(p) }
        Button(off ? "Enable" : "Disable", systemImage: off ? "checkmark.circle" : "pause.circle") {
            list.editor?.setEnabled(p, off)
        }
        .disabled(r?.broken == true)
        Button(fav ? "Remove from Favorites" : "Add to Favorites", systemImage: fav ? "star.slash" : "star") {
            list.toggleFav(p)
        }
        Divider()
        Button("Rename…", systemImage: "pencil") { list.editor?.renameFlow(p) }
        Button("Duplicate", systemImage: "plus.square.on.square") { list.editor?.duplicateFlow(p) }
        if list.editor?.path == p {
            Button("Reload from Disk", systemImage: "arrow.clockwise") { list.editor?.reloadFlow(p) }
        }
        Button("Export…", systemImage: "square.and.arrow.up") { list.editor?.exportFlow(p) }
        Divider()
        Button("Show in Finder", systemImage: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
        }
        Button("Open in Text Editor", systemImage: "chevron.left.forwardslash.chevron.right") {
            Core.call("eval", ["code": "zwei.edit(\(Lua.literal(p)))"])
        }
        Button("Copy Path", systemImage: "doc.on.doc") {
            NSPasteboard.copy(p)
        }
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive) { list.editor?.deleteFlow(p) }
    }
}

struct FlowRowView: View {
    let row: FlowRow
    @ObservedObject var list: FlowList

    var body: some View {
        HStack(spacing: UI.Space.s) {
            ArtworkIcon(spec: row.icon, size: 24, fallback: "point.3.connected.trianglepath.dotted")
                .foregroundStyle(row.off || row.broken ? .secondary : .primary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).lineLimit(1).foregroundStyle(row.off ? .secondary : .primary)
                HStack(spacing: 3) {
                    Image(systemName: row.symbol).imageScale(.small)
                    Text(row.badge).lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(row.broken ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            }
            Spacer(minLength: 4)
            Toggle("Enabled", isOn: Binding(get: { !row.off }, set: { list.editor?.setEnabled(row.path, $0) }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .disabled(row.broken)
                .help(row.off ? "Enable" : "Disable")
                .accessibilityLabel("\(row.name) enabled")
        }
        .padding(.vertical, UI.Space.xxs)
        .help(row.broken ? "This workflow couldn’t load. Open it to see the problem." : row.badge)
    }
}

struct SearchField: NSViewRepresentable {
    @Binding var text: String
    var prompt: String

    func makeNSView(context: Context) -> NSSearchField {
        let f = NSSearchField()
        f.placeholderString = prompt
        f.controlSize = .large
        f.delegate = context.coordinator
        return f
    }

    func updateNSView(_ f: NSSearchField, context: Context) {
        context.coordinator.field = self
        if f.stringValue != text { f.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var field: SearchField
        init(_ f: SearchField) { field = f }
        func controlTextDidChange(_ n: Notification) { field.text = (n.object as? NSSearchField)?.stringValue ?? "" }
    }
}

struct Template: Identifiable {
    let id: String
    let name: String
    let icon: String
    let summary: String
}

struct TemplateGallery: View {
    let items: [Template]
    let done: (String?) -> Void
    @State private var sel: String?
    @State private var query = ""
    @FocusState private var searching: Bool

    private var matches: [Template] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty
            ? items
            : items.filter {
                $0.name.localizedStandardContains(q) || $0.summary.localizedStandardContains(q)
            }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Text("Choose a Template").font(.title2.weight(.semibold))
                Text("Start from a ready-made workflow and make it your own.").foregroundStyle(.secondary)
            }
            .padding(.top, UI.Space.xl)
            .padding(.bottom, UI.Space.l)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search templates", text: $query).textFieldStyle(.plain).focused($searching)
                    .onSubmit { if let sel { done(sel) } }
                if !query.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") {
                        query = ""
                        searching = true
                    }
                    .labelStyle(.iconOnly).buttonStyle(.plain)
                }
            }
            .padding(UI.Space.s)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, UI.Space.xl).padding(.bottom, UI.Space.m)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 196), spacing: UI.Space.m)], spacing: UI.Space.m) {
                    ForEach(matches) { t in
                        Button {
                            sel = t.id
                        } label: {
                            card(t)
                        }
                        .buttonStyle(.plain)
                        .simultaneousGesture(TapGesture(count: 2).onEnded { done(t.id) })
                    }
                }
                .padding(.horizontal, UI.Space.xl)
                .padding(.bottom, UI.Space.xl)
            }
            .overlay { if matches.isEmpty { ContentUnavailableView.search(text: query) } }
            Divider()
            HStack {
                Button("Blank Workflow") { done("") }
                Spacer()
                Button("Cancel", role: .cancel) { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Create") { done(sel) }.keyboardShortcut(.defaultAction).disabled(sel == nil)
            }
            .padding(UI.Space.l)
        }
        .frame(width: 680, height: 540)
        .onAppear {
            sel = items.first?.id
            searching = true
        }
        .onChange(of: query) { _, _ in sel = matches.first?.id }
    }

    private func card(_ t: Template) -> some View {
        let on = sel == t.id
        return VStack(alignment: .leading, spacing: UI.Space.s) {
            ArtworkIcon(spec: t.icon, size: 40, fallback: "point.3.connected.trianglepath.dotted")
                .accessibilityHidden(true)
            Text(t.name).font(.headline).lineLimit(1)
            Text(t.summary).font(.callout).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(UI.Space.l)
        .background(
            RoundedRectangle(cornerRadius: UI.Radius.card, style: .continuous).fill(.quaternary.opacity(on ? 0.9 : 0.5))
        )
        .overlay(
            RoundedRectangle(cornerRadius: UI.Radius.card, style: .continuous).strokeBorder(
                on ? Color.accentColor : .clear, lineWidth: 2)
        )
        .contentShape(RoundedRectangle(cornerRadius: UI.Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

final class StageModel: ObservableObject {
    enum State { case none, noFlows, noSelection, blank }
    @Published var state = State.none
    var new: () -> Void = {}
    var browse: () -> Void = {}
}

struct StagePlaceholder: View {
    @ObservedObject var model: StageModel

    var body: some View {
        switch model.state {
        case .noFlows:
            ContentUnavailableView {
                Label("No Workflows", systemImage: "point.3.connected.trianglepath.dotted")
            } description: {
                Text("Chain triggers and actions into automations that run on their own.")
            } actions: {
                Button("New Workflow") { model.new() }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                Button("Browse Templates") { model.browse() }.buttonStyle(.glass)
            }
        case .noSelection:
            ContentUnavailableView {
                Label("No Workflow Selected", systemImage: "sidebar.left")
            } description: {
                Text("Choose a workflow in the sidebar, or start a new one.")
            } actions: {
                Button("New Workflow") { model.new() }.buttonStyle(.glass)
            }
        case .blank:
            VStack(spacing: UI.Space.s) {
                Image(systemName: "plus.square.dashed").font(.system(size: 40, weight: .light)).foregroundStyle(
                    .tertiary)
                Text("Empty Workflow").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                Text("Drag a block here or press Space to add one").foregroundStyle(.tertiary)
            }
            .allowsHitTesting(false)
        case .none:
            EmptyView()
        }
    }
}

final class StageHost: NSHostingView<StagePlaceholder> {
    let model: StageModel

    init(model: StageModel) {
        self.model = model
        super.init(rootView: StagePlaceholder(model: model))
    }

    required init(rootView: StagePlaceholder) { fatalError() }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        model.state == .noFlows || model.state == .noSelection ? super.hitTest(point) : nil
    }
}

final class MiniMap: NSView {
    static let size = CGSize(width: 168, height: 104)
    weak var canvas: FlowCanvas?
    private let glass = HoverGlass()
    private let plot = Plot()

    override init(frame: NSRect) {
        super.init(frame: frame)
        glass.cornerRadius = UI.Radius.block
        glass.contentView = plot
        plot.map = self
        addSubview(glass)
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Workflow overview")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        glass.frame = bounds
    }

    private var world: CGRect {
        guard let c = canvas else { return .zero }
        return c.graph.nodes.reduce(CGRect.null) { $0.union(CGRect(origin: c.position($1), size: FlowCanvas.size)) }
    }

    fileprivate var seen: CGRect {
        guard let c = canvas, c.zoom > 0 else { return .zero }
        return CGRect(
            origin: c.toWorld(.zero), size: CGSize(width: c.bounds.width / c.zoom, height: c.bounds.height / c.zoom))
    }

    func update() {
        guard let c = canvas else { return }
        let w = world
        let hide = c.isHidden || c.graph.nodes.count < 2 || w.isNull || seen.contains(w)
        if isHidden != hide { isHidden = hide }
        if !hide { plot.needsDisplay = true }
    }

    fileprivate func transform(_ b: CGRect) -> (CGFloat, CGPoint) {
        let all = world.union(seen)
        let r = b.insetBy(dx: 10, dy: 10)
        guard all.width > 0, all.height > 0 else { return (1, .zero) }
        let s = min(r.width / all.width, r.height / all.height)
        return (
            s,
            CGPoint(
                x: r.minX + (r.width - all.width * s) / 2 - all.minX * s,
                y: r.minY + (r.height - all.height * s) / 2 - all.minY * s)
        )
    }

    fileprivate func jump(_ p: CGPoint, _ t: (CGFloat, CGPoint)) {
        canvas?.center(on: CGPoint(x: (p.x - t.1.x) / t.0, y: (p.y - t.1.y) / t.0))
    }

    private final class Plot: DrawnView {
        weak var map: MiniMap?
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            guard let m = map, let c = m.canvas else { return }
            let (s, o) = held ?? m.transform(bounds)
            func project(_ r: CGRect) -> CGRect {
                CGRect(x: o.x + r.minX * s, y: o.y + r.minY * s, width: r.width * s, height: r.height * s)
            }
            NSColor.secondaryLabelColor.withAlphaComponent(0.45).setFill()
            for n in c.graph.nodes {
                NSBezierPath(
                    roundedRect: project(CGRect(origin: c.position(n), size: FlowCanvas.size)), xRadius: 2, yRadius: 2
                ).fill()
            }
            if case let .node(id) = c.selected, let n = c.graph.node(id) {
                NSColor.controlAccentColor.setFill()
                NSBezierPath(
                    roundedRect: project(CGRect(origin: c.position(n), size: FlowCanvas.size)), xRadius: 2, yRadius: 2
                ).fill()
            }
            let v = NSBezierPath(roundedRect: project(m.seen).insetBy(dx: 0.75, dy: 0.75), xRadius: 4, yRadius: 4)
            NSColor.controlAccentColor.withAlphaComponent(0.1).setFill()
            v.fill()
            NSColor.controlAccentColor.setStroke()
            v.lineWidth = 1.5
            v.stroke()
        }

        private var held: (CGFloat, CGPoint)?

        override func mouseDown(with e: NSEvent) {
            guard let m = map else { return }
            held = m.transform(bounds)
            mouseDragged(with: e)
        }
        override func mouseDragged(with e: NSEvent) {
            if let held { map?.jump(convert(e.locationInWindow, from: nil), held) }
        }
        override func mouseUp(with e: NSEvent) {
            held = nil
            needsDisplay = true
        }
    }
}
