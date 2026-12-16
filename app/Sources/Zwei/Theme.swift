import AppKit

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        guard s.hasPrefix("#") else { return nil }
        s.removeFirst()
        if s.count == 3 || s.count == 4 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let a = s.count == 8 ? CGFloat(v & 0xff) / 255 : 1
        let rgb = s.count == 8 ? v >> 8 : v
        self.init(
            srgbRed: CGFloat((rgb >> 16) & 0xff) / 255, green: CGFloat((rgb >> 8) & 0xff) / 255,
            blue: CGFloat(rgb & 0xff) / 255, alpha: a)
    }
}

struct Theme {
    private struct Palette {
        let paper, text, dim, accent: NSColor

        init(_ light: String, _ dark: String) {
            let day = light.split(separator: " ").compactMap { NSColor(hex: "#" + $0) }
            let night = dark.split(separator: " ").compactMap { NSColor(hex: "#" + $0) }
            func pair(_ i: Int) -> NSColor {
                NSColor(name: nil) { $0.isDark ? night[i] : day[i] }
            }
            paper = pair(0)
            text = pair(1)
            dim = pair(2)
            accent = pair(3)
        }
    }

    private static let palettes = [
        "fjord": Palette("edf6fc 102a42 415e73 005b98", "0d2031 e4f5ff a4c0d5 74cdff"),
        "grove": Palette("f1f6ec 172e24 405f51 006141", "122820 e8f6e9 a5c8b7 83e0b5"),
        "iris": Palette("f6f2ff 291c40 5d4a73 6637ae", "211933 f6efff c6b5e1 c4a6ff"),
        "clay": Palette("fff5e8 372419 6e5041 9d3818", "2a1e19 fff0de dab59e ffab7a"),
        "slate": Palette("f4f6f8 18212f 4d5969 354761", "161c26 eef2f9 adb9cd b6c9e8"),
        "orchard": Palette("fff1f4 381829 734154 9c224c", "2b1623 ffe8f0 d8aec0 ff93b8"),
    ]
    private var adaptiveSurface = false
    var material = "glass"
    var scheme = "auto"
    var accent = NSColor.controlAccentColor
    var tint: NSColor?
    var background: NSColor?
    var fontName = ""
    var fontSize: CGFloat = 15
    var mono = false
    var width: CGFloat = 640
    var maxRows = 8
    var rowHeight: CGFloat = 38
    var radius: CGFloat = 26
    var selectionRadius: CGFloat = 12
    var top: CGFloat = 0.22
    var layout = "list"
    var singleLine: Bool { layout == "bar" || layout == "menubar" }
    var icons = true
    var searchIcon = "zwei:"
    var subtitles = true
    var fileBreadcrumbs = "automatic"
    var stacked = false
    var matchStyle = "bold"
    var resultCount = true
    var footer = true
    var animate = true
    var density = "compact"
    var selection = "subtle"
    var motion: CGFloat = 1
    var motionStyle = "fluid"
    var animateResults = true
    var glide = true
    var reduceMotion = false
    var custom: NSColor?
    var selectionColor: NSColor?
    var onAccent = NSColor.white
    var selectionText: NSColor?
    var text = NSColor.labelColor
    var dim = Theme.dimDefault
    var faint = NSColor.tertiaryLabelColor
    var line = NSColor.separatorColor
    var hair = Theme.hairline
    var opacity: CGFloat = 0

    static let dimDefault = NSColor(name: "zwei.dim") {
        let dark = $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        return NSColor(white: dark ? 1 : 0, alpha: highContrast ? 0.85 : dark ? 0.72 : 0.70)
    }

