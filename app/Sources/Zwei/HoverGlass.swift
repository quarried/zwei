import AppKit

final class HoverGlass: NSGlassEffectView {
    private var normalTint: NSColor?
    private var inside = false
    private var tracking: NSTrackingArea?

    override var tintColor: NSColor? {
        get { normalTint }
        set {
            guard normalTint != newValue else { return }
            normalTint = newValue
            refreshTint()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if tracking == nil {
            let area = NSTrackingArea(
                rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways], owner: self)
            addTrackingArea(area)
            tracking = area
        }
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        inside = true
        refreshTint()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        inside = false
        refreshTint()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, inside {
            inside = false
            refreshTint()
        }
    }

    private func refreshTint() {
        if inside && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            let highlight = NSColor.labelColor.withAlphaComponent(0.07)
            super.tintColor = normalTint?.blended(withFraction: 0.12, of: highlight) ?? highlight
        } else {
            super.tintColor = normalTint
        }
    }
}
