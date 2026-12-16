import AppKit
import SwiftUI

extension View {
    @ViewBuilder func settingMenu(_ opt: Opt?, reset: @escaping () -> Void, reveal: (() -> Void)? = nil) -> some View {
        if let opt {
            contextMenu {
                if let reveal {
                    Button("Show in Settings", action: reveal)
                    Divider()
                }
                Button("Reset to Inherited Value", action: reset).disabled(!opt.resettable)
                Button("Copy as Lua") {
                    NSPasteboard.copy("\(Lua.option(opt.key)) = \(Lua.literal(opt.value))")
                }
                Button("Copy Key") { NSPasteboard.copy(opt.key) }
            }
        } else {
            self
        }
    }
}

struct OptionRow: View {
    let opt: Opt
    let set: (Any) -> Void
    let reset: () -> Void
    var drafts: SettingsModel? = nil

    var reveal: (() -> Void)? = nil

    private var previewNeedsScreenRecording: Bool {
        let value = drafts?.optionValue("windows.switcher.preview_style") as? String ?? ""
        return (PreviewStyle(rawValue: value) ?? .clear).needsScreenRecording
    }

    @ViewBuilder var body: some View {
        if opt.type == "credential" {
            LabeledContent(opt.title) {
                Button("Set in Keychain…") { Core.call("run", ["name": opt.provider]) }
            }
        } else {
            editable
        }
    }

