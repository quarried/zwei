import AppKit
import Combine
import SwiftUI

private final class SettingsHostingController: NSHostingController<SettingsView> {
    override func viewDidLayout() {
        super.viewDidLayout()
        clipScrollViews(in: view)
    }

    private func clipScrollViews(in view: NSView) {
        if let scroll = view as? NSScrollView {
            if !scroll.clipsToBounds { scroll.clipsToBounds = true }
            if !scroll.contentView.clipsToBounds { scroll.contentView.clipsToBounds = true }
            return
        }
        for child in view.subviews { clipScrollViews(in: child) }
    }
}

final class Settings: NSObject, NSWindowDelegate {
    static let shared = Settings()
    let model = SettingsModel()
    private var window: NSWindow?
    private var pending = false
    private var watch: AnyCancellable?

    static func openConfig(_ option: Opt? = nil, line: Int = 0) {
        let path = option.map(\.source).flatMap { $0.isEmpty ? nil : $0 }
        let target = path.map { Lua.literal($0) } ?? "zwei.paths.init"
        let line = option?.line ?? line
        Core.call("eval", ["code": "zwei.edit(\(target), \(max(line, 1)))"])
    }

    func show(page: String?, focus: String? = nil) {
        if window?.isVisible != true { model.reload() }
        if page != nil || focus != nil { clearSearch() }
        if let page {
            model.open(page, focus: focus)
        } else if !model.tabs.contains(where: { $0.id == model.tab }) && model.tab != "packages" {
            model.tab = model.tabs.first?.id ?? "packages"
        }
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
                defer: false)
            w.toolbarStyle = .unified
            w.isReleasedWhenClosed = false
            w.contentViewController = SettingsHostingController(rootView: SettingsView(model: model))
            w.minSize = NSSize(width: 680, height: 460)
            w.setContentSize(NSSize(width: 820, height: 620))
            w.center()
            w.setFrameAutosaveName("zwei.settings")
            w.delegate = self
            window = w
            model.navigationChanged = { [weak self] in
                guard let self else { return }
                self.updateTitle(self.model.tab, query: self.model.search)
            }
            watch = model.$search.removeDuplicates().sink { [weak self] query in
                DispatchQueue.main.async {
                    guard let self, self.model.search == query else { return }
                    self.updateTitle(self.model.tab, query: query)
                }
            }
        }
        updateTitle(model.tab, query: model.search)
        if let window { Windows.present(window, dismissLauncher: !Launcher.shared.staysOpenForSettings) }
    }

    private func updateTitle(_ id: String, query: String) {
        let title = id == "packages" ? "Packages" : model.page(id)?.title ?? "Settings"
        let shown = query.trimmingCharacters(in: .whitespaces).isEmpty ? title : "Search"
        if window?.title != shown { window?.title = shown }
    }

    func clearSearch() {
        if !model.search.isEmpty { model.search = "" }
    }

    func changed(_ key: String) {
        guard window?.isVisible == true else { return }
        if key.isEmpty || key == "packages.disabled" { scheduleReload() } else { model.scheduleUpdate(key) }
    }

    func scheduleReload() {
        guard window?.isVisible == true, !pending else { return }
        pending = true
        DispatchQueue.main.async {
            self.pending = false
            self.model.reload()
            self.updateTitle(self.model.tab, query: self.model.search)
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if let window { Launcher.shared.yieldToSettings(window) }
    }

    func confirmQuit() -> Bool {
        if window?.isKeyWindow == true { window?.makeFirstResponder(nil) }
        guard !model.flushMaps() || model.source?.save() == false else { return true }
        clearSearch()
        show(page: nil)
        return false
    }

    var sourceIsKey: Bool { window?.isKeyWindow == true && model.showsCode }
    var isKey: Bool { window?.isKeyWindow == true }

    func markSourceEdited(_ edited: Bool) { window?.isDocumentEdited = edited }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.makeFirstResponder(nil)
        guard !model.flushMaps() || model.source?.save() == false else { return true }
        clearSearch()
        return false
    }

    func windowWillClose(_ notification: Notification) {
        Launcher.shared.restoreWindowLevel()
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @FocusState private var searching: Bool

    var body: some View {
        NavigationSplitView(
            columnVisibility: Binding(
                get: { model.showsOutline ? .all : .detailOnly },
                set: { model.showsOutline = $0 != .detailOnly })
        ) {
            SettingsSidebar(model: model)
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: 190, ideal: 224, max: 280)
                .clipped()
        } detail: {
            Group {
                if !model.search.trimmingCharacters(in: .whitespaces).isEmpty {
                    SearchResults(model: model)
                } else if model.showsCode, let source = model.source {
                    InitCodeEditor(source: source)
                } else if model.tab == "packages" {
                    PackagesView(model: model)
                } else {
                    PageView(model: model, id: model.tab)
                        .id(model.tab)
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button("Toggle Sidebar", systemImage: "sidebar.leading") {
                        withAnimation { model.showsOutline.toggle() }
                    }
                    .help(model.showsOutline ? "Hide Sidebar" : "Show Sidebar")
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if model.showsCode {
                        Button("Open in Editor", systemImage: "arrow.up.forward.app") {
                            guard model.source?.save() != false else { return }
                            Settings.openConfig(nil, line: model.codeLine())
                        }
                        .help("Open init.lua in Your Editor")
                    }
                    Button(
                        model.showsCode ? "Show Settings" : "Edit init.lua",
                        systemImage: model.showsCode ? "slider.horizontal.3" : "curlybraces"
                    ) { model.toggleCode() }
                    .help(model.showsCode ? "Show Settings (saves init.lua)" : "Edit init.lua")
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .searchable(
            text: Binding(
                get: { model.search },
                set: { text in
                    if model.showsCode, !text.isEmpty {
                        model.toggleCode()
                        guard !model.showsCode else {
                            searching = false
                            return
                        }
                    }
                    model.search = text
                }), placement: .toolbar, prompt: "Search Settings"
        )
        .searchFocused($searching)
        .onChange(of: model.searchRequest) { searching = true }
        .frame(minWidth: 680, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity, alignment: .topLeading)
        .alert(
            "Couldn’t Save Setting",
            isPresented: Binding(get: { model.writeError != nil }, set: { if !$0 { model.writeError = nil } })
        ) {
            Button(model.failedOption?.source.isEmpty == false ? "Open Source" : "Open init.lua") {
                Settings.openConfig(model.failedOption)
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.writeError ?? "")
        }
    }
}

struct PageView: View {
    @ObservedObject var model: SettingsModel
    let id: String

    var body: some View {
        let page = model.page(id) ?? Page(id: id, title: "", icon: "", group: "", options: [])
        Group {
            if page.options.isEmpty {
                Label("No Options", systemImage: "slider.horizontal.3")
                    .foregroundStyle(.secondary)
                    .padding(.top, UI.Space.l)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .settingsColumn()
            } else {
                CategoryForm(model: model, id: id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { Trace.log("Settings page \(id) appeared") }
    }
}

private struct TitlebarInset: NSViewRepresentable {
    @Binding var inset: CGFloat

    final class Probe: NSView {
        var report: (CGFloat) -> Void = { _ in }
        private var observation: NSKeyValueObservation?
        private var latest: CGFloat?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observation = window?.observe(\.contentLayoutRect, options: [.new]) { [weak self] _, _ in self?.measure() }
            measure()
        }

        override func layout() {
            super.layout()
            measure()
        }

        func measure() {
            guard let window else { return }
            let top = convert(bounds, to: nil).maxY
            let inset = max(0, ceil(top - window.contentLayoutRect.maxY))
            guard inset != latest else { return }
            latest = inset
            DispatchQueue.main.async { [weak self] in
                guard let self, self.latest == inset else { return }
                self.report(inset)
            }
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ view: Probe, context: Context) {
        view.report = { if inset != $0 { inset = $0 } }
        view.measure()
    }
}

private struct CategoryForm: View {
    @ObservedObject var model: SettingsModel
    let id: String
    @State private var position: ScrollPosition
    @State private var titlebarInset: CGFloat = 0
    @State private var measuring: String?
    @State private var targetFrame: CGRect?
    @State private var visibleRows: [String] = []

    init(model: SettingsModel, id: String) {
        self.model = model
        self.id = id
        var initial = ScrollPosition(idType: String.self)
        if model.pendingScroll(in: id) == nil, let saved = model.positions[id] {
            initial.scrollTo(id: saved, anchor: Self.anchor(saved))
        } else if let offset = model.offsets[id] {
            initial.scrollTo(y: offset)
        }
        _position = State(initialValue: initial)
    }

    private struct Row: Identifiable {
        enum Content {
            case preview, emptyPackages, family(String), package([String: Any]), tab(String), group(String), subgroup(
                String), option(Opt)
        }
        let id: String
        let content: Content
        var top = false
        var bottom = false
    }

    private func rows() -> [Row] {
        var rows: [Row] = []
        if id == "packages" {
            if model.packages.isEmpty {
                return [Row(id: "empty-packages", content: .emptyPackages)]
            }
            let pages = Dictionary(
                model.pages.filter { $0.group != "Zwei" }.map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first })
            for family in model.families {
                rows.append(Row(id: "family|" + family.name, content: .family(family.name)))
                for package in family.packages {
                    let name = package.str("name")
                    rows.append(Row(id: SettingsAnchor.package(name), content: .package(package)))
                    if let page = pages[name] { appendPage(page, to: &rows) }
                }
            }
        } else if let page = model.page(id) {
            if id == "appearance" { rows.append(Row(id: "preview", content: .preview)) }
            appendPage(page, to: &rows)
        }
        return rows
    }

    private func appendPage(_ page: Page, to rows: inout [Row]) {
        for tab in page.tabs {
            if let title = page.tabTitle(tab) {
                rows.append(Row(id: SettingsAnchor.section(page.id, tab), content: .tab(title)))
            }
            for group in page.sections(tab: tab) {
                guard let first = group.subs.first?.opts.first else { continue }
                if let title = page.groupTitle(group.group, tab: tab) {
                    rows.append(Row(id: SettingsAnchor.group(first.key), content: .group(title)))
                }
                let start = rows.count
                for sub in group.subs {
                    let options = sub.opts.filter { SettingsAnchor.drawsOption($0.key) }
                    if let title = page.subgroupTitle(sub.sub, group: group.group, tab: tab),
                        let key = options.first?.key
                    {
                        rows.append(Row(id: SettingsAnchor.subgroup(key), content: .subgroup(title)))
                    }
                    for option in options {
                        rows.append(Row(id: SettingsAnchor.option(option.key), content: .option(option)))
                    }
                }
                if rows.count > start {
                    rows[start].top = true
                    rows[rows.count - 1].bottom = true
                }
            }
        }
    }

    var body: some View {
        let content = rows()
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(content) { row in
                        VStack(alignment: .leading, spacing: 0) { item(row) }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .onGeometryChange(for: CGRect?.self) { geometry in
                                measuring == row.id ? geometry.frame(in: .named("settings-detail")) : nil
                            } action: { frame in
                                if measuring == row.id { targetFrame = frame }
                            }
                            .id(row.id)
                    }
                }
                .scrollTargetLayout()
                .padding(.vertical, UI.Space.l)
                .settingsColumn()
            }
            .scrollEdgeEffectStyle(.hard, for: .top)
            .scrollClipDisabled(false)
            .clipped()
            .coordinateSpace(name: "settings-detail")
            .background {
                TitlebarInset(inset: $titlebarInset).allowsHitTesting(false).accessibilityHidden(true)
            }
            .scrollPosition($position, anchor: .top)
            .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.05) { visibleRows = $0 }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                model.offsets[id] = max(0, offset)
                if measuring == nil, position.isPositionedByUser {
                    model.positions[id] = position.viewID(type: String.self)
                }
            }
            .task(id: model.focusRequest) {
                guard let target = model.pendingScroll(in: id),
                    let index = content.firstIndex(where: { $0.id == target })
                else { return }
                let indices = Dictionary(
                    content.enumerated().map { ($0.element.id, $0.offset) },
                    uniquingKeysWith: { first, _ in first })
                let request = model.focusRequest
                targetFrame = nil
                measuring = target
                defer {
                    if model.focusRequest == request { measuring = nil }
                }
                await Task.yield()
                guard !Task.isCancelled, model.focusRequest == request, model.focusPage == id else { return }
                if index == 0 {
                    position.scrollTo(edge: .top)
                } else {
                    reader.scrollTo(target, anchor: Self.anchor(target))
                }
                for _ in 0..<5 {
                    try? await Task.sleep(for: .milliseconds(38))
                    guard !Task.isCancelled, model.focusRequest == request, model.focusPage == id else { return }
                    guard index != 0 else { break }
                    let offset = model.offsets[id, default: 0]
                    let nearby = visibleRows.compactMap { indices[$0] }
                    if let first = nearby.min(), index < first {
                        position.scrollTo(y: max(0, offset - min(675, CGFloat(first - index) * 42)))
                    } else if let last = nearby.max(), index > last {
                        position.scrollTo(y: offset + min(675, CGFloat(index - last) * 42))
                    } else if let frame = targetFrame {
                        if target.hasPrefix("option|"), visibleRows.contains(target) { break }
                        let adjustment = frame.minY - (titlebarInset + 12)
                        guard abs(adjustment) > 1 else { break }
                        position.scrollTo(y: max(0, offset + adjustment))
                    } else {
                        reader.scrollTo(target, anchor: Self.anchor(target))
                    }
                }
                model.didScroll(request, to: target, in: id)
                measuring = nil
                try? await Task.sleep(for: .seconds(1.6))
                guard !Task.isCancelled, model.focusRequest == request, model.focusPage == id else { return }
                if model.focus != nil { model.focus = nil }
            }
        }
    }

    @ViewBuilder private func item(_ row: Row) -> some View {
        switch row.content {
        case .preview:
            AppearancePreview(model: model).padding(.bottom, UI.Space.m)
        case .emptyPackages:
            Label("No Packages", systemImage: "shippingbox").foregroundStyle(.secondary).padding(.vertical, UI.Space.l)
        case .family(let title):
            Text(title).font(.title3.weight(.semibold))
                .padding(.top, UI.Space.xl).padding(.bottom, UI.Space.xxs)
                .accessibilityAddTraits(.isHeader)
        case .package(let package):
            PackageRow(model: model, p: package)
                .padding(UI.Space.m)
                .background(Color.primary.opacity(0.045), in: .rect(cornerRadius: UI.Radius.tile))
                .padding(.top, UI.Space.m)
                .padding(.bottom, UI.Space.xs)
        case .tab(let title):
            Text(title).font(.title2.weight(.semibold))
                .padding(.top, UI.Space.m).padding(.bottom, UI.Space.xs)
                .accessibilityAddTraits(.isHeader)
        case .group(let title):
            if !title.isEmpty {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, UI.Space.xs).padding(.top, UI.Space.m).padding(.bottom, UI.Space.s)
                    .accessibilityAddTraits(.isHeader)
            } else {
                Color.clear.frame(height: 8).accessibilityHidden(true)
            }
        case .subgroup(let title):
            card(row) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
            }
        case .option(let option):
            card(row) {
                if Looks.replaced.contains(option.key) {
                    Looks.picker(model, key: option.key).padding(.vertical, UI.Space.xs)
                        .settingMenu(option, reset: { model.reset(option.key) })
                } else {
                    OptionRow(
                        opt: option, set: { [weak model] in _ = model?.set(option.key, $0) },
                        reset: { [weak model] in model?.reset(option.key) }, drafts: model)
                }
                if option.key == "launcher.aliases" { AliasConflicts(model: model).padding(.top, 6) }
            }
            .id(model.rowID(option.key))
            .task(id: option.key == "launcher.aliases" ? model.aliasRevision : nil) {
                if option.key == "launcher.aliases" { model.refreshAliasConflicts() }
            }
        }
    }

    private func card(_ row: Row, @ViewBuilder content: () -> some View) -> some View {
        let upper = row.top ? UI.Radius.tile : 0
        let lower = row.bottom ? UI.Radius.tile : 0
        let selected = model.focus.map { !model.focusGroup && SettingsAnchor.visibleOption($0) == row.id } ?? false
        return VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, UI.Space.m).padding(.vertical, UI.Space.s)
            .background(
                selected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.045),
                in: UnevenRoundedRectangle(
                    topLeadingRadius: upper, bottomLeadingRadius: lower,
                    bottomTrailingRadius: lower, topTrailingRadius: upper)
            )
            .overlay(alignment: .bottom) {
                if !row.bottom { Divider().padding(.horizontal, UI.Space.m) }
            }
    }

    private static func anchor(_ target: String) -> UnitPoint {
        target.hasPrefix("option|") ? .center : .top
    }
}

