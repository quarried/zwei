import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct Look {
    let theme: Theme
    let aliases: [String: String]
    let shortcuts: [String: String]
}

enum Looks {
    private(set) static var presets: [String: [String: Any]] = [:]

    static func invalidate() { presets = [:] }

    static func load(_ option: [String: Any]) {
        presets = option["themes"] as? [String: [String: Any]] ?? [:]
    }

    private static func refresh() {
        load(Core.dict("config.get", ["key": "appearance.theme"]))
    }

    static func values(_ model: SettingsModel, theme: String? = nil, draft: [String: Any] = [:]) -> [String: Any] {
        values(options(model), theme: theme, draft: draft)
    }

    static func options(_ model: SettingsModel) -> [Opt] {
        let relevant = Set(
            [
                "launcher.aliases", "launcher.shortcuts", "launcher.preview", "launcher.placeholder",
                "launcher.max_results",
            ]
                + Theme.keyDefaults.keys.map { "keys." + $0 })
        let appearance = model.page("appearance")?.options ?? []
        let existing = Set(appearance.map(\.key))
        return appearance
            + model.pages.flatMap(\.options).filter { relevant.contains($0.key) && !existing.contains($0.key) }
    }

    static func values(_ options: [Opt], theme: String? = nil, draft: [String: Any] = [:]) -> [String: Any] {
        if presets.isEmpty { refresh() }
        let name =
            theme ?? draft["appearance.theme"] as? String ?? options.first { $0.key == "appearance.theme" }?.value
            as? String ?? "glass"
        let preset = presets[name] ?? [:]
        var out: [String: Any] = [:]
        for o in options {
            out[o.key] = o.origin == "settings" || o.origin == "code" ? o.value : preset[o.key] ?? o.def
        }
        out["appearance.theme"] = name
        for (k, v) in draft where k != "appearance.theme" { out[k] = v }
        return out
    }

    static func look(_ v: [String: Any]) -> Look {
        let aliases = v["launcher.aliases"] as? [String: String] ?? [:]
        var names: [String: String] = [:]
        for (alias, target) in aliases {
            guard let id = Mini.targets[target.lowercased()] else { continue }
            if let old = names[id], (old.count, old) <= (alias.count, alias) { continue }
            names[id] = alias
        }
        return Look(
            theme: Theme.make(v), aliases: names, shortcuts: v["launcher.shortcuts"] as? [String: String] ?? [:])
    }

    static func overrides(_ model: SettingsModel) -> [String] {
        if presets.isEmpty { refresh() }
        guard let theme = model.optionValue("appearance.theme") as? String, let preset = presets[theme] else {
            return []
        }
        return (model.page("appearance")?.options ?? []).filter {
            $0.managed && $0.resettable && $0.key != "appearance.theme" && preset[$0.key] != nil
        }.map(\.key)
    }

    static func title(_ name: String) -> String {
        if presets.isEmpty { refresh() }
        if let t = presets[name]?["title"] as? String, !t.isEmpty { return t }
        return name.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}

final class LookDraft: ObservableObject {
    static let shared = LookDraft()
    @Published var values: [String: Any] = [:]
}

enum Mini {
    struct Parts: Hashable {
        var rows = 5
        var detail = true
        var footer = true
        var barWidth: CGFloat = .infinity
    }

    static let full = Parts()
    static let card = Parts(rows: 3, detail: false, footer: false, barWidth: 360)
    static let swatch = Parts(rows: 2, detail: false, footer: false, barWidth: 360)

