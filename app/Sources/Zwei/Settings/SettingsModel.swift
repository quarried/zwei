import AppKit
import Combine
import SwiftUI

struct Opt: Identifiable {
    var id: String { key }
    let key: String
    let type: String
    let title: String
    var value: Any
    let def: Any
    let choices: [String]
    let choiceTitles: [String: String]
    let provider: String
    let min: Double?
    let max: Double?
    let step: Double?
    let unit: String
    let group: String
    let tab: String
    let subgroup: String
    let origin: String
    let source: String
    let line: Int
    let editable: Bool
    let managed: Bool
    let resettable: Bool
    let computed: Bool
    let swatches: [String: [String]]
    var locked: Bool { !editable }

    init(_ d: [String: Any]) {
        tab = d.str("tab")
        subgroup = d.str("subgroup")
        swatches = d["swatches"] as? [String: [String]] ?? [:]
        key = d.str("key")
        type = d.str("type")
        title = d.str("title")
        value = d["value"] ?? NSNull()
        def = d["default"] ?? NSNull()
        choices = d["choices"] as? [String] ?? []
        choiceTitles = d["choice_titles"] as? [String: String] ?? [:]
        provider = d.str("provider")
        min = (d["min"] as? NSNumber)?.doubleValue
        max = (d["max"] as? NSNumber)?.doubleValue
        step = (d["step"] as? NSNumber)?.doubleValue
        unit = d.str("unit")
        group = d.str("group")
        origin = d.str("origin")
        source = d.str("source")
        line = d.int("line")
        managed = d.bool("managed")
        resettable = d.bool("resettable")
        computed = d.bool("computed")
        editable = d.bool("editable", origin != "code")
    }
}

struct Page: Identifiable {
    let id: String
    let title: String
    let icon: String
    let group: String
    let options: [Opt]
    var line = 0

    var tabs: [String] {
        var out: [String] = []
        for o in options where !out.contains(o.tab) { out.append(o.tab) }
        return out
    }

    func tabTitle(_ tab: String) -> String? {
        let name = tab.isEmpty ? "General" : tab
        return tabs.count > 1 && name != title ? name : nil
    }

    func groupTitle(_ group: String, tab: String) -> String? {
        let name = group.isEmpty ? "General" : group
        return name != title && name != tabTitle(tab) ? name : nil
    }

    func subgroupTitle(_ subgroup: String, group: String, tab: String) -> String? {
        guard !subgroup.isEmpty, subgroup != title, subgroup != tabTitle(tab),
            subgroup != groupTitle(group, tab: tab)
        else { return nil }
        return subgroup
    }

    typealias Section = (group: String, subs: [(sub: String, opts: [Opt])])

    func sections(tab: String?, keep: (Opt) -> Bool = { _ in true }) -> [Section] {
        var out: [Section] = []
        for o in options where (tab == nil || o.tab == tab) && keep(o) {
            if out.last?.group != o.group || out.isEmpty { out.append((o.group, [])) }
            if out[out.count - 1].subs.last?.sub != o.subgroup || out[out.count - 1].subs.isEmpty {
                out[out.count - 1].subs.append((o.subgroup, []))
            }
            let s = out.count - 1, b = out[s].subs.count - 1
            out[s].subs[b].opts.append(o)
        }
        return out
    }
}

enum SettingsAnchor {
    static func package(_ id: String) -> String { "package|" + id }
    static func section(_ id: String, _ name: String) -> String { "tab|" + id + "|" + name }
    static func group(_ key: String) -> String { "group|" + key }
    static func subgroup(_ key: String) -> String { "subgroup|" + key }
    static func option(_ key: String) -> String { "option|" + key }

    static func drawsOption(_ key: String) -> Bool {
        key != "appearance.opacity" && key != "appearance.search_icon_custom"
    }

    static func visibleOption(_ key: String) -> String {
        switch key {
        case "appearance.opacity": option("appearance.material")
        case "appearance.search_icon_custom": option("appearance.search_icon")
        default: option(key)
        }
    }
}

