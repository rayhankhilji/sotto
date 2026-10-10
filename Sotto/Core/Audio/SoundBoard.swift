import AppKit

/// Sotto's sound cues: soft, dampened taps, like a felt mallet on wood. Synthesised once at launch
/// (no files, no latency), dry and low so they're felt more than heard. Only the moments that matter
/// make a sound: listening starts, listening stops, hands-free locks. Nothing chirps when text lands.
@MainActor
enum SoundBoard {
    enum Cue: CaseIterable { case start, stop, lock, done, cancel, error }

    private static var sounds: [Cue: NSSound] = [:]

    static func prepare() {
        guard sounds.isEmpty else { return }
        for cue in Cue.allCases {
            let samples = Synth.render(cue)
            if !samples.isEmpty, let s = NSSound(data: Synth.wav(samples)) { sounds[cue] = s }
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
        case .start, .lock: 0.16
        case .stop: 0.13
        case .cancel: 0.10
        case .done, .error: 0
        }
    }
}

/// Tiny synth.
enum Synth {
    static let rate = 48_000.0

    static func render(_ cue: SoundBoard.Cue) -> [Float] {
        var out: [Float]
        switch cue {
        case .start:
            out = mix(length: 0.16, [(0, tap(560, gain: 1))])
        case .stop:
            out = mix(length: 0.16, [(0, tap(420, gain: 1))])
        case .lock:
            out = mix(length: 0.24, [(0, tap(560, gain: 0.9)), (0.075, tap(700, gain: 0.7))])
        case .cancel:
            out = mix(length: 0.16, [(0, tap(320, gain: 1))])
        case .done, .error:
            return []
        }
        out = room(out, wet: 0.05)
        normalize(&out, peak: 0.5)
        return out
    }

    /// A muted wooden tap: a short sine body that decays in ~25 ms, a soft sub-octave thump, and a tiny
    /// low-passed click for the attack. No bright overtones, so it never sounds electronic.
    static func tap(_ f: Double, gain: Double) -> [Float] {
        let n = Int(0.12 * rate)
        var out = [Float](repeating: 0, count: n)
        var noiseLP: Double = 0
        var seed: UInt32 = 0x9E3779B9
        for i in 0..<n {
            let t = Double(i) / rate
            let attack = min(1, t / 0.0015)
            let pitch = f * (1 + 0.06 * exp(-t / 0.004)) // a hint of pitch drop, like a struck object
            var v = sin(2 * .pi * pitch * t) * exp(-t / 0.026)
            v += 0.35 * sin(2 * .pi * f * 0.5 * t) * exp(-t / 0.02)
            seed = seed &* 1664525 &+ 1013904223
            let white = Double(seed) / Double(UInt32.max) * 2 - 1
            noiseLP += (white - noiseLP) * 0.18
            v += 0.25 * noiseLP * exp(-t / 0.0025)
            out[i] = Float(v * attack * gain)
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
