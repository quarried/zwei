import AppKit

enum UI {
    enum Space {
        static let xxs: CGFloat = 2, xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24
    }

    enum Radius {
        static let chip: CGFloat = 5, control: CGFloat = 8, tile: CGFloat = 10, card: CGFloat = 12, block: CGFloat = 14,
            hud: CGFloat = 23
    }

    enum Size {
        static let caption: CGFloat = 11, footnote: CGFloat = 12, body: CGFloat = 13, callout: CGFloat = 14,
            title: CGFloat = 17
    }

    static func scale(_ v: NSView?) -> CGFloat {
        v?.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    static func snap(_ x: CGFloat, _ scale: CGFloat) -> CGFloat { (x * scale).rounded() / scale }

    static func digits(_ f: NSFont) -> NSFont {
        let d = f.fontDescriptor.addingAttributes([
            .featureSettings: [
                [
                    NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                    NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
                ]
            ]
        ])
        return NSFont(descriptor: d, size: f.pointSize) ?? f
    }

    static func font(_ size: CGFloat, weight: NSFont.Weight, design: String, theme: Theme) -> NSFont {
        let size = Theme.clampedFontSize(size)
        switch design {
        case "", "default": return theme.font(size, weight)
        case "mono", "monospaced":
            return theme.mono ? theme.font(size, weight) : .monospacedSystemFont(ofSize: size, weight: weight)
        case "rounded", "serif":
            let base = NSFont.systemFont(ofSize: size, weight: weight)
            guard let desc = base.fontDescriptor.withDesign(design == "rounded" ? .rounded : .serif) else {
                return base
            }
            return NSFont(descriptor: desc, size: size) ?? base
        default:
            var custom = theme
            custom.fontName = design
            return custom.font(size, weight)
        }
    }

    static func textStyle(
        _ style: String, size: CGFloat = 0, weight: String = "", design: String = "",
        theme t: Theme = .current
    ) -> (font: NSFont, color: NSColor) {
        let weights: [String: NSFont.Weight] = [
            "light": .light, "medium": .medium, "semibold": .semibold, "bold": .bold, "heavy": .heavy,
        ]
        let w =
            weights[weight]
            ?? (weight.isEmpty && ["title", "headline", "label"].contains(style) ? .semibold : .regular)
        let base: CGFloat
        switch style {
        case "title": base = 20
        case "headline": base = Size.callout
        case "caption", "label": base = Size.caption
        case "mono": base = Size.footnote
        default: base = Size.body
        }
        let face = style == "mono" && design.isEmpty ? "mono" : design
        let f = font(size > 0 ? size : base, weight: w, design: face, theme: t)
        return (style == "digits" ? digits(f) : f, style == "label" || style == "caption" ? t.dim : t.text)
    }

    static func snap(_ r: NSRect, _ scale: CGFloat) -> NSRect {
        let x = snap(r.minX, scale), y = snap(r.minY, scale)
        return NSRect(x: x, y: y, width: snap(r.maxX, scale) - x, height: snap(r.maxY, scale) - y)
    }

    static func lineHeight(_ font: NSFont) -> CGFloat { ceil(font.ascender - font.descender + font.leading) }

    static func text(
        _ s: String, in r: NSRect, font: NSFont, color: NSColor, align: NSTextAlignment = .left,
        truncate: NSLineBreakMode = .byTruncatingTail
    ) {
        let p = NSMutableParagraphStyle()
        p.alignment = align
        p.lineBreakMode = truncate
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
            .draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    static func text(
        _ s: String, centeredIn r: NSRect, font: NSFont, color: NSColor, align: NSTextAlignment = .left,
        truncate: NSLineBreakMode = .byTruncatingTail
    ) {
        let h = lineHeight(font)
        text(
            s, in: NSRect(x: r.minX, y: (r.midY - h / 2).rounded(), width: r.width, height: h),
            font: font, color: color, align: align, truncate: truncate)
    }

    static func hairline(_ r: NSRect, in v: NSView, theme t: Theme = .current) {
        let s = scale(v)
        let rule =
            r.width >= r.height
            ? NSRect(x: snap(r.minX, s), y: snap(r.minY, s), width: snap(r.width, s), height: 1 / s)
            : NSRect(x: snap(r.minX, s), y: snap(r.minY, s), width: 1 / s, height: snap(r.height, s))
        t.hair.setFill()
        rule.fill(using: .sourceOver)
    }

    static func ink(_ t: Theme, selected: Bool, disabled: Bool = false) -> (primary: NSColor, secondary: NSColor) {
        guard selected else { return (disabled ? t.dim : t.text, t.dim) }
        let onAccent = t.selection == "accent"
        let primary = onAccent ? t.onAccent : t.text
        let secondary = onAccent ? primary.withAlphaComponent(0.78) : t.dim
        let look = t.selectionLook(dark: NSAppearance.currentDrawing().isDark)
        let surface = look.fill.over(t.background ?? .windowBackgroundColor)
        if Theme.contrast(secondary.over(surface), surface) >= 4.5 { return (primary, secondary) }
        let stronger = primary.withAlphaComponent(0.93)
        return (primary, Theme.contrast(stronger.over(surface), surface) >= 4.5 ? stronger : primary)
    }

    @discardableResult
    static func chip(
        _ s: String, at p: NSPoint, height h: CGFloat, font: NSFont, fill: NSColor, ink: NSColor,
        stroke: NSColor? = nil, anchor: NSTextAlignment = .left, minWidth: CGFloat = 0
    ) -> NSRect {
        let w = max(minWidth, h, ceil((s as NSString).size(withAttributes: [.font: font]).width) + h * 0.6)
        let x = anchor == .right ? p.x - w : anchor == .center ? p.x - w / 2 : p.x
        let r = NSRect(x: x.rounded(), y: p.y.rounded(), width: w.rounded(), height: h)
        fill.setFill()
        let path = NSBezierPath(roundedRect: r, xRadius: h / 2, yRadius: h / 2)
        path.fill()
        if let stroke {
            stroke.setStroke()
            path.lineWidth = 1
            NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: h / 2 - 0.5, yRadius: h / 2 - 0.5).stroke()
        }
        text(s, centeredIn: r, font: font, color: ink, align: .center)
        return r
    }

    static func symbol(
        _ name: String, _ label: String?, size: CGFloat = Size.body, weight: NSFont.Weight = .regular,
        scale: NSImage.SymbolScale = .medium
    ) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight, scale: scale))
    }

    static func iconButton(
        _ name: String, _ label: String, size: CGFloat = Size.callout, target: AnyObject?, action: Selector?
    ) -> NSButton {
        let b = NSButton(image: symbol(name, label, size: size) ?? NSImage(), target: target, action: action)
        b.isBordered = false
        b.imagePosition = .imageOnly
        b.toolTip = label
        b.setAccessibilityLabel(label)
        return b
    }
}

