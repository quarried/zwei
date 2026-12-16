import SwiftUI

struct ShortcutTable: View {
    let opt: Opt
    let commit: (Any) -> Void
    @State private var picking = false
    @State private var pending: String?
    @State private var error: String?

    private var bindings: [String: String] { opt.value as? [String: String] ?? [:] }

    private func save(_ id: String, chord: String) {
        error = nil
        if !chord.isEmpty {
            let check = Core.dict("search.shortcut_check", ["id": id, "key": chord])
            guard check.bool("ok") else {
                error = check.str("error").nilIfEmpty ?? "Choose another shortcut."
                return
            }
        }
        guard var current = Core.option(opt.key) as? [String: String], current[id] == bindings[id] else {
            error = "This shortcut changed. Check its current value and try again."
            return
        }
        pending = nil
        current[id] = chord.nilIfEmpty
        if current != bindings { commit(current) }
    }

    var body: some View {
        let ids = bindings.keys.sorted() + (pending.flatMap { bindings[$0] == nil ? [$0] : nil } ?? [])
        VStack(alignment: .leading, spacing: UI.Space.s) {
            LabeledContent(opt.title) {
                Button {
                    picking = true
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .disabled(pending != nil)
                .popover(isPresented: $picking) {
                    ChoicePicker(
                        title: "Choose a Launcher Item", items: ids, choices: Commands.choices, provider: "launcher",
                        allowCustom: false
                    ) { id in
                        pending = id
                        picking = false
                    }
                }
            }
            ForEach(ids, id: \.self) { id in
                let title = Commands.title(id) ?? id
                HStack {
                    Commands.symbol(id)
                    Text(title).lineLimit(1).truncationMode(.middle).help(id)
                    Spacer()
                    HotkeyField(
                        chord: bindings[id] ?? "", commit: { save(id, chord: $0) }, label: "Shortcut for \(title)"
                    )
                    .frame(width: 148)
                    Button {
                        save(id, chord: "")
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless).accessibilityLabel("Remove shortcut for \(title)")
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            }
        }
    }
}

@Observable final class Commands {
    nonisolated(unsafe) private static let shared = Commands()
    private final class Catalog {
        lazy var choices = (Core.call("search.shortcut_choices") as? [[String: Any]] ?? [])
            .map { SourceChoice(id: $0.str("id"), title: $0.str("title")) }
        lazy var titles = Dictionary(choices.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
    }
    private var catalog = Catalog()
    static var choices: [SourceChoice] { shared.catalog.choices }
    static func title(_ id: String) -> String? { shared.catalog.titles[id] }
    static func invalidate() { shared.catalog = Catalog() }

    static func matching(_ query: String) -> [SourceChoice] {
        Array(
            choices.lazy.filter {
                query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
                    || $0.id.localizedCaseInsensitiveContains(query)
            }.prefix(40))
    }

    static func symbol(_ id: String) -> some View {
        let icon: String
        if id.hasPrefix("search:") {
            icon = "bookmark"
        } else if id.hasPrefix("quicklink.") {
            icon = "link"
        } else if id.hasPrefix("workspace:") {
            icon = "square.grid.2x2"
        } else if id.hasPrefix("transform:") {
            icon = "wand.and.stars"
        } else if id.hasPrefix("/") {
            icon = id.lowercased().hasSuffix(".app") ? "app" : "doc"
        } else {
            icon = "command"
        }
        return Image(systemName: icon).frame(width: 16).foregroundStyle(.secondary).accessibilityHidden(true)
    }
}

private struct SavedSearch: Identifiable {
    let name: String?
    let query: String
    var id: String { name ?? "" }
}

struct SavedSearchTable: View {
    let opt: Opt
    let model: SettingsModel?
    @State private var editing: SavedSearch?

    var body: some View {
        let values = opt.value as? [String: String] ?? [:]
        let names = values.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        VStack(alignment: .leading, spacing: UI.Space.s) {
            LabeledContent(opt.title) {
                Button {
                    editing = SavedSearch(name: nil, query: "")
                } label: {
                    Label("Add", systemImage: "plus")
                }
            }
            if names.isEmpty {
                Text("Try saving the file search `'invoice` as Invoices.").foregroundStyle(.secondary)
            } else {
                let rows = LazyVStack(spacing: UI.Space.s) {
                    ForEach(names, id: \.self) { name in
                        let text = values[name] ?? ""
                        HStack(spacing: UI.Space.s) {
                            Image(systemName: "bookmark").foregroundStyle(.secondary).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name).lineLimit(1)
                                Text(text).lineLimit(1).foregroundStyle(.secondary).font(.callout)
                            }
                            Spacer()
                            Button("Edit…") { editing = SavedSearch(name: name, query: text) }
                                .accessibilityLabel("Edit \(name)")
                        }
                        .help(text)
                    }
                }
                if names.count > 6 { ScrollView { rows.padding(2) }.frame(height: 230) } else { rows }
            }
        }
        .sheet(item: $editing) { item in
            SavedSearchEditor(item: item) {
                for key in ["launcher.searches", "launcher.favorites", "launcher.shortcuts", "launcher.aliases"] {
                    model?.scheduleUpdate(key)
                }
            }
        }
    }
}

private struct SavedSearchEditor: View {
    let item: SavedSearch
    let updated: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var query = ""
    @State private var problem = ""
    @State private var removing = false
    @FocusState private var focused: Bool

    private func save(remove: Bool = false) {
        var request: [String: Any] = ["name": name, "text": query, "previous": item.query, "remove": remove]
        request["old"] = item.name
        do {
            let response = try Core.checked("search.edit", request) as? [String: Any]
            guard response?.bool("ok") == true else {
                problem = response?.str("error").nilIfEmpty ?? "Couldn’t save this search. Try again."
                return
            }
            updated()
            dismiss()
        } catch {
            problem = error.localizedDescription.components(separatedBy: .newlines).first ?? error.localizedDescription
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(item.name == nil ? "New Saved Search" : "Edit Saved Search").font(.title2.bold())
            SwiftUI.Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    Text("Name")
                    TextField("Invoices", text: $name).focused($focused).accessibilityLabel("Name")
                }
                GridRow {
                    Text("Query")
                    TextField("'invoice", text: $query, axis: .vertical).lineLimit(1...4).accessibilityLabel("Query")
                }
            }
            .textFieldStyle(.roundedBorder)
            Text("Choosing a saved search puts its query in the launcher. Zwei stores it in plain text in init.lua.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !problem.isEmpty {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if let original = item.name {
                    Button("Delete…", role: .destructive) { removing = true }
                        .alert("Delete “\(original)”?", isPresented: $removing) {
                            Button("Cancel", role: .cancel) {}
                            Button("Delete", role: .destructive) { save(remove: true) }
                        } message: {
                            Text("This also removes its shortcuts, aliases and favorite.")
                        }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(
                        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || name == item.name && query == item.query)
            }
        }
        .padding(22)
        .frame(width: 432)
        .onAppear {
            name = item.name ?? ""
            query = item.query
            focused = true
        }
    }
}
