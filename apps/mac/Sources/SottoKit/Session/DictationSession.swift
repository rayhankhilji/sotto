import Foundation

/// The dictation session: a pure state machine. The app feeds it events (key gestures, transcripts,
/// daemon results, card keys) and performs the effects it returns (start the mic, compile, insert...).
/// Nothing here does IO, so every path is tested on Linux.
///
///     idle → listening → transcribing → compiling → question ⟲ → ready → inserted
///                                   ↘ (no agent: cleaned locally) → inserted   ↘ cancelled / failed
///
/// While compiling, `compile.partial` previews put the prompt so far on the card; the result replaces it.
/// Plain dictation never touches the daemon: no context, no warm-up, no compile.
public struct DictationSession: Sendable, Equatable {
    public enum InputMode: Sendable, Equatable { case hold, handsFree }

    public struct Listening: Sendable, Equatable {
        public var mode: InputMode
        /// Live words from the recogniser.
        public var partial: String
        /// Set when the user is speaking an answer to a clarifying question.
        public var answering: Asking?

        public init(mode: InputMode, partial: String, answering: Asking?) {
            self.mode = mode
            self.partial = partial
            self.answering = answering
        }
    }

    public struct Compiling: Sendable, Equatable {
        public var utterance: String
        public var requestId: String
        public var target: Target
        public var mode: CompileMode
        public var stage: CompileStage?
        public var answers: [String: String]
        /// The prompt so far (`compile.partial`), once the first preview arrives: the card opens on it, with Confirm
        /// waiting for the result.
        public var preview: String?

        public init(utterance: String, requestId: String, target: Target, mode: CompileMode, stage: CompileStage?,
                    answers: [String: String], preview: String? = nil) {
            self.utterance = utterance
            self.requestId = requestId
            self.target = target
            self.mode = mode
            self.stage = stage
            self.answers = answers
            self.preview = preview
        }
    }

    public struct Asking: Sendable, Equatable {
        public var utterance: String
        public var requestId: String
        public var target: Target
        public var question: ClarifyingQuestion
        public var answers: [String: String]

        public init(utterance: String, requestId: String, target: Target, question: ClarifyingQuestion, answers: [String: String]) {
            self.utterance = utterance
            self.requestId = requestId
            self.target = target
            self.question = question
            self.answers = answers
        }
    }

    public struct Ready: Sendable, Equatable {
        public var utterance: String
        public var requestId: String
        public var target: Target
        public var result: CompiledPrompt
        /// The user's edit of the prompt, if they edited it.
        public var edited: String?
        public var editing: Bool
        /// Set while a retarget is in flight.
        public var retargeting: AgentKind?
        /// The card's good or bad button, recorded with the history entry.
        public var rating: HistoryEntry.Rating?

        public init(utterance: String, requestId: String, target: Target, result: CompiledPrompt, edited: String?, editing: Bool,
                    retargeting: AgentKind?, rating: HistoryEntry.Rating? = nil) {
            self.utterance = utterance
            self.requestId = requestId
            self.target = target
            self.result = result
            self.edited = edited
            self.editing = editing
            self.retargeting = retargeting
            self.rating = rating
        }

        public var text: String { edited ?? result.prompt }
    }

    public struct Inserted: Sendable, Equatable {
        public var text: String
        public var submitted: Bool
        /// The words were cleaned up locally, not compiled ("Insert what I said", or no model for dictation).
        public var plainCleanup: Bool
        /// Terms Sotto added, for the pill's "inserted · 2 terms".
        public var terms: Int

        public init(text: String, submitted: Bool, plainCleanup: Bool, terms: Int = 0) {
            self.text = text
            self.submitted = submitted
            self.plainCleanup = plainCleanup
            self.terms = terms
        }
    }

    public struct Failure: Sendable, Equatable {
        public var error: SottoError
        /// What the user said, so a failure never loses their words ("Insert what I said", "Try again").
        public var words: String?
        /// Text that couldn't be inserted ("Copy prompt", "Insert").
        public var text: String?

        public init(error: SottoError, words: String?, text: String?) {
            self.error = error
            self.words = words
            self.text = text
        }
    }

    public enum Phase: Sendable, Equatable {
        case idle
        case listening(Listening)
        /// Waiting for the final transcript. Carries the question when the words answer one.
        case transcribing(answering: Asking?)
        case compiling(Compiling)
        case question(Asking)
        case ready(Ready)
        case inserted(Inserted)
        case cancelled
        case failed(Failure)
    }

