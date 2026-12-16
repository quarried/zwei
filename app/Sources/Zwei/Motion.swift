import AppKit
import QuartzCore

struct Feel {
    var show: Double
    var bounce: Double
    var from: CGFloat
    var fade: Double
    var out: Double
    var frame: Double
    var glide: Double
    var nav: CGFloat
    var xfade: Double
}

enum Motion {
    static var on: Bool { Theme.current.animate }
    static var moves: Bool { on && !Theme.current.reduceMotion }

    static var feel: Feel {
        let t = Theme.current
        var f: Feel
        switch t.motionStyle {
        case "snappy":
            f = Feel(
                show: 0.2, bounce: 0, from: 0.98, fade: 0.09, out: 0.08, frame: 0.2, glide: 0.12, nav: 8, xfade: 0.1)
        case "subtle":
            f = Feel(
                show: 0.22, bounce: 0, from: 1, fade: 0.16, out: 0.12, frame: 0.26, glide: 0.16, nav: 0, xfade: 0.16)
        default:
            f = Feel(
                show: 0.3, bounce: 0.12, from: 0.96, fade: 0.13, out: 0.1, frame: 0.28, glide: 0.18, nav: 12,
                xfade: 0.14)
        }
        let k = Double(t.motion)
        f.show *= k
        f.fade *= k
        f.out *= k
        f.frame *= k
        f.glide *= k
        f.xfade *= k
        return f
    }

    static let easeOut = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)

    static func spring(_ key: String, _ from: Any?, _ to: Any?, _ dur: Double, bounce: Double = 0) -> CASpringAnimation
    {
        let a = CASpringAnimation(perceptualDuration: dur, bounce: bounce)
        a.keyPath = key
        a.fromValue = from
        a.toValue = to
        a.duration = a.settlingDuration
        return a
    }

    static func scale(_ s: CGFloat, about p: CGPoint, in layer: CALayer) -> CATransform3D {
        let d = CGPoint(
            x: p.x - layer.anchorPoint.x * layer.bounds.width, y: p.y - layer.anchorPoint.y * layer.bounds.height)
        return CATransform3DTranslate(
            CATransform3DScale(CATransform3DMakeTranslation(d.x, d.y, 0), s, s, 1), -d.x, -d.y, 0)
    }

    static func present(_ w: NSWindow, _ layer: CALayer?, anchor: CGPoint) {
        Fader.cancel(w)
        layer?.removeAnimation(forKey: "dismiss")
        layer?.removeAnimation(forKey: "present")
        guard on else {
            w.alphaValue = 1
            return
        }
        let f = feel
        w.alphaValue = 0
        Fader.run(w, to: 1, f.fade, out: true)
        guard moves, let layer, f.from < 1 else { return }
        let a = spring(
            "transform", NSValue(caTransform3D: scale(f.from, about: anchor, in: layer)),
            NSValue(caTransform3D: CATransform3DIdentity), f.show, bounce: f.bounce)
        layer.add(a, forKey: "present")
    }

    static func dismiss(_ w: NSWindow, _ layer: CALayer?, anchor: CGPoint, done: @escaping () -> Void) {
        Fader.cancel(w)
        guard on else {
            done()
            return
        }
        let f = feel
        if moves, let layer, f.from < 1 {
            let a = CABasicAnimation(keyPath: "transform")
            a.fromValue = NSValue(caTransform3D: layer.presentation()?.transform ?? CATransform3DIdentity)
            a.toValue = NSValue(caTransform3D: scale(1 - (1 - f.from) / 2, about: anchor, in: layer))
            a.duration = f.out
            a.timingFunction = CAMediaTimingFunction(name: .easeIn)
            a.fillMode = .forwards
            a.isRemovedOnCompletion = false
            layer.removeAnimation(forKey: "present")
            layer.add(a, forKey: "dismiss")
        }
        Fader.run(w, to: 0, f.out, out: false) {
            done()
            layer?.removeAnimation(forKey: "dismiss")
        }
    }

    static func fade(_ layer: CALayer?, _ dur: Double? = nil, from: Float = 0.35) {
        guard let layer else { return }
        guard on else {
            layer.removeAnimation(forKey: "fade")
            return
        }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = layer.animation(forKey: "fade") == nil ? from : layer.presentation()?.opacity ?? from
        a.toValue = layer.opacity
        a.duration = dur ?? feel.xfade
        a.timingFunction = easeOut
        layer.add(a, forKey: "fade")
    }

    static func crossfade(_ layer: CALayer?, _ dur: Double? = nil) {
        guard let layer else { return }
        guard on else {
            layer.removeAnimation(forKey: "fade")
            return
        }
        let t = CATransition()
        t.type = .fade
        t.duration = dur ?? feel.xfade
        t.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(t, forKey: "fade")
    }

    static func slide(_ layer: CALayer?, _ dir: CGFloat) {
        guard let layer else { return }
        guard on else {
            for key in ["enter", "slide", "fade"] { layer.removeAnimation(forKey: key) }
            return
        }
        let f = feel
        let o = CABasicAnimation(keyPath: "opacity")
        o.fromValue = layer.animation(forKey: "enter") == nil ? 0 : layer.presentation()?.opacity ?? 0
        o.toValue = 1
        o.duration = f.xfade
        o.timingFunction = easeOut
        layer.removeAnimation(forKey: "fade")
        layer.add(o, forKey: "enter")
        guard moves, f.nav > 0 else {
            layer.removeAnimation(forKey: "slide")
            return
        }
        let animation = CABasicAnimation(keyPath: "transform.translation.x")
        animation.fromValue =
            layer.animation(forKey: "slide") == nil ? f.nav * dir : layer.presentation()?.transform.m41 ?? 0
        animation.toValue = 0
        animation.duration = f.xfade
        animation.timingFunction = easeOut
        layer.add(animation, forKey: "slide")
    }
}

