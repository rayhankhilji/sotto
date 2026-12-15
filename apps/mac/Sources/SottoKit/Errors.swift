import Foundation

/// Something the user can do about a failure. The app maps each to a button (and Return, when primary).
public enum RecoveryAction: String, Sendable, Codable, Hashable {
    case tryAgain
    /// Insert the user's words as plain cleaned-up text, no prompt compile.
    case insertAsSpoken
    /// Try inserting the same text again.
    case insertAgain
    /// Copy the text that couldn't be inserted.
    case copyText
    case openModels
    case openSettings
    case openMicrophoneSettings
    case openAccessibilitySettings
    case openSoundSettings
    case restartEngine

    /// Button title. Buttons are verbs.
    public var title: String {
        switch self {
        case .tryAgain: "Try again"
        case .insertAsSpoken: "Insert what I said"
        case .insertAgain: "Insert"
        case .copyText: "Copy prompt"
        case .openModels: "Open Models"
        case .openSettings: "Open Settings"
        case .openMicrophoneSettings: "Open Microphone Settings"
        case .openAccessibilitySettings: "Open Accessibility Settings"
        case .openSoundSettings: "Open Sound Settings"
        case .restartEngine: "Restart engine"
        }
    }
}

/// A failure as the user sees it: what happened, what to do, and the buttons that help.
/// `primary` runs on Return; with no primary, Return dismisses.
public struct SottoError: Error, Sendable, Hashable, Codable {
    public var title: String
    public var message: String
    public var actions: [RecoveryAction]
    public var primary: RecoveryAction?

    public init(_ title: String, _ message: String, actions: [RecoveryAction] = [], primary: RecoveryAction? = nil) {
        self.title = title
        self.message = message
        self.actions = actions
        self.primary = primary
    }

    // App-raised errors, copy from design/app/SPEC.md §1.8.

    public static let nothingHeard = SottoError(
        "Sotto didn't hear anything",
        "Nothing came through the microphone. Look at the recording below, then check your input.",
        actions: [.openSoundSettings], primary: .openSoundSettings)

    public static func insertFailed(app: String) -> SottoError {
        SottoError("Couldn't type into \(app)", "Click into a text field and press Return, or copy the prompt.",
                   actions: [.copyText], primary: .insertAgain)
    }

    public static let noAccessibility = SottoError(
        "Sotto can't type for you yet",
        "Turn on Sotto in System Settings › Privacy & Security › Accessibility, then try again.",
        actions: [.copyText, .openAccessibilitySettings], primary: .openAccessibilitySettings)

    public static let noMicrophone = SottoError(
        "Sotto can't hear you",
        "Allow microphone access in System Settings › Privacy & Security › Microphone.",
        actions: [.openMicrophoneSettings], primary: .openMicrophoneSettings)
}

/// How the error card shows a failure (DIRECTION-v3 §2 "Error").
extension SottoError {
    /// A microphone or input problem: the card shows the mic-off glyph and the recording's waveform.
    public var isAudio: Bool {
        ([primary].compactMap { $0 } + actions).contains { $0 == .openSoundSettings || $0 == .openMicrophoneSettings }
    }

    /// The SF Symbol beside the title.
    public var symbol: String {
        let all = [primary].compactMap { $0 } + actions
        if isAudio { return "mic.slash.fill" }
        if all.contains(.openAccessibilitySettings) { return "hand.raised.fill" }
        if all.contains(.openModels) || all.contains(.restartEngine) { return "network.slash" }
        return "exclamationmark.triangle.fill"
    }

    /// The card's one full-width fix: the primary action, else the first that isn't about the words.
    public var fix: RecoveryAction? {
        primary ?? actions.first { $0 != .insertAsSpoken && $0 != .copyText } ?? actions.first
    }
}

extension RecoveryAction {
    /// The label on the error card's button.
    public var fixTitle: String {
        switch self {
        case .openSoundSettings, .openMicrophoneSettings: "Check microphone"
        case .openModels: "Open model settings"
        case .openAccessibilitySettings: "Allow Sotto to type"
        default: title
        }
    }
}

extension ProviderKind {
    public var displayName: String {
        switch self {
        case .sottoCloud: "Sotto Cloud"
        case .openrouter: "OpenRouter"
        case .anthropic: "Anthropic"
        case .openai: "OpenAI"
        case .groq: "Groq"
        case .gemini: "Gemini"
        case .ollama: "Ollama"
        case .lmstudio: "LM Studio"
        case .openaiCompatible: "your model server"
        }
    }
}

/// Errors from talking to the daemon.
public enum DaemonError: Error, Sendable, Equatable {
    /// No daemon binary at any of the places we look.
    case notFound(searched: [String])
    case launchFailed(path: String, reason: String)
    /// The process ended while requests were in flight. `stderr` is the tail of what it printed.
    case exited(status: Int32, stderr: String?)
    /// It kept crashing on start; automatic restarts stopped.
    case gaveUp(lastStatus: Int32, stderr: String?)
    case incompatible(daemonVersion: String, protocol: Int)
    case timeout(method: String, seconds: Double)
    case rpc(JSONRPC.ErrorObject)
    case badResponse(method: String, detail: String)
    case stopped

    /// -32004: `compile.retarget` for a request the daemon doesn't hold, sent without `restore`.
    public var isUnknownRequest: Bool {
        if case .rpc(let e) = self { return e.code == -32004 }
        return false
    }

