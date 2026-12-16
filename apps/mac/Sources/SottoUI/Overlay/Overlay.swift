import SottoKit
import SwiftUI

/// The overlay panel's whole content (SPEC §1): a fixed transparent canvas with the shape grown from the
/// pill's anchor. The panel never resizes; every morph happens in here.
public struct OverlayRoot: View {
    let model: OverlayModel
    let onShape: (CGRect) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The 440 × max-520 card plus room for its glow and shadow; the pill's bottom-left sits at (48, 48).
    public static let size = CGSize(width: 560, height: 660)
    public static let margin: CGFloat = 48
    /// The pill while holding the talk key (140 when locked hands-free).
    public static let pillHeight = PillContent.height
    nonisolated static let space = "overlay"

    /// `onShape` reports the visible shape's bounds (top-left origin), so the panel hit-tests only it.
    public init(model: OverlayModel, onShape: @escaping (CGRect) -> Void = { _ in }) {
        self.model = model
        self.onShape = onShape
    }

    public var body: some View {
        let form = Overlay.Form(model.phase)
        let growth = OverlayPlacement.grow(width: form.width, cardHeight: model.maxCardHeight, from: model.pill,
                                           panel: Self.size, margin: Self.margin)
        ZStack(alignment: growth.fromTop ? .topLeading : .bottomLeading) {
            if Overlay.isVisible(model.phase) {
                Overlay(model: model, fromTop: growth.fromTop)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { onShape($0) }
                    .padding(.leading, growth.leading)
                    .padding(growth.fromTop ? .top : .bottom, growth.fromTop ? growth.edge : Self.size.height - growth.edge)
                    .transition(.blurIn(reduceMotion))
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: growth.fromTop ? .topLeading : .bottomLeading)
        .animation(Motion.morph(reduceMotion), value: form)
        .coordinateSpace(.named(Self.space))
        .environment(\.colorScheme, .dark) // the overlay is black in light mode too
    }
}

/// One continuous black container (DIRECTION-v3 §6): the vertical pill while listening, compiling or
/// inserting; the card when there is something to read or decide. Its width, height and corner radius move
/// on one spring. Each state's content is laid out at its own final size and revealed through the growing
/// container, anchored at the pill's corner, so nothing re-wraps; any later height change (the prompt
/// landing, Show all, ⇥, the pager) runs on the same spring.
public struct Overlay: View {
    let model: OverlayModel
    let fromTop: Bool
    @State private var height: CGFloat = 40
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: OverlayModel, fromTop: Bool = false) {
        self.model = model
        self.fromTop = fromTop
    }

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
        let rim = form == .pill && [.listening, .compiling].contains(OverlayModel.Kind(model.phase))
        content
            .frame(width: form.width, height: height, alignment: fromTop ? .topLeading : .bottomLeading)
            .clipShape(shape)
            .background {
                // Back to front: the rim's glow, then the shadowed fill, which hides the glow's inner half.
                ZStack {
                    if rim { Rim(model: model, shape: shape, layer: .glow) }
                    // CSS blur is twice SwiftUI's radius.
                    shape.fill(Ink.surface).shadow(color: shadow.color.color, radius: shadow.blur / 2, x: shadow.x, y: shadow.y)
                }
            }
            .overlay {
                if rim { Rim(model: model, shape: shape, layer: .stroke) } else { shape.strokeBorder(Ink.stroke, lineWidth: 1) }
            }
            .contentShape(shape)
            .animation(Motion.morph(reduceMotion), value: form)
            .animation(Motion.morph(reduceMotion), value: height)
    }

    /// The current state's content. Only it reports a height: outgoing content blurs out inside the
    /// container as it moves, and never holds the container open.
    @ViewBuilder private var content: some View {
        ZStack(alignment: fromTop ? .topLeading : .bottomLeading) {
            switch model.phase {
            case .ready(let r): measured(ReadyCard(model: model, ready: r))
            case .question(let a): measured(QuestionCard(model: model, question: a.question))
            case .failed(let f): measured(ErrorCard(model: model, failure: f))
            default: measured(PillContent(model: model))
            }
        }
    }

    private func measured(_ view: some View) -> some View {
        view
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .transition(.leave(reduceMotion))
    }
}

/// The pill (SPEC §3.2): the target app's icon 11 pt from the top, the dot meter centred below it (the
/// check after an insert) and, hands-free, the lock 12 pt from the bottom. It opens from a 40 pt circle; the
/// icon blurs in at 60 ms, the dots at 90, the lock at 140. After an insert: icon at 140, check at 200.
struct PillContent: View {
    let model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let height: CGFloat = 112
    static let lockedHeight: CGFloat = 140