    public enum Event: Sendable, Equatable {
        // Talk key
        case startHold(Situation)
        case startHandsFree(Situation)
        /// A better reading of where the words go, learned while listening (a browser's tab address arriving
        /// after key-down, or the model a chat's picker names). Applies only to the session `session` while it
        /// still listens.
        case refine(Situation, session: Int)
        case finishSpeaking
        case discardSpeaking
        // Speech
        case partial(String)
        case transcribed(String)
        // Daemon
        case progress(requestId: String, stage: CompileStage)
        /// The prompt rendered so far; ignored unless it is for the compile in flight and that compile ends on a card.
        case preview(requestId: String, prompt: String)
        case compiled(requestId: String, CompileResult)
        case retargeted(requestId: String, CompileResult)
        case daemonFailed(requestId: String, SottoError)
        // Card
        case insert(submit: Bool)
        /// ⌥↵ on the sheet: the locally cleaned transcript, not the prompt. No model call.
        case insertSpoken(submit: Bool)
        /// The card's pager is on an earlier compile: insert that text instead. Already in history.
        case insertRecent(text: String, terms: Int, submit: Bool)
        /// Compile the same words again for the agent on screen.
        case recompile
        /// The card's good or bad button; the same one again clears it.
        case rate(HistoryEntry.Rating)
        /// Ask follow up (fn ⌘ held on the card): speak a change; the prompt is compiled again with it applied and
        /// the card's prompt moves to the pager.
        case startFollowUp(InputMode)
        case edit
        case commitEdit(String)
        case retarget(AgentKind)
        case answer(String)
        /// A button or Return on the error card.
        case recover(RecoveryAction)
        case cancel
        // Shell
        case failed(SottoError)
        case insertFailed(SottoError)
        case dismiss(session: Int)
    }

    public enum Effect: Sendable, Equatable {
        case startCapture
        /// Stop the mic. `transcribe` false throws the audio away.
        case stopCapture(transcribe: Bool)
        /// Start gathering context for the situation while the user speaks.
        case gatherContext(Situation)
        case compile(requestId: String, utterance: String, target: Target, mode: CompileMode, answers: [String: String])
        case cancelCompile(requestId: String)
        case retarget(requestId: String, target: Target)
        case insert(text: String, submit: Bool)
        case record(HistoryEntry)
        /// Something only the app can do: open a settings pane, copy text, restart the engine.
        case perform(RecoveryAction, text: String?)
        /// Send `.dismiss(session:)` back after this long, to return a finished overlay to idle.
        case scheduleDismiss(session: Int, after: Duration)
    }

    public private(set) var phase: Phase = .idle
    /// Increments for every new utterance, so stale timers and results are ignored.
    public private(set) var session = 0
    public private(set) var situation: Situation?
    /// "Review before inserting" (on by default). Off, a compiled prompt is pasted straight away and the
    /// pill says what was added.
    public var reviewBeforeInserting = true
    private var requestCounter = 0
    /// The card a follow-up is being spoken for: the next transcript refines it, and cancelling goes back to it.
    private var followingUp: Ready?
    private let idPrefix: String
    private let now: @Sendable () -> Date

    public init(idPrefix: String = String(UUID().uuidString.prefix(8)).lowercased(), now: @escaping @Sendable () -> Date = Date.init) {
        self.idPrefix = idPrefix
        self.now = now
    }

    public static func == (a: DictationSession, b: DictationSession) -> Bool {
        a.phase == b.phase && a.session == b.session && a.situation == b.situation && a.requestCounter == b.requestCounter
            && a.reviewBeforeInserting == b.reviewBeforeInserting
    }

    /// After an insert (SPEC §3.6): fold to the pill, the check for 600 ms, shrink, and the panel blurs out
    /// at 1.05 s. The same with review off, straight from the compiling pill.
    public static let insertedLinger: Duration = .milliseconds(1050)
    public static let autoInsertedLinger: Duration = insertedLinger
    public static let cancelledLinger: Duration = .milliseconds(200)
    /// Errors stay until a key, a click or 8 s (SPEC §3.8).
    public static let failedLinger: Duration = .seconds(8)

    // MARK: Transitions

