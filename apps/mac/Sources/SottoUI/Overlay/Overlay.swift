import SottoKit
import SwiftUI

/// The overlay panel's whole content: a fixed transparent canvas with the overlay grown from the pill's
/// anchor. The panel never resizes; every morph happens in here.
public struct OverlayRoot: View {
    let model: OverlayModel
    let onShape: (CGRect) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The 440 pt card up to 520 pt tall, with room for its shadow and the rim's glow.
    public static let size = CGSize(width: 488, height: 568)
    public static let margin: CGFloat = 24
    nonisolated static let space = "overlay"

    /// `onShape` reports the visible shape's bounds (top-left origin), so the panel hit-tests only it.
    public init(model: OverlayModel, onShape: @escaping (CGRect) -> Void = { _ in }) {
        self.model = model
        self.onShape = onShape
    }

    public var body: some View {
        let form = Overlay.Form(model.phase)
        let anchor = OverlayPlacement.grow(width: form.width, maxHeight: form == .pill ? model.pill.height : model.maxCardHeight,
                                           from: model.pill, panel: Self.size, margin: Self.margin)
        ZStack(alignment: .bottomLeading) {
            if Overlay.isVisible(model.phase) {
                Overlay(model: model)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { onShape($0) }
                    .padding(.leading, anchor.leading)
                    .padding(.bottom, Self.size.height - anchor.bottom)
                    .transition(.blurIn(reduceMotion))
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .bottomLeading)
        .animation(Motion.morph(reduceMotion), value: form)
        .coordinateSpace(.named(Self.space))
        .environment(\.colorScheme, .dark) // the overlay is black in light mode too
    }
}

/// One continuous black shape: the vertical pill while listening, compiling or inserting; the card when
/// there is something to read or decide. Content switches inside; the frame and corners spring between.
public struct Overlay: View {
    let model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: OverlayModel) { self.model = model }

    enum Form: Equatable {
        case pill, card, error
        init(_ phase: DictationSession.Phase) {
            switch phase {
            case .ready, .question: self = .card
            case .failed: self = .error
            default: self = .pill
            }
        }

        var width: CGFloat {
            switch self {
            case .pill: 40
            case .card: 440
            case .error: 380
            }
        }
    }

    static func isVisible(_ phase: DictationSession.Phase) -> Bool {
        switch phase {
        case .idle, .cancelled: false
        default: true
        }
    }

    public var body: some View {
        let form = Form(model.phase)
        let shape = RoundedRectangle(cornerRadius: form == .pill ? SottoTokens.Radius.pill : SottoTokens.Radius.card, style: .continuous)
        let shadow = SottoTokens.Shadows.pill[0]
        content
            .clipShape(shape)
            .background { shape.fill(Ink.surface) }
            .overlay {
                if form == .pill, [.listening, .compiling].contains(OverlayModel.Kind(model.phase)) {
                    Rim(model: model, shape: shape)
                } else {
                    shape.strokeBorder(Ink.stroke, lineWidth: 1)
                }
            }
            .compositingGroup()
            // CSS blur is twice SwiftUI's radius.
            .shadow(color: shadow.color.color, radius: shadow.blur / 2, x: shadow.x, y: shadow.y)
            .contentShape(shape)
            .animation(Motion.morph(reduceMotion), value: form)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .ready(let r):
            ReadyCard(model: model, ready: r).transition(.blurIn(reduceMotion, delay: 0.08))
        case .question(let a):
            QuestionCard(model: model, question: a.question).transition(.blurIn(reduceMotion, delay: 0.08))
        case .failed(let f):
            ErrorCard(model: model, failure: f).transition(.blurIn(reduceMotion, delay: 0.08))
        default:
            PillContent(model: model).transition(.blurIn(reduceMotion))
        }
    }
}

