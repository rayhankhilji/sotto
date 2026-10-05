import SwiftUI

// MARK: - Buttons

struct SottoButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, ghost, iris, onDark, danger }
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

        private var height: CGFloat { size == .large ? 44 : (size == .small ? 28 : 34) }
        private var hPad: CGFloat { size == .large ? 24 : (size == .small ? 11 : 16) }

        var body: some View {
            configuration.label
                .font(.system(size: size == .large ? 14.5 : (size == .small ? 12 : 13), weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, hPad)
                .frame(height: height)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .foregroundStyle(foreground)
                .background {
                    RoundedRectangle(cornerRadius: height * 0.32, style: .continuous).fill(background)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: height * 0.32, style: .continuous).strokeBorder(border, lineWidth: 1)
                }
                .overlay {
                    // Top sheen on filled buttons for a tactile, slightly raised feel.
                    if kind == .primary || kind == .iris {
                        RoundedRectangle(cornerRadius: height * 0.32, style: .continuous)
                            .strokeBorder(LinearGradient(colors: [.white.opacity(0.18), .clear], startPoint: .top, endPoint: .center), lineWidth: 1)
                    }
                }
                .shadow(color: .black.opacity(kind == .primary && isEnabled ? 0.14 : 0), radius: hovering ? 6 : 3, y: hovering ? 3 : 1.5)
                .opacity(isEnabled ? 1 : 0.4)
                .scaleEffect(configuration.isPressed ? 0.975 : 1)
                .animation(Motion.pick(Motion.pop), value: configuration.isPressed)
                .animation(Motion.fade, value: hovering)
                .onHover { hovering = $0 && isEnabled }
                .contentShape(Rectangle())
        }

        private var foreground: Color {
            switch kind {
            case .primary: Theme.onPrimary
            case .iris: Brand.forestDeep
            case .onDark: Brand.paper
            case .danger: Brand.ember
            case .secondary, .ghost: Theme.ink
            }
        }
        private var background: Color {
            switch kind {
            case .primary: hovering ? Theme.primary.opacity(0.88) : Theme.primary
            case .iris: hovering ? Brand.iris.opacity(0.88) : Brand.iris
            case .secondary: hovering ? Theme.surfaceHover : Theme.surfaceMuted
            case .ghost: hovering ? Theme.surfaceMuted : .clear
            case .onDark: Color.white.opacity(hovering ? 0.16 : 0.1)
            case .danger: hovering ? Theme.emberWash : .clear
            }
        }
        private var border: Color {
            switch kind {
            case .onDark: Color.white.opacity(0.14)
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

/// Square icon button with a hover wash.
struct IconButton: View {
    let symbol: String
    var help: String = ""
    var size: CGFloat = 28
    var tint: Color = Theme.ink2
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.46, weight: .medium))
                .frame(width: size, height: size)
                .foregroundStyle(hovering ? Theme.ink : tint)
                .background(hovering ? Theme.surfaceMuted : .clear, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .animation(Motion.fade, value: hovering)
    }
}

// MARK: - Keys

/// A single keycap. `dark` for use on the overlay / forest surfaces.
struct Keycap: View {
    let text: String
    var dark = false
    var large = false

    var body: some View {
        Text(text)
            .font(large ? .system(size: 13, weight: .medium, design: .rounded) : Typo.key)
            .padding(.horizontal, large ? 9 : 6)
            .frame(minWidth: large ? 28 : 22, minHeight: large ? 26 : 21)
            .foregroundStyle(dark ? Brand.paper : Theme.ink)
            .background {
                RoundedRectangle(cornerRadius: large ? 7 : 6, style: .continuous)
                    .fill(dark ? Color.white.opacity(0.1) : Theme.surface)
            }
            .overlay {
                RoundedRectangle(cornerRadius: large ? 7 : 6, style: .continuous)
                    .strokeBorder(dark ? Color.white.opacity(0.14) : Theme.lineStrong, lineWidth: 1)
            }
            .shadow(color: .black.opacity(dark ? 0 : 0.06), radius: 0, y: 1)
    }
}

/// A combo rendered as keycaps.
struct KeyComboView: View {
    let combo: KeyCombo
    var dark = false
    var compact = false
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array((compact ? combo.glyphs : combo.labels).enumerated()), id: \.offset) { _, label in
                Keycap(text: label, dark: dark)
            }
        }
    }
}

