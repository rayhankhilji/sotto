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
