import AppKit

/// Sotto's sound cues, synthesised once at launch (no files, no latency): kalimba-like plucks and water-drop
/// "bloops" with a touch of room. Pitched in E major so every cue sounds like part of the same instrument.
@MainActor
enum SoundBoard {
    enum Cue: CaseIterable { case start, stop, lock, done, cancel, error }

    private static var sounds: [Cue: NSSound] = [:]

    static func prepare() {
        guard sounds.isEmpty else { return }
        for cue in Cue.allCases {
            if let s = NSSound(data: Synth.wav(Synth.render(cue))) { sounds[cue] = s }
        }
    }

    static func play(_ cue: Cue, enabled: Bool) {
        guard enabled else { return }
        prepare()
        guard let s = sounds[cue] else { return }
        if s.isPlaying { s.stop() }
        s.volume = volume(cue)
        s.play()
    }

    private static func volume(_ cue: Cue) -> Float {
        switch cue {
        case .start, .lock: 0.42
        case .stop: 0.38
        case .done: 0.24
        case .cancel, .error: 0.34
        }
    }
}

/// Tiny additive synth.
enum Synth {
    static let rate = 48_000.0

    // Notes (Hz).
    static let e5 = 659.26, gs5 = 830.61, b5 = 987.77, e6 = 1318.5, gs6 = 1661.2, b6 = 1975.5, e7 = 2637.0
    static let a4 = 440.0, fs4 = 369.99

    static func render(_ cue: SoundBoard.Cue) -> [Float] {
        var out: [Float]
        switch cue {
        case .start:
            // A water-drop pop that rises into a bright pluck: "I'm listening".
            out = mix(length: 0.42, [
                (0.000, bloop(from: 420, to: 980, duration: 0.09, gain: 0.9)),
                (0.045, pluck(e6, duration: 0.35, gain: 0.55)),
                (0.045, pluck(b6, duration: 0.18, gain: 0.12)),
            ])
        case .stop:
            // Two notes falling to rest: "got it".
            out = mix(length: 0.45, [
                (0.000, pluck(b5, duration: 0.25, gain: 0.6)),
                (0.070, pluck(e5, duration: 0.38, gain: 0.75)),
            ])
        case .lock:
            // Rising arpeggio that clicks into place: hands-free is on.
            out = mix(length: 0.55, [
                (0.000, pluck(e5, duration: 0.3, gain: 0.5)),
                (0.055, pluck(gs5, duration: 0.3, gain: 0.5)),
                (0.110, pluck(b5, duration: 0.32, gain: 0.55)),
                (0.165, pluck(e6, duration: 0.4, gain: 0.6)),
                (0.165, bloop(from: 1800, to: 2600, duration: 0.04, gain: 0.18)),
            ])
        case .done:
            // A soft sparkle as your words land.
            out = mix(length: 0.38, [
                (0.000, pluck(gs6, duration: 0.22, gain: 0.35)),
                (0.040, pluck(e7, duration: 0.3, gain: 0.3)),
            ])
        case .cancel:
            // The drop falls back down.
            out = mix(length: 0.3, [
                (0.000, bloop(from: 760, to: 300, duration: 0.14, gain: 0.85)),
            ])
        case .error:
            out = mix(length: 0.4, [
                (0.000, pluck(a4, duration: 0.2, gain: 0.7, bright: 0.3)),
                (0.090, pluck(fs4, duration: 0.28, gain: 0.7, bright: 0.3)),
            ])
        }
        out = room(out)
        normalize(&out, peak: 0.6)
        return out
    }

    /// Kalimba/marimba-style pluck: a fundamental plus fast-decaying inharmonic overtones and a soft attack.
    static func pluck(_ f: Double, duration: Double, gain: Double, bright: Double = 1) -> [Float] {
        let n = Int(duration * rate)
        var out = [Float](repeating: 0, count: n)
        let tau = duration / 4.2
        for i in 0..<n {
            let t = Double(i) / rate
            let attack = min(1, t / 0.0025)
            var v = sin(2 * .pi * f * t) * exp(-t / tau)
            v += 0.28 * bright * sin(2 * .pi * f * 4.0 * t) * exp(-t / (tau * 0.22))
            v += 0.10 * bright * sin(2 * .pi * f * 6.27 * t) * exp(-t / (tau * 0.12))
            v += 0.05 * sin(2 * .pi * f * 0.5 * t) * exp(-t / (tau * 1.4)) // warmth
            out[i] = Float(v * attack * gain)
        }
        fadeTail(&out)
        return out
    }

    /// A water-drop: a sine whose pitch glides exponentially, with a quick decay.
    static func bloop(from f0: Double, to f1: Double, duration: Double, gain: Double) -> [Float] {
        let n = Int((duration + 0.06) * rate)
        var out = [Float](repeating: 0, count: n)
        var phase = 0.0
        for i in 0..<n {
            let t = Double(i) / rate
            let k = min(1, t / duration)
            let f = f0 * pow(f1 / f0, 1 - pow(1 - k, 2.2))
            phase += 2 * .pi * f / rate
            let attack = min(1, t / 0.004)
            let env = exp(-t / (duration * 0.55))
            out[i] = Float(sin(phase) * attack * env * gain)
        }
        fadeTail(&out)
        return out
    }

    static func mix(length: Double, _ parts: [(Double, [Float])]) -> [Float] {
        var out = [Float](repeating: 0, count: Int(length * rate))
        for (offset, part) in parts {
            let start = Int(offset * rate)
            for (j, v) in part.enumerated() where start + j < out.count { out[start + j] += v }
        }
        return out
    }

    /// A small, soft room: a few feedback combs into an allpass, mixed in lightly.
    static func room(_ dry: [Float], wet: Float = 0.16) -> [Float] {
        let tail = Int(0.18 * rate)
        var input = dry + [Float](repeating: 0, count: tail)
        var acc = [Float](repeating: 0, count: input.count)
        for (delayMs, fb) in [(23.3, 0.62), (29.7, 0.58), (37.1, 0.54), (41.9, 0.5)] as [(Double, Float)] {
            let d = Int(delayMs / 1000 * rate)
            var buf = [Float](repeating: 0, count: input.count)
            var lp: Float = 0
            for i in 0..<input.count {
                let back = i >= d ? buf[i - d] : 0
                lp = lp * 0.35 + back * 0.65 // damping
                buf[i] = input[i] + lp * fb
                acc[i] += buf[i] * 0.25
            }
        }
        let ad = Int(0.005 * rate)
        var ap = [Float](repeating: 0, count: acc.count)
        for i in 0..<acc.count {
            let x = acc[i], delayed = i >= ad ? ap[i - ad] : 0
            ap[i] = x + delayed * 0.5
            acc[i] = delayed - ap[i] * 0.5
        }
        for i in 0..<input.count { input[i] = input[i] + acc[i] * wet }
        fadeTail(&input)
        return input
    }

    static func fadeTail(_ s: inout [Float], seconds: Double = 0.012) {
        let n = min(s.count, Int(seconds * rate))
        for i in 0..<n { s[s.count - 1 - i] *= Float(i) / Float(n) }
    }

    static func normalize(_ s: inout [Float], peak: Float) {
        let m = s.reduce(0) { max($0, abs($1)) }
        guard m > 0 else { return }
        let g = peak / m
        for i in s.indices { s[i] *= g }
    }

    static func wav(_ samples: [Float]) -> Data {
        var d = Data(capacity: 44 + samples.count * 2)
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let r = UInt32(rate), bytes = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
        d.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(r); u32(r * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        let pcm = samples.map { Int16(max(-1, min(1, $0)) * 32767) }
        pcm.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }
}