    /// How this failure reads in the overlay. `hasWords` says whether the user's words are available,
    /// so the card can offer to insert them as spoken.
    public func userFacing(hasWords: Bool = false) -> SottoError {
        let keep: [RecoveryAction] = hasWords ? [.insertAsSpoken] : []
        switch self {
        case .notFound:
            return SottoError("Sotto's engine is missing",
                              "This copy of Sotto is incomplete. Download Sotto again and replace it in Applications.", actions: keep)
        case .launchFailed(_, let reason):
            return SottoError("Sotto's engine didn't start",
                              "macOS wouldn't run it (\(reason)). Download Sotto again and replace it in Applications.", actions: keep)
        case .exited(_, let stderr):
            return SottoError("Sotto's engine stopped", Self.withTail("It restarts on its own. Try again in a moment.", stderr),
                              actions: keep, primary: .tryAgain)
        case .gaveUp(_, let stderr):
            return SottoError("Sotto's engine keeps stopping",
                              Self.withTail("Restart it. If it keeps happening, download Sotto again.", stderr),
                              actions: keep + [.restartEngine], primary: .restartEngine)
        case .incompatible(let version, _):
            return SottoError("Engine version mismatch",
                              "The bundled engine (\(version)) doesn't match this app. Download Sotto again to get a matching pair.",
                              actions: keep)
        case .timeout(let method, let seconds):
            if method.hasPrefix("compile") || method.hasPrefix("transcribe") {
                return SottoError("Couldn't reach the model",
                                  "No response after \(Int(seconds)) seconds. Your words are kept, so nothing is lost. Try again, or insert what you said as plain text.",
                                  actions: keep + [.openSettings], primary: .tryAgain)
            }
            return SottoError("Sotto's engine isn't answering", "It didn't reply in \(Int(seconds)) seconds. Restart it and try again.",
                              actions: keep + [.restartEngine], primary: .restartEngine)
        case .rpc(let e):
            return RPCFailure(e).userFacing(hasWords: hasWords)
        case .badResponse(let method, _):
            return SottoError("Unexpected reply from the engine", "\(method) answered in a way this app doesn't understand. Update Sotto.",
                              actions: keep)
        case .stopped:
            return SottoError("Sotto's engine is off", "Restart it to keep going.", actions: keep + [.restartEngine], primary: .restartEngine)
        }
    }

    private static func withTail(_ message: String, _ stderr: String?) -> String {
        guard let line = stderr?.split(separator: "\n").last.map(String.init), !line.isEmpty else { return message }
        return "\(message) Last message: \(line.prefix(160))"
    }
}

/// A JSON-RPC error from the daemon, read for the fields the providers and core attach:
/// `data.kind` (a provider error kind or a compile error code), `data.provider`, `data.hint`.
/// The daemon's own message and hint are used as written; the table in SPEC.md §1.8 fills the gaps.
public struct RPCFailure: Sendable, Equatable {
    public var message: String
    public var kind: String?
    public var provider: ProviderKind?
    public var hint: String?

    public init(_ e: JSONRPC.ErrorObject) {
        message = e.message
        kind = e.data?["kind"]?.stringValue ?? e.data?["code"]?.stringValue
        provider = e.data?["provider"]?.stringValue.flatMap(ProviderKind.init(rawValue:))
        hint = e.data?["hint"]?.stringValue
    }

    public func userFacing(hasWords: Bool) -> SottoError {
        let keep: [RecoveryAction] = hasWords ? [.insertAsSpoken] : []
        let name = provider?.displayName ?? "the model"
        let titleName = name.prefix(1).uppercased() + name.dropFirst()
        func body(_ fallback: String) -> String {
            guard let hint, !hint.isEmpty else { return fallback }
            return message.isEmpty ? hint : "\(message) \(hint)"
        }
        switch kind {
        case "auth":
            return SottoError("\(titleName) rejected the key",
                              body("Check the key in Models, or switch to another model."),
                              actions: keep + [.openModels], primary: .openModels)
        case "unreachable", "model_failed":
            return SottoError("Couldn't reach \(name)",
                              body("Your words are kept, so nothing is lost. Try again, or insert what you said as plain text."),
                              actions: keep + [.openSettings], primary: .tryAgain)
        case "rate_limit":
            return SottoError("\(titleName) is out of requests for now",
                              body("Wait a moment and try again, or switch to another model in Models."),
                              actions: keep + [.openModels], primary: .tryAgain)
        case "no_provider", "config":
            // `config` is "nothing usable is set up". The daemon names the last provider it tried (often
            // sotto-cloud), which isn't the user's problem to fix, so the title stays general.
            return SottoError("No model to compile with",
                              body("Start Ollama or LM Studio, paste a key, or sign in to Sotto Cloud."),
                              actions: keep + [.openModels], primary: .openModels)
        case "empty_utterance":
            return .nothingHeard
        case "bad_output", "intent_invalid":
            return SottoError("The model's answer didn't make sense",
                              body("Try again, or pick a stronger model in Models."), actions: keep + [.openModels], primary: .tryAgain)
        default:
            let title = provider.map { "\($0.displayName) couldn't compile that" } ?? "Couldn't compile that"
            return SottoError(title, hint.map { "\(message) \($0)" } ?? message, actions: keep, primary: .tryAgain)
        }
    }
}
