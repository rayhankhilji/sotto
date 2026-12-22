import AVFoundation
import AppKit
import SottoKit
import SottoUI
import UniformTypeIdentifiers

/// The imperative shell: feeds key, speech and daemon events into the pure `DictationSession` and performs
/// the effects it returns. Everything here runs on the main actor.
@MainActor
final class AppController {
    private let settingsStore = SettingsStore()
    private var settings: AppSettings
    private var session = DictationSession()
    private var gesture: GestureRecognizer
    private let overlay = OverlayModel()
    private let app = AppModel()
    private let daemon: DaemonClient
    private let history = HistoryStore(url: HistoryStore.defaultURL())
    private let tap = HotkeyTap()
    private let audio = AudioCapture()
    private let inserter = Inserter()
    private lazy var panel = OverlayPanel(model: overlay)
    private let cornerModel = CornerBadgeModel()
    private lazy var cornerDock = CornerDockPanel(model: cornerModel)
    private lazy var windows = WindowManager(model: app)
    private var statusItem: StatusItemController?

    private var recognizer: Recognizer?
    /// Parakeet's files and memory. Its state is mirrored in `speechModel` for engine choice and Settings.
    private lazy var parakeet = ParakeetModel(root: ParakeetModel.defaultRoot()) { [weak self] loaded in
        guard let self else { return }
        Task { @MainActor in self.speechModelLoaded(loaded) }
    }
    private var speechModel = SpeechModelState.notDownloaded
    private var speechModelInMemory = false
    private var speechDownload: Task<Void, Never>?
    /// This utterance's audio, for the error card's playback only.
    private var tape: Tape?
    private let tapePlayer = TapePlayer()
    private var capture: ContextProbe.Capture?
    /// The session whose chat model picker was read, what it showed (model, and repo on a coding agent's page),
    /// and whether the read looked for the repo button.
    private var pickedModel: (session: Int, reading: ModelPicker.Reading, repoSearched: Bool)?
    private let browserAccess = BrowserAccess()
    private let browserAsker = AppleEventsURLAsker()
    private var context: Task<ContextPack?, Never>?
    /// The user's project picks for this run, by browser tab or editor window.
    private var projects = ProjectMemory()
    private var compiles: [String: Task<Void, Never>] = [:]
    /// What compile.run took and returned for recent prompts, by requestId, so history can keep it for
    /// `compile.retarget`'s `restore`. Only the last few: a session records within seconds.
    private var restores: [(id: String, restore: RetargetRestore)] = []
    /// Samples the input level at 30 Hz while listening; nil otherwise.
    private var levelTask: Task<Void, Never>?
    private var keyMonitor: Any?
    /// While "Ask follow up" is held with the mouse: waits for the button's release anywhere (`watchFollowUpRelease`).
    private var releaseMonitors: [Any] = []
    private var permissionTimer: Timer?
    private var accessibilityRequested = false
    private var talkKeyDown = false
    /// The modifier flags of the last `flagsChanged` the tap saw, device bits included (which ⌘ is down).
    private var lastRawFlags: UInt64 = 0
    /// "Pause" in the menu bar: the talk key does nothing until it's turned off.
    private var paused = false
    /// The drag-to-Accessibility panel beside System Settings (ONBOARDING.md §3.4).
    private let accessibilityHelper = AccessibilityHelper()
    /// Seconds of voice the Microphone step's meter has heard, and whether the meter has the mic.
    private var heardFor = 0.0
    private var meterRunning = false
    /// The last app the user worked in that isn't Sotto, for "Insert again" from the window or menu.
    private var lastExternalApp: NSRunningApplication?

    // The prompt coach: suggestions for what the user types into an agent's input (`PromptCoach`).
    private var coach = PromptCoach()
    private let coachModel = CoachModel()
    private lazy var coachPanel = CoachPanel(model: coachModel)
    /// The field the current suggestion is for.
    private var coachField: CoachProbe.Field?
    /// Where that field is, as a voice compile would see it: its target and context come from here.
    private var coachSituation: Situation?
    /// Waits out the typing pause; restarted by every keystroke in an app the coach could watch.
    private var coachPause: Task<Void, Never>?
    private var coachRequests: [String: Task<Void, Never>] = [:]
    /// The context gathered for a place, reused for a minute so each pause doesn't gather again.
    private var coachContext: (situation: Situation, at: Double, pack: Task<ContextPack?, Never>)?
    /// While something shows: retracts it once focus leaves the field.
    private var coachFocusTimer: Timer?
    /// The engine answered -32601: it doesn't write suggestions. Cleared when it restarts.
    private var coachUnsupported = false

    init() {
        settings = settingsStore.load()
        gesture = GestureRecognizer(doubleTapEnabled: settings.doubleTapHandsFree)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let environment = DaemonEnvironment.make(from: ProcessInfo.processInfo.environment)
        let located = Result { try DaemonLocator.locate(bundleURL: Bundle.main.bundleURL, environment: environment) }
        daemon = DaemonClient(options: .init(clientVersion: version)) {
            ProcessTransport(executable: try located.get(), environment: environment)
        }
    }

    // MARK: Lifecycle

    func start() {
        app.settings = settings
        app.userName = NSFullUserName()
        applyAppearance(settings.appearance)
        app.openAtLogin = LoginItem.isEnabled
        app.demo = Self.loadDemo()
        wireActions()
        session.reviewBeforeInserting = settings.reviewBeforeInserting
        _ = panel // created once, up front, and reused
        overlay.send = { [weak self] event in
            guard let self else { return }
            // Held with the mouse: the card goes once the pill is back, taking the button's gesture with it, so its
            // release is watched for here instead.
            if case .startFollowUp(.hold) = event { self.watchFollowUpRelease() }
            self.send(event)
        }
        overlay.chooseProject = { [weak self] project in self?.chooseProject(project) }
        overlay.copy = { Inserter.copy($0) }
        coachModel.swap = { [weak self] in self?.coachSend(.tab) }
        coachModel.dismiss = { [weak self] in self?.coachSend(.escape) }
        MainMenu.install(settings: #selector(MenuTarget.openSettings(_:)), target: MenuTarget.shared)
        MenuTarget.shared.openSettings = { [weak self] in self?.showWindow(settings: .general) }
        statusItem = StatusItemController(actions: statusActions())
        setUpCornerIcon()
        observeWorkspace()
        browserAccess.start()
        installKeyMonitor()
        startDaemon()
        Task { await loadHistory() }
        Task { await self.prepareSpeech() }
        let tapStarted = tap.start()
        // Read permissions before onboarding shows: resuming on Accessibility after "Restart Sotto" shows Allowed at
        // once rather than a second later.
        pollPermissions()
        if !tapStarted || !settings.onboardingComplete {
            showOnboarding()
        }
        startPermissionPolling()
    }

    func shutdown() {
        browserAccess.reset()
        tap.stop()
        audio.stop()
        Task { await daemon.stop() }
    }

    /// Every route to the main window (Dock click, menu bar, corner icon, Settings) comes here. Until onboarding
    /// completes it brings onboarding forward instead, so the dashboard never shows behind or before it.
    func showWindow(_ section: AppModel.Section? = nil, settings pane: AppModel.SettingsPane? = nil) {
        switch WindowRoute.forShowMain(onboardingComplete: settings.onboardingComplete,
                                       onboardingVisible: windows.onboardingVisible) {
        case .onboarding: showOnboarding()
        case .main:
            app.installedHarnesses = AgentDetector.detect()
            windows.showMain(section, settings: pane)
        }
    }

    /// Opens onboarding where it was left: on screen, it's only brought forward; after a relaunch it resumes the
    /// saved step.
    private func showOnboarding() {
        if !windows.onboardingVisible {
            if settings.onboardingComplete {
                // Done before, shown again because something was revoked: open where it's missing, not at Welcome.
                var missing: Set<OnboardingStep> = []
                if app.microphone != .allowed { missing.insert(.microphone) }
                if app.speech != .allowed { missing.insert(.speech) }
                if app.accessibility != .allowed { missing.insert(.accessibility) }
                app.onboardingStep = app.onboardingFlow.reopen(missing: missing)
            } else {
                app.onboardingStep = app.onboardingFlow.resume(settings.onboardingResumeStep)
            }
        }
        app.onboardingOverlay = overlay
        windows.showOnboarding(alone: !settings.onboardingComplete)
        Task { await refreshProviders() }
    }

    // MARK: Talk key

    private func tapEvent(_ event: HotkeyTap.Event) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        switch event {
        case .flags(let code, let flags):
            lastRawFlags = flags
            guard settings.hotkey.matches(keyCode: code), !paused, !app.recordingKey else { return false }
            let down = settings.hotkey.isDown(rawFlags: flags)
            guard down != talkKeyDown else { return false }
            talkKeyDown = down
            if windows.onboardingVisible {
                app.onboardingHotkeyHeld = down
                // The Microphone step's meter has the mic; a session there would fight it.
                if app.onboardingStep == .microphone { return false }
            }
            if let out = down ? gesture.keyDown(at: now) : gesture.keyUp(at: now) { later { $0.gestured(out) } }
            return false
        case .keyDown(let code, let flags, let synthetic):
            if code == CardKeys.Code.escape {
                if let out = gesture.escape() {
                    later { $0.gestured(out) }
                    return true
                }
                switch session.phase {
                case .listening, .transcribing, .compiling:
                    later { $0.send(.cancel) }
                    return true
                default:
                    return synthetic ? false : coachKey(code, rawFlags: flags)
                }
            }
            if gesture.isActive, let out = gesture.otherKey(at: now) { later { $0.gestured(out) } }
            return synthetic ? false : coachKey(code, rawFlags: flags)
        }
    }

