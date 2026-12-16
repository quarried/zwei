import CoreGraphics
import SwiftUI

struct AboutZweiView: View {
    @Environment(\.displayScale) private var displayScale
    @State private var artwork: AboutZweiArtwork?

    private var scale: Int { displayScale > 1 ? 2 : 1 }

    private var version: String? {
        let bundle = Bundle.main
        let release = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        if let release, !release.isEmpty {
            if let build, !build.isEmpty, build != release { return "Version \(release) (\(build))" }
            return "Version \(release)"
        }
        return build.flatMap { $0.isEmpty ? nil : "Build \($0)" }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if let artwork {
                    FractalGlass(artwork: artwork)
                }
            }
            .aspectRatio(Double(AboutZweiArtwork.width) / Double(AboutZweiArtwork.height), contentMode: .fit)
            .frame(maxWidth: CGFloat(AboutZweiArtwork.width))
            .accessibilityHidden(true)

            VStack(spacing: 7) {
                Text("Zwei")
                    .font(.system(size: 42, weight: .semibold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Text("Keyboard launcher for macOS")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                if let version {
                    Text(version)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(.top, 7)
                }
                if let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String,
                    !copyright.isEmpty
                {
                    Text(copyright)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: scale) {
            let image = await AboutZweiArtwork.image(scale: scale)
            if !Task.isCancelled { artwork = image }
        }
    }
}

private struct FractalGlass: View {
    let artwork: AboutZweiArtwork
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = FractalShape(outline: artwork.outline)
        ZStack {
            if reduceTransparency {
                shape.fill(Color(nsColor: .windowBackgroundColor))
            } else {
                Color.clear.glassEffect(.clear, in: shape).opacity(0.44)
            }
            Image(decorative: artwork.surface, scale: 1).resizable()
            Image(decorative: artwork.reflection, scale: 1).resizable()
                .opacity(hovered && !reduceMotion ? 0.95 : 0.35)
            if contrast == .increased {
                shape.stroke(.primary.opacity(0.72), lineWidth: 1)
            }
        }
        .contentShape(shape)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: hovered)
    }
}

private struct FractalShape: Shape {
    let outline: Path

    func path(in rect: CGRect) -> Path {
        outline.applying(
            CGAffineTransform(translationX: rect.minX, y: rect.minY)
                .scaledBy(
                    x: rect.width / CGFloat(AboutZweiArtwork.width), y: rect.height / CGFloat(AboutZweiArtwork.height)))
    }
}

private struct AboutZweiArtwork {
    let outline: Path
    let surface: CGImage
    let reflection: CGImage
    static let width = 460
    static let height = 324

    private static let standard = Task.detached(priority: .userInitiated) { render(scale: 1) }
    private static let retina = Task.detached(priority: .userInitiated) { render(scale: 2) }

    static func image(scale: Int) async -> Self? {
        await (scale > 1 ? retina : standard).value
    }

    private static func contains(_ x: Double, _ y: Double) -> Bool {
        let y2 = y * y
        let a = x - 0.25
        let q = a * a + y2
        if q * (q + a) <= 0.25 * y2 || (x + 1) * (x + 1) + y2 <= 0.0625 { return true }

        var u = 0.0, v = 0.0, u2 = 0.0, v2 = 0.0
        for _ in 0..<150 {
            v = 2 * u * v + y
            u = u2 - v2 + x
            u2 = u * u
            v2 = v * v
            if u2 + v2 > 4 { return false }
        }
        return true
    }

    private static func coverage(w: Int, h: Int, scale: Int) -> [UInt8] {
        let angle = 0.43
        let step = 1 / (142 * Double(scale))
        let dx = cos(angle) * step
        let dy = sin(angle) * step
        var mask = [UInt8](repeating: 0, count: w * h)
        for row in 0..<h {
            let y = Double(row) + 0.5 - Double(h) / 2
            for col in 0..<w {
                let x = Double(col) + 0.5 - Double(w) / 2
                let re = -0.51 + x * dx + y * dy
                let im = x * dy - y * dx
                var samples: UInt8 = 0
                for i in [-0.25, 0.25] {
                    for j in [-0.25, 0.25] where contains(re + i * dx + j * dy, im + i * dy - j * dx) {
                        samples += 1
                    }
                }
                mask[row * w + col] = samples
            }
        }
        return mask
    }

