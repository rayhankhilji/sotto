import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A CSS-style timing curve, `cubic-bezier(x1, y1, x2, y2)` over `duration` seconds. Every curve here keeps y in
/// [0, 1]: nothing overshoots.
public struct TimingCurve: Sendable, Equatable {
    public var x1, y1, x2, y2: Double
    public var duration: Double

    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, duration: Double) {
        (self.x1, self.y1, self.x2, self.y2, self.duration) = (x1, y1, x2, y2, duration)
    }

    public static func linear(_ duration: Double) -> TimingCurve { TimingCurve(0, 0, 1, 1, duration: duration) }

    /// Progress 0…1 at `t` seconds from the start.
    public func progress(at t: Double) -> Double {
        guard duration > 0 else { return 1 }
        return CubicBezier.value(x1: x1, y1: y1, x2: x2, y2: y2, at: t / duration)
    }

    /// The first time progress reaches `fraction`, to the millisecond.
    public func time(toReach fraction: Double) -> Double {
        var t = 0.0
        while t < duration, progress(at: t) < fraction { t += 0.001 }
        return t
    }
}

/// The overlay's motion (design/app/motion/WILLOW-STUDY.md §1–§6, the user's 2026-12-17 call): a rounded
/// rectangle at the bottom centre of the screen that appears only while you talk. It stretches sideways from its
/// centre with its bottom edge fixed, contracts on release, collapses to a point and re-blooms as the card, and
/// folds away the same way. Timing curves only: no springs, no overshoot (the Confirm press is the one give).
public enum OverlayMotion {
    // MARK: Sizes

    /// The pill's height in every state, and the square it starts as.
    public static let height = 34.5
    public static let listeningWidth = 363.0
    public static let processingWidth = 96.0
    public static let cardWidth = 364.0
    public static let cardMinHeight = 331.0
    /// The pill's radius, held while it stretches (a rounded rectangle, not a capsule).
    public static let radius = 12.0
    public static let cardRadius = 22.4
    /// Between the shape's bottom edge and the bottom of the screen's visible frame (above the Dock).
    public static let bottomGap = 16.0

    // MARK: Press → listening

    /// Width 34.5 → 363, moving at full speed on the first frame.
    public static let expand = TimingCurve(0, 0, 0.3, 1, duration: 0.8)
    /// Opacity 0 → 1, half-way at about 60 ms.
    public static let appear = TimingCurve(0, 0, 0, 1, duration: 0.5)
    /// The pill's content waits this long, until the shape is about half its width.
    public static let contentDelay = 0.2
    /// The waveform slides in this far from the leading side while it fades in on `barsIn`.
    public static let barsSlide = 20.0
    public static let barsIn = TimingCurve(0, 0, 0, 1, duration: 0.3)
    /// The live words wipe in left to right behind a soft mask.
    public static let wordsWipe = TimingCurve(0, 0, 0.3, 1, duration: 0.6)

    // MARK: Release → processing

    /// Width 363 → 96: half-way at 38 ms. The words fade on the same curve.
    public static let release = TimingCurve(0, 0, 0, 1, duration: 0.3)
    /// The bars are flat (2 pt) this long after release.
    public static let flatten = 0.162
    /// The spinner fades in, linear, and turns three times a second.
    public static let spinnerIn = TimingCurve.linear(0.3)
    public static let spinnerTurnsPerSecond = 3.0

    // MARK: Processing → card

    /// The processing pill shrinks to a point at its bottom centre…
    public static let collapse = TimingCurve(0, 0, 0, 1, duration: 0.22)
    /// …and fades.
    public static let collapseFade = TimingCurve.linear(0.3)
    /// Then nothing is on screen for this long.
    public static let gap = 0.11
    /// The card starts as the processing pill's footprint (96 × 34.5, r 12), fades in…
    public static let cardIn = TimingCurve.linear(0.3)
    /// …and grows to its size, bottom fixed and centred: half-way at 250 ms.
    public static let cardGrow = TimingCurve(0.5, 0, 0, 1, duration: 0.8)
    /// The radius reaches 22.4 in the first 300 ms, long before the size settles.
    public static let cardRound = TimingCurve(0, 0, 0, 1, duration: 0.3)
    /// The card's content arrives this long after the card starts, fading in and scaling from `contentScale`.
    public static let cardContentDelay = 0.3
    public static let cardContent = TimingCurve(0, 0, 0.3, 1, duration: 0.5)
    public static let contentScale = 0.98

