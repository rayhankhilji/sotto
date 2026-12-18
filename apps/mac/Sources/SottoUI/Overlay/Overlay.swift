import SottoKit
import SwiftUI

/// The overlay panel's whole content: a fixed transparent canvas with the shape at its bottom centre, the bottom
/// edge `margin` above the panel's (WILLOW-STUDY §1). The panel never resizes; every shape change happens in here.
public struct OverlayRoot: View {
    let model: OverlayModel
    let onShape: (CGRect) -> Void

    /// The card (364 × up to 520) plus room around it.
    public static let size = CGSize(width: 560, height: 660)
    public static let margin: CGFloat = 48
    nonisolated static let space = "overlay"

    /// `onShape` reports the visible shape's bounds (top-left origin), so the panel hit-tests only it.
    public init(model: OverlayModel, onShape: @escaping (CGRect) -> Void = { _ in }) {
        self.model = model
        self.onShape = onShape
    }

    public var body: some View {
        Overlay(model: model, onShape: onShape)
            .padding(.bottom, Self.margin)
            .frame(width: Self.size.width, height: Self.size.height, alignment: .bottom)
            .coordinateSpace(.named(Self.space))
            .environment(\.colorScheme, .dark) // the overlay is dark in light mode too
    }
}

/// The pill and the card (WILLOW-STUDY §1–§6). Nothing shows until the talk key is down. The pill is a rounded
/// rectangle, radius 12 held while it stretches sideways from its centre with the bottom edge fixed; on release
/// it contracts to the processing pill. A card never morphs out of the pill: the pill collapses to a point, the
/// screen is empty for 110 ms, and the card blooms from the pill's footprint. Both share the glass fill.
public struct Overlay: View {
    let model: OverlayModel
    var onShape: (CGRect) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: OverlayModel, onShape: @escaping (CGRect) -> Void = { _ in }) {
        self.model = model
        self.onShape = onShape
    }

    static func isVisible(_ phase: DictationSession.Phase) -> Bool {
        switch phase {
        case .idle, .cancelled: false
        default: true
        }
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            switch model.stage {
            case .hidden: EmptyView()
            case .pill: PillShape(model: model).id(model.generation)
            case .card: CardShape(model: model).id(model.generation)
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OverlayRoot.space)) } action: { onShape($0) }
        .onChange(of: reduceMotion, initial: true) { _, reduce in model.reduceMotion = reduce }
    }
}

/// The pill: 34.5 tall in every state; 34.5 wide at the press, 363 listening, 96 processing. It shrinks to a point
/// at its bottom centre to go.
struct PillShape: View {
    let model: OverlayModel

    static func width(_ w: OverlayModel.PillWidth) -> CGFloat {
        switch w {
        case .square: OverlayMotion.height
        case .listening: OverlayMotion.listeningWidth
        case .processing: OverlayMotion.processingWidth
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OverlayMotion.radius, style: .continuous)
        PillContent(model: model)
            .frame(width: Self.width(model.pillWidth), height: OverlayMotion.height)
            .background(Ink.glass, in: shape)
            .clipShape(shape)
            .scaleEffect(model.pillCollapsed ? 0.01 : 1, anchor: .bottom)
            .opacity(model.pillVisible ? 1 : 0)
            .onAppear { model.pillAppeared() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.label ?? "Sotto")
    }
}

/// What the pill holds (WILLOW-STUDY §3–§4), and nothing else: no controls. Listening, the waveform at the leading
/// end and the live words after it; processing, the flat bars and a spinner. Everything arrives 200 ms after the
/// press: the waveform sliding in 20 pt from the leading side, the words wiping in left to right.
struct PillContent: View {
    let model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let pad: CGFloat = 14
    static let wordsGap: CGFloat = 10

    var body: some View {
        let listening = model.pillWidth != .processing
        let shown = model.pillContent
        HStack(spacing: 0) {
            PillWaveform(model: model)
                .frame(width: PillWave.width, height: OverlayMotion.height)
                .offset(x: shown || reduceMotion ? 0 : -OverlayMotion.barsSlide)
                .opacity(shown ? 1 : 0)
                .padding(.leading, Self.pad)
            ZStack(alignment: .leading) {
                LiveWords(text: model.liveWords, shown: shown && listening)
                    .opacity(listening ? 1 : 0)
                    .animation(Motion.overlay(OverlayMotion.release, reduceMotion), value: listening)
                Spinner()
                    .frame(width: 14, height: 14)
                    .opacity(listening ? 0 : 1)
                    .animation(Motion.overlay(OverlayMotion.spinnerIn, reduceMotion), value: listening)
                    .padding(.leading, 6)
            }
            .padding(.leading, Self.wordsGap)
            Spacer(minLength: 0)
        }
        // Laid out at the listening width from the start, so nothing re-wraps; the pill clips it.
        .frame(width: OverlayMotion.listeningWidth, height: OverlayMotion.height, alignment: .leading)
        .frame(width: PillShape.width(model.pillWidth), alignment: .leading)
    }
}

