import AppKit
import SwiftUI

private struct PackageControlStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: UI.Radius.control)
        let glass = enabled && !reduceTransparency
        let tint: Color? = prominent ? .accentColor : nil
        return configuration.label
            .frame(width: prominent ? nil : 28, height: 28)
            .padding(.horizontal, prominent ? 10 : 0)
            .contentShape(Rectangle())
            .background {
                if !glass { shape.fill(Color.primary.opacity(configuration.isPressed ? 0.15 : 0.07)) }
            }
            .glassEffect(glass ? .regular.tint(tint).interactive(!reduceMotion) : .identity, in: shape)
            .opacity(enabled ? 1 : 0.56)
    }
}

struct SettingsSidebar: View {
    @ObservedObject var model: SettingsModel
    @State private var source = ""

    private struct Row: Identifiable {
        let id: String
        let page: String
        let title: String
        var icon = ""
        var depth = 0
        var disclosure: String?
        var sub: String?
        var key: String?
        var group = false
        var subgroup = false
        var package: [String: Any]?
        var packageDestination = false
    }

    private func icon(_ title: String, option: Opt? = nil) -> String {
        switch title.lowercased() {
        case "logs": return "doc.text"
        case "developer": return "hammer"
        case "theme", "colors", "appearance": return "paintpalette"
        case "window", "windows", "switcher": return "macwindow"
        case "ranking": return "chart.bar"
        case "sources", "source": return "square.stack"
        case "preview": return "rectangle.inset.filled"
        case "text", "typography": return "textformat"
        case "aliases": return "tag"
        case "keyboard", "shortcuts": return "keyboard"
        case "results": return "list.bullet.rectangle"
        case "general": return "gearshape"
        case "updates": return "arrow.down.circle"
        case "sound", "sounds": return "speaker.wave.2"
        case "privacy": return "lock.shield"
        default:
            switch option?.type {
            case "bool": return "switch.2"
            case "color": return "paintpalette"
            case "font": return "textformat"
            case "hotkey": return "keyboard"
            case "sound": return "speaker.wave.2"
            case "list", "map", "multiselect": return "list.bullet"
            case "duration": return "clock"
            case "app": return "app"
            default: return option == nil ? "list.bullet" : "slider.horizontal.3"
            }
        }
    }

    private func outline(_ page: Page, depth: Int, package: Bool = false) -> [Row] {
        page.tabs.flatMap { tab -> [Row] in
            let key = SettingsAnchor.section(page.id, tab)
            let tabTitle = page.tabTitle(tab)
            var rows: [Row] = []
            if let title = tabTitle {
                rows.append(
                    Row(
                        id: key, page: page.id, title: title, icon: icon(title), depth: depth,
                        disclosure: key, sub: tab, packageDestination: package))
                guard model.expandedOutline.contains(key) else { return rows }
            }
            let showCustomIcon = model.option("appearance.search_icon")?.value as? String == "custom"
            func visible(_ option: Opt) -> Bool { option.key != "appearance.search_icon_custom" || showCustomIcon }
            for section in page.sections(tab: tab) {
                guard let first = section.subs.first?.opts.first else { continue }
                let options = section.subs.flatMap(\.opts).filter(visible)
                guard !options.isEmpty else { continue }
                let level = depth + (tabTitle == nil ? 0 : 1)
                let groupTitle = page.groupTitle(section.group, tab: tab)
                if let title = groupTitle {
                    let disclosure = "group:" + first.key
                    let hasSubgroups = section.subs.contains {
                        page.subgroupTitle($0.sub, group: section.group, tab: tab) != nil
                    }
                    rows.append(
                        Row(
                            id: SettingsAnchor.group(first.key), page: page.id, title: title, icon: icon(title),
                            depth: level,
                            disclosure: options.count > 1 || hasSubgroups ? disclosure : nil, key: first.key,
                            group: true,
                            packageDestination: package))
                    guard model.expandedOutline.contains(disclosure) else { continue }
                }
                for sub in section.subs {
                    let options = sub.opts.filter(visible)
                    var optionDepth = level + (groupTitle == nil ? 0 : 1)
                    if let title = page.subgroupTitle(sub.sub, group: section.group, tab: tab),
                        let key = options.first(where: { SettingsAnchor.drawsOption($0.key) })?.key
                    {
                        let anchor = SettingsAnchor.subgroup(key)
                        rows.append(
                            Row(
                                id: anchor, page: page.id, title: title, icon: icon(title), depth: optionDepth,
                                disclosure: anchor, key: key, subgroup: true, packageDestination: package))
                        guard model.expandedOutline.contains(anchor) else { continue }
                        optionDepth += 1
                    }
                    rows += options.map { option in
                        Row(
                            id: SettingsAnchor.option(option.key), page: page.id, title: option.title,
                            icon: icon(option.title, option: option),
                            depth: optionDepth, key: option.key, packageDestination: package)
                    }
                }
            }
            return rows
        }
    }

