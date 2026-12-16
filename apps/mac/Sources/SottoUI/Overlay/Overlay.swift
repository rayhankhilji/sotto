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
        // Placement follows the container's own width, so the shape and its position move in one transaction.
        let growth = OverlayPlacement.grow(width: model.morph.size.width, cardHeight: model.maxCardHeight, from: model.pill,
                                           panel: Self.size, margin: Self.margin)
        ZStack(alignment: growth.fromTop ? .topLeading : .bottomLeading) {
            if Overlay.isVisible(model.phase) {
                Overlay(model: model, fromTop: growth.fromTop)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { onShape($0) }
                    .padding(.leading, growth.leading)
                    .padding(growth.fromTop ? .top : .bottom, growth.fromTop ? growth.edge : Self.size.height - growth.edge)
                    .transition(.blurIn(reduceMotion))
            }
            InsertFlight(model: model, from: CGPoint(x: model.pill.minX + 20, y: model.pill.maxY - 46))
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: growth.fromTop ? .topLeading : .bottomLeading)
        .coordinateSpace(.named(Self.space))
        .environment(\.colorScheme, .dark) // the overlay is black in light mode too
    }
}

/// One continuous black container (DIRECTION-v3 §6, §15): the vertical pill while listening, compiling or
/// inserting; the card when there is something to read or decide. `OverlayMorph` owns its size and corner, and
/// clip, fill, shadow and stroke all draw that one shape, so nothing pokes past the mask or lags it. Each
/// state's content is laid out at its own final size, anchored at the pill's corner, so nothing re-wraps; a
/// card rides the container's width (scaled from the anchor, never outside it) and arrives once the container
/// is 80% of its width; the container waits for leaving content before it shrinks. The newest content draws on
/// top.
public struct Overlay: View {
    let model: OverlayModel
    let fromTop: Bool
    @State private var measured = Measured(height: 0, generation: -1)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: OverlayModel, fromTop: Bool = false) {
        self.model = model
        self.fromTop = fromTop
    }

    /// A card's measured height, and which content it belongs to.
    struct Measured: Equatable {
        var height: CGFloat
        var generation: Int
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

        var radius: CGFloat { self == .pill ? SottoTokens.Radius.pill : SottoTokens.Radius.card }
        /// How far the content's ink sits inside it: the pill's icon, the cards' 20 pt padding.
        var inset: Double { self == .pill ? 10 : 20 }
    }

    static func isVisible(_ phase: DictationSession.Phase) -> Bool {
        switch phase {
        case .idle, .cancelled: false
        default: true
        }
    }

    private var anchor: Alignment { fromTop ? .topLeading : .bottomLeading }
    private var anchorPoint: UnitPoint { fromTop ? .topLeading : .bottomLeading }

    /// Where the container is heading: the pill's own height, or a card's once it has measured.
    private var target: CGSize? {
        let form = Form(model.phase)
        if form == .pill { return CGSize(width: 40, height: PillContent.height(open: model.pillOpen, locked: model.locked)) }
        guard measured.generation == model.morph.generation else { return nil }
        return CGSize(width: form.width, height: measured.height)
    }

    public var body: some View {
        let form = Form(model.phase)
        let morph = model.morph
        let shape = RoundedRectangle(cornerRadius: morph.radius, style: .continuous)
        let shadow = SottoTokens.Shadows.pill[0]
        let rim = form == .pill && [.listening, .compiling].contains(OverlayModel.Kind(model.phase))
        ZStack(alignment: anchor) { content }
            .frame(width: morph.size.width, height: morph.size.height, alignment: anchor)
            .clipShape(shape)
            .background {
                // Back to front: the rim's glow, then the shadowed fill, which hides the glow's inner half.
                ZStack {
                    if rim { Rim(model: model, shape: shape, layer: .glow).transition(.opacity.animation(Motion.exit)) }
                    // CSS blur is twice SwiftUI's radius.
                    shape.fill(Ink.surface).shadow(color: shadow.color.color, radius: shadow.blur / 2, x: shadow.x, y: shadow.y)
                }
            }
            .overlay {
                ZStack {
                    shape.strokeBorder(Ink.stroke, lineWidth: 1)
                    if rim { Rim(model: model, shape: shape, layer: .stroke).transition(.opacity.animation(Motion.exit)) }
                }
                .allowsHitTesting(false)
            }
            .contentShape(shape)
            .onChange(of: target, initial: true) { _, target in
                guard let target else { return }
                morph.move(to: target, radius: form.radius, inset: form.inset, waitOnShrink: form == .pill,
                           riding: form != .pill, reduceMotion: reduceMotion, instant: model.instant)
            }
    }

    /// The current content. Leaving content blurs out where it was and never holds the container open.
    @ViewBuilder private var content: some View {
        let layer = Double(model.morph.generation)
        switch model.phase {
        case .ready(let r): card(ReadyCard(model: model, ready: r), width: Form.card.width).zIndex(layer)
        case .question(let a): card(QuestionCard(model: model, question: a.question), width: Form.card.width).zIndex(layer)
        case .failed(let f): card(ErrorCard(model: model, failure: f), width: Form.error.width).zIndex(layer)
        default: PillContent(model: model, fromTop: fromTop).transition(.leave(reduceMotion)).zIndex(layer)
        }
    }

    /// A card rides the container: scaled from the anchor by the container's width over its own, so it is
    /// inside the shape on every frame of the morph, and at 1 once the container is its width. The scale is
    /// drawn, not laid out, so nothing re-wraps and the measured height is the card's own.
    private func card(_ view: some View, width: CGFloat) -> some View {
        view
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                measured = Measured(height: $0, generation: model.morph.generation)
            }
            .scaleEffect(MorphTiming.ridingScale(container: model.morph.size.width, width: width), anchor: anchorPoint)
            .transition(.leave(reduceMotion))
    }
}

