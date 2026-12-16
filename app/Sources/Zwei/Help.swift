import AppKit
import SwiftUI

struct HelpPage: Identifiable, Hashable {
    let id: String, title: String, icon: String, summary: String
    let hasOutline: Bool
}

struct HelpHit: Identifiable, Hashable {
    let id: String, page: String, pageTitle: String, title: String, anchor: String, snippet: String
}

struct HelpHeading: Identifiable {
    let id: String, title: String
    let level: Int
}
struct HelpArticleBlock: Identifiable {
    let id: String
    let block: HelpBlock
}

private enum HelpSelection: Hashable {
    case page(String)
    case heading(String, String)
}

enum HelpBlock {
    case heading(Int, String, String)
    case para(String)
    case code(String, String)
    case list([(Int, String, String)])
    case quote(String)
    case table([[String]])
    case rule
}

final class HelpModel: ObservableObject {
    @Published var pages: [HelpPage] = []
    @Published var page = ""
    @Published var title = ""
    @Published var blocks: [HelpArticleBlock] = []
    @Published private(set) var navigation = 0
    private(set) var target: String?
    @Published var expanded: Set<String> = []
    @Published private(set) var outlines: [String: [HelpHeading]] = [:]
    @Published var currentHeading: String?
    private(set) var positions: [String: Int] = [:]
    private(set) var sectionForBlock: [String?] = []
    @Published var query = "" { didSet { if query != oldValue { search() } } }
    @Published var selectedHit: String?
    @Published private(set) var searching = false
    @Published private(set) var searchFailed = false
    @Published private(set) var canRetry = false
    @Published var hits: [HelpHit] = []
    @Published var canBack = false
    @Published var canForward = false
    private var back: [(String, String?)] = [], fwd: [(String, String?)] = []
    private var pendingOutline = false
    private var pendingSearch: DispatchWorkItem?

    static func call(_ method: String, _ args: [String: Any] = [:]) -> Any? {
        if let v = try? Core.checked(method, args) { return v }
        Core.call("eval", ["code": "require('zwei.help') and true"])
        return Core.call(method, args)
    }

    func load() {
        guard pages.isEmpty else { return }
        let list = Self.call("help.pages") as? [[String: Any]] ?? []
        pages = list.map {
            HelpPage(
                id: $0.str("id"), title: $0.str("title"), icon: $0.str("icon"), summary: $0.str("summary"),
                hasOutline: $0.bool("has_outline"))
        }
        pages.append(
            HelpPage(
                id: "about", title: "About Zwei", icon: "info.circle", summary: "Version and application information",
                hasOutline: false))
        if page.isEmpty, let first = pages.first { go(first.id, nil, record: false) }
    }

    private func headings(_ entries: [[String: Any]]) -> [HelpHeading] {
        entries.compactMap { h in
            guard h.int("level") > 1 else { return nil }
            return HelpHeading(id: h.str("anchor"), title: h.str("title"), level: h.int("level"))
        }
    }

    func toggle(_ id: String) {
        if expanded.remove(id) != nil { return }
        if outlines[id] == nil {
            let rows = Self.call("help.outline", ["id": id]) as? [[String: Any]] ?? []
            let outline = headings(rows)
            if !outline.isEmpty {
                outlines[id] = outline
            } else if id == "cli" {
                pendingOutline = true
                go(id, nil)
            }
        }
        if outlines[id]?.isEmpty == false { expanded.insert(id) }
    }

    func go(_ id: String, _ anchor: String?, record: Bool = true) {
        let id = id.isEmpty ? page : id
        guard pages.contains(where: { $0.id == id }) else { return }
        if record, !page.isEmpty, id != page || anchor != target {
            if back.count == 100 { back.removeFirst() }
            back.append((page, currentHeading ?? target))
            fwd.removeAll()
        }
        if id != page || blocks.isEmpty { show(id) }
        target = anchor
        currentHeading = anchor
        if let anchor, outlines[id]?.contains(where: { $0.id == anchor }) == true { expanded.insert(id) }
        navigation += 1
        canBack = !back.isEmpty
        canForward = !fwd.isEmpty
    }

