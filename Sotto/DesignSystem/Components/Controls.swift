import SwiftUI

// MARK: - Buttons

/// Capsule buttons.
/// - primary: violet, the one action that matters on a screen.
/// - dark: ink, for neutral emphasis.
/// - secondary: white with a hairline and a soft lift (Willow-style "Upgrade").
/// - soft: violet wash, for friendly secondary actions ("Learn more").
/// - ghost: text only, hover wash.
/// - onDark: translucent white, on imagery or the pill.
/// - danger: red text, red wash on hover.
struct SottoButtonStyle: ButtonStyle {
    enum Kind { case primary, dark, secondary, soft, ghost, onDark, danger
        static var iris: Kind { .primary }
    }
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

        private var height: CGFloat { size == .large ? 42 : (size == .small ? 28 : 34) }
        private var hPad: CGFloat { size == .large ? 22 : (size == .small ? 12 : 16) }
        private var fontSize: CGFloat { size == .large ? 14.5 : (size == .small ? 12.5 : 13.5) }

        var body: some View {
            configuration.label
                .font(.system(size: fontSize, weight: .medium))
                .labelStyle(TightLabel())
                .lineLimit(1)
                .padding(.horizontal, hPad)
                .frame(height: height)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .foregroundStyle(foreground)
                .background { Capsule().fill(background) }
                .overlay { Capsule().strokeBorder(border, lineWidth: 1) }
                .overlay {
                    if kind == .primary || kind == .dark {
                        Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center), lineWidth: 1)
                    }
                }
                .shadow(color: shadow, radius: hovering ? 7 : 3, y: hovering ? 3 : 1.5)
                .opacity(isEnabled ? 1 : 0.42)
                .scaleEffect(configuration.isPressed ? 0.965 : 1)
                .animation(Motion.pick(Motion.pop), value: configuration.isPressed)
                .animation(Motion.fade, value: hovering)
                .onHover { hovering = $0 && isEnabled }
                .contentShape(Capsule())
        }

        private var foreground: Color {
            switch kind {
            case .primary, .dark: .white
            case .soft: Theme.accentInk
            case .onDark: Brand.onPill
            case .danger: Theme.danger
            case .secondary, .ghost: Theme.ink
            }
        }
        private var background: Color {
            switch kind {
            case .primary: hovering ? Brand.violetDeep : Brand.violet
            case .dark: hovering ? Color(hex: 0x34343A) : Theme.ink
            case .secondary: hovering ? Color(hex: 0xFAFAF9) : Theme.surface
            case .soft: hovering ? Brand.violetSoft.opacity(0.7) : Brand.violetWash
            case .ghost: hovering ? Theme.surfaceMuted : .clear
            case .onDark: Color.white.opacity(hovering ? 0.22 : 0.14)
            case .danger: hovering ? Theme.dangerWash : .clear
            }
        }
        private var border: Color {
            switch kind {
            case .secondary: Theme.lineStrong.opacity(0.8)
            case .onDark: Color.white.opacity(0.16)
            default: .clear
            }
        }
        private var shadow: Color {
            guard isEnabled else { return .clear }
            switch kind {
            case .primary: return Brand.violet.opacity(hovering ? 0.32 : 0.2)
            case .dark: return .black.opacity(0.16)
            case .secondary: return .black.opacity(0.05)
            default: return .clear
            }
        }
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 11.5, weight: .semibold))
            configuration.title
        }
    }
}

extension ButtonStyle where Self == SottoButtonStyle {
    static func sotto(_ kind: SottoButtonStyle.Kind = .primary, size: ControlSize = .regular, fullWidth: Bool = false) -> SottoButtonStyle {
        SottoButtonStyle(kind: kind, size: size, fullWidth: fullWidth)
    }
}

/// Round icon button. `filled` sits on a quiet grey disc (Willow's refresh / ··· buttons).
struct IconButton: View {
    let symbol: String
    var help: String = ""
    var size: CGFloat = 28
    var tint: Color = Theme.ink2
    var filled = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.44, weight: .medium))
                .frame(width: size, height: size)
                .foregroundStyle(hovering ? Theme.ink : tint)
                .background(Circle().fill(filled ? (hovering ? Theme.surfaceHover : Theme.surfaceMuted) : (hovering ? Theme.surfaceMuted : .clear)))
                .contentShape(Circle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressScale())
        .onHover { hovering = $0 }
        .help(help)
        .animation(Motion.fade, value: hovering)
    }
}