/// The pill (SPEC §3.2): the target app's icon 11 pt from the top, the meter centred below it (the check after
/// an insert) and, hands-free, the lock 12 pt from the bottom. It opens from a 40 pt circle. Each part blurs in
/// only once the growing container has passed it; locking moves the parts on the container's spring. When the
/// pill wakes, the Settle mark's line swings once into its point, which becomes the meter.
struct PillContent: View {
    let model: OverlayModel
    var fromTop = false
    @State private var woke = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let height: CGFloat = 112
    static let lockedHeight: CGFloat = 140

    static func height(open: Bool, locked: Bool) -> CGFloat { open ? (locked ? lockedHeight : height) : 40 }

    var body: some View {
        let open = model.pillOpen
        let inserted = OverlayModel.Kind(model.phase) == .inserted
        let h = Self.height(open: open, locked: model.locked)
        // Distances from the container's anchored edge to the far side of each part.
        let middle = (h - 41 + BarMeter.height) / 2
        let iconEdge = fromTop ? 31 : h - 11
        let meterEdge = fromTop ? 31 + middle : 10 + middle
        let lockEdge = fromTop ? h - 12 : 28.0
        VStack(spacing: 0) {
            if open {
                icon
                    .frame(width: 20, height: 20)
                    .padding(.top, 11)
                    .transition(.blurIn(reduceMotion, delay: inserted ? 0.14 : delay(iconEdge, to: h)))
                ZStack {
                    if inserted {
                        CheckMark(color: Ink.accent, lineWidth: 2.4)
                            .frame(width: 15, height: 12)
                            .transition(.blurIn(reduceMotion, delay: 0.2, scale: 0.5))
                    } else if woke {
                        MeterBars(model: model).transition(.blurIn(reduceMotion, delay: delay(meterEdge, to: h)))
                    } else {
                        WakeMark { woke = true }.transition(.blurIn(reduceMotion))
                    }
                }
                .frame(width: 40)
                .frame(maxHeight: .infinity)
                if model.locked {
                    SottoIconImage(icon: .privacy, size: 15)
                        .foregroundStyle(Ink.accent)
                        .frame(width: 14, height: 16)
                        .padding(.bottom, 12)
                        .transition(.blurIn(reduceMotion, delay: max(0.14, delay(lockEdge, to: h)), scale: 0.7))
                } else {
                    Color.clear.frame(height: 10)
                }
            }
        }
        .frame(width: 40, height: h)
        .animation(Motion.morph(reduceMotion), value: model.locked)
        .onChange(of: open) { _, open in
            // Waking to listen: the mark swings in first, then hands over to the meter.
            if open, OverlayModel.Kind(model.phase) == .listening, !reduceMotion, !model.instant { woke = false }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.label ?? "Sotto")
    }

