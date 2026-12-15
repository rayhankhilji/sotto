import Foundation

public enum AudioMath {
    /// RMS → perceptual 0…1 on a dB scale with a -50 dB floor, for the level meter.
    public static func level(_ samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        let rms = (sum / Float(samples.count)).squareRoot()
        let db = 20 * log10(max(rms, 1e-6))
        return max(0, min(1, (db + 50) / 42))
    }

    public static func level(_ samples: [Float]) -> Float {
        samples.withUnsafeBufferPointer { level($0) }
    }

    /// True when a clip has no speech-loud window at all (an accidental press). 100 ms windows.
    public static func isSilent(_ samples: [Float], sampleRate: Double) -> Bool {
        let window = max(1, Int(sampleRate / 10))
        guard samples.count >= window else { return true }
        var i = 0
        while i + window <= samples.count {
            var sum: Float = 0
            for j in i..<(i + window) { sum += samples[j] * samples[j] }
            if (sum / Float(window)).squareRoot() >= 0.006 { return false }
            i += window
        }
        return true
    }

    /// 16-bit PCM mono WAV, for provider transcription (`transcribe.run`).
    public static func wav(_ samples: [Float], sampleRate: Int) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let dataBytes = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        d.reserveCapacity(d.count + samples.count * 2)
        for s in samples {
            let v = Int16(max(-1, min(1, s)) * Float(Int16.max))
            withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) }
        }
        return d
    }
}

/// Where the `sotto` daemon binary is. Pure: the file check is injected.
public enum DaemonLocator {
    /// Candidates in order: an explicit override (development), the copy inside the app bundle, then a
    /// `sotto` on PATH (a developer running the app from `swift run` with the CLI installed).
    public static func candidates(bundleURL: URL?, environment: [String: String]) -> [URL] {
        var out: [URL] = []
        if let override = environment["SOTTO_DAEMON_PATH"], !override.isEmpty { out.append(URL(fileURLWithPath: override)) }
        if let bundleURL { out.append(bundleURL.appendingPathComponent("Contents/Helpers/sotto")) }
        for dir in (environment["PATH"] ?? "").split(separator: ":") where !dir.isEmpty {
            out.append(URL(fileURLWithPath: String(dir)).appendingPathComponent("sotto"))
        }
        return out
    }

    public static func locate(bundleURL: URL?, environment: [String: String],
                              isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) throws -> URL {
        let all = candidates(bundleURL: bundleURL, environment: environment)
        guard let hit = all.first(where: { isExecutable($0.path) }) else {
            throw DaemonError.notFound(searched: all.map(\.path))
        }
        return hit
    }
}

/// The daemon's environment. An app launched from Finder or at login gets launchd's PATH
/// (/usr/bin:/bin:/usr/sbin:/sbin), so the daemon's `gh` and Homebrew `git` would never be found; add the
/// Homebrew prefixes (Apple silicon, then Intel) when they're missing.
public enum DaemonEnvironment {
    static let extraPaths = ["/opt/homebrew/bin", "/usr/local/bin"]

    public static func make(from environment: [String: String]) -> [String: String] {
        var env = environment
        var dirs = (env["PATH"] ?? "").split(separator: ":").map(String.init).filter { !$0.isEmpty }
        if dirs.isEmpty { dirs = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"] }
        for extra in extraPaths where !dirs.contains(extra) { dirs.append(extra) }
        env["PATH"] = dirs.joined(separator: ":")
        return env
    }
}

/// The live input level, written on the audio thread and read by the overlay at display rate, so audio
/// never invalidates SwiftUI state directly.
public final class LevelMeter: @unchecked Sendable {
    // @unchecked: `_value` is only touched under `lock`.
    private let lock = NSLock()
    private var _value: Float = 0

    public init() {}

    public var value: Float {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}

/// Smooths the input level for the mark's point: fast attack (40 ms), slower release (160 ms), so it
/// jumps with the voice and settles without flicker.
public struct LevelSmoother: Sendable, Equatable {
    public var attack: Double
    public var release: Double
    public private(set) var value: Double = 0

    public init(attack: Double = 0.04, release: Double = 0.16) {
        self.attack = attack
        self.release = release
    }

    /// Moves toward `target` (0...1) over `dt` seconds and returns the new value.
    public mutating func step(toward target: Double, dt: Double) -> Double {
        let tau = target > value ? attack : release
        let k = tau <= 0 ? 1 : 1 - exp(-max(0, dt) / tau)
        value += (min(max(target, 0), 1) - value) * k
        return value
    }

    /// The point's scale for a smoothed level: 1.0 at silence, 1.6 at full voice.
    public static func pointScale(_ level: Double) -> Double { 1 + 0.6 * min(max(level, 0), 1) }

    /// Maps RMS (speech sits around 0.01 to 0.2) onto 0...1 on a log scale, so quiet voices still move the point.
    public static func normalized(rms: Float) -> Double {
        guard rms > 0 else { return 0 }
        let db = 20 * log10(Double(rms))
        return min(max((db + 50) / 40, 0), 1)
    }
}