struct OptionsForm: View {
    @ObservedObject var model: SettingsModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let sections: [Page.Section]
    var header: (Page.Section) -> AnyView
    var showsSubgroup: ((Page.Section, String) -> Bool)?

    var reveal: ((Opt) -> Void)?

    private var showsAliases: Bool {
        sections.contains { $0.subs.contains { $0.opts.contains { $0.key == "launcher.aliases" } } }
    }

    var body: some View {
        ScrollViewReader { proxy in
            List { rows }
                .listStyle(.plain)
                .contentMargins(.horizontal, 0, for: .scrollContent)
                .settingsColumn()
                .onAppear {
                    if showsAliases { model.refreshAliasConflicts() }
                    scroll(proxy)
                }
                .onChange(of: model.focusRequest) { _, _ in scroll(proxy) }
                .onChange(of: model.aliasRevision) { _, _ in
                    if showsAliases { model.refreshAliasConflicts() }
                }
        }
    }

    @ViewBuilder private var rows: some View {
        let insets = EdgeInsets(top: UI.Space.s, leading: 0, bottom: UI.Space.s, trailing: 0)
        ForEach(sections, id: \.group) { s in
            Section {
                ForEach(s.subs, id: \.sub) { sub in
                    if !sub.sub.isEmpty, showsSubgroup?(s, sub.sub) != false {
                        Text(sub.sub)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(sub.opts) { o in
                        OptionRow(
                            opt: o, set: { [weak model] v in _ = model?.set(o.key, v) },
                            reset: { [weak model] in model?.reset(o.key) }, drafts: model,
                            reveal: reveal.map { show in { show(o) } }
                        )
                        .id(model.rowID(o.key))
                        .listRowInsets(insets)
                        .listRowBackground(model.focus == o.key ? Color.accentColor.opacity(0.12) : nil)
                        if o.key == "launcher.aliases" { AliasConflicts(model: model) }
                    }
                }
            } header: {
                header(s)
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        guard let key = model.focus,
            let section = sections.first(where: { $0.subs.contains { $0.opts.contains { $0.key == key } } })
        else { return }
        let heading = model.focusGroup && !section.group.isEmpty
        let target = heading ? "group|" + key : model.rowID(key)
        let request = model.focusRequest
        let motion: Animation? = reduceMotion ? nil : .easeOut(duration: 0.16)
        DispatchQueue.main.async {
            guard model.focusRequest == request else { return }
            withAnimation(motion) { proxy.scrollTo(target, anchor: heading ? .top : .center) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if model.focusRequest == request, model.focus == key { withAnimation(motion) { model.focus = nil } }
        }
    }
}

struct SearchResults: View {
    @ObservedObject var model: SettingsModel

    private func show(_ option: Opt, in page: Page) {
        model.search = ""
        model.open(page.id, package: page.group != "Zwei", sub: option.tab, focus: option.key)
    }

    var body: some View {
        let hits = model.pages.flatMap { page in
            page.tabs.flatMap { tab in
                page.sections(tab: tab, keep: model.matches).compactMap { section in
                    section.subs.first?.opts.first.map { (page: page, key: $0.key, section: section) }
                }
            }
        }
        if hits.isEmpty {
            Form {
                Label("No Matching Settings", systemImage: "magnifyingglass")
                    .foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
        } else {
            let headers = Dictionary(
                hits.map { ($0.key, ($0.page, $0.section.group)) },
                uniquingKeysWith: { first, _ in first })
            let owners = Dictionary(
                hits.flatMap { entry in
                    entry.section.subs.flatMap(\.opts).map { ($0.key, entry.page) }
                }, uniquingKeysWith: { first, _ in first })
            OptionsForm(
                model: model, sections: hits.map { (group: $0.key, subs: $0.section.subs) },
                header: { row in
                    guard let (page, group) = headers[row.group], let first = row.subs.first?.opts.first else {
                        return AnyView(EmptyView())
                    }
                    var parts = [page.title]
                    for label in [first.tab, group] where !label.isEmpty && !parts.contains(label) {
                        parts.append(label)
                    }
                    let title = parts.joined(separator: " › ")
                    return AnyView(
                        HStack {
                            Text(title)
                            Spacer()
                            Button("Show") { show(first, in: page) }
                                .buttonStyle(.link)
                                .font(.callout)
                        })
                },
                showsSubgroup: { row, subgroup in
                    guard let (page, group) = headers[row.group], let first = row.subs.first?.opts.first else {
                        return true
                    }
                    return ![page.title, first.tab, group].contains(subgroup)
                },
                reveal: { option in
                    if let page = owners[option.key] { show(option, in: page) }
                })
        }
    }
}

private struct AliasConflicts: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        if !model.aliasConflicts.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label("Shared Aliases", systemImage: "exclamationmark.triangle")
                    .font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(model.aliasConflicts) { conflict in
                    LabeledContent(conflict.id) {
                        Text(conflict.owners.joined(separator: ", ")).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct PackagesView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        CategoryForm(model: model, id: "packages")
            .onAppear { Trace.log("Settings packages appeared") }
    }
}

private extension View {
    func settingsColumn() -> some View {
        frame(maxWidth: 684)
            .padding(.horizontal, UI.Space.xl)
            .frame(maxWidth: .infinity)
    }
}