    var body: some View {
        let open = model.pillOpen
        let inserted = OverlayModel.Kind(model.phase) == .inserted
        VStack(spacing: 0) {
            if open {
                icon
                    .frame(width: 20, height: 20)
                    .padding(.top, 11)
                    .transition(.blurIn(reduceMotion, delay: inserted ? 0.14 : 0.06))
                ZStack {
                    if inserted {
                        Image(systemName: "checkmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Ink.accent)
                            .transition(.blurIn(reduceMotion, delay: 0.2, scale: 0.5))
                    } else {
                        DotColumn(model: model).transition(.blurIn(reduceMotion, delay: 0.09))
                    }
                }
                .frame(width: 40)
                .frame(maxHeight: .infinity)
                if model.locked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Ink.accent)
                        .frame(width: 14, height: 16)
                        .padding(.bottom, 12)
                        .transition(.blurIn(reduceMotion, delay: 0.14, scale: 0.7))
                } else {
                    Color.clear.frame(height: 10)
                }
            }
        }
        .frame(width: 40, height: open ? (model.locked ? Self.lockedHeight : Self.height) : 40)
        .animation(inserted ? Motion.settle(reduceMotion) : Motion.appear(reduceMotion), value: open)
        .animation(Motion.appear(reduceMotion), value: model.locked)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.label ?? "Sotto")
    }

    @ViewBuilder private var icon: some View {
        if let image = model.appIcon {
            Image(nsImage: image).resizable().interpolation(.high)
        } else {
            Image(systemName: "text.cursor").font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.secondary)
        }
    }
}

extension OverlayModel {
    /// Steps the meter to `time`: dots and rim chase the voice while listening, the wave runs while
    /// compiling, and everything rests otherwise. Reading `phase` and `trail` here also redraws the meter
    /// on every level sample when Reduce Motion pauses the timeline.
    func advanceMeter(_ date: Date, reduceMotion: Bool) {
        let mode: PillMeter.Mode = switch Kind(phase) {
        case .listening: .listening
        // Dictation (DIRECTION-v3 §9) keeps the listening look while the words are cleaned: the dots settle
        // as the voice stops, no compile wave.
        case .compiling: dictating ? .listening : .compiling(since: phaseStarted)
        default: .idle
        }
        // A paused timeline keeps its last date, so Reduce Motion reads the clock.
        let time = reduceMotion ? Date.timeIntervalSinceReferenceDate : date.timeIntervalSinceReferenceDate
        meter.advance(to: time, mode: mode, trail: Kind(phase) == .compiling ? LevelTrail() : trail, reduceMotion: reduceMotion)
    }
}

/// Eight dots whose width follows the voice; a brightness wave while compiling. The timeline runs only
/// while the pill is listening or compiling, and not at all under Reduce Motion.
struct DotColumn: View {
    let model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = [.listening, .compiling].contains(OverlayModel.Kind(model.phase))
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion || !active)) { context in
            let _ = model.advanceMeter(context.date, reduceMotion: reduceMotion)
            let dots = model.meter.dots
            Canvas { g, size in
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

/// The listening rim (SPEC §3.2): a conic gradient (pink, lavender, cyan, cream) turning once per 5 s, twice
/// as fast while compiling. `glow` is the 6 pt copy blurred 8 pt behind the fill; `stroke` is the 1.5 pt
/// stroke at 88% over the hairline, which fades as the rim rises. Reduce Motion holds it still at 0.6;
/// Reduce Transparency drops the glow and keeps the plain hairline.
struct Rim<S: InsettableShape>: View {
    enum Layer { case glow, stroke }
    private typealias O = SottoTokens.Overlay
    let model: OverlayModel
    let shape: S
    let layer: Layer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let compiling = OverlayModel.Kind(model.phase) == .compiling && !model.dictating
        if reduceTransparency {
            if layer == .stroke { shape.strokeBorder(Ink.stroke, lineWidth: 1) }
        } else {
            TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { context in
                let _ = model.advanceMeter(context.date, reduceMotion: reduceMotion)
                let opacity = model.meter.rimOpacity
                let turns = reduceMotion ? 0 : DotMeter.rimTurns(time: context.date.timeIntervalSinceReferenceDate, compiling: compiling)
                let gradient = AngularGradient(colors: Ink.rim, center: .center, angle: .degrees(turns * 360))
                switch layer {
                case .glow:
                    shape.stroke(gradient, lineWidth: 6).blur(radius: O.rimGlowRadius).opacity(O.rimGlowOpacity * opacity)
                case .stroke:
                    ZStack {
                        shape.strokeBorder(Ink.stroke, lineWidth: 1).opacity(1 - opacity)
                        shape.strokeBorder(gradient, lineWidth: O.rimWidth).opacity(0.88 * opacity)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}
