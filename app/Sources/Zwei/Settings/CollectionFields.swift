import AppKit
import SwiftUI

struct ListField: View {
    private struct Row: Identifiable {
        let id = UUID()
        var text: String
    }

    let title: String
    let items: [String]
    let commit: ([String]) -> Void
    @State private var rows: [Row] = []
    @FocusState private var focused: UUID?

    private var values: [String] {
        rows.map { $0.text.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func load() { rows = items.map { Row(text: $0) } }

    private func save() {
        let v = values
        if v != items { commit(v) }
    }

    private func edit(_ change: (inout [Row]) -> Void) {
        change(&rows)
        save()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: UI.Space.xs + 2) {
            HStack {
                Text(title)
                Spacer()
                Button {
                    let r = Row(text: "")
                    rows.append(r)
                    focused = r.id
                } label: {
                    Label("Add", systemImage: "plus")
                }
            }
            ForEach($rows) { $row in
                let i = rows.firstIndex { $0.id == row.id } ?? 0
                HStack {
                    TextField("Item", text: $row.text).labelsHidden().textFieldStyle(.roundedBorder)
                        .focused($focused, equals: row.id)
                        .onSubmit(save)
                    Button {
                        edit { $0.swapAt(i, i - 1) }
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .disabled(i == 0).accessibilityLabel("Move Up")
                    Button {
                        edit { $0.swapAt(i, i + 1) }
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .disabled(i == rows.count - 1).accessibilityLabel("Move Down")
                    Button {
                        edit { $0.remove(at: i) }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .accessibilityLabel("Remove")
                }
                .buttonStyle(.borderless)
            }
        }
        .onAppear(perform: load)
        .onChange(of: items) { if $1 != values { load() } }
        .onChange(of: focused) { save() }
        .onDisappear(perform: save)
    }
}

struct ProviderListField: View {
    let title: String
    let items: [String]
    let provider: String
    let commit: ([String]) -> Void
    @State private var picking = false
    @State private var choices: [SourceChoice] = []
    @State private var loading = true

    @MainActor private func load() async {
        loading = true
        if provider == "launcher" {
            loading = false
            return
        }
        let source = provider == "app_names" ? "apps" : provider
        let rows = (Core.call("config.choices", ["provider": source]) as? [[String: Any]] ?? [])
            .map { ($0.str("value"), $0.str("title"), $0.str("path")) }
        let identifyApps = provider == "apps"
        let result = await Task.detached(priority: .userInitiated) { () -> [SourceChoice] in
            var seen: Set<String> = []
            return rows.compactMap { value, title, path in
                let bundle = path.isEmpty ? nil : Bundle(url: URL(fileURLWithPath: path))
                let id = identifyApps ? bundle?.bundleIdentifier ?? "" : value
                guard !id.isEmpty, seen.insert(id).inserted else { return nil }
                let label = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? title
                return SourceChoice(id: id, title: label.isEmpty ? id : label)
            }.sorted {
                if $0.title == $1.title { return $0.id < $1.id }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
        }.value
        if !Task.isCancelled {
            choices = result
            loading = false
        }
    }

    private func display(_ id: String) -> String {
        if provider != "launcher" { return choices.first(where: { $0.id == id })?.title ?? id }
        return Commands.title(id) ?? (id.hasPrefix("/") ? URL(fileURLWithPath: id).lastPathComponent : id)
    }

    private func chooseFiles() {
        guard let window = NSApp.keyWindow else { return }
        let panel = NSOpenPanel()
        panel.prompt = "Add to Favorites"
        panel.message = "Favorite files and folders appear in the launcher when file search is enabled."
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, var latest = Core.option("launcher.favorites") as? [String] else { return }
            var used = Set(latest)
            let count = latest.count
            for url in panel.urls where used.insert(url.path).inserted { latest.append(url.path) }
            if latest.count > count { commit(latest) }
        }
    }

    private func add(_ id: String) {
        guard !id.isEmpty, !items.contains(id) else { return }
        commit(items + [id])
        picking = false
    }

    private func move(_ index: Int, by step: Int) {
        var updated = items
        updated.swapAt(index, index + step)
        commit(updated)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                if provider == "launcher" {
                    Button("Files…", action: chooseFiles).help("Add files and folders to Favorites")
                }
                Button {
                    picking = true
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .popover(isPresented: $picking, arrowEdge: .bottom) {
                    ChoicePicker(
                        title: title, items: items, choices: provider == "launcher" ? Commands.choices : choices,
                        provider: provider, loading: loading, add: add)
                }
            }
            ForEach(Array(items.enumerated()), id: \.offset) { index, id in
                HStack {
                    if provider == "launcher" { Commands.symbol(id) }
                    Text(display(id)).lineLimit(1).truncationMode(.middle).help(id)
                    Spacer()
                    Button {
                        move(index, by: -1)
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .disabled(index == 0).accessibilityLabel("Move \(display(id)) up")
                    Button {
                        move(index, by: 1)
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .disabled(index == items.count - 1).accessibilityLabel("Move \(display(id)) down")
                    Button {
                        var updated = items
                        updated.remove(at: index)
                        commit(updated)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .accessibilityLabel("Remove \(display(id))")
                }
                .buttonStyle(.borderless)
            }
        }
        .task(id: provider) { await load() }
    }
}

struct StructuredOptionField: View {
    let key: String
    let title: String
    let value: Any
    let isList: Bool
    let model: SettingsModel?
    let commit: (Any) -> Void
    @State private var draft = ""
    @State private var error: String?

    private var encoded: String {
        let data = try? JSONSerialization.data(
            withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? (isList ? "[]" : "{}")
    }

    private func save() {
        guard let data = draft.data(using: .utf8),
            let value = try? JSONSerialization.jsonObject(with: data),
            isList ? value is [Any] : value is [String: Any]
        else {
            error = isList ? "Enter a JSON array." : "Enter a JSON object."
            return
        }
        error = nil
        commit(value)
    }

    var body: some View {
        DisclosureGroup(title) {
            TextEditor(text: $draft)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 100, maxHeight: 200)
                .accessibilityLabel(title)
            HStack {
                if let error { Text(error).foregroundStyle(.red).font(.caption) }
                Spacer()
                Button("Apply", action: save).disabled(draft == encoded)
            }
        }
        .onAppear { draft = model?.textDrafts[key] ?? encoded }
        .onChange(of: draft) { _, value in
            model?.textDrafts[key] = value == encoded ? nil : value
        }
        .onChange(of: encoded) { old, value in
            if draft == old
                || (try? JSONSerialization.jsonObject(with: Data(draft.utf8)) as? NSObject)?.isEqual(self.value) == true
            {
                draft = value
                error = nil
                model?.textDrafts[key] = nil
            }
        }
    }
}

struct MapTable: View {
    struct Row: Identifiable, Equatable {
        let id = UUID()
        var key: String
        var value: String
    }
    struct Draft {
        let rows: [Row]
        let base: [String: String]
    }

    let key: String
    let title: String
    let map: [String: String]
    let defaults: [String: String]
    let commit: ([String: String]) -> Void
    var model: SettingsModel? = nil
    @State private var rows: [Row] = []
    @State private var order = [KeyPathComparator(\Row.key, comparator: .localizedStandard)]
    @State private var picked = Set<Row.ID>()
    @FocusState private var aliasTarget: Row.ID?

    private var columns: (String, String) {
        switch key {
        case "launcher.aliases": ("Alias", "Target")
        case "launcher.keywords": ("Keyword", "Prefix")
        case "search.weights": ("Source", "Weight")
        case "search.reserve": ("Source", "Results")
        case "search.min_query": ("Source", "Characters")
        case "web.engines": ("Keyword", "URL")
        case "web.links": ("Name", "URL")
        default: ("Name", "Value")
        }
    }

    private var current: [String: String] {
        var out: [String: String] = [:]
        for r in rows where !r.key.trimmingCharacters(in: .whitespaces).isEmpty {
            out[r.key.trimmingCharacters(in: .whitespaces)] = r.value
        }
        return out
    }

    private func norm(_ k: String) -> String {
        key == "launcher.aliases"
            ? k.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
            : k.trimmingCharacters(in: .whitespaces)
    }

    private var duplicates: [String] {
        var seen = Set<String>(), out: [String] = []
        for r in rows {
            let k = norm(r.key)
            if !k.isEmpty, !seen.insert(k).inserted, !out.contains(k) { out.append(k) }
        }
        return out
    }

    private func load(_ m: [String: String]) {
        rows = m.map { Row(key: $0.key, value: $0.value) }.sorted(using: order)
    }

    private func save(now: Bool = false) {
        model?.cancelMap(key)
        guard duplicates.isEmpty else { return }
        let out = current
        guard out != map else { return }
        guard let model else { return commit(out) }
        model.queueMap(key, base: map, value: out)
        if now { model.flushMap(key) }
    }

    private func bind(_ id: Row.ID, _ kp: WritableKeyPath<Row, String>) -> Binding<String> {
        Binding(
            get: { rows.first { $0.id == id }?[keyPath: kp] ?? "" },
            set: { v in
                guard let i = rows.firstIndex(where: { $0.id == id }) else { return }
                rows[i][keyPath: kp] = v
                save()
            })
    }

    @ViewBuilder private func valueCell(_ row: Row) -> some View {
        let field = TextField(columns.1, text: bind(row.id, \.value)).labelsHidden().onSubmit { save(now: true) }
        if key == "launcher.aliases" {
            let q = row.value
            field.focused($aliasTarget, equals: row.id).textInputSuggestions {
                if aliasTarget == row.id {
                    ForEach(Commands.matching(q)) { choice in
                        Text("\(choice.title) · \(choice.id)").textInputCompletion(choice.id)
                    }
                }
            }
        } else {
            field.font(.body.monospaced())
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
            if !duplicates.isEmpty {
                Label(
                    "\(duplicates.map { "“\($0)”" }.joined(separator: ", ")) \(duplicates.count == 1 ? "is" : "are") used more than once. Rename or remove the extra rows; changes save once each \(columns.0.lowercased()) is unique.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.callout).foregroundStyle(.orange)
            }
            Table(rows, selection: $picked, sortOrder: $order) {
                TableColumn(columns.0, value: \.key, comparator: .localizedStandard) { row in
                    TextField(columns.0, text: bind(row.id, \.key)).labelsHidden().onSubmit { save(now: true) }
                }
                .width(min: 80, ideal: 120, max: 200)
                TableColumn(columns.1, value: \.value, comparator: .localizedStandard) { row in valueCell(row) }
            }
            .tableStyle(.bordered(alternatesRowBackgrounds: true))
            .frame(height: 240)
            .onChange(of: order) { _, o in rows.sort(using: o) }
            .onDeleteCommand {
                rows.removeAll { picked.contains($0.id) }
                save(now: true)
            }
            HStack(spacing: 0) {
                Button {
                    let r = Row(key: "", value: "")
                    rows.append(r)
                    picked = [r.id]
                } label: {
                    Image(systemName: "plus").frame(width: 24, height: 20)
                }
                .help("Add")
                .accessibilityLabel("Add")
                Divider().frame(height: 14)
                Button {
                    rows.removeAll { picked.contains($0.id) }
                    picked = []
                    save(now: true)
                } label: {
                    Image(systemName: "minus").frame(width: 24, height: 20)
                }
                .disabled(picked.isEmpty)
                .help("Remove")
                .accessibilityLabel("Remove")
                Spacer()
                Button("Restore Defaults") {
                    load(defaults)
                    picked = []
                    save(now: true)
                }
                .disabled(map == defaults)
            }
            .buttonStyle(.borderless)
        }
        .onAppear {
            if let draft = model?.mapDrafts[key], draft.base == map {
                rows = draft.rows
            } else {
                model?.mapDrafts[key] = nil
                load(map)
            }
        }
        .onChange(of: map) { _, m in
            if m != current {
                model?.flushMap(key)
                load(m)
            }
        }
        .onDisappear {
            model?.flushMap(key)
            let value = (model?.optionValue(key) as? [String: Any])?.mapValues { "\($0)" } ?? map
            let hasDraft = current != value || rows.contains(where: { $0.key.isEmpty })
            model?.mapDrafts[key] = hasDraft ? Draft(rows: rows, base: value) : nil
        }
    }
}