    private func show(_ id: String, retry: Bool = false) {
        canRetry = false
        positions.removeAll(keepingCapacity: true)
        sectionForBlock.removeAll(keepingCapacity: true)
        if id == "about" {
            page = id
            title = "About Zwei"
            blocks = []
            return
        }
        let d = Self.call("help.page", ["id": id, "retry": retry]) as? [String: Any] ?? [:]
        canRetry = d.bool("retry") || d.isEmpty
        page = id
        title = d.str("title").nilIfEmpty ?? pages.first { $0.id == id }?.title ?? "Help"
        let entries = d.list("headings")
        var ids: [Int: String] = [:]
        for entry in entries { ids[entry.int("line")] = entry.str("anchor") }
        let outline = headings(entries)
        if !d.bool("loading") && !canRetry { outlines[id] = outline }
        var section: String?
        let text = d.str("text").nilIfEmpty ?? "This page couldn’t load. Try again."
        blocks = HelpModel.parse(text, anchors: ids).enumerated().map { index, block in
            let key: String
            if case let .heading(level, _, anchor) = block {
                section = level > 1 ? anchor : nil
                key = "h:" + anchor
            } else {
                key = "b:" + String(index)
            }
            positions[key] = index
            sectionForBlock.append(section)
            return HelpArticleBlock(id: key, block: block)
        }
    }

    func retry() { show(page, retry: true) }

    func refreshCLI() {
        if page == "cli" {
            show(page)
            navigation += 1
        }
        let expand = pendingOutline || page == "cli" && target != nil
        if pendingOutline {
            pendingOutline = false
            if page != "cli" {
                let rows = Self.call("help.outline", ["id": "cli"]) as? [[String: Any]] ?? []
                if !rows.isEmpty { outlines["cli"] = headings(rows) }
            }
        }
        if expand, outlines["cli"]?.isEmpty == false { expanded.insert("cli") }
        if !term.isEmpty, pendingSearch == nil { run(term) }
    }

    func goBack() {
        guard let (p, a) = back.popLast() else { return }
        fwd.append((page, currentHeading ?? target))
        go(p, a, record: false)
    }

    func goForward() {
        guard let (p, a) = fwd.popLast() else { return }
        back.append((page, currentHeading ?? target))
        go(p, a, record: false)
    }

    func choose(_ hit: HelpHit) {
        query = ""
        go(hit.page, hit.anchor.isEmpty ? nil : hit.anchor)
    }