    /// Runs session work after the tap callback returns. The callback blocks the system's keyboard input
    /// until it does, and starting a session probes Accessibility (each call may wait up to 0.25 s), which
    /// would stall typing and get the tap disabled by timeout. The main queue keeps the gestures in order.
    private func later(_ work: @escaping @MainActor @Sendable (AppController) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            work(self)
        }
    }

    private func gestured(_ out: GestureRecognizer.Output) {
        switch out {
        case .startHold: begin(.hold)
        case .startHandsFree: begin(.handsFree)
        case .finish: send(.finishSpeaking)
        case .discard: send(.discardSpeaking)
        case .cancel: send(.cancel)
        }
    }

    private func begin(_ mode: DictationSession.InputMode) {
        // The voice overlay takes the screen: the coach steps aside, and its pause waits for the next keystroke.
        coachPause?.cancel()
        coachSend(.retract)
        // fn with ⌘ on a card: Ask follow up, in the card's own place.
        // ⌘ beyond the talk key itself: with Right ⌘ as the talk key, only the left ⌘ counts.
        if case .ready(let r) = session.phase, !r.editing, settings.hotkey.commandHeldBeyond(rawFlags: lastRawFlags) {
            send(.startFollowUp(mode))
            return
        }
        var situation: Situation
        if case .question = session.phase, let s = session.situation {
            // Speaking an answer: keep the original place and insertion target.
            situation = s
        } else if tryingInOnboarding {
            // Onboarding's Try it: a real compile, shown in the practice field instead of inserted.
            let agent = app.config?.defaultTarget.agent ?? .claudeCode
            situation = Situation(app: AppContext(bundleId: Bundle.main.bundleIdentifier, name: "Sotto", agent: agent), cwd: nil,
                                  route: .compile(Target(agent: agent)))
            capture = nil
        } else {
            let c = ContextProbe.capture(overrides: settings.routeOverrides, promptAgent: app.config?.defaultTarget.agent ?? .claudeCode)
            capture = c
            situation = c.situation.overriding(target: settings.targetOverride)
        }
        show(situation)
        overlay.appIcon = capture?.app?.icon
        send(mode == .hold ? .startHold(situation) : .startHandsFree(situation))
        if let lookup = capture?.browser { askBrowser(lookup) }
        readModel(situation)
    }

    /// The pill's reading of where the words go. Set here, not in `gather`: dictation never gathers context,
    /// and its pill still shows the app.
    private func show(_ situation: Situation) {
        overlay.dictating = situation.route == .dictate
        overlay.agent = situation.app.agent
        overlay.repoName = situation.cwd.map { ($0 as NSString).lastPathComponent }
        overlay.project = nil
        overlay.contextNote = nil
        overlay.packModel = nil
    }

    /// A browser whose page Accessibility couldn't name (a Chromium tree not built yet): ask it for the tab's
    /// address while the user speaks, and route again if it answers in time (`BrowserPageProbe`).
    private func askBrowser(_ lookup: ContextProbe.BrowserLookup) {
        let id = session.session
        let asker = browserAsker
        Task {
            let found = await BrowserPageProbe.resolve(evidence: lookup.evidence, title: lookup.title, bundleId: lookup.bundleId,
                                                       asking: asker)
            guard found.source == .appleEvents, self.session.session == id, case .listening = self.session.phase else { return }
            let picked = self.pickedModel?.session == id ? self.pickedModel?.reading : nil
            let refined = lookup.situation(for: found.page).overriding(target: self.settings.targetOverride)
                .withPicker(picked ?? ModelPicker.Reading())
            self.capture?.situation = refined
            self.send(.refine(refined, session: id))
            if self.session.situation == refined { self.show(refined) }
            // A tab that turned out to be a chat: read its picker now.
            self.readModel(refined)
        }
    }

    /// A web chat or desktop chat app: read the model its picker shows while the user speaks (`ModelProbe`), so
    /// the prompt is written for that model. Once per session, and not under the menu bar's fixed target, which
    /// compiles for another agent anyway.
    private func readModel(_ situation: Situation) {
        guard settings.targetOverride == nil, situation.readsModelPicker, let pid = capture?.app?.processIdentifier else { return }
        let id = session.session
        // Once per session, and once more if the page turned out to be a coding agent's (its repo button).
        let repo = situation.readsRepoButton
        let earlier = pickedModel?.session == id ? pickedModel : nil
        if let earlier, earlier.repoSearched || !repo { return }
        pickedModel = (id, earlier?.reading ?? ModelPicker.Reading(), repo)
        Task {
            var reading = await Task.detached { ModelProbe.read(pid: pid, repo: repo) }.value
            reading.model = reading.model ?? earlier?.reading.model
            guard reading.model != nil || reading.repo != nil, self.session.session == id, case .listening = self.session.phase,
                  let current = self.session.situation else { return }
            self.pickedModel = (id, reading, repo)
            let refined = current.withPicker(reading)
            self.capture?.situation = refined
            self.send(.refine(refined, session: id))
        }
    }

    // MARK: Session

    private func send(_ event: DictationSession.Event) {
        let effects = session.handle(event)
        sync()
        for effect in effects { perform(effect) }
    }

    private func perform(_ effect: DictationSession.Effect) {
        switch effect {
        case .startCapture: startCapture()
        case .stopCapture(let transcribe): stopCapture(transcribe: transcribe)
        case .gatherContext(let s): gather(s)
        case .compile(let id, let utterance, let target, let mode, let answers):
            compile(id: id, utterance: utterance, target: target, mode: mode, answers: answers)
        case .cancelCompile(let id):
            compiles[id]?.cancel()
            compiles[id] = nil
        case .retarget(let id, let target): retarget(id: id, target: target)
        case .insert(let text, let submit): insert(text, submit: submit)
        case .record(let entry): record(entry)
        case .perform(let action, let text): performAction(action, text: text)
        case .scheduleDismiss(let s, let after):
            Task {
                try? await Task.sleep(for: after)
                self.send(.dismiss(session: s))
            }
        }
    }

    /// Mirrors the session into the overlay, the panel and the menu bar.
    private func sync() {
        let phase = session.phase
        let previous = overlay.phase
        overlay.phase = phase
        refreshCornerState()
        let anchor = capture?.anchor
        switch phase {
        case .idle, .cancelled:
            panel.dismiss()
            statusItem?.set(.idle)
            tapePlayer.stop()
            tape = nil
        case .listening:
            // On Try it the pill draws in the practice field instead (TryStage).
            if tryingInOnboarding { panel.dismiss() } else { panel.present(key: false, at: anchor) }
            statusItem?.set(.listening)
        case .transcribing, .compiling:
            if tryingInOnboarding { panel.dismiss() } else { panel.present(key: false, at: anchor) }
            statusItem?.set(.compiling)
        case .question, .failed:
            if case .failed(let f) = phase, f.error.isAudio, let tape {
                overlay.play = { [weak self] in
                    guard let self else { return }
                    self.overlay.playing = self.tapePlayer.toggle(tape) { [weak self] in self?.overlay.playing = false }
                }
            }
            panel.present(key: true, at: anchor)
            statusItem?.set(.idle)
        case .ready(let r):
            if tryingInOnboarding {
                app.onboardingInserted = false
                app.onboardingTry = AppModel.OnboardingTry(utterance: r.utterance, result: r.result, agent: r.target.agent)
                send(.cancel)
                return
            }
            // The pager steps back through the last compiles (prompts only, newest first).
            if case .ready = previous {} else { overlay.recent = Array(app.history.lazy.filter { $0.kind == .prompt }.prefix(9)) }
            panel.present(key: true, at: anchor)
            statusItem?.set(.idle)
        case .inserted:
            // Text is pasted first (the insert effect runs after this); the pill folds and flashes over it.
            panel.relinquishKey()
            panel.present(key: false, at: anchor)
            statusItem?.set(.idle)
        }
        if gesture.isActive, !phase.isListening { gesture.sessionEnded() }
        if PhaseName(previous) != PhaseName(phase) { announce(phase) }
    }

    private func announce(_ phase: DictationSession.Phase) {
        // SPEC §3.9: "Listening, Ghostty" on arm, "Writing the prompt" on release, then the card's title or
        // the prompt's first line.
        let text: String? = switch phase {
        case .listening: ["Listening", capture?.app?.localizedName].compactMap { $0 }.joined(separator: ", ")
        case .compiling: overlay.dictating ? nil : "Writing the prompt"
        case .question(let a): a.question.question
        case .ready(let r): r.text.split(separator: "\n").first.map(String.init) ?? "Prompt ready"
        case .inserted(let i): i.terms > 0 ? "Inserted, \(i.terms) terms added" : "Inserted"
        case .failed(let f): "\(f.error.title). \(f.error.message)"
        default: nil
        }
        guard let text else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    // MARK: Audio and speech

    private func startCapture() {
        let engine = ActiveSpeechEngine.resolve(settings.speechEngine, model: speechModel, parakeetSupported: ParakeetModel.supported)
        let recognizer: Recognizer = switch engine {
        case .parakeet: ParakeetRecognizer(model: parakeet)
        case .apple: AppleRecognizer()
        case .provider(let kind): ProviderRecognizer(provider: kind, daemon: daemon)
        }
        self.recognizer = recognizer
        overlay.beginUtterance()
        tapePlayer.stop()
        let tape = Tape(passingTo: recognizer)
        self.tape = tape
        do {
            try audio.start(sink: tape)
        } catch {
            self.recognizer = nil
            self.tape = nil
            send(.failed(.noMicrophone))
            return
        }
        startLevelSampling()
        let s = session.session
        Task {
            do {
                try await recognizer.start { transcript in await self.partial(transcript, session: s) }
            } catch {
                self.noteSpeechModelFailure(error)
                guard self.session.session == s, self.session.phase.isListening else { return }
                self.send(.failed(Self.speechError(error)))
            }
        }
    }

    private func partial(_ transcript: Transcript, session s: Int) {
        guard session.session == s, session.phase.isListening else { return }
        send(.partial(transcript.text))
    }

    private func stopCapture(transcribe: Bool) {
        audio.stop()
        levelTask?.cancel()
        levelTask = nil
        guard let recognizer else { return }
        self.recognizer = nil
        let s = session.session
        Task {
            guard transcribe else {
                await recognizer.cancel()
                return
            }
            do {
                let text = try await recognizer.finish()
                guard self.session.session == s else { return }
                self.send(.transcribed(text))
            } catch {
                self.noteSpeechModelFailure(error)
                guard self.session.session == s else { return }
                self.send(.failed(Self.speechError(error)))
            }
        }
    }

    private static func speechError(_ error: Error) -> SottoError {
        switch error {
        case SpeechFailure.unsupportedLocale:
            let language = Locale.current.localizedString(forLanguageCode: Locale.current.language.languageCode?.identifier ?? "") ?? "this language"
            return .speechUnsupported(language: language)
        case let e as DaemonError:
            return e.userFacing(hasWords: false)
        case ParakeetModel.Failure.load:
            return .speechModelFailed
        default:
            return .speechFailed
        }
    }

    /// Onboarding's Try it step: the talk key compiles into the practice field.
    private var tryingInOnboarding: Bool { windows.onboardingVisible && app.onboardingStep == .tryIt }

    /// The Microphone step's meter: once the microphone is allowed, it runs into nothing while the step shows,
    /// and half a second of voice counts as heard. No audio is kept. It never runs during a session.
    private func updateOnboardingMeter() {
        let idle = session.phase == .idle || session.phase == .cancelled
        let on = windows.onboardingVisible && app.onboardingStep == .microphone && app.microphone == .allowed && idle
        guard on != meterRunning else { return }
        meterRunning = on
        levelTask?.cancel()
        levelTask = nil
        guard on else {
            audio.stop()
            app.onboardingLevel = 0
            return
        }
        do { try audio.start(sink: DiscardAudio()) } catch {
            meterRunning = false
            return
        }
        let meter = audio.meter
        let smoother = OverlayModel()
        heardFor = 0
        levelTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                smoother.push(level: LevelSmoother.normalized(rms: meter.value))
                self.app.onboardingLevel = smoother.level
                self.heardFor = smoother.level > 0.12 ? self.heardFor + 0.033 : max(0, self.heardFor - 0.033)
                if self.heardFor >= 0.5 { self.app.onboardingHeard = true }
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    /// Feeds the meter the tap's level 30 times a second (the overlay smooths it: 50 ms attack, 180 ms
    /// release). Runs only while listening; the audio engine itself stops with the capture.
    private func startLevelSampling() {
        levelTask?.cancel()
        let meter = audio.meter
        levelTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.overlay.push(level: LevelSmoother.normalized(rms: meter.value))
                self.statusItem?.level(self.overlay.level)
                self.cornerModel.level = self.overlay.level
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    // MARK: Speech model

    /// Launch: read Parakeet's state from disk, warm it if Settings asks and it's the engine in use, and
    /// otherwise fetch Apple's on-device model so the first utterance doesn't wait.
    private func prepareSpeech() async {
        let model = parakeet
        let state = ParakeetModel.supported ? await Task.detached { model.stateOnDisk() }.value : .notDownloaded
        setSpeechModel(state)
        warmSpeech()
    }

    private func warmSpeech() {
        let supported = ParakeetModel.supported
        switch ActiveSpeechEngine.resolve(settings.speechEngine, model: speechModel, parakeetSupported: supported) {
        case .apple:
            Task.detached { try? await AppleRecognizer.prepare() }
        case .parakeet:
            guard SpeechModelResidency.prewarmAtLaunch(model: speechModel, setting: settings.prewarmSpeechModel,
                                                       choice: settings.speechEngine, parakeetSupported: supported) else { return }
            let model = parakeet
            Task {
                do {
                    try await model.load()
                    await model.utteranceEnded()
                } catch {
                    self.noteSpeechModelFailure(error)
                }
            }
        case .provider:
            break
        }
    }

    private func setSpeechModel(_ state: SpeechModelState) {
        speechModel = state
        app.parakeet = TranscriptionEngineStatus(choice: settings.speechEngine, model: state, parakeetSupported: ParakeetModel.supported,
                                                 loaded: speechModelInMemory)
    }

    private func speechModelLoaded(_ loaded: Bool) {
        speechModelInMemory = loaded
        setSpeechModel(speechModel)
    }

    /// Parakeet's files are there but didn't load: Settings says so, and Apple's recogniser takes the next
    /// utterance (`ActiveSpeechEngine.resolve`).
    private func noteSpeechModelFailure(_ error: Error) {
        guard case ParakeetModel.Failure.load(let detail) = error else { return }
        setSpeechModel(.failed(.load(detail)))
    }

    private func downloadSpeechModel() {
        guard speechDownload == nil, ParakeetModel.supported else { return }
        setSpeechModel(.downloading(fraction: 0))
        let model = parakeet
        speechDownload = Task {
            do {
                try await model.download { fraction in
                    Task { @MainActor in self.speechDownloadProgress(fraction) }
                }
                let bytes = await Task.detached { model.diskBytes() }.value
                self.setSpeechModel(.ready(diskBytes: bytes))
                self.warmSpeech()
            } catch {
                // Cancelled: the partial files stay, and the next download resumes them.
                self.setSpeechModel(Task.isCancelled ? .notDownloaded : .failed(.download(error.localizedDescription)))
            }
            self.speechDownload = nil
        }
    }

    private func speechDownloadProgress(_ fraction: Double) {
        guard case .downloading(let shown) = speechModel, fraction > shown else { return }
        setSpeechModel(.downloading(fraction: fraction))
    }

    private func cancelSpeechModelDownload() {
        speechDownload?.cancel()
    }

    private func deleteSpeechModel() {
        let download = speechDownload
        download?.cancel()
        let model = parakeet
        Task {
            // Let a cancelled download stop writing first, so no partial file is left behind.
            await download?.value
            try? await model.delete()
            self.setSpeechModel(model.stateOnDisk())
        }
    }

    // MARK: Daemon work

    /// Key-down: gather context and warm the provider while the user is still talking. Warming is
    /// fire-and-forget: nothing waits on it, and a failure only means a cold connection.
    private func gather(_ s: Situation) {
        let daemon = self.daemon
        let warmTarget = s.warmTarget
        Task.detached { _ = try? await daemon.warm(target: warmTarget) }
        let params = RPC.ContextGather.Params(s, project: projects.pick(for: s))
        let task = Task<ContextPack?, Never> { try? await daemon.gatherContext(params) }
        context = task
        showContext(task)
    }

    /// The pack's project chip, notes and repo name, once it arrives for this session.
    private func showContext(_ task: Task<ContextPack?, Never>) {
        let id = session.session
        Task {
            guard let pack = await task.value, self.session.session == id else { return }
            if let repo = pack.repo { self.overlay.repoName = repo.name }
            self.overlay.project = ProjectChip(pack.project)
            self.overlay.contextNote = ProjectChip.note(pack.notes)
            self.overlay.packModel = pack.model
        }
    }

    /// The chip's menu: gather again for the chosen project, remember it for this tab or window, and compile the
    /// prompt on screen again with it.
    private func chooseProject(_ project: String) {
        guard let s = session.situation else { return }
        projects.remember(project, for: s)
        let daemon = self.daemon
        let params = RPC.ContextGather.Params(s, project: project)
        let task = Task<ContextPack?, Never> { try? await daemon.gatherContext(params) }
        context = task
        showContext(task)
        let id = session.session
        Task {
            _ = await task.value
            guard self.session.session == id, case .ready = self.session.phase else { return }
            self.send(.recompile)
        }
    }

    private func compile(id: String, utterance: String, target: Target, mode: CompileMode, answers: [String: String]) {
        overlay.dictating = mode == .verbatim
        let contextTask = context
        let app = session.situation?.app
        let learn = self.app.config?.learn ?? false
        let daemon = self.daemon
        compiles[id] = Task {
            let pack = await contextTask?.value ?? ContextPack.minimal(app: app)
            let request = CompileRequest(utterance: utterance, target: target, context: pack, mode: mode,
                                         learn: mode == .verbatim ? nil : learn, answers: answers.isEmpty ? nil : answers)
            do {
                let result = try await daemon.compile(request, requestId: id, onPreview: { [weak self] prompt in
                    guard let self else { return }
                    // On Try it the practice card waits for the result; the overlay stays down.
                    Task { @MainActor in if !self.tryingInOnboarding { self.send(.preview(requestId: id, prompt: prompt)) } }
                }) { [weak self] stage, detail in
                    guard let self else { return }
                    Task { @MainActor in self.progress(id, stage, detail) }
                }
                if case .prompt(let p) = result { self.keepRestore(id, RetargetRestore(request: request, result: p)) }
                self.send(.compiled(requestId: id, result))
            } catch is CancellationError {
                // The user moved on; the session already has.
            } catch let e as DaemonError {
                self.send(.daemonFailed(requestId: id, e.userFacing(hasWords: true)))
            } catch {
                self.send(.daemonFailed(requestId: id, DaemonError.badResponse(method: "compile.run", detail: String(describing: error)).userFacing(hasWords: true)))
            }
            self.compiles[id] = nil
        }
    }

    private func progress(_ id: String, _ stage: CompileStage, _ detail: String?) {
        guard case .compiling(let c) = session.phase, c.requestId == id else { return }
        overlay.stageStarted(stage, detail: detail)
        send(.progress(requestId: id, stage: stage))
    }

    private func retarget(id: String, target: Target) {
        let daemon = self.daemon
        Task {
            do {
                let restore = self.restores.last { $0.id == id }?.restore
                let result = try await daemon.retarget(requestId: id, target: target, restore: restore)
                if case .prompt(let p) = result, let restore { self.keepRestore(id, restore.retargeted(to: target, result: p)) }
                self.send(.retargeted(requestId: id, result))
            } catch let e as DaemonError {
                self.send(.daemonFailed(requestId: id, e.userFacing(hasWords: true)))
            } catch {
                self.send(.daemonFailed(requestId: id, DaemonError.badResponse(method: "compile.retarget", detail: "").userFacing()))
            }
        }
    }

    // MARK: Insertion and history

    private func insert(_ text: String, submit: Bool) {
        coachSend(.inserted(text: text))
        let target = capture?.app
        let name = session.situation?.app.agent?.productName ?? session.situation?.app.name ?? "the app"
        Task {
            do {
                try await inserter.insert(text, into: target, submit: submit)
            } catch Inserter.Failure.noAccessibility {
                self.send(.insertFailed(.noAccessibility))
            } catch {
                self.send(.insertFailed(.insertFailed(app: name)))
            }
        }
    }

    private func keepRestore(_ id: String, _ restore: RetargetRestore) {
        restores.removeAll { $0.id == id }
        restores.append((id, restore))
        if restores.count > 4 { restores.removeFirst(restores.count - 4) }
    }

    private func record(_ entry: HistoryEntry) {
        var entry = entry
        // An edited prompt still retargets from what the compiler wrote; the edit is dropped, as on the card.
        if entry.kind == .prompt, let id = entry.requestId { entry.restore = restores.last { $0.id == id }?.restore }
        app.history.insert(entry, at: 0)
        Task { try? await history.append(entry) }
    }

    private func loadHistory() async {
        app.history = (try? await history.all()) ?? []
    }

    private func performAction(_ action: RecoveryAction, text: String?) {
        switch action {
        case .copyText: if let text { Inserter.copy(text) }
        case .openModels: showWindow(settings: .models)
        case .openSettings: showWindow(settings: .general)
        case .openMicrophoneSettings: Permissions.open(.microphone)
        case .openAccessibilitySettings: Permissions.open(.accessibility)
        case .openSoundSettings: Permissions.open(.sound)
        case .restartEngine: startDaemon()
        case .tryAgain, .insertAsSpoken, .insertAgain: break // handled inside the session
        }
    }

    /// Finishes a follow-up held with the mouse on the button's release. While listening the panel ignores the mouse
    /// and the card (with its drag gesture) is gone after about 0.6 s, so the release can land on any app: a local
    /// monitor sees it over Sotto's windows, a global one elsewhere.
    private func watchFollowUpRelease() {
        stopWatchingFollowUpRelease()
        // Only this follow-up: a talk-key session started since has its own way to finish.
        let id = session.session
        let released: @MainActor () -> Void = { [weak self] in
            guard let self, !self.releaseMonitors.isEmpty else { return }
            self.stopWatchingFollowUpRelease()
            if self.session.session == id, self.session.phase.isListening { self.send(.finishSpeaking) }
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp, handler: { event in
            MainActor.assumeIsolated { released() }
            return event
        }) { releaseMonitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { _ in
            MainActor.assumeIsolated { released() }
        }) { releaseMonitors.append(global) }
    }

    private func stopWatchingFollowUpRelease() {
        for monitor in releaseMonitors { NSEvent.removeMonitor(monitor) }
        releaseMonitors.removeAll()
    }

    // MARK: Card keys

    private func installKeyMonitor() {
        // Local monitors run on the main thread, before the panel's views see the key. ⌥ held swaps the
        // card's primary to "Insert what I said", ⌘ held to "Insert and send"; any key hides the hint.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            if event.type == .flagsChanged {
                self.overlay.optionHeld = event.modifierFlags.contains(.option)
                self.overlay.commandHeld = event.modifierFlags.contains(.command)
                return event
            }
            self.overlay.dismissHint()
            return self.cardKey(event) ? nil : event
        }
    }

    /// Keys on the sheet. Returns true when handled.
    private func cardKey(_ event: NSEvent) -> Bool {
        let code = event.keyCode
        let flags = UInt64(event.modifierFlags.rawValue)
        let cmd = event.modifierFlags.contains(.command)
        let isReturn = code == CardKeys.Code.returnKey || code == CardKeys.Code.keypadEnter

        if case .ready(let r) = session.phase {
            if r.editing {
                if code == CardKeys.Code.escape {
                    send(.commitEdit(overlay.draft))
                    return true
                }
                if isReturn, cmd {
                    send(.commitEdit(overlay.draft))
                    send(.insert(submit: true))
                    return true
                }
                if cmd, let action = Self.editAction(event.charactersIgnoringModifiers) {
                    NSApp.sendAction(action, to: nil, from: nil)
                    return true
                }
                return false // typing goes to the editor
            }
            if isReturn, !event.modifierFlags.contains(.control) {
                // The pager may be on an earlier prompt; the model knows which text is on screen.
                if event.modifierFlags.contains(.option) {
                    overlay.insertSpoken(submit: cmd)
                } else {
                    overlay.confirmPressed()
                    overlay.insert(submit: cmd)
                }
                return true
            }
            if code == Keys.tab, overlay.page == 0, let current = overlay.target, let i = CardKeys.targets.firstIndex(of: current) {
                // ⇥ cycles the agent tabs: a re-render, no model call.
                let step = event.modifierFlags.contains(.shift) ? -1 : 1
                send(.retarget(CardKeys.targets[(i + step + CardKeys.targets.count) % CardKeys.targets.count]))
                return true
            }
            if code == Keys.left || code == Keys.right {
                // The pager: ← earlier, → later. (The editor, the card's one text field, took its keys above.)
                overlay.turnPage(older: code == Keys.left)
                return true
            }
            if cmd, code == Keys.c {
                // ⌘C copies the prompt on screen (the card has no text selection to copy instead).
                overlay.copyShown()
                return true
            }
            if !cmd, code == Keys.c || code == Keys.r {
                if code == Keys.c { overlay.copyShown() } else { overlay.recompile() }
                return true
            }
        }
        if case .question(let a) = session.phase, code == Keys.up || code == Keys.down {
            let n = a.question.options.count
            let current = overlay.questionSelection ?? (code == Keys.down ? -1 : n)
            overlay.questionSelection = min(max(current + (code == Keys.down ? 1 : -1), 0), n - 1)
            return true
        }
        if let e = CardKeys.event(keyCode: code, rawFlags: flags, phase: session.phase, selection: overlay.questionSelection) {
            // A chosen option shows its row filled before the card folds (the model sends the answer).
            if case .question(let a) = session.phase, case .answer(let option) = e, let i = a.question.options.firstIndex(of: option) {
                overlay.choose(i)
            } else {
                send(e)
            }
            return true
        }
        // ⌘ shortcuts pass through (⌘C copies a selection); plain keys do nothing on a sheet.
        return !cmd
    }

    private static func editAction(_ chars: String?) -> Selector? {
        switch chars?.lowercased() {
        case "c": #selector(NSText.copy(_:))
        case "v": #selector(NSText.paste(_:))
        case "x": #selector(NSText.cut(_:))
        case "a": #selector(NSText.selectAll(_:))
        case "z": Selector(("undo:"))
        default: nil
        }
    }

    private enum Keys {
        static let tab: UInt16 = 48
        static let c: UInt16 = 8
        static let r: UInt16 = 15
        static let left: UInt16 = 123
        static let right: UInt16 = 124
        static let down: UInt16 = 125
        static let up: UInt16 = 126
    }

    // MARK: Daemon lifecycle and window data

    private func startDaemon() {
        let daemon = self.daemon
        Task {
            await daemon.observe { [weak self] event in
                guard let self else { return }
                Task { @MainActor in self.daemonEvent(event) }
            }
            try? await daemon.setSecrets(Keychain.all())
            try? await daemon.start()
        }
    }

    private func daemonEvent(_ event: DaemonClient.Event) {
        if case .notification(.usageChanged) = event { refreshUsage(); return }
        guard case .status(let status) = event else { return }
        switch status {
        case .ready:
            app.engineProblem = nil
            // A restarted engine may be a newer one that writes suggestions.
            coachUnsupported = false
            refreshCoachEnabled()
            Task { await refreshProviders() }
        case .failed(let error):
            app.engineProblem = error.userFacing(hasWords: false)
        case .stopped, .starting, .restarting:
            break
        }
    }

    private func refreshProviders() async {
        app.keys = Set(Keychain.all().keys)
        if let config = try? await daemon.config() { app.config = config }
        if let providers = try? await daemon.providers() { app.providers = providers }
        // No model set up answers -32001: the plan card then says so.
        app.usage = try? await daemon.usage()
        if windows.onboardingVisible {
            // Ollama and LM Studio, probed by the engine; the Model step lists whichever answered.
            app.onboardingScanning = true
            if let local = try? await daemon.detectLocalProviders() {
                app.onboardingLocals = local.filter { $0.available && $0.local && !$0.models.isEmpty }
            }
            app.onboardingScanning = false
        }
    }

    /// A page of built-in terms; the first page also carries your terms and, from the repo you last
    /// prompted in, names to suggest.
    private func loadLexicon(field: String?, query: String, offset: Int) {
        let recent = offset == 0 ? app.history.first(where: { $0.kind == .prompt && $0.cwd != nil }) : nil
        let cwd = recent?.cwd
        let q = query.trimmingCharacters(in: .whitespaces)
        let params = RPC.LexiconList.Params(field: field, query: q.isEmpty ? nil : q, offset: offset, limit: 50, cwd: cwd)
        Task {
            guard var page = try? await daemon.lexicon(params) else { return }
            if offset > 0, let shown = app.lexicon {
                page.entries = shown.entries + page.entries
                page.suggestions = shown.suggestions
            }
            if let recent, let cwd { app.lexiconRepo = recent.repoName ?? URL(fileURLWithPath: cwd).lastPathComponent }
            app.lexicon = page
        }
    }

    private func setUserTerms(_ terms: [UserTerm]) {
        Task {
            guard let saved = try? await daemon.setUserTerms(terms) else {
                app.notice = "Couldn't save your terms."
                return
            }
            let names = Set(saved.map { $0.term.lowercased() })
            app.lexicon?.user = saved
            app.lexicon?.suggestions = app.lexicon?.suggestions?.filter { !names.contains($0.lowercased()) }
        }
    }

    private func setConfig(_ patch: SottoConfigPatch) {
        Task {
            if let config = try? await daemon.setConfig(patch) { app.config = config }
            // A different model can mean a different plan card.
            if patch.compileModel != nil || patch.providerOrder != nil { app.usage = try? await daemon.usage() }
        }
    }

    private func pushSecrets() {
        app.keys = Set(Keychain.all().keys)
        Task {
            try? await daemon.setSecrets(Keychain.all())
            await refreshProviders()
        }
    }

    private func updateSettings(_ new: AppSettings) {
        let hotkeyChanged = new.hotkey != settings.hotkey
        let engineChanged = new.speechEngine != settings.speechEngine
        settings = new
        settingsStore.save(new)
        app.settings = new
        session.reviewBeforeInserting = new.reviewBeforeInserting
        gesture.doubleTapEnabled = new.doubleTapHandsFree
        if hotkeyChanged { talkKeyDown = false }
        applyAppearance(new.appearance)
        applyCornerIcon()
        refreshCoachEnabled()
        if engineChanged {
            setSpeechModel(speechModel)
            warmSpeech()
        }
    }

    // MARK: Corner icon

    /// The icon docked in a screen corner (`CornerDockPanel`): a click opens Sotto (onboarding while set-up is
    /// unfinished), a drag re-docks it and the corner is saved, the menu's Hide turns it off (Settings › General
    /// turns it back on).
    private func setUpCornerIcon() {
        cornerDock.actions = CornerDockPanel.Actions(
            open: { [weak self] in
                guard let self else { return }
                if !self.settings.onboardingComplete || self.missingSetup() != nil { self.showOnboarding() } else { self.showWindow() }
            },
            docked: { [weak self] corner, screenID in
                guard let self else { return }
                var s = self.settings
                s.cornerIcon.corner = corner
                s.cornerIcon.screenID = screenID
                self.updateSettings(s)
            },
            hide: { [weak self] in
                guard let self else { return }
                var s = self.settings
                s.cornerIcon.shown = false
                self.updateSettings(s)
            })
        refreshCornerState()
        applyCornerIcon()
    }

    private func applyCornerIcon() {
        let icon = settings.cornerIcon
        if icon.shown {
            if !cornerDock.isVisible || cornerDock.corner != icon.corner || cornerDock.screenID != icon.screenID {
                cornerDock.show(corner: icon.corner, screenID: icon.screenID)
            }
        } else if cornerDock.isVisible {
            cornerDock.hideIcon()
        }
    }

    /// What stops Sotto working, said as what to do about it; nil when it can work.
    private func missingSetup() -> String? {
        if app.microphone != .allowed { return "Allow the microphone so Sotto can hear you. Click to finish setting up." }
        if app.accessibility != .allowed { return "Turn on Accessibility so Sotto can type. Click to finish setting up." }
        return nil
    }

    private func refreshCornerState() {
        cornerModel.state = CornerBadgeState.from(phase: session.phase, missing: missingSetup())
    }

    /// The windows follow Theme; the overlay is black in every appearance.
    private func applyAppearance(_ appearance: Appearance) {
        switch appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// History as JSON, where the user picks. It holds what they said, so it goes nowhere else.
    private func exportHistory() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Sotto history.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            try encoder.encode(app.history.filter { $0.kind != .silent }).write(to: url, options: .atomic)
        } catch {
            app.notice = "Couldn't save the history there."
        }
    }

    /// Picks an app from /Applications and sets it to always prompt; the row's picker changes it from there.
    private func addRouteApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Add"
        panel.message = "Choose an app. Sotto will write prompts there until you change it."
        guard panel.runModal() == .OK, let url = panel.urls.first else { return }
        guard let bundleId = Bundle(url: url)?.bundleIdentifier else {
            app.notice = "That app has no bundle identifier, so Sotto can't tell it apart."
            return
        }
        var s = settings
        if s.routeOverrides[bundleId] == nil { s.routeOverrides[bundleId] = .alwaysPrompt }
        updateSettings(s)
    }

    private func clearHistory() {
        app.history = []
        app.deleted = []
        app.expanded = nil
        Task { try? await history.clear() }
    }

    private func wireActions() {
        tap.handler = { [weak self] event in self?.tapEvent(event) ?? false }
        var a = AppModel.Actions()
        a.copy = { Inserter.copy($0) }
        a.insertAgain = { [weak self] entry in self?.insertFromWindow(entry.text) }
        a.retarget = { [weak self] entry, agent in self?.retargetHistory(entry, to: agent) }
        a.delete = { [weak self] entry in
            guard let self else { return }
            self.app.history.removeAll { $0.id == entry.id }
            self.app.deleted.append(entry)
            Task { try? await self.history.delete(id: entry.id) }
        }
        a.undoDelete = { [weak self] in
            guard let self, let entry = self.app.deleted.popLast() else { return }
            self.app.history.insert(entry, at: self.app.history.firstIndex { $0.date < entry.date } ?? self.app.history.endIndex)
            self.app.expanded = entry.id
            Task { try? await self.history.upsert(entry) }
        }
        a.setConfig = { [weak self] patch in self?.setConfig(patch) }
        a.saveKey = { [weak self] kind, key in
            guard !key.isEmpty else { return }
            Keychain.write(kind, key)
            self?.pushSecrets()
        }
        a.removeKey = { [weak self] kind in
            Keychain.delete(kind)
            self?.pushSecrets()
        }
        a.testProvider = { [weak self] kind, model in self?.testProvider(kind, model: model) }
        a.refreshProviders = { [weak self] in Task { await self?.refreshProviders() } }
        a.signInToCloud = { [weak self] in self?.signInToCloud() }
        a.updateSettings = { [weak self] s in self?.updateSettings(s) }
        a.setOpenAtLogin = { [weak self] on in self?.app.openAtLogin = LoginItem.set(on) }
        a.openURL = { NSWorkspace.shared.open($0) }
        a.requestMicrophone = { [weak self] in
            self?.app.microphoneAsking = true
            Task {
                _ = await Permissions.requestMicrophone()
                self?.app.microphoneAsking = false
                self?.pollPermissions()
            }
        }
        a.requestAccessibility = { [weak self] in
            guard let self else { return }
            self.accessibilityRequested = true
            self.app.accessibilityStuck = false
            Permissions.requestAccessibility()
            self.app.accessibility = Permissions.accessibility(requested: true)
            // From onboarding: open the pane and float the drag helper beside it.
            if self.windows.onboardingVisible, self.app.accessibility != .allowed {
                Permissions.open(.accessibility)
                self.accessibilityHelper.show()
            }
        }
        a.resetAccessibility = { [weak self] in
            self?.accessibilityRequested = true
            self?.app.accessibilityStuck = false
            Task {
                await Permissions.resetAccessibility()
                guard let self else { return }
                self.app.accessibility = Permissions.accessibility(requested: true)
                if self.windows.onboardingVisible, self.app.accessibility != .allowed { self.accessibilityHelper.show() }
            }
        }
        a.onboardingStepChanged = { [weak self] step in
            guard let self else { return }
            if self.settings.onboardingResumeStep != step.rawValue {
                var s = self.settings
                s.onboardingResumeStep = step.rawValue
                self.updateSettings(s)
            }
            if step != .accessibility { self.accessibilityHelper.close() }
            self.updateOnboardingMeter()
        }
        a.closeAccessibilityHelper = { [weak self] in self?.accessibilityHelper.close() }
        a.openPermissionSettings = { kind in
            switch kind {
            case .microphone: Permissions.open(.microphone)
            case .speech: Permissions.open(.speech)
            case .accessibility: Permissions.open(.accessibility)
            }
        }
        a.relaunch = { Permissions.relaunch() }
        a.requestSpeech = { [weak self] in
            self?.app.speechAsking = true
            Task {
                await Permissions.requestSpeech()
                self?.app.speechAsking = false
                self?.pollPermissions()
            }
        }
        a.openSystemSettings = { [weak self] in
            guard let self else { return }
            Permissions.open(self.app.microphone != .allowed ? .microphone : self.app.speech != .allowed ? .speech : .accessibility)
        }
        a.loadLexicon = { [weak self] field, query, offset in self?.loadLexicon(field: field, query: query, offset: offset) }
        a.setUserTerms = { [weak self] terms in self?.setUserTerms(terms) }
        a.exportHistory = { [weak self] in self?.exportHistory() }
        a.clearHistory = { [weak self] in self?.clearHistory() }
        a.addRouteApp = { [weak self] in self?.addRouteApp() }
        a.refreshUsage = { [weak self] in self?.refreshUsage() }
        a.setClaudeStatusLine = { [weak self] on in self?.setClaudeStatusLine(on) }
        a.openSoundSettings = { Permissions.open(.sound) }
        a.downloadParakeet = { [weak self] in self?.downloadSpeechModel() }
        a.cancelParakeetDownload = { [weak self] in self?.cancelSpeechModelDownload() }
        a.deleteParakeet = { [weak self] in self?.deleteSpeechModel() }
        a.finishOnboarding = { [weak self] in
            guard let self else { return }
            var s = self.settings
            s.onboardingComplete = true
            s.onboardingResumeStep = nil
            self.updateSettings(s)
            self.accessibilityHelper.close()
            self.windows.closeOnboarding()
            self.updateOnboardingMeter()
            self.app.installedHarnesses = AgentDetector.detect()
            self.windows.showMain(.home)
        }
        app.actions = a
    }

    private func testProvider(_ kind: ProviderKind, model: String?) {
        let model = model ?? app.providers.first { $0.kind == kind }?.models.first?.id ?? "auto"
        app.providerStatus[kind] = .testing
        Task {
            do {
                let r = try await daemon.testProvider(kind: kind, model: model)
                app.providerStatus[kind] = r.ok ? .tested(ms: r.ms) : .failed(r.error ?? "It didn't answer.")
            } catch let e as DaemonError {
                app.providerStatus[kind] = .failed(e.userFacing(hasWords: false).message)
            } catch {
                app.providerStatus[kind] = .failed("It didn't answer.")
            }
        }
    }

    private func signInToCloud() {
        app.providerStatus[.sottoCloud] = .testing
        let request = CloudTrial.request(baseURL: CloudTrial.baseURL(environment: ProcessInfo.processInfo.environment),
                                         deviceId: Keychain.cloudDeviceId())
        Task {
            let outcome: Result<String, SottoError>
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                outcome = CloudTrial.parse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
            } catch {
                outcome = .failure(.unreachableCloud)
            }
            switch outcome {
            case .success(let key):
                Keychain.write(.sottoCloud, key)
                app.providerStatus[.sottoCloud] = nil
                pushSecrets()
            case .failure(let e):
                app.providerStatus[.sottoCloud] = .failed(e.title)
            }
        }
    }

    /// Always sends `restore`: the daemon prefers the request it still holds, and the stored one covers a
    /// restart. Request ids carry a per-launch prefix, so a held id never belongs to another prompt.
    private func retargetHistory(_ entry: HistoryEntry, to agent: AgentKind) {
        guard let id = entry.requestId, entry.target?.agent != agent else { return }
        let target = Target(agent: agent)
        app.retargeting = entry.id
        app.notice = nil
        Task {
            defer { app.retargeting = nil }
            do {
                guard case .prompt(let p) = try await daemon.retarget(requestId: id, target: target, restore: entry.restore) else { return }
                let updated = entry.retargeted(to: target, result: p)
                if let i = app.history.firstIndex(where: { $0.id == entry.id }) { app.history[i] = updated }
                try? await history.upsert(updated)
            } catch let e as DaemonError {
                app.notice = e.isUnknownRequest
                    ? "This prompt was saved without what Sotto needs to rewrite it for \(agent.productName). Copy it, or say it again."
                    : e.userFacing(hasWords: false).title
            } catch {
                app.notice = "Couldn't rewrite this prompt for \(agent.productName)."
            }
        }
    }

    /// "Insert again" from the window or the menu: back to the app the user was in, then paste.
    private func insertFromWindow(_ text: String) {
        let target = lastExternalApp
        NSApp.hide(nil)
        Task {
            do {
                try await inserter.insert(text, into: target, submit: false)
            } catch {
                Inserter.copy(text)
                app.notice = "Couldn't type into \(target?.localizedName ?? "the app"), so the prompt is on the clipboard."
            }
        }
    }

    private func observeWorkspace() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil,
                                                          queue: .main) { [weak self] note in
            let running = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let running, running.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
                self?.lastExternalApp = running
            }
        }
    }

    private func startPermissionPolling() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollPermissions() }
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
        // Coming back from System Settings: check at once rather than on the next tick, and if Accessibility is
        // still off after the user went to turn it on, offer the fallbacks (reset the entry, restart Sotto).
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pollPermissions()
                self.app.accessibilityStuck = self.accessibilityRequested && self.app.accessibility != .allowed
            }
        }
        pollPermissions()
    }

    private func pollPermissions() {
        let before = (app.microphone, app.speech, app.accessibility)
        app.microphone = Permissions.microphone
        app.speech = Permissions.speech
        app.accessibility = Permissions.accessibility(requested: accessibilityRequested)
        refreshCornerState()
        if app.accessibility == .allowed {
            app.accessibilityStuck = false
            accessibilityHelper.close()
        }
        // Accessibility granted after launch: the event tap can start now.
        if app.accessibility == .allowed, !tap.isRunning { _ = tap.start() }
        refreshCoachEnabled()
        // Onboarding closed with its close button: the meter and the helper go with it.
        updateOnboardingMeter()
        guard windows.onboardingVisible else {
            accessibilityHelper.close()
            return
        }
        // The granted moment (MOTION.md §5.3): a level-change tap on Force Touch trackpads and an announcement.
        let granted = [(before.0, app.microphone, "Microphone"), (before.1, app.speech, "Speech recognition"),
                       (before.2, app.accessibility, "Accessibility")]
            .filter { $0.0 != .allowed && $0.1 == .allowed }.map(\.2)
        if let name = granted.first {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: "\(name) allowed", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    // MARK: Menu bar

    private func statusActions() -> StatusItemController.Actions {
        StatusItemController.Actions(
            recent: { [weak self] in Array(self?.app.history.lazy.filter { $0.kind != .silent }.prefix(3) ?? []) },
            copy: { Inserter.copy($0.text) },
            insertAgain: { [weak self] entry in self?.insertFromWindow(entry.text) },
            open: { [weak self] in self?.showWindow(.home) },
            isPaused: { [weak self] in self?.paused ?? false },
            setPaused: { [weak self] on in
                guard let self else { return }
                self.paused = on
                if on, self.session.phase.isListening { self.send(.cancel) }
                self.refreshCoachEnabled()
            },
            plans: { [weak self] in self?.app.tokenUsage.report?.plans ?? [] },
            refreshUsage: { [weak self] in self?.refreshUsage() },
            openUsage: { [weak self] in self?.showWindow(.usage) })
    }

    private var usageRead: Task<Void, Never>?
    /// A refresh asked for while a read was out (a `usage.changed` mid-read): read once more when it lands.
    private var usageAgain = false

    /// Reads usage (`usage.report`) for the page's period, keeping the last report on screen while a new one
    /// loads. A daemon that doesn't serve it yet leaves the page saying so. Runs on `usage.changed`, with the
    /// window's 60 s poll as the fallback.
    private func refreshUsage() {
        let source: any TokenUsageSource = daemon
        let daemon = self.daemon
        guard usageRead == nil else { usageAgain = true; return }
        if app.tokenUsage.report == nil, app.tokenUsage != .unavailable { app.tokenUsage = .loading }
        let days = app.usagePeriod
        usageRead = Task { [weak self] in
            let state: AppModel.TokenUsageState
            do {
                state = .ready(try await source.tokenUsage(days: days))
            } catch where TokenUsage.isUnsupported(error) {
                state = .unavailable
            } catch {
                state = .failed("Sotto couldn't read usage: \(error.localizedDescription)")
            }
            // The switch's state, unless the user is changing it right now.
            let line = try? await daemon.claudeStatusLine()
            guard let self else { return }
            self.usageRead = nil
            if !self.app.statusLineBusy { self.app.claudeStatusLine = line }
            let again = self.usageAgain || self.app.usagePeriod != days
            self.usageAgain = false
            if self.app.usagePeriod == days { self.app.tokenUsage = state }
            if again { self.refreshUsage() }
        }
    }

    /// The user's status-line switch: the engine edits Claude Code's settings (atomically, with a backup) and
    /// says where things stand. The switch shows the new state while the engine works and goes back on failure.
    private func setClaudeStatusLine(_ on: Bool) {
        guard !app.statusLineBusy, let before = app.claudeStatusLine else { return }
        app.statusLineBusy = true
        app.statusLineProblem = nil
        app.claudeStatusLine?.installed = on
        let daemon = self.daemon
        Task { [weak self] in
            let result: Result<ClaudeStatusLine, Error>
            do { result = .success(try await daemon.setClaudeStatusLine(on)) } catch { result = .failure(error) }
            guard let self else { return }
            self.app.statusLineBusy = false
            switch result {
            case .success(let line):
                self.app.claudeStatusLine = line
                if !on, before.installed, line.changed == false {
                    self.app.statusLineProblem = "Your status line had changed since, so Sotto left it as it is."
                }
                self.refreshUsage()
            case .failure(let error):
                self.app.claudeStatusLine = before
                self.app.statusLineProblem = "Sotto couldn't change Claude Code's settings: \(error.localizedDescription)"
            }
        }
    }

    /// A real compiler output for onboarding's first step (design/examples/examples.json, bundled).
    private static func loadDemo() -> DesignExample? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("examples.json") else { return nil }
        return (try? DesignExample.load(from: url))?.first { $0.question == nil && $0.compiled(for: $0.agent) != nil }
    }

}