    static let hairline = NSColor(name: "zwei.hairline") {
        let dark = $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        return NSColor(white: dark ? 1 : 0, alpha: contrast ? 0.3 : 0.12)
    }
    var badges = true
    var aliases = true
    var shortcuts = true
    var shortcutStyle = "grouped"
    var rowSeparators = "none"
    var sectionIcons = true
    var highlight = true
    var preview = "auto"
    var placeholder = "Search"
    var iconSize: CGFloat = 34
    var padding: CGFloat = 16
    var listInset: CGFloat { density == "comfortable" ? 6 : 4 }
    var sectionHeight: CGFloat { max(density == "comfortable" ? 26 : 22, ceil(sectionSize * 1.3) + 8) }
    var footerHeight: CGFloat { density == "comfortable" ? 32 : 28 }
    var headerHeight: CGFloat {
        let minimum: CGFloat = density == "comfortable" ? 56 : (density == "dense" ? 42 : 48)
        return max(minimum, (querySize * 1.25 + 20).rounded())
    }

    var barHeight: CGFloat { max((querySize * 1.3).rounded(.up) + 6, icons ? iconSize + 8 : 0) }
    var docked: Bool { layout == "bar" && position == "top" && top <= 0 }

    static func clampedRadius(_ radius: CGFloat, for size: CGSize) -> CGFloat {
        max(0, min(radius, min(size.width, size.height) / 2))
    }
    var shadow = true
    var position = "top"
    var screen = "mouse"
    var sections = true
    var scrollbar = "overlay"
    var footerHints = true
    var previewLeft = false
    var previewWidth: CGFloat = 0.56
    var querySize: CGFloat = 21
    var subtitleSize: CGFloat = 13
    var sectionSize: CGFloat = 11
    var maxResults = 50
    var hasFavorites = false
    var rememberFor: Double = 600
    var selectOnShow = false
    var resetOnShow = true
    var clearOnHide = true
    var hideOnBlur = true
    var hoverSelect = true
    var problems = true
    var keyVim = true
    var keyNumbers = true
    var keyAlias: [String: String] = [:]
    var keyShown: [String: String] = [:]
    var toastSecs: Double = 2
    var toastPosition = "bottom"
    var toastSize: CGFloat = 14
    var largeFont = ""
    var largeSize: CGFloat = 160
    var largeSecs: Double = 0
    var previewHighlight = true
    var previewArchives = true

    static let keyDefaults: [String: String] = [
        "next": "ctrl+n", "previous": "ctrl+p", "actions": "cmd+k", "home": "cmd+escape", "settings": "cmd+,",
        "close": "cmd+w", "open": "enter", "reveal": "cmd+enter", "quicklook": "cmd+y", "copy": "cmd+c",
        "copy_path": "shift+cmd+c", "trash": "cmd+delete",
        "history": "ctrl+r", "save_search": "cmd+s", "preview": "shift+cmd+i",
    ]
    private static let orderedKeys = keyDefaults.sorted { $0.key < $1.key }

    func key(_ chord: String) -> String { keyAlias[chord] ?? chord }
    func shown(_ chord: String) -> String { keyShown.isEmpty ? chord : keyShown[Keys.canon(chord)] ?? chord }

    static func searchIconSpec(_ value: String) -> String {
        let spec = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if spec.hasPrefix("symbol:") || spec.hasPrefix("image:") { return spec }
        if spec.hasPrefix("/") || spec.hasPrefix("~/") { return "image:" + spec }
        return "symbol:" + spec
    }

    static var current = Theme() { didSet { setLauncher(current) } }
    private(set) static var launcher = Theme()

    static func of(_ window: NSWindow?) -> Theme {
        window != nil && window === launcherWindow ? launcher : current
    }

    static weak var launcherWindow: NSWindow?

    private static let options: [String: Any] = [
        "prefixes": ["appearance.", "keys.", "toast.", "largetype.", "files.preview."],
        "keys": [
            "advanced.problems", "launcher.max_results", "launcher.favorites", "launcher.remember_for",
            "launcher.select_on_show", "launcher.reset_on_show", "launcher.clear_on_hide", "launcher.hide_on_blur",
            "launcher.hover_select", "launcher.preview", "launcher.placeholder",
        ],
    ]

    private static var settings: [String: Any] = [:]

    static func reload() {
        fonts = [:]
        settings = Core.dict("config.get", options)
        current = make(settings)
    }

    private static func setLauncher(_ theme: Theme) {
        launcher = theme.topMode.isEmpty ? theme : theme.joinedNotch
    }