    var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func search() {
        pendingSearch?.cancel()
        pendingSearch = nil
        let q = term
        selectedHit = nil
        hits = []
        searchFailed = false
        searching = !q.isEmpty
        guard searching else { return }
        let work = DispatchWorkItem { [weak self] in self?.run(q) }
        pendingSearch = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private func run(_ q: String) {
        guard q == term else { return }
        pendingSearch = nil
        let old = hits.first { $0.id == selectedHit }
        let reply = Self.call("help.search", ["query": q, "limit": 40, "compact": true])
        let list = reply as? [[String: Any]] ?? []
        hits = list.enumerated().map { i, h in
            HelpHit(
                id: "\(i):\(h.str("page"))#\(h.str("anchor"))", page: h.str("page"), pageTitle: h.str("page_title"),
                title: h.str("title"), anchor: h.str("anchor"), snippet: h.str("snippet"))
        }
        selectedHit =
            hits.first { $0.page == old?.page && $0.anchor == old?.anchor && $0.title == old?.title }?.id
            ?? hits.first?.id
        searchFailed = reply == nil
        searching = false
    }

    func submit() {
        guard !term.isEmpty else { return }
        if pendingSearch != nil || searchFailed {
            pendingSearch?.cancel()
            run(term)
        }
        if let hit = hits.first(where: { $0.id == selectedHit }) ?? hits.first { choose(hit) }
    }

    func step(_ amount: Int) -> KeyPress.Result {
        guard (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true, !hits.isEmpty else {
            return .ignored
        }
        let i = hits.firstIndex { $0.id == selectedHit } ?? 0
        selectedHit = hits[min(hits.count - 1, max(0, i + amount))].id
        return .handled
    }

    func copyLink(_ id: String, _ anchor: String? = nil) {
        var parts = URLComponents()
        parts.scheme = "zwei"
        parts.host = "help"
        parts.path = "/" + id
        if let anchor { parts.queryItems = [URLQueryItem(name: "anchor", value: anchor)] }
        guard let link = parts.string else { return }
        NSPasteboard.copy(link)
    }

    func open(_ url: URL) -> OpenURLAction.Result {
        if let s = url.scheme, s != "zwei" {
            NSWorkspace.shared.open(url)
            return .handled
        }
        var id = url.deletingPathExtension().lastPathComponent
        if url.scheme == "zwei" { id = url.pathComponents.dropFirst().first ?? "" }
        if url.absoluteString.hasPrefix("#") || id.isEmpty || id == "/" { id = page }
        let anchor =
            url.fragment
            ?? URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "anchor" }?.value
        go(id.replacingOccurrences(of: ".md", with: ""), anchor)
        return .handled
    }

    static func slug(_ s: String) -> String {
        var out = ""
        for c in s.lowercased().unicodeScalars {
            if c.isASCII, CharacterSet.alphanumerics.contains(c) {
                out.unicodeScalars.append(c)
            } else if !out.isEmpty, !out.hasSuffix("-") {
                out += "-"
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out
    }

    static func parse(_ text: String, anchors: [Int: String] = [:]) -> [HelpBlock] {
        var out: [HelpBlock] = []
        let lines = text.components(separatedBy: "\n")
        var i = 0
        var para: [String] = []
        var list: [(Int, String, String)] = []
        func flush() {
            if !para.isEmpty {
                out.append(.para(para.joined(separator: " ")))
                para = []
            }
            if !list.isEmpty {
                out.append(.list(list))
                list = []
            }
        }
        while i < lines.count {
            let line = lines[i]
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty {
                flush()
                i += 1
                continue
            }
            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                flush()
                let fence = String(t.prefix { $0 == t.first })
                let lang = String(t.dropFirst(fence.count)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[i])
                    i += 1
                }
                out.append(.code(lang, code.joined(separator: "\n")))
                i += 1
                continue
            }
            if !t.hasPrefix("#######"), t.hasPrefix("#"), let sp = t.firstIndex(where: { $0 != "#" }), t[sp] == " " {
                flush()
                let level = t.distance(from: t.startIndex, to: sp)
                let head = t[sp...].trimmingCharacters(in: .whitespaces)
                out.append(.heading(level, head, anchors[i + 1] ?? slug(head)))
                i += 1
                continue
            }
            if t == "---" || t == "***" {
                flush()
                out.append(.rule)
                i += 1
                continue
            }
            if t.hasPrefix(">") {
                flush()
                var q: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    q.append(
                        lines[i].trimmingCharacters(in: .whitespaces).dropFirst().trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                out.append(.quote(q.joined(separator: " ")))
                continue
            }
            if t.hasPrefix("|") {
                flush()
                let start = i
                if let rows = Markdown.table(lines, from: &i), !rows.isEmpty {
                    out.append(.table(rows))
                } else {
                    out.append(.code("", lines[start..<i].joined(separator: "\n")))
                }
                continue
            }
            let indent = line.prefix { $0 == " " }.count / 2
            if let f = t.first, "-*".contains(f), t.dropFirst().first == " " {
                if !para.isEmpty { flush() }
                list.append((indent, "•", String(t.dropFirst(2))))
                i += 1
                continue
            }
            if let dot = t.firstIndex(where: { !$0.isNumber }), dot != t.startIndex, t[dot] == ".",
                t[t.index(after: dot)...].hasPrefix(" ")
            {
                if !para.isEmpty { flush() }
                list.append((indent, String(t[...dot]), String(t[t.index(dot, offsetBy: 2)...])))
                i += 1
                continue
            }
            if !list.isEmpty, line.hasPrefix("  ") {
                list[list.count - 1].2 += " " + t
                i += 1
                continue
            }
            if !list.isEmpty { flush() }
            para.append(t)
            i += 1
        }
        flush()
        return out
    }
}

private func inline(_ s: String) -> AttributedString {
    let opts = AttributedString.MarkdownParsingOptions(
        interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
    var a = (try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s)
    for run in a.runs where run.inlinePresentationIntent?.contains(.code) == true {
        a[run.range].font = .system(.body, design: .monospaced).weight(.regular)
        a[run.range].backgroundColor = Color.primary.opacity(0.07)
    }
    for run in a.runs where run.link != nil {
        a[run.range].foregroundColor = Color.accentColor
    }
    return a
}

private func highlighted(_ code: String, _ lang: String) -> AttributedString {
    let ns = Syntax.highlight(code, lang: Syntax.canonical(lang.isEmpty ? "text" : lang) ?? lang, size: 12)
    var out = AttributedString()
    ns.enumerateAttributes(in: NSRange(location: 0, length: ns.length)) { attrs, r, _ in
        var part = AttributedString(ns.attributedSubstring(from: r).string)
        if let c = attrs[.foregroundColor] as? NSColor { part.foregroundColor = Color(nsColor: c) }
        if let f = attrs[.font] as? NSFont { part.font = Font(f) }
        out += part
    }
    return out
}

struct HelpCode: View {
    let lang: String, code: String
    @State private var copied = false
    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView(.horizontal, showsIndicators: false) {
                Text(highlighted(code, lang))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, UI.Space.m)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: UI.Radius.card, style: .continuous).fill(Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: UI.Radius.card, style: .continuous).strokeBorder(
                    Color.primary.opacity(0.08)))
            Button {
                NSPasteboard.copy(code)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
            } label: {
                Label(copied ? "Copied" : "Copy Code", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.caption)
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            .padding(6)
        }
    }
}

