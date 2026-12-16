import AppKit

private final class EmptyAction: NSButton {
    override var acceptsFirstResponder: Bool { isEnabled && !isHiddenOrHasHiddenAncestor }
}

final class EmptyState: NSView {
    private let icon = NSImageView()
    private var iconSpec = ""
    private let title = NSTextField(labelWithString: "")
    private let sub = NSTextField(wrappingLabelWithString: "")
    private let button = EmptyAction(title: "", target: nil, action: nil)
    private let stack = NSStackView()
    var onAction: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.symbolConfiguration = .init(pointSize: 34, weight: .light)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        title.font = Theme.current.font(17, .semibold)
        title.alignment = .center
        title.lineBreakMode = .byTruncatingTail
        sub.font = Theme.current.font(13)
        sub.alignment = .center
        sub.maximumNumberOfLines = 3
        sub.preferredMaxLayoutWidth = 340
        button.bezelStyle = .glass
        button.cell?.lineBreakMode = .byTruncatingTail
        button.target = self
        button.action = #selector(tap)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 4
        for v in [icon, title, sub, button] as [NSView] { stack.addArrangedSubview(v) }
        stack.setCustomSpacing(12, after: icon)
        stack.setCustomSpacing(16, after: sub)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let cap = stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -48)
        cap.priority = .init(999)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 40),
            icon.heightAnchor.constraint(equalToConstant: 40),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            cap,
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { fatalError() }

    var preferredHeight: CGFloat { ceil(stack.fittingSize.height) + 20 }

    @discardableResult
    func focusButton() -> Bool {
        guard !isHiddenOrHasHiddenAncestor, !button.isHidden, button.isEnabled else { return false }
        return window?.makeFirstResponder(button) == true
    }

    func set(icon symbol: String, title t: String, subtitle: String = "", action: String = "", compact: Bool = false) {
        let theme = Theme.of(window)
        icon.isHidden = compact || !theme.icons
        let spec = icon.isHidden ? "" : symbol.isEmpty ? "symbol:tray" : symbol
        if spec != iconSpec {
            iconSpec = spec
            if spec.isEmpty {
                icon.image = nil
            } else if !Icons.resolve(
                spec, size: 40, fallback: "tray",
                set: { [weak self] image in
                    guard let self, self.iconSpec == spec else { return }
                    self.icon.image = image
                })
            {
                iconSpec = ""
            }
        }
        title.stringValue = t
        sub.stringValue = subtitle
        sub.preferredMaxLayoutWidth = min(340, max(160, theme.width - 48))
        sub.isHidden = subtitle.isEmpty
        button.title = action
        button.isHidden = action.isEmpty
        button.isEnabled = !action.isEmpty
        button.toolTip = action.isEmpty ? nil : "\(action) (\(Keys.display(theme.shown("enter"))))"
        setAccessibilityLabel(subtitle.isEmpty ? t : t + ". " + subtitle)
    }

    func tint(text: NSColor, dim: NSColor) {
        let t = Theme.of(window)
        title.font = t.font(max(15, t.fontSize + 2), .semibold)
        sub.font = t.font(max(11, t.subtitleSize))
        button.bezelStyle = t.material == "solid" ? .push : .glass
        title.textColor = text
        sub.textColor = dim
        icon.contentTintColor = dim
    }

    @objc private func tap() {
        guard !button.isHiddenOrHasHiddenAncestor, button.isEnabled else { return }
        onAction?()
    }
}