/// Target for the main menu's Settings item.
@MainActor
final class MenuTarget: NSObject {
    static let shared = MenuTarget()
    var openSettings: () -> Void = {}
    @objc func openSettings(_ sender: Any?) { openSettings() }
}

private enum PhaseName: Equatable {
    case idle, listening, compiling, question, ready, inserted, cancelled, failed
    init(_ p: DictationSession.Phase) {
        switch p {
        case .idle: self = .idle
        case .listening: self = .listening
        case .transcribing, .compiling: self = .compiling
        case .question: self = .question
        case .ready: self = .ready
        case .inserted: self = .inserted
        case .cancelled: self = .cancelled
        case .failed: self = .failed
        }
    }
}

extension DictationSession.Phase {
    var isListening: Bool {
        if case .listening = self { return true }
        return false
    }
}

/// The mic test's sink: buffers are dropped as they arrive.
private final class DiscardAudio: AudioSink {
    func consume(_ buffer: AVAudioPCMBuffer) {}
}

// MARK: Prompt coach

/// The prompt coach's shell: keystrokes and pauses from the event tap into the pure `PromptCoach`, its effects out
/// to the engine, the field and the corner panel. Only agent inputs are read (`CoachProbe`), and only after a
/// pause; the text goes to the engine and nowhere else, and is never logged.
extension AppController {
    private static let tabKey: UInt16 = 48
    /// ⌘ ⇧ ⌃ ⌥: Tab with any of them held is the app's, never the coach's.
    private static let modifierMask: UInt64 = 0x001E_0000

