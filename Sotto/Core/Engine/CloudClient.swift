import Foundation
import AVFoundation
import Security

/// OpenAI-compatible client used for both Groq (bring-your-own key) and Sotto Cloud (our proxy,
/// which mirrors the same routes and adds metering + billing).
struct CloudClient: Sendable {
    enum Backend: Sendable {
        case groq(apiKey: String)
        case sottoCloud(deviceID: String, licenseKey: String?)
    }

    let backend: Backend

    /// Measured on a real connection (streamed upload, 8 s clip): turbo returns 0.15–0.19 s after you stop,
    /// large-v3 0.5–1.0 s. Turbo by default; Settings → Engine → "Most accurate" switches to large-v3.
    static var speechModel: String {
        UserDefaults.standard.bool(forKey: "accurateSpeech") ? "whisper-large-v3" : "whisper-large-v3-turbo"
    }
    /// Dictation polish. Measured 0.12–0.17 s for a sentence with low reasoning effort.
    static let rewriteModel = "openai/gpt-oss-120b"
    /// Command mode: the strongest model, with a short reasoning budget.
    static let smartModel = "openai/gpt-oss-120b"
    /// Tried when a model is unavailable (retired, or over capacity).
    static let fallbackModel = "openai/gpt-oss-20b"

    /// One long-lived session so the TLS connection to Groq stays open between dictations.
    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.httpMaximumConnectionsPerHost = 4
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        return URLSession(configuration: config)
    }()
    @MainActor private static var lastWarm = Date.distantPast

    /// Opens (or keeps alive) the connection while you're still talking, so the upload starts instantly.
    @MainActor func prewarm() {
        guard Date().timeIntervalSince(Self.lastWarm) > 15 else { return }
        Self.lastWarm = Date()
        var request = URLRequest(url: baseURL.appendingPathComponent(isGroq ? "models" : "health"))
        request.httpMethod = isGroq ? "GET" : "HEAD"
        request.timeoutInterval = 5
        authorize(&request)
        Task.detached(priority: .utility) { _ = try? await Self.session.data(for: request) }
    }

    private var isGroq: Bool { if case .groq = backend { true } else { false } }

    var baseURL: URL {
        switch backend {
        case .groq: URL(string: "https://api.groq.com/openai/v1")!
        case .sottoCloud: SottoCloud.baseURL.appendingPathComponent("api/v1")
        }
    }

    func authorize(_ request: inout URLRequest) {
        switch backend {
        case .groq(let key):
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .sottoCloud(let device, let license):
            request.setValue(device, forHTTPHeaderField: "X-Sotto-Device")
            if let license { request.setValue("Bearer \(license)", forHTTPHeaderField: "Authorization") }
            request.setValue(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                             forHTTPHeaderField: "X-Sotto-Version")
        }
    }

    // MARK: Speech

    /// The non-audio form fields for a transcription request.
    nonisolated(unsafe) static var speechModelOverride: String?

    static func speechFields(language: String, prompt: String?) -> [(String, String)] {
        var fields = [("model", speechModelOverride ?? speechModel), ("response_format", "json"), ("temperature", "0")]
        if language != "auto" { fields.append(("language", language)) }
        if let prompt, !prompt.isEmpty { fields.append(("prompt", String(prompt.prefix(800)))) }
        return fields
    }

    func transcribe(_ samples: [Float], language: String, prompt: String?) async throws -> String {
        let audio = AudioEncoder.encode(samples)
        var request = URLRequest(url: baseURL.appendingPathComponent("audio/transcriptions"))
        request.httpMethod = "POST"
        // Idle timeout: generous, since a slow uplink can take a while to send a long clip.
        request.timeoutInterval = 60
        authorize(&request)

        var form = MultipartForm()
        for (k, v) in Self.speechFields(language: language, prompt: prompt) { form.add(k, v) }
        form.add(file: audio.data, name: "file", filename: "speech.\(audio.ext)", mime: audio.mime)
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = form.finalize()

        let (data, response) = try await Self.session.data(for: request)
        try Self.check(response, data)
        struct Result: Decodable { let text: String }
        return try JSONDecoder().decode(Result.self, from: data).text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Chat

    func complete(system: String, user: String, examples: [(user: String, assistant: String)] = [], model: String,
                  maxTokens: Int, temperature: Float,
                  cancel: CancelToken?, onToken: (@Sendable (String) -> Void)?) async throws -> String {
        var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authorize(&request)
        var body: [String: Any] = [
            "model": model,
            "messages": [["role": "system", "content": system]]
                + examples.flatMap { [["role": "user", "content": $0.user], ["role": "assistant", "content": $0.assistant]] }
                + [["role": "user", "content": user]],
            "temperature": temperature,
            "max_completion_tokens": maxTokens,
            "stream": true,
        ]
        if model.hasPrefix("openai/gpt-oss") {
            body["max_completion_tokens"] = maxTokens + 600 // headroom for reasoning tokens
            body["reasoning_effort"] = "low"
            body["include_reasoning"] = false
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await Self.session.bytes(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            var data = Data()
            for try await b in bytes { data.append(b) }
            try Self.check(response, data)
        }
        var out = ""
        for try await line in bytes.lines {
            if cancel?.isCancelled == true { throw CancellationError() }
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let json = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
                  let choice = (json["choices"] as? [[String: Any]])?.first,
                  let delta = choice["delta"] as? [String: Any],
                  let piece = delta["content"] as? String, !piece.isEmpty else { continue }
            out += piece
            onToken?(piece)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Errors

    static func check(_ response: URLResponse, _ data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw CloudError.network }
        guard http.statusCode >= 400 else { return }
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let err = json?["error"] as? [String: Any]
        let message = (err?["message"] as? String) ?? (json?["error"] as? String) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
        switch http.statusCode {
        case 401: throw CloudError.unauthorized(message)
        case 402: throw CloudError.quotaExceeded(resetsAt: (err?["resets_at"] as? String).flatMap(ISO8601DateFormatter().date(from:)))
        case 429: throw CloudError.rateLimited
        case 400, 404 where message.lowercased().contains("model"): throw CloudError.modelUnavailable
        case 404, 502, 503: throw CloudError.unavailable
        default: throw CloudError.server(http.statusCode, message)
        }
    }
}

enum CloudError: LocalizedError, Equatable {
    case network
    case unauthorized(String)
    case quotaExceeded(resetsAt: Date?)
    case rateLimited
    case unavailable
    case modelUnavailable
    case server(Int, String)

    var errorDescription: String? {
        switch self {
        case .network: "Can't reach the cloud. Check your connection."
        case .unauthorized: "Your API key was rejected. Check it in Settings → Engine."
        case .quotaExceeded: "You've used this week's free cloud words."
        case .rateLimited: "Slow down a little. Try again in a moment."
        case .unavailable: "Sotto Cloud isn't reachable right now. Try again, or switch to On this Mac."
        case .modelUnavailable: "That model isn't available right now. Try again in a moment."
        case .server(let code, _): "The cloud had a hiccup (\(code)). Try again."
        }
    }
}

// MARK: - Audio encoding

/// Lossless upload. WAV for normal dictations (no encode step, Groq's lowest-latency path); FLAC for
/// long ones so they stay small. Never lossy: compression artifacts cost accuracy, especially with accents.
enum AudioEncoder {
    struct Encoded { let data: Data; let ext: String; let mime: String }

    static func encode(_ samples: [Float]) -> Encoded {
        // FLAC is lossless and roughly half the size of WAV for speech; worth it once a clip is more than a few seconds.
        if samples.count > 16_000 * 4, let flac = try? encodeFLAC(samples) { return flac }
        return Encoded(data: wav(samples), ext: "wav", mime: "audio/wav")
    }

    static func flac(_ samples: [Float]) -> Data? { try? encodeFLAC(samples).data }

    private static func encodeFLAC(_ samples: [Float]) throws -> Encoded {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sotto-\(UUID().uuidString).flac")
        defer { try? FileManager.default.removeItem(at: url) }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatFLAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
        ]
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let chunk = 16_000
            var i = 0
            while i < samples.count {
                let n = min(chunk, samples.count - i)
                let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
                buf.frameLength = AVAudioFrameCount(n)
                samples.withUnsafeBufferPointer { src in
                    buf.floatChannelData![0].update(from: src.baseAddress! + i, count: n)
                }
                try file.write(from: buf)
                i += n
            }
        } // file closes on deinit
        return Encoded(data: try Data(contentsOf: url), ext: "flac", mime: "audio/flac")
    }

    static func wav(_ samples: [Float]) -> Data {
        var d = Data(capacity: 44 + samples.count * 2)
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
        d.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(16_000); u32(32_000); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        var pcm = [Int16](repeating: 0, count: samples.count)
        for i in samples.indices { pcm[i] = Int16(max(-1, min(1, samples[i])) * 32767) }
        pcm.withUnsafeBytes { d.append(contentsOf: $0) } // little-endian on every Mac
        return d
    }
}