    private func delay(_ edge: Double, to height: Double) -> Double {
        model.instant ? 0 : MorphTiming.time(toReach: edge, from: model.morph.size.height, to: height,
                                               spring: Motion.curve(reduceMotion))
    }

    @ViewBuilder private var icon: some View {
        if let image = model.appIcon {
            Image(nsImage: image).resizable().interpolation(.high)
        } else {
            SottoIconImage(icon: .textCursor, size: 16).foregroundStyle(Ink.secondary)
        }
    }
}

/// The wake (DIRECTION-v3 §15): the Settle line, turned to run down the pill, draws itself in one swing and
/// settles into the yellow point; then it hands over to the meter. 420 ms in all.
struct WakeMark: View {
    let done: () -> Void
    @State private var drawn = 0.0

    var body: some View {
        ZStack {
            SettleLine(progress: drawn)
                .stroke(Ink.white(0.9), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            Circle()
                .fill(Ink.accent)
                .frame(width: 6, height: 6)
                .scaleEffect(drawn > 0.85 ? 1 : 0.01)
                .offset(y: SettleLine.pointOffset)
                .animation(SottoTokens.Spring.appear, value: drawn > 0.85)
        }
        .frame(width: 20, height: BarMeter.height)
        .task {
            withAnimation(.timingCurve(0.3, 0, 0.2, 1, duration: 0.3)) { drawn = 1 }
            try? await Task.sleep(for: .milliseconds(420))
            done()
        }
        .accessibilityHidden(true)
    }
}

/// `Logo.line` turned a quarter so it runs top to bottom, fitted to the meter's column, drawn up to `progress`.
struct SettleLine: Shape {
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    /// The mark spans 8…59.5 along its length (line start to the point's far edge) and 12…50 across.
    static let span = 51.5
    static var pointOffset: CGFloat { (54 - 8 - span / 2) / span * BarMeter.height }

