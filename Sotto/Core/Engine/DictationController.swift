import AppKit
import SwiftData
import Observation

/// The hold-to-talk state machine: hotkey → record → transcribe → clean/polish → insert → learn → save.
@MainActor @Observable
final class DictationController {
    enum Mode: Equatable { case dictate, command, note }

    /// Transient message shown in the bar's place.
    struct Toast: Equatable, Identifiable {
        enum Kind: Equatable { case cancelled, info, error, upgrade, copied, failed }
        let id = UUID()
        let kind: Kind
        let text: String
        /// Seconds before it dismisses itself (drives the countdown line on undoable toasts).
        let duration: Double
    }

    enum State: Equatable {
        case idle
        case listening(mode: Mode, handsFree: Bool)
        case processing(mode: Mode)
        case done(words: Int)
        case toast(Toast)

        var isListening: Bool { if case .listening = self { true } else { false } }
        var isBusy: Bool {
            switch self {
            case .listening, .processing: true
            default: false
            }
        }
        var toast: Toast? { if case .toast(let t) = self { t } else { nil } }
    }

    private(set) var state: State = .idle
    /// Partial LLM output while a command streams in (shown in the bar).
    private(set) var streamingText = ""
    /// Last inserted text, for "paste/copy last transcript".
    private(set) var lastText: String?
    /// Words Sotto just learned from your corrections (shown as a banner in Home).
    private(set) var learnedWords: [String] = []
    /// "Using MacBook Pro Microphone": floats above the bar briefly when listening starts.
    private(set) var micNotice: String?

    let recorder: AudioRecorder
    private let prefs: Preferences
    private let container: ModelContainer
    private let router: EngineRouter
    private let cloud: SottoCloud

    private var context = DictationContext()
    /// Accessibility reads run in the background while you talk; awaited when processing starts.
    private var contextTask: Task<DictationContext, Never>?
    /// How long each stage of recent dictations took (newest first), for diagnostics and bug reports.
    private(set) var timings: [Timing] = []
    private(set) var recentErrors: [String] = []

    struct Timing: Equatable {
        var at = Date()
        var engine: String
        var audio: Double
        var speech: Double = 0
        var rewrite: Double = 0
        var total: Double = 0
        var summary: String {
            String(format: "%@ · %.1fs audio · speech %.2fs · rewrite %.2fs · total %.2fs", engine, audio, speech, rewrite, total)
        }
    }
    private var selection: String?
    /// The streaming upload for the current recording (cloud engines).
    private var live: LiveTranscription?
    private var cancelToken = CancelToken()
    private var work: Task<Void, Never>?
    private var resetTask: Task<Void, Never>?

    /// Overrides insertion (used by Chat and the practice step) — receives the final text instead.
    var captureHandler: ((String) -> Void)?

    init(recorder: AudioRecorder, router: EngineRouter, cloud: SottoCloud, prefs: Preferences, container: ModelContainer) {
        self.recorder = recorder
        self.router = router
        self.cloud = cloud
        self.prefs = prefs
        self.container = container
        recorder.onFailure = { [weak self] error in
            guard let self, self.state.isListening else { return }
            self.stopLiveUpload(cancel: true)
            self.state = .idle
            MediaDucker.restore()
            self.flash(error.localizedDescription)
        }
        SoundBoard.prepare()
    }

    /// Below this, a press is a tap (part of a double-tap or a mistake), not a dictation.
    static let tapThreshold: TimeInterval = 0.3

    // MARK: Hotkey events

    func handle(_ event: HotkeyMonitor.Event) {
        switch event {
        case .holdBegan(let action):
            if case .listening(_, true) = state { finish(); return }
            guard !state.isBusy else { return }
            begin(action == .commandMode ? .command : .dictate, handsFree: false)
        case .holdEnded(_, let held):
            guard case .listening(_, false) = state else { return }
            // A quick tap is either a mistake or the first half of a double-tap: drop it quietly.
            if held < Self.tapThreshold { cancel(silently: true) } else { finish() }
        case .upgradedToCommand:
            if case .listening(.dictate, let hf) = state {
                state = .listening(mode: .command, handsFree: hf)
                Task { selection = await SelectionReader.selectedText() }
            }
        case .doubleTap:
            if case .listening(let mode, false) = state {
                lock(mode)
            } else if !state.isBusy {
                begin(.dictate, handsFree: true)
            }
        case .trigger(let action):
            trigger(action)
        case .interrupted:
            if state.isListening, recorder.elapsed < 0.5 { cancel(silently: true) }
        }
    }