    static let query = "s"
    static let section = "Top Hits"
    static let selectedIndex = 1
    static let settings = "app:/System/Applications/System Settings.app"
    static let items: [[String: Any]] = [
        [
            "title": "Safari", "subtitle": "Application", "icon": "app:/Applications/Safari.app", "hl": [0],
            "mark": "running",
        ],
        ["title": "System Settings", "subtitle": "Application", "icon": settings, "hl": [0]],
        [
            "title": "Search Files", "id": "files.search_files", "subtitle": "Files", "icon": "symbol:magnifyingglass",
            "plugin_symbol": true, "hl": [0],
        ],
        [
            "title": "Screenshot", "subtitle": "Utility", "icon": "app:/System/Applications/Utilities/Screenshot.app",
            "hl": [0],
        ],
        [
            "title": "Sleep", "id": "system.sleep", "subtitle": "System", "icon": "symbol:moon", "plugin_symbol": true,
            "hl": [0],
        ],
    ]
    static let targets = items.reduce(into: [String: String]()) { map, item in
        let id = item.str("id").ifEmpty(String(item.str("icon").dropFirst(4)))
        map[item.str("title").lowercased()] = id
        map[id.lowercased()] = id
    }
    static let icons = Set(items.map { $0.str("icon") })
    static let actions: [String: Any] = [
        "actions": [["name": "Open", "key": "enter"]]
    ]

    struct Layout {
        let theme: Theme
        let parts: Parts

        var rows: Int { max(0, min(parts.rows, Mini.items.count, theme.maxRows, theme.maxResults)) }
        var selected: Int { min(Mini.selectedIndex, rows - 1) }
        var split: Bool { !theme.singleLine && parts.detail && theme.preview != "never" && rows > 0 }
        var sectionHeight: CGFloat { theme.sections && rows > 0 ? theme.sectionHeight : 0 }
        var footerHeight: CGFloat { parts.footer && theme.footer && rows > 0 ? theme.footerHeight : 0 }
        var bodyHeight: CGFloat {
            guard rows > 0 else { return 0 }
            let list = theme.listInset * 2 + sectionHeight + CGFloat(rows) * theme.rowHeight
            return split ? max(list, LauncherLayout.minimumPreviewHeight) : list
        }
        var size: CGSize {
            let width = LauncherLayout.panelWidth(theme, split: split).rounded()
            if theme.singleLine { return CGSize(width: min(width, parts.barWidth), height: theme.barHeight) }
            return CGSize(width: width, height: theme.headerHeight + (rows > 0 ? 1 : 0) + bodyHeight + footerHeight)
        }
    }

    static func scale(_ theme: Theme, _ parts: Parts, width: CGFloat, height: CGFloat) -> CGFloat {
        let real = size(theme, parts)
        return min(width / real.width, height / real.height)
    }

    static func size(_ t: Theme, _ p: Parts) -> CGSize { Layout(theme: t, parts: p).size }
}

private struct MiniContent: NSViewRepresentable {
    let look: Look
    let parts: Mini.Parts

