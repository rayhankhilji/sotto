import Foundation

/// Which recogniser turns speech into text.
public enum SpeechEngine: Codable, Sendable, Hashable {
    /// Parakeet once its model is downloaded, Apple's recogniser until then.
    case automatic
    /// Parakeet TDT 0.6B v3 on the Neural Engine (FluidAudio). Falls back to Apple's while the model
    /// isn't on this Mac.
    case parakeet
    /// Apple's on-device SpeechAnalyzer. Private, free, live words while you speak.
    case apple
    /// A provider's speech-to-text through the daemon (`transcribe.run`). Words appear when you let go.
    case provider(ProviderKind)
}

/// The window's appearance: follow the system, or force light or dark.
public enum Appearance: String, Codable, Sendable, CaseIterable {
    case system, light, dark
    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// The corner icon (`CornerDock`): shown or not, and where it's docked. `screenID` is the display's
/// `NSScreenNumber`; nil is the main screen. It's opt-in (Settings › General): the overlay itself shows nothing
/// until the talk key is down, and never at the corner.
public struct CornerIcon: Codable, Sendable, Hashable {
    public var shown: Bool
    public var corner: ScreenCorner
    public var screenID: String?

    public init(shown: Bool = false, corner: ScreenCorner = .bottomLeft, screenID: String? = nil) {
        self.shown = shown
        self.corner = corner
        self.screenID = screenID
    }

    // `shown` is stored as `optedIn`: builds that showed the icon by default wrote `shown: true` without the user
    // asking, so that key is not read.
    private enum CodingKeys: String, CodingKey { case optedIn, corner, screenID }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shown = (try? c.decodeIfPresent(Bool.self, forKey: .optedIn)) ?? false
        corner = (try? c.decodeIfPresent(ScreenCorner.self, forKey: .corner)) ?? .bottomLeft
        screenID = try? c.decodeIfPresent(String.self, forKey: .screenID)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(shown, forKey: .optedIn)
        try c.encode(corner, forKey: .corner)
        try c.encodeIfPresent(screenID, forKey: .screenID)
    }
}

/// The app's own preferences. Compiler settings (model, provider order, learn mode, session/GitHub
/// access) belong to the daemon and live in `SottoConfig`; they are not duplicated here.
public struct AppSettings: Codable, Sendable, Hashable {
    public var hotkey: Hotkey
    public var doubleTapHandsFree: Bool
    /// CoreAudio device UID; nil follows the system default input.
    public var microphoneUID: String?
    public var speechEngine: SpeechEngine
    /// The menu bar's Target: nil is Auto (the detected agent); a value sends every compile to that agent.
    public var targetOverride: AgentKind?
    public var onboardingComplete: Bool
    /// Show the prompt sheet before pasting. Off, prompts land as soon as they compile.
    public var reviewBeforeInserting: Bool
    public var appearance: Appearance
    /// The user picked a default agent (Home's last set-up card).
    public var choseDefaultAgent: Bool
    /// Load the Parakeet model at launch (when it's downloaded) so the first utterance doesn't wait for it.
    public var prewarmSpeechModel: Bool
    /// Per-app routing by bundle id: "Always prompt in Notion", "Always dictate in Terminal".
    public var routeOverrides: [String: RouteOverride]
    /// The icon docked in a screen corner, bottom left until it's dragged.
    public var cornerIcon: CornerIcon
    /// The onboarding step on screen, saved on every step change so a relaunch (Accessibility's "Restart
    /// Sotto") comes back to it. Nil once onboarding finishes.
    public var onboardingResumeStep: String?
    /// The prompt coach: while you type into an AI agent's input, Sotto offers a better prompt in the corner. The
    /// typed text goes to the same model as voice prompts, and only from agent inputs. On by default; onboarding's
    /// last step says so.
    public var suggestAsYouType: Bool

