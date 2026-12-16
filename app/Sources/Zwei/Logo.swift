import AppKit

enum Logo {
    static func path(in r: CGRect, stroke: CGFloat) -> (curve: CGPath, dots: [CGRect]) {
        let a = (r.width - stroke) / 2
        let c = CGPoint(x: r.midX, y: r.midY)
        let curve = CGMutablePath()
        let steps = 160
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
            let s = sin(t), k = 1 + s * s
            let p = CGPoint(x: c.x + a * cos(t) / k, y: c.y + a * 1.25 * s * cos(t) / k)
            if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
        }
        curve.closeSubpath()
        let d = a * 0.2
        let off = a * 0.56
        let dots = [
            CGRect(x: c.x - off - d, y: c.y - d, width: d * 2, height: d * 2),
            CGRect(x: c.x + off - d, y: c.y - d, width: d * 2, height: d * 2),
        ]
        return (curve, dots)
    }

    static func draw(in r: CGRect, color: NSColor, ctx: CGContext) {
        let stroke = r.width * 0.085
        let (curve, dots) = path(in: r, stroke: stroke)
        ctx.saveGState()
        ctx.addPath(curve)
        ctx.setLineWidth(stroke)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(color.cgColor)
        ctx.strokePath()
        ctx.setFillColor(color.cgColor)
        dots.forEach { ctx.fillEllipse(in: $0) }
        ctx.restoreGState()
    }

    static func image(size: CGFloat, template: Bool = true) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: rect.insetBy(dx: size * 0.04, dy: size * 0.04), color: .black, ctx: ctx)
            return true
        }
        img.isTemplate = template
        return img
    }

    static func appIcon(_ px: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: px, height: px), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let inset = px * 0.1
            let tile = rect.insetBy(dx: inset, dy: inset)
            let radius = tile.width * 0.225
            let shape = CGPath(roundedRect: tile, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -px * 0.012), blur: px * 0.03,
                color: NSColor.black.withAlphaComponent(0.3).cgColor)
            ctx.addPath(shape)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addPath(shape)
            ctx.clip()
            let colors =
                [
                    NSColor(srgbRed: 0.33, green: 0.47, blue: 1, alpha: 1).cgColor,
                    NSColor(srgbRed: 0.55, green: 0.32, blue: 0.98, alpha: 1).cgColor,
                    NSColor(srgbRed: 0.93, green: 0.38, blue: 0.72, alpha: 1).cgColor,
                ] as CFArray
            if let g = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 0.55, 1])
            {
                ctx.drawLinearGradient(
                    g, start: CGPoint(x: tile.minX, y: tile.maxY), end: CGPoint(x: tile.maxX, y: tile.minY), options: []
                )
            }
            let gloss =
                [NSColor.white.withAlphaComponent(0.35).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: gloss, locations: [0, 1])
            {
                ctx.drawLinearGradient(
                    g, start: CGPoint(x: tile.midX, y: tile.maxY), end: CGPoint(x: tile.midX, y: tile.midY), options: []
                )
            }
            ctx.restoreGState()
            ctx.addPath(shape)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(px * 0.004)
            ctx.strokePath()
            let mark = tile.insetBy(dx: tile.width * 0.17, dy: tile.width * 0.17)
            ctx.setShadow(
                offset: CGSize(width: 0, height: -px * 0.006), blur: px * 0.012,
                color: NSColor.black.withAlphaComponent(0.25).cgColor)
            draw(in: mark, color: .white, ctx: ctx)
            return true
        }
    }
}