    func makeNSView(context: Context) -> MiniContentView { MiniContentView(frame: .zero) }
    func updateNSView(_ view: MiniContentView, context: Context) {
        view.apply(look, parts: parts)
    }
}

private final class MiniContentView: DrawnView {
    private let header = HeaderView()
    private let divider = Hairline()
    private let section = SectionCell()
    private let selection = SelectionPill()
    private let strip = BarStrip()
    private let footer = FooterView()
    private let detail = PreviewHeader()
    private let spec = Spec()
    private var cells: [ItemCell] = []
    private var iconObserver: NSObjectProtocol?
    private var layoutSpec: Mini.Layout?
    private var detailFrame: NSRect = .zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
        header.field.isEditable = false
        header.field.isSelectable = false
        header.field.stringValue = Mini.query
        section.title = Mini.section
        spec.title = Mini.items[Mini.selectedIndex].str("title")
        spec.subtitle = "Application · 26.0"
        spec.meta = [("Kind", "Application"), ("Size", "48.2 MB"), ("Opened", "Today, 09:41")]
        for view in [header, divider, section, selection, strip, footer, detail] as [NSView] {
            addSubview(view)
        }
        iconObserver = NotificationCenter.default.addObserver(forName: Icons.didLoad, object: nil, queue: .main) {
            [weak self] event in
            guard let self else { return }
            if let specs = event.userInfo?["specs"] as? Set<String>, specs.isDisjoint(with: Mini.icons),
                !specs.contains(self.layoutSpec?.theme.searchIcon ?? "")
            {
                return
            }
            self.refreshIcons()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let iconObserver { NotificationCenter.default.removeObserver(iconObserver) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func apply(_ look: Look, parts: Mini.Parts) {
        let theme = look.theme
        let items = Mini.items.map { item in
            var row = item
            if let id = Mini.targets[item.str("title").lowercased()] {
                row["alias"] = look.aliases[id]
                row["shortcut"] = look.shortcuts[id]
            }
            return row
        }
        strip.items = items
        let geometry = Mini.Layout(theme: theme, parts: parts)
        layoutSpec = geometry
        let base = theme.appearance ?? NSApp.effectiveAppearance
        appearance = Backdrop.ink(theme, in: base) ?? theme.appearance
        header.apply(theme)
        divider.previewTheme = theme
        section.previewTheme = theme
        selection.previewTheme = theme
        strip.previewTheme = theme
        detail.theme = theme
        strip.selected = theme.singleLine ? geometry.selected : -1
        footer.previewTheme = theme
        footer.total = geometry.rows
        footer.update(detail: Mini.actions, item: nil, view: [:])
        while cells.count < geometry.rows {
            let item = ItemCell()
            cells.append(item)
            addSubview(item)
        }
        for (i, cell) in cells.enumerated() {
            cell.previewTheme = theme
            cell.item = items[i]
            cell.hasNextResult = i + 1 < geometry.rows
            cell.previewSelected = i == geometry.selected
            cell.isHidden = i >= geometry.rows || theme.singleLine
        }
        refreshIcons()
        needsLayout = true
    }

    private func refreshIcons() {
        header.updateIcon()
        strip.needsDisplay = true
        cells.forEach { $0.needsDisplay = true }
        if let geometry = layoutSpec, geometry.split {
            let selected = Mini.items[geometry.selected]
            spec.title = selected.str("title")
            spec.subtitle = geometry.selected == Mini.selectedIndex ? "Application · 26.0" : selected.str("subtitle")
            spec.icon = Icons.artwork(selected.str("icon"), size: 36, fallback: "app")
            detail.spec = spec
        }
    }

    override func layout() {
        super.layout()
        guard let geometry = layoutSpec else { return }
        let t = geometry.theme
        let size = geometry.size
        if bounds.size != size { bounds = NSRect(origin: .zero, size: size) }
        strip.isHidden = !t.singleLine
        if t.singleLine {
            let queryWidth = LauncherLayout.barQueryWidth(size.width)
            header.frame = NSRect(x: 0, y: 0, width: queryWidth, height: size.height)
            strip.frame = NSRect(x: queryWidth, y: 0, width: size.width - queryWidth, height: size.height)
            for v in [divider, section, footer, detail] as [NSView] { v.isHidden = true }
            selection.move(to: nil, animated: false)
            needsDisplay = true
            return
        }
        let top = size.height - t.headerHeight
        let body = NSRect(x: 0, y: geometry.footerHeight, width: size.width, height: geometry.bodyHeight)
        let list = LauncherLayout.listFrame(in: body, theme: t, split: geometry.split)
        header.frame = NSRect(x: 0, y: top, width: size.width, height: t.headerHeight)
        divider.frame = NSRect(x: 0, y: top - 1, width: size.width, height: 1)
        divider.isHidden = geometry.rows == 0
        footer.frame = NSRect(x: 0, y: 0, width: size.width, height: geometry.footerHeight)
        footer.isHidden = geometry.footerHeight == 0
        var y = list.maxY - t.listInset - geometry.sectionHeight
        section.frame = NSRect(x: list.minX, y: y, width: list.width, height: geometry.sectionHeight)
        section.isHidden = geometry.sectionHeight == 0
        for (i, cell) in cells.prefix(geometry.rows).enumerated() {
            y -= t.rowHeight
            cell.frame = NSRect(x: list.minX, y: y, width: list.width, height: t.rowHeight)
            if i == geometry.selected {
                selection.move(to: LauncherLayout.selectionFrame(in: cell.frame, width: list.width), animated: false)
            }
        }
        if geometry.rows == 0 { selection.move(to: nil, animated: false) }
        selection.updateLayer()
        detailFrame = NSRect(
            x: t.previewLeft ? body.minX : list.maxX, y: body.minY,
            width: body.width - list.width, height: body.height)
        let height = detail.height(fitting: body.height)
        detail.frame = NSRect(x: detailFrame.minX, y: body.maxY - height, width: detailFrame.width, height: height)
        detail.isHidden = !geometry.split
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let geometry = layoutSpec, geometry.split else { return }
        PreviewHeader.drawDivider(
            in: detailFrame, previewLeft: geometry.theme.previewLeft, theme: geometry.theme, view: self)
    }
}

@MainActor
final class Wallpaper: ObservableObject {
    static let shared = Wallpaper()
    @Published var image: NSImage = Wallpaper.sample
    private struct Source: Equatable {
        let screen: NSNumber
        let url: URL
    }
    private var source: Source?
    private var generation = 0

    private static func desktopSource() -> Source? {
        guard let screen = NSScreen.main,
            let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
            let url = NSWorkspace.shared.desktopImageURL(for: screen), !Self.guarded(url)
        else { return nil }
        return Source(screen: id, url: url)
    }

    private static func guarded(_ url: URL) -> Bool {
        let home = NSHomeDirectory(), p = url.standardizedFileURL.path
        return p.hasPrefix("/Volumes/")
            || ["Desktop", "Documents", "Downloads", "Library/Mobile Documents"].contains {
                p.hasPrefix(home + "/" + $0 + "/")
            }
    }

    func load() {
        let next = Self.desktopSource()
        guard source != next else { return }
        source = next
        generation += 1
        let request = generation
        if image !== Self.sample { image = Self.sample }
        guard let url = next?.url else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let opts =
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1400,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ] as CFDictionary
            let cg =
                Icons.localFile(url)
                ? CGImageSourceCreateWithURL(url as CFURL, nil).flatMap {
                    CGImageSourceCreateThumbnailAtIndex($0, 0, opts)
                } : nil
            DispatchQueue.main.async {
                guard self.generation == request else { return }
                if let cg {
                    self.image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                } else {
                    self.source = nil
                }
            }
        }
    }

