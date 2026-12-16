import AppKit
import SwiftUI

enum Swatch {
    private static var cache: [String: NSImage] = [:]

    static func image(_ colors: [String]) -> NSImage {
        let key = colors.joined(separator: ",")
        if let hit = cache[key] { return hit }
        let d: CGFloat = 11, gap: CGFloat = -3
        let w = CGFloat(colors.count) * d + CGFloat(max(0, colors.count - 1)) * gap + 2
        let img = NSImage(size: NSSize(width: max(w, d + 2), height: d + 2), flipped: false) { _ in
            for (i, c) in colors.enumerated() {
                let r = NSRect(x: 1 + CGFloat(i) * (d + gap), y: 1, width: d, height: d)
                Theme.current.color(c).setFill()
                NSBezierPath(ovalIn: r).fill()
                NSColor.separatorColor.setStroke()
                let ring = NSBezierPath(ovalIn: r.insetBy(dx: 0.25, dy: 0.25))
                ring.lineWidth = 0.5
                ring.stroke()
            }
            return true
        }
        img.isTemplate = false
        cache[key] = img
        return img
    }
}

enum Fonts {
    static var families: [String] { NSFontManager.shared.availableFontFamilies.sorted() }
}

struct LazyPopUp: NSViewRepresentable {
    let value: String
    let empty: String
    let items: () -> [String]
    let commit: (String) -> Void

    func makeNSView(context: Context) -> LazyPopUpButton {
        let b = LazyPopUpButton()
        b.controlSize = .regular
        return b
    }

    func updateNSView(_ b: LazyPopUpButton, context: Context) {
        b.source = items
        b.empty = empty
        b.onPick = commit
        b.show(value)
    }
}

final class LazyPopUpButton: NSPopUpButton, NSMenuDelegate {
    var source: () -> [String] = { [] }
    var empty = "None"
    var onPick: (String) -> Void = { _ in }
    private var filled = false
    private var updating = false
    private var current = ""

    init() {
        super.init(frame: .zero, pullsDown: false)
        menu?.delegate = self
        target = self
        action = #selector(picked)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ value: String) {
        current = value
        if !filled || !itemArray.contains(where: { ($0.representedObject as? String) == value }) {
            removeAllItems()
            addItem(withTitle: value.isEmpty ? empty : value)
            lastItem?.representedObject = value
        }
        selectItem(at: max(0, itemArray.firstIndex { ($0.representedObject as? String) == value } ?? 0))
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard !updating else { return }
        updating = true
        defer { updating = false }
        filled = true
        menu.removeAllItems()
        let none = NSMenuItem(title: empty, action: nil, keyEquivalent: "")
        none.representedObject = ""
        menu.addItem(none)
        menu.addItem(.separator())
        let available = source()
        let missing = current.isEmpty || available.contains(current) ? [] : [current]
        for name in missing + available {
            let i = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            i.representedObject = name
            menu.addItem(i)
        }
        selectItem(at: max(0, itemArray.firstIndex { ($0.representedObject as? String) == current } ?? 0))
    }

    @objc private func picked() { onPick(selectedItem?.representedObject as? String ?? "") }
}

struct NumberRow: View {
    let title: String
    let value: Double
    let min: Double?
    let max: Double?
    let step: Double
    let unit: String
    let integer: Bool
    let commit: (Double) -> Void
    var body: some View {
        var properties: [String: Any] = [
            "value": value, "step": step, "unit": unit, "integer": integer,
            "accessibilityLabel": title,
        ]
        if let min { properties["min"] = min }
        if let max { properties["max"] = max }
        return LabeledContent(title) {
            StepControl(duration: false, properties: properties, commit: commit).fixedSize()
        }
    }
}

private struct StepControl: NSViewRepresentable {
    let duration: Bool
    let properties: [String: Any]
    let commit: (Double) -> Void

    func makeNSView(context: Context) -> StepperNode { StepperNode(duration: duration) }
    func updateNSView(_ node: StepperNode, context: Context) {
        node.changed = commit
        node.configure(properties)
    }
}

struct SliderRow: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    let commit: (Double) -> Void
    @State private var local: Double = 0

    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: $local, in: range, step: step > 0 ? step : 0.01) { editing in
                    if !editing { commit(local) }
                }
                .frame(maxWidth: 200)
                Text(String(format: step >= 1 ? "%.0f" : "%.2f", local) + unit)
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
            }
        }
        .onAppear { local = value }
        .onChange(of: value) { _, v in local = v }
    }
}

struct DurationRow: View {
    let title: String
    let seconds: Double
    var min: Double? = nil
    var max: Double? = nil
    let commit: (Double) -> Void

