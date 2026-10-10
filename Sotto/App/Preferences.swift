import Foundation
import Observation
import ServiceManagement

/// User preferences, persisted to UserDefaults. Observable so SwiftUI updates live.
@MainActor @Observable
final class Preferences {
    private let d = UserDefaults.standard

    var onboardingComplete: Bool { didSet { d.set(onboardingComplete, forKey: "onboardingComplete") } }
    var onboardingStep: Int { didSet { d.set(onboardingStep, forKey: "onboardingStep") } }
    var userName: String { didSet { d.set(userName, forKey: "userName") } }
    var useCases: [String] { didSet { d.set(useCases, forKey: "useCases") } }
    var tier: ModelTier.ID? { didSet { d.set(tier?.rawValue, forKey: "tier") } }
    var shortcuts: ShortcutSet {
        didSet { if let data = try? JSONEncoder().encode(shortcuts) { d.set(data, forKey: "shortcuts") } }
    }
    var language: String { didSet { d.set(language, forKey: "language") } }
    var aiPolish: Bool { didSet { d.set(aiPolish, forKey: "aiPolish") } }
    /// Polish with the on-device model (slower on Intel). Applies only in local mode.
    var localPolish: Bool { didSet { d.set(localPolish, forKey: "localPolish") } }
    var microphoneUID: String? { didSet { d.set(microphoneUID, forKey: "microphoneUID") } }
    var playSounds: Bool { didSet { d.set(playSounds, forKey: "playSounds") } }
    /// whisper-large-v3 instead of turbo: fewer errors, ~0.5 s slower.
    var accurateSpeech: Bool { didSet { d.set(accurateSpeech, forKey: "accurateSpeech") } }
    /// Keep the audio of recent dictations (14 days) for playback and retry.
    var keepRecordings: Bool { didSet { d.set(keepRecordings, forKey: "keepRecordings") } }
    var showBarWhenIdle: Bool { didSet { d.set(showBarWhenIdle, forKey: "showBarWhenIdle") } }
    var saveHistory: Bool { didSet { d.set(saveHistory, forKey: "saveHistory") } }
    var engineMode: EngineMode { didSet { d.set(engineMode.rawValue, forKey: "engineMode") } }
    var muteMedia: Bool { didSet { d.set(muteMedia, forKey: "muteMedia") } }
    var autoLearn: Bool { didSet { d.set(autoLearn, forKey: "autoLearn") } }
    var contextAware: Bool { didSet { d.set(contextAware, forKey: "contextAware") } }
    var dismissedTips: Set<String> { didSet { d.set(Array(dismissedTips), forKey: "dismissedTips") } }
    var styles: [StyleCategory: StyleTone] {
        didSet {
            let raw = Dictionary(uniqueKeysWithValues: styles.map { ($0.key.rawValue, $0.value.rawValue) })
            d.set(raw, forKey: "styles")
        }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            try? newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        }
    }

    init() {
        let isAppleSilicon = HardwareProfile.current.isAppleSilicon
        onboardingComplete = d.bool(forKey: "onboardingComplete")
        onboardingStep = d.integer(forKey: "onboardingStep")
        userName = d.string(forKey: "userName") ?? ""
        useCases = d.stringArray(forKey: "useCases") ?? []
        tier = d.string(forKey: "tier").flatMap(ModelTier.ID.init(rawValue:))
        shortcuts = d.data(forKey: "shortcuts").flatMap { try? JSONDecoder().decode(ShortcutSet.self, from: $0) } ?? .defaults
        // Auto-detect misfires on short clips (e.g. English heard as Korean), so default to the Mac's language.
        language = d.string(forKey: "language") ?? Preferences.systemLanguage
        // Cloud polish is near-instant; local polish on Intel adds seconds, so it's opt-in there.
        aiPolish = d.object(forKey: "aiPolish") as? Bool ?? true
        localPolish = d.object(forKey: "localPolish") as? Bool ?? isAppleSilicon
        microphoneUID = d.string(forKey: "microphoneUID")
        playSounds = d.object(forKey: "playSounds") as? Bool ?? true
        accurateSpeech = d.object(forKey: "accurateSpeech") as? Bool ?? true
        keepRecordings = d.object(forKey: "keepRecordings") as? Bool ?? true
        showBarWhenIdle = d.object(forKey: "showBarWhenIdle") as? Bool ?? true
        saveHistory = d.object(forKey: "saveHistory") as? Bool ?? true
        engineMode = d.string(forKey: "engineMode").flatMap(EngineMode.init(rawValue:)) ?? .local
        muteMedia = d.object(forKey: "muteMedia") as? Bool ?? true
        autoLearn = d.object(forKey: "autoLearn") as? Bool ?? true
        contextAware = d.object(forKey: "contextAware") as? Bool ?? true
        dismissedTips = Set(d.stringArray(forKey: "dismissedTips") ?? [])
        let raw = d.dictionary(forKey: "styles") as? [String: String] ?? [:]
        var styles: [StyleCategory: StyleTone] = [.personal: .casual, .work: .casual, .email: .formal, .other: .formal]
        for (k, v) in raw {
            if let c = StyleCategory(rawValue: k), let t = StyleTone(rawValue: v) { styles[c] = t }
        }
        self.styles = styles
    }

    /// Keycaps of the push-to-talk key, for hints ("Hold fn to talk").
    var talkKeys: [String] { shortcuts.glyphs(.pushToTalk) }
    var talkKeyName: String { talkKeys.joined(separator: " ") }

    var firstName: String {
        userName.split(separator: " ").first.map(String.init) ?? ""
    }

    /// The Mac's primary language if Sotto supports it, else English.
    static var systemLanguage: String {
        let code = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en"
        return languages.contains { $0.code == code } ? code : "en"
    }

    static let languages: [(code: String, name: String)] = [
        ("auto", "Detect automatically (less accurate)"), ("en", "English"), ("es", "Spanish"), ("fr", "French"), ("de", "German"),
        ("it", "Italian"), ("pt", "Portuguese"), ("nl", "Dutch"), ("hi", "Hindi"), ("ja", "Japanese"),
        ("ko", "Korean"), ("zh", "Chinese"), ("ar", "Arabic"), ("ru", "Russian"), ("tr", "Turkish"), ("pl", "Polish"),
    ]

    func resetAll() {
        if let id = Bundle.main.bundleIdentifier { d.removePersistentDomain(forName: id) }
    }
}