    func trigger(_ action: ShortcutAction) {
        switch action {
        case .handsFree:
            switch state {
            case .listening(_, true): finish()
            case .listening(let mode, false): lock(mode)
            default: if !state.isBusy { begin(.dictate, handsFree: true) }
            }
        case .cancel:
            if state.isBusy { cancel(silently: false) } else if state.toast != nil { dismissToast() }
        case .pasteLast:
            if let lastText { TextInserter.insert(lastText) }
        case .copyLast:
            guard let lastText else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(lastText, forType: .string)
            show(Toast(kind: .copied, text: "Copied last transcript", duration: 1.6))
        case .quickNote:
            toggle(mode: .note)
        case .pushToTalk, .commandMode:
            break
        }
    }

    /// Whether the cancel key should be captured right now (only while Sotto owns the moment).
    var wantsCancelKey: Bool { state.isBusy || state.toast != nil }

    /// Start/stop from UI (menu bar, practice field, chat mic).
    func toggle(mode: Mode = .dictate) {
        if state.isListening { finish() } else if !state.isBusy { begin(mode, handsFree: true) }
    }

    // MARK: Pipeline

    func begin(_ mode: Mode, handsFree: Bool) {
        if let reason = router.readiness {
            if prefs.engineMode == .cloud, cloud.remainingWords == 0 {
                show(Toast(kind: .upgrade, text: "You've used this week's free words", duration: 5))
            } else { flash(reason) }
            return
        }
        pendingUndo = nil
        resetTask?.cancel()
        let front = NSWorkspace.shared.frontmostApplication
        let (name, bundle, pid) = (front?.localizedName, front?.bundleIdentifier, front?.processIdentifier)
        context = DictationContext(appName: name, bundleID: bundle)
        contextTask = prefs.contextAware
            ? Task.detached(priority: .userInitiated) { DictationContext.read(appName: name, bundleID: bundle, pid: pid) }
            : nil
        selection = nil
        streamingText = ""
        cancelToken = CancelToken()
        startLiveUpload()
        do {
            try recorder.start(deviceUID: prefs.microphoneUID)
        } catch {
            stopLiveUpload(cancel: true)
            flash(error.localizedDescription)
            return
        }
        state = .listening(mode: mode, handsFree: handsFree)
        SoundBoard.play(handsFree ? .lock : .start, enabled: prefs.playSounds)
        announceMicrophone()
        if prefs.muteMedia {
            // Let the start cue play before silencing other audio.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                if self?.state.isListening == true { MediaDucker.mute() }
            }
        }
        if mode == .command { Task { selection = await SelectionReader.selectedText() } }
        router.warmUp()
    }

    /// Hold → hands-free without a gap in the recording.
    private func lock(_ mode: Mode) {
        state = .listening(mode: mode, handsFree: true)
        SoundBoard.play(.lock, enabled: prefs.playSounds)
    }

    func cancel(silently: Bool) {
        let wasListening = state.isListening
        let mode: Mode = { if case .listening(let m, _) = state { m } else if case .processing(let m) = state { m } else { .dictate } }()
        work?.cancel()
        cancelToken.cancel()
        var captured: [Float] = []
        var duration: Double = 0
        if recorder.isRecording { (captured, duration) = recorder.stop() }
        stopLiveUpload(cancel: true)
        MediaDucker.restore()
        streamingText = ""
        if silently { state = .idle; return }
        SoundBoard.play(.cancel, enabled: prefs.playSounds)
        // Keep the audio around so the user can change their mind.
        if wasListening, duration > 0.6, !AudioRecorder.isSilent(captured) {
            pendingUndo = (captured, duration, mode, context)
            show(Toast(kind: .cancelled, text: "Transcript cancelled", duration: 5))
        } else {
            state = .idle
        }
    }

    /// Restores a cancelled dictation and processes it after all.
    func undoCancel() {
        guard let undo = pendingUndo else { return }
        pendingUndo = nil
        resetTask?.cancel()
        cancelToken = CancelToken()
        context = undo.context
        process(samples: undo.samples, duration: undo.duration, mode: undo.mode)
    }

    func dismissToast() {
        resetTask?.cancel()
        pendingUndo = nil
        state = .idle
    }

    private var pendingUndo: (samples: [Float], duration: Double, mode: Mode, context: DictationContext)?
    private var lastAnnouncedMic: String?

    private func announceMicrophone() {
        let name = prefs.microphoneUID.flatMap { uid in AudioDevices.inputs().first { $0.id == uid }?.name }
            ?? AudioDevices.defaultInputName() ?? "Microphone"
        guard name != lastAnnouncedMic else { return }
        lastAnnouncedMic = name
        micNotice = "Using \(name)"
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            if micNotice == "Using \(name)" { micNotice = nil }
        }
    }

    func finish() {
        guard case .listening(let mode, _) = state else { return }
        let (rawSamples, duration) = recorder.stop()
        let streaming = live
        live = nil
        stopLiveUpload(cancel: false)
        MediaDucker.restore()
        SoundBoard.play(.stop, enabled: prefs.playSounds)
        micNotice = nil
        if AudioRecorder.isSilent(rawSamples) || AudioRecorder.voicedSeconds(rawSamples) < 0.25 {
            // No real speech: transcribing it is how whisper invents sentences.
            streaming?.cancel()
            flash("Didn't catch that. Try speaking up")
            return
        }
        process(samples: rawSamples, duration: duration, mode: mode, live: streaming)
    }

    /// Words to bias recognition toward: dictionary, the user's own name, and snippet cues.
    private func vocabulary(_ entries: [DictionaryApplier.Entry], _ snippets: [SnippetExpander.Item]) -> [String] {
        Array(NSOrderedSet(array: entries.map(\.word) + [prefs.userName].filter { !$0.isEmpty } + snippets.map(\.trigger))) as? [String]
            ?? entries.map(\.word)
    }

    /// Starts streaming the recording to the cloud as it's captured (no-op for on-device).
    private func startLiveUpload() {
        live?.cancel()
        live = router.liveTranscription(language: prefs.language)
        guard let live else { recorder.relay.set(nil); return }
        recorder.relay.set { live.append($0) }
        // Open right away: waiting for the Accessibility read (which can take seconds in Chrome or
        // Electron apps) only delayed the upload. The speech prompt needs just your vocabulary and the app.
        live.open(prompt: Prompts.speechPrompt(dictionary: vocabulary(dictionaryEntries(), snippetItems()), context: context))
    }

    private func stopLiveUpload(cancel: Bool) {
        recorder.relay.set(nil)
        if cancel { live?.cancel(); live = nil }
    }

    private func process(samples rawSamples: [Float], duration: Double, mode: Mode, live: LiveTranscription? = nil) {
        state = .processing(mode: mode)
        let token = cancelToken
        let contextTask = self.contextTask
        let fallbackContext = self.context
        let engineName = prefs.engineMode.rawValue + (live != nil ? " (live)" : "")

        work = Task {
            var timing = Timing(engine: engineName, audio: duration)
            let started = Date()
            // The text near the cursor is a nice-to-have. Never wait more than a beat for it.
            let context = await Self.value(of: contextTask, within: 0.15) ?? fallbackContext
            self.context = context
            do {
                let result = try await produce(samples: rawSamples, duration: duration, mode: mode, context: context,
                                               live: live, token: token, timing: &timing)
                guard let result else { flash("Didn't catch that. Try speaking up"); return }
                var text = result.text
                try Task.checkCancellation()
                if token.isCancelled { return }
                if mode == .note {
                    saveNote(text)
                } else if let handler = captureHandler {
                    handler(text)
                } else {
                    text = Self.joinWithExisting(text, before: context.textBeforeCursor)
                    TextInserter.insert(text)
                    if prefs.autoLearn, mode == .dictate { scheduleLearning(inserted: text, context: context) }
                }
                lastText = text.trimmingCharacters(in: .whitespaces)
                let words = TextStats.wordCount(text)
                if prefs.engineMode == .cloud { cloud.noteUsage(words: words) }
                timing.total = Date().timeIntervalSince(started)
                save(text: text, raw: result.raw, duration: duration, mode: mode, context: context, samples: rawSamples,
                     latency: timing.total)
                state = .done(words: words)
                streamingText = ""
                record(timing)
                scheduleReset(after: 0.9)
            } catch is CancellationError {
                state = .idle
            } catch CloudError.quotaExceeded {
                show(Toast(kind: .upgrade, text: "You've used this week's free words", duration: 6))
                Task { await cloud.refresh() }
            } catch {
                // Never lose a dictation: keep the audio in History with a Retry button.
                let message = Self.friendly(error)
                recentErrors.insert("\(Date().formatted(date: .omitted, time: .standard)) \(message)", at: 0)
                lastFailed = saveFailed(samples: rawSamples, duration: duration, mode: mode, context: context, message: message)
                streamingText = ""
                show(Toast(kind: .failed, text: "\(message). Saved to History", duration: 8))
            }
        }
    }

    /// Speech → text → cleanup / rewrite / command. Returns nil when nothing was said.
    private func produce(samples rawSamples: [Float], duration: Double, mode: Mode, context: DictationContext,
                         live: LiveTranscription?, token: CancelToken, timing: inout Timing) async throws -> (raw: String, text: String)? {
        let entries = dictionaryEntries()
        let snippets = snippetItems()
        let words = vocabulary(entries, snippets)
        let profile = AppProfile.detect(context)
        let tone = prefs.styles[context.category] ?? .formal
        let polish = prefs.aiPolish && router.canUseLanguageModel && (prefs.engineMode != .local || prefs.localPolish)

        // 1. Speech. The live upload has been streaming all along, so this is usually one round trip.
        var t0 = Date()
        let raw: String
        if let live, let streamed = try? await Self.result(of: live, within: 4 + duration * 0.25) {
            raw = streamed
        } else {
            live?.cancel()
            try Task.checkCancellation()
            raw = try await router.transcribe(Loudness.normalize(rawSamples), language: prefs.language,
                                              prompt: Prompts.speechPrompt(dictionary: words, context: context), cancel: token)
        }
        timing.speech = Date().timeIntervalSince(t0)
        var text = Cleanup.apply(raw)
        if Self.isLikelyHallucination(text, duration: duration) { text = "" }
        guard !text.isEmpty else { return nil }

        // 2. Command mode: transform the selection, or write something when explicitly asked to.
        if mode == .command {
            let selected = selection?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !selected.isEmpty || Prompts.isWritingRequest(text) {
                t0 = Date()
                defer { timing.rewrite = Date().timeIntervalSince(t0) }
                let out = try await router.complete(.command, system: selected.isEmpty ? Prompts.commandWrite : Prompts.command,
                                                    user: Prompts.commandUser(selection: selected.isEmpty ? nil : selected, instruction: text, context: context),
                                                    maxTokens: 900, temperature: 0.3, cancel: token) { piece in
                    Task { @MainActor in self.streamingText += piece }
                }
                return (raw, Self.stripWrapping(out))
            }
            // Nothing selected and not a writing request: it's dictation. Format it, never answer it.
        }

        // 3. Dictation: dictionary, snippets, rewrite, tone.
        text = DictionaryApplier.apply(text, entries: entries)
        let expanded = SnippetExpander.apply(text, snippets: snippets)
        let hitSnippet = expanded != text
        text = expanded
        if polish, !hitSnippet, Self.wantsRewrite(text) || (profile.rewritesShortText && TextStats.wordCount(text) >= 5) {
            t0 = Date()
            let input = Prompts.PolishInput(transcript: text, tone: tone, context: context, dictionary: words, profile: profile)
            // The rewrite is an improvement, not a requirement: if it fails, the clean transcript still goes in.
            // One attempt, no retries: if the rewrite is slow or rate-limited, your clean transcript goes in now.
            if let polished = try? await Self.result(within: 2.5, {
                try await self.router.complete(.polish, system: Prompts.polishSystem(input), user: Prompts.polishUser(input),
                                               examples: Prompts.polishExamples(for: profile),
                                               maxTokens: max(80, TextStats.wordCount(text) * 3), temperature: 0.1, cancel: token)
            }) {
                let cleaned = Self.normalizePunctuation(Self.stripWrapping(polished))
                if Self.isSanePolish(original: text, polished: cleaned) { text = DictionaryApplier.apply(cleaned, entries: entries) }
            }
            try Task.checkCancellation()
            timing.rewrite = Date().timeIntervalSince(t0)
        }
        if mode != .note, !hitSnippet {
            if profile.dropsPeriodOnShortText, !text.contains("\n"), TextStats.wordCount(text) < 12 {
                text = Self.dropTrailingPeriod(text)
            } else if profile.appliesTone {
                text = ToneFormatter.apply(text, tone: tone)
            }
        }
        return (raw, text)
    }

    private static func value<T: Sendable>(of task: Task<T, Never>?, within seconds: Double) async -> T? {
        guard let task else { return nil }
        return await withTaskGroup(of: T?.self) { group in
            group.addTask { await task.value }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)); return nil }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }

    /// Waits for the streamed transcript, giving up (so the caller can re-upload) if it's late.
    private static func result(within seconds: Double, _ work: @escaping @Sendable () async throws -> String) async throws -> String {
        try await withThrowingTaskGroup(of: String?.self) { group in
            group.addTask { try await work() }
            group.addTask { try await Task.sleep(for: .seconds(seconds)); return nil }
            defer { group.cancelAll() }
            guard let first = try await group.next(), let text = first else { throw URLError(.timedOut) }
            return text
        }
    }

    /// Model typography that pastes badly or reads as robotic: non-breaking hyphens, em dashes, semicolons
    /// (unless spoken), curly quotes in plain text fields.
    static func normalizePunctuation(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\u{2011}", with: "-").replacingOccurrences(of: "\u{2010}", with: "-")
            .replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
            .replacingOccurrences(of: " — ", with: ", ").replacingOccurrences(of: "—", with: ", ")
        if !t.contains("`") { t = t.replacingOccurrences(of: "; ", with: ". ") }
        // Re-capitalise after a semicolon that became a full stop.
        var out = "", capNext = false
        var prev: Character = " "
        for ch in t {
            if capNext, ch.isLetter { out.append(contentsOf: ch.uppercased()); capNext = false } else { out.append(ch) }
            if ch == " " && prev == "." { capNext = true } else if ch != " " { capNext = false }
            prev = ch
        }
        return out.replacingOccurrences(of: " ,", with: ",").replacingOccurrences(of: ",,", with: ",")
    }

    private static func result(of live: LiveTranscription, within seconds: Double) async throws -> String {
        try await withThrowingTaskGroup(of: String?.self) { group in
            group.addTask { try await live.finish() }
            group.addTask { try await Task.sleep(for: .seconds(seconds)); return nil }
            defer { group.cancelAll() }
            guard let first = try await group.next(), let text = first else { throw URLError(.timedOut) }
            return text
        }
    }

    static func friendly(_ error: Error) -> String {
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost: return "You're offline"
            case .timedOut: return "The connection was too slow"
            default: return "Couldn't reach the server"
            }
        }
        if let e = error as? CloudError, case .unauthorized = e { return "Your Groq key was rejected" }
        return (error as? LocalizedError)?.errorDescription?.trimmingCharacters(in: CharacterSet(charactersIn: ". ")) ?? "Something went wrong"
    }

    // MARK: Retry

    /// The most recent failed dictation (the pill's Retry button).
    private(set) var lastFailed: Dictation?
    /// Items being retried right now (History shows a spinner).
    private(set) var retrying: Set<UUID> = []

    /// From the pill: retry the dictation that just failed and type it where you are.
    func retryLast() {
        guard let item = lastFailed else { return }
        dismissToast()
        retry(item, insert: true)
    }

    /// Re-runs a saved recording. From History the result is copied (you've moved on); from the pill it's typed.
    func retry(_ item: Dictation, insert: Bool = false) {
        guard !retrying.contains(item.id), let url = item.audioURL else { return }
        retrying.insert(item.id)
        let mode: Mode = item.kind == Dictation.Kind.note.rawValue ? .note : .dictate
        let context = DictationContext(appName: item.appName, bundleID: item.appBundleID)
        if insert { state = .processing(mode: mode) }
        Task {
            defer { retrying.remove(item.id) }
            guard let samples = await Task.detached(priority: .userInitiated, operation: { Recordings.load(url) }).value else {
                if insert { flash("Couldn't open that recording") }
                return
            }
            var timing = Timing(engine: "retry", audio: item.durationSeconds)
            do {
                guard let result = try await produce(samples: samples, duration: item.durationSeconds, mode: mode, context: context,
                                                     live: nil, token: CancelToken(), timing: &timing) else {
                    item.errorMessage = "No speech in this recording"
                    try? container.mainContext.save()
                    if insert { flash("Didn't catch that. Try speaking up") }
                    return
                }
                item.text = result.text
                item.rawText = result.raw
                item.wordCount = TextStats.wordCount(result.text)
                item.status = "ok"
                item.errorMessage = nil
                try? container.mainContext.save()
                if lastFailed?.id == item.id { lastFailed = nil }
                lastText = result.text
                if insert, mode == .dictate {
                    TextInserter.insert(result.text)
                    state = .done(words: item.wordCount)
                    scheduleReset(after: 0.9)
                } else {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result.text, forType: .string)
                    show(Toast(kind: .copied, text: "Fixed and copied. Paste it anywhere", duration: 2.4))
                }
            } catch {
                item.errorMessage = Self.friendly(error)
                try? container.mainContext.save()
                show(Toast(kind: .failed, text: "\(Self.friendly(error)). Try again in a moment", duration: 6))
            }
        }
    }

    private func record(_ timing: Timing) {
        timings.insert(timing, at: 0)
        if timings.count > 20 { timings.removeLast() }
        print("[Sotto] \(timing.summary)")
    }

    /// Short, clean phrases go straight in: whisper already punctuates them, and skipping the rewrite
    /// saves a network round trip. Anything with fillers, self-corrections or list cues gets polished.
    static func wantsRewrite(_ text: String) -> Bool {
        let words = TextStats.wordCount(text)
        if words <= 2 { return false }
        if words >= 9 { return true }
        let t = " " + text.lowercased() + " "
        let cues = [" um ", " uh ", " erm ", " like, ", " i mean ", " scratch that", " actually ", " no wait", " sorry ",
                    " new line", " new paragraph", " bullet", " number one", " comma", " period", " full stop",
                    " question mark", " dollars", " percent", " at gmail", " dot com", " you know "]
        return cues.contains { t.contains($0) }
    }

    // MARK: Text helpers

    /// Small models sometimes answer the text instead of rewriting it; fall back to the original then.
    /// Whisper invents stock phrases on near-silent or very short audio ("Thank you.", "Thanks for watching!").
    static func isLikelyHallucination(_ text: String, duration: Double) -> Bool {
        let t = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        let stock: Set<String> = ["thank you", "thanks for watching", "thank you for watching", "thanks", "you", "bye",
                                  "please subscribe", "subtitles by the amara.org community", "♪", "music",
                                  "i'm going to go to the next video", "see you in the next video", "i'll see you in the next video",
                                  "thank you so much for watching", "like and subscribe", "bye bye", "thank you very much"]
        return stock.contains(t) && duration < 6
    }

    static func isSanePolish(original: String, polished: String) -> Bool {
        let a = TextStats.wordCount(original), b = TextStats.wordCount(polished)
        guard b > 0 else { return false }
        guard Double(b) <= Double(a) * 1.5 + 6 && Double(b) >= Double(a) * 0.3 else { return false }
        // Most of the rewrite's words must come from what was said; otherwise the model answered
        // the text or echoed an example.
        func words(_ s: String) -> [String] {
            s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 2 }
        }
        // A spoken question must stay a question (small models love to answer it instead).
        let opener = original.lowercased().split(separator: " ").first.map(String.init) ?? ""
        let interrogatives: Set<String> = ["what", "what's", "whats", "who", "why", "how", "when", "where", "which",
                                          "can", "could", "should", "would", "is", "are", "do", "does", "did", "will"]
        if interrogatives.contains(opener), !polished.contains("?"), TextStats.wordCount(original) <= 14 { return false }
        let heard = Set(words(original))
        let out = words(polished)
        guard !out.isEmpty else { return true }
        let shared = out.filter { heard.contains($0) }.count
        guard Double(shared) / Double(out.count) >= 0.5 else { return false }
        // Nothing they said may go missing, unless they corrected themselves ("scratch that", "no wait").
        let fillers: Set<String> = ["um", "uh", "erm", "like", "you", "know", "mean", "sort", "kind", "just", "basically",
                                    "actually", "literally", "really", "so", "okay", "well", "the", "and", "but", "bro"]
        let kept = Set(out)
        let content = words(original).filter { !fillers.contains($0) }
        guard content.count >= 6 else { return true }
        let recall = Double(content.filter { kept.contains($0) }.count) / Double(content.count)
        let corrected = ["scratch that", "no wait", "i mean", "actually", "sorry", "rather", "instead"].contains { original.lowercased().contains($0) }
        return recall >= (corrected ? 0.7 : 0.85)
    }

    static func stripWrapping(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["Output:", "Rewritten text:", "Here is the cleaned text:", "Here's the cleaned-up text:"] where t.hasPrefix(prefix) {
            t = String(t.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if t.count > 2, (t.hasPrefix("\"") && t.hasSuffix("\"")) || (t.hasPrefix("“") && t.hasSuffix("”")) {
            t = String(t.dropFirst().dropLast())
        }
        return t
    }

    static func dropTrailingPeriod(_ s: String) -> String {
        s.hasSuffix(".") && !s.hasSuffix("..") ? String(s.dropLast()) : s
    }

    /// Adds a leading space when continuing a sentence, and lowercases the first letter mid-sentence.
    static func joinWithExisting(_ text: String, before: String?) -> String {
        guard let before, let last = before.last, !text.isEmpty else { return text }
        if last.isWhitespace || last.isNewline { return text }
        var t = text
        let midSentence = !".!?:\n".contains(last)
        if midSentence, let first = t.first, first.isUppercase, t.count > 1,
           !(t.dropFirst().first?.isUppercase ?? false), !t.hasPrefix("I ") {
            t = first.lowercased() + t.dropFirst()
        }
        return " " + t
    }

    // MARK: Learning

    private func scheduleLearning(inserted: String, context: DictationContext) {
        Task {
            try? await Task.sleep(for: .seconds(9))
            guard let now = context.currentFieldText() else { return }
            let fixes = CorrectionLearner.corrections(inserted: inserted, fieldNow: now)
            guard !fixes.isEmpty else { return }
            let existing = Set(dictionaryEntries().map { $0.word.lowercased() })
            for fix in fixes where !existing.contains(fix.fixed.lowercased()) {
                container.mainContext.insert(DictionaryEntry(word: fix.fixed, learned: true))
                learnedWords.append(fix.fixed)
            }
            try? container.mainContext.save()
        }
    }

    func clearLearned() { learnedWords = [] }

    // MARK: State helpers

    private func flash(_ message: String) {
        recentErrors.insert("\(Date().formatted(date: .omitted, time: .standard)) \(message)", at: 0)
        if recentErrors.count > 10 { recentErrors.removeLast() }
        show(Toast(kind: .error, text: message, duration: 2.6))
    }

    private func show(_ toast: Toast) {
        state = .toast(toast)
        scheduleReset(after: toast.duration)
    }

    private func scheduleReset(after seconds: Double) {
        resetTask?.cancel()
        resetTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            switch state {
            case .done, .toast:
                pendingUndo = nil
                state = .idle
            default: break
            }
        }
    }

    // MARK: Store

    private func dictionaryEntries() -> [DictionaryApplier.Entry] {
        let items = (try? container.mainContext.fetch(FetchDescriptor<DictionaryEntry>())) ?? []
        return items.map { .init(word: $0.word, misspelling: $0.misspelling) }
    }

    private func snippetItems() -> [SnippetExpander.Item] {
        let items = (try? container.mainContext.fetch(FetchDescriptor<Snippet>())) ?? []
        return items.map { .init(trigger: $0.trigger, expansion: $0.expansion) }
    }

    private func save(text: String, raw: String, duration: Double, mode: Mode, context: DictationContext, samples: [Float], latency: Double) {
        guard prefs.saveHistory else { return }
        let kind: Dictation.Kind = mode == .command ? .command : (mode == .note ? .note : .dictation)
        let item = Dictation(text: text.trimmingCharacters(in: .whitespaces), rawText: raw,
                             appName: captureHandler == nil ? context.appName : "Sotto",
                             appBundleID: context.bundleID, duration: duration, kind: kind)
        if prefs.keepRecordings { item.audioFile = Recordings.save(samples, id: item.id) }
        item.latencyMs = Int(latency * 1000)
        container.mainContext.insert(item)
        try? container.mainContext.save()
    }

    /// Failed dictations are always kept (with their audio) so they can be retried, even with history off.
    private func saveFailed(samples: [Float], duration: Double, mode: Mode, context: DictationContext, message: String) -> Dictation {
        let kind: Dictation.Kind = mode == .note ? .note : .dictation
        let item = Dictation(text: "", rawText: "", appName: context.appName, appBundleID: context.bundleID, duration: duration, kind: kind)
        item.status = "failed"
        item.errorMessage = message
        item.audioFile = Recordings.save(samples, id: item.id)
        container.mainContext.insert(item)
        try? container.mainContext.save()
        return item
    }

    private func saveNote(_ text: String) {
        container.mainContext.insert(Note(body: text.trimmingCharacters(in: .whitespaces)))
        try? container.mainContext.save()
    }
}