    var body: some View {
        var properties: [String: Any] = ["value": seconds, "accessibilityLabel": title]
        if let min { properties["min"] = min }
        if let max { properties["max"] = max }
        return LabeledContent(title) {
            StepControl(duration: true, properties: properties, commit: commit).fixedSize()
        }
    }
}

enum Sounds {
    private static var cache: [String: NSSound] = [:]

    static func cached(_ name: String) -> NSSound? {
        if let s = cache[name] { return s }
        let s =
            NSSound(named: name) ?? NSSound(contentsOfFile: (name as NSString).expandingTildeInPath, byReference: true)
        cache[name] = s
        return s
    }

    static let all: [String] = {
        let files = ["/System/Library/Sounds", "/Library/Sounds", NSHomeDirectory() + "/Library/Sounds"].flatMap {
            (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? []
        }
        return Set(
            files.filter {
                !$0.hasPrefix(".")
                    && ["aiff", "aif", "caf", "wav", "m4a", "mp3"].contains(($0 as NSString).pathExtension.lowercased())
            }.map { ($0 as NSString).deletingPathExtension }
        ).sorted()
    }()
}

enum Apps {
    static var names: [String] {
        let rows = Core.call("config.choices", ["provider": "apps"]) as? [[String: Any]] ?? []
        return Set(rows.map { $0.str("value") }.filter { !$0.isEmpty }).sorted()
    }
}

struct TextRow: View {
    let title: String
    @State var text: String
    let commit: (String) -> Void

    init(title: String, text: String, commit: @escaping (String) -> Void) {
        self.title = title
        _text = State(initialValue: text)
        source = text
        self.commit = commit
    }

    let source: String
    @FocusState private var focused: Bool
    @State private var submitted: String?

    private func save() {
        guard text != source, text != submitted else { return }
        submitted = text
        commit(text)
    }

    var body: some View {
        LabeledContent(title) {
            TextField(title, text: $text).labelsHidden().textFieldStyle(.roundedBorder)
                .onSubmit(save)
                .focused($focused)
                .onChange(of: focused) { _, f in if !f { save() } }
                .onChange(of: source) { _, v in
                    text = v
                    submitted = nil
                }
                .onDisappear(perform: save)
        }
    }
}

struct ColorRow: View {
    let title: String
    let hex: String
    var alpha = false
    var automatic: NSColor = .controlAccentColor
    var empty = "Automatic"
    let commit: (String) -> Void

    static let translucent: Set<String> = [
        "appearance.tint", "appearance.background", "appearance.accent",
        "appearance.separator", "appearance.selection_color",
    ]

    private var shown: NSColor { NSColor(hex: hex) ?? automatic }

    static func hex(_ c: NSColor, alpha: Bool = false) -> String? {
        guard let n = c.usingColorSpace(.sRGB) else { return nil }
        func b(_ v: CGFloat) -> Int { Int((v * 255).rounded()) }
        let rgb = String(format: "#%02x%02x%02x", b(n.redComponent), b(n.greenComponent), b(n.blueComponent))
        return alpha && n.alphaComponent < 1 ? rgb + String(format: "%02x", b(n.alphaComponent)) : rgb
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                if hex.isEmpty {
                    Text(empty).foregroundStyle(.secondary)
                } else {
                    Button {
                        commit("")
                    } label: {
                        Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain).help("Use \(empty)").accessibilityLabel("Use \(empty)")
                }
                ColorPicker(
                    title,
                    selection: Binding(
                        get: { Color(nsColor: shown) },
                        set: { c in
                            let h = Self.hex(NSColor(c), alpha: alpha)
                            guard let h, h != Self.hex(shown, alpha: alpha) else { return }
                            commit(h)
                        }), supportsOpacity: alpha
                ).labelsHidden().opacity(hex.isEmpty ? 0.45 : 1)
            }
        }
    }
}

struct ChoicePicker: View {
    let title: String
    let items: [String]
    let choices: [SourceChoice]
    let provider: String
    var loading = false
    var allowCustom = true
    let add: (String) -> Void
    @State private var search = ""
    @FocusState private var searching: Bool