    static func preview(_ choice: AppearanceChoice?) {
        guard let choice else {
            setLauncher(current)
            return
        }
        var values = settings
        if choice.key == "appearance.theme", settings.str(choice.key) != choice.value.base as? String {
            var projection = options
            projection["theme"] = choice.value.base
            values = Core.dict("config.get", projection)
        }
        guard values[choice.key] != nil else {
            setLauncher(current)
            return
        }
        values[choice.key] = choice.value.base
        var theme = make(values)
        if choice.key == "appearance.preview_position" || choice.key == "appearance.preview_width" {
            theme.preview = "auto"
        }
        setLauncher(theme)
    }

    static func make(_ all: [String: Any]) -> Theme {
        let o = all
        var t = Theme()
        func s(_ k: String) -> String { o.str("appearance." + k) }
        func n(_ k: String, _ d: CGFloat) -> CGFloat { CGFloat(o.num("appearance." + k, Double(d))) }
        func b(_ k: String, _ d: Bool) -> Bool { o.bool("appearance." + k, d) }
        if !s("material").isEmpty { t.material = s("material") }
        if !s("scheme").isEmpty { t.scheme = s("scheme") }
        let palette = palettes[s("palette")]
        t.custom = NSColor(hex: s("accent")) ?? palette?.accent
        t.accent = t.custom ?? .controlAccentColor
        t.tint = NSColor(hex: s("tint"))
        t.background = NSColor(hex: s("background"))
        if let palette, t.background == nil {
            t.background = palette.paper
            t.adaptiveSurface = true
        }
        t.fontName = s("font")
        t.fontSize = n("font_size", 15)
        t.mono = b("mono", false)
        t.width = n("width", t.width)
        t.maxRows = Int(n("max_rows", CGFloat(t.maxRows)))
        if !s("density").isEmpty { t.density = s("density") }
        let rowDefault: CGFloat = t.density == "dense" ? 30 : t.density == "compact" ? 38 : 46
        t.rowHeight = n("row_height." + t.density, rowDefault)
        t.iconSize = min(
            n("icon_size." + t.density, t.density == "dense" ? 22 : t.density == "compact" ? 28 : 34), t.rowHeight)
        t.padding = n("padding", t.padding)
        t.shadow = b("shadow", true)
        t.position = s("position").isEmpty ? "top" : s("position")
        t.screen = s("screen").isEmpty ? "mouse" : s("screen")
        t.sections = b("sections", true)
        t.scrollbar = s("scrollbar").isEmpty ? "overlay" : s("scrollbar")
        t.footerHints = b("footer_hints", true)
        t.previewLeft = s("preview_position") == "left"
        t.previewWidth = max(0.3, min(0.75, n("preview_width", 56) / 100))
        t.querySize = n("query_font_size", 21)
        t.subtitleSize = n("subtitle_font_size", 13)
        t.sectionSize = n("section_font_size", 11)
        t.stacked = s("subtitle_position") == "stacked" && b("subtitles", true)
        t.matchStyle = s("match_style").isEmpty ? "bold" : s("match_style")
        t.resultCount = b("result_count", true)
        let title = UI.lineHeight(t.font())
        let subtitle = UI.lineHeight(t.font(t.subtitleSize))
        t.rowHeight = max(t.rowHeight, t.stacked ? title + subtitle + 11 : max(title, subtitle) + 6)
        t.maxResults = max(1, min(500, all.int("launcher.max_results", 50)))
        t.hasFavorites = !(all["launcher.favorites"] as? [String] ?? []).isEmpty
        t.rememberFor = all.num("launcher.remember_for", 600)
        t.selectOnShow = all.bool("launcher.select_on_show", false)
        t.resetOnShow = all.bool("launcher.reset_on_show", true)
        t.clearOnHide = all.bool("launcher.clear_on_hide", true)
        t.hideOnBlur = all.bool("launcher.hide_on_blur", true)
        t.hoverSelect = all.bool("launcher.hover_select", true)
        t.problems = all.bool("advanced.problems", true)
        t.keyVim = all.bool("keys.vim", true)
        t.keyNumbers = all.bool("keys.numbers", true)
        for (name, builtin) in orderedKeys {
            let raw = all.str("keys." + name)
            guard !raw.isEmpty, raw != builtin else { continue }
            let chord = Keys.canon(raw)
            guard !chord.isEmpty, chord != builtin, t.keyAlias[chord] == nil else { continue }
            t.keyAlias[chord] = builtin
            t.keyShown[builtin] = chord
        }
        t.toastSecs = all.num("toast.duration", 2)
        t.toastPosition = all.str("toast.position").isEmpty ? "bottom" : all.str("toast.position")
        t.toastSize = CGFloat(all.num("toast.font_size", 14))
        t.largeFont = all.str("largetype.font")
        t.largeSize = CGFloat(all.num("largetype.size", 160))
        t.largeSecs = all.num("largetype.duration", 0)
        t.previewHighlight = all.bool("files.preview.highlight", true)
        t.previewArchives = all.bool("files.preview.archives", true)
        t.radius = n("corner_radius", 26)
        t.selectionRadius = n("selection_radius", t.selectionRadius)
        t.top = n("top", 0.22)
        if !s("layout").isEmpty { t.layout = s("layout") }
        t.icons = b("icons", true)
        switch s("search_icon") {
        case "none": t.searchIcon = ""
        case "magnifying_glass": t.searchIcon = "symbol:magnifyingglass"
        case "custom": t.searchIcon = searchIconSpec(s("search_icon_custom"))
        default: break
        }
        t.subtitles = b("subtitles", true)
        t.fileBreadcrumbs = s("file_breadcrumbs").ifEmpty("automatic")
        t.footer = b("footer", true)
        t.motion = n("motion", 1)
        t.animate = t.motion > 0
        t.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || s("motion_style") == "fade"
        t.motionStyle =
            t.reduceMotion
            ? "subtle" : ["fluid", "snappy", "subtle"].contains(s("motion_style")) ? s("motion_style") : "fluid"
        t.animateResults = b("animate_results", true)
        t.glide = b("glide", true) && !t.reduceMotion
        t.selection = s("selection").isEmpty ? "subtle" : s("selection")
        t.selectionColor = NSColor(hex: s("selection_color"))
        if let c = NSColor(hex: s("text")) ?? palette?.text {
            t.text = c
            t.faint = c.withAlphaComponent(0.55)
        }
        if let c = NSColor(hex: s("text_secondary")) ?? palette?.dim {
            t.dim =
                NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast && palette != nil
                ? t.text : c.contrasting(toward: t.text)
        }
        if palette != nil {
            t.line = t.text.withAlphaComponent(
                NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.42 : 0.16)
            t.hair = t.line
        }
        if let c = NSColor(hex: s("separator")) {
            t.line = c.contrasting(toward: t.text)
            t.hair = t.line
        }
        t.opacity = max(0, min(1, n("opacity", 0)))
        t.badges = b("badges", true)
        t.aliases = b("aliases", true)
        t.shortcuts = b("shortcuts", true)
        t.shortcutStyle = ["individual", "plain"].contains(s("shortcut_style")) ? s("shortcut_style") : "grouped"
        t.rowSeparators = ["inset", "full"].contains(s("row_separators")) ? s("row_separators") : "none"
        t.sectionIcons = b("section_icons", true)
        t.iconStyle = s("icon_style").isEmpty ? "plain" : s("icon_style")
        t.highlight = b("highlight_matches", true)
        t.tokenStyle = ["color", "chip", "underline", "off"].contains(s("token_style")) ? s("token_style") : "chip"
        for k in Spans.kinds { t.tokens[k] = NSColor(hex: s("token_" + k)) }
        let l = all
        t.preview = l.str("launcher.preview").isEmpty ? "auto" : l.str("launcher.preview")
        t.placeholder = l.str("launcher.placeholder").isEmpty ? "Search" : l.str("launcher.placeholder")
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency, t.material != "solid" {
            t.material = "solid"
        }
        t.selectionText = NSColor(hex: s("selection_text"))
        t.onAccent = t.selectionText ?? t.accentInk
        return t
    }

