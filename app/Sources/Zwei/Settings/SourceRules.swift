import SwiftUI

struct SourceRuleField: View {
    let key: String
    let title: String
    let values: [String]
    let commit: ([String]) -> Void
    @State private var editing = false

    var body: some View {
        LabeledContent(title) {
            let summary = values.isEmpty ? (key == "search.order" ? "Relevance" : "None") : "\(values.count) selected"
            Button(summary) { editing = true }
                .accessibilityLabel("Edit \(title)")
                .accessibilityValue(summary)
                .sheet(isPresented: $editing) {
                    SourceRuleEditor(key: key, title: title, values: values, commit: commit)
                }
        }
    }
}

private struct SourceRuleEditor: View {
    let key: String
    let title: String
    @State var values: [String]
    @State private var original: [String]?
    @State private var changed = false
    let commit: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Int?
    @State private var names: [SourceChoice] = []
    @State private var search = ""
    @FocusState private var searching: Bool
    private var ordered: Bool { key == "search.order" }
    private var term: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matches: [SourceChoice] {
        names.filter {
            !contains($0.id)
                && (term.isEmpty || $0.id.localizedCaseInsensitiveContains(term)
                    || $0.title.localizedCaseInsensitiveContains(term))
        }
    }
    private var details: String {
        switch key {
        case "search.order": "Move sources into priority order. Other results use relevance."
        case "search.hidden": "Hide these sources from main search. Their prefixes stay available."
        default: "Turn off these sources in main search and prefix searches."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.weight(.semibold))
            Text(details).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 16) {
                selectedSources
                VStack(alignment: .leading, spacing: 8) {
                    Text("Available Sources").font(.headline).accessibilityAddTraits(.isHeader)
                    TextField("Find or enter a source", text: $search)
                        .textFieldStyle(.roundedBorder)
                        .focused($searching)
                        .onSubmit { if let choice = matches.preferred(term) { add(choice.id) } }
                    List(matches, id: \.id) { source in
                        Button {
                            add(source.id)
                        } label: {
                            HStack {
                                sourceLabel(source.title, id: source.id)
                                Spacer()
                                Image(systemName: "plus").accessibilityHidden(true)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add \(source.title)")
                    }
                    .overlay {
                        if matches.isEmpty {
                            Text(term.isEmpty ? "No Available Sources" : "No Matching Sources")
                                .foregroundStyle(.secondary).allowsHitTesting(false)
                        }
                    }
                    Button("Add Custom Source") { add(term) }
                        .disabled(
                            term.isEmpty || contains(term)
                                || names.contains {
                                    $0.id.caseInsensitiveCompare(term) == .orderedSame
                                })
                }
            }
            .frame(height: 280)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Done") {
                    guard let current = Core.option(key) as? [String], current == original else {
                        changed = true
                        return
                    }
                    if current != values { commit(values) }
                    dismiss()
                }
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(20)
        .frame(width: 600)
        .alert("Sources Changed", isPresented: $changed) {
            Button("Load Latest") {
                if let current = Core.option(key) as? [String] {
                    original = current
                    values = current
                    selected = nil
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Review the latest sources before saving. Loading them discards your edits in this sheet.")
        }
        .onAppear {
            if original == nil { original = values }
            names = SourceChoice.load { d in
                key == "search.disabled" || (d.bool("root") && (!ordered || !d.bool("fallback")))
            }
            searching = true
        }
    }

    private var selectedSources: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ordered ? "Priority Order" : "Selected Sources").font(.headline).accessibilityAddTraits(.isHeader)
            List(selection: $selected) {
                ForEach(Array(values.enumerated()), id: \.offset) { i, value in
                    sourceLabel(names.first { $0.id == value }?.title ?? value, id: value)
                        .tag(i)
                }
            }
            .onDeleteCommand(perform: remove)
            .overlay {
                if values.isEmpty {
                    Text(ordered ? "Results Use Relevance" : "No Sources Selected")
                        .foregroundStyle(.secondary).allowsHitTesting(false)
                }
            }
            HStack {
                Button {
                    remove()
                } label: {
                    Image(systemName: "minus")
                }
                .disabled(selected == nil).help("Remove Source").accessibilityLabel("Remove Source")
                Spacer()
                if ordered {
                    Button {
                        move(-1)
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .keyboardShortcut(.upArrow, modifiers: .option)
                    .disabled((selected ?? 0) <= 0).accessibilityLabel("Move Source Up")
                    Button {
                        move(1)
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .keyboardShortcut(.downArrow, modifiers: .option)
                    .disabled((selected ?? values.count) >= values.count - 1).accessibilityLabel("Move Source Down")
                }
            }
        }
    }

    private func sourceLabel(_ title: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if id != title { Text(id).font(.caption).foregroundStyle(.secondary) }
        }
        .lineLimit(1)
        .help(id)
    }