    var body: some View {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let used = Set(items)
        let matches = choices.filter {
            !used.contains($0.id)
                && (term.isEmpty || $0.title.localizedCaseInsensitiveContains(term)
                    || $0.id.localizedCaseInsensitiveContains(term))
        }
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Search \(title)", text: $search)
                .focused($searching)
                .onAppear { searching = true }
                .onSubmit {
                    if !loading, let choice = matches.preferred(term) { add(choice.id) }
                }
            List(matches) { choice in
                Button {
                    add(choice.id)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(choice.title)
                        if choice.id != choice.title {
                            Text(choice.id).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(height: 220)
            .overlay {
                if loading {
                    ProgressView().controlSize(.small)
                } else if matches.isEmpty {
                    Text("No Matches").foregroundStyle(.secondary)
                }
            }
            if allowCustom, !loading, !term.isEmpty,
                !choices.contains(where: { $0.id.caseInsensitiveCompare(term) == .orderedSame }), !items.contains(term)
            {
                Button("Add Custom \(provider == "apps" ? "Bundle ID" : "Value") “\(term)”") { add(term) }
                    .disabled(provider == "apps" && (!term.contains(".") || term.contains(where: \.isWhitespace)))
            }
        }
        .padding(12)
        .frame(width: 310)
    }
}

struct LauncherShortcutControl: View {
    @ObservedObject private var shortcut = LauncherShortcut.shared
    let opt: Opt
    let set: (Any) -> Void

    private var chord: String { opt.value as? String ?? "" }
    private var commandSpace: String { LauncherShortcut.commandSpace }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent(opt.title) {
                HotkeyField(chord: chord, commit: { set($0) }, label: "Show Zwei shortcut").frame(width: 160)
            }
            .disabled(opt.locked)
            if let conflict = shortcut.status.conflict {
                let active =
                    shortcut.status.active.map { "Zwei still opens with \(label($0))." }
                    ?? "Choose another shortcut or open Zwei from Applications."
                Text(
                    "\(label(shortcut.status.requested)) \(conflict == .system ? "is in use by macOS." : "could not be registered.") \(active)"
                )
                .font(.callout)
                if conflict == .system {
                    Text(
                        chord == commandSpace
                            ? "In Keyboard Shortcuts › Spotlight, turn off or change “Show Spotlight search.” Then try again here."
                            : "Change the conflicting shortcut in Keyboard Shortcuts, then try again here."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }
            HStack {
                if chord != commandSpace {
                    Button("Use Command-Space") { set(commandSpace) }
                        .disabled(opt.locked)
                }
                if shortcut.status.conflict == .system {
                    Button("Open Keyboard Settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                if shortcut.status.conflict != nil {
                    Button("Try Again") { AppDelegate.shared?.refreshLauncherShortcut() }
                }
            }
        }
    }

    private func label(_ chord: String) -> String {
        Keys.display(chord).replacingOccurrences(of: "␣", with: "Space")
    }
}

struct HotkeyField: NSViewRepresentable {
    let chord: String
    let commit: (String) -> Void
    var label: String? = nil

    func makeNSView(context: Context) -> HotkeyButton {
        let b = HotkeyButton()
        b.onChange = commit
        if let label { b.setAccessibilityLabel(label) }
        return b
    }

    func updateNSView(_ v: HotkeyButton, context: Context) {
        v.chord = chord
        v.onChange = commit
        if let label { v.setAccessibilityLabel(label) }
    }
}

final class HotkeyButton: NSButton {
    var chord = "" { didSet { if !recording { refresh() } } }
    var onChange: ((String) -> Void)?
    private static weak var owner: HotkeyButton?
    private var recording = false
    private var monitor: Any?
    private var resign: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        bezelStyle = .glass
        controlSize = .regular
        target = self
        action = #selector(toggle)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        title = recording ? "Type Shortcut" : (chord.isEmpty ? "Record Shortcut" : Keys.display(chord))
        setAccessibilityValue(title.replacingOccurrences(of: "␣", with: "Space"))
    }

    @objc private func toggle() {
        if recording { return stop() }
        Self.owner?.stop()
        Self.owner = self
        recording = true
        refresh()
        Hotkeys.suspended = true
        if let window {
            resign = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                self?.stop()
            }
        }
        Switcher.shared.suspendCapture(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, Self.owner === self, e.window === self.window else { return e }
            let c = Keys.chord(e)
            if !["escape", "delete"].contains(c), !Self.valid(c) {
                NSSound.beep()
                self.title = "Add ⌘, ⌥, ⌃ or ⇧"
                return nil
            }
            self.stop()
            if c == "escape" { return nil }
            self.onChange?(c == "delete" ? "" : c)
            return nil
        }
    }

    static func valid(_ chord: String) -> Bool {
        let (mods, key) = Keys.split(chord)
        guard Keys.code(key) != nil else { return false }
        return !mods.isEmpty || (key.count > 1 && key.first == "f" && key.dropFirst().allSatisfy(\.isNumber))
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow !== window, recording { stop() }
    }

    private func stop() {
        guard Self.owner === self else { return }
        Self.owner = nil
        recording = false
        Hotkeys.suspended = false
        Switcher.shared.suspendCapture(false)
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        resign.map(NotificationCenter.default.removeObserver)
        resign = nil
        refresh()
    }
}