final class Fader: NSObject {
    private static var live: [ObjectIdentifier: Fader] = [:]
    private weak var window: NSWindow?
    private var id: ObjectIdentifier?
    private var from: CGFloat = 0, to: CGFloat = 1, dur = 0.1, start: CFTimeInterval = 0, out = true
    private var link: CADisplayLink?
    private var done: (() -> Void)?

    static func run(_ w: NSWindow, to: CGFloat, _ dur: Double, out: Bool, done: (() -> Void)? = nil) {
        let id = ObjectIdentifier(w)
        live[id]?.stop()
        guard dur.isFinite, dur > 0, w.alphaValue != to, let v = w.contentView else {
            w.alphaValue = to
            done?()
            return
        }
        let f = Fader()
        f.window = w
        f.id = id
        f.from = w.alphaValue
        f.to = to
        f.dur = dur
        f.out = out
        f.done = done
        f.start = CACurrentMediaTime()
        let l = v.displayLink(target: f, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        f.link = l
        live[id] = f
        DispatchQueue.main.asyncAfter(deadline: .now() + dur + 0.12) { [weak f] in
            guard let f, let link = f.link else { return }
            f.tick(link)
        }
    }

    static func cancel(_ w: NSWindow) { live[ObjectIdentifier(w)]?.stop() }

    private func stop() {
        link?.invalidate()
        link = nil
        if let id, Fader.live[id] === self { Fader.live[id] = nil }
        done = nil
    }

    @objc private func tick(_ l: CADisplayLink) {
        guard link === l else { return }
        guard let w = window else {
            stop()
            return
        }
        let p = min(1, (CACurrentMediaTime() - start) / dur)
        let e = out ? 1 - pow(1 - p, 3) : p * p
        w.alphaValue = from + (to - from) * CGFloat(e)
        guard p >= 1 else { return }
        let completion = done
        stop()
        completion?()
    }
}

final class FrameTransition: NSObject {
    private weak var window: NSWindow?
    private var link: CADisplayLink?
    private var source = NSRect.zero
    private var start: CFTimeInterval = 0
    private var duration: CFTimeInterval = 0
    private(set) var target = NSRect.zero
    var onStep: (() -> Void)?
    var onDone: (() -> Void)?
    var running: Bool { link != nil }