    private var rows: [Row] {
        var rows: [Row] = []
        for page in model.tabs {
            let key = "page|" + page.id
            rows.append(
                Row(
                    id: key, page: page.id, title: page.title, icon: page.icon.nilIfEmpty ?? icon(page.title),
                    disclosure: key))
            if model.expandedOutline.contains(key) { rows += outline(page, depth: 1) }
        }
        rows.append(
            Row(id: "packages", page: "packages", title: "Packages", icon: "shippingbox", disclosure: "packages"))
        if model.expandedOutline.contains("packages") {
            for package in model.families.flatMap(\.packages) {
                let name = package.str("name")
                let key = SettingsAnchor.package(name)
                let page = model.packagePage(name)
                rows.append(
                    Row(
                        id: key, page: name, title: package.str("title"),
                        icon: package.str("icon").nilIfEmpty ?? "shippingbox",
                        depth: 1, disclosure: page?.options.isEmpty == false ? key : nil, package: package,
                        packageDestination: true))
                if model.expandedOutline.contains(key), let page { rows += outline(page, depth: 2, package: true) }
            }
        }
        return rows
    }

    private var major: String {
        model.tab == "packages" ? "packages" : "page|" + model.tab
    }

    private func select(_ row: Row) {
        Settings.shared.clearSearch()
        Trace.span("Settings select \(row.id)") {
            model.open(
                row.page, package: row.packageDestination, sub: row.sub, focus: row.key, group: row.group,
                subgroup: row.subgroup)
        }
    }

    var body: some View {
        let rows = rows
        let selected = model.outlineSelection ?? major
        List(
            selection: Binding<String?>(
                get: {
                    if rows.contains(where: { $0.id == selected }) { return selected }
                    return model.tab == "packages" && !model.expandedOutline.contains("packages") ? "packages" : major
                },
                set: { id in
                    guard let id, id != (model.outlineSelection ?? major) || !model.search.isEmpty,
                        let row = rows.first(where: { $0.id == id })
                    else { return }
                    select(row)
                })
        ) {
            ForEach(rows) { row in
                rowView(row)
                    .tag(row.id)
            }
        }
        .listStyle(.sidebar)
        .scrollEdgeEffectStyle(.hard, for: .top)
        .scrollClipDisabled(false)
        .clipped()
        .contentShape(Rectangle())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.tab == "packages" { packageActions }
        }
    }

    private func rowView(_ row: Row) -> some View {
        HStack(spacing: 6) {
            if let key = row.disclosure {
                OutlineDisclosure(icon: row.icon, title: row.title, expanded: model.expandedOutline.contains(key)) {
                    model.toggleOutline(key)
                }
            } else if !row.icon.isEmpty {
                ArtworkIcon(spec: row.icon, size: 20, fallback: "slider.horizontal.3")
                    .frame(width: 23, height: 23).accessibilityHidden(true)
            }
            if row.sub != nil || row.key != nil || row.packageDestination {
                Button {
                    select(row)
                } label: {
                    Text(row.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(row.package?.bool("enabled") == false ? .secondary : .primary)
                        .contentShape(.rect)
                }
                .font(row.package == nil ? .callout : .body)
                .buttonStyle(.plain)
            } else {
                Text(row.title)
                    .foregroundStyle(row.package?.bool("enabled") == false ? .secondary : .primary)
                    .lineLimit(1)
            }
        }
        .padding(.leading, CGFloat(row.depth) * 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .help(row.depth > 0 ? row.title : "")
        .contextMenu {
            if let package = row.package { PackageRow(model: model, p: package).actions }
        }
    }

    private var packageActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    Button {
                        Config.newPackage(in: NSApp.keyWindow)
                    } label: {
                        packageActionIcon("plus")
                    }
                    .help("New Package…")
                    .accessibilityLabel("New Package")
                    Button {
                        Settings.openConfig()
                    } label: {
                        packageActionIcon("doc.text")
                    }
                    .help("Open init.lua")
                    .accessibilityLabel("Open init.lua")
                    Button {
                        Config.openFolder()
                    } label: {
                        packageActionIcon("folder")
                    }
                    .help("Open Config Folder")
                    .accessibilityLabel("Open Config Folder")
                }
                .buttonStyle(PackageControlStyle())
            }
            HStack(spacing: 6) {
                TextField("Git URL or Folder", text: $source)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, UI.Space.s)
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .frame(height: 28)
                    .background(.quaternary, in: .rect(cornerRadius: UI.Radius.control))
                    .accessibilityLabel("Git URL or Folder")
                    .onSubmit(install)
                Button("Install", action: install)
                    .buttonStyle(PackageControlStyle(prominent: true))
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(source.isEmpty)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, UI.Space.m)
        .padding(.vertical, UI.Space.s)
    }

    private func packageActionIcon(_ name: String) -> some View {
        Image(systemName: name)
            .resizable()
            .scaledToFit()
            .fontWeight(.medium)
            .frame(width: 14, height: 14)
    }

    private func install() {
        guard !source.isEmpty else { return }
        Core.call("pkg.install", ["source": source])
        source = ""
    }
}

