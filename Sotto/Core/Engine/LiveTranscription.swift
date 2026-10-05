import Foundation

/// Streams the recording to Groq *while you talk*.
///
/// One transcription request is opened as soon as listening starts; audio is written into its body as
/// it's captured (16 kHz 16-bit WAV, sent with an open-ended length). When you stop, only the last
/// few hundred milliseconds are still in flight, so the transcript comes back about one round trip
/// later, however long you spoke and however slow the uplink. Before this, a 10 s clip on a 1 Mbps
/// uplink spent ~2 s just uploading after you'd finished.
///
/// If anything goes wrong mid-stream, `finish` throws and the caller falls back to a normal upload of
/// the full recording, so nothing is lost.
final class LiveTranscription: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "app.sotto.live-upload", qos: .userInitiated)
    private var output: OutputStream?
    private var pending = Data()
    private var buffered: [Float] = []
    private var opened = false
    private var finished = false
    private var cancelled = false
    private var failed = false
    private var request: Task<String, Error>?
    private let boundary = "sotto-\(UUID().uuidString)"

    let client: CloudClient
    let language: String

    init(client: CloudClient, language: String) {
        self.client = client
        self.language = language
    }

    /// Opens the request. Audio appended before this is held and sent first.
    func open(prompt: String?) {
        lock.lock()
        guard !opened, !cancelled else { lock.unlock(); return }
        opened = true
        var input: InputStream?
        var out: OutputStream?
        Stream.getBoundStreams(withBufferSize: 256 * 1024, inputStream: &input, outputStream: &out)
        guard let input, let out else { lock.unlock(); return }
        output = out
        out.open()

        var head = Data()
        for (k, v) in CloudClient.speechFields(language: language, prompt: prompt) {
            head.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".utf8))
        }
        head.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        head.append(Self.openEndedWAVHeader())
        pending.append(head)
        pending.append(Self.pcm16(buffered))
        buffered = []
        lock.unlock()

        var req = URLRequest(url: client.baseURL.appendingPathComponent("audio/transcriptions"))
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        client.authorize(&req)
        req.httpBodyStream = input
        request = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let (data, response) = try await CloudClient.session.data(for: req)
                try CloudClient.check(response, data)
                struct Result: Decodable { let text: String }
                return try JSONDecoder().decode(Result.self, from: data).text.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                self?.lock.withLock { self?.failed = true }
                throw error
            }
        }
        pump()
    }

    /// Called from the audio thread with each converted buffer.
    func append(_ samples: [Float]) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, !cancelled else { return }
        if opened { pending.append(Self.pcm16(samples)) } else { buffered.append(contentsOf: samples) }
        if opened { pumpLocked() }
    }

    /// Closes the body and waits for the transcript.
    func finish() async throws -> String {
        lock.lock()
        guard opened, !cancelled, let request else { lock.unlock(); throw CloudError.network }
        finished = true
        pending.append(Data("\r\n--\(boundary)--\r\n".utf8))
        pumpLocked()
        lock.unlock()
        return try await request.value
    }

    func cancel() {
        lock.lock()
        cancelled = true
        pending = Data()
        let out = output
        output = nil
        lock.unlock()
        request?.cancel()
        queue.async { out?.close() }
    }

    // MARK: Writing

    private func pump() { lock.lock(); pumpLocked(); lock.unlock() }

    private var pumping = false
    /// Drains `pending` into the stream on the upload queue (writes can block while the network catches up).
    private func pumpLocked() {
        guard !pumping, !pending.isEmpty || finished else { return }
        pumping = true
        queue.async { [weak self] in self?.drain() }
    }

    private func stopPumping() {
        lock.withLock { pending = Data(); pumping = false }
    }

    private func drain() {
        while true {
            lock.lock()
            guard let out = output, !cancelled else { pumping = false; lock.unlock(); return }
            if pending.isEmpty {
                pumping = false
                if finished { output = nil; lock.unlock(); out.close(); return }
                lock.unlock()
                return
            }
            let chunk = pending.prefix(32 * 1024)
            lock.unlock()

            if !out.hasSpaceAvailable {
                if out.streamStatus == .error || out.streamStatus == .closed || failed { stopPumping(); return }
                usleep(3000)
                continue
            }
            let written = chunk.withUnsafeBytes { raw -> Int in
                out.write(raw.bindMemory(to: UInt8.self).baseAddress!, maxLength: chunk.count)
            }
            lock.lock()
            if written > 0 {
                pending.removeFirst(written)
            } else if written < 0 || out.streamStatus == .error || out.streamStatus == .closed {
                // The request died; finish() will surface the error and the caller falls back.
                pending = Data()
                pumping = false
                lock.unlock()
                return
            }
            lock.unlock()
        }
    }

    // MARK: Encoding

    /// RIFF/WAVE header with unknown length (0xFFFFFFFF), the standard way to stream WAV.
    static func openEndedWAVHeader() -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(0xFFFF_FFFF)
        d.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(16_000); u32(32_000); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(0xFFFF_FFFF)
        return d
    }

    static func pcm16(_ samples: [Float]) -> Data {
        guard !samples.isEmpty else { return Data() }
        var pcm = [Int16](repeating: 0, count: samples.count)
        for i in samples.indices { pcm[i] = Int16(max(-1, min(1, samples[i])) * 32767) }
        return pcm.withUnsafeBytes { Data($0) }
    }
}
