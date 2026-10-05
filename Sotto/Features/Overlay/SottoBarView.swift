import SwiftUI
import AppKit

/// Everything the bar needs to draw itself. Driven by the live dictation controller, or by the
/// scripted demos (so onboarding shows exactly the same component).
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

/// The floating pill.
///
/// Motion model: one persistent capsule whose size is set explicitly per state and animated with a
/// liquid spring, so it always morphs (never pops). Content sits on top: the voice row is one
/// persistent view across listening → processing (bars collapse into a shimmer in place), while
/// other content cross-dissolves with a quick blur-scale that starts slightly after the shell moves.
struct SottoBarView: View {
    let model: BarModel
    var actions = BarActions()

    var body: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            floater
            pill
        }
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    // MARK: Geometry

    private enum Content: Equatable { case sliver, tools, voice, done, toast(UUID) }

    private var content: Content {
        switch model.phase {
        case .idle: model.hovering ? .tools : .sliver
        case .listening, .processing: .voice
        case .done: .done
        case .toast(let t): .toast(t.id)
        }
    }

    // 4pt grid: 9 bars × 3pt with 3pt gaps; 14pt side padding; 32pt tall.
    private static let barCount = 9
    private static let dot: CGFloat = 3
    private static let gap: CGFloat = 3
    private static var barsWidth: CGFloat { CGFloat(barCount) * dot + CGFloat(barCount - 1) * gap }

    private var voiceMode: DictationController.Mode? {
        switch model.phase {
        case .listening(let m, _), .processing(let m): m
        default: nil
        }
    }
    private var isHandsFree: Bool { if case .listening(_, true) = model.phase { true } else { false } }
    private var isProcessing: Bool { if case .processing = model.phase { true } else { false } }

    private var size: CGSize {
        switch content {
        case .sliver: return CGSize(width: 36, height: 6)
        case .tools: return CGSize(width: 124, height: 38)
        case .done: return CGSize(width: 32, height: 32)
        case .voice:
            let icon: CGFloat = (voiceMode ?? .dictate) != .dictate ? 14 + 10 : 0
            if isHandsFree { return CGSize(width: 5 + 22 + 10 + icon + Self.barsWidth + 10 + 22 + 5, height: 32) }
            return CGSize(width: 14 + icon + Self.barsWidth + 14, height: 32)
        case .toast:
            guard case .toast(let t) = model.phase else { return .zero }
            let font = NSFont.systemFont(ofSize: 13, weight: .medium)
            let text = (t.text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
            var w = text + 30
            if toastSymbol(t.kind) != nil { w += 22 }
            if let title = buttonTitle(t.kind) {
                let bw = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold)]).width.rounded(.up) + 24
                w += bw - 8
            }
            return CGSize(width: w, height: 40)
        }
    }

    // MARK: Pill

    private var pill: some View {
        ZStack {
            pillContent
        }
        .frame(width: size.width, height: size.height)
        .background { shell }
        .overlay { if case .toast(let t) = model.phase, t.kind == .cancelled { Countdown(duration: t.duration).id(t.id) } }
        .clipShape(Capsule())
        .background { glow }
        .shadow(color: .black.opacity(content == .sliver ? 0.12 : 0.3), radius: content == .sliver ? 3 : 14, y: content == .sliver ? 1 : 6)
        // The pill breathes very slightly with your voice.
        .scaleEffect(content == .voice && !isProcessing ? 1 + min(0.04, model.level * 0.05) : 1)
        .animation(.interactiveSpring(response: 0.18, dampingFraction: 0.6), value: model.level)
        .scaleEffect(content == .sliver && !model.showIdle ? 0.5 : 1, anchor: .bottom)
        .opacity(content == .sliver && !model.showIdle ? 0 : 1)
        .contentShape(Capsule())
        .animation(Motion.pick(content == .sliver ? Motion.settle : Motion.liquid), value: content)
        .animation(Motion.pick(Motion.liquid), value: size)
        .animation(Motion.pick(Motion.morph), value: model.showIdle)
    }

    private var shell: some View {
        ZStack {
            Capsule().fill(Brand.pill.opacity(content == .sliver ? 0.62 : 0.96))
            // Glass edge: brighter on top, fading down.
            Capsule().strokeBorder(
                LinearGradient(colors: [.white.opacity(content == .sliver ? 0.42 : 0.22), .white.opacity(content == .sliver ? 0.22 : 0.07)],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: 1)
        }
    }

    /// Command mode breathes a warm sun halo with your voice.
    @ViewBuilder private var glow: some View {
        if voiceMode == .command, !isProcessing {
            Capsule()
                .fill(Brand.sun.opacity(0.6))
                .blur(radius: 12)
                .scaleEffect(1 + model.level * 0.12)
                .opacity(0.5 + Double(model.level) * 0.5)
                .transition(.opacity)
        }
    }

    @ViewBuilder private var pillContent: some View {
        switch content {
        case .sliver:
            Color.clear
        case .tools:
            toolbar.transition(.contentIn)
        case .voice:
            voiceRow.transition(.contentIn)
        case .done:
            DrawnCheck().transition(.contentIn)
        case .toast:
            if case .toast(let t) = model.phase { toastRow(t).id(t.id).transition(.contentIn) }
        }
    }

    // MARK: Voice

    private var voiceRow: some View {
        HStack(spacing: 10) {
            if isHandsFree {
                RoundGlyph(symbol: "xmark", style: .muted, help: "Cancel (esc)", action: actions.cancel)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
            if let m = voiceMode, m != .dictate {
                Image(systemName: m == .command ? "wand.and.sparkles" : "note.text")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(m == .command ? Brand.sun : Brand.onPill.opacity(0.8))
                    .frame(width: 14)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
            VoiceDots(level: model.level, mode: isProcessing ? .working : .live, count: Self.barCount,
                      color: voiceMode == .command ? Brand.sun : Brand.onPill, dot: Self.dot, spacing: Self.gap, maxHeight: 18)
            if isHandsFree {
                RoundGlyph(symbol: "checkmark", style: .solid, help: "Finish", action: actions.finish)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .animation(Motion.pick(Motion.liquid), value: isHandsFree)
    }

    // MARK: Toolbar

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

    // MARK: Toast

    private func toastRow(_ toast: DictationController.Toast) -> some View {
        HStack(spacing: 8) {
            if let symbol = toastSymbol(toast.kind) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(toastTint(toast.kind))
                    .frame(width: 14)
            }
            Text(toast.text)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(Brand.onPill.opacity(0.94))
            if let title = buttonTitle(toast.kind) {
                PillButton(title: title, accent: toast.kind == .upgrade,
                           action: toast.kind == .upgrade ? actions.upgrade : actions.undo)
            }
        }
        .padding(.leading, 15)
        .padding(.trailing, buttonTitle(toast.kind) == nil ? 15 : 6)
        .frame(maxWidth: .infinity)
    }

    private func buttonTitle(_ kind: DictationController.Toast.Kind) -> String? {
        switch kind {
        case .cancelled: "Undo"
        case .upgrade: "Upgrade"
        default: nil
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
        case .error: Color(hex: 0xFF8A73)
        case .upgrade: Brand.sun
        default: Brand.onPill.opacity(0.7)
        }
    }

    // MARK: Floating label

    private var floaterKey: String? {
        if model.micNotice != nil, case .listening = model.phase { return "mic" }
        if model.hovering, case .idle = model.phase { return "tip-\(model.hoveredTool?.rawValue ?? "default")" }
        return nil
    }

    private var floater: some View {
        ZStack(alignment: .bottom) {
            if let key = floaterKey {
                FloatLabel {
                    if key == "mic", let notice = model.micNotice {
                        Image(systemName: "mic.fill").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Brand.onPill.opacity(0.6))
                        Text(notice)
                    } else {
                        switch model.hoveredTool {
                        case nil:
                            Text("Click or hold"); KeysView(keys: model.talkKeys, dark: true); Text("to dictate")
                        case .dictate:
                            Text("Dictate"); KeysView(keys: model.talkKeys, dark: true)
                        case .command:
                            Text("Edit with your voice"); KeysView(keys: model.commandKeys, dark: true)
                        case .note:
                            Text("Quick note"); KeysView(keys: model.noteKeys, dark: true)
                        }
                    }
                }
                .id(key)
                .transition(.floatIn)
            }
        }
        .frame(height: 30, alignment: .bottom)
        .animation(Motion.pick(Motion.morph), value: floaterKey)
    }
}

// MARK: - Transitions

private extension AnyTransition {
    /// Content arriving inside the morphing shell: waits a beat for the shell, then focuses in.
    /// Leaves fast so old and new never fight.
    static var contentIn: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.7)).combined(with: .softBlur)
                .animation(Motion.pick(Motion.liquid).delay(0.06)),
            removal: .opacity.combined(with: .scale(scale: 0.85)).combined(with: .softBlur)
                .animation(Motion.pick(.easeOut(duration: 0.12))))
    }

    static var floatIn: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 8)).combined(with: .scale(scale: 0.94, anchor: .bottom)).combined(with: .softBlur),
            removal: .opacity.combined(with: .offset(y: 4)).combined(with: .softBlur).animation(Motion.pick(.easeOut(duration: 0.14))))
    }
}