    /// A key the user typed, decided inside the event tap: true swallows it. Tab and Esc are the coach's only when
    /// `PromptCoach.takes` says so; every other key is typing.
    fileprivate func coachKey(_ code: UInt16, rawFlags: UInt64) -> Bool {
        guard coach.enabled else { return false }
        if code == CardKeys.Code.escape, sessionAtRest, coach.takes(.escape, focusInField: true) {
            later { $0.coachSend(.escape) }
            return true
        }
        if code == Self.tabKey, rawFlags & Self.modifierMask == 0, sessionAtRest,
           coach.takes(.tab, focusInField: coachField.map(CoachProbe.isFocused) ?? false) {
            later { $0.coachSend(.tab) }
            return true
        }
        later { $0.coachTyped() }
        return false
    }

    /// No voice overlay on screen: the coach only speaks up then.
    private var sessionAtRest: Bool {
        switch session.phase {
        case .idle, .cancelled, .inserted: true
        default: false
        }
    }

    private func coachTyped() {
        coachSend(.keystroke(at: ProcessInfo.processInfo.systemUptime))
        coachPause?.cancel()
        coachPause = nil
        guard coach.enabled, sessionAtRest,
              CoachSurface.mightWatch(bundleId: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) else { return }
        let pause = PromptCoach.Rules().pause
        coachPause = Task { [weak self] in
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled else { return }
            self?.coachPaused()
        }
    }