struct HelpBlockView: View {
    let block: HelpBlock
    var body: some View {
        switch block {
        case let .heading(level, text, _):
            VStack(alignment: .leading, spacing: 6) {
                Text(inline(text))
                    .font(
                        level == 1
                            ? .largeTitle.bold()
                            : level == 2 ? .title2.bold() : level == 3 ? .title3.weight(.semibold) : .headline
                    )
                    .padding(.top, level == 1 ? 0 : level == 2 ? 14 : 8)
                    .accessibilityAddTraits(.isHeader)
                if level == 2 { Divider() }
            }
        case let .para(text):
            Text(inline(text)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        case let .code(lang, code):
            HelpCode(lang: lang, code: code)
        case let .list(items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                    HStack(alignment: .firstTextBaseline, spacing: UI.Space.s) {
                        Text(it.0 > 0 ? "◦" : it.1).foregroundStyle(.secondary).frame(
                            minWidth: 14, alignment: .trailing)
                        Text(inline(it.2)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(it.0) * 18)
                }
            }
        case let .quote(text):
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.6)).frame(width: 3)
                Text(inline(text)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, UI.Space.xxs)
        case let .table(rows):
            SwiftUI.Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(inline(cell)).fontWeight(r == 0 ? .semibold : .regular).fixedSize(
                                horizontal: false, vertical: true)
                        }
                    }
                    if r == 0 { Divider().gridCellUnsizedAxes(.horizontal) }
                }
            }
            .padding(UI.Space.m)
            .background(
                RoundedRectangle(cornerRadius: UI.Radius.tile, style: .continuous).fill(Color.primary.opacity(0.035)))
        case .rule:
            Divider()
        }
    }
}

struct HelpView: View {
    @StateObject private var model: HelpModel
    @FocusState private var searching: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var manualScroll = false