    public mutating func handle(_ event: Event) -> [Effect] {
        switch event {
        case .startHold(let s): return start(.hold, s)
        case .startHandsFree(let s): return start(.handsFree, s)
        case .refine(let s, let id):
            guard id == session, case .listening(let l) = phase, l.answering == nil, s != situation else { return [] }
            let sameContext = s.sameExceptModel(situation)
            situation = s
            // A model read from the chat's picker changes the target, not the place: the context stands.
            if case .compile = s.route, !sameContext { return [.gatherContext(s)] }
            return []

        case .finishSpeaking:
            guard case .listening(let l) = phase else { return [] }
            phase = .transcribing(answering: l.answering)
            return [.stopCapture(transcribe: true)]

        case .discardSpeaking:
            guard case .listening(let l) = phase else { return [] }
            if let r = followingUp {
                followingUp = nil
                phase = .ready(r)
                return [.stopCapture(transcribe: false)]
            }
            phase = l.answering.map { .question($0) } ?? .idle
            return [.stopCapture(transcribe: false)]

        case .startFollowUp(let mode):
            guard case .ready(let r) = phase, !r.editing, r.retargeting == nil else { return [] }
            // The card's prompt goes to History only once the follow-up is compiled (`transcribed`): Esc or silence
            // returns to the card, which is recorded when it's inserted or dismissed, so it's never there twice.
            followingUp = r
            phase = .listening(Listening(mode: mode, partial: "", answering: nil))
            return [.startCapture]

        case .rate(let rating):
            guard case .ready(var r) = phase else { return [] }
            r.rating = r.rating == rating ? nil : rating
            phase = .ready(r)
            return []

        case .partial(let text):
            guard case .listening(var l) = phase else { return [] }
            l.partial = text
            phase = .listening(l)
            return []

        case .transcribed(let text):
            return transcribed(text)

        case .progress(let id, let stage):
            guard case .compiling(var c) = phase, c.requestId == id else { return [] }
            c.stage = stage
            phase = .compiling(c)
            return []

        case .preview(let id, let prompt):
            // Plain dictation and review-off inserts never show a card, so they have nothing to preview into.
            guard case .compiling(var c) = phase, c.requestId == id, c.mode != .verbatim, reviewBeforeInserting else { return [] }
            let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text != c.preview else { return [] }
            c.preview = text
            phase = .compiling(c)
            return []

        case .compiled(let id, let result):
            guard case .compiling(let c) = phase, c.requestId == id else { return [] }
            return show(result, from: c)

        case .retargeted(let id, let result):
            guard case .ready(var r) = phase, r.requestId == id, let agent = r.retargeting else { return [] }
            r.retargeting = nil
            if case .prompt(let p) = result {
                r.result = p
                r.target = Target(agent: agent)
                r.edited = nil
            }
            // A question here would mean the daemon lost the intent; the current card stays.
            phase = .ready(r)
            return []

        case .daemonFailed(let id, let error):
            switch phase {
            case .compiling(let c) where c.requestId == id:
                return fail(error, words: c.utterance, text: nil)
            case .ready(var r) where r.requestId == id && r.retargeting != nil:
                // A failed retarget leaves the current prompt in place.
                r.retargeting = nil
                phase = .ready(r)
                return []
            default:
                return []
            }

        case .insert(let submit):
            guard case .ready(let r) = phase else { return [] }
            let entry = record(r, submitted: submit, inserted: true)
            return insertText(r.text, submit: submit, plainCleanup: false, terms: r.result.terms.count, record: entry)

        case .insertSpoken(let submit):
            guard case .ready(let r) = phase, !r.editing else { return [] }
            let text = DictationCleaner.clean(r.utterance)
            let entry = HistoryEntry(date: now(), utterance: r.utterance, text: text, kind: .dictation, app: situation?.app,
                                     cwd: situation?.cwd, submitted: submit)
            return insertText(text, submit: submit, plainCleanup: true, record: entry)

        case .insertRecent(let text, let terms, let submit):
            guard case .ready(let r) = phase, !r.editing else { return [] }
            phase = .inserted(Inserted(text: text, submitted: submit, plainCleanup: false, terms: terms))
            return [.insert(text: text, submit: submit), .scheduleDismiss(session: session, after: Self.insertedLinger)]

        case .recompile:
            guard case .ready(let r) = phase, !r.editing else { return [] }
            let target = r.retargeting.map { Target(agent: $0, model: r.target.model) } ?? r.target
            return compile(r.utterance, target: target, mode: .compile, answers: [:])

        case .edit:
            guard case .ready(var r) = phase, r.retargeting == nil else { return [] }
            r.editing = true
            phase = .ready(r)
            return []

        case .commitEdit(let text):
            guard case .ready(var r) = phase else { return [] }
            r.editing = false
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            r.edited = trimmed.isEmpty || trimmed == r.result.prompt ? nil : trimmed
            phase = .ready(r)
            return []

        case .retarget(let agent):
            guard case .ready(var r) = phase, !r.editing, (r.retargeting ?? r.target.agent) != agent else { return [] }
            r.retargeting = agent
            phase = .ready(r)
            return [.retarget(requestId: r.requestId, target: Target(agent: agent))]

        case .answer(let text):
            guard case .question(let a) = phase else { return [] }
            return answer(text, to: a)

        case .recover(let action):
            return recover(action)

        case .cancel:
            return cancel()

        case .failed(let error):
            switch phase {
            case .idle, .inserted, .cancelled, .failed: return []
            case .listening, .transcribing: return [.stopCapture(transcribe: false)] + fail(error, words: nil, text: nil)
            default: return fail(error, words: nil, text: nil)
            }

        case .insertFailed(let error):
            guard case .inserted(let i) = phase else { return [] }
            return fail(error, words: nil, text: i.text)

        case .dismiss(let s):
            guard s == session else { return [] }
            switch phase {
            case .inserted, .cancelled, .failed: phase = .idle
            default: break
            }
            return []
        }
    }

