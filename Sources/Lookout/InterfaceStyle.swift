import SwiftUI

/// Shared surfaces keep preferences and activity details visually aligned.
struct LookoutCardSurface: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        RoundedRectangle(cornerRadius: 18)
            .fill(reduceTransparency ? Color(nsColor: .controlBackgroundColor) : colorScheme == .dark ? .white.opacity(0.035) : .white.opacity(0.5))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(contrast == .increased ? 0.3 : 0.055), lineWidth: 1) }
            .allowsHitTesting(false)
    }
}

struct LookoutCapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(isEnabled ? .primary : .secondary)
            .padding(.horizontal, 11).frame(minHeight: 28)
            .background(.quaternary.opacity(configuration.isPressed ? 0.8 : 0.5), in: Capsule())
            .opacity(isEnabled ? 1 : 0.45).contentShape(Capsule())
    }
}

struct LookoutNavigationSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content.background(.quaternary.opacity(0.5), in: Capsule())
        }
    }
}