    init(model: HelpModel? = nil) {
        _model = StateObject(wrappedValue: model ?? HelpModel())
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 230)
            Divider()
            detail
        }
        .onAppear { model.load() }
        .environment(\.openURL, OpenURLAction { model.open($0) })
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search Help", text: $model.query)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .onSubmit { model.submit() }
                    .onKeyPress(.downArrow) { model.step(1) }
                    .onKeyPress(.upArrow) { model.step(-1) }
                    .onExitCommand { model.query = "" }
                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear Search")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .glassEffect(.regular.interactive(), in: .capsule)
            .padding(10)
            if model.term.isEmpty {
                List(selection: selection) {
                    ForEach(model.pages) { page in
                        HStack(spacing: 6) {
                            if model.outlines[page.id]?.isEmpty == false
                                || (model.outlines[page.id] == nil && page.hasOutline)
                            {
                                OutlineDisclosure(
                                    icon: page.icon, title: page.title, expanded: model.expanded.contains(page.id)
                                ) {
                                    model.toggle(page.id)
                                }
                            } else {
                                Image(systemName: page.icon).frame(width: 23)
                            }
                            Text(page.title)
                        }
                        .tag(HelpSelection.page(page.id)).help(page.summary)
                        .contextMenu {
                            Button("Open " + page.title) { model.go(page.id, nil) }
                            if model.outlines[page.id]?.isEmpty == false
                                || (model.outlines[page.id] == nil && page.hasOutline)
                            {
                                Button(model.expanded.contains(page.id) ? "Collapse Headings" : "Expand Headings") {
                                    model.toggle(page.id)
                                }
                            }
                            Button("Copy Link") { model.copyLink(page.id) }
                        }
                        if model.expanded.contains(page.id) {
                            ForEach(model.outlines[page.id] ?? []) { heading in
                                HStack(spacing: 6) {
                                    Image(systemName: heading.level == 2 ? "list.bullet" : "text.alignleft")
                                        .foregroundStyle(.secondary).frame(width: 23)
                                        .accessibilityHidden(true)
                                    Text(heading.title).lineLimit(1)
                                }
                                .padding(.leading, CGFloat(max(0, heading.level - 2)) * 12 + 11)
                                .tag(HelpSelection.heading(page.id, heading.id))
                                .help(heading.title)
                                .contextMenu {
                                    Button("Go to Heading") { model.go(page.id, heading.id) }
                                    Button("Copy Link") { model.copyLink(page.id, heading.id) }
                                }
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
            } else {
                searchResults
            }
        }
    }

    private var searchResults: some View {
        ScrollViewReader { proxy in
            List(model.hits, selection: $model.selectedHit) { h in
                Button {
                    model.choose(h)
                } label: {
                    VStack(alignment: .leading, spacing: UI.Space.xxs) {
                        Text(h.title).font(.body.weight(.medium)).lineLimit(1)
                        Text(h.pageTitle).font(.caption).foregroundStyle(.tint)
                        Text(h.snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tag(h.id)
                .contextMenu {
                    Button("Open Section") { model.choose(h) }
                    Button("Copy Link") { model.copyLink(h.page, h.anchor.nilIfEmpty) }
                }
            }
            .listStyle(.sidebar)
            .onChange(of: model.selectedHit) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .overlay {
                if model.searching {
                    ProgressView("Searching…").controlSize(.small)
                } else if model.searchFailed {
                    Button("Retry Search") { model.submit() }
                } else if model.hits.isEmpty {
                    Text("No Results").foregroundStyle(.secondary)
                }
            }
        }
    }

    private var selection: Binding<HelpSelection?> {
        Binding(
            get: {
                if let h = model.currentHeading, model.expanded.contains(model.page) {
                    return .heading(model.page, h)
                }
                return .page(model.page)
            },
            set: { value in
                switch value {
                case let .page(id): model.go(id, nil)
                case let .heading(page, id): model.go(page, id)
                case nil: break
                }
            })
    }

    private var repeatsArticleTitle: Bool {
        guard let first = model.blocks.first, case let .heading(1, title, _) = first.block else { return false }
        return title == model.title
    }

    private var detail: some View {
        VStack(spacing: 0) {
            HStack(spacing: UI.Space.s) {
                ControlGroup {
                    Button {
                        model.goBack()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(!model.canBack).help("Back")
                    .keyboardShortcut("[", modifiers: .command)
                    Button {
                        model.goForward()
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(!model.canForward).help("Forward")
                    .keyboardShortcut("]", modifiers: .command)
                }
                .controlGroupStyle(.navigation)
                .fixedSize()
                if !repeatsArticleTitle { Text(model.title).font(.headline).lineLimit(1) }
                Spacer()
                if model.canRetry { Button("Try Again") { model.retry() } }
                if model.page != "about" {
                    Button {
                        model.copyLink(model.page, model.currentHeading)
                    } label: {
                        Image(systemName: "link")
                    }
                    .buttonStyle(.borderless).help("Copy Link to Section").accessibilityLabel("Copy Link to Section")
                }
                Button {
                    searching = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(.borderless).keyboardShortcut("f", modifiers: .command).help("Search Help")
            }
            .padding(.horizontal, 14).padding(.vertical, UI.Space.s)
            Divider()
            if model.page == "about" {
                AboutZweiView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: UI.Space.m) {
                            ForEach(model.blocks) { entry in
                                HelpBlockView(block: entry.block).id(entry.id)
                            }
                        }
                        .scrollTargetLayout()
                        .textSelection(.enabled)
                        .padding(.horizontal, 32).padding(.vertical, UI.Space.xl)
                        .frame(maxWidth: 820, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .id(model.page)
                    }
                    .onScrollPhaseChange { _, phase in
                        if phase == .interacting { manualScroll = true }
                    }
                    .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.15) { visible in
                        guard manualScroll, let i = visible.compactMap({ model.positions[$0] }).min(),
                            model.sectionForBlock.indices.contains(i)
                        else { return }
                        let heading = model.sectionForBlock[i]
                        if model.currentHeading != heading { model.currentHeading = heading }
                    }
                    .onChange(of: model.navigation) { _, _ in
                        manualScroll = false
                        scroll(proxy, model.target)
                    }
                    .onChange(of: model.blocks.count) { _, _ in
                        if let anchor = model.target { scroll(proxy, anchor) }
                    }
                    .onAppear { scroll(proxy, model.target) }
                }
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, _ t: String?) {
        DispatchQueue.main.async {
            if let t, !t.isEmpty {
                withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo("h:" + t, anchor: .top) }
            } else {
                if let first = model.blocks.first { proxy.scrollTo(first.id, anchor: .top) }
            }
        }
    }
}

enum Help {
    private static var window: NSWindow?
    private static let model = HelpModel()

    static func install() {
        Host.later("help.updated") { _ in model.refreshCLI() }
        Host.later("help.open") { a in
            open(a.str("page"), a["anchor"] as? String, query: a.str("query"))
        }
    }

    static func open(_ page: String = "", _ anchor: String? = nil, query: String = "") {
        model.load()
        if !page.isEmpty { model.go(page, anchor) }
        if !page.isEmpty || !query.isEmpty { model.query = query }
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1000, height: 720),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
                defer: false)
            w.title = "Zwei Help"
            w.titlebarAppearsTransparent = false
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: HelpView(model: model))
            w.minSize = NSSize(width: 640, height: 420)
            w.setContentSize(NSSize(width: 1000, height: 720))
            w.center()
            w.setFrameAutosaveName("zwei.help")
            window = w
        }
        if let window { Windows.present(window) }
    }

    static func menu() -> NSMenu {
        let m = NSMenu(title: "Help")
        let i = NSMenuItem(title: "Zwei Help", action: #selector(HelpTarget.openHelp(_:)), keyEquivalent: "?")
        i.target = HelpTarget.shared
        m.addItem(i)
        let api = NSMenuItem(title: "Lua API Reference", action: #selector(HelpTarget.openAPI(_:)), keyEquivalent: "")
        api.target = HelpTarget.shared
        m.addItem(api)
        m.addItem(.separator())
        let about = NSMenuItem(title: "About Zwei", action: #selector(HelpTarget.openAbout(_:)), keyEquivalent: "")
        about.target = HelpTarget.shared
        m.addItem(about)
        return m
    }
}

final class HelpTarget: NSObject {
    static let shared = HelpTarget()
    @objc func openHelp(_ sender: Any?) { Help.open() }
    @objc func openAPI(_ sender: Any?) { Help.open("api") }
    @objc func openAbout(_ sender: Any?) { Help.open("about") }
}