final class SettingsModel: ObservableObject {
    @Published var pages: [Page] = []
    @Published var tab = "launcher"
    @Published var focus: String?
    @Published private(set) var focusRequest = 0
    private(set) var focusGroup = false
    private(set) var focusPage: String?
    private(set) var scrollTarget: String?
    private var appliedScrollRequest = 0
    var positions: [String: String] = [:]
    var offsets: [String: CGFloat] = [:]
    var navigationChanged: (() -> Void)?
    var textDrafts: [String: String] = [:]
    var mapDrafts: [String: MapTable.Draft] = [:]
    private var sources: (loaded: Date, values: [SourceChoice])?
    @Published private(set) var outlineSelection: String?
    @Published var showsOutline = true
    @Published var expandedOutline = Set<String>()
    @Published var packages: [[String: Any]] = [] { didSet { families = Self.group(packages) } }
    private(set) var families: [(name: String, packages: [[String: Any]])] = []
    @Published var search = "" {
        didSet { terms = search.lowercased().split(whereSeparator: \.isWhitespace).map(String.init) }
    }
    private var terms: [String] = []
    private var searchIndex: [String: String] = [:]
    @Published var searchRequest = 0
    @Published var writeError: String?
    @Published var showsCode = false
    private(set) var source: InitSource?
    @Published private(set) var aliasConflicts: [AliasConflict] = []
    @Published private(set) var aliasRevision = 0
    private(set) var failedOption: Opt?
    @Published private var rejected: [String: Int] = [:]
    private var queuedOptions = Set<String>()
    private var confirmedValues: [String: Any] = [:]
    private var checkedAliases: Int?
    private var pendingMaps: [String: (work: DispatchWorkItem, save: () -> Bool)] = [:]

    func cancelMap(_ key: String) {
        pendingMaps.removeValue(forKey: key)?.work.cancel()
    }