    static let sample: NSImage = NSImage(size: NSSize(width: 960, height: 600), flipped: false) { r in
        let colors = [
            NSColor(srgbRed: 0.16, green: 0.25, blue: 0.45, alpha: 1),
            NSColor(srgbRed: 0.42, green: 0.36, blue: 0.62, alpha: 1),
            NSColor(srgbRed: 0.86, green: 0.55, blue: 0.47, alpha: 1),
            NSColor(srgbRed: 0.97, green: 0.80, blue: 0.58, alpha: 1),
        ]
        NSGradient(colors: colors)?.draw(in: r, angle: 35)
        let glow = NSGradient(
            starting: NSColor.white.withAlphaComponent(0.35), ending: NSColor.white.withAlphaComponent(0))
        glow?.draw(
            in: NSBezierPath(
                ovalIn: NSRect(x: r.width * 0.45, y: r.height * 0.35, width: r.width * 0.7, height: r.height * 0.9)),
            relativeCenterPosition: .zero)
        return true
    }
}

struct MaterialSurface: NSViewRepresentable {
    let theme: Theme

    func makeNSView(context: Context) -> Backdrop {
        Backdrop(frame: .zero, within: true, theme: theme)
    }

    func updateNSView(_ b: Backdrop, context: Context) { b.apply(theme) }
}

struct MiniLauncher: View {
    let look: Look
    let parts: Mini.Parts
    let scale: CGFloat

    var body: some View {
        var t = look.theme
        let real = Mini.size(t, parts)
        let r = Theme.clampedRadius(t.radius, for: real) * scale
        t.radius = r
        return ZStack {
            MaterialSurface(theme: t)
            MiniContent(look: look, parts: parts)
                .allowsHitTesting(false)
        }
        .frame(width: real.width * scale, height: real.height * scale)
        .clipShape(.rect(cornerRadius: r, style: .continuous))
        .shadow(color: .black.opacity(t.shadow ? 0.28 : 0), radius: max(2, 18 * scale), y: max(1, 6 * scale))
        .accessibilityHidden(true)
    }
}

struct AppearancePreview: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject private var draft = LookDraft.shared
    @ObservedObject private var wall = Wallpaper.shared
    var height: CGFloat = 190