    public init(hotkey: Hotkey = .fn, doubleTapHandsFree: Bool = true, microphoneUID: String? = nil,
                speechEngine: SpeechEngine = .automatic, targetOverride: AgentKind? = nil, onboardingComplete: Bool = false,
                reviewBeforeInserting: Bool = true, appearance: Appearance = .system, choseDefaultAgent: Bool = false,
                prewarmSpeechModel: Bool = true, routeOverrides: [String: RouteOverride] = [:],
                cornerIcon: CornerIcon = CornerIcon(), onboardingResumeStep: String? = nil, suggestAsYouType: Bool = true) {
        self.hotkey = hotkey
        self.doubleTapHandsFree = doubleTapHandsFree
        self.microphoneUID = microphoneUID
        self.speechEngine = speechEngine
        self.targetOverride = targetOverride
        self.onboardingComplete = onboardingComplete
        self.reviewBeforeInserting = reviewBeforeInserting
        self.appearance = appearance
        self.choseDefaultAgent = choseDefaultAgent
        self.prewarmSpeechModel = prewarmSpeechModel
        self.routeOverrides = routeOverrides
        self.cornerIcon = cornerIcon
        self.onboardingResumeStep = onboardingResumeStep
        self.suggestAsYouType = suggestAsYouType
    }

    public static let `default` = AppSettings()

    // Decoding fills missing keys with defaults, so settings written by an older build keep loading.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings.default
        hotkey = (try? c.decodeIfPresent(Hotkey.self, forKey: .hotkey)) ?? d.hotkey
        doubleTapHandsFree = (try? c.decodeIfPresent(Bool.self, forKey: .doubleTapHandsFree)) ?? d.doubleTapHandsFree
        microphoneUID = try? c.decodeIfPresent(String.self, forKey: .microphoneUID)
        speechEngine = (try? c.decodeIfPresent(SpeechEngine.self, forKey: .speechEngine)) ?? d.speechEngine
        targetOverride = try? c.decodeIfPresent(AgentKind.self, forKey: .targetOverride)
        onboardingComplete = (try? c.decodeIfPresent(Bool.self, forKey: .onboardingComplete)) ?? d.onboardingComplete
        reviewBeforeInserting = (try? c.decodeIfPresent(Bool.self, forKey: .reviewBeforeInserting)) ?? d.reviewBeforeInserting
        appearance = (try? c.decodeIfPresent(Appearance.self, forKey: .appearance)) ?? d.appearance
        choseDefaultAgent = (try? c.decodeIfPresent(Bool.self, forKey: .choseDefaultAgent)) ?? d.choseDefaultAgent
        prewarmSpeechModel = (try? c.decodeIfPresent(Bool.self, forKey: .prewarmSpeechModel)) ?? d.prewarmSpeechModel
        routeOverrides = (try? c.decodeIfPresent([String: RouteOverride].self, forKey: .routeOverrides)) ?? d.routeOverrides
        cornerIcon = (try? c.decodeIfPresent(CornerIcon.self, forKey: .cornerIcon)) ?? d.cornerIcon
        onboardingResumeStep = try? c.decodeIfPresent(String.self, forKey: .onboardingResumeStep)
        suggestAsYouType = (try? c.decodeIfPresent(Bool.self, forKey: .suggestAsYouType)) ?? d.suggestAsYouType
    }
}

/// Reads and writes `AppSettings` as one JSON blob in UserDefaults.
public struct SettingsStore: @unchecked Sendable {
    // @unchecked: UserDefaults is documented thread-safe.
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "sotto.settings.v1") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> AppSettings {
        guard let data = defaults.data(forKey: key), let s = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return .default
        }
        return s
    }

    public func save(_ settings: AppSettings) {
        // Encoding a struct of plain values cannot fail.
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: key)
    }
}

/// Keychain account names for provider keys. The Keychain itself is macOS-only and lives in the app.
public enum SecretNames {
    public static let service = "app.sotto.mac"

    public static func account(for kind: ProviderKind) -> String { "provider.\(kind.rawValue)" }

    /// Providers that take an API key (local servers don't).
    public static let keyed: [ProviderKind] = [.sottoCloud, .openrouter, .anthropic, .openai, .groq, .gemini, .openaiCompatible]
}
