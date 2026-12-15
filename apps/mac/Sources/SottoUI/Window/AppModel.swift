import Foundation
import Observation
import SottoKit

/// State behind the main window and onboarding. The app fills it and wires `actions`; views only read it
/// and call actions, so every view renders from real data in `--snapshot` too.
@MainActor @Observable
public final class AppModel {
    public enum Section: String, CaseIterable, Identifiable, Sendable {
        case history, models, lexicon, settings
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .history: "History"
            case .models: "Models"
            case .lexicon: "Lexicon"
            case .settings: "Settings"
            }
        }
        public var symbol: String {
            switch self {
            case .history: "clock"
            case .models: "cpu"
            case .lexicon: "book.closed"
            case .settings: "gearshape"
            }
        }
    }

    /// A provider row's trailing status (SPEC §2.2).
    public enum ProviderStatus: Equatable, Sendable {
        case notSet
        case detected(ms: Double?)
        case tested(ms: Double)
        case testing
        case failed(String)
    }

    public enum Permission: Equatable, Sendable {
        case allowed, waiting, notRequested
    }

    public var section: Section = .history
    public var settings = AppSettings()

    // History
    /// Newest first.
    public var history: [HistoryEntry] = []
    public var selection: HistoryEntry.ID?
    public var search = ""
    /// Entries deleted this session, newest last, for ⌘Z.
    public var deleted: [HistoryEntry] = []
    /// Retarget results for history entries (requestId-based, so only while the daemon remembers them).
    public var retargeting: HistoryEntry.ID?

    // Models
    public var config: SottoConfig?
    public var providers: [ProviderInfo] = []
    public var providerStatus: [ProviderKind: ProviderStatus] = [:]
    /// Providers with a key in the Keychain.
    public var keys: Set<ProviderKind> = []

    // Lexicon
    public var lexicons: [Lexicon] = []

    // Settings and system
    public var openAtLogin = false
    public var microphone: Permission = .notRequested
    public var accessibility: Permission = .notRequested
    /// The daemon couldn't start or keeps crashing: shown as a banner in the window.
    public var engineProblem: SottoError?
    /// A one-line notice in the window (e.g. "Codex prompt copied").
    public var notice: String?

    // Onboarding
    public var onboardingStep = 0
    public var onboardingHotkeyHeld = false
    public var onboardingLastHold: Double?
    public var onboardingLocal: ProviderInfo?
    /// The real compile from onboarding's last step.
    public var onboardingTry: OnboardingTry?

    public struct OnboardingTry: Equatable, Sendable {
        public var utterance: String
        public var result: CompiledPrompt
        public var agent: AgentKind
        public init(utterance: String, result: CompiledPrompt, agent: AgentKind) {
            self.utterance = utterance
            self.result = result
            self.agent = agent
        }
    }

    public var actions = Actions()

    public init() {}

    public struct Actions {
        public var copy: (String) -> Void = { _ in }
        public var insertAgain: (HistoryEntry) -> Void = { _ in }
        public var retarget: (HistoryEntry, AgentKind) -> Void = { _, _ in }
        public var delete: (HistoryEntry) -> Void = { _ in }
        public var undoDelete: () -> Void = {}
        public var setConfig: (SottoConfigPatch) -> Void = { _ in }
        public var saveKey: (ProviderKind, String) -> Void = { _, _ in }
        public var removeKey: (ProviderKind) -> Void = { _ in }
        public var testProvider: (ProviderKind, String?) -> Void = { _, _ in }
        public var refreshProviders: () -> Void = {}
        public var signInToCloud: () -> Void = {}
        public var updateSettings: (AppSettings) -> Void = { _ in }
        public var setOpenAtLogin: (Bool) -> Void = { _ in }
        public var openURL: (URL) -> Void = { _ in }
        public var requestMicrophone: () -> Void = {}
        public var requestAccessibility: () -> Void = {}
        public var openSystemSettings: () -> Void = {}
        public var finishOnboarding: () -> Void = {}
        public init() {}
    }

    public var filteredHistory: [HistoryEntry] { history.filter { $0.matches(search) } }

    public var selectedEntry: HistoryEntry? {
        guard let selection else { return nil }
        return history.first { $0.id == selection }
    }

    /// "Auto · Ollama, qwen3:8b": what `compileModel: "auto"` resolves to, from the first available provider.
    public var autoResolution: String? {
        let order = config?.providerOrder ?? []
        let available = providers.filter(\.available)
        let pick = order.lazy.compactMap { kind in available.first { $0.kind == kind } }.first ?? available.first
        guard let pick else { return nil }
        return [pick.label, pick.models.first?.id].compactMap { $0 }.joined(separator: ", ")
    }

    /// Providers in the user's order, then the rest, for the drag-to-reorder list.
    public var orderedProviders: [ProviderInfo] {
        let order = config?.providerOrder ?? []
        let known = order.compactMap { kind in providers.first { $0.kind == kind } }
        return known + providers.filter { !order.contains($0.kind) }
    }
}
