import Foundation

/// The dictation session: a pure state machine. The app feeds it events (key gestures, transcripts,
/// daemon results, card keys) and performs the effects it returns (start the mic, compile, insert...).
/// Nothing here does IO, so every path is tested on Linux.
///
///     idle → listening → transcribing → compiling → question ⟲ → ready → inserted
///                                   ↘ (no agent) → inserted        ↘ cancelled / failed
public struct DictationSession: Sendable, Equatable {
    public enum InputMode: Sendable, Equatable { case hold, handsFree }

    public struct Listening: Sendable, Equatable {
        public var mode: InputMode
        /// Live words from the recogniser.
        public var partial: String
        /// Set when the user is speaking an answer to a clarifying question.
        public var answering: Asking?
    }

    public struct Compiling: Sendable, Equatable {
        public var utterance: String
        public var requestId: String
        public var target: Target
        public var stage: CompileStage
        public var answers: [String: String]
    }

    public struct Asking: Sendable, Equatable {
        public var utterance: String
        public var requestId: String
        public var target: Target
        public var question: ClarifyingQuestion
        public var answers: [String: String]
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

        public var text: String { edited ?? result.prompt }
    }

    public struct Inserted: Sendable, Equatable {
        public var text: String
        public var submitted: Bool
    }

    public struct Failure: Sendable, Equatable {
        public var error: SottoError
        /// What the user said, so a failed compile never loses their words: Return inserts it as spoken.
        public var transcript: String?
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
        case finishSpeaking
        case discardSpeaking
        // Speech
        case partial(String)
        case transcribed(String)
        // Daemon
        case progress(requestId: String, stage: CompileStage)
        case compiled(requestId: String, CompileResult)
        case retargeted(requestId: String, CompileResult)
        case daemonFailed(requestId: String, SottoError)
        // Card
        case insert(submit: Bool)
        case edit
        case commitEdit(String)
        case retarget(AgentKind)
        case answer(String)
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
        case compile(requestId: String, utterance: String, target: Target, answers: [String: String])
        case cancelCompile(requestId: String)
        case retarget(requestId: String, target: Target)
        case insert(text: String, submit: Bool)
        case record(HistoryEntry)
        /// Send `.dismiss(session:)` back after this long, to return a finished overlay to idle.
        case scheduleDismiss(session: Int, after: Duration)
    }

    public private(set) var phase: Phase = .idle
    /// Increments for every new utterance, so stale timers and results are ignored.
    public private(set) var session = 0
    public private(set) var situation: Situation?
    private var requestCounter = 0
    private let idPrefix: String
    private let now: @Sendable () -> Date

    public init(idPrefix: String = UUID().uuidString.prefix(8).lowercased(), now: @escaping @Sendable () -> Date = Date.init) {
        self.idPrefix = idPrefix
        self.now = now
    }

    public static func == (a: DictationSession, b: DictationSession) -> Bool {
        a.phase == b.phase && a.session == b.session && a.situation == b.situation && a.requestCounter == b.requestCounter
    }

    public static let insertedLinger: Duration = .milliseconds(900)
    public static let cancelledLinger: Duration = .milliseconds(500)
    public static let failedLinger: Duration = .seconds(6)

    // MARK: Transitions