    /// The typing paused: read the focused field, and if it's an agent's input worth a suggestion, ask.
    private func coachPaused() {
        coachPause = nil
        guard coach.enabled, sessionAtRest, let field = CoachProbe.read(overrides: settings.routeOverrides) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var target = field.target
        switch coach.gate(field.text, at: now) {
        case .ask:
            // The place as a voice prompt there would see it, so the suggestion is written for the same target
            // with the same context.
            let promptAgent = app.config?.defaultTarget.agent ?? .claudeCode
            let s = ContextProbe.capture(overrides: settings.routeOverrides, promptAgent: promptAgent).situation
                .overriding(target: settings.targetOverride)
            if case .compile(let t) = s.route { target = t }
            coachSituation = s
        case .cached:
            break
        default:
            return
        }
        coachField = field
        coachSend(.paused(text: field.text, target: target, at: now))
    }

    fileprivate func coachSend(_ event: PromptCoach.Event) {
        let before = coach.phase
        let effects = coach.handle(event)
        coachSync(from: before)
        for effect in effects { coachPerform(effect) }
    }

    /// Mirrors the coach into its panel.
    private func coachSync(from before: PromptCoach.Phase) {
        let phase = coach.phase
        if phase.visible, !before.visible {
            let corner = settings.cornerIcon.corner
            let icon = cornerDock.isVisible && cornerDock.corner == corner ? cornerDock.frame : nil
            coachPanel.present(corner: corner, near: coachField?.frame, icon: icon)
            startCoachFocusWatch()
        }
        coachModel.show(phase, exit: coach.exit)
        if !phase.visible, before.visible {
            coachPanel.dismiss()
            coachFocusTimer?.invalidate()
            coachFocusTimer = nil
        }
        if case .ready = phase, before.suggestion == nil {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: "Sotto has a sharper prompt. Tab to swap it in, Escape to dismiss.",
                                            .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
    }

    private func coachPerform(_ effect: PromptCoach.Effect) {
        switch effect {
        case .request(let r): coachRequest(r)
        case .cancel(let id):
            coachRequests[id]?.cancel()
            coachRequests[id] = nil
        case .thinkingTimer(let id, let after):
            Task {
                try? await Task.sleep(for: .seconds(after))
                self.coachSend(.thinkingDue(requestId: id))
            }
        case .swap(let id, let text): coachSwap(id, text)
        case .copy(let text): Inserter.copy(text)
        case .settleTimer(let after):
            Task {
                try? await Task.sleep(for: .seconds(after))
                self.coachSend(.settled)
            }
        case .log(let line):
            // Never the text: `PromptCoach` only logs what happened.
            NSLog("Sotto coach: %@", line)
        }
    }

    private func coachRequest(_ r: PromptCoach.Request) {
        let daemon = self.daemon
        let situation = coachSituation
        let pack = coachContextPack(for: situation)
        // A chat's model picker, read as a voice prompt there would (not under the menu bar's fixed target).
        let pid = coachField?.pid
        let readPicker = settings.targetOverride == nil && situation?.readsModelPicker == true
        coachRequests[r.id] = Task {
            var target = r.target
            if readPicker, let pid, let s = situation {
                let repo = s.readsRepoButton
                let reading = await Task.detached { ModelProbe.read(pid: pid, repo: repo) }.value
                if case .compile(let t) = s.withPicker(reading).route { target = t }
            }
            let context = await pack?.value ?? ContextPack.minimal(app: situation?.app)
            guard !Task.isCancelled else { return }
            let params = RPC.PromptSuggest.Params(requestId: r.id, text: r.text, target: target, context: context)
            do {
                let suggestion = try await daemon.suggest(params) { [weak self] prompt in
                    Task { @MainActor in self?.coachSend(.partial(requestId: r.id, prompt: prompt)) }
                }
                self.coachSend(.result(requestId: r.id, suggestion))
            } catch is CancellationError {
                // Typed on: the coach already moved on.
            } catch let e as DaemonError {
                let kind = PromptCoach.FailureKind(e)
                if kind == .unsupported {
                    self.coachUnsupported = true
                    self.refreshCoachEnabled()
                }
                self.coachSend(.failed(requestId: r.id, kind))
            } catch {
                self.coachSend(.failed(requestId: r.id, .other))
            }
            self.coachRequests[r.id] = nil
        }
    }

    /// The context for `situation`, gathered once a minute per place, as a voice prompt's is at key-down.
    private func coachContextPack(for situation: Situation?) -> Task<ContextPack?, Never>? {
        guard let situation else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        if let c = coachContext, c.situation == situation, now - c.at < 60 { return c.pack }
        let daemon = self.daemon
        let params = RPC.ContextGather.Params(situation, project: projects.pick(for: situation))
        let task = Task<ContextPack?, Never> { try? await daemon.gatherContext(params) }
        coachContext = (situation, now, task)
        return task
    }

    /// Tab: the suggestion into the field, confirmed by reading it back; the clipboard if that can't be confirmed.
    private func coachSwap(_ id: String, _ text: String) {
        guard let field = coachField else {
            coachSend(.swapFinished(requestId: id, landed: false))
            return
        }
        Task {
            let landed = await CoachProbe.swap(field, to: text)
            if let landed { NSLog("Sotto coach: swapped in (%@)", landed == .setValue ? "set value" : "select all and paste") }
            self.coachSend(.swapFinished(requestId: id, landed: landed != nil))
        }
    }

    /// While the corner shows something, focus leaving the field (another field, app or window) retracts it.
    private func startCoachFocusWatch() {
        coachFocusTimer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let field = self.coachField, self.coach.phase.visible else { return }
                if case .swapping = self.coach.phase { return }
                if !CoachProbe.isFocused(field) { self.coachSend(.retract) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        coachFocusTimer = timer
    }

    /// The setting, onboarding, Accessibility, Pause and the engine together; off takes effect at once.
    fileprivate func refreshCoachEnabled() {
        let on = PromptCoach.shouldRun(settings, accessibility: app.accessibility == .allowed, paused: paused,
                                       engineServes: !coachUnsupported)
        if !on {
            coachPause?.cancel()
            coachPause = nil
        }
        coachSend(.setEnabled(on))
    }
}