    func path(in rect: CGRect) -> Path {
        let s = rect.height / Self.span
        let line = Path(logo: Logo.line) { p in
            CGPoint(x: rect.midX + (p.y - 31) * s, y: rect.minY + (p.x - 8) * s)
        }
        return line.trimmedPath(from: 0, to: progress)
    }
}

/// Eight bars on their own springs, with a soft white gradient and a faint glow (DIRECTION-v3 §15). The
/// timeline runs at display rate only while the pill listens or compiles, never under Reduce Motion, and not
/// at all once the overlay is gone.
struct MeterBars: View {
    let model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = [.listening, .compiling].contains(OverlayModel.Kind(model.phase))
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion || !active)) { context in
            let _ = model.advanceMeter(context.date, reduceMotion: reduceMotion)
            let bars = model.meter.bars
            Canvas { g, size in
                let top = (size.height - BarMeter.height) / 2
                var paths: [(Path, Double)] = []
                for (i, bar) in bars.enumerated() {
                    let rect = CGRect(x: (size.width - bar.width) / 2, y: top + Double(i) * BarMeter.pitch,
                                      width: bar.width, height: BarMeter.thickness)
                    paths.append((Path(roundedRect: rect, cornerRadius: BarMeter.thickness / 2), bar.opacity))
                }
                // The glow: the same bars, blurred, under the crisp ones.
                g.drawLayer { glow in
                    glow.addFilter(.blur(radius: 2.5))
                    for (path, opacity) in paths { glow.fill(path, with: .color(Ink.white(0.55 * opacity))) }
                }
                for (path, opacity) in paths {
                    let edge = Ink.white(0.5 * opacity), core = Ink.white(opacity)
                    g.fill(path, with: .linearGradient(AnyGradient(Gradient(colors: [edge, core, edge])),
                                                       startPoint: CGPoint(x: path.boundingRect.minX, y: 0),
                                                       endPoint: CGPoint(x: path.boundingRect.maxX, y: 0)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// On insert, the yellow point flies from the pill to the text caret in 450 ms and is gone (DIRECTION-v3 §15).
/// Skipped under Reduce Motion or when the app reports no caret. Nothing runs between flights.
struct InsertFlight: View {
    let model: OverlayModel
    let from: CGPoint
    @State private var start: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let duration = 0.45

    var body: some View {
        let inserted = OverlayModel.Kind(model.phase) == .inserted
        TimelineView(.animation(minimumInterval: nil, paused: start == nil)) { context in
            if let start, let caret = model.caret {
                let t = min(1, context.date.timeIntervalSince(start) / Self.duration)
                let e = CubicBezier.value(x1: 0.45, y1: 0, x2: 0.2, y2: 1, at: t)
                let to = CGPoint(x: min(max(caret.minX, 8), OverlayRoot.size.width - 8),
                                 y: min(max(caret.midY, 8), OverlayRoot.size.height - 8))
                // A shallow arc: up and over, like a thrown point.
                let lift = -40 * 4 * e * (1 - e)
                Circle()
                    .fill(Ink.accent)
                    .frame(width: 8, height: 8)
                    .shadow(color: Ink.accent.opacity(0.6), radius: 6)
                    .scaleEffect(1 - 0.5 * e)
                    .opacity(t < 0.85 ? 1 : (1 - t) / 0.15)
                    .position(x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e + lift)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: inserted) { _, inserted in
            guard inserted, model.caret != nil, !reduceMotion, !model.instant else { return }
            start = Date()
            Task {
                try? await Task.sleep(for: .seconds(Self.duration))
                start = nil
            }
        }
    }
}

extension OverlayModel {
    /// Steps the meter to `time`: bars and rim chase the voice while listening, the swell runs while
    /// compiling, and everything rests otherwise. Reading `phase` and `bands` here also redraws the meter on
    /// every level sample when Reduce Motion pauses the timeline.
    func advanceMeter(_ date: Date, reduceMotion: Bool) {
        let mode: PillMeter.Mode = switch Kind(phase) {
        case .listening: .listening
        // Dictation (DIRECTION-v3 §9) keeps the listening look while the words are cleaned: the bars settle
        // as the voice stops, no compile swell.
        case .compiling: dictating ? .listening : .compiling(since: phaseStarted)
        default: .idle
        }
        // A paused timeline keeps its last date, so Reduce Motion reads the clock.
        let time = reduceMotion ? Date.timeIntervalSinceReferenceDate : date.timeIntervalSinceReferenceDate
        meter.advance(to: time, mode: mode, bands: bands, reduceMotion: reduceMotion)
    }
}

/// The listening rim (SPEC §3.2): a conic gradient (pink, lavender, cyan, cream) turning once per 5 s, twice
/// as fast while compiling. `glow` is the 6 pt copy blurred 8 pt behind the fill; `stroke` is the 1.5 pt
/// stroke at 88% over the hairline. Reduce Motion holds it still at 0.6;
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
        if !reduceTransparency {
            TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { context in
                let _ = model.advanceMeter(context.date, reduceMotion: reduceMotion)
                let opacity = model.meter.rimOpacity
                let turns = reduceMotion ? 0 : BarMeter.rimTurns(time: context.date.timeIntervalSinceReferenceDate, compiling: compiling)
                let gradient = AngularGradient(colors: Ink.rim, center: .center, angle: .degrees(turns * 360))
                switch layer {
                case .glow:
                    shape.stroke(gradient, lineWidth: 6).blur(radius: O.rimGlowRadius).opacity(O.rimGlowOpacity * opacity)
                case .stroke:
                    shape.strokeBorder(gradient, lineWidth: O.rimWidth).opacity(0.88 * opacity)
                }
            }
            .allowsHitTesting(false)
        }
    }
}
