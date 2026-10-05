import SwiftUI

/// Everything the bar needs to draw itself. Driven by the live dictation controller, or by the
/// scripted demo in onboarding (so both show exactly the same component).
struct BarModel: Equatable {
    enum Phase: Equatable {
        case idle
        case listening(mode: DictationController.Mode, handsFree: Bool)
        case processing(mode: DictationController.Mode)
        case done(words: Int)
        case toast(DictationController.Toast)
    }

    var phase: Phase = .idle
    var level: CGFloat = 0
    var hovering = false
    var hoveredTool: Tool?
    var micNotice: String?
    var talkKeys: [String] = ["fn"]
    var commandKeys: [String] = ["fn", "⌃"]
    var noteKeys: [String] = ["⌃", "⌥", "N"]
    var showIdle = true

    enum Tool: String { case dictate, command, note }
}

struct BarActions {
    var dictate: () -> Void = {}
    var command: () -> Void = {}
    var note: () -> Void = {}
    var cancel: () -> Void = {}
    var finish: () -> Void = {}
    var undo: () -> Void = {}
    var upgrade: () -> Void = {}
    var hoverTool: (BarModel.Tool?) -> Void = { _ in }
}

/// The floating bar. One dark capsule that morphs between states; content swaps with a soft
/// blur-scale; a tooltip / mic notice floats above it.
struct SottoBarView: View {
    let model: BarModel
    var actions = BarActions()

    var body: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            floater
            bar
        }
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(Motion.pick(Motion.morph), value: model.phase)
        .animation(Motion.pick(Motion.morph), value: model.hovering)
        .animation(Motion.pick(Motion.pop), value: model.hoveredTool)
        .animation(Motion.pick(Motion.glide), value: model.micNotice)
    }

    // MARK: Floating label above the bar

    @ViewBuilder private var floater: some View {
        ZStack {
            if let notice = model.micNotice, case .listening = model.phase {
                FloatLabel { Text(notice) }
                    .transition(.opacity.combined(with: .offset(y: 6)).combined(with: .softBlur))
            } else if model.hovering, case .idle = model.phase {
                FloatLabel {
                    switch model.hoveredTool ?? .dictate {
                    case .dictate:
                        Text(model.hoveredTool == nil ? "Click or hold" : "Dictate")
                        KeysView(keys: model.talkKeys, dark: true)
                        if model.hoveredTool == nil { Text("to dictate") }
                    case .command:
                        Text("Command")
                        KeysView(keys: model.commandKeys, dark: true)
                    case .note:
                        Text("Quick note")
                        KeysView(keys: model.noteKeys, dark: true)
                    }
                }
                .id(model.hoveredTool?.rawValue ?? "default")
                .transition(.opacity.combined(with: .offset(y: 5)).combined(with: .softBlur))
            }
        }
        .frame(height: 30)
    }

    // MARK: The bar

    private var bar: some View {
        ZStack {
            content
                .id(phaseKey)
                .transition(.swap)
        }
            .padding(.horizontal, horizontalPadding)
            .frame(height: barHeight)
            .frame(minWidth: minWidth)
            .background { chrome }
            .overlay { if case .toast(let t) = model.phase, t.kind == .cancelled { Countdown(duration: t.duration).id(t.id).transition(.opacity) } }
            .clipShape(Capsule())
            .shadow(color: shadowColor, radius: isSliver ? 0 : 18, y: isSliver ? 0 : 8)
            .opacity(isSliver && !model.showIdle ? 0 : 1)
            .contentShape(Capsule())
    }

    private var isSliver: Bool { if case .idle = model.phase { !model.hovering } else { false } }

    private var barHeight: CGFloat {
        switch model.phase {
        case .idle: model.hovering ? 38 : 8
        case .toast: 40
        default: 34
        }
    }

    private var minWidth: CGFloat {
        switch model.phase {
        case .idle: model.hovering ? 0 : 40
        case .done: 34
        default: 0
        }
    }

    private var horizontalPadding: CGFloat {
        switch model.phase {
        case .idle: model.hovering ? 4 : 0
        case .listening(_, let hf): hf ? 5 : 16
        case .processing: 16
        case .done: 0
        case .toast: 6
        }
    }

    private var phaseKey: String {
        switch model.phase {
        case .idle: model.hovering ? "tools" : "idle"
        case .listening(let m, let hf): "listen-\(m)-\(hf)"
        case .processing: "processing"
        case .done: "done"
        case .toast(let t): "toast-\(t.id)"
        }
    }

    private var listeningTint: Color {
        if case .listening(let m, _) = model.phase, m == .command { return Brand.iris }
        return .white
    }

    private var shadowColor: Color {
        if case .listening(let m, _) = model.phase {
            return (m == .command ? Brand.iris : Color.black).opacity(m == .command ? 0.35 : 0.3)
        }
        return .black.opacity(0.28)
    }

    private var chrome: some View {
        ZStack {
            Capsule().fill(isSliver ? Brand.ink.opacity(0.72) : Brand.ink)
            Capsule().strokeBorder(Color.white.opacity(isSliver ? 0.28 : 0.13), lineWidth: 1)
            if case .listening(.command, _) = model.phase {
                Capsule().strokeBorder(Brand.iris.opacity(0.35 + Double(model.level) * 0.5), lineWidth: 1.2)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle:
            if model.hovering { toolbar } else { Color.clear.frame(width: 40, height: 8) }

        case .listening(let mode, let handsFree):
            HStack(spacing: 10) {
                if handsFree {
                    RoundGlyph(symbol: "xmark", style: .muted, help: "Cancel (esc)", action: actions.cancel)
                }
                if mode != .dictate {
                    Image(systemName: mode == .command ? "wand.and.sparkles" : "square.and.pencil")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(mode == .command ? Brand.iris : Brand.paper.opacity(0.8))
                }
                VoiceDots(level: model.level, mode: .live, count: handsFree ? 13 : 11,
                          color: listeningTint, dot: 3, spacing: 2.6, maxHeight: 20)
                if handsFree {
                    RoundGlyph(symbol: "checkmark", style: .solid, help: "Finish", action: actions.finish)
                }
            }

        case .processing:
            VoiceDots(level: 0, mode: .working, count: 7, color: .white.opacity(0.9), dot: 3, spacing: 3, maxHeight: 10)

        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Brand.iris)

        case .toast(let toast):
            HStack(spacing: 10) {
                if let symbol = toastSymbol(toast.kind) {
                    Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(toastTint(toast.kind))
                        .padding(.leading, 8)
                }
                Text(toast.text)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(Brand.paper.opacity(0.92))
                    .padding(.leading, toastSymbol(toast.kind) == nil ? 12 : 0)
                    .padding(.trailing, toast.kind == .cancelled || toast.kind == .upgrade ? 0 : 12)
                switch toast.kind {
                case .cancelled: PillButton(title: "Undo", action: actions.undo)
                case .upgrade: PillButton(title: "Upgrade", accent: true, action: actions.upgrade)
                default: EmptyView()
                }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            ToolButton(symbol: "mic.fill", wide: true, index: 0, hovered: model.hoveredTool == .dictate,
                       onHover: { actions.hoverTool($0 ? .dictate : nil) }, action: actions.dictate)
            ToolButton(symbol: "wand.and.sparkles", index: 1, hovered: model.hoveredTool == .command,
                       onHover: { actions.hoverTool($0 ? .command : nil) }, action: actions.command)
            ToolButton(symbol: "square.and.pencil", index: 2, hovered: model.hoveredTool == .note,
                       onHover: { actions.hoverTool($0 ? .note : nil) }, action: actions.note)
        }
    }

    private func toastSymbol(_ kind: DictationController.Toast.Kind) -> String? {
        switch kind {
        case .error: "exclamationmark.circle.fill"
        case .copied: "doc.on.doc.fill"
        case .upgrade: "sparkles"
        case .info: "info.circle.fill"
        case .cancelled: nil
        }
    }

    private func toastTint(_ kind: DictationController.Toast.Kind) -> Color {
        switch kind {
        case .error: Color(hex: 0xFF9A85)
        case .upgrade: Brand.iris
        default: Brand.paper.opacity(0.7)
        }
    }
}