struct PressScale: ButtonStyle {
    var scale: CGFloat = 0.92
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(Motion.pick(Motion.pop), value: configuration.isPressed)
    }
}

// MARK: - Keys

/// A keycap. Light: white cap with a crisp bottom edge. Dark: for the pill and imagery.
struct Keycap: View {
    let text: String
    var dark = false
    var large = false
    var accent = false

    var body: some View {
        Text(text)
            .font(large ? .system(size: 14, weight: .medium, design: .rounded) : Typo.key)
            .padding(.horizontal, large ? 10 : 6)
            .frame(minWidth: large ? 32 : 22, minHeight: large ? 30 : 21)
            .foregroundStyle(dark ? Brand.onPill : (accent ? Theme.accentInk : Theme.ink))
            .background {
                RoundedRectangle(cornerRadius: large ? 8 : 6, style: .continuous)
                    .fill(dark ? Color.white.opacity(0.12) : (accent ? Brand.violetWash : Theme.surface))
            }
            .overlay {
                RoundedRectangle(cornerRadius: large ? 8 : 6, style: .continuous)
                    .strokeBorder(dark ? Color.white.opacity(0.14) : (accent ? Brand.violetSoft : Theme.lineStrong), lineWidth: 1)
            }
            .background {
                // The cap's bottom edge.
                if !dark {
                    RoundedRectangle(cornerRadius: large ? 8 : 6, style: .continuous)
                        .fill(accent ? Brand.violetSoft : Theme.lineStrong)
                        .offset(y: 1.5)
                }
            }
    }
}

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
    var large = false
    var accent = false
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, k in Keycap(text: k, dark: dark, large: large, accent: accent) }
        }
    }
}

// MARK: - Surfaces

struct Card<Content: View>: View {
    var padding: CGFloat = 20
    var fill: Color = Theme.surface
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous).strokeBorder(Theme.line))
            .elevation(fill == Theme.surface ? 1 : 0)
    }
}

/// Quiet group heading ("Today", "Tone").
struct SectionLabel: View {
    let text: String
    var trailing: String?
    var body: some View {
        HStack {
            Text(text).font(Typo.label).foregroundStyle(Theme.ink3)
            Spacer()
            if let trailing { Text(trailing).font(Typo.caption).foregroundStyle(Theme.ink3) }
        }
    }
}

struct Badge: View {
    let text: String
    var fill: Color = Brand.violetWash
    var ink: Color = Theme.accentInk
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(ink)
            .background(fill, in: Capsule())
    }
}

/// Grouped settings-style rows in one card, separated by hairlines.
struct RowGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, 18)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous).strokeBorder(Theme.line))
            .elevation(1)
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
        .padding(.vertical, 14)
    }
}

struct RowDivider: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1) }
}

// MARK: - Selection

/// Round check used by option cards: the disc fills and the tick draws itself in.
struct CheckCircle: View {
    let selected: Bool
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            Circle().strokeBorder(Theme.lineStrong, lineWidth: 1.5).opacity(selected ? 0 : 1)
            Circle().fill(Brand.violet).scaleEffect(selected ? 1 : 0.3).opacity(selected ? 1 : 0)
            TickShape()
                .trim(from: 0, to: selected ? 1 : 0)
                .stroke(.white, style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round, lineJoin: .round))
                .frame(width: size * 0.46, height: size * 0.36)
                .offset(y: size * 0.01)
                .animation(Motion.pick(.easeOut(duration: 0.22)).delay(selected ? 0.06 : 0), value: selected)
        }
        .frame(width: size, height: size)
        .animation(Motion.pick(Motion.pop), value: selected)
    }
}

struct TickShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.midY + r.height * 0.05))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.36, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        return p
    }
}

/// A selectable card: hairline at rest, violet ring and a faint wash when chosen, lifts on hover.
struct OptionCardStyle: ViewModifier {
    let selected: Bool
    var radius: CGFloat = 16
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(selected ? Color(hex: 0xFBFAFF) : Theme.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(selected ? Brand.violet.opacity(0.55) : (hovering ? Theme.lineStrong : Theme.line), lineWidth: selected ? 1.5 : 1))
            .shadow(color: selected ? Brand.violet.opacity(0.1) : .black.opacity(hovering ? 0.06 : 0.025),
                    radius: selected || hovering ? 10 : 2, y: selected || hovering ? 4 : 1)
            .onHover { hovering = $0 }
            .animation(Motion.pick(Motion.pop), value: hovering)
            .animation(Motion.pick(Motion.pop), value: selected)
    }
}