    private var editable: some View {
        VStack(alignment: .leading, spacing: 6) {
            control.disabled(
                (opt.locked && opt.key != "launcher.hotkey")
                    || (opt.key == "appearance.opacity"
                        && drafts?.optionValue("appearance.material") as? String == "solid")
            )
            if opt.key == "launcher.editor" {
                HStack {
                    Button("Open Config Folder") { Config.openFolder() }
                    Button("Reveal Backup") { Config.revealBackup() }
                        .help("Show the copy made before the first edit of this session.")
                }
                .controlSize(.small)
            }
            if opt.key == "launcher.login" {
                Button("Review Permissions…", action: AppPermissions.show).controlSize(.small)
            }
            if opt.key == "windows.switcher.enabled" { SwitcherSetup() }
            if opt.key == "windows.switcher.layout", opt.value as? String == "previews", previewNeedsScreenRecording {
                SwitcherPreviewSetup()
            }
            if opt.key == "appearance.layout", Theme.topModes.contains(opt.value as? String ?? "") {
                Text(
                    "Menu Bar, Island and Wings sit above menu bar managers. If Ice or Bartender opens its bar under Zwei, turn off its show-on-hover setting."
                )
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if opt.key == "launcher.aliases", let drafts {
                Button("Check All Sources for Shared Aliases") { drafts.refreshAliasConflicts(allSources: true) }
                    .controlSize(.small)
            }
            if opt.origin == "code" || opt.computed {
                CodeSettingNotice(title: opt.locked ? "Edit in Lua" : "Saved in init.lua", option: opt)
            } else if opt.origin == "settings" && !opt.managed {
                CodeSettingNotice(title: "Inherited from zwei.settings", option: opt)
            }
        }
        .settingMenu(opt, reset: reset, reveal: reveal)
    }

    private func label(_ s: String) -> String {
        if let t = opt.choiceTitles[s] { return t }
        if s.isEmpty { return "None" }
        guard s.allSatisfy({ ("a"..."z").contains($0) || $0 == "_" || $0 == " " }) else { return s }
        return s.split(whereSeparator: { $0 == "_" || $0 == " " }).map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    private var structured: Bool {
        let values = (opt.value as? [Any]) ?? (opt.value as? [String: Any]).map { Array($0.values) } ?? []
        return values.contains { !($0 is String) }
    }

    @ViewBuilder private var control: some View {
        switch opt.type {
        case "bool":
            Toggle(
                opt.title,
                isOn: Binding(
                    get: {
                        ((drafts?.optionValue(opt.key) ?? opt.value) as? NSNumber)?.boolValue ?? false
                    }, set: { set($0) }))
        case "enum" where !opt.swatches.isEmpty:
            Picker(opt.title, selection: Binding(get: { opt.value as? String ?? "" }, set: { set($0) })) {
                ForEach(opt.choices, id: \.self) { c in
                    Label {
                        Text(label(c))
                    } icon: {
                        Image(nsImage: Swatch.image(opt.swatches[c] ?? []))
                    }.tag(c)
                }
            }
        case "enum":
            Picker(opt.title, selection: Binding(get: { opt.value as? String ?? "" }, set: { set($0) })) {
                ForEach(opt.choices, id: \.self) { Text(label($0)).tag($0) }
            }
        case "multiselect":
            let selected = opt.value as? [String] ?? []
            VStack(alignment: .leading, spacing: 8) {
                Text(opt.title)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), alignment: .leading)], alignment: .leading) {
                    ForEach(opt.choices, id: \.self) { choice in
                        Toggle(
                            label(choice),
                            isOn: Binding(
                                get: { selected.contains(choice) },
                                set: { checked in
                                    let saved =
                                        Core.dict("config.get", ["key": opt.key])["value"] as? [String] ?? selected
                                    var updated = saved.filter { $0 != choice }
                                    if checked { updated.append(choice) }
                                    set(updated)
                                })
                        )
                        .toggleStyle(.checkbox)
                    }
                }
            }
        case "int":
            NumberRow(
                title: opt.title, value: (opt.value as? NSNumber)?.doubleValue ?? 0, min: opt.min, max: opt.max,
                step: opt.step ?? 1, unit: opt.unit, integer: true,
                commit: { if let i = Int(exactly: $0.rounded()) { set(i) } })
        case "number":
            if let lo = opt.min, let hi = opt.max, hi > lo, hi - lo <= 2 {
                SliderRow(
                    title: opt.title, value: (opt.value as? NSNumber)?.doubleValue ?? 0, range: lo...hi,
                    step: (opt.step ?? 0) > 0 ? opt.step! : (hi - lo) / 100, unit: opt.unit, commit: { set($0) })
            } else {
                NumberRow(
                    title: opt.title, value: (opt.value as? NSNumber)?.doubleValue ?? 0, min: opt.min, max: opt.max,
                    step: opt.step ?? 1, unit: opt.unit, integer: false, commit: { set($0) })
            }
        case "duration":
            DurationRow(
                title: opt.title, seconds: (opt.value as? NSNumber)?.doubleValue ?? 0, min: opt.min, max: opt.max,
                commit: { set($0) })
        case "color":
            if opt.key.hasPrefix("appearance.token_") {
                let kind = String(opt.key.dropFirst("appearance.token_".count))
                ColorRow(
                    title: opt.title, hex: opt.value as? String ?? "", automatic: Theme.current.spanColor(kind),
                    empty: Theme.current.tokens[kind] == nil ? "From Accent" : "From Theme", commit: { set($0) })
            } else {
                ColorRow(
                    title: opt.title, hex: opt.value as? String ?? "", alpha: ColorRow.translucent.contains(opt.key),
                    commit: { set($0) })
            }
        case "hotkey" where opt.key == "launcher.hotkey":
            LauncherShortcutControl(opt: opt, set: set)
        case "hotkey":
            LabeledContent(opt.title) {
                HotkeyField(chord: opt.value as? String ?? "", commit: { set($0) }).frame(width: 160)
            }
        case "list" where ["search.order", "search.hidden", "search.disabled"].contains(opt.key):
            SourceRuleField(key: opt.key, title: opt.title, values: opt.value as? [String] ?? [], commit: { set($0) })
        case "map" where opt.key == "launcher.searches" && !structured:
            SavedSearchTable(opt: opt, model: drafts)
        case "map" where opt.key == "launcher.shortcuts" && !structured:
            ShortcutTable(opt: opt, commit: set)
        case "map" where ["search.weights", "search.reserve", "search.min_query"].contains(opt.key):
            SourceNumberRules(
                key: opt.key, title: opt.title, values: opt.value as? [String: Any] ?? [:],
                commit: { set($0) }, choices: { drafts?.sourceChoices() ?? SourceChoice.load() })
        case "list" where structured, "map" where structured:
            StructuredOptionField(
                key: opt.key, title: opt.title, value: opt.value, isList: opt.type == "list",
                model: drafts, commit: set)
        case "list" where opt.key == "launcher.favorites":
            ProviderListField(
                title: opt.title, items: opt.value as? [String] ?? [], provider: "launcher", commit: { set($0) })
        case "list" where !opt.provider.isEmpty:
            ProviderListField(
                title: opt.title, items: opt.value as? [String] ?? [], provider: opt.provider, commit: { set($0) })
        case "list":
            ListField(title: opt.title, items: (opt.value as? [Any] ?? []).map { "\($0)" }, commit: { set($0) })
        case "map":
            MapTable(
                key: opt.key, title: opt.title, map: (opt.value as? [String: Any] ?? [:]).mapValues { "\($0)" },
                defaults: (opt.def as? [String: Any] ?? [:]).mapValues { "\($0)" },
                commit: { set($0) }, model: drafts)
        case "sound":
            Picker(
                opt.title,
                selection: Binding(
                    get: { opt.value as? String ?? "" },
                    set: {
                        Sounds.cached($0)?.play()
                        set($0)
                    })
            ) {
                Text("None").tag("")
                ForEach(Sounds.all, id: \.self) { Text($0).tag($0) }
            }
        case "app":
            LabeledContent(opt.title) {
                LazyPopUp(
                    value: opt.value as? String ?? "", empty: "Default", items: { Apps.names }, commit: { set($0) }
                )
                .frame(width: 200)
            }
        case "font":
            LabeledContent(opt.title) {
                LazyPopUp(
                    value: opt.value as? String ?? "", empty: "System", items: { Fonts.families }, commit: { set($0) }
                )
                .frame(width: 200)
            }
        default:
            TextRow(title: opt.title, text: opt.value as? String ?? "", commit: { set($0) })
        }
    }
}

