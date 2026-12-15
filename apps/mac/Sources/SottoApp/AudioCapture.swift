import AVFoundation
import SottoKit

/// Receives microphone buffers on the audio thread. Implementations must be thread-safe.
protocol AudioSink: AnyObject, Sendable {
    func consume(_ buffer: AVAudioPCMBuffer)
}

/// The microphone, through AVAudioEngine. Buffers go to the sink on the audio thread; the input level goes
/// to `meter`, which the overlay samples at display rate.
@MainActor
final class AudioCapture {
    enum Failure: Error { case noMicrophone, engine(Error) }

    let meter = LevelMeter()
    private var engine: AVAudioEngine?

    func start(sink: AudioSink) throws {
        stop()
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw Failure.noMicrophone }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noMicrophone }
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tapBlock(meter: meter, sink: sink))
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw Failure.engine(error)
        }
        self.engine = engine
    }

    /// Built outside the main actor: the block runs on the audio thread, and a closure formed in a
    /// @MainActor method would inherit main-actor isolation and trap there under Swift 6.
    nonisolated private static func tapBlock(meter: LevelMeter, sink: AudioSink) -> AVAudioNodeTapBlock {
        { buffer, _ in
            if let samples = buffer.floatChannelData?[0] {
                meter.value = AudioMath.level(UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)))
            }
            sink.consume(buffer)
        }
    }

    func stop() {
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        meter.value = 0
    }
}

/// Converts microphone buffers to a target format (the recogniser's, or 16 kHz mono for provider STT).
/// Not thread-safe: callers use it from one thread at a time (the audio tap, or under the recogniser's lock).
final class BufferConverter: @unchecked Sendable {
    // @unchecked: one instance per utterance; each owner serialises access (audio thread or its lock).
    let format: AVAudioFormat
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?

    init(to format: AVAudioFormat) { self.format = format }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        if inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            // As in Apple's SpeechAnalyzer sample: skip priming so output timestamps don't drift from the source.
            converter?.primeMethod = .none
            inputFormat = buffer.format
        }
        guard let converter else { return nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil, out.frameLength > 0 else { return nil }
        return out
    }
}

/// The utterance's audio, kept in memory so an audio error card can play it back (SPEC §3.8): 16 kHz mono,
/// at most a minute. It is dropped with the next utterance or when the overlay closes, and is never written
/// to disk or sent anywhere.
final class Tape: AudioSink, @unchecked Sendable {
    // @unchecked: `samples` and `converter` are guarded by `lock`; `next` is itself thread-safe.
    private let lock = NSLock()
    private var samples: [Float] = []
    private let converter = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate), channels: 1, interleaved: false)
        .map { BufferConverter(to: $0) }
    private let next: AudioSink
    static let rate = 16_000

    init(passingTo next: AudioSink) { self.next = next }

    func consume(_ buffer: AVAudioPCMBuffer) {
        next.consume(buffer)
        lock.withLock {
            guard samples.count < Self.rate * 60, let out = converter?.convert(buffer), let data = out.floatChannelData?[0] else { return }
            samples.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(out.frameLength)))
        }
    }

    var wav: Data { lock.withLock { AudioMath.wav(samples, sampleRate: Self.rate) } }
}

/// Plays a tape once. `toggle` starts it, or stops it if it is playing; `onEnd` runs when it finishes.
@MainActor
final class TapePlayer {
    private var player: AVAudioPlayer?
    private var end: Task<Void, Never>?

    /// Returns whether it is now playing.
    func toggle(_ tape: Tape, onEnd: @escaping @MainActor () -> Void) -> Bool {
        if player != nil {
            stop()
            return false
        }
        guard let player = try? AVAudioPlayer(data: tape.wav), player.play() else { return false }
        self.player = player
        let duration = player.duration
        end = Task {
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self.stop()
            onEnd()
        }
        return true
    }

    func stop() {
        end?.cancel()
        end = nil
        player?.stop()
        player = nil
    }
}
