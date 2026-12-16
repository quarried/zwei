import Foundation

struct ParentView {
    let text: String
    let expanded: Bool
    let id: String
    let index: Int?
    let rowOffset: CGFloat
    var caret: NSRange? = nil

    func selection(in items: [[String: Any]]) -> (index: Int?, found: Bool) {
        if !id.isEmpty, let match = items.firstIndex(where: { $0.str("id") == id }) {
            return (match, true)
        }
        guard !items.isEmpty, let index else { return (nil, id.isEmpty) }
        return (min(index, items.count - 1), id.isEmpty)
    }
}

struct ActionPage {
    let title: String
    let path: [Int]
    let parent: ParentView
    private var entries: [Entry] = []

    private struct Entry {
        var row: [String: Any]
        let title: String
        let trail: String
        let top: Bool

        func score(_ term: String) -> Int? {
            if title == term { return 100 }
            if title.hasPrefix(term) { return 80 }
            if title.contains(" " + term) { return 70 }
            if title.contains(term) { return 60 }
            if trail.contains(term) { return 40 }
            var rest = term[...]
            for c in title where c == rest.first {
                rest.removeFirst()
                if rest.isEmpty { return 20 }
            }
            return nil
        }
    }

    init(title: String, items: [[String: Any]], path: [Int], parent: ParentView) {
        self.title = title
        self.path = path
        self.parent = parent
        index(items, prefix: path, parents: [], blocked: "")
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: .current)
    }

    private mutating func index(_ items: [[String: Any]], prefix: [Int], parents: [String], blocked: String) {
        var section = ""
        for (i, item) in items.enumerated() {
            if let name = item["header"] as? String {
                section = name
                continue
            }
            if item.bool("separator") {
                section = ""
                continue
            }
            let title = item.str("name")
            guard !title.isEmpty else { continue }
            let path = prefix + [i]
            let children = item.list("children")
            let disabled = blocked.ifEmpty(item.str("disabled"))
            let trail = (parents + (section.isEmpty ? [] : [section])).joined(separator: " › ")
            let icon = item.str("icon").ifEmpty(children.isEmpty ? "symbol:command" : "symbol:folder")
            var row: [String: Any] = [
                "id": path.map(String.init).joined(separator: "."), "title": title,
                "icon": icon, "section": section, "path": path,
            ]
            if !disabled.isEmpty { row["disabled"] = disabled }
            if !children.isEmpty {
                row["children"] = children
                row["badge"] = "›"
            } else if item.bool("checked") {
                row["badge"] = "✓"
            }
            let key = item.str("key")
            if !key.isEmpty && key != "enter" && key != "right" { row["shortcut"] = key }
            let top = parents.isEmpty
            if !top { row["subtitle"] = trail }
            entries.append(Entry(row: row, title: Self.fold(title), trail: Self.fold(trail), top: top))
            if !children.isEmpty {
                index(children, prefix: path, parents: parents + [title], blocked: disabled)
            }
        }
    }

    func rows(_ query: String) -> [[String: Any]] {
        let terms = Self.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return entries.compactMap { $0.top ? $0.row : nil } }
        return entries.compactMap { entry -> (Int, [String: Any])? in
            var score = 0
            for term in terms {
                guard let match = entry.score(term) else { return nil }
                score += match
            }
            var row = entry.row
            if row.str("subtitle").isEmpty { row["subtitle"] = row["section"] }
            row.removeValue(forKey: "section")
            return (score, row)
        }.sorted { $0.0 > $1.0 }.map(\.1)
    }

    func shortcut(_ chord: String) -> [String: Any]? {
        guard !chord.isEmpty else { return nil }
        return entries.first { $0.row.str("shortcut") == chord && $0.row.str("disabled").isEmpty }?.row
    }
}

struct ActionNavigation {
    let id: Int
    let view: [String: Any]
    let generation: Int
    var pages: [ActionPage]

    func reply(text: String) -> [String: Any] {
        guard let page = pages.last else { return [:] }
        let generation = -1 - pages.count
        let surface: [String: Any] = [
            "depth": view.int("depth") + pages.count, "gen": generation, "title": page.title,
            "placeholder": "Filter actions",
            "data": [
                "kind": "actions", "icon": "symbol:ellipsis.circle",
                "empty": ["title": "No Actions", "icon": "ellipsis.circle"],
            ],
        ]
        return ["gen": generation, "items": page.rows(text), "view": surface]
    }
}
