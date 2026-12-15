import Foundation

/// The pill's meter (DIRECTION-v3 §1): eight dots in a column, each a capsule whose width grows with the
/// voice under a centre-weighted envelope. Pure geometry; the overlay draws it in a `Canvas`.
public enum DotMeter {
    public static let dots = 8
    public static let dotSize = 3.0
    public static let pitch = 6.0
    /// How much wider than `dotSize` a dot gets at full voice and full envelope.
    public static let grow = 11.0
    public static let envelope: [Double] = [0.45, 0.65, 0.85, 1, 1, 0.85, 0.65, 0.45]
    public static var height: Double { Double(dots - 1) * pitch + dotSize }

    public struct Dot: Sendable, Equatable {
        public var width: Double
        public var opacity: Double

        public init(width: Double, opacity: Double) {
            self.width = width
            self.opacity = opacity
        }
    }

    public static let silent = Array(repeating: Dot(width: dotSize, opacity: 0.45), count: dots)

    /// While listening. `level` is the smoothed level (0...1); `time` (seconds) drives a small per-dot
    /// phase offset, so the column ripples like liquid instead of pumping in sync.
    public static func listening(level: Double, time: Double) -> [Dot] {
        let l = min(max(level, 0), 1)
        return (0..<dots).map { i in
            let ripple = 1 + 0.18 * sin(2 * .pi * 1.6 * time - Double(i) * 0.7)
            let v = min(l * ripple, 1) * envelope[i]
            return Dot(width: dotSize + grow * v, opacity: 0.45 + 0.55 * v)
        }
    }

    /// Compiling: the dots stop following the voice; a soft brightness wave runs top to bottom (1.1 s loop,
    /// each dot 0.35 → 1, 90 ms apart).
    public static func compiling(time: Double) -> [Dot] {
        (0..<dots).map { i in
            let phase = (time - Double(i) * 0.09) / 1.1
            let wave = 0.5 - 0.5 * cos(2 * .pi * (phase - phase.rounded(.down)))
            return Dot(width: dotSize, opacity: 0.35 + 0.65 * wave)
        }
    }

    /// The rim's rotation in turns: one turn per 5 s, twice as fast while compiling.
    public static func rimTurns(time: Double, compiling: Bool) -> Double {
        let turns = time / 5 * (compiling ? 2 : 1)
        return turns - turns.rounded(.down)
    }

    /// The rim's opacity: 0.35 at silence, 1 at speech; 0.6 while compiling.
    public static func rimOpacity(level: Double, compiling: Bool) -> Double {
        compiling ? 0.6 : 0.35 + 0.65 * min(max(level, 0), 1)
    }
}

/// Every level of the last utterance at the meter's 30 Hz, so an error card can draw what was recorded.
public struct Recording: Sendable, Equatable {
    public static let rate = 30.0
    /// Two minutes; older samples drop off the front.
    public static let capacity = 3600
    public private(set) var levels: [Double] = []

    public init() {}

    public mutating func push(_ level: Double) {
        if levels.count == Self.capacity { levels.removeFirst() }
        levels.append(min(max(level, 0), 1))
    }

    /// `count` values, each the loudest level in its slice of the recording. Empty when nothing was recorded.
    public func waveform(_ count: Int) -> [Double] {
        guard !levels.isEmpty, count > 0 else { return [] }
        return (0..<count).map { i in
            let lo = i * levels.count / count
            let hi = max(lo + 1, (i + 1) * levels.count / count)
            return levels[lo..<min(hi, levels.count)].max() ?? 0
        }
    }
}
