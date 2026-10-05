import Foundation
import SottoEngine

/// Thread-safe cancel flag handed to the C engine.
final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false
    var isCancelled: Bool { lock.withLock { _cancelled } }
    func cancel() { lock.withLock { _cancelled = true } }
}

enum EngineError: LocalizedError {
    case modelMissing(String)
    case loadFailed(String)
    case noLanguageModel
    case failed

    var errorDescription: String? {
        switch self {
        case .modelMissing(let name): "The \(name) model isn't downloaded yet."
        case .loadFailed(let name): "Couldn't load \(name). Try re-downloading it in Settings → Models."
        case .noLanguageModel: "Smart rewriting needs Sotto Cloud or the Balanced model. Switch in Settings → Engine."
        case .failed: "Something went wrong while processing."
        }
    }
}

/// whisper.cpp speech-to-text. Loaded lazily, kept warm (it's small), freed on tier change.
actor Transcriber {
    private var handle: OpaquePointer?
    private var loadedPath: String?
    private let profile = HardwareProfile.current

    func load(_ file: ModelFile) throws {
        let path = ModelCatalog.localURL(file).path
        if loadedPath == path, handle != nil { return }
        unload()
        guard FileManager.default.fileExists(atPath: path) else { throw EngineError.modelMissing("speech") }
        guard let h = sotto_stt_load(path, profile.useGPU) else { throw EngineError.loadFailed("the speech model") }
        handle = h
        loadedPath = path
    }

    func unload() {
        if let handle { sotto_stt_free(handle) }
        handle = nil
        loadedPath = nil
    }

    func transcribe(_ samples: [Float], language: String, prompt: String?, cancel: CancelToken) throws -> String {
        guard let handle else { throw EngineError.modelMissing("speech") }
        let box = Unmanaged.passUnretained(cancel).toOpaque()
        let result = samples.withUnsafeBufferPointer { buf -> UnsafeMutablePointer<CChar>? in
            sotto_stt_transcribe(handle, buf.baseAddress, Int32(buf.count), language, prompt,
                                 Int32(profile.inferenceThreads),
                                 { ud in Unmanaged<CancelToken>.fromOpaque(ud!).takeUnretainedValue().isCancelled },
                                 box)
        }
        guard let result else {
            if cancel.isCancelled { throw CancellationError() }
            throw EngineError.failed
        }
        defer { sotto_string_free(result) }
        return String(cString: result)
    }
}

/// llama.cpp text model. Heavier, so it unloads itself after a few idle minutes.
actor LanguageModel {
    private var handle: OpaquePointer?
    private var loadedPath: String?
    private var idleTask: Task<Void, Never>?
    private let profile = HardwareProfile.current
    private let idleTimeout: Duration = .seconds(180)

    var isLoaded: Bool { handle != nil }

    func load(_ file: ModelFile) throws {
        let path = ModelCatalog.localURL(file).path
        if loadedPath == path, handle != nil { return }
        unload()
        guard FileManager.default.fileExists(atPath: path) else { throw EngineError.modelMissing("language") }
        guard let h = sotto_llm_load(path, 4096, profile.useGPU ? 99 : 0, Int32(profile.inferenceThreads)) else {
            throw EngineError.loadFailed("the language model")
        }
        handle = h
        loadedPath = path
    }

    func unload() {
        idleTask?.cancel()
        if let handle { sotto_llm_free(handle) }
        handle = nil
        loadedPath = nil
    }

    /// Single-turn completion. `onToken` streams pieces (called on this actor's executor).
    func complete(system: String, user: String, examples: [(user: String, assistant: String)] = [],
                  maxTokens: Int = 512, temperature: Float = 0.2,
                  cancel: CancelToken? = nil, onToken: (@Sendable (String) -> Void)? = nil) throws -> String {
        guard let handle else { throw EngineError.modelMissing("language") }
        idleTask?.cancel()
        defer { scheduleIdleUnload() }

        final class Ctx { let cancel: CancelToken?; let onToken: ((String) -> Void)?
            init(_ c: CancelToken?, _ t: ((String) -> Void)?) { cancel = c; onToken = t } }
        let ctx = Ctx(cancel, onToken)
        let ud = Unmanaged.passRetained(ctx).toOpaque()
        defer { Unmanaged<Ctx>.fromOpaque(ud).release() }

        var roles = ["system"], contents = [system]
        for e in examples { roles += ["user", "assistant"]; contents += [e.user, e.assistant] }
        roles.append("user"); contents.append(user)
        let cRoles = roles.map { strdup($0) }, cContents = contents.map { strdup($0) }
        defer { (cRoles + cContents).forEach { free($0) } }
        let rolePtrs = cRoles.map { UnsafePointer<CChar>($0) }, contentPtrs = cContents.map { UnsafePointer<CChar>($0) }
        let result = rolePtrs.withUnsafeBufferPointer { r in
            contentPtrs.withUnsafeBufferPointer { c in
                sotto_llm_chat_messages(handle, r.baseAddress, c.baseAddress, Int32(roles.count), Int32(maxTokens), temperature, { piece, ud in
                    let ctx = Unmanaged<Ctx>.fromOpaque(ud!).takeUnretainedValue()
                    if let piece { ctx.onToken?(String(cString: piece)) }
                    return !(ctx.cancel?.isCancelled ?? false)
                }, ud)
            }
        }
        guard let result else {
            if cancel?.isCancelled == true { throw CancellationError() }
            throw EngineError.failed
        }
        defer { sotto_string_free(result) }
        if cancel?.isCancelled == true { throw CancellationError() }
        return String(cString: result)
    }

    private func scheduleIdleUnload() {
        idleTask?.cancel()
        idleTask = Task { [idleTimeout] in
            try? await Task.sleep(for: idleTimeout)
            guard !Task.isCancelled else { return }
            self.unload()
        }
    }
}