    private func contains(_ name: String) -> Bool {
        values.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    private func add(_ name: String) {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !contains(value) else { return }
        values.append(value)
        selected = values.count - 1
        search = ""
    }

    private func remove() {
        guard let i = selected, values.indices.contains(i) else { return }
        values.remove(at: i)
        selected = values.isEmpty ? nil : min(i, values.count - 1)
    }

    private func move(_ delta: Int) {
        guard let i = selected, values.indices.contains(i), values.indices.contains(i + delta) else { return }
        values.swapAt(i, i + delta)
        selected = i + delta
    }
}

extension Array where Element == SourceChoice {
    func preferred(_ text: String) -> Element? {
        first { $0.id.caseInsensitiveCompare(text) == .orderedSame }
            ?? first { $0.title.caseInsensitiveCompare(text) == .orderedSame }
            ?? first
    }
}

struct SourceChoice: Identifiable, Sendable {
    let id: String
    let title: String

    static func load(_ keep: ([String: Any]) -> Bool = { _ in true }) -> [Self] {
        let rows = Core.call("search.sources") as? [[String: Any]] ?? []
        return rows.filter(keep).map { Self(id: $0.str("name"), title: $0.str("title")) }.sorted {
            if $0.title == $1.title { return $0.id < $1.id }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }
}

struct SourceNumberRules: View {
    let key: String
    let title: String
    let values: [String: Any]
    let commit: ([String: Any]) -> Void
    var choices: () -> [SourceChoice] = { SourceChoice.load() }
    @State private var sources: [SourceChoice] = []

    private var weights: Bool { key == "search.weights" }

    private func edit(_ id: String, value: Double?) {
        var updated = Core.dict("config.get", ["key": key])["value"] as? [String: Any] ?? values
        if let value {
            guard value.isFinite else { return }
            if weights { updated[id] = value } else if let n = Int(exactly: value) { updated[id] = n } else { return }
        } else {
            updated.removeValue(forKey: id)
        }
        commit(updated)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent(title) {
                Menu("Add Source") {
                    ForEach(sources.filter { values[$0.id] == nil }, id: \.id) { source in
                        Button(source.title == source.id ? source.title : "\(source.title) · \(source.id)") {
                            edit(source.id, value: 1)
                        }
                    }
                }.fixedSize()
            }
            ForEach(values.keys.sorted(), id: \.self) { id in
                let number = (values[id] as? NSNumber)?.doubleValue ?? Double(values[id] as? String ?? "") ?? 0
                let label = sources.first { $0.id == id }?.title ?? id
                HStack {
                    NumberRow(
                        title: label, value: number, min: 0, max: nil, step: weights ? 0.1 : 1,
                        unit: "", integer: !weights
                    ) { edit(id, value: $0) }
                    Button {
                        edit(id, value: nil)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless).accessibilityLabel("Remove \(label)")
                }.help(id)
            }
        }
        .onAppear { sources = choices() }
    }
}
