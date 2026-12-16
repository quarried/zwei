import Foundation

struct AppearanceChoice: Equatable {
    let key: String
    let value: AnyHashable

    init?(view: [String: Any], item: [String: Any]?) {
        let picker = view.dict("data").dict("appearance")
        key = picker.str("key")
        guard key.hasPrefix("appearance.") || key == "launcher.preview", let item else { return nil }
        let name = item.str("title")
        if let v = picker.dict("values")[name] as? AnyHashable {
            value = v
        } else if picker.bool("color"), name.hasPrefix("#") {
            value = name
        } else {
            return nil
        }
    }
}

enum FileBreadcrumbs {
    private static let home = NSHomeDirectory()

    static func labels(_ items: [[String: Any]], mode: String) -> [Int: String] {
        guard mode != "never" else { return [:] }
        var groups: [String: [(Int, Substring)]] = [:]
        for (i, item) in items.enumerated() {
            let icon = item.str("icon")
            guard icon.hasPrefix("file:/") || icon.hasPrefix("folder:/"),
                let slash = icon.lastIndex(of: "/"), icon[icon.index(after: slash)...] == item.str("title")
            else { continue }
            let parent = icon[..<slash].dropFirst(icon.hasPrefix("file:") ? 5 : 7)
            groups[item.str("title").lowercased(), default: []].append((i, parent))
        }
        var result: [Int: String] = [:]
        for matching in groups.values where mode == "always" || matching.count > 1 {
            let paths = Dictionary(grouping: matching, by: { $0.1 }).map { parent, rows -> ([Int], [Substring]) in
                let short =
                    parent == home
                    ? "~" : parent.hasPrefix(home + "/") ? "~" + parent.dropFirst(home.count) : String(parent)
                let parts = short.split(separator: "/").reversed()
                return (rows.map { $0.0 }, parts.isEmpty ? ["/"] : Array(parts))
            }.sorted { $0.1.lexicographicallyPrecedes($1.1) }
            var compact: [String: Int] = [:]
            for (i, entry) in paths.enumerated() {
                let parts = entry.1
                var common = 0
                for j in [i - 1, i + 1] where paths.indices.contains(j) {
                    let other = paths[j].1
                    common = max(common, zip(parts, other).prefix(while: ==).count)
                }
                let end = min(parts.count, max(2, common + 1))
                var label = parts.prefix(end).reversed().map(String.init)
                if end > 3 { label.replaceSubrange(1..<(end - 1), with: ["…"]) }
                let text = label.joined(separator: " › ")
                if let match = compact[text] {
                    for (rows, path) in [paths[match], entry] {
                        let full = path.reversed().joined(separator: " › ")
                        for row in rows { result[row] = full }
                    }
                } else {
                    compact[text] = i
                    for row in entry.0 { result[row] = text }
                }
            }
        }
        return result
    }
}