struct CodeSettingNotice: View {
    let title: String
    let option: Opt?

    var body: some View {
        HStack {
            Label(title, systemImage: option?.locked == true ? "lock" : "doc.text")
                .foregroundStyle(.secondary)
            Spacer()
            Button(option?.source.isEmpty == false ? "Open Source" : "Open init.lua") { Settings.openConfig(option) }
                .buttonStyle(.link)
        }
        .font(.callout)
    }
}

enum Lua {
    static func option(_ key: String) -> String {
        key.split(separator: ".").reduce("zwei.opt") { path, part in
            let name = String(part)
            if name.range(of: #"^[A-Za-z_][A-Za-z_0-9]*$"#, options: .regularExpression) != nil,
                !LuaLexer.keywords.contains(name)
            {
                return path + "." + name
            }
            return path + "[" + literal(name) + "]"
        }
    }

    static func literal(_ v: Any) -> String {
        switch v {
        case let s as String:
            var text = "\""
            for scalar in s.unicodeScalars {
                switch scalar {
                case "\\": text += "\\\\"
                case "\"": text += "\\\""
                case _ where scalar.value < 32 || scalar.value == 127:
                    text += String(format: "\\x%02x", scalar.value)
                default: text.unicodeScalars.append(scalar)
                }
            }
            return text + "\""
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): return n.boolValue ? "true" : "false"
        case let n as NSNumber: return n.stringValue
        case let a as [Any]: return "{ " + a.map(literal).joined(separator: ", ") + " }"
        case let d as [String: Any]:
            return "{ " + d.keys.sorted().map { "[\(literal($0))] = \(literal(d[$0]!))" }.joined(separator: ", ") + " }"
        default: return "nil"
        }
    }
}
