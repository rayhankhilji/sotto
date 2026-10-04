import SwiftUI

/// Pill-shaped button used across onboarding and the main window.
struct SottoButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, accent, ghost, lavender }
    var kind: Kind = .primary
    var size: ControlSize = .regular
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration, kind: kind, size: size, fullWidth: fullWidth)
    }

    private struct StyledBody: View {
        let configuration: Configuration
        let kind: Kind
        let size: ControlSize
        let fullWidth: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(size == .large ? .system(size: 15, weight: .semibold) : .system(size: 13, weight: .semibold))
                .padding(.horizontal, size == .large ? 26 : (size == .small ? 12 : 18))
                .frame(height: size == .large ? 46 : (size == .small ? 28 : 36))
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .foregroundStyle(foreground)
                .background(background, in: Capsule())
                .overlay(Capsule().strokeBorder(border, lineWidth: 1))
                .opacity(isEnabled ? 1 : 0.45)
                .scaleEffect(configuration.isPressed ? 0.97 : (hovering ? 1.01 : 1))
                .brightness(hovering && isEnabled ? (kind == .primary ? 0.06 : -0.02) : 0)
                .animation(Motion.pick(Motion.snappy), value: configuration.isPressed)
                .animation(Motion.fade, value: hovering)
                .onHover { hovering = $0 }
                .contentShape(Capsule())
        }

        private var foreground: Color {
            switch kind {
            case .primary: Theme.primaryInk
            case .accent: .white
            case .lavender: Brand.forest
            case .secondary, .ghost: Theme.ink
            }
        }
        private var background: Color {
            switch kind {
            case .primary: Theme.primaryFill
            case .accent: Brand.orange
            case .lavender: Brand.lavender
            case .secondary: Theme.surface
            case .ghost: hovering ? Theme.surfaceSunk : .clear
            }
        }
        private var border: Color {
            switch kind {
            case .secondary: Theme.hairline
            case .lavender: Brand.forest.opacity(0.85)
            default: .clear
            }
        }
    }
}

extension ButtonStyle where Self == SottoButtonStyle {
    static func sotto(_ kind: SottoButtonStyle.Kind = .primary, size: ControlSize = .regular, fullWidth: Bool = false) -> SottoButtonStyle {
        SottoButtonStyle(kind: kind, size: size, fullWidth: fullWidth)
    }
}

/// Small square icon button with hover wash (copy, delete, close…).
struct IconButton: View {
    let symbol: String
    var help: String = ""
    var size: CGFloat = 26
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.48, weight: .medium))
                .frame(width: size, height: size)
                .foregroundStyle(hovering ? Theme.ink : Theme.inkMuted)
                .background(hovering ? Theme.surfaceSunk : .clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .animation(Motion.fade, value: hovering)
    }
}

/// Floating round "+" button, like Wispr's add buttons.
struct FloatingAddButton: View {
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.primaryInk)
                .frame(width: 44, height: 44)
                .background(Theme.primaryFill, in: Circle())
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                .scaleEffect(hovering ? 1.06 : 1)
                .rotationEffect(.degrees(hovering ? 90 : 0))
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(Motion.pick(Motion.bouncy)) { hovering = h } }
    }
}