    var iconStyle = "plain"
    var tokenStyle = "chip"
    var tokens: [String: NSColor] = [:]

    static func lum(_ c: NSColor) -> CGFloat {
        guard let c = c.usingColorSpace(.sRGB) else { return 0.2 }
        func f(_ v: CGFloat) -> CGFloat { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(c.redComponent) + 0.7152 * f(c.greenComponent) + 0.0722 * f(c.blueComponent)
    }

    static func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let x = lum(a), y = lum(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    static func isDark(_ c: NSColor) -> Bool { contrast(c, .white) >= contrast(c, .black) }

    static func glassContentAppearance(over overlay: NSColor) -> NSAppearance? {
        guard let overlay = overlay.usingColorSpace(.sRGB) else { return nil }
        let fill = overlay.withAlphaComponent(1)
        let alpha = overlay.alphaComponent
        guard let darkest = NSColor.black.blended(withFraction: alpha, of: fill),
            let lightest = NSColor.white.blended(withFraction: alpha, of: fill)
        else { return nil }
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if contrast(darkest, .black) >= 4.5 {
            return NSAppearance(named: highContrast ? .accessibilityHighContrastAqua : .aqua)
        }
        if contrast(lightest, .white) >= 4.5 {
            return NSAppearance(named: highContrast ? .accessibilityHighContrastDarkAqua : .darkAqua)
        }
        return nil
    }

    var accentInk: NSColor {
        let custom = selectionColor ?? custom
        let background = background
        let opacity = material == "solid" ? 1 : opacity
        return NSColor(name: nil) { appearance in
            var ink = NSColor.white
            appearance.performAsCurrentDrawingAppearance {
                let window = NSColor.windowBackgroundColor
                let surface =
                    background.flatMap {
                        window.blended(withFraction: $0.alphaComponent * opacity, of: $0.withAlphaComponent(1))
                    } ?? window
                ink = Self.accentPair(custom, over: surface).1
            }
            return ink
        }
    }

    static func accentPair(_ custom: NSColor?, over surface: NSColor = .windowBackgroundColor) -> (NSColor, NSColor) {
        let color = custom ?? .selectedContentBackgroundColor
        let alpha = color.alphaComponent
        let fill = alpha == 1 ? color : surface.blended(withFraction: alpha, of: color.withAlphaComponent(1)) ?? color
        return (color, isDark(fill) ? .white : .black)
    }

    struct Selection {
        var fill: NSColor
        var border: NSColor?
        var width: CGFloat = 0
    }

    func selectionLook(dark: Bool) -> Selection {
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        switch selection {
        case "accent":
            return Selection(fill: Self.accentPair(selectionColor ?? custom).0)
        case "tinted":
            let color = selectionColor ?? accent
            return Selection(
                fill: color.withAlphaComponent(dark ? 0.21 : 0.12),
                border: contrast ? text.withAlphaComponent(0.65) : color.withAlphaComponent(dark ? 0.38 : 0.25),
                width: contrast ? 1.5 : 0.5)
        case "outline":
            let c = selectionColor ?? accent
            return Selection(fill: c.withAlphaComponent(0.1), border: c, width: contrast ? 2 : 1.5)
        default:
            let fill = text.withAlphaComponent(contrast ? 0.2 : dark ? 0.12 : 0.14)
            return Selection(fill: fill, border: contrast ? text.withAlphaComponent(0.5) : nil, width: contrast ? 1 : 0)
        }
    }

    func paintSelection(_ r: NSRect, dark: Bool) {
        let look = selectionLook(dark: dark)
        let radius = Self.clampedRadius(selectionRadius, for: r.size)
        look.fill.setFill()
        NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
        guard let border = look.border else { return }
        let inner = r.insetBy(dx: look.width / 2, dy: look.width / 2)
        let path = NSBezierPath(
            roundedRect: inner, xRadius: max(0, radius - look.width / 2), yRadius: max(0, radius - look.width / 2))
        path.lineWidth = look.width
        border.setStroke()
        path.stroke()
    }

    static var mouseScreen: NSScreen? {
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
    }

    var appearance: NSAppearance? {
        switch scheme {
        case "dark": return NSAppearance(named: .darkAqua)
        case "light": return NSAppearance(named: .aqua)
        default:
            guard !adaptiveSurface, let bg = background, material == "solid" || bg.alphaComponent * opacity >= 0.6
            else { return nil }
            return NSAppearance(named: Self.isDark(bg) ? .darkAqua : .aqua)
        }
    }

    private struct Face: Hashable {
        let name: String, mono: Bool, size: CGFloat, weight: CGFloat
    }

    private static var fonts: [Face: NSFont] = [:]

    static func clampedFontSize(_ size: CGFloat) -> CGFloat { size.isFinite ? min(2048, max(1, size)) : UI.Size.body }

    func font(_ size: CGFloat? = nil, _ weight: NSFont.Weight = .regular) -> NSFont {
        let size = Self.clampedFontSize(size ?? fontSize)
        let key = Face(name: fontName, mono: mono, size: size, weight: weight.rawValue)
        if let f = Theme.fonts[key] { return f }
        let f = makeFont(size, weight)
        if Theme.fonts.count >= 384 { Theme.fonts.removeAll(keepingCapacity: true) }
        Theme.fonts[key] = f
        return f
    }

    var previewKey: String {
        "\(fontName)|\(fontSize)|\(mono)|\(text)|\(dim)|\(line)|\(accent)|\(scheme)|\(Icons.scale)"
    }

    func makeFont(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        if !fontName.isEmpty, let f = NSFont(name: fontName, size: size) {
            return weight >= .semibold ? NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) : f
        }
        return mono ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
    }

    func color(_ token: String) -> NSColor {
        switch token {
        case "accent": return accent
        case "text", "label": return text
        case "dim", "secondary": return dim
        case "faint", "tertiary": return faint
        case "ghost", "quaternary": return text.withAlphaComponent(0.25)
        case "line", "separator": return line
        case "fill": return text.withAlphaComponent(0.08)
        case "surface": return text.withAlphaComponent(0.05)
        case "panel": return text.withAlphaComponent(0.04)
        case "sel": return text.withAlphaComponent(0.09)
        case "sep": return line
        case "ok": return .systemGreen
        case "warn": return .systemOrange
        case "error": return .systemRed
        case "bg", "background": return background ?? .windowBackgroundColor
        case "red": return .systemRed
        case "orange": return .systemOrange
        case "yellow": return .systemYellow
        case "green": return .systemGreen
        case "mint": return .systemMint
        case "teal": return .systemTeal
        case "cyan": return .systemCyan
        case "blue": return .systemBlue
        case "indigo": return .systemIndigo
        case "purple": return .systemPurple
        case "pink": return .systemPink
        case "brown": return .systemBrown
        case "gray", "grey": return .systemGray
        case "white": return .white
        case "black": return .black
        case "clear": return .clear
        default: return NSColor(hex: token) ?? .labelColor
        }
    }
}

extension NSColor {
    func over(_ surface: NSColor) -> NSColor {
        guard let a = usingColorSpace(.sRGB), a.alphaComponent < 1, let b = surface.usingColorSpace(.sRGB) else {
            return self
        }
        let f = a.alphaComponent
        return NSColor(
            srgbRed: a.redComponent * f + b.redComponent * (1 - f),
            green: a.greenComponent * f + b.greenComponent * (1 - f),
            blue: a.blueComponent * f + b.blueComponent * (1 - f), alpha: 1)
    }

    func contrasting(toward ink: NSColor) -> NSColor {
        guard NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
            let a = usingColorSpace(.sRGB), let b = ink.usingColorSpace(.sRGB)
        else { return self }
        let mixed = a.withAlphaComponent(1).blended(withFraction: 0.4, of: b.withAlphaComponent(1)) ?? a
        return mixed.withAlphaComponent(max(a.alphaComponent, 0.5))
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}