    var body: some View {
        let look = Looks.look(Looks.values(model, draft: draft.values))
        GeometryReader { g in
            let real = Mini.size(look.theme, Mini.full)
            let scale = max(0.05, min((g.size.width - 48) / real.width, (g.size.height - 36) / real.height, 1))
            ZStack {
                Image(nsImage: wall.image).resizable().aspectRatio(contentMode: .fill).frame(
                    width: g.size.width, height: g.size.height
                ).clipped()
                MiniLauncher(look: look, parts: Mini.full, scale: scale)
            }
        }
        .frame(height: height)
        .clipShape(.rect(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator, lineWidth: 0.5))
        .onAppear { wall.load() }
        .accessibilityElement()
        .accessibilityLabel(
            "Launcher preview, \(MaterialSwatch.titles[look.theme.material] ?? look.theme.material) material")
    }
}

struct MaterialSwatch: View {
    let material: String
    let look: Look
    let selected: Bool
    @ObservedObject private var wall = Wallpaper.shared

    static let titles = ["glass": "Glass", "clear": "Clear", "blur": "Blur", "solid": "Solid"]

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Image(nsImage: wall.image).resizable().aspectRatio(contentMode: .fill).frame(width: 128, height: 80)
                    .clipped()
                MiniLauncher(
                    look: look, parts: Mini.swatch, scale: Mini.scale(look.theme, Mini.swatch, width: 112, height: 66))
            }
            .frame(width: 128, height: 80)
            .clipShape(.rect(cornerRadius: 8, style: .continuous))
            .overlay(Ring(selected: selected, radius: 8))
            Text(Self.titles[material] ?? material.capitalized).font(.callout).foregroundStyle(
                selected ? .primary : .secondary)
        }
        .contentShape(Rectangle())
    }
}

struct MaterialPicker: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject private var draft = LookDraft.shared
    @State private var opacity: Double = 0

    var body: some View {
        let base = Looks.values(model, draft: draft.values)
        let current = base.str("appearance.material")
        let saved = (model.option("appearance.opacity")?.value as? NSNumber)?.doubleValue ?? 0
        let material = model.option("appearance.material")
        let opacityOption = model.option("appearance.opacity")
        let materialLocked = material?.locked == true
        let opacityLocked = opacityOption?.locked == true
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 132, maximum: 154), spacing: 12)], alignment: .leading,
                spacing: 12
            ) {
                ForEach(["glass", "clear", "blur", "solid"], id: \.self) { m in
                    Button {
                        model.set("appearance.material", m)
                    } label: {
                        MaterialSwatch(
                            material: m, look: Looks.look(base.merging(["appearance.material": m]) { $1 }),
                            selected: m == current)
                    }
                    .buttonStyle(PreviewCardButtonStyle())
                    .accessibilityLabel(MaterialSwatch.titles[m] ?? m)
                    .accessibilityAddTraits(m == current ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .disabled(materialLocked)
            if material?.origin == "code" || material?.computed == true {
                CodeSettingNotice(
                    title: materialLocked ? "Material is set by Lua" : "Material is saved in init.lua", option: material
                )
            }
            LabeledContent("Background Opacity") {
                HStack {
                    Slider(
                        value: Binding(
                            get: { opacity },
                            set: {
                                opacity = $0
                                draft.values["appearance.opacity"] = $0
                            }), in: 0...1, step: 0.05
                    ) { editing in
                        guard !editing else { return }
                        if !model.set("appearance.opacity", opacity) { opacity = saved }
                        draft.values["appearance.opacity"] = nil
                    }
                    .frame(maxWidth: 200)
                    .disabled(current == "solid" || opacityLocked)
                    Text("\(Int((opacity * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary).frame(
                        width: 44, alignment: .trailing)
                }
            }
            .id(model.rowID("appearance.opacity"))
            .settingMenu(opacityOption, reset: { model.reset("appearance.opacity") })
            if opacityOption?.origin == "code" || opacityOption?.computed == true {
                CodeSettingNotice(
                    title: opacityLocked ? "Opacity is set by Lua" : "Opacity is saved in init.lua",
                    option: opacityOption)
            }
        }
        .onAppear { opacity = saved }
        .onChange(of: saved) { _, v in opacity = v }
        .onDisappear { draft.values["appearance.opacity"] = nil }
    }
}

