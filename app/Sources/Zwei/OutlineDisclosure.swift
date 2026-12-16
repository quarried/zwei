import SwiftUI

struct OutlineDisclosure: View {
    let icon: String
    let title: String
    let expanded: Bool
    let toggle: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var hovered = false

    var body: some View {
        Button(action: toggle) {
            ArtworkIcon(spec: expanded ? "minus" : (hovered ? "plus" : icon), size: 20, fallback: "shippingbox")
                .frame(width: 23, height: 23)
                .contentShape(.rect)
                .background {
                    if hovered && reduceTransparency {
                        RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08))
                    }
                }
                .glassEffect(
                    hovered && !reduceTransparency ? .regular.interactive(!reduceMotion) : .identity,
                    in: .rect(cornerRadius: 6))
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        .accessibilityLabel(expanded ? "Collapse \(title)" : "Expand \(title)")
        .help(expanded ? "Collapse \(title)" : "Expand \(title)")
    }
}