    private static func depths(_ mask: [UInt8], w: Int, h: Int) -> [Float] {
        let diagonal: Float = 1.41421356
        var d = mask.map { $0 == 4 ? Float(1e4) : Float($0) / 4 }
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                d[i] = min(d[i], d[i - 1] + 1, d[i - w] + 1, d[i - w - 1] + diagonal, d[i - w + 1] + diagonal)
            }
        }
        for y in stride(from: h - 2, through: 1, by: -1) {
            for x in stride(from: w - 2, through: 1, by: -1) {
                let i = y * w + x
                d[i] = min(d[i], d[i + 1] + 1, d[i + w] + 1, d[i + w - 1] + diagonal, d[i + w + 1] + diagonal)
            }
        }
        return d
    }

    private static func smooth(_ field: [Float], w: Int, h: Int, radius: Int) -> [Float] {
        var rows = [Float](repeating: 0, count: field.count), result = rows
        let count = Float(2 * radius + 1)
        for y in 0..<h {
            var sum: Float = 0
            for x in -radius..<(w + radius) {
                if x + radius < w { sum += field[y * w + x + radius] }
                if x - radius > 0 { sum -= field[y * w + x - radius - 1] }
                if x >= 0 && x < w { rows[y * w + x] = sum / count }
            }
        }
        for x in 0..<w {
            var sum: Float = 0
            for y in -radius..<(h + radius) {
                if y + radius < h { sum += rows[(y + radius) * w + x] }
                if y - radius > 0 { sum -= rows[(y - radius - 1) * w + x] }
                if y >= 0 && y < h { result[y * w + x] = sum / count }
            }
        }
        return result
    }

    private static func contour(_ mask: [UInt8], w: Int, scale: Int) -> Path {
        let stride = 2 * width
        var next = [Int: Int]()
        for y in 0..<(height - 1) {
            for x in 0..<(width - 1) {
                let i = (y * w + x) * scale
                let below = i + w * scale
                let cell =
                    (mask[i] >= 2 ? 1 : 0) | (mask[i + scale] >= 2 ? 2 : 0)
                    | (mask[below + scale] >= 2 ? 4 : 0) | (mask[below] >= 2 ? 8 : 0)
                let top = 2 * y * stride + 2 * x + 1
                let left = top + stride - 1, right = left + 2, bottom = top + 2 * stride
                switch cell {
                case 1: next[top] = left
                case 2: next[right] = top
                case 3: next[right] = left
                case 4: next[bottom] = right
                case 5:
                    next[top] = left
                    next[bottom] = right
                case 6: next[bottom] = top
                case 7: next[bottom] = left
                case 8: next[left] = bottom
                case 9: next[top] = bottom
                case 10:
                    next[right] = top
                    next[left] = bottom
                case 11: next[right] = bottom
                case 12: next[left] = right
                case 13: next[top] = right
                case 14: next[left] = top
                default: break
                }
            }
        }
        func point(_ n: Int) -> CGPoint {
            let offset = 0.5 / CGFloat(scale)
            return CGPoint(x: CGFloat(n % stride) / 2 + offset, y: CGFloat(n / stride) / 2 + offset)
        }
        let path = CGMutablePath()
        while let start = next.keys.first {
            path.move(to: point(start))
            var n = start
            while let end = next.removeValue(forKey: n) {
                n = end
                path.addLine(to: point(n))
            }
            path.closeSubpath()
        }
        return Path(path)
    }

    private typealias RGB = SIMD3<Double>

    private static func render(scale: Int) -> Self? {
        let w = width * scale, h = height * scale
        let mask = coverage(w: w, h: h, scale: scale)
        let field = depths(mask, w: w, h: h)
        let outline = contour(mask, w: w, scale: scale)
        let slope = smooth(field, w: w, h: h, radius: 5 * scale)
        let delta = 4 * scale
        let normalizer = Double(2 * delta)
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        var reflection = rgba
        for row in 0..<h {
            for col in 0..<w {
                let i = row * w + col
                guard mask[i] > 0 else { continue }
                let coverage = Double(mask[i]) / 4
                let nx =
                    Double(slope[row * w + min(w - 1, col + delta)] - slope[row * w + max(0, col - delta)]) / normalizer
                let ny =
                    Double(slope[min(h - 1, row + delta) * w + col] - slope[max(0, row - delta) * w + col]) / normalizer
                let depth = Double(field[i]) / Double(scale)
                let x = (Double(col) / Double(w) - 0.5) * 2
                let y = (Double(row) / Double(h) - 0.5) * 2

                let bevel = exp(-depth / 9)
                let normal = max(0.30, hypot(nx, ny))
                let facing = (nx * 0.58 + ny * 0.81) / normal
                let key = max(0, facing), bounce = max(0, -facing)
                let rim = exp(-depth / 1.45)
                let bend = (depth - 3.1 - 4.5 * bounce) / (1.15 + bounce)
                let caustic = exp(-bend * bend)
                let curve = y + 0.38 * x + 0.50 * x * x - 0.065
                let reflected = curve + (ny + 0.40 * nx) * exp(-depth / 13) * 0.48
                let pane = exp(-pow((reflected + 0.16) / 0.21, 2)) / (1 + exp(56 * (reflected + 0.04)))
                let seam = exp(-pow((reflected + 0.04) / 0.012, 2))
                let roll = exp(-pow((depth - 6) / 4.4, 2))
                let prism = 0.5 + 0.5 * sin(3.4 * x - 2.8 * y + 2.8 * bevel + 2 * facing)
                let violet = RGB(0.43, 0.31, 0.93), lagoon = RGB(0.12, 0.75, 0.82)
                let tint = violet + (lagoon - violet) * (0.5 + 0.5 * sin(3 * x - 2.5 * y + 2.5 * bevel))
                let pigment = 0.105 + 0.19 * pane + 0.15 * bevel
                let absorption = bevel * 0.18 + roll * (0.32 + 0.34 * key)
                let glint = rim * (0.49 + 0.50 * key) + caustic * (0.11 + 0.65 * bounce)
                let spectral = RGB(0.28, 0.91, 1) + (RGB(1, 0.62, 0.79) - RGB(0.28, 0.91, 1)) * prism
                let edgeLight = spectral + (RGB(repeating: 1) - spectral) * key
                let white = RGB(repeating: 1)
                var color = tint * pigment
                var alpha = pigment
                func coat(_ rgb: RGB, _ opacity: Double) {
                    color = rgb * opacity + color * (1 - opacity)
                    alpha = opacity + alpha * (1 - opacity)
                }
                coat(RGB(0.045, 0.09, 0.23), absorption)
                coat(spectral, roll * (0.12 + 0.32 * bounce))
                coat(edgeLight, min(1, glint))
                coat(white, 0.18 * pane + (0.14 + 0.33 * key) * seam)
                for c in 0..<3 { rgba[i * 4 + c] = UInt8((color[c] * coverage * 255).rounded()) }
                rgba[i * 4 + 3] = UInt8((alpha * coverage * 255).rounded())

                let strip = exp(-pow((facing - 0.42 - 0.20 * x) / 0.18, 2))
                let flare = min(1, strip * (0.9 * bevel + 0.27 * caustic) + seam * 0.19)
                let pearl = RGB(0.85, 0.97, 1)
                for c in 0..<3 { reflection[i * 4 + c] = UInt8((pearl[c] * flare * coverage * 255).rounded()) }
                reflection[i * 4 + 3] = UInt8((flare * coverage * 255).rounded())
            }
        }
        func image(_ pixels: [UInt8]) -> CGImage? {
            guard let provider = CGDataProvider(data: Data(pixels) as CFData),
                let space = CGColorSpace(name: CGColorSpace.sRGB)
            else { return nil }
            return CGImage(
                width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
        guard let surface = image(rgba), let glint = image(reflection) else { return nil }
        return Self(outline: outline, surface: surface, reflection: glint)
    }
}
