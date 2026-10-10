@preconcurrency import AVFoundation
import CoreAudio
import Observation

/// Live input level shared with the pill. Written from the audio thread, read by the waveform's own
/// display-rate timeline, so audio never invalidates SwiftUI views (that's what made the pill stutter).
final class LevelMeter: @unchecked Sendable {
    static let live = LevelMeter()
    private let lock = NSLock()
    private var _value: Float = 0
    var value: Float {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}

/// Captures the microphone as 16 kHz mono Float32 (whisper's format) and publishes live levels.
/// The audio engine is driven on its own queue: starting a microphone can take 50–500 ms (far more on
/// Bluetooth), and doing that on the main thread froze the pill and the hotkey.
@MainActor @Observable
final class AudioRecorder {
    private(set) var isRecording = false
    /// Set when the engine failed to start after `start` returned (e.g. the device vanished).
    var onFailure: ((Error) -> Void)?

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let collector = SampleCollector()
    @ObservationIgnored private let queue = DispatchQueue(label: "app.sotto.audio", qos: .userInteractive)
    @ObservationIgnored private var startedAt: Date?
    let meter = LevelMeter.live
    /// Receives every converted buffer as it's captured (feeds the live upload).
    let relay = SampleRelay()

    static let sampleRate: Double = 16_000

    /// Returns immediately; the microphone comes up on the audio queue and samples are kept from the first buffer.
    func start(deviceUID: String?) throws {
        guard !isRecording else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) != .denied else { throw RecorderError.noInput }
        collector.reset()
        meter.value = 0
        startedAt = Date()
        isRecording = true
        let engine = self.engine, collector = self.collector, meter = self.meter, relay = self.relay
        let deviceID = deviceUID.flatMap(AudioDevices.deviceID(forUID:))
        queue.async { [weak self] in
            do {
                try Self.startEngine(engine, deviceID: deviceID, collector: collector, meter: meter, relay: relay)
            } catch {
                DispatchQueue.main.async {
                    guard let self, self.isRecording else { return }
                    self.isRecording = false
                    self.onFailure?(error)
                }
            }
        }
    }

    nonisolated private static func startEngine(_ engine: AVAudioEngine, deviceID: AudioDeviceID?, collector: SampleCollector,
                                                meter: LevelMeter, relay: SampleRelay) throws {
        let input = engine.inputNode
        if let deviceID { AudioDevices.setInputDevice(deviceID, on: input) }
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else { throw RecorderError.noInput }
        let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        guard let converter = AVAudioConverter(from: inFormat, to: outFormat) else { throw RecorderError.noInput }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 512, format: inFormat) { buffer, _ in
            let ratio = sampleRate / inFormat.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
            guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
            var fed = false
            var err: NSError?
            converter.convert(to: out, error: &err) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true
                status.pointee = .haveData
                return buffer
            }
            guard err == nil, let ch = out.floatChannelData?[0] else { return }
            let samples = Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
            collector.append(samples)
            relay.send(samples)
            meter.value = normalizedLevel(samples)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    /// Stops capture and returns the recorded audio plus its duration.
    func stop() -> (samples: [Float], duration: Double) {
        guard isRecording else { return ([], 0) }
        isRecording = false
        let engine = self.engine
        // Waits for a start that's still in flight, then tears down.
        queue.sync {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        meter.value = 0
        let samples = collector.drain()
        return (samples, Double(samples.count) / Self.sampleRate)
    }

    var elapsed: TimeInterval { startedAt.map { Date().timeIntervalSince($0) } ?? 0 }

    /// RMS → perceptual 0…1 using a dB scale with a -50 dB floor.
    nonisolated static func normalizedLevel(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples { sum += s * s }
        let rms = sqrt(sum / Float(samples.count))
        let db = 20 * log10(max(rms, 1e-6))
        return max(0, min(1, (db + 50) / 42))
    }

    /// Seconds of the clip that sound like a voice: 20 ms frames well above the clip's own noise floor
    /// and above an absolute threshold. Accidental taps, keyboard clicks and room noise score near zero.
    nonisolated static func voicedSeconds(_ samples: [Float]) -> Double {
        let frame = 320
        guard samples.count >= frame * 3 else { return 0 }
        var energies: [Float] = []
        energies.reserveCapacity(samples.count / frame)
        var i = 0
        while i + frame <= samples.count {
            var sum: Float = 0
            for j in i..<(i + frame) { sum += samples[j] * samples[j] }
            energies.append(sqrt(sum / Float(frame)))
            i += frame
        }
        let sorted = energies.sorted()
        let floor = sorted[sorted.count / 10] // 10th percentile ≈ background
        let threshold = max(0.008, floor * 3.2)
        return Double(energies.filter { $0 > threshold }.count) * 0.02
    }

    /// True when the clip is essentially silence (avoids whisper hallucinating "Thank you.").
    nonisolated static func isSilent(_ samples: [Float]) -> Bool {
        guard samples.count > Int(sampleRate * 0.25) else { return true }
        var peak: Float = 0
        let window = 1600
        var i = 0
        while i + window <= samples.count {
            var sum: Float = 0
            for j in i..<(i + window) { sum += samples[j] * samples[j] }
            peak = max(peak, sqrt(sum / Float(window)))
            i += window
        }
        return peak < 0.006
    }

    enum RecorderError: LocalizedError {
        case noInput
        var errorDescription: String? { "No microphone found. Check Settings → Audio." }
    }
}

/// Thread-safe hand-off of captured audio to whoever is listening (the live upload).
final class SampleRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (([Float]) -> Void)?
    func set(_ h: (([Float]) -> Void)?) { lock.withLock { handler = h } }
    func send(_ s: [Float]) { lock.withLock { handler }?(s) }
}

/// Lock-protected sample buffer written from the audio thread.
final class SampleCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    func reset() { lock.withLock { samples.removeAll(keepingCapacity: true); samples.reserveCapacity(16_000 * 60) } }
    func append(_ s: [Float]) { lock.withLock { samples.append(contentsOf: s) } }
    func drain() -> [Float] { lock.withLock { defer { samples = [] }; return samples } }
}

/// CoreAudio input-device helpers.
enum AudioDevices {
    struct Device: Identifiable, Hashable { let id: String; let name: String }

    static func inputs() -> [Device] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard hasInput(id), let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            return Device(id: uid, name: name)
        }
    }

    static func defaultInputName() -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr else { return nil }
        return string(id, kAudioObjectPropertyName)
    }

    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size)
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids)
        return ids.first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    static func setInputDevice(_ id: AudioDeviceID, on node: AVAudioInputNode) {
        guard let unit = node.audioUnit else { return }
        var dev = id
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                             &dev, UInt32(MemoryLayout<AudioDeviceID>.size))
    }

    private static func hasInput(_ id: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                              mScope: kAudioDevicePropertyScopeInput,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return false }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.contains { $0.mNumberChannels > 0 }
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }
}
