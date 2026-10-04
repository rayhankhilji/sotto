import AppKit
import SwiftData
import Observation

/// The hold-to-talk state machine: hotkey → record → transcribe → clean/polish → insert → save.
@MainActor @Observable
final class DictationController {
    enum Mode: Equatable { case dictate, command, note }

    enum State: Equatable {
        case idle
        case listening(mode: Mode, handsFree: Bool)
        case processing(mode: Mode)
        case done(words: Int)
        case message(String)

        var isListening: Bool { if case .listening = self { true } else { false } }
        var isBusy: Bool { if case .idle = self { false } else if case .done = self { false } else if case .message = self { false } else { true } }
    }

    private(set) var state: State = .idle
    /// Partial LLM output while a command/polish streams in (shown in the bar).
    private(set) var streamingText = ""

    let recorder: AudioRecorder
    private let transcriber: Transcriber
    private let llm: LanguageModel
    private let prefs: Preferences
    private let container: ModelContainer

    private var context = ActiveAppContext(name: nil, bundleID: nil)
    private var selection: String?
    private var cancelToken = CancelToken()
    private var work: Task<Void, Never>?
    private var resetTask: Task<Void, Never>?

    /// Overrides insertion (used by Chat and the practice step) — receives the final text instead.
    var captureHandler: ((String) -> Void)?

    init(recorder: AudioRecorder, transcriber: Transcriber, llm: LanguageModel, prefs: Preferences, container: ModelContainer) {
        self.recorder = recorder
        self.transcriber = transcriber
        self.llm = llm
        self.prefs = prefs
        self.container = container
    }

    var tier: ModelTier? { prefs.tier.map(ModelCatalog.tier) }

    // MARK: Hotkey events

    func handle(_ event: HotkeyMonitor.Event) {
        switch event {
        case .down(let command):
            if case .listening(_, true) = state { finish(); return }
            guard !state.isBusy else { return }
            begin(command ? .command : .dictate, handsFree: false)
        case .up(let held):
            guard case .listening(let mode, false) = state else { return }
            if held < 0.25 { cancel(silently: true) } else { _ = mode; finish() }
        case .doubleTap:
            if case .listening(let mode, false) = state {
                state = .listening(mode: mode, handsFree: true)
            } else if !state.isBusy {
                begin(.dictate, handsFree: true)
            }
        case .commandModifier:
            if case .listening(.dictate, let hf) = state {
                state = .listening(mode: .command, handsFree: hf)
                Task { selection = await SelectionReader.selectedText() }
            }
        case .escape:
            cancel(silently: false)
        case .interrupted:
            if state.isListening, recorder.elapsed < 0.5 { cancel(silently: true) }
        }
    }

    /// Start/stop from UI (menu bar, practice field, chat mic).
    func toggle(mode: Mode = .dictate) {
        if state.isListening { finish() } else if !state.isBusy { begin(mode, handsFree: true) }
    }

    // MARK: Pipeline

    func begin(_ mode: Mode, handsFree: Bool) {
        guard let tier, ModelCatalog.isInstalled(tier.speech) else {
            flash("Finish downloading your model first")
            return
        }
        resetTask?.cancel()
        context = .current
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
        if mode == .command { Task { selection = await SelectionReader.selectedText() } }
        // Warm the speech model while the user talks.
        let speech = tier.speech
        Task.detached(priority: .userInitiated) { [transcriber] in try? await transcriber.load(speech) }
    }

    func cancel(silently: Bool) {
        work?.cancel()
        cancelToken.cancel()
        if recorder.isRecording { _ = recorder.stop() }
        if !silently { Sounds.play(.cancel, enabled: prefs.playSounds) }
        state = .idle
        streamingText = ""
    }

    private func finish() {
        guard case .listening(let mode, _) = state, let tier else { return }
        let (samples, duration) = recorder.stop()
        Sounds.play(.stop, enabled: prefs.playSounds)
        if AudioRecorder.isSilent(samples) {
            flash("Didn't catch that")
            return
        }
        state = .processing(mode: mode)
        let token = cancelToken
        let context = self.context
        let entries = dictionaryEntries()
        let snippets = snippetItems()
        let language = prefs.language
        let polish = prefs.aiPolish
        let tone = prefs.styles[context.category] ?? .formal

        work = Task {
            do {
                try await transcriber.load(tier.speech)
                let raw = try await transcriber.transcribe(samples, language: language,
                                                           prompt: DictionaryApplier.prompt(for: entries), cancel: token)
                var text = Cleanup.apply(raw)
                guard !text.isEmpty else { flash("Didn't catch that"); return }

                switch mode {
                case .command:
                    let selected = self.selection
                    try await llm.load(tier.language)
                    text = try await llm.complete(system: Prompts.command,
                                                  user: Prompts.commandUser(selection: selected, instruction: text),
                                                  maxTokens: 700, temperature: 0.3, cancel: token) { piece in
                        Task { @MainActor in self.streamingText += piece }
                    }
                case .dictate, .note:
                    text = DictionaryApplier.apply(text, entries: entries)
                    text = SnippetExpander.apply(text, snippets: snippets)
                    let containsSnippet = snippets.contains { text.contains($0.expansion) }
                    if polish, mode == .dictate, !containsSnippet, TextStats.wordCount(text) > 3,
                       ModelCatalog.isInstalled(tier.language) {
                        try await llm.load(tier.language)
                        let polished = try await llm.complete(system: Prompts.polish(tone: tone, category: context.category, appName: context.name),
                                                              user: text, maxTokens: max(64, TextStats.wordCount(text) * 3),
                                                              temperature: 0.1, cancel: token)
                        if Self.isSanePolish(original: text, polished: polished) {
                            text = DictionaryApplier.apply(polished, entries: entries)
                        }
                    }
                    if mode == .dictate { text = ToneFormatter.apply(text, tone: tone) }
                }
                try Task.checkCancellation()
                if token.isCancelled { return }

                if mode == .note {
                    saveNote(text)
                } else if let handler = captureHandler {
                    handler(text)
                } else {
                    await TextInserter.insert(text)
                }
                save(text: text, raw: raw, duration: duration, mode: mode, context: context)
                state = .done(words: TextStats.wordCount(text))
                streamingText = ""
                scheduleReset(after: 1.2)
            } catch is CancellationError {
                state = .idle
            } catch {
                flash(error.localizedDescription)
            }
        }
    }

    /// Small models sometimes answer the text instead of rewriting it; fall back to the original then.
    static func isSanePolish(original: String, polished: String) -> Bool {
        let a = TextStats.wordCount(original), b = TextStats.wordCount(polished)
        guard b > 0 else { return false }
        return Double(b) <= Double(a) * 1.6 + 4 && Double(b) >= Double(a) * 0.35
    }

    private func flash(_ message: String) {
        state = .message(message)
        scheduleReset(after: 2.2)
    }

    private func scheduleReset(after seconds: Double) {
        resetTask?.cancel()
        resetTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            if case .done = state { state = .idle }
            if case .message = state { state = .idle }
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

    private func save(text: String, raw: String, duration: Double, mode: Mode, context: ActiveAppContext) {
        guard prefs.saveHistory else { return }
        let kind: Dictation.Kind = mode == .command ? .command : (mode == .note ? .note : .dictation)
        let item = Dictation(text: text, rawText: raw, appName: captureHandler == nil ? context.name : "Sotto",
                             appBundleID: context.bundleID, duration: duration, kind: kind)
        container.mainContext.insert(item)
        try? container.mainContext.save()
    }

    private func saveNote(_ text: String) {
        container.mainContext.insert(Note(body: text))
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
