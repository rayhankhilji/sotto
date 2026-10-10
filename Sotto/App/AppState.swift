import AppKit
import SwiftUI
import SwiftData
import Observation

/// The single app-wide store. Owns services and wires them together.
@MainActor @Observable
final class AppState {
    static let shared = AppState()

    let prefs = Preferences()
    let permissions = Permissions()
    let downloader = ModelDownloader()
    let recorder = AudioRecorder()
    let transcriber = Transcriber()
    let llm = LanguageModel()
    let hotkeys = HotkeyMonitor()
    let container = Persistence.makeContainer()
    let hardware = HardwareProfile.current
    let cloud = SottoCloud()
    let avatar = AvatarStore()
    let recommendation: Recommendation
    let dictation: DictationController
    let router: EngineRouter

    var route: MainRoute = .home
    var showSettings = false
    var showPaywall = false
    var showDemo = false
    var settingsTab: SettingsTab = .general

    private init() {
        recommendation = HardwareProfiler.recommend(for: hardware)
        let router = EngineRouter(prefs: prefs, cloud: cloud, transcriber: transcriber, llm: llm)
        self.router = router
        dictation = DictationController(recorder: recorder, router: router, cloud: cloud, prefs: prefs, container: container)
        downloader.onFinished = { [weak self] tier in
            guard let self, self.prefs.tier == tier.id else { return }
            Task { try? await self.transcriber.load(tier.speech) }
        }
    }

    var activeTier: ModelTier? { prefs.tier.map(ModelCatalog.tier) }
    var isModelReady: Bool { activeTier.map(ModelCatalog.isInstalled) ?? false }
    /// Ready to dictate with the chosen engine.
    var isEngineReady: Bool { router.readiness == nil }

    /// Called once at launch and whenever permissions or the hotkey change.
    func startServices() {
        hotkeys.shortcuts = prefs.shortcuts
        hotkeys.onEvent = { [weak self] event in self?.dictation.handle(event) }
        hotkeys.shouldCaptureCancel = { [weak self] in self?.dictation.wantsCancelKey ?? false }
        // Start listening for shortcuts now, or the moment Accessibility is granted.
        permissions.onAccessibilityGranted = { [weak self] in
            guard let self, !self.hotkeys.isRunning else { return }
            self.hotkeys.start()
        }
        permissions.refresh()
        if permissions.accessibility, !hotkeys.isRunning { hotkeys.start() }
        permissions.startWatching()
        Task {
            await cloud.refresh()
            // Sotto Cloud not reachable yet: don't leave dictation pointing at it.
            if cloud.isReachable == false, prefs.engineMode == .cloud, prefs.onboardingComplete {
                prefs.engineMode = Keychain.get("openai-key")?.isEmpty == false ? .openai : (Keychain.get("groq-key")?.isEmpty == false ? .byok : .local)
            }
        }
        // Resume an interrupted download (e.g. the app quit mid-way).
        if prefs.engineMode == .local, let tier = activeTier, !ModelCatalog.isInstalled(tier), !downloader.isActive { downloader.start(tier) }
        if prefs.engineMode == .local, let tier = activeTier, ModelCatalog.isInstalled(tier.speech) {
            Task.detached(priority: .utility) { [transcriber] in try? await transcriber.load(tier.speech) }
        }
    }

    func selectTier(_ id: ModelTier.ID) {
        let old = activeTier
        prefs.tier = id
        let tier = ModelCatalog.tier(id)
        Task { await transcriber.unload(); await llm.unload() }
        if !ModelCatalog.isInstalled(tier) { downloader.start(tier) }
        _ = old
    }

    func updateShortcuts(_ set: ShortcutSet) {
        prefs.shortcuts = set
        hotkeys.shortcuts = set
    }
}

enum MainRoute: String, CaseIterable, Identifiable {
    case home, dictionary, snippets, style, notes
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: "Home"
        case .dictionary: "Dictionary"
        case .snippets: "Snippets"
        case .style: "Style"
        case .notes: "Notes"
        }
    }
    var symbol: String {
        switch self {
        case .home: "house"
        case .dictionary: "book.closed"
        case .snippets: "text.badge.plus"
        case .style: "character.cursor.ibeam"
        case .notes: "note.text"
        }
    }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, shortcuts, engine, microphone, models, privacy
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "General"
        case .engine: "Engine & Plan"
        case .shortcuts: "Shortcuts"
        case .microphone: "Audio"
        case .models: "Models"
        case .privacy: "Data & Privacy"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .engine: "cloud"
        case .shortcuts: "keyboard"
        case .microphone: "mic"
        case .models: "cpu"
        case .privacy: "lock"
        }
    }
}