// MARK: - Pieces

/// Dark pill floating above the bar (tooltips, mic notice).
private struct FloatLabel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 7) { content }
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Brand.paper.opacity(0.92))
            .padding(.horizontal, 13).frame(height: 30)
            .background(Brand.ink, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.13)))
            .shadow(color: .black.opacity(0.25), radius: 12, y: 5)
    }
}

/// Toolbar buttons revealed when hovering the idle bar. Stagger in.
private struct ToolButton: View {
    let symbol: String
    var wide = false
    let index: Int
    let hovered: Bool
    let onHover: (Bool) -> Void
    let action: () -> Void
    @State private var shown = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Brand.paper.opacity(hovered ? 1 : 0.82))
                .frame(width: wide ? 54 : 30, height: 30)
                .background(Color.white.opacity(hovered ? 0.16 : 0.07), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(hovered ? 0.18 : 0.06)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScale())
        .scaleEffect(shown || Motion.snapshotting ? 1 : 0.5)
        .opacity(shown || Motion.snapshotting ? 1 : 0)
        .onHover(perform: onHover)
        .onAppear {
            withAnimation(Motion.pick(Motion.pop).delay(0.03 * Double(index))) { shown = true }
        }
    }
}

private struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(Motion.pick(Motion.pop), value: configuration.isPressed)
    }
}

/// ✕ / ✓ round buttons in hands-free mode.
private struct RoundGlyph: View {
    enum Style { case muted, solid }
    let symbol: String
    let style: Style
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .heavy))
                .foregroundStyle(style == .solid ? Brand.ink : Brand.paper.opacity(0.85))
                .frame(width: 24, height: 24)
                .background(style == .solid ? Brand.paper : Color.white.opacity(hovering ? 0.24 : 0.14), in: Circle())
                .scaleEffect(hovering ? 1.08 : 1)
        }
        .buttonStyle(PressScale())
        .onHover { h in withAnimation(Motion.pick(Motion.pop)) { hovering = h } }
        .help(help)
    }
}

private struct PillButton: View {
    let title: String
    var accent = false
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(accent ? Brand.ink : Brand.paper)
                .padding(.horizontal, 12).frame(height: 28)
                .background(accent ? Brand.iris : Color.white.opacity(hovering ? 0.2 : 0.12), in: Capsule())
        }
        .buttonStyle(PressScale())
        .onHover { hovering = $0 }
    }
}

/// Thin line draining along the bottom of an undoable toast.
private struct Countdown: View {
    let duration: Double
    @State private var remaining: CGFloat = 1
    var body: some View {
        GeometryReader { geo in
            Capsule()
                .fill(Brand.iris.opacity(0.85))
                .frame(width: max(0, geo.size.width - 36) * remaining, height: 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.leading, 18)
                .padding(.bottom, 3)
        }
        .allowsHitTesting(false)
        .onAppear { withAnimation(.linear(duration: duration)) { remaining = 0 } }
    }
}
