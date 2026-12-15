import SottoKit
import SwiftUI

/// The overlay panel's whole content: a fixed transparent canvas the size of the largest state, with the
/// instrument anchored bottom centre. The panel never resizes; every morph happens in here.
public struct OverlayRoot: View {
    let model: OverlayModel
    let onShape: (CGRect) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The sheet (600 × up to 460), the live-words capsule or a gloss above it, and the shadow's room.
    public static let size = CGSize(width: 680, height: 680)
    /// The pill's bottom edge sits this far above the screen's visible frame; growth is upward.
    public static let bottomInset: CGFloat = 28
    nonisolated static let space = "overlay"

    /// `onShape` reports the visible shapes' bounds (top-left origin), so the panel hit-tests only them.
    public init(model: OverlayModel, onShape: @escaping (CGRect) -> Void = { _ in }) {
        self.model = model
        self.onShape = onShape
    }

    public var body: some View {
        let showsWords = OverlayModel.Kind(model.phase) == .listening && !model.words.words.isEmpty
        ZStack(alignment: .topLeading) {
            VStack(spacing: 8) {
                if showsWords {
                    LiveWordsCapsule(model: model)
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.9, anchor: .bottom).combined(with: .offset(y: 6)).combined(with: .opacity),
                            removal: .scale(scale: 0.92, anchor: .bottom).combined(with: .offset(y: 10)).combined(with: .opacity)))
                }
                if Instrument.isVisible(model.phase) {
                    Instrument(model: model)
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.72, anchor: .bottom).combined(with: .offset(y: 14)).combined(with: .opacity),
                            removal: Instrument.exit(after: model.phase, reduceMotion: reduceMotion)))
                }
            }
            .animation(Motion.snappy(reduceMotion), value: showsWords)
            .animation(Motion.pop(reduceMotion), value: Instrument.isVisible(model.phase))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { onShape($0) }
            .padding(.bottom, Self.bottomInset)
            .frame(width: Self.size.width, height: Self.size.height, alignment: .bottom)

            if let term = model.gloss, case .ready(let r) = model.phase,
               let use = PromptHighlights.firstOccurrences(in: r.text, terms: r.result.terms)[safe: term]?.term,
               let rect = model.termRects[term] {
                // Above the term with an 8 pt gap, kept inside the sheet's width.
                GlossPopover(term: use)
                    .alignmentGuide(.top) { d in d[.bottom] + 8 - rect.minY }
                    .alignmentGuide(.leading) { _ in -min(max(40, rect.minX - 12), Self.size.width - 40 - GlossPopover.width) }
                    .transition(.scale(scale: 0.9, anchor: .bottomLeading).combined(with: .opacity))
            }
        }
        .animation(Motion.pop(reduceMotion), value: model.gloss)
        .frame(width: Self.size.width, height: Self.size.height)
        .coordinateSpace(.named(Self.space))
        .environment(\.colorScheme, .dark) // the instrument is graphite in light mode too
    }
}

/// One continuous shape: the pill while listening, compiling, inserted or failed; the sheet when there is
/// something to read. Content switches inside; the frame and corners spring between them.
public struct Instrument: View {
    let model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: OverlayModel) { self.model = model }

    static func isVisible(_ phase: DictationSession.Phase) -> Bool {
        switch phase {
        case .idle, .cancelled: false
        default: true
        }
    }

    /// The pill drops away after an insert; everything else (Esc, a timed-out error) shrinks and fades.
    static func exit(after phase: DictationSession.Phase, reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return AnyTransition.opacity.animation(Motion.fade) }
        if case .inserted = phase { return AnyTransition.offset(y: 12).combined(with: .opacity).animation(Motion.exit.delay(0.16)) }
        return AnyTransition.scale(scale: 0.9, anchor: .bottom).combined(with: .opacity).animation(Motion.exit)
    }

    private var isSheet: Bool {
        switch model.phase {
        case .ready, .question: true
        default: false
        }
    }

    public var body: some View {
        let radius = CGFloat(isSheet ? SottoTokens.Radius.sheet : SottoTokens.Radius.pill)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .clipShape(shape)
            .background { InstrumentSurface(radius: radius) }
            .contentShape(shape)
            .modifier(Shake(travel: CGFloat(model.errorShakes)))
            .animation(reduceMotion ? nil : SottoTokens.Spring.pop, value: model.errorShakes)
            .animation(Motion.morph(reduceMotion), value: OverlayModel.Kind(model.phase))
            .animation(Motion.morph(reduceMotion), value: model.label)
    }

    @ViewBuilder private var content: some View {
        let sheetIn = AnyTransition.asymmetric(insertion: .opacity.animation(Motion.snappy(reduceMotion).delay(reduceMotion ? 0 : 0.09)),
                                               removal: .opacity.animation(.linear(duration: 0.08)))
        switch model.phase {
        case .ready(let r):
            OverlaySheet(model: model, ready: r).transition(sheetIn)
        case .question(let a):
            QuestionSheet(model: model, question: a.question).transition(sheetIn)
        default:
            PillContent(model: model).transition(.opacity.animation(.linear(duration: 0.1)))
        }
    }
}