    // MARK: Confirm

    /// The press: down to 0.95, then up to 1.05, the opacity dipping to 80%.
    public static let pressDown = TimingCurve(0, 0, 0.3, 1, duration: 0.15)
    public static let pressUp = TimingCurve(0, 0, 0.3, 1, duration: 0.3)
    public static let pressScales = (down: 0.95, up: 1.05)
    public static let pressOpacity = 0.8

    // MARK: Dismiss

    /// The content fades and scales to 0.98.
    public static let contentOut = TimingCurve(0, 0, 0.3, 1, duration: 0.3)
    /// Then the card shrinks toward a 34.5 square at its bottom centre, the radius held (so it ends round)…
    public static let shrinkDelay = 0.14
    public static let shrink = TimingCurve(0.5, 0, 0, 1, duration: 0.8)
    /// …and fades out from 150 ms into the shrink, so it's gone long before the shrink's slow tail.
    public static let shrinkFadeDelay = 0.15
    public static let shrinkFade = TimingCurve.linear(0.3)

    // MARK: Derived

    /// From the result arriving to the card starting: the collapse and the gap.
    public static var cardStart: Double { collapse.duration + gap }
    /// From the result arriving to the card's content fully in.
    public static var cardReadable: Double { cardStart + cardContentDelay + cardContent.duration }
    /// From dismissing a card to nothing on screen.
    public static var cardGone: Double { shrinkDelay + shrinkFadeDelay + shrinkFade.duration }
    /// From a pill collapsing (inserted without a card, cancel) to nothing on screen.
    public static var pillGone: Double { max(collapse.duration, collapseFade.duration) }

    /// The tallest a card gets on a screen whose visible frame is `visibleHeight` tall.
    public static func cardMaxHeight(visibleHeight: Double) -> Double { min(520, visibleHeight * 0.6) }

    /// The card's height for content `content` tall: at least 331, at most `limit`.
    public static func cardHeight(content: Double, limit: Double) -> Double {
        min(max(cardMinHeight, content), max(cardMinHeight, limit))
    }

    /// The width while stretching from the square, `t` seconds after the press.
    public static func expandingWidth(at t: Double) -> Double {
        height + (listeningWidth - height) * expand.progress(at: t)
    }
}

/// The pill's waveform (WILLOW-STUDY §3): 15 bars, 1.72 wide on a 3.45 pitch, 2 to 13 tall, centred vertically,
/// following the voice's envelope bands with the outer bars hearing them a little late.
public enum PillWave {
    public static let bars = 15
    public static let barWidth = 1.72
    public static let pitch = 3.45
    public static let minHeight = 2.0
    public static let maxHeight = 13.0
    public static var width: Double { Double(bars - 1) * pitch + barWidth }
    /// Taller in the middle.
    public static let envelope: [Double] = (0..<15).map { i in
        let d = abs(Double(i) - 7) / 7
        return 0.35 + 0.65 * (1 - d * d)
    }

    /// Bar `i`'s height for the bands at `time`. `flat` (0…1) presses every bar toward 2 pt (release).
    public static func height(_ i: Int, bands: BandTrail, at time: Double, flat: Double = 0) -> Double {
        let lag = 0.02 * abs(Double(i) - 7)
        let body = bands.body.level(at: time - lag), onset = bands.onset.level(at: time - lag)
        let v = min(1, 0.9 * body + 1.6 * onset) * envelope[min(max(i, 0), bars - 1)]
        let open = (1 - min(max(flat, 0), 1)) * v
        return minHeight + (maxHeight - minHeight) * open
    }

    /// How flat the bars are `sinceRelease` seconds after release: 0 at release, 1 by `OverlayMotion.flatten`.
    public static func flatness(sinceRelease: Double) -> Double {
        min(max(sinceRelease / OverlayMotion.flatten, 0), 1)
    }
}
