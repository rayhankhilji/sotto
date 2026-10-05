import AppKit
import SwiftData
import Observation

/// The hold-to-talk state machine: hotkey → record → transcribe → clean/polish → insert → learn → save.
@MainActor @Observable
final class DictationController {
    enum Mode: Equatable { case dictate, command, note }

    /// Transient message shown in the bar's place.
    struct Toast: Equatable, Identifiable {
        enum Kind: Equatable { case cancelled, info, error, upgrade, copied }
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
    private var selection: String?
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
    }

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
            if held < 0.25 { cancel(silently: true) } else { finish() }
        case .upgradedToCommand:
            if case .listening(.dictate, let hf) = state {
                state = .listening(mode: .command, handsFree: hf)
                Task { selection = await SelectionReader.selectedText() }
            }
        case .doubleTap:
            if case .listening(let mode, false) = state {
                state = .listening(mode: mode, handsFree: true)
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
            case .listening(let mode, false): state = .listening(mode: mode, handsFree: true)
            default: if !state.isBusy { begin(.dictate, handsFree: true) }
            }
        case .cancel:
            if state.isBusy { cancel(silently: false) } else if state.toast != nil { dismissToast() }
        case .pasteLast:
            if let lastText { Task { await TextInserter.insert(lastText) } }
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
        context = prefs.contextAware ? .capture() : DictationContext(appName: NSWorkspace.shared.frontmostApplication?.localizedName,
                                                                      bundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        selection = nil
        streamingText = ""
        cancelToken = CancelToken()
        do {
            try recorder.start(deviceUID: prefs.microphoneUID)
        } catch {
            flash(error.localizedDescription)
            return
        }
        state = .listening(mode: mode, handsFree: handsFree)
        Sounds.play(.start, enabled: prefs.playSounds)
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

    func cancel(silently: Bool) {
        let wasListening = state.isListening
        let mode: Mode = { if case .listening(let m, _) = state { m } else if case .processing(let m) = state { m } else { .dictate } }()
        work?.cancel()
        cancelToken.cancel()
        var captured: [Float] = []
        var duration: Double = 0
        if recorder.isRecording { (captured, duration) = recorder.stop() }
        MediaDucker.restore()
        streamingText = ""
        if silently { state = .idle; return }
        Sounds.play(.cancel, enabled: prefs.playSounds)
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
        MediaDucker.restore()
        Sounds.play(.stop, enabled: prefs.playSounds)
        micNotice = nil
        if AudioRecorder.isSilent(rawSamples) {
            flash("Didn't catch that. Try speaking up")
            return
        }
        process(samples: rawSamples, duration: duration, mode: mode)
    }

    private func process(samples rawSamples: [Float], duration: Double, mode: Mode) {
        state = .processing(mode: mode)
        let samples = Loudness.normalize(rawSamples)
        let token = cancelToken
        let context = self.context
        let entries = dictionaryEntries()
        let snippets = snippetItems()
        let language = prefs.language
        let tone = prefs.styles[context.category] ?? .formal
        // Vocabulary hints: dictionary, the user's own name, and snippet cues.
        let dictionaryWords = Array(NSOrderedSet(array: entries.map(\.word) + [prefs.userName].filter { !$0.isEmpty }
                                    + snippets.map(\.trigger))) as? [String] ?? entries.map(\.word)
        let polish = prefs.aiPolish && router.canUseLanguageModel && (prefs.engineMode != .local || prefs.localPolish)

        work = Task {
            do {
                let raw = try await router.transcribe(samples, language: language,
                                                      prompt: Prompts.speechPrompt(dictionary: dictionaryWords, context: context),
                                                      cancel: token)
                var text = Cleanup.apply(raw)
                if Self.isLikelyHallucination(text, duration: duration) { text = "" }
                guard !text.isEmpty else { flash("Didn't catch that. Try speaking up"); return }

                switch mode {
                case .command:
                    let selected = self.selection
                    text = try await router.complete(.command, system: Prompts.command,
                                                     user: Prompts.commandUser(selection: selected, instruction: text, context: context),
                                                     maxTokens: 900, temperature: 0.3, cancel: token) { piece in
                        Task { @MainActor in self.streamingText += piece }
                    }
                case .dictate, .note:
                    text = DictionaryApplier.apply(text, entries: entries)
                    let expanded = SnippetExpander.apply(text, snippets: snippets)
                    let hitSnippet = expanded != text
                    text = expanded
                    if polish, !hitSnippet, TextStats.wordCount(text) > 2 {
                        let input = Prompts.PolishInput(transcript: text, tone: tone, context: context, dictionary: dictionaryWords)
                        let polished = try await router.complete(.polish, system: Prompts.polishSystem(input), user: Prompts.polishUser(input),
                                                                 examples: Prompts.polishExamples,
                                                                 maxTokens: max(80, TextStats.wordCount(text) * 3),
                                                                 temperature: 0.1, cancel: token)
                        let cleaned = Self.stripWrapping(polished)
                        if Self.isSanePolish(original: text, polished: cleaned) {
                            text = DictionaryApplier.apply(cleaned, entries: entries)
                        }
                    }
                    if mode == .dictate, !hitSnippet {
                        text = context.isDeveloperApp && !text.contains("\n") && TextStats.wordCount(text) < 12
                            ? Self.dropTrailingPeriod(text)
                            : ToneFormatter.apply(text, tone: tone)
                    }
                }
                try Task.checkCancellation()
                if token.isCancelled { return }
                if mode == .note {
                    saveNote(text)
                } else if let handler = captureHandler {
                    handler(text)
                } else {
                    text = Self.joinWithExisting(text, before: context.textBeforeCursor)
                    await TextInserter.insert(text)
                    if prefs.autoLearn, mode == .dictate { scheduleLearning(inserted: text, context: context) }
                }
                lastText = text.trimmingCharacters(in: .whitespaces)
                let words = TextStats.wordCount(text)
                if prefs.engineMode == .cloud { cloud.noteUsage(words: words) }
                save(text: text, raw: raw, duration: duration, mode: mode, context: context)
                state = .done(words: words)
                streamingText = ""
                scheduleReset(after: 0.9)
            } catch is CancellationError {
                state = .idle
            } catch CloudError.quotaExceeded {
                show(Toast(kind: .upgrade, text: "You've used this week's free words", duration: 6))
                Task { await cloud.refresh() }
            } catch {
                flash(error.localizedDescription)
            }
        }
    }

    // MARK: Text helpers

    /// Small models sometimes answer the text instead of rewriting it; fall back to the original then.
    /// Whisper invents stock phrases on near-silent or very short audio ("Thank you.", "Thanks for watching!").
    static func isLikelyHallucination(_ text: String, duration: Double) -> Bool {
        let t = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        let stock: Set<String> = ["thank you", "thanks for watching", "thank you for watching", "thanks", "you", "bye",
                                  "please subscribe", "subtitles by the amara.org community", "♪", "music"]
        return stock.contains(t) && duration < 2.5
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
        return Double(shared) / Double(out.count) >= 0.5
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

    private func save(text: String, raw: String, duration: Double, mode: Mode, context: DictationContext) {
        guard prefs.saveHistory else { return }
        let kind: Dictation.Kind = mode == .command ? .command : (mode == .note ? .note : .dictation)
        let item = Dictation(text: text.trimmingCharacters(in: .whitespaces), rawText: raw,
                             appName: captureHandler == nil ? context.appName : "Sotto",
                             appBundleID: context.bundleID, duration: duration, kind: kind)
        container.mainContext.insert(item)
        try? container.mainContext.save()
    }

    private func saveNote(_ text: String) {
        container.mainContext.insert(Note(body: text.trimmingCharacters(in: .whitespaces)))
        try? container.mainContext.save()
    }
}

enum Sounds {
    enum Cue { case start, stop, cancel }
    static func play(_ cue: Cue, enabled: Bool) {
        guard enabled else { return }
        let name: String = switch cue {
        case .start: "Tink"
        case .stop: "Pop"
        case .cancel: "Bottle"
        }
        let sound = NSSound(named: NSSound.Name(name))?.copy() as? NSSound
        sound?.volume = 0.18
        sound?.play()
    }
}