struct ThemeCard: View {
    let name: String
    let look: Look
    let selected: Bool
    @ObservedObject private var wall = Wallpaper.shared

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .top) {
                Image(nsImage: wall.image).resizable().aspectRatio(contentMode: .fill).frame(width: 148, height: 92)
                    .clipped()
                MiniLauncher(
                    look: look, parts: Mini.card, scale: Mini.scale(look.theme, Mini.card, width: 128, height: 68)
                ).padding(.top, 12)
            }
            .frame(width: 148, height: 92)
            .clipShape(.rect(cornerRadius: 9, style: .continuous))
            .overlay(Ring(selected: selected, radius: 9))
            .overlay(alignment: .bottomTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor).font(.title3).padding(5)
                }
            }
            Text(Looks.title(name)).font(.callout).lineLimit(1).foregroundStyle(selected ? .primary : .secondary)
        }
        .contentShape(Rectangle())
    }
}

struct ThemePicker: View {
    @ObservedObject var model: SettingsModel
    @State private var firstVisible: String?
    @State private var group = "all"

    private var categories: some View {
        Picker("Theme group", selection: $group) {
            Text("All").tag("all")
            Text("Adaptive").tag("auto")
            Text("Light").tag("light")
            Text("Dark").tag("dark")
            Text("Top Edge").tag("edge")
        }.labelsHidden()
    }

    private func category(_ name: String) -> String {
        let preset = Looks.presets[name] ?? [:]
        if Theme.topModes.contains(preset.str("appearance.layout")) { return "edge" }
        let scheme = preset.str("appearance.scheme")
        return ["light", "dark"].contains(scheme) ? scheme : "auto"
    }

    var body: some View {
        let opt = model.option("appearance.theme")
        let current = opt?.value as? String ?? "glass"
        let options = Looks.options(model)
        let custom = Looks.overrides(model)
        let locked = opt?.locked == true
        let names = opt?.choices ?? []
        let matches = names.filter { group == "all" || category($0) == group }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ViewThatFits(in: .horizontal) {
                    categories.pickerStyle(.segmented).fixedSize()
                    categories.pickerStyle(.menu).frame(maxWidth: 132)
                }
                Spacer(minLength: 4)
                Menu {
                    ForEach(
                        names.sorted { Looks.title($0).localizedStandardCompare(Looks.title($1)) == .orderedAscending },
                        id: \.self
                    ) { name in
                        Button {
                            if model.set("appearance.theme", name) {
                                group = "all"
                                firstVisible = name
                            }
                        } label: {
                            if current == name {
                                Label(Looks.title(name), systemImage: "checkmark")
                            } else {
                                Text(Looks.title(name))
                            }
                        }
                    }
                } label: {
                    Text(Looks.title(current)).lineLimit(1)
                }
                .frame(minWidth: 94, maxWidth: 156)
                .disabled(locked)
                .accessibilityLabel("Choose theme, \(Looks.title(current))")
            }
            if !names.contains(current) {
                Label("Unknown theme “\(current)”. Choose an available theme.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
            }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(matches, id: \.self) { name in
                        Button {
                            model.set("appearance.theme", name)
                        } label: {
                            ThemeCard(
                                name: name, look: Looks.look(Looks.values(options, theme: name)),
                                selected: name == current)
                        }
                        .buttonStyle(PreviewCardButtonStyle())
                        .accessibilityLabel(Looks.title(name))
                        .accessibilityAddTraits(name == current ? .isSelected : [])
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 4)
            }
            .frame(height: 124)
            .scrollPosition(id: $firstVisible, anchor: .leading)
            .onChange(of: group) { _, _ in firstVisible = matches.contains(current) ? current : matches.first }
            .onChange(of: current) { _, name in
                if !matches.contains(name) { group = "all" }
                firstVisible = name
            }
            .disabled(locked)
            if opt?.origin == "code" || opt?.computed == true {
                CodeSettingNotice(title: locked ? "Theme is set by Lua" : "Theme is saved in init.lua", option: opt)
            }
            if !custom.isEmpty {
                HStack {
                    Text(
                        custom.count == 1
                            ? "1 editable override for this theme."
                            : "\(custom.count) editable overrides for this theme."
                    )
                    .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Use Theme Settings") {
                        model.reset(custom)
                    }
                    .buttonStyle(.glass)
                    .help(custom.joined(separator: ", "))
                }
            }
        }
        .onAppear {
            if firstVisible == nil { firstVisible = current }
            Wallpaper.shared.load()
        }
    }
}