/// The pill: hairpin meter, the point, and the mono label.
struct PillContent: View {
    let model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            HairpinMeter(model: model)
                .frame(width: model.meter == .gone ? 0 : Hairpin.width, height: Hairpin.height, alignment: .leading)
            Point(model: model)
                .padding(.leading, model.meter == .gone ? 0 : CGFloat(Hairpin.pointCenterX - Hairpin.width - Hairpin.pointDiameter / 2))
            if let label = model.label {
                Text(label)
                    .font(Theme.mono(size: 11))
                    .foregroundStyle(isError ? Ink.primary : Ink.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .id(label)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .offset(y: 8).combined(with: .opacity),
                                                                    removal: .offset(y: -8).combined(with: .opacity)))
                    .padding(.leading, 10)
            }
            if case .failed(let f) = model.phase {
                if let primary = f.error.primary {
                    InkHint(text: "↵ \(primary.title.lowercased())") { model.send(.recover(primary)) }
                        .padding(.leading, 10)
                }
                if f.words != nil, f.error.primary != .insertAsSpoken {
                    InkHint(text: "⌥↵ as said") { model.send(.recover(.insertAsSpoken)) }
                        .padding(.leading, 8)
                }
            }
        }
        .animation(Motion.easeOut(0.16), value: model.label)
        .animation(Motion.morph(reduceMotion), value: model.meter == .gone)
        .padding(.horizontal, 14)
        .frame(minWidth: 132, minHeight: 36, maxHeight: 36)
        .clipped()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var isError: Bool {
        if case .failed = model.phase { return true }
        return false
    }

    private var accessibilityText: String {
        switch model.phase {
        case .listening: "Listening"
        case .transcribing, .compiling: model.label ?? "Compiling"
        case .failed(let f): "\(f.error.title). \(f.error.message)"
        default: model.label ?? ""
        }
    }
}

/// The yellow point. It breathes while compiling, flashes on insert and turns red on an error.
struct Point: View {
    let model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let failed = OverlayModel.Kind(model.phase) == .failed
        let dot = Circle().fill(failed ? Ink.danger : Ink.signal).frame(width: Hairpin.pointDiameter, height: Hairpin.pointDiameter)
            .animation(Motion.easeOut(SottoTokens.Duration.fast), value: failed)
        if reduceMotion {
            dot
        } else if OverlayModel.Kind(model.phase) == .compiling {
            dot.phaseAnimator([1.0, 1.35]) { content, scale in
                content.scaleEffect(scale)
            } animation: { _ in .easeInOut(duration: 0.45) }
        } else {
            dot.phaseAnimator([1.0, 1.8, 1.0], trigger: model.flashes) { content, scale in
                content
                    .scaleEffect(scale)
                    .shadow(color: scale > 1 ? Ink.glow : .clear, radius: scale > 1 ? 5 : 0)
            } animation: { _ in SottoTokens.Spring.pop }
        }
    }
}

/// The meter, drawn as the mark: bars stream into the point while listening and converge on release.
/// The timeline runs only while bars are moving.
struct HairpinMeter: View {
    let model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let meter = model.meter
        let ring = model.ring
        let tickAt = model.tickAt
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion || meter == .gone)) { context in
            Canvas { g, size in
                let bars: [Hairpin.Bar]
                var opacity = 0.92
                switch meter {
                case .gone:
                    return
                case _ where reduceMotion:
                    let still = Hairpin.still(levels: ring.levels)
                    bars = still.bars
                    opacity *= still.opacity
                case .flowing:
                    bars = Hairpin.flowing(levels: ring.levels, phase: context.date.timeIntervalSince(tickAt) * LevelRing.rate)
                case .converging(let since):
                    bars = Hairpin.converging(levels: ring.levels, phase: since.timeIntervalSince(tickAt) * LevelRing.rate,
                                              elapsed: context.date.timeIntervalSince(since))
                }
                let mid = size.height / 2
                for bar in bars {
                    if bar.armOpacity > 0 {
                        for y in [mid - bar.arm, mid + bar.arm] {
                            g.fill(Path(ellipseIn: CGRect(x: bar.x - 1, y: y - 1, width: 2, height: 2)), with: .color(Ink.white(bar.armOpacity)))
                        }
                    }
                    guard bar.height >= 0.4 else { continue }
                    let rect = CGRect(x: bar.x - Hairpin.barWidth / 2, y: mid - bar.height / 2, width: Hairpin.barWidth, height: bar.height)
                    g.fill(Path(roundedRect: rect, cornerRadius: Hairpin.barWidth / 2), with: .color(Ink.white(opacity * bar.opacity)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Live words above the pill: the last ~70 characters on their own capsule, older words fading out on the
/// left, new ones rising in.
struct LiveWordsCapsule: View {
    let model: OverlayModel

    var body: some View {
        let window = model.words
        HStack(spacing: 3.5) {
            ForEach(window.words) { word in
                Text(word.text)
                    .foregroundStyle(word.volatile ? Ink.secondary : Ink.body)
                    .transition(.opacity.combined(with: .offset(y: 3)))
            }
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .fixedSize()
        .animation(Motion.easeOut(0.12), value: window.words.last?.id)
        .frame(maxWidth: 536, alignment: .trailing)
        .clipped()
        .mask {
            if window.clipped {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 32)
                    Color.black
                }
            } else {
                Color.black
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background { InstrumentSurface(radius: 13) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.spoken + " " + model.volatileTail)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