struct KeysView: View {
    let keys: [String]
    var dark = false
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, k in Keycap(text: k, dark: dark) }
        }
    }
}

// MARK: - Surfaces

struct Card<Content: View>: View {
    var padding: CGFloat = 18
    var fill: Color = Theme.surface
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous).strokeBorder(Theme.line))
    }
}

struct SectionLabel: View {
    let text: String
    var trailing: String?
    var body: some View {
        HStack {
            Text(text.uppercased()).font(Typo.label).tracking(0.8).foregroundStyle(Theme.ink3)
            Spacer()
            if let trailing { Text(trailing).font(Typo.micro).foregroundStyle(Theme.ink3) }
        }
    }
}

struct Badge: View {
    let text: String
    var fill: Color = Theme.irisWash
    var ink: Color = Theme.irisInk
    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 7).padding(.vertical, 2.5)
            .foregroundStyle(ink)
            .background(fill, in: Capsule())
    }
}

/// Grouped settings-style rows in one card, separated by hairlines.
struct RowGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, 16)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous).strokeBorder(Theme.line))
    }
}

struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var control: Control
    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Typo.bodyMedium).foregroundStyle(Theme.ink)
                if let detail {
                    Text(detail).font(Typo.caption).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control
        }
        .padding(.vertical, 13)
    }
}

struct RowDivider: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1) }
}

// MARK: - Switch

/// Brand switch: iris track, springy knob.
struct SottoSwitch: View {
    @Binding var isOn: Bool
    @State private var pressed = false

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule().fill(isOn ? Theme.irisInk : Theme.lineStrong)
            Circle()
                .fill(.white)
                .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
                .frame(width: pressed ? 20 : 16, height: 16)
                .clipShape(Capsule())
                .padding(2)
        }
        .frame(width: 34, height: 20)
        .contentShape(Capsule())
        .onTapGesture { withAnimation(Motion.pick(Motion.pop)) { isOn.toggle() } }
        .onLongPressGesture(minimumDuration: 10, pressing: { p in withAnimation(Motion.pick(Motion.pop)) { pressed = p } }, perform: {})
        .animation(Motion.pick(Motion.pop), value: isOn)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

// MARK: - Tabs

struct SegmentedTabs<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var selection: T
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                let selected = selection == item.0
                Button { withAnimation(Motion.pick(Motion.morph)) { selection = item.0 } } label: {
                    Text(item.1)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Theme.ink : Theme.ink2)
                        .padding(.horizontal, 13).frame(height: 28)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surface)
                                    .elevation(1)
                                    .matchedGeometryEffect(id: "tab", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Fields

struct FieldStyle: ViewModifier {
    var focused: Bool
    var height: CGFloat = 36
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(Typo.body)
            .padding(.horizontal, 12)
            .frame(minHeight: height)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(focused ? Theme.irisInk.opacity(0.7) : Theme.lineStrong, lineWidth: focused ? 1.5 : 1))
            .shadow(color: focused ? Brand.iris.opacity(0.35) : .clear, radius: 6)
            .animation(Motion.fade, value: focused)
    }
}

extension View {
    func sottoField(focused: Bool, height: CGFloat = 36) -> some View { modifier(FieldStyle(focused: focused, height: height)) }
}

struct SearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.ink3)
            TextField("Search", text: $text).textFieldStyle(.plain).font(Typo.body).focused($focused)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.ink3) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10).frame(width: focused || !text.isEmpty ? 220 : 170, height: 30)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(focused ? Theme.irisInk.opacity(0.6) : Theme.line))
        .animation(Motion.pick(Motion.morph), value: focused)
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(Theme.irisWash).frame(width: 64, height: 64)
                Image(systemName: symbol).font(.system(size: 24, weight: .medium)).foregroundStyle(Theme.irisInk)
            }
            Text(title).font(Typo.serif(26)).foregroundStyle(Theme.ink)
            Text(message).font(Typo.body).foregroundStyle(Theme.ink2).multilineTextAlignment(.center)
        }
        .frame(maxWidth: 340)
        .padding(.vertical, 36)
        .frame(maxWidth: .infinity)
    }
}