private struct PreviewCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PreviewCardHighlight(configuration: configuration)
    }
}

private struct PreviewCardHighlight: View {
    let configuration: ButtonStyle.Configuration
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var hovered = false

    var body: some View {
        let active = enabled && (hovered || configuration.isPressed)
        return configuration.label
            .background {
                if active && reduceTransparency {
                    RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.08))
                        .padding(-4)
                }
            }
            .glassEffect(
                active && !reduceTransparency ? .regular.interactive(!reduceMotion) : .identity,
                in: .rect(cornerRadius: 10)
            )
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
    }
}

private struct SearchIconPicker: View {
    @ObservedObject var model: SettingsModel
    private let key = "appearance.search_icon"
    private let customKey = "appearance.search_icon_custom"

    var body: some View {
        let opt = model.option(key)
        let selection = opt?.value as? String ?? "zwei"
        let custom = model.option(customKey)
        let locked = custom?.locked == true
        VStack(alignment: .leading, spacing: 8) {
            Picker("Search Box Icon", selection: Binding(get: { selection }, set: { _ = model.set(key, $0) })) {
                Text("Zwei").tag("zwei")
                Text("Magnifying Glass").tag("magnifying_glass")
                Text("None").tag("none")
                Text("Custom").tag("custom")
            }
            .disabled(opt?.locked == true)
            if opt?.origin == "code" || opt?.computed == true {
                CodeSettingNotice(
                    title: opt?.locked == true
                        ? "Search box icon is set by Lua" : "Search box icon is saved in init.lua", option: opt)
            }
            if selection == "custom" {
                HStack {
                    TextRow(
                        title: "SF Symbol or Image Path", text: custom?.value as? String ?? "magnifyingglass",
                        commit: save)
                    Button("Choose Image…", action: chooseImage)
                }
                .disabled(locked)
                .id(model.rowID(customKey))
                .settingMenu(custom, reset: { model.reset(customKey) })
                if custom?.origin == "code" || custom?.computed == true {
                    CodeSettingNotice(
                        title: locked ? "Custom icon is set by Lua" : "Custom icon is saved in init.lua", option: custom
                    )
                }
            }
        }
    }

    private func save(_ text: String) {
        model.set(customKey, text)
    }

    private func chooseImage() {
        guard let window = NSApp.keyWindow else { return }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.image]
        picker.beginSheetModal(for: window) { response in
            if response == .OK, let file = picker.url { save(file.path) }
        }
    }
}

extension Looks {
    static func validIcon(_ text: String) -> Bool {
        let spec = Theme.searchIconSpec(text)
        let value = String(spec.dropFirst(spec.hasPrefix("image:") ? "image:".count : "symbol:".count))
        guard spec.hasPrefix("image:") else {
            return NSImage(systemSymbolName: value, accessibilityDescription: nil) != nil
        }
        let url = URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
        return Icons.localFile(url) && NSImage(contentsOf: url) != nil
    }

    static let replaced: Set<String> = [
        "appearance.theme", "appearance.material", "appearance.opacity",
        "appearance.search_icon", "appearance.search_icon_custom",
    ]

    @ViewBuilder static func picker(_ model: SettingsModel, key: String) -> some View {
        switch key {
        case "appearance.theme": ThemePicker(model: model)
        case "appearance.material": MaterialPicker(model: model)
        case "appearance.search_icon": SearchIconPicker(model: model)
        default: EmptyView()
        }
    }
}

private struct Ring: View {
    let selected: Bool
    let radius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.separator, lineWidth: 0.5)
            if selected {
                RoundedRectangle(cornerRadius: radius + 3.5, style: .continuous).strokeBorder(
                    Color.accentColor, lineWidth: 2.5
                ).padding(-3.5)
            }
        }
    }
}