    private mutating func start(_ mode: InputMode, _ s: Situation) -> [Effect] {
        var effects: [Effect] = []
        switch phase {
        case .question(let a):
            // Speaking while a question is up answers it.
            phase = .listening(Listening(mode: mode, partial: "", answering: a))
            return [.startCapture]
        case .listening, .transcribing:
            return []
        case .compiling(let c):
            // Talking again abandons the compile in flight: the newest words win.
            effects.append(.cancelCompile(requestId: c.requestId))
        case .idle, .ready, .inserted, .cancelled, .failed:
            break
        }
        session += 1
        situation = s
        followingUp = nil
        phase = .listening(Listening(mode: mode, partial: "", answering: nil))
        effects.append(.startCapture)
        // Context and warm-up are for compiling; dictation needs neither.
        if case .compile = s.route { effects.append(.gatherContext(s)) }
        return effects
    }

    private mutating func transcribed(_ raw: String) -> [Effect] {
        guard case .transcribing(let answering) = phase else { return [] }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = followingUp {
            followingUp = nil
            guard !text.isEmpty else {
                phase = .ready(r)
                return []
            }
            // The card's prompt goes to History now, so the pager keeps it as the page before the refined one.
            return [.record(record(r, submitted: false, inserted: false))]
                + compile(FollowUp.utterance(original: r.utterance, followUp: text), target: r.target, mode: .compile, answers: [:])
        }
        if let a = answering {
            // A spoken answer: match it to an option ("the second one", "baked"), or send it as said.
            phase = .question(a)
            guard !text.isEmpty else { return [] }
            return answer(AnswerMatcher.match(text, options: a.question.options).map { a.question.options[$0] } ?? text, to: a)
        }
        guard !text.isEmpty else {
            let entry = HistoryEntry(date: now(), utterance: "", text: "", kind: .silent, app: situation?.app, cwd: situation?.cwd)
            return fail(.nothingHeard, words: nil, text: nil) + [.record(entry)]
        }
        switch situation?.route ?? .dictate {
        case .dictate: return insertDictation(utterance: text, text: DictationCleaner.clean(text), plainCleanup: true)
        case .compile(let target): return compile(text, target: target, mode: .compile, answers: [:])
        }
    }

    private mutating func compile(_ utterance: String, target: Target, mode: CompileMode, answers: [String: String],
                                  stage: CompileStage? = nil) -> [Effect] {
        requestCounter += 1
        let id = "\(idPrefix)-\(requestCounter)"
        phase = .compiling(Compiling(utterance: utterance, requestId: id, target: target, mode: mode, stage: stage, answers: answers))
        return [.compile(requestId: id, utterance: utterance, target: target, mode: mode, answers: answers)]
    }

    private mutating func answer(_ text: String, to a: Asking) -> [Effect] {
        var answers = a.answers
        answers[a.question.id] = text
        return compile(a.utterance, target: a.target, mode: .compile, answers: answers, stage: .intent)
    }

    private mutating func show(_ result: CompileResult, from c: Compiling) -> [Effect] {
        switch result {
        case .prompt(let p) where !reviewBeforeInserting:
            let ready = Ready(utterance: c.utterance, requestId: c.requestId, target: c.target, result: p, edited: nil,
                              editing: false, retargeting: nil)
            return insertText(p.prompt, submit: false, plainCleanup: false, terms: p.terms.count,
                              record: record(ready, submitted: false, inserted: true), linger: Self.autoInsertedLinger)
        case .prompt(let p):
            phase = .ready(Ready(utterance: c.utterance, requestId: c.requestId, target: c.target, result: p, edited: nil,
                                 editing: false, retargeting: nil))
        case .question(let q):
            phase = .question(Asking(utterance: c.utterance, requestId: c.requestId, target: c.target, question: q, answers: c.answers))
        }
        return []
    }