// MARK: - Pieces

/// Dark tooltip floating above the pill.
private struct FloatLabel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 7) { content }
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Brand.onPill.opacity(0.94))
            .padding(.horizontal, 12).frame(height: 30)
            .background(Brand.pill.opacity(0.96), in: Capsule())
            .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.2), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom)))
            .shadow(color: .black.opacity(0.25), radius: 12, y: 5)
            .fixedSize()
    }
}

/// Toolbar buttons revealed when hovering the idle bar. Stagger in from the centre.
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
                .foregroundStyle(Brand.onPill.opacity(hovered ? 1 : 0.78))
                .frame(width: wide ? 52 : 30, height: 30)
                .background(Color.white.opacity(hovered ? 0.18 : 0.07), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressScale(scale: 0.88))
        .scaleEffect(shown || Motion.snapshotting ? 1 : 0.4)
        .opacity(shown || Motion.snapshotting ? 1 : 0)
        .blur(radius: shown || Motion.snapshotting ? 0 : 3)
        .onHover(perform: onHover)
        .animation(Motion.pick(Motion.fade), value: hovered)
        .onAppear {
            withAnimation(Motion.pick(Motion.pop).delay(0.07 + 0.035 * Double(index))) { shown = true }
        }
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
                .foregroundStyle(style == .solid ? Brand.pill : Brand.onPill.opacity(0.85))
                .frame(width: 22, height: 22)
                .background(style == .solid ? Brand.onPill : Color.white.opacity(hovering ? 0.24 : 0.14), in: Circle())
                .scaleEffect(hovering ? 1.08 : 1)
        }
        .buttonStyle(PressScale(scale: 0.85))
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
                .foregroundStyle(accent ? Brand.ink : Brand.onPill)
                .padding(.horizontal, 12).frame(height: 28)
                .background(accent ? Brand.sun : Color.white.opacity(hovering ? 0.2 : 0.12), in: Capsule())
                .fixedSize()
        }
        .buttonStyle(PressScale(scale: 0.9))
        .onHover { hovering = $0 }
    }
}

/// The done state: a tick that draws itself.
private struct DrawnCheck: View {
    @State private var drawn = false
    var body: some View {
        TickShape()
            .trim(from: 0, to: drawn || Motion.snapshotting ? 1 : 0)
            .stroke(Color(hex: 0x6BDB8F), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            .frame(width: 12, height: 9)
            .onAppear { withAnimation(Motion.pick(.easeOut(duration: 0.28)).delay(0.1)) { drawn = true } }
    }
}

/// Thin line draining along the bottom of an undoable toast.
private struct Countdown: View {
    let duration: Double
    @State private var remaining: CGFloat = 1
    var body: some View {
        GeometryReader { geo in
            Capsule()
                .fill(Color.white.opacity(0.35))
                .frame(width: max(0, geo.size.width - 40) * remaining, height: 1.5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.leading, 20)
                .padding(.bottom, 3)
        }
        .allowsHitTesting(false)
        .onAppear { withAnimation(.linear(duration: duration)) { remaining = 0 } }
    }
}
