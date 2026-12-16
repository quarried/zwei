import AppKit

struct TopEdge {
    let frame: NSRect
    let bar: CGFloat
    let notch: NSRect?
    let scale: CGFloat

    static let level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)

    static let managers: [(id: String, note: String)] = [
        (
            "com.jordanbaird.Ice",
            "Ice is running: if its bar opens under Zwei, turn off Show on Hover in Ice Settings ▸ General."
        ),
        (
            "com.surteesstudios.Bartender",
            "Bartender is running: if its items open under Zwei, turn off showing them on hover in Bartender's settings."
        ),
    ]

    static func noteManagers() {
        let d = UserDefaults.standard
        for m in managers
        where !d.bool(forKey: "notch.noted." + m.id)
            && !NSRunningApplication.runningApplications(withBundleIdentifier: m.id).isEmpty
        {
            d.set(true, forKey: "notch.noted." + m.id)
            Toast.show(m.note, kind: "warn", secs: 6)
            return
        }
    }

    init(_ s: NSScreen) {
        frame = s.frame
        scale = max(1, s.backingScaleFactor)
        let px = { [scale] (v: CGFloat) in (v * scale).rounded(.up) / scale }
        let reserved = frame.maxY - s.visibleFrame.maxY
        let inset = s.safeAreaInsets.top
        let system = max(NSStatusBar.system.thickness, NSApp.mainMenu?.menuBarHeight ?? 0)
        if inset > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            let x0 = px(frame.minX + l.width), x1 = frame.maxX - px(r.width)
            notch = x1 > x0 ? NSRect(x: x0, y: frame.maxY - px(inset), width: x1 - x0, height: px(inset)) : nil
            bar = px(max(inset, reserved, l.height, r.height))
        } else {
            notch = nil
            bar = px(reserved > 0 ? reserved : system)
        }
    }

    func px(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
    var shoulder: CGFloat { px(bar / 5) }
    var housing: CGFloat { px((notch?.height ?? bar) * 0.3) }
    var seed: NSRect {
        let w = notch?.width ?? px(bar * 5)
        return NSRect(x: notch?.minX ?? px(frame.midX - w / 2), y: frame.maxY - bar, width: w, height: bar)
    }
}

enum TopShape {
    static func path(_ size: CGSize, shoulder s: CGFloat, radius r: CGFloat) -> CGPath {
        let w = size.width, h = size.height
        let s = max(0, min(s, w / 4, h / 2))
        let r = max(0, min(r, (w - 2 * s) / 2, h - s))
        let p = CGMutablePath()
        func corner(_ a: CGPoint, _ b: CGPoint, _ k: CGFloat) {
            if k > 0 { p.addArc(tangent1End: a, tangent2End: b, radius: k) } else { p.addLine(to: a) }
        }
        p.move(to: CGPoint(x: 0, y: h))
        p.addLine(to: CGPoint(x: w, y: h))
        corner(CGPoint(x: w - s, y: h), CGPoint(x: w - s, y: 0), s)
        corner(CGPoint(x: w - s, y: 0), CGPoint(x: s, y: 0), r)
        corner(CGPoint(x: s, y: 0), CGPoint(x: s, y: h), r)
        corner(CGPoint(x: s, y: h), CGPoint(x: 0, y: h), s)
        p.closeSubpath()
        return p
    }

    static func island(
        _ size: CGSize, column x0: CGFloat, _ c: CGFloat, band: CGFloat, fillet f: CGFloat, shoulder s: CGFloat,
        radius r: CGFloat
    ) -> CGPath {
        let w = size.width, h = size.height, yb = h - band
        let c = min(c, w)
        guard yb > 0, w > c + 1 else {
            return c > 0 ? path(CGSize(width: w, height: h), shoulder: 0, radius: r) : CGMutablePath()
        }
        let x0 = max(0, min(x0, w - c)), x1 = x0 + c
        let s = max(0, min(s, w / 4, yb / 2))
        let r = max(0, min(r, (w - 2 * s) / 2, yb - s))
        let f = c > 0 ? max(0, min(f, x0 - s, w - s - x1, yb - s)) : 0
        let p = CGMutablePath()
        func corner(_ a: CGPoint, _ b: CGPoint, _ k: CGFloat) {
            if k > 0 { p.addArc(tangent1End: a, tangent2End: b, radius: k) } else { p.addLine(to: a) }
        }
        if c > 0 {
            p.move(to: CGPoint(x: x0, y: h))
            p.addLine(to: CGPoint(x: x1, y: h))
            corner(CGPoint(x: x1, y: yb), CGPoint(x: w, y: yb), f)
        } else {
            p.move(to: CGPoint(x: w / 2, y: yb))
        }
        p.addLine(to: CGPoint(x: w, y: yb))
        corner(CGPoint(x: w - s, y: yb), CGPoint(x: w - s, y: 0), s)
        corner(CGPoint(x: w - s, y: 0), CGPoint(x: s, y: 0), r)
        corner(CGPoint(x: s, y: 0), CGPoint(x: s, y: yb), r)
        corner(CGPoint(x: s, y: yb), CGPoint(x: 0, y: yb), s)
        if c > 0 {
            corner(CGPoint(x: x0, y: yb), CGPoint(x: x0, y: h), f)
        }
        p.closeSubpath()
        return p
    }
}

extension Theme {
    static let topModes: Set = ["menubar", "island", "wings"]
    var topMode: String { Self.topModes.contains(layout) ? layout : "" }

    var joinedNotch: Theme {
        func reads(_ c: NSColor, _ k: CGFloat) -> Bool { Self.contrast(c.over(.black), .black) >= k }
        var t = self
        t.material = "solid"
        t.scheme = "dark"
        t.background = .black
        t.opacity = 1
        t.tint = nil
        t.shadow = false
        t.appearance?.performAsCurrentDrawingAppearance {
            if !reads(text, 4.5) {
                t.text = .labelColor
                t.faint = .tertiaryLabelColor
            }
            if !reads(dim, 4.5) { t.dim = Self.dimDefault }
            if !reads(line, 1.4) {
                t.line = Self.hairline
                t.hair = t.line
            }
            if let c = custom, !reads(c, 3) {
                t.custom = nil
                t.accent = .controlAccentColor
            }
            if let c = selectionColor, !reads(c, 1.6) { t.selectionColor = nil }
            let fill = Self.accentPair(t.selectionColor ?? t.custom).0.over(.black)
            if let c = t.selectionText, Self.contrast(c.over(fill), fill) < 4.5 { t.selectionText = nil }
        }
        t.onAccent = t.selectionText ?? t.accentInk
        return t
    }

    func fitted(to band: CGFloat) -> Theme {
        var t = self
        func fit(_ size: CGFloat) -> CGFloat {
            let height = UI.lineHeight(font(size))
            return height > band - 2 ? max(8, floor(size * (band - 2) / height)) : size
        }
        t.querySize = fit(min(querySize, max(13, (band * 0.45).rounded())))
        t.fontSize = fit(min(fontSize, max(13, (band * 0.4).rounded())))
        t.subtitleSize = fit(min(subtitleSize, max(11, t.fontSize - 2)))
        t.iconSize = min(iconSize, max(1, band - 2), max(14, (band * 0.55).rounded()))
        t.padding = min(padding, 12)
        t.rowHeight = band
        return t
    }
}