/// The pill: the target app's icon, the dot meter (or the check after an insert) and, hands-free, the lock.
/// It opens from a 40 pt circle; the icon and then the dots blur in 30 ms apart.
struct PillContent: View {
    let model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let open = model.pillOpen
        let inserted = OverlayModel.Kind(model.phase) == .inserted
        VStack(spacing: 0) {
            if open {
                icon.transition(.blurIn(reduceMotion))
                ZStack {
                    if inserted {
                        Image(systemName: "checkmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Ink.accent)
                            .transition(.blurIn(reduceMotion))
                    } else {
                        DotColumn(model: model).transition(.blurIn(reduceMotion))
                    }
                }
                .frame(width: 40, height: 54)
                .padding(.top, 14)
                .transition(.blurIn(reduceMotion, delay: 0.03))
                if model.locked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Ink.accent)
                        .padding(.top, 10)
                        .transition(.blurIn(reduceMotion))
                }
            }
        }
        .padding(.vertical, open ? 10 : 0)
        .frame(width: 40)
        .frame(minHeight: 40)
        .animation(Motion.appear(reduceMotion), value: open)
        .animation(Motion.appear(reduceMotion), value: model.locked)
        .animation(Motion.settle(reduceMotion), value: inserted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.label ?? "Sotto")
    }

    @ViewBuilder private var icon: some View {
        if let image = model.appIcon {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: 24, height: 24)
        } else {
            Image(systemName: "text.cursor").font(.system(size: 15, weight: .medium)).foregroundStyle(Ink.secondary).frame(width: 24, height: 24)
        }
    }
}

/// Eight dots whose width follows the voice; a brightness wave while compiling. The timeline runs only
/// while the pill is listening or compiling, and not at all under Reduce Motion.
struct DotColumn: View {
    let model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let kind = OverlayModel.Kind(model.phase)
        let level = model.level
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion || ![.listening, .compiling].contains(kind))) { context in
            Canvas { g, size in
                let t = context.date.timeIntervalSinceReferenceDate
                let dots = switch kind {
                case .compiling: reduceMotion ? DotMeter.silent.map { DotMeter.Dot(width: $0.width, opacity: 0.6) } : DotMeter.compiling(time: t)
                case .listening: DotMeter.listening(level: level, time: reduceMotion ? 0 : t)
                default: DotMeter.silent
                }
                let top = (size.height - DotMeter.height) / 2
                for (i, dot) in dots.enumerated() {
                    let rect = CGRect(x: (size.width - dot.width) / 2, y: top + Double(i) * DotMeter.pitch,
                                      width: dot.width, height: DotMeter.dotSize)
                    g.fill(Path(roundedRect: rect, cornerRadius: DotMeter.dotSize / 2), with: .color(Ink.white(dot.opacity)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// The listening rim: a 1.5 pt conic gradient (pink, lavender, cyan, cream) plus the same gradient blurred
/// 8 pt outside it, turning once per 5 s (twice as fast while compiling), its opacity following the voice.
/// Reduce Motion holds it still; Reduce Transparency drops the glow for the plain stroke.
struct Rim<S: InsettableShape>: View {
    private typealias O = SottoTokens.Overlay
    let model: OverlayModel
    let shape: S
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let compiling = OverlayModel.Kind(model.phase) == .compiling
        let level = model.level
        if reduceTransparency {
            shape.strokeBorder(Ink.stroke, lineWidth: 1)
        } else {
            TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { context in
                let turns = reduceMotion ? 0 : DotMeter.rimTurns(time: context.date.timeIntervalSinceReferenceDate, compiling: compiling)
                let gradient = AngularGradient(colors: Ink.rim, center: .center, angle: .degrees(turns * 360))
                let opacity = DotMeter.rimOpacity(level: level, compiling: compiling)
                ZStack {
                    shape.stroke(gradient, lineWidth: 2 * O.rimWidth).blur(radius: O.rimGlowRadius).opacity(O.rimGlowOpacity * opacity)
                    shape.strokeBorder(gradient, lineWidth: O.rimWidth).opacity(opacity)
                }
            }
            .allowsHitTesting(false)
        }
    }
}