extension View {
    func optionCard(selected: Bool, radius: CGFloat = 16) -> some View { modifier(OptionCardStyle(selected: selected, radius: radius)) }
}

// MARK: - Switch

struct SottoSwitch: View {
    @Binding var isOn: Bool
    @State private var pressed = false

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule().fill(isOn ? Brand.violet : Theme.lineStrong)
            Capsule()
                .fill(.white)
                .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
                .frame(width: pressed ? 22 : 18, height: 18)
                .padding(2)
        }
        .frame(width: 38, height: 22)
        .contentShape(Capsule())
        .onTapGesture { withAnimation(Motion.pick(Motion.pop)) { isOn.toggle() } }
        .onLongPressGesture(minimumDuration: 10, pressing: { p in withAnimation(Motion.pick(Motion.pop)) { pressed = p } }, perform: {})
        .animation(Motion.pick(Motion.pop), value: isOn)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

// MARK: - Tabs

/// Capsule segmented control with optional icons; the white thumb slides between items.
struct SegmentedTabs<T: Hashable>: View {
    let items: [(T, String)]
    var icons: [String] = []
    @Binding var selection: T
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                let selected = selection == item.0
                Button { withAnimation(Motion.pick(Motion.morph)) { selection = item.0 } } label: {
                    HStack(spacing: 7) {
                        if i < icons.count {
                            Image(systemName: icons[i]).font(.system(size: 12.5, weight: .medium))
                        }
                        Text(item.1).font(.system(size: 13.5, weight: .medium))
                    }
                    .foregroundStyle(selected ? Theme.ink : Theme.ink3)
                    .padding(.horizontal, 14).frame(height: 32)
                    .background {
                        if selected {
                            Capsule().fill(Theme.surface)
                                .shadow(color: .black.opacity(0.07), radius: 3, y: 1)
                                .matchedGeometryEffect(id: "tab", in: ns)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Theme.surfaceMuted, in: Capsule())
    }
}

// MARK: - Fields

struct FieldStyle: ViewModifier {
    var focused: Bool
    var height: CGFloat = 38
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(Typo.body)
            .padding(.horizontal, 14)
            .frame(minHeight: height)
            .background(focused ? Theme.surface : Theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(focused ? Brand.violet.opacity(0.6) : .clear, lineWidth: 1.5))
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Brand.violet.opacity(focused ? 0.1 : 0)).padding(-3))
            .animation(Motion.fade, value: focused)
    }
}

extension View {
    func sottoField(focused: Bool, height: CGFloat = 38) -> some View { modifier(FieldStyle(focused: focused, height: height)) }
}

/// Grey search pill ("Search 317 transcripts").
struct SearchField: View {
    @Binding var text: String
    var placeholder = "Search"
    var width: CGFloat? = 260
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink2)
            TextField(placeholder, text: $text).textFieldStyle(.plain).font(Typo.body).focused($focused)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.ink3) }
                    .buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 14)
        .frame(width: width, height: 36)
        .background(focused ? Theme.surface : Theme.surfaceMuted, in: Capsule())
        .overlay(Capsule().strokeBorder(focused ? Brand.violet.opacity(0.5) : .clear, lineWidth: 1.5))
        .animation(Motion.fade, value: focused)
        .animation(Motion.pick(Motion.pop), value: text.isEmpty)
    }
}

/// Empty state: an illustration above a title, message and optional action.
struct EmptyStateView<Art: View>: View {
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?
    @ViewBuilder var art: Art

    var body: some View {
        VStack(spacing: 0) {
            art.padding(.bottom, 22)
            Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
            Text(message).font(Typo.body).foregroundStyle(Theme.ink2).multilineTextAlignment(.center)
                .padding(.top, 6)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.sotto(.soft)).padding(.top, 16)
            }
        }
        .frame(maxWidth: 380)
        .padding(.vertical, 36)
        .frame(maxWidth: .infinity)
    }
}

extension EmptyStateView where Art == AnyView {
    init(symbol: String, title: String, message: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.init(title: title, message: message, actionTitle: actionTitle, action: action) {
            AnyView(
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Theme.accentInk)
                    .frame(width: 56, height: 56)
                    .background(Brand.violetWash, in: Circle())
            )
        }
    }
}