    private func record(_ r: Ready, submitted: Bool, inserted: Bool) -> HistoryEntry {
        HistoryEntry(date: now(), utterance: r.utterance, text: r.text, kind: .prompt, app: situation?.app, cwd: situation?.cwd,
                     target: r.target, outcome: r.result.intent.outcome, terms: r.result.terms, profile: r.result.profile,
                     requestId: r.requestId, specifics: r.result.intent.specifics.count, fidelityOK: r.result.fidelity.isClean,
                     edited: r.edited != nil, submitted: submitted, inserted: inserted, rating: r.rating)
    }

    private mutating func insertDictation(utterance: String, text: String, plainCleanup: Bool) -> [Effect] {
        let entry = HistoryEntry(date: now(), utterance: utterance, text: text, kind: .dictation, app: situation?.app, cwd: situation?.cwd)
        return insertText(text, submit: false, plainCleanup: plainCleanup, record: entry)
    }

    private mutating func insertText(_ text: String, submit: Bool, plainCleanup: Bool, terms: Int = 0, record entry: HistoryEntry,
                                     linger: Duration = insertedLinger) -> [Effect] {
        phase = .inserted(Inserted(text: text, submitted: submit, plainCleanup: plainCleanup, terms: terms))
        return [.insert(text: text, submit: submit), .record(entry), .scheduleDismiss(session: session, after: linger)]
    }

    private mutating func recover(_ action: RecoveryAction) -> [Effect] {
        guard case .failed(let f) = phase else { return [] }
        switch action {
        case .tryAgain:
            if let words = f.words, case .compile(let target) = situation?.route {
                return compile(words, target: target, mode: .compile, answers: [:])
            }
            phase = .idle
            return []
        case .insertAsSpoken:
            guard let words = f.words else { return [] }
            return insertDictation(utterance: words, text: DictationCleaner.clean(words), plainCleanup: true)
        case .insertAgain:
            guard let text = f.text else { return [] }
            phase = .inserted(Inserted(text: text, submitted: false, plainCleanup: false))
            return [.insert(text: text, submit: false), .scheduleDismiss(session: session, after: Self.insertedLinger)]
        default:
            phase = .idle
            return [.perform(action, text: f.text ?? f.words)]
        }
    }

    private mutating func cancel() -> [Effect] {
        // Esc while speaking a follow-up goes back to the card it was for.
        if let r = followingUp {
            switch phase {
            case .listening, .transcribing:
                followingUp = nil
                phase = .ready(r)
                return [.stopCapture(transcribe: false)]
            default:
                followingUp = nil
            }
        }
        var effects: [Effect]
        switch phase {
        case .idle, .cancelled, .inserted:
            return []
        case .failed:
            phase = .idle
            return []
        case .listening(let l):
            if let a = l.answering {
                phase = .question(a)
                return [.stopCapture(transcribe: false)]
            }
            effects = [.stopCapture(transcribe: false)]
        case .transcribing(let answering):
            if let a = answering {
                phase = .question(a)
                return [.stopCapture(transcribe: false)]
            }
            effects = [.stopCapture(transcribe: false)]
        case .compiling(let c):
            effects = [.cancelCompile(requestId: c.requestId)]
        case .ready(var r) where r.editing:
            // The overlay commits edits on Esc; a bare cancel while editing just leaves the editor.
            r.editing = false
            phase = .ready(r)
            return []
        case .ready(let r):
            // Dismissing a card keeps the prompt in History.
            effects = [.record(record(r, submitted: false, inserted: false))]
        case .question:
            effects = []
        }
        phase = .cancelled
        return effects + [.scheduleDismiss(session: session, after: Self.cancelledLinger)]
    }

    private mutating func fail(_ error: SottoError, words: String?, text: String?) -> [Effect] {
        phase = .failed(Failure(error: error, words: words, text: text))
        // A card holding the user's words or prompt stays until they act on it; nothing is lost to a timer.
        guard words == nil, text == nil else { return [] }
        return [.scheduleDismiss(session: session, after: Self.failedLinger)]
    }
}

/// How a follow-up reaches the compiler: the original words, then the change asked for. The engine compiles
/// spoken words, so the refinement goes in as words too (a dedicated field is an Ask in docs/status/mac.md).
public enum FollowUp {
    public static func utterance(original: String, followUp: String) -> String {
        let a = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = followUp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty else { return b }
        guard !b.isEmpty else { return a }
        return "\(a)\n\nFollow-up: \(b)"
    }
}

extension FidelityReport {
    /// Everything the user said survived and nothing was added without a label.
    public var isClean: Bool { specificsPreserved && untracedClaims.isEmpty && ungroundedTerms.isEmpty }
}
