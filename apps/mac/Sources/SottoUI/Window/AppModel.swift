import AppKit
import Observation
import SottoKit

/// State behind the main window and onboarding. The app fills it and wires `actions`; views only read it
/// and call actions, so every view renders from real data in `--snapshot` too.
@MainActor @Observable
public final class AppModel {
    /// The sidebar's pages (DIRECTION-v3 §8). Settings is a sheet over whichever is showing.
    public enum Section: String, CaseIterable, Identifiable, Sendable {
        case home, agents, usage, lexicon, shortcuts
        public var id: String { rawValue }
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    /// The settings sheet's sections.
    public enum SettingsPane: String, CaseIterable, Identifiable, Sendable {
        case general, dictation, models, privacy, account
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .general: "General"
            case .dictation: "Dictation"
            case .models: "Models"
            case .privacy: "Privacy"
            case .account: "Account"
            }
        }
    }

    /// An agent Sotto found on this Mac, with its real icon (Home's headline).
    /// An agent found on this Mac: its app (by bundle id, whose installed icon wins) or its CLI (shown with the
    /// agent's bundled brand icon).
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

    /// The three permissions onboarding asks for, each with its own System Settings pane.
    public enum PermissionKind: Sendable {
        case microphone, speech, accessibility
    }

    /// All three permissions granted: onboarding's permission step moves on by itself.
    public var permissionsGranted: Bool { microphone == .allowed && speech == .allowed && accessibility == .allowed }

    /// Accessibility was still not granted when the user came back from System Settings: offer the fallbacks.
    public var accessibilityStuck = false

    public var section: Section = .home
    /// The settings sheet's section while it's open.
    public var settingsPane: SettingsPane?
    public var settings = AppSettings()
    /// Catalog harnesses installed on this Mac (an app by bundle id or a CLI on disk), in catalog order.
    public var installedHarnesses: [TargetCatalog.Entry] = []
    /// The Shortcuts page is listening for a new talk key; the talk key does nothing meanwhile.
    public var recordingKey = false
    /// The full name of the Mac's user, for the account row. Shown on this Mac only.
    public var userName = ""
    /// Parakeet's on-device model (DIRECTION-v3 §9): the engine choice, the model's state and what the
    /// Settings row offers. nil until the app reads it from disk at launch.
    public var parakeet: TranscriptionEngineStatus?

    // History
    /// Newest first.
    public var history: [HistoryEntry] = []
    /// The row opened in place.
    public var expanded: HistoryEntry.ID?
    public var search = ""
    public var historyFilter: HistoryFilter = .all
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

    /// The plan card's numbers (`account.usage`); nil until it answers, and while no model is set up.
    public var usage: AccountUsage?

    // Usage (SPEC §4.8)
    /// What the agents on this Mac used, as the engine read it from their logs.
    public enum TokenUsageState: Equatable, Sendable {
        /// The engine doesn't serve usage.
        case unavailable
        case loading
        case ready(TokenUsage.Report)
        case failed(String)

        public var report: TokenUsage.Report? {
            if case .ready(let r) = self { return r }
            return nil
        }
    }

    public var tokenUsage: TokenUsageState = .loading
    /// Claude Code's status line (`usage.statusline.status`); nil until read, or when the engine doesn't serve it.
    public var claudeStatusLine: ClaudeStatusLine?
    /// True while the switch's change is with the engine.
    public var statusLineBusy = false
    /// Why the last change didn't take, shown under the switch.
    public var statusLineProblem: String?
    /// The Usage page's period in days (7, 30 or 90).
    public var usagePeriod = TokenUsage.defaultPeriod

    // Lexicon
    /// The pages of built-in terms loaded so far, every field's count, your own terms and the repo's suggestions.
    public var lexicon: RPC.LexiconList.Result?
    /// The repo the suggestions come from: the last one you prompted in.
    public var lexiconRepo: String?

    // Settings and system
    public var openAtLogin = false
    public var microphone: Permission = .notRequested
    public var accessibility: Permission = .notRequested
    public var speech: Permission = .notRequested
    /// The daemon couldn't start or keeps crashing: shown as a banner in the window.
    public var engineProblem: SottoError?
    /// A one-line notice in the window (e.g. "Codex prompt copied").
    public var notice: String?

    // Onboarding (design/app/ONBOARDING.md)
    /// Snapshots: onboarding shows each step at rest, with no develop, drift or entrance.
    public var instant = false
    public var onboardingStep: OnboardingStep = .welcome
    /// The talk key is down while onboarding shows: the Try it step's keycap hint stops pulsing.
    public var onboardingHotkeyHeld = false
    /// The mic's smoothed level on the Microphone step, 0…1.
    public var onboardingLevel = 0.0
    /// Half a second of voice reached the meter on the Microphone step.
    public var onboardingHeard = false
    /// The models servers on this Mac (Ollama, LM Studio) that answered, and whether the look is under way.
    public var onboardingLocals: [ProviderInfo] = []
    public var onboardingScanning = false
    /// The system's microphone or speech dialog is up.
    public var microphoneAsking = false
    public var speechAsking = false
    /// The real overlay's model, so the Try it step draws the pill in its practice field.
    public var onboardingOverlay: OverlayModel?
    /// What the practice field holds; Insert types the prompt into it.
    public var onboardingPractice = ""
    /// The real compile from the Try it step.
    public var onboardingTry: OnboardingTry?
    /// The Try it prompt was inserted into the practice field.
    public var onboardingInserted = false

    /// The steps this Mac shows: Speech Recognition only when dictation runs on Apple's engine.
    public var onboardingFlow: OnboardingFlow {
        OnboardingFlow(needsSpeech: parakeet.map { $0.active == .apple } ?? true)
    }
    /// A real compiler output (design/examples) the welcome step plays on the instrument.
    public var demo: DesignExample?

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
        /// Clears this app's Accessibility entry (a stale one from an earlier build) and asks again.
        public var resetAccessibility: () -> Void = {}
        /// Opens the pane in System Settings › Privacy & Security for one permission.
        public var openPermissionSettings: (PermissionKind) -> Void = { _ in }
        /// Quits and opens Sotto again, for an Accessibility grant this process doesn't see yet.
        public var relaunch: () -> Void = {}
        public var requestSpeech: () -> Void = {}
        public var openSystemSettings: () -> Void = {}
        public var finishOnboarding: () -> Void = {}
        /// Onboarding moved to a step: the Microphone step runs the meter, leaving Accessibility closes its helper.
        public var onboardingStepChanged: (OnboardingStep) -> Void = { _ in }
        /// Closes the drag-to-Accessibility helper panel.
        public var closeAccessibilityHelper: () -> Void = {}
        public var exportHistory: () -> Void = {}
        public var clearHistory: () -> Void = {}
        public var downloadParakeet: () -> Void = {}
        public var cancelParakeetDownload: () -> Void = {}
        public var deleteParakeet: () -> Void = {}
        public var openSoundSettings: () -> Void = {}
        /// Loads built-in terms for a field and query from `offset`; 0 replaces what's shown, more appends a page.
        public var loadLexicon: (_ field: String?, _ query: String, _ offset: Int) -> Void = { _, _, _ in }
        public var setUserTerms: ([UserTerm]) -> Void = { _ in }
        /// Asks for an app and sets it to always prompt (Settings → General, "Where Sotto prompts").
        public var addRouteApp: () -> Void = {}
        /// Reads usage for `usagePeriod` again.
        public var refreshUsage: () -> Void = {}
        /// Routes Claude Code's status line through Sotto (true) or puts the user's back (false). Only the user's
        /// own switch calls it; nil when the engine can't.
        public var setClaudeStatusLine: ((Bool) -> Void)?
        public init() {}
    }

    /// Changes one preference and hands the result to the app, which saves and applies it.
    public func update(_ change: (inout AppSettings) -> Void) {
        var s = settings
        change(&s)
        actions.updateSettings(s)
    }

    public var filteredHistory: [HistoryEntry] { history.filter { $0.matches(search) && historyFilter.matches($0) } }

    /// Home's set-up cards: a first prompt, a model that answers, GitHub (optional), a default agent.
    public var setup: SetupProgress {
        SetupProgress(prompted: history.contains { $0.kind == .prompt }, hasModel: providers.contains(where: \.available),
                      readsGitHub: config?.readGitHub ?? false, choseAgent: settings.choseDefaultAgent)
    }

    /// "Auto · Ollama, qwen3:8b": what `compileModel: "auto"` resolves to, from the first available provider.
    /// Signed in to Sotto Cloud: its key is in the Keychain, or the engine is compiling with it. The sidebar's plan
    /// card and Settings › Account both read this, so they never disagree.
    public var cloudSignedIn: Bool { keys.contains(.sottoCloud) || usage?.kind == .cloud }

    public var autoResolution: String? {
        let order = config?.providerOrder ?? []
        let available = providers.filter(\.available)
        let pick = order.lazy.compactMap { kind in available.first { $0.kind == kind } }.first ?? available.first
        guard let pick else { return nil }
        return [pick.label, pick.models.first?.id].compactMap { $0 }.joined(separator: ", ")
    }

    /// Local models found on this Mac first, then keyed providers, then Sotto Cloud.
    public var orderedProviders: [ProviderInfo] {
        func rank(_ p: ProviderInfo) -> Int { p.local ? (p.available ? 0 : 1) : p.kind == .sottoCloud ? 3 : 2 }
        return providers.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }
}
