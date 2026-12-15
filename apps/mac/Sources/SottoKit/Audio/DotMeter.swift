import Foundation

/// The pill's meter (SPEC §3.2, tuned): eight 2.5 pt dots, 5 pt apart, each a capsule whose width grows
/// with the voice under a centre-weighted envelope. Pure numbers; the overlay draws them in a `Canvas`.
public enum DotMeter {
    public static let dots = 8
    public static let dotSize = 2.5
    public static let pitch = 5.0
    /// How much wider than `dotSize` a dot gets at full voice and full envelope.
    public static let grow = 6.0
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

    /// Each dot's level while listening. Dot `i` hears the voice `0.035·|i − 3.5|` s late and rides a slow
    /// per-dot phase, so the column ripples like liquid instead of pumping in sync. No ripple: plain level.
    public static func levels(_ trail: LevelTrail, at time: Double, ripple: Bool = true) -> [Double] {
        (0..<dots).map { i in
            guard ripple else { return trail.level(at: time) }
            let lag = 0.035 * abs(Double(i) - 3.5)
            return trail.level(at: time - lag) * (0.86 + 0.14 * sin(2 * .pi * (1.6 * time + 0.37 * Double(i))))
        }
    }

    /// Where dot `i`'s width heads for a level, and its opacity (boosted so quiet speech still reads).
    public static func target(_ i: Int, level: Double) -> Dot {
        let v = min(max(level, 0), 1) * envelope[i]
        return Dot(width: dotSize + grow * v, opacity: 0.45 + 0.55 * min(1, 1.6 * v))
    }

    /// Compiling: the dots stop following the voice and a brightness wave runs top to bottom (1.1 s loop,
    /// 90 ms between dots). `elapsed` counts from release.
    public static func compiling(elapsed: Double) -> [Dot] {
        (0..<dots).map { i in
            let phase = (elapsed - 0.09 * Double(i)) / 1.1
            let wave = 0.5 - 0.5 * cos(2 * .pi * (phase - phase.rounded(.down)))
            return Dot(width: dotSize, opacity: 0.35 + 0.65 * pow(wave, 1.6))
        }
    }

    /// The rim's rotation in turns: one turn per 5 s, twice as fast while compiling.
    public static func rimTurns(time: Double, compiling: Bool) -> Double {
        let turns = time / 5 * (compiling ? 2 : 1)
        return turns - turns.rounded(.down)
    }

    /// Where the rim's opacity heads: 0.35 at silence up to 1 with the loudest dot; 0.6 while compiling and,
    /// under Reduce Motion, always.
    public static func rimTarget(peak: Double, compiling: Bool, reduceMotion: Bool) -> Double {
        compiling || reduceMotion ? 0.6 : 0.35 + 0.65 * min(1, 1.15 * max(peak, 0))
    }
}

/// The last fraction of a second of smoothed level, so each dot can read the voice a little late.
public struct LevelTrail: Sendable, Equatable {
    private var samples: [(time: Double, level: Double)] = []
    /// Longer than the outermost dot's 0.12 s lag.
    public static let span = 0.25

    public init() {}

    public mutating func push(_ level: Double, at time: Double) {
        samples.append((time, level))
        if let cut = samples.firstIndex(where: { $0.time >= time - Self.span }), cut > 0 { samples.removeFirst(cut - 1) }
    }

    /// The level at `time`, interpolated between samples and held at either end.
    public func level(at time: Double) -> Double {
        guard let first = samples.first, let last = samples.last else { return 0 }
        if time <= first.time { return first.level }
        if time >= last.time { return last.level }
        let j = samples.firstIndex { $0.time >= time } ?? samples.count - 1
        let a = samples[j - 1], b = samples[j]
        return a.level + (b.level - a.level) * (time - a.time) / max(b.time - a.time, 1e-9)
    }

    public static func == (a: LevelTrail, b: LevelTrail) -> Bool {
        a.samples.elementsEqual(b.samples) { $0.time == $1.time && $0.level == $1.level }
    }
}

/// A damped spring in SwiftUI's terms (response, damping fraction), stepped by hand so per-frame values
/// (dot widths, the rim's opacity) can chase moving targets without a SwiftUI animation each.
public struct SpringValue: Sendable, Equatable {
    public private(set) var value: Double
    private var velocity = 0.0
    let response: Double
    let damping: Double

    public init(_ value: Double, response: Double, damping: Double) {
        self.value = value
        self.response = response
        self.damping = damping
    }

    public mutating func step(to target: Double, dt: Double) {
        let omega = 2 * .pi / response
        var left = min(max(dt, 0), 0.1)
        while left > 0 {
            let h = min(left, 1.0 / 240)
            velocity += (-omega * omega * (value - target) - 2 * damping * omega * velocity) * h
            value += velocity * h
            left -= h
        }
    }

    public mutating func snap(to v: Double) {
        value = v
        velocity = 0
    }
}

/// The pill's per-frame meter state: dot widths on their own springs (response 0.2, damping 0.5, a small
/// wobble) and the rim's opacity on `settle`. The dot column and the rim both read it; `advance` is
/// idempotent per timestamp, so two timelines can drive it.
public final class PillMeter {
    public enum Mode: Equatable {
        case idle, listening, compiling(since: Double)
    }

    public private(set) var dots = DotMeter.silent
    public private(set) var rimOpacity = 0.0
    private var widths = Array(repeating: SpringValue(DotMeter.dotSize, response: 0.2, damping: 0.5), count: DotMeter.dots)
    private var rim = SpringValue(0, response: 0.3, damping: 0.88)
    private var last: Double?

    public init() {}

    public func advance(to time: Double, mode: Mode, trail: LevelTrail, reduceMotion: Bool) {
        guard time != last else { return }
        let dt = last.map { min(max(time - $0, 0), 0.1) } ?? 0
        // The first frame lands on its targets (a snapshot, or arming at silence, which changes nothing).
        let snap = reduceMotion || last == nil
        last = time
        switch mode {
        case .idle:
            for i in widths.indices { widths[i].snap(to: DotMeter.dotSize) }
            dots = DotMeter.silent
            rim.step(to: 0, dt: dt)
        case .listening:
            let levels = DotMeter.levels(trail, at: time, ripple: !reduceMotion)
            dots = levels.enumerated().map { i, l in
                let target = DotMeter.target(i, level: l)
                if snap { widths[i].snap(to: target.width) } else { widths[i].step(to: target.width, dt: dt) }
                return DotMeter.Dot(width: max(DotMeter.dotSize, widths[i].value), opacity: target.opacity)
            }
            let goal = DotMeter.rimTarget(peak: levels.max() ?? 0, compiling: false, reduceMotion: reduceMotion)
            if snap { rim.snap(to: goal) } else { rim.step(to: goal, dt: dt) }
        case .compiling(let since):
            for i in widths.indices { widths[i].step(to: DotMeter.dotSize, dt: dt) }
            dots = reduceMotion ? DotMeter.silent.map { DotMeter.Dot(width: $0.width, opacity: 0.6) } : DotMeter.compiling(elapsed: time - since)
            rim.step(to: 0.6, dt: dt)
        }
        rimOpacity = min(max(rim.value, 0), 1)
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
