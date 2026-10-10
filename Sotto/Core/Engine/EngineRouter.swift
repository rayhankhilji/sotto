import Foundation

/// Routes speech and text work to the engine the user picked: local models, Sotto Cloud, or Groq directly.
@MainActor
struct EngineRouter {
    let prefs: Preferences
    let cloud: SottoCloud
    let transcriber: Transcriber
    let llm: LanguageModel

    enum TextTask { case polish, command, chat }

    var mode: EngineMode { prefs.engineMode }

    private var cloudClient: CloudClient? {
        switch mode {
        case .cloud: return cloud.client
        case .byok:
            guard let key = Keychain.get("groq-key"), !key.isEmpty else { return nil }
            return CloudClient(backend: .groq(apiKey: key))
        case .openai:
            guard let key = Keychain.get("openai-key"), !key.isEmpty else { return nil }
            return CloudClient(backend: .openai(apiKey: key))
        case .local: return nil
        }
    }

    var tier: ModelTier? { prefs.tier.map(ModelCatalog.tier) }

    /// Whether dictation can run right now, and if not, why.
    var readiness: String? {
        switch mode {
        case .local:
            guard let tier, ModelCatalog.isInstalled(tier.speech) else { return "Finish downloading your model first" }
            return nil
        case .byok:
            return Keychain.get("groq-key")?.isEmpty == false ? nil : "Add your Groq API key in Settings"
        case .openai:
            return Keychain.get("openai-key")?.isEmpty == false ? nil : "Add your OpenAI API key in Settings"
        case .cloud:
            if let remaining = cloud.remainingWords, remaining <= 0 { return "Out of free cloud words this week" }
            return nil
        }
    }

    /// Whether the text model can run (for polish/command/chat).
    var canUseLanguageModel: Bool {
        switch mode {
        case .local: tier?.language.map(ModelCatalog.isInstalled) ?? false
        case .cloud, .byok, .openai: cloudClient != nil
        }
    }

    func warmUp() {
        if let client = cloudClient { client.prewarm(); return }
        guard mode == .local, let tier, ModelCatalog.isInstalled(tier.speech) else { return }
        let speech = tier.speech
        Task.detached(priority: .userInitiated) { [transcriber] in try? await transcriber.load(speech) }
    }

    /// A streaming upload that starts now, when the engine is in the cloud.
    func liveTranscription(language: String) -> LiveTranscription? {
        cloudClient.map { LiveTranscription(client: $0, language: language) }
    }

    func transcribe(_ samples: [Float], language: String, prompt: String?, cancel: CancelToken) async throws -> String {
        if let client = cloudClient {
            return try await Self.withRetry { try await client.transcribe(samples, language: language, prompt: prompt) }
        }
        guard let tier else { throw EngineError.modelMissing("speech") }
        try await transcriber.load(tier.speech)
        return try await transcriber.transcribe(samples, language: language, prompt: prompt, cancel: cancel)
    }

    func complete(_ task: TextTask, system: String, user: String, examples: [(user: String, assistant: String)] = [],
                  maxTokens: Int, temperature: Float,
                  cancel: CancelToken?, onToken: (@Sendable (String) -> Void)? = nil) async throws -> String {
        if let client = cloudClient {
            let model = task == .polish ? client.rewriteModel : client.smartModel
            do {
                return try await client.complete(system: system, user: user, examples: examples, model: model, maxTokens: maxTokens,
                                                 temperature: temperature, cancel: cancel, onToken: onToken)
            } catch CloudError.modelUnavailable {
                return try await client.complete(system: system, user: user, examples: examples, model: client.fallbackModel,
                                                 maxTokens: maxTokens, temperature: temperature, cancel: cancel, onToken: onToken)
            }
        }
        guard let file = tier?.language else { throw EngineError.noLanguageModel }
        try await llm.load(file)
        return try await llm.complete(system: system, user: user, examples: examples, maxTokens: maxTokens,
                                      temperature: temperature, cancel: cancel, onToken: onToken)
    }

    /// Retries transient failures (Wi-Fi blips, timeouts, a busy server) twice with a short backoff.
    static func withRetry<T>(_ attempts: Int = 3, _ work: () async throws -> T) async throws -> T {
        var delay: UInt64 = 300
        for attempt in 1... {
            do {
                return try await work()
            } catch {
                guard attempt < attempts, isTransient(error) else { throw error }
                try await Task.sleep(nanoseconds: delay * 1_000_000)
                delay *= 3
            }
        }
        fatalError("unreachable")
    }

    static func isTransient(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        if let e = error as? CloudError {
            switch e {
            case .network, .unavailable, .rateLimited: return true
            case .server(let code, _): return code >= 500
            default: return false
            }
        }
        if let e = error as? URLError {
            return [.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost,
                    .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed, .badServerResponse].contains(e.code)
        }
        return (error as NSError).domain == NSURLErrorDomain
    }
}