    public mutating func handle(_ event: Event) -> [Effect] {
        switch event {
        case .startHold(let s): return start(.hold, s)
        case .startHandsFree(let s): return start(.handsFree, s)

        case .finishSpeaking:
            guard case .listening(let l) = phase else { return [] }
            phase = .transcribing(answering: l.answering)
            return [.stopCapture(transcribe: true)]

        case .discardSpeaking:
            guard case .listening(let l) = phase else { return [] }
            phase = l.answering.map { .question($0) } ?? .idle
            return [.stopCapture(transcribe: false)]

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

        case .compiled(let id, let result):
            guard case .compiling(let c) = phase, c.requestId == id else { return [] }
            return show(result, utterance: c.utterance, requestId: id, target: c.target, answers: c.answers)

        case .retargeted(let id, let result):
            guard case .ready(var r) = phase, r.requestId == id, let agent = r.retargeting else { return [] }
            r.retargeting = nil
            switch result {
            case .prompt(let p):
                r.result = p
                r.target = Target(agent: agent)
                r.edited = nil
                phase = .ready(r)
                return []
            case .question:
                // Retarget re-renders an existing intent; a question here means the daemon lost it. Keep the card.
                phase = .ready(r)
                return []
            }

        case .daemonFailed(let id, let error):
            switch phase {
            case .compiling(let c) where c.requestId == id:
                return fail(error, transcript: c.utterance)
            case .ready(var r) where r.requestId == id && r.retargeting != nil:
                // A failed retarget leaves the current prompt in place.
                r.retargeting = nil
                phase = .ready(r)
                return []
            default:
                return []
            }

        case .insert(let submit):
            return insert(submit: submit)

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
            guard case .ready(var r) = phase, !r.editing, r.target.agent != agent else { return [] }
            r.retargeting = agent
            phase = .ready(r)
            return [.retarget(requestId: r.requestId, target: Target(agent: agent))]

        case .answer(let text):
            guard case .question(let a) = phase else { return [] }
            return answer(text, to: a)

        case .cancel:
            return cancel()

        case .failed(let error):
            switch phase {
            case .idle, .inserted, .cancelled, .failed: return []
            case .listening:
                return [.stopCapture(transcribe: false)] + fail(error, transcript: nil)
            default: return fail(error, transcript: nil)
            }

        case .insertFailed(let error):
            guard case .inserted(let i) = phase else { return [] }
            return fail(error, transcript: i.text)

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
        phase = .listening(Listening(mode: mode, partial: "", answering: nil))
        effects += [.startCapture, .gatherContext(s)]
        return effects
    }

    private mutating func transcribed(_ raw: String) -> [Effect] {
        guard case .transcribing(let answering) = phase else { return [] }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let a = answering {
            // A spoken answer: match it to an option ("the second one", "baked"), or send it as said.
            phase = .question(a)
            guard !text.isEmpty else { return [] }
            return answer(AnswerMatcher.match(text, options: a.question.options).map { a.question.options[$0] } ?? text, to: a)
        }
        guard !text.isEmpty else {
            return fail(SottoError("Didn't catch that", "Hold the key while you speak, and let go when you're done."), transcript: nil)
        }
        switch situation?.route ?? .dictate {
        case .dictate:
            let clean = DictationCleaner.clean(text)
            return insertText(clean, submit: false, record: HistoryEntry(date: now(), utterance: text, text: clean, kind: .dictation,
                                                                         app: situation?.app, cwd: situation?.cwd))
        case .compile(let target):
            requestCounter += 1
            let id = "\(idPrefix)-\(requestCounter)"
            phase = .compiling(Compiling(utterance: text, requestId: id, target: target, stage: .context, answers: [:]))
            return [.compile(requestId: id, utterance: text, target: target, answers: [:])]
        }
    }

    private mutating func answer(_ text: String, to a: Asking) -> [Effect] {
        requestCounter += 1
        let id = "\(idPrefix)-\(requestCounter)"
        var answers = a.answers
        answers[a.question.id] = text
        phase = .compiling(Compiling(utterance: a.utterance, requestId: id, target: a.target, stage: .intent, answers: answers))
        return [.compile(requestId: id, utterance: a.utterance, target: a.target, answers: answers)]
    }

    private mutating func show(_ result: CompileResult, utterance: String, requestId: String, target: Target,
                               answers: [String: String]) -> [Effect] {
        switch result {
        case .prompt(let p):
            phase = .ready(Ready(utterance: utterance, requestId: requestId, target: target, result: p, edited: nil,
                                 editing: false, retargeting: nil))
        case .question(let q):
            phase = .question(Asking(utterance: utterance, requestId: requestId, target: target, question: q, answers: answers))
        }
        return []
    }

    private mutating func insert(submit: Bool) -> [Effect] {
        switch phase {
        case .ready(let r):
            let entry = HistoryEntry(date: now(), utterance: r.utterance, text: r.text, kind: .prompt, app: situation?.app,
                                     cwd: situation?.cwd, target: r.target, terms: r.result.terms, profile: r.result.profile,
                                     edited: r.edited != nil, submitted: submit)
            return insertText(r.text, submit: submit, record: entry)
        case .failed(let f):
            guard let transcript = f.transcript else { return [] }
            let clean = DictationCleaner.clean(transcript)
            return insertText(clean, submit: submit, record: HistoryEntry(date: now(), utterance: transcript, text: clean,
                                                                          kind: .dictation, app: situation?.app, cwd: situation?.cwd))
        default:
            return []
        }
    }

    private mutating func insertText(_ text: String, submit: Bool, record entry: HistoryEntry) -> [Effect] {
        phase = .inserted(Inserted(text: text, submitted: submit))
        return [.insert(text: text, submit: submit), .record(entry), .scheduleDismiss(session: session, after: Self.insertedLinger)]
    }

    private mutating func cancel() -> [Effect] {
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
            // Esc in the editor leaves editing, not the card.
            r.editing = false
            phase = .ready(r)
            return []
        case .question, .ready:
            effects = []
        }
        phase = .cancelled
        return effects + [.scheduleDismiss(session: session, after: Self.cancelledLinger)]
    }

    private mutating func fail(_ error: SottoError, transcript: String?) -> [Effect] {
        phase = .failed(Failure(error: error, transcript: transcript))
        return [.scheduleDismiss(session: session, after: Self.failedLinger)]
    }
}