struct PackageRow: View {
    let model: SettingsModel
    let p: [String: Any]

    private var name: String { p.str("name") }
    private var installName: String { p.str("install_name").nilIfEmpty ?? name }
    private var builtin: Bool { p.bool("builtin") }
    private var hasOptions: Bool { model.packagePage(name)?.options.isEmpty == false }

    private var detail: String {
        var parts = [p.str("version").isEmpty ? (builtin ? "Built In" : "Plugin") : "Version " + p.str("version")]
        if !p.str("summary").isEmpty {
            parts.append(p.str("summary"))
        } else {
            let n = p.int("commands")
            if n > 0 { parts.append(n == 1 ? "1 command" : "\(n) commands") }
        }
        return parts.joined(separator: " · ")
    }

    private func edit(_ path: String) { Core.call("eval", ["code": "zwei.edit(\(Lua.literal(path)))"]) }

    private func source() -> String? {
        if builtin { return Core.dict("pkg.source", ["name": name]).str("main").nilIfEmpty }
        return p.str("path").nilIfEmpty.map { ($0 as NSString).appendingPathComponent("init.lua") }
    }

    private func setEnabled(_ on: Bool) {
        model.setPackage(installName, enabled: on)
    }

    @ViewBuilder var actions: some View {
        Button(p.bool("enabled") ? "Disable" : "Enable") { setEnabled(!p.bool("enabled")) }
        if hasOptions {
            Button("Options") {
                model.search = ""
                model.open(name, package: true)
            }
        } else if let category = model.tabs.first(where: { $0.id == name }) {
            Button(category.title + " Settings") {
                model.search = ""
                model.open(category.id)
            }
        }
        Divider()
        if !builtin { Button("Open in Editor") { if let s = source() { edit(s) } } }
        Button("View Source") { if let s = source() { edit(s) } }
        Button("Reveal in Finder") {
            if let s = source() { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: s)]) }
        }
        Menu {
            ForEach(OpenIn.targets, id: \.name) { t in
                Button {
                    if let s = source() { OpenIn.open(t.name, (s as NSString).deletingLastPathComponent) }
                } label: {
                    Label {
                        Text(t.name)
                    } icon: {
                        ArtworkIcon(spec: t.icon, size: 18, fallback: "app")
                    }
                }
                .disabled(!t.ok)
            }
        } label: {
            Label("Open In", systemImage: "arrow.up.forward.app")
        }
        if !builtin {
            Divider()
            Button("Uninstall…", role: .destructive) {
                let a = NSAlert()
                a.messageText = "Uninstall \(installName)?"
                a.informativeText =
                    "Zwei deletes the package's folder, including any changes you made in it. A linked folder is only unlinked."
                a.addButton(withTitle: "Uninstall").hasDestructiveAction = true
                a.addButton(withTitle: "Cancel")
                if a.runModal() == .alertFirstButtonReturn { Core.call("pkg.remove", ["name": installName]) }
            }
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            ArtworkIcon(spec: p.str("icon"), size: 28, fallback: "shippingbox")
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(p.str("title")).font(.headline)
                    if let r = p["reason"] as? String {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(r)
                            .accessibilityLabel(r)
                    }
                }
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                if p.bool("load_error"), let reason = p.str("reason").nilIfEmpty {
                    Text(reason).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Menu {
                actions
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.button)
            .buttonStyle(.glass)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Actions")
            .accessibilityLabel("Actions for \(p.str("title"))")
            Toggle("Enabled", isOn: Binding(get: { p.bool("enabled") }, set: setEnabled))
                .labelsHidden()
                .accessibilityLabel(p.str("title") + " Enabled")
                .toggleStyle(.switch)
        }
        .contextMenu { actions }
    }
}