struct RowMetrics {
    let height: CGFloat, icon: CGFloat, pad: CGFloat, gap: CGFloat
    let title: NSFont, subtitle: NSFont, hint: NSFont

    init(_ t: Theme) {
        height = t.rowHeight
        icon = t.icons ? t.iconSize : 0
        pad = t.padding
        gap = UI.Space.m
        title = t.font()
        subtitle = t.font(t.subtitleSize)
        hint = t.font(UI.Size.footnote, .medium)
    }
}

struct HeaderMetrics {
    let height: CGFloat, icon: CGFloat, pad: CGFloat, gap: CGFloat, query: NSFont

    init(_ t: Theme) {
        height = t.headerHeight
        icon = t.iconSize
        pad = t.padding
        gap = UI.Space.m
        query = t.font(t.querySize)
    }
}

class DrawnView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ s: NSSize) {
        let changed = s != frame.size
        super.setFrameSize(s)
        if changed { needsDisplay = true }
    }
}

extension NSPasteboard {
    static func copy(_ s: String) {
        _ = Host.setClip(["text": s])
    }
}

extension NSView {
    var px: CGFloat { 1 / UI.scale(self) }
    func snap(_ x: CGFloat) -> CGFloat { UI.snap(x, UI.scale(self)) }
    func snap(_ r: NSRect) -> NSRect { UI.snap(r, UI.scale(self)) }
}