    init(_ w: NSWindow) { window = w }

    func animate(to frame: NSRect, duration: Double, in view: NSView) {
        guard let w = window else {
            stop()
            return
        }
        let immediate = !duration.isFinite || duration <= 0 || w.frame == frame
        guard immediate || !running || frame != target else { return }
        source = w.frame
        target = frame
        if immediate {
            finish(w)
            return
        }
        start = CACurrentMediaTime()
        self.duration = duration
        if link == nil {
            let l = view.displayLink(target: self, selector: #selector(tick))
            l.add(to: .main, forMode: .common)
            link = l
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.12) { [weak self, start] in
            guard let self, self.start == start, self.running else { return }
            if let window = self.window { self.finish(window) } else { self.stop() }
        }
    }

    func stop() {
        link?.invalidate()
        link = nil
        onDone = nil
    }

    private func finish(_ w: NSWindow) {
        let done = onDone
        stop()
        if target != w.frame {
            w.setFrame(target, display: false)
            onStep?()
        }
        w.invalidateShadow()
        done?()
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard self.link === link else { return }
        guard let w = window else {
            stop()
            return
        }
        let fraction = (CACurrentMediaTime() - start) / duration
        if fraction >= 1 {
            finish(w)
            return
        }
        let progress = CGFloat(1 - pow(1 - fraction, 3))
        let scale = max(1, w.backingScaleFactor)
        func pixel(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        func blend(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * progress }
        let width = pixel(blend(source.width, target.width))
        let height = pixel(blend(source.height, target.height))
        let top = pixel(blend(source.maxY, target.maxY))
        let left = pixel(blend(source.midX, target.midX) - width / 2)
        let frame = NSRect(x: left, y: top - height, width: width, height: height)
        if frame != w.frame {
            w.setFrame(frame, display: false)
            onStep?()
        }
    }
}

final class SelectionPill: NSView {
    var previewTheme: Theme? { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        alphaValue = 0
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance { paint() }
    }

    private func paint() {
        guard let l = layer else { return }
        let t = previewTheme ?? Theme.of(window)
        l.cornerCurve = .continuous
        l.cornerRadius = Theme.clampedRadius(t.selectionRadius, for: bounds.size)
        let look = t.selectionLook(dark: effectiveAppearance.isDark)
        l.backgroundColor = look.fill.cgColor
        l.borderColor = look.border?.cgColor
        l.borderWidth = look.width
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func move(to r: NSRect?, animated: Bool) {
        guard let r else {
            layer?.removeAnimation(forKey: "glide.p")
            layer?.removeAnimation(forKey: "glide.s")
            alphaValue = 0
            return
        }
        let l = layer
        let wasHidden = alphaValue == 0
        let from = l?.presentation() ?? l
        let oldPos = from?.position
        let oldBounds = from?.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let resized = frame.size != r.size
        frame = r
        if resized || wasHidden { updateLayer() }
        alphaValue = 1
        if animated, Motion.moves, !wasHidden, let l, let oldPos, let oldBounds,
            oldPos != l.position || oldBounds.size != l.bounds.size
        {
            let d = Motion.feel.glide
            l.add(Motion.spring("position", NSValue(point: oldPos), NSValue(point: l.position), d), forKey: "glide.p")
            if oldBounds.size != l.bounds.size {
                l.add(
                    Motion.spring("bounds.size", NSValue(size: oldBounds.size), NSValue(size: l.bounds.size), d),
                    forKey: "glide.s")
            }
        } else {
            l?.removeAnimation(forKey: "glide.p")
            l?.removeAnimation(forKey: "glide.s")
        }
        CATransaction.commit()
    }
}
