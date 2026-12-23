import Foundation

/// The pill's meter (DIRECTION-v3 §15): eight bars stacked in the 40 pt pill, each stretching symmetrically
/// from the centre on its own critically damped spring. Targets come from the voice's envelope bands (not raw
/// RMS), with a wave travelling between neighbours, and a slow breath at silence so bars never sit dead or
/// snap to zero. Pure numbers; the overlay draws them in a `Canvas`.
public enum BarMeter {
    public static let bars = 8
    public static let thickness = 2.5
    public static let pitch = 5.0
    /// The width at rest, and how much wider a bar gets at full voice and full envelope.
    public static let rest = 2.5
    public static let grow = 11.0
    public static let envelope: [Double] = [0.42, 0.62, 0.84, 1, 1, 0.84, 0.62, 0.42]
    public static var height: Double { Double(bars - 1) * pitch + thickness }

    public struct Bar: Sendable, Equatable {
        public var width: Double
        public var opacity: Double

        public init(width: Double, opacity: Double) {
            self.width = width
            self.opacity = opacity
        }
    }

    public static let silent = Array(repeating: Bar(width: rest, opacity: 0.45), count: bars)

    /// Bar `i`'s drive (0...1) while listening. It hears the bands `0.03·|i − 3.5|` s late, so a syllable
    /// travels out from the middle; onsets add a kick on top of the body; a small wave runs down the column
    /// with the voice; at silence the column breathes (a 2.8 s swell, phased per bar).
    public static func drive(_ i: Int, bands: BandTrail, at time: Double, motion: Bool = true) -> Double {
        let lag = motion ? 0.03 * abs(Double(i) - 3.5) : 0
        let body = bands.body.level(at: time - lag), onset = bands.onset.level(at: time - lag)
        var v = min(1, 0.9 * body + 1.6 * onset) * envelope[i]
        guard motion else { return v }
        v *= 0.9 + 0.1 * sin(2 * .pi * (1.3 * time - 0.18 * Double(i)))
        let breath = 0.05 + 0.05 * (0.5 + 0.5 * sin(2 * .pi * (time / 2.8 - 0.09 * Double(i))))
        return max(v, breath * envelope[i])
    }

    /// Where a bar heads for a drive, and its opacity (boosted so quiet speech still reads).
    public static func target(_ i: Int, drive: Double) -> Bar {
        let v = min(max(drive, 0), 1)
        return Bar(width: rest + grow * v, opacity: 0.45 + 0.55 * min(1, 1.8 * v))
    }

    /// Compiling: the bars stop following the voice and a swell travels top to bottom (1.1 s loop, 90 ms
    /// between bars). `elapsed` counts from release.
    public static func compiling(_ i: Int, elapsed: Double) -> Double {
        let phase = (elapsed - 0.09 * Double(i)) / 1.1
        let wave = 0.5 - 0.5 * cos(2 * .pi * (phase - phase.rounded(.down)))
        return 0.04 + 0.22 * pow(wave, 1.6)
    }

    /// The rim's rotation in turns: one turn per 5 s, twice as fast while compiling.
    public static func rimTurns(time: Double, compiling: Bool) -> Double {
        let turns = time / 5 * (compiling ? 2 : 1)
        return turns - turns.rounded(.down)
    }

    /// Where the rim's opacity heads: 0.35 at silence up to 1 with the loudest bar; 0.6 while compiling and,
    /// under Reduce Motion, always.
    public static func rimTarget(peak: Double, compiling: Bool, reduceMotion: Bool) -> Double {
        compiling || reduceMotion ? 0.6 : 0.35 + 0.65 * min(1, 1.15 * max(peak, 0))
    }
}

/// Two envelope followers on the voice level: `body`, slow (90 ms attack, 350 ms release), the phrase; and
/// `onset`, how far a fast one (12 ms, 80 ms) runs ahead of it, the syllables. A cheap band split by time
/// scale that needs only the level the audio tap already measures.
public struct EnvelopeBands: Sendable, Equatable {
    private var fast = LevelSmoother(attack: 0.012, release: 0.08)
    private var slow = LevelSmoother(attack: 0.09, release: 0.35)

    public init() {}

    public var body: Double { slow.value }
    public var onset: Double { max(0, fast.value - slow.value) }

    public mutating func push(_ level: Double, dt: Double) {
        _ = fast.step(toward: level, dt: dt)
        _ = slow.step(toward: level, dt: dt)
    }
}

/// The last quarter second of both bands, so each bar can hear them a little late.
public struct BandTrail: Sendable, Equatable {
    public private(set) var body = LevelTrail()
    public private(set) var onset = LevelTrail()

    public init() {}

    public mutating func push(_ bands: EnvelopeBands, at time: Double) {
        body.push(bands.body, at: time)
        onset.push(bands.onset, at: time)
    }
}

/// The last fraction of a second of a level, so each bar can read the voice a little late.
public struct LevelTrail: Sendable, Equatable {
    private var samples: [(time: Double, level: Double)] = []
    /// Longer than the outermost bar's 0.105 s lag.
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
/// (bar widths, the rim's opacity) can chase moving targets without a SwiftUI animation each.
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

/// The pill's per-frame meter state: bar widths on critically damped springs (response 0.14) and the rim's
/// opacity on `settle`. The bars and the rim both read it; `advance` is idempotent per timestamp, so two
/// timelines can drive it.
public final class PillMeter {
    public enum Mode: Equatable {
        case idle, listening, compiling(since: Double)
    }

    public private(set) var bars = BarMeter.silent
    public private(set) var rimOpacity = 0.0
    private var drives = Array(repeating: SpringValue(0, response: 0.14, damping: 1), count: BarMeter.bars)
    private var rim = SpringValue(0, response: 0.3, damping: 0.88)
    private var last: Double?

    public init() {}

    public func advance(to time: Double, mode: Mode, bands: BandTrail, reduceMotion: Bool) {
        guard time != last else { return }
        let dt = last.map { min(max(time - $0, 0), 0.1) } ?? 0
        // The first frame lands on its targets (a snapshot, or arming at silence, which changes nothing).
        let snap = reduceMotion || last == nil
        last = time
        let goals: [Double] = switch mode {
        case .idle: Array(repeating: 0, count: BarMeter.bars)
        case .listening: (0..<BarMeter.bars).map { BarMeter.drive($0, bands: bands, at: time, motion: !reduceMotion) }
        case .compiling(let since): (0..<BarMeter.bars).map { reduceMotion ? 0.1 : BarMeter.compiling($0, elapsed: time - since) }
        }
        for i in drives.indices {
            if snap { drives[i].snap(to: goals[i]) } else { drives[i].step(to: goals[i], dt: dt) }
        }
        bars = drives.indices.map { BarMeter.target($0, drive: drives[$0].value) }
        let peak = goals.max() ?? 0
        let goal: Double = switch mode {
        case .idle: 0
        case .listening: BarMeter.rimTarget(peak: peak, compiling: false, reduceMotion: reduceMotion)
        case .compiling: 0.6
        }
        if snap && mode != .idle { rim.snap(to: goal) } else { rim.step(to: goal, dt: dt) }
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