/// 15 bars on a 3.45 pitch following the voice (`PillWave`), flattening to 2 pt within 162 ms of release. The
/// timeline runs at display rate only while the pill listens or the bars are still settling.
struct PillWaveform: View {
    let model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let listening = OverlayModel.Kind(model.phase) == .listening
        TimelineView(.animation(minimumInterval: nil, paused: !listening && settled)) { context in
            frame(at: context.date)
        }
        .accessibilityHidden(true)
    }

    private var settled: Bool {
        Date.timeIntervalSinceReferenceDate - model.releasedAt > OverlayMotion.flatten
    }

    private func frame(at date: Date) -> Canvas<EmptyView> {
        let time = date.timeIntervalSinceReferenceDate
        let listening = OverlayModel.Kind(model.phase) == .listening
        let flat = listening ? 0 : PillWave.flatness(sinceRelease: time - model.releasedAt)
        let heights = (0..<PillWave.bars).map { PillWave.height($0, bands: model.bands, at: time, flat: flat) }
        return Canvas { g, size in Self.draw(heights, in: &g, size: size) }
    }

    nonisolated private static func draw(_ heights: [Double], in g: inout GraphicsContext, size: CGSize) {
        let w = CGFloat(PillWave.barWidth)
        for (i, h) in heights.enumerated() {
            let rect = CGRect(x: CGFloat(i) * CGFloat(PillWave.pitch), y: (size.height - CGFloat(h)) / 2, width: w, height: CGFloat(h))
            g.fill(Path(roundedRect: rect, cornerRadius: w / 2), with: .color(Ink.white(0.9)))
        }
    }
}

/// The live words, one line read left to right, newest at the end. They wipe in left to right behind a soft mask
/// over 600 ms, and their right end fades out at the pill's edge instead of clipping hard.
struct LiveWords: View {
    let text: String
    let shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static var width: CGFloat {
        OverlayMotion.listeningWidth - PillContent.pad - CGFloat(PillWave.width) - PillContent.wordsGap - PillContent.pad
    }

    static let edgeFade: CGFloat = 28

    var body: some View {
        let edge = Self.edgeFade / Self.width
        Text(verbatim: text)
            .font(OverlayType.support)
            .foregroundStyle(Ink.transcript)
            .lineLimit(1)
            .fixedSize()
            // Short, the words sit at the start; longer than the lane, the newest stay in view and older ones run
            // out under the leading edge.
            .frame(minWidth: Self.width, alignment: .leading)
            .frame(width: Self.width, height: OverlayMotion.height, alignment: .trailing)
            .clipped()
            .mask {
                LinearGradient(stops: [.init(color: Ink.mask, location: 0), .init(color: Ink.mask, location: 1 - edge),
                                       .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
            }
            .mask(alignment: .leading) {
                // The wipe: a soft-edged band sweeping left to right.
                LinearGradient(stops: [.init(color: Ink.mask, location: 0), .init(color: Ink.mask, location: 0.85),
                                       .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: shown ? Self.width * 1.2 : 0)
                    .animation(Motion.overlay(OverlayMotion.wordsWipe, reduceMotion), value: shown)
            }
            .accessibilityHidden(true)
    }
}

/// The processing spinner: an open ring turning three times a second, linear.
struct Spinner: View {
    var color = Ink.white(0.9)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { context in
            let turns = context.date.timeIntervalSinceReferenceDate * OverlayMotion.spinnerTurnsPerSecond
            Circle()
                .trim(from: 0, to: 0.72)
                .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .rotationEffect(.degrees((turns - turns.rounded(.down)) * 360))
        }
        .accessibilityHidden(true)
    }
}

/// The card: it starts as the processing pill's footprint (96 × 34.5, r 12), fades in and grows to 364 wide and
/// its height (at least 331), bottom fixed and centred, its radius reaching 22.4 in the first 300 ms. The content
/// is laid out at the card's width from the start and arrives 300 ms in, fading and scaling from 0.98. Going, the
/// content leaves first, then the card shrinks toward a 34.5 square at its bottom centre and fades.
struct CardShape: View {
    let model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let height = OverlayMotion.cardHeight(content: model.cardContentHeight, limit: model.maxCardHeight)
        let size: CGSize = if let frozen = model.foldingFrame {
            frozen.size
        } else if model.cardShrunk {
            CGSize(width: OverlayMotion.height, height: OverlayMotion.height)
        } else if model.cardGrown {
            CGSize(width: OverlayMotion.cardWidth, height: height)
        } else {
            CGSize(width: OverlayMotion.processingWidth, height: OverlayMotion.height)
        }
        let radius = model.cardRounded || model.cardShrunk ? OverlayMotion.cardRadius : OverlayMotion.radius
        let opacity = model.foldingFrame?.opacity ?? (model.cardVisible ? 1 : 0)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let contentIn = model.cardContent && !model.cardLeaving
        content
            .frame(width: OverlayMotion.cardWidth)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.cardContentHeight = $0 }
            .opacity(contentIn ? 1 : 0)
            .scaleEffect(contentIn ? 1 : OverlayMotion.contentScale)
            .frame(width: size.width, height: size.height, alignment: .top)
            .background(Ink.glass, in: shape)
            .clipShape(shape)
            .contentShape(shape)
            .opacity(opacity)
            .animation(Motion.overlay(OverlayMotion.cardGrow, reduceMotion), value: height)
            .onAppear { model.cardAppeared() }
    }

    @ViewBuilder private var content: some View {
        switch model.cardPhase {
        // One branch for the preview and the result, so the card keeps its views (and their measured heights)
        // and only the text changes.
        case .ready, .compiling: ReadyCard(model: model, ready: model.cardPhase.ready)
        case .question(let a): QuestionCard(model: model, question: a.question)
        case .failed(let f): ErrorCard(model: model, failure: f)
        default: EmptyView()
        }
    }
}

extension DictationSession.Phase {
    /// The card's prompt once the result is in; nil while the card shows a preview.
    var ready: DictationSession.Ready? {
        if case .ready(let r) = self { return r }
        return nil
    }
}

extension OverlayModel {
    /// The recogniser's live words while listening, for the pill.
    var liveWords: String {
        guard case .listening(let l) = phase else { return "" }
        return l.partial.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
