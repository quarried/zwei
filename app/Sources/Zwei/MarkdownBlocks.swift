import Foundation

enum Markdown {
    static func frontMatter(_ t: String) -> ([(String, String)], String) {
        guard t.hasPrefix("---\n") || t.hasPrefix("---\r\n") else { return ([], t) }
        let source = t.replacingOccurrences(of: "\r\n", with: "\n")
        let body = source.dropFirst(4)
        var end = body.startIndex
        while end < body.endIndex {
            let line = body[end...].prefix { $0 != "\n" }
            if line == "---" { break }
            guard line.endIndex != body.endIndex else { return ([], t) }
            end = body.index(after: line.endIndex)
        }
        guard end < body.endIndex else { return ([], t) }
        let head = body[..<end]
        var out: [(String, String)] = []
        for l in head.split(separator: "\n") {
            guard let c = l.firstIndex(of: ":"), !l.hasPrefix(" "), !l.hasPrefix("-") else { continue }
            let v = l[l.index(after: c)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            if !v.isEmpty { out.append((String(l[..<c]), v)) }
        }
        return (out, String(body[end...].dropFirst(4)))
    }

    private static func tableCells(_ line: String) -> [String]? {
        var cells: [String] = [], cell = ""
        var escaped = false, ticks = 0, run = 0
        for c in line.dropFirst() {
            if escaped {
                if c != "|" { cell.append("\\") }
                cell.append(c)
                escaped = false
                continue
            }
            if c == "`" {
                run += 1
                cell.append(c)
                continue
            }
            if run > 0 {
                if ticks == 0 { ticks = run } else if ticks == run { ticks = 0 }
                run = 0
            }
            if c == "\\" {
                escaped = true
            } else if c == "|", ticks == 0 {
                guard cells.count < 64 else { return nil }
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                cell.append(c)
            }
        }
        if escaped { cell.append("\\") }
        if !cell.isEmpty || !line.hasSuffix("|") { cells.append(cell.trimmingCharacters(in: .whitespaces)) }
        return cells.count <= 64 ? cells : nil
    }

    static func table(_ lines: [String], from i: inout Int) -> [[String]]? {
        var rows: [[String]] = []
        var columns = 0, overflow = false
        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("|") else { break }
            i += 1
            if overflow { continue }
            guard let cells = tableCells(line) else {
                overflow = true
                continue
            }
            if cells.isEmpty || cells.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "-: ".contains($0) } }) { continue }
            columns = max(columns, cells.count)
            if (rows.count + 1) * columns > 4096 {
                overflow = true
                continue
            }
            rows.append(cells)
        }
        return overflow ? nil : rows
    }
}