    func queueMap(_ key: String, base: [String: String], value: [String: String]) {
        cancelMap(key)
        let work = DispatchWorkItem { [weak self] in _ = self?.flushMap(key) }
        pendingMaps[key] = (
            work,
            { [weak self] in
                guard let self else { return false }
                let current = (Core.option(key) as? [String: Any])?.mapValues { "\($0)" }
                if current == value { return true }
                guard current == base else {
                    self.reject(
                        key, "This table changed while you were editing. Review the latest values before trying again.")
                    return false
                }
                return self.set(key, value)
            }
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    @discardableResult
    func flushMap(_ key: String) -> Bool {
        guard let pending = pendingMaps.removeValue(forKey: key) else { return true }
        pending.work.cancel()
        return pending.save()
    }

    func flushMaps() -> Bool { Array(pendingMaps.keys).allSatisfy(flushMap) }

    var tabs: [Page] { pages.filter { $0.group == "Zwei" && $0.id != "packages" && !$0.options.isEmpty } }
    static let familyOrder = ["Search", "System", "Time & Tasks", "App Integrations", "Develop & Automate"]

    private static func group(_ packages: [[String: Any]]) -> [(name: String, packages: [[String: Any]])] {
        let groups = Dictionary(grouping: packages) { $0.str("group").nilIfEmpty ?? "Installed" }
        let names =
            familyOrder.filter { groups[$0] != nil }
            + groups.keys.filter { !familyOrder.contains($0) && $0 != "Installed" }.sorted()
            + (groups["Installed"] == nil ? [] : ["Installed"])
        return names.map { name in
            (
                name,
                groups[name, default: []].sorted { a, b in
                    let x = (a["order"] as? NSNumber)?.doubleValue ?? .infinity
                    let y = (b["order"] as? NSNumber)?.doubleValue ?? .infinity
                    return x != y ? x < y : a.str("title").localizedStandardCompare(b.str("title")) == .orderedAscending
                }
            )
        }
    }

    func page(_ id: String) -> Page? { pages.first { $0.id == id } }
    func packagePage(_ id: String) -> Page? { pages.first { $0.id == id && $0.group != "Zwei" } }
    func option(_ key: String) -> Opt? { pages.lazy.flatMap(\.options).first { $0.key == key } }
    func optionValue(_ key: String) -> Any? { confirmedValues[key] ?? option(key)?.value }
    func rowID(_ key: String) -> String { "\(key)|\(rejected[key, default: 0])" }

    func refreshAliasConflicts(allSources: Bool = false) {
        guard allSources || checkedAliases != aliasRevision else { return }
        checkedAliases = aliasRevision
        let rows = Core.call("alias.conflicts", ["cached_only": !allSources]) as? [[String: Any]] ?? []
        let conflicts = rows.compactMap(AliasConflict.init)
        if aliasConflicts != conflicts { aliasConflicts = conflicts }
    }

    func open(
        _ id: String, package: Bool = false, sub: String? = nil, focus key: String? = nil, group: Bool = false,
        subgroup: Bool = false
    ) {
        let primary = !package && tabs.contains { $0.id == id }
        let owner = primary ? id : "packages"
        let namedPackage = !primary && (package || id != "packages")
        let section = package ? packagePage(id) : page(id)
        if !primary, !expandedOutline.contains("packages") { expandedOutline.insert("packages") }
        focusGroup = group || subgroup
        focusPage = owner
        var selection = namedPackage ? SettingsAnchor.package(id) : nil
        var target: String?
        if (primary || namedPackage), let section {
            let branch = primary ? "page|" + id : SettingsAnchor.package(id)
            let option = key.flatMap { key in section.options.first { $0.key == key } }
            if (primary && tab != id && section.tabs.count > 1) || sub != nil || key != nil {
                expandedOutline.insert(branch)
            }
            if let targetTab = option?.tab ?? sub {
                if section.tabTitle(targetTab) != nil {
                    let anchor = SettingsAnchor.section(id, targetTab)
                    selection = anchor
                    if key != nil { expandedOutline.insert(anchor) }
                }
                if let key,
                    let containing = section.sections(tab: targetTab).first(where: {
                        $0.subs.contains { $0.opts.contains { $0.key == key } }
                    }),
                    let first = containing.subs.first?.opts.first
                {
                    if section.groupTitle(containing.group, tab: targetTab) != nil {
                        selection = SettingsAnchor.group(first.key)
                        if !group { expandedOutline.insert("group:" + first.key) }
                    }
                    if !group, let child = containing.subs.first(where: { $0.opts.contains { $0.key == key } }),
                        section.subgroupTitle(child.sub, group: containing.group, tab: targetTab) != nil,
                        let first = child.opts.first(where: { SettingsAnchor.drawsOption($0.key) })
                    {
                        let anchor = SettingsAnchor.subgroup(first.key)
                        selection = anchor
                        if !subgroup { expandedOutline.insert(anchor) }
                    }
                    if focusGroup { target = selection ?? SettingsAnchor.visibleOption(first.key) }
                }
                if key == nil, selection == nil, let first = section.options.first(where: { $0.tab == targetTab }) {
                    target = SettingsAnchor.visibleOption(first.key)
                }
            }
        }
        if let key, !focusGroup {
            selection = SettingsAnchor.option(key)
            target = SettingsAnchor.visibleOption(key)
        }
        scrollTarget = target ?? selection
        if focus != key { focus = key }
        if outlineSelection != selection { outlineSelection = selection }
        if tab != owner { tab = owner }
        if showsCode { source?.reveal(codeLine()) }
        if let scrollTarget {
            positions[owner] = scrollTarget
            focusRequest += 1
        }
        navigationChanged?()
    }

    func codeLine() -> Int {
        let parts = (outlineSelection ?? "").split(separator: "|", maxSplits: 1).map(String.init)
        var line = 0
        if parts.count == 2 {
            switch parts[0] {
            case "option", "group", "subgroup":
                if let o = option(parts[1]), source?.owns(o.source) != false { line = o.line }
            case "package": line = packagePage(parts[1])?.line ?? 0
            case "tab": line = page(parts[1].components(separatedBy: "|")[0])?.line ?? 0
            default: break
            }
        }
        return line > 0 ? line : (tab == "packages" ? 0 : page(tab)?.line ?? 0)
    }

    func toggleCode() {
        if showsCode {
            guard source?.save() != false else { return }
            showsCode = false
        } else {
            guard flushMaps() else { return }
            let s = source ?? InitSource()
            source = s
            s.load()
            if !search.isEmpty { search = "" }
            showsCode = true
            s.reveal(codeLine())
        }
    }

    func pendingScroll(in category: String) -> String? {
        focusPage == category && appliedScrollRequest != focusRequest ? scrollTarget : nil
    }

    func didScroll(_ request: Int, to target: String, in category: String) {
        guard focusRequest == request else { return }
        appliedScrollRequest = request
        positions[category] = target
    }

    func toggleOutline(_ key: String) {
        if expandedOutline.contains(key) { expandedOutline.remove(key) } else { expandedOutline.insert(key) }
    }

    func sourceChoices() -> [SourceChoice] {
        if let sources, Date().timeIntervalSince(sources.loaded) < 1 { return sources.values }
        let values = SourceChoice.load()
        sources = (Date(), values)
        return values
    }

    func reload() {
        source?.refresh()
        sources = nil
        Commands.invalidate()
        OpenIn.cached = nil
        Looks.invalidate()
        Trace.span("Settings schema") { reloadOptions() }
        packages = Trace.span("Settings packages") {
            (Core.call("packages") as? [[String: Any]] ?? []).filter {
                $0.str("name") != "user" && $0.str("name") != "zwei"
            }
        }
    }

    private func reloadOptions() {
        let schema = Core.dict("config.schema")
        guard schema["pages"] != nil else { return }
        let rows = schema.list("pages")
        if let appearance = rows.first(where: { $0.str("id") == "appearance" }),
            let theme = appearance.list("options").first(where: { $0.str("key") == "appearance.theme" })
        {
            Looks.load(theme)
        }
        pages = rows.map { p in
            Page(
                id: p.str("id"), title: p.str("title"), icon: p.str("icon"), group: p.str("group"),
                options: p.list("options").map(Opt.init).filter { $0.key != "packages.disabled" }, line: p.int("line"))
        }
        searchIndex.removeAll(keepingCapacity: true)
        for page in pages {
            for option in page.options {
                var words = [page.title, option.title, option.key, option.group, option.subgroup, option.tab]
                words += option.choices + option.choiceTitles.values
                if option.type == "hotkey" || option.key == "launcher.shortcuts" {
                    words.append("keyboard shortcut shortcuts hotkeys")
                }
                if option.key == "windows.switcher.enabled" {
                    words.append("permissions accessibility privacy window access screen recording cmd tab")
                }
                if option.key == "windows.switcher.layout" { words.append("permissions screen recording previews") }
                if option.key == "launcher.history" { words.append("recent queries clear forget privacy") }
                if option.key == "launcher.searches" { words.append("bookmarks saved queries") }
                if option.key == "launcher.favorites" { words.append("favourites pins pin starred") }
                if option.key == "appearance.motion_style" { words.append("reduce movement transitions fade only") }
                if option.key == "appearance.shortcut_style" { words.append("keyboard keycaps symbols") }
                if option.key == "launcher.login" {
                    words.append("start launch automatically startup permissions privacy access onboarding")
                }
                if option.key == "launcher.editor" { words.append("backup config folder init.lua") }
                if option.key == "appearance.theme" { words += option.choices.map(Looks.title) }
                searchIndex[option.key] = words.joined(separator: " ").lowercased()
            }
        }
        aliasRevision += 1
    }

    @discardableResult
    func set(_ key: String, _ value: Any) -> Bool {
        if key == "appearance.search_icon_custom", let text = value as? String {
            guard Looks.validIcon(text) else {
                reject(key, "Enter an SF Symbol name or choose a valid image.")
                return false
            }
            return commit(
                "config.set", key, ["key": key, "value": text.trimmingCharacters(in: .whitespacesAndNewlines)])
        }
        return commit("config.set", key, ["key": key, "value": value])
    }

    func reset(_ key: String) {
        cancelMap(key)
        _ = commit("config.unset", key, ["key": key])
    }

    func reset(_ keys: [String]) {
        do {
            try Core.checked("config.reset_managed", ["keys": keys])
            reloadOptions()
        } catch {
            failedOption = nil
            writeError = error.localizedDescription
        }
    }

    private func commit(_ method: String, _ key: String, _ args: [String: Any]) -> Bool {
        do {
            let saved = try Core.checked(method, args) as? [String: Any]
            guard saved?.str("key") == key else {
                reject(key, "Zwei could not confirm that this setting was saved.")
                return false
            }
            confirmedValues[key] = saved?["value"]
            scheduleUpdate(key)
            return true
        } catch {
            reject(key, error.localizedDescription)
            return false
        }
    }

    func scheduleUpdate(_ key: String) {
        let needsFlush = queuedOptions.isEmpty
        queuedOptions.insert(key)
        guard needsFlush else { return }
        DispatchQueue.main.async {
            let keys = self.queuedOptions
            self.queuedOptions.removeAll()
            if keys.contains("appearance.theme") {
                self.reloadOptions()
            } else {
                for key in keys { self.update(key) }
            }
            for key in keys { self.confirmedValues[key] = nil }
        }
    }

    func setPackage(_ name: String, enabled: Bool) {
        do {
            _ = try Core.checked(enabled ? "packages.enable" : "packages.disable", ["name": name])
            if let i = packages.firstIndex(where: { ($0.str("install_name").nilIfEmpty ?? $0.str("name")) == name }) {
                packages[i]["enabled"] = enabled
            }
        } catch {
            failedOption = nil
            writeError = error.localizedDescription
        }
    }

    func reject(_ key: String, _ message: String) {
        DispatchQueue.main.async {
            self.update(key)
            self.rejected[key, default: 0] += 1
            self.failedOption = self.option(key)
            self.writeError = message
        }
    }

    func update(_ key: String) {
        if key == "appearance.theme" {
            reloadOptions()
            return
        }
        let d = Core.dict("config.get", ["key": key])
        guard d.str("key") == key else { return }
        if key == "launcher.aliases" { aliasRevision += 1 }
        if key == "search.disabled" || key == "search.hidden" { aliasRevision += 1 }
        for (pi, p) in pages.enumerated() {
            if let oi = p.options.firstIndex(where: { $0.key == key }) {
                var opts = p.options
                opts[oi] = Opt(d)
                pages[pi] = Page(id: p.id, title: p.title, icon: p.icon, group: p.group, options: opts, line: p.line)
            }
        }
    }

    func matches(_ o: Opt) -> Bool {
        guard let text = searchIndex[o.key] else { return false }
        return terms.allSatisfy { text.contains($0) }
    }
}

struct AliasConflict: Identifiable, Equatable {
    let id: String
    let owners: [String]

    init?(_ row: [String: Any]) {
        id = row.str("alias")
        owners = row["owners"] as? [String] ?? []
        guard !id.isEmpty, owners.count > 1 else { return nil }
    }
}