struct MultipartForm {
    let boundary = "sotto-\(UUID().uuidString)"
    private var body = Data()
    var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    mutating func add(_ name: String, _ value: String) {
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
    }
    mutating func add(file: Data, name: String, filename: String, mime: String) {
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\nContent-Type: \(mime)\r\n\r\n".utf8))
        body.append(file)
        body.append(Data("\r\n".utf8))
    }
    func finalize() -> Data { body + Data("--\(boundary)--\r\n".utf8) }
}

// MARK: - Keychain

enum Keychain {
    private static let service = "app.sotto.mac"
    /// Keychain reads cost a few ms each and happen several times per dictation; remember them.
    nonisolated(unsafe) private static var cache: [String: String] = [:]
    private static let lock = NSLock()

    static func get(_ account: String) -> String? {
        if let hit = lock.withLock({ cache[account] }) { return hit }
        let value = read(account)
        if let value { lock.withLock { cache[account] = value } }
        return value
    }

    private static func read(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else {
            #if DEBUG
            return DebugSecrets.get(account)
            #else
            return nil
            #endif
        }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ value: String?, for account: String) {
        lock.withLock { cache[account] = value?.isEmpty == false ? value : nil }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = q
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
        #if DEBUG
        DebugSecrets.set(value, for: account)
        #endif
    }

    /// Stable anonymous install ID used to meter Sotto Cloud usage (no account needed).
    static var deviceID: String {
        if let id = get("device-id") { return id }
        let id = UUID().uuidString.lowercased()
        set(id, for: "device-id")
        return id
    }
}

#if DEBUG
/// Development builds are ad-hoc signed, so every rebuild looks like a new app to the Keychain and
/// loses access to items the previous build saved. Debug builds also mirror secrets to a 0600 file so a
/// rebuild doesn't silently drop your Groq key. Release builds use the Keychain only.
enum DebugSecrets {
    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Sotto", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(".debug-secrets.plist")
    }
    private static func load() -> [String: String] {
        (try? Data(contentsOf: url)).flatMap { try? PropertyListDecoder().decode([String: String].self, from: $0) } ?? [:]
    }
    static func get(_ account: String) -> String? { load()[account] }
    static func set(_ value: String?, for account: String) {
        var all = load()
        all[account] = value
        guard let data = try? PropertyListEncoder().encode(all) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
#endif
