import AppKit
import SottoKit
import SottoUI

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
    private lazy var windows = WindowManager(model: app)
    private var statusItem: StatusItemController?

    private var recognizer: Recognizer?
    private var capture: ContextProbe.Capture?
    private var context: Task<ContextPack?, Never>?
    private var compiles: [String: Task<Void, Never>] = [:]
    /// What compile.run took and returned for recent prompts, by requestId, so history can keep it for
    /// `compile.retarget`'s `restore`. Only the last few: a session records within seconds.
    private var restores: [(id: String, restore: RetargetRestore)] = []
    private var levelTimer: Timer?
    private var smoother = LevelSmoother()
    private var keyMonitor: Any?
    private var permissionTimer: Timer?
    private var accessibilityRequested = false
    private var talkKeyDown = false
    private var holdStartedAt: Double?
    /// The last app the user worked in that isn't Sotto, for "Insert again" from the window or menu.
    private var lastExternalApp: NSRunningApplication?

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
        app.openAtLogin = LoginItem.isEnabled
        app.lexicons = Self.loadLexicons()
        wireActions()
        overlay.hotkey = settings.hotkey
        overlay.send = { [weak self] event in self?.send(event) }
        MainMenu.install(settings: #selector(MenuTarget.openSettings(_:)), target: MenuTarget.shared)
        MenuTarget.shared.openSettings = { [weak self] in self?.showWindow(.settings) }
        statusItem = StatusItemController(actions: statusActions())
        observeWorkspace()
        installKeyMonitor()
        startDaemon()
        Task { await loadHistory() }
        if settings.speechEngine == .apple {
            // Fetch the on-device speech model in the background so the first utterance doesn't wait.
            Task.detached { try? await AppleRecognizer.prepare() }
        }
        if !tap.start() || !settings.onboardingComplete {
            showOnboarding()
        }
        startPermissionPolling()
    }

    func shutdown() {
        tap.stop()
        audio.stop()
        Task { await daemon.stop() }
    }

    func showWindow(_ section: AppModel.Section) {
        windows.showMain(section)
    }

    private func showOnboarding() {
        app.onboardingStep = 0
        windows.showOnboarding()
        Task { await refreshProviders() }
    }

    // MARK: Talk key

    private func tapEvent(_ event: HotkeyTap.Event) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        switch event {
        case .flags(let code, let flags):
            guard settings.hotkey.matches(keyCode: code) else { return false }
            let down = settings.hotkey.isDown(rawFlags: flags)
            guard down != talkKeyDown else { return false }
            talkKeyDown = down
            if windows.onboardingVisible, app.onboardingStep == 2 {
                // Onboarding's "Your key" step: show the press, don't start a session.
                app.onboardingHotkeyHeld = down
                if down { holdStartedAt = now } else if let start = holdStartedAt { app.onboardingLastHold = now - start }
                return false
            }
            if let out = down ? gesture.keyDown(at: now) : gesture.keyUp(at: now) { later { $0.gestured(out) } }
            return false
        case .keyDown(let code, _):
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
                    return false
                }
            }
            if gesture.isActive, let out = gesture.otherKey(at: now) { later { $0.gestured(out) } }
            return false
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
        var situation: Situation
        if case .question = session.phase, let s = session.situation {
            // Speaking an answer: keep the original place and insertion target.
            situation = s
        } else if windows.onboardingVisible, app.onboardingStep == 4 {
            // Onboarding's "Try one": a real compile, shown in the window instead of inserted.
            let agent = app.config?.defaultTarget.agent ?? .claudeCode
            situation = Situation(app: AppContext(bundleId: Bundle.main.bundleIdentifier, name: "Sotto", agent: agent), cwd: nil,
                                  route: .compile(Target(agent: agent)))
            capture = nil
        } else {
            let c = ContextProbe.capture()
            capture = c
            situation = c.situation.overriding(target: settings.targetOverride)
        }
        overlay.dictating = situation.route == .dictate
        send(mode == .hold ? .startHold(situation) : .startHandsFree(situation))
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
        let frame = capture?.windowFrame
        switch phase {
        case .idle, .cancelled:
            panel.dismiss()
            statusItem?.set(.idle)
        case .listening:
            panel.present(key: false, near: frame)
            statusItem?.set(.listening)
        case .transcribing, .compiling:
            panel.present(key: false, near: frame)
            statusItem?.set(.compiling)
        case .question, .failed:
            panel.present(key: true, near: frame)
            statusItem?.set(.idle)
        case .ready(let r):
            if windows.onboardingVisible, app.onboardingStep == 4 {
                app.onboardingTry = AppModel.OnboardingTry(utterance: r.utterance, result: r.result, agent: r.target.agent)
                send(.cancel)
                return
            }
            panel.present(key: true, near: frame)
            statusItem?.set(.idle)
        case .inserted:
            panel.relinquishKey()
            panel.present(key: false, near: frame)
            statusItem?.set(.idle)
        }
        if gesture.isActive, !phase.isListening { gesture.sessionEnded() }
        if PhaseName(previous) != PhaseName(phase) { announce(phase) }
    }

    private func announce(_ phase: DictationSession.Phase) {
        let text: String? = switch phase {
        case .listening: "Listening"
        case .compiling: overlay.dictating ? nil : "Compiling"
        case .question(let a): "One question. \(a.question.question)"
        case .ready: "Prompt ready. Return inserts it."
        case .inserted: "Inserted into \(overlay.destinationName)"
        case .failed(let f): "\(f.error.title). \(f.error.message)"
        default: nil
        }
        guard let text else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    // MARK: Audio and speech

    private func startCapture() {
        let recognizer: Recognizer = switch settings.speechEngine {
        case .apple: AppleRecognizer()
        case .provider(let kind): ProviderRecognizer(provider: kind, daemon: daemon)
        }
        self.recognizer = recognizer
        overlay.beginUtterance()
        do {
            try audio.start(sink: recognizer)
        } catch {
            self.recognizer = nil
            send(.failed(.noMicrophone))
            return
        }
        startLevelTimer()
        let s = session.session
        Task {
            do {
                try await recognizer.begin { [weak self] settled, tail in self?.partial(settled, tail, session: s) }
            } catch {
                guard self.session.session == s, self.session.phase.isListening else { return }
                self.send(.failed(Self.speechError(error)))
            }
        }
    }

    private func partial(_ settled: String, _ tail: String, session s: Int) {
        guard session.session == s, session.phase.isListening else { return }
        overlay.spoken = settled
        overlay.volatileTail = tail
        send(.partial(settled + tail))
    }

    private func stopCapture(transcribe: Bool) {
        audio.stop()
        stopLevelTimer()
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
                self.overlay.spoken = text
                self.overlay.volatileTail = ""
                self.send(.transcribed(text))
            } catch {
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
        default:
            return .speechFailed
        }
    }

    /// Samples the input level at display rate while listening (the mark's point is the meter).
    private func startLevelTimer() {
        smoother = LevelSmoother()
        levelTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let target = LevelSmoother.normalized(rms: self.audio.meter.value)
                self.overlay.level = self.smoother.step(toward: target, dt: 1.0 / 60)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        levelTimer = timer
    }

    private func stopLevelTimer() {
        levelTimer?.invalidate()
        levelTimer = nil
        overlay.level = 0
    }

    // MARK: Daemon work

    private func gather(_ s: Situation) {
        overlay.contextLine = s.app.agent.map(\.productName) ?? s.app.name
        overlay.repoLine = nil
        overlay.repoName = s.cwd.map { ($0 as NSString).lastPathComponent }
        overlay.destinationName = s.app.agent.map(\.productName) ?? s.app.name ?? "the app"
        let daemon = self.daemon
        let task = Task<ContextPack?, Never> { try? await daemon.gatherContext(cwd: s.cwd, app: s.app) }
        context = task
        let id = session.session
        Task {
            guard let pack = await task.value, self.session.session == id, let repo = pack.repo else { return }
            self.overlay.repoName = repo.name
            self.overlay.contextLine = [s.app.agent?.productName ?? s.app.name, repo.name].compactMap { $0 }.joined(separator: " · ")
            self.overlay.repoLine = ([repo.name] + repo.stack.prefix(1)).joined(separator: " · ")
        }
    }

    private func compile(id: String, utterance: String, target: Target, mode: CompileMode, answers: [String: String]) {
        overlay.compileStarted()
        overlay.dictating = mode == .verbatim
        if case .compile(let t) = session.situation?.route, mode != .verbatim {
            overlay.contextLine = overlay.contextLine.map { $0.replacingOccurrences(of: t.agent.productName, with: target.agent.productName) }
        }
        let contextTask = context
        let app = session.situation?.app
        let learn = self.app.config?.learn ?? false
        let daemon = self.daemon
        compiles[id] = Task {
            if let contextTask {
                self.overlay.stageStarted(.context)
                _ = await contextTask.value
            }
            let pack = await contextTask?.value ?? ContextPack.minimal(app: app)
            let request = CompileRequest(utterance: utterance, target: target, context: pack, mode: mode,
                                         learn: mode == .verbatim ? nil : learn, answers: answers.isEmpty ? nil : answers)
            do {
                let result = try await daemon.compile(request, requestId: id) { [weak self] stage, detail in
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
        let target = capture?.app
        let name = overlay.destinationName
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
        case .openModels: showWindow(.models)
        case .openSettings: showWindow(.settings)
        case .openMicrophoneSettings: Permissions.open(.microphone)
        case .openAccessibilitySettings: Permissions.open(.accessibility)
        case .openSoundSettings: Permissions.open(.sound)
        case .restartEngine: startDaemon()
        case .tryAgain, .insertAsSpoken, .insertAgain: break // handled inside the session
        }
    }

    // MARK: Card keys

    private func installKeyMonitor() {
        // Local monitors run on the main thread, before the panel's views see the key.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.cardKey(event) ? nil : event
        }
    }

    /// Keys on the overlay card. Returns true when handled.
    private func cardKey(_ event: NSEvent) -> Bool {
        overlay.finishSettle()
        let code = event.keyCode
        let flags = UInt64(event.modifierFlags.rawValue)
        let cmd = event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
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
                return false // typing goes to the text view
            }
            if code == CardKeys.Code.escape, overlay.gloss != nil {
                overlay.gloss = nil // Esc here only closes the popover
                return true
            }
            if code == Keys.tab {
                moveFocus(backward: shift, terms: PromptHighlights.firstOccurrences(in: r.text, terms: r.result.terms))
                return true
            }
            if code == Keys.space, let i = overlay.focusedTerm {
                overlay.gloss = overlay.gloss == nil ? overlay.lastGloss.flatMap { $0.term == i ? $0 : nil } : nil
                return true
            }
            if overlay.focus == .chips, code == Keys.left || code == Keys.right, let current = overlay.target,
               let i = CardKeys.targets.firstIndex(of: current) {
                let next = (i + (code == Keys.right ? 1 : -1) + CardKeys.targets.count) % CardKeys.targets.count
                send(.retarget(CardKeys.targets[next]))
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
            send(e)
            return true
        }
        // ⌘ shortcuts pass through (⌘C copies a selection in the prompt); plain keys do nothing on a card.
        return !cmd
    }

    private func moveFocus(backward: Bool, terms: [TermMatch]) {
        // Order: chips, then each term, then back to chips.
        var stops: [OverlayModel.CardFocus] = [.chips]
        stops += terms.indices.map { .term($0) }
        let i = stops.firstIndex(of: overlay.focus) ?? (backward ? 0 : stops.count - 1)
        let next = stops[(i + (backward ? -1 : 1) + stops.count) % stops.count]
        overlay.focus = next
        if case .term(let t) = next, t < terms.count {
            let term = terms[t].term
            let detail = term.gloss ?? term.settles
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: "\(term.term). \(detail)", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        } else {
            overlay.gloss = nil
            if let agent = overlay.target, let n = CardKeys.targets.firstIndex(of: agent) {
                NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                     userInfo: [.announcement: "Target, \(agent.shortName), \(n + 1) of \(CardKeys.targets.count)",
                                                .priority: NSAccessibilityPriorityLevel.high.rawValue])
            }
        }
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
        static let space: UInt16 = 49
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
        guard case .status(let status) = event else { return }
        switch status {
        case .ready:
            app.engineProblem = nil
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
        if windows.onboardingVisible, let local = try? await daemon.detectLocalProviders() {
            app.onboardingLocal = local.first { $0.available && $0.local }
        }
    }

    private func setConfig(_ patch: SottoConfigPatch) {
        Task {
            if let config = try? await daemon.setConfig(patch) { app.config = config }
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
        settings = new
        settingsStore.save(new)
        app.settings = new
        overlay.hotkey = new.hotkey
        gesture.doubleTapEnabled = new.doubleTapHandsFree
        if hotkeyChanged { talkKeyDown = false }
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
            self.app.selection = entry.id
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
            Task {
                _ = await Permissions.requestMicrophone()
                self?.app.microphone = Permissions.microphone
            }
        }
        a.requestAccessibility = { [weak self] in
            self?.accessibilityRequested = true
            Permissions.requestAccessibility()
            self?.app.accessibility = Permissions.accessibility(requested: true)
        }
        a.openSystemSettings = { [weak self] in
            Permissions.open(self?.app.microphone == .allowed ? .accessibility : .microphone)
        }
        a.finishOnboarding = { [weak self] in
            guard let self else { return }
            var s = self.settings
            s.onboardingComplete = true
            self.updateSettings(s)
            self.windows.closeOnboarding()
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
        pollPermissions()
    }

    private func pollPermissions() {
        app.microphone = Permissions.microphone
        app.accessibility = Permissions.accessibility(requested: accessibilityRequested)
        // Accessibility granted after launch: the event tap can start now.
        if app.accessibility == .allowed, !tap.isRunning { _ = tap.start() }
    }

    // MARK: Menu bar

    private func statusActions() -> StatusItemController.Actions {
        StatusItemController.Actions(
            status: { [weak self] in
                guard let self else { return "" }
                if !self.tap.isRunning { return "Needs Accessibility permission" }
                switch self.session.phase {
                case .listening: return "Listening"
                case .transcribing, .compiling: return "Compiling"
                default: return "Ready · hold \(self.settings.hotkey.label) to talk"
                }
            },
            recent: { [weak self] in Array(self?.app.history.prefix(3) ?? []) },
            copy: { Inserter.copy($0.text) },
            insertAgain: { [weak self] entry in self?.insertFromWindow(entry.text) },
            targetOverride: { [weak self] in self?.settings.targetOverride },
            setTarget: { [weak self] agent in
                guard let self else { return }
                var s = self.settings
                s.targetOverride = agent
                self.updateSettings(s)
            },
            detectedTarget: { [weak self] in self?.app.config?.defaultTarget.agent ?? .claudeCode },
            models: { [weak self] in
                guard let self else { return ("auto", []) }
                var options: [(id: String, title: String)] = [("auto", "Auto")]
                for p in self.app.providers where p.available {
                    options += p.models.map { (id: "\(p.kind.rawValue)/\($0.id)", title: $0.label ?? $0.id) }
                }
                return (self.app.config?.compileModel ?? "auto", options)
            },
            setModel: { [weak self] id in self?.setConfig(SottoConfigPatch(compileModel: id)) },
            open: { [weak self] in self?.showWindow(.history) },
            openSettings: { [weak self] in self?.showWindow(.settings) })
    }

    /// Lexicons bundled from the repo's `lexicons/` (Contents/Resources/Lexicons).
    private static func loadLexicons() -> [Lexicon] {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Lexicons") else { return [] }
        return (try? LexiconLibrary.load(from: dir)) ?? []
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
