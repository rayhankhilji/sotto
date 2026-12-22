import Foundation

/// The prompt coach: a pure state machine, like `DictationSession`. While the user types into an agent's input,
/// the app tells it about keystrokes and pauses (with the field's text read through Accessibility); it decides
/// when to ask the engine for a better prompt (`prompt.suggest`), what the corner shows, and when Tab and Esc
/// are its to take. Nothing here does IO.
///
///     idle → waiting → thinking (the tiny pill) → streaming (the panel, writing) → ready → swapping → swapped
///       ↖────────── typing, esc, focus elsewhere, worth = false, an error ──────────────────────────┘
///
/// The words never leave this struct except in a `request`: it remembers texts by `TextHash` only.
public struct PromptCoach: Sendable, Equatable {
    /// When a pause is worth a suggestion.
    public struct Rules: Sendable, Equatable {
        /// Seconds since the last keystroke.
        public var pause = 1.2
        /// Fewer words than this is a fragment, not a prompt.
        public var minWords = 8
        /// Past this it's a pasted document, not a prompt someone is writing.
        public var maxCharacters = 8000
        /// The pill shows only for a request still out after this long, so a quick answer goes straight to the panel.
        public var thinkingDelay = 0.3
        /// How long the swapped check stays before the panel folds away.
        public var swappedHold = 0.9
        /// How long "On your clipboard" stays when a swap couldn't be confirmed.
        public var copiedHold = 2.4
        /// Suggestions kept by text, so typing back to an earlier text costs no second request.
        public var cacheSize = 32

        public init() {}
    }

    public struct Request: Sendable, Equatable {
        public var id: String
        /// The typed text, sent with the request and shown under Compare.
        public var text: String
        public var hash: TextHash
        public var target: Target

        public init(id: String, text: String, target: Target) {
            self.id = id
            self.text = text
            hash = TextHash(text)
            self.target = target
        }
    }

    public enum Phase: Sendable, Equatable {
        case idle
        /// Asked; nothing on screen yet.
        case waiting(Request)
        /// Still asking after `thinkingDelay`: the tiny pill in the corner.
        case thinking(Request)
        /// The prompt so far (`compile.partial`): the panel, Swap waiting for the result.
        case streaming(Request, preview: String)
        case ready(Request, PromptSuggestion)
        case swapping(Request, PromptSuggestion)
        /// The new prompt is in the field: a check, then the panel folds away.
        case swapped(Request, PromptSuggestion)
        /// The swap couldn't be confirmed, so the prompt went to the clipboard instead.
        case copied(Request, PromptSuggestion)

        public var request: Request? {
            switch self {
            case .idle: nil
            case .waiting(let r), .thinking(let r), .streaming(let r, _), .ready(let r, _), .swapping(let r, _), .swapped(let r, _),
                 .copied(let r, _): r
            }
        }

        public var suggestion: PromptSuggestion? {
            switch self {
            case .ready(_, let s), .swapping(_, let s), .swapped(_, let s), .copied(_, let s): s
            default: nil
            }
        }

        /// A request is out.
        public var asking: Bool {
            switch self {
            case .waiting, .thinking, .streaming: true
            default: false
            }
        }

        /// Something is in the corner.
        public var visible: Bool {
            switch self {
            case .idle, .waiting: false
            default: true
            }
        }
    }

    /// How the last thing on screen went, so the view can leave the right way.
    public enum Exit: Sendable, Equatable {
        /// Nothing to say (worth false, an error): a pill, if one was up, collapses to a point.
        case quiet
        /// The user typed on: the panel folds back into the pill, then the pill goes.
        case typing
        /// Esc, focus elsewhere, or Sotto's own overlay taking over: the panel shrinks into its corner and fades.
        case dismissed
        /// After the swap's check.
        case done
    }

    public enum FailureKind: String, Sendable, Equatable {
        /// The engine isn't running or the model didn't answer.
        case offline
        /// The engine doesn't serve `prompt.suggest`.
        case unsupported
        case timeout
        case other

        /// What a failed `prompt.suggest` call means for the coach. An engine that doesn't know the method is
        /// `unsupported`: the app stops asking until the engine restarts.
        public init(_ error: DaemonError) {
            switch error {
            case .rpc(let e) where e.code == JSONRPC.ErrorObject.methodNotFound: self = .unsupported
            case .timeout: self = .timeout
            case .notFound, .launchFailed, .exited, .gaveUp, .incompatible, .stopped: self = .offline
            case .rpc, .badResponse: self = .other
            }
        }
    }

    public enum Event: Sendable, Equatable {
        /// The setting, onboarding, Accessibility and the talk key's Pause together: off cancels and hides at once.
        case setEnabled(Bool)
        /// A key the user typed (never one Sotto posted).
        case keystroke(at: Double)
        /// The typing paused and the focused field is a watched agent input holding `text`.
        case paused(text: String, target: Target, at: Double)
        case thinkingDue(requestId: String)
        case partial(requestId: String, prompt: String)
        case result(requestId: String, PromptSuggestion)
        case failed(requestId: String, FailureKind)
        /// Tab, after `takes(.tab)` said it's the coach's.
        case tab
        /// Esc, after `takes(.escape)` said it's the coach's.
        case escape
        case swapFinished(requestId: String, landed: Bool)
        case settled
        /// Focus left the field, or the voice overlay is taking the screen.
        case retract
        /// Sotto put this text in a field itself (a voice prompt): not something to coach.
        case inserted(text: String)
    }

    public enum Effect: Sendable, Equatable {
        /// Send `prompt.suggest`.
        case request(Request)
        /// Send `compile.cancel` for a request still out.
        case cancel(requestId: String)
        case thinkingTimer(requestId: String, after: Double)
        /// Put `text` in the watched field.
        case swap(requestId: String, text: String)
        case copy(String)
        case settleTimer(after: Double)
        /// One line for the log. Never the user's text or a prompt.
        case log(String)
    }

    public enum Key: Sendable, Equatable { case tab, escape }

    /// Why a pause did or didn't ask. For tests and the log.
    public enum Gate: Sendable, Equatable {
        case ask
        /// Cached: the earlier answer, again.
        case cached
        case off
        case busy
        case tooSoon
        case tooShort
        case tooLong
        /// The text the last suggestion was for.
        case unchanged
        /// Dismissed with Esc.
        case dismissed
        /// Sotto wrote it (a swap, a voice prompt).
        case ours
    }

    public let rules: Rules
    public private(set) var phase: Phase = .idle
    public private(set) var exit: Exit = .quiet
    public private(set) var enabled: Bool
    private let idPrefix: String
    private var counter = 0
    private var lastKeystroke = -Double.infinity
    private var lastSuggested: TextHash?
    private var dismissed: [TextHash] = []
    private var ours: [TextHash] = []
    private var cache: [(hash: TextHash, suggestion: PromptSuggestion)] = []

    public init(rules: Rules = Rules(), enabled: Bool = false, idPrefix: String = "coach") {
        self.rules = rules
        self.enabled = enabled
        self.idPrefix = idPrefix
    }

    /// Whether the coach runs at all: the setting is on, onboarding is finished (its last step is where the coach
    /// is explained), Sotto may read the screen, the talk key isn't paused, and the engine serves `prompt.suggest`.
    public static func shouldRun(_ settings: AppSettings, accessibility: Bool, paused: Bool, engineServes: Bool) -> Bool {
        settings.suggestAsYouType && settings.onboardingComplete && accessibility && !paused && engineServes
    }

    // MARK: Keys

    /// Whether Tab or Esc is the coach's, decided in the event tap before the key reaches the app. Tab only while
    /// the suggestion is ready to swap and focus is still in the field it's for; Esc only while something shows.
    /// `focusInField` is asked only when it matters.
    public func takes(_ key: Key, focusInField: @autoclosure () -> Bool) -> Bool {
        guard enabled else { return false }
        switch key {
        case .tab:
            guard case .ready = phase else { return false }
            return focusInField()
        case .escape:
            switch phase {
            case .thinking, .streaming, .ready: return true
            default: return false
            }
        }
    }

    // MARK: Gating

    /// Whether a pause at `at` with `text` in the field should ask.
    public func gate(_ text: String, at: Double) -> Gate {
        guard enabled else { return .off }
        guard phase == .idle else { return .busy }
        guard at - lastKeystroke >= rules.pause - 0.001 else { return .tooSoon }
        guard text.count <= rules.maxCharacters else { return .tooLong }
        guard TextHash.words(text) >= rules.minWords else { return .tooShort }
        let hash = TextHash(text)
        if ours.contains(hash) { return .ours }
        if dismissed.contains(hash) { return .dismissed }
        if hash == lastSuggested { return .unchanged }
        if cache.contains(where: { $0.hash == hash }) { return .cached }
        return .ask
    }

    // MARK: Events

    public mutating func handle(_ event: Event) -> [Effect] {
        switch event {
        case .setEnabled(let on):
            guard on != enabled else { return [] }
            enabled = on
            return on ? [] : stop(.dismissed)

        case .keystroke(let at):
            lastKeystroke = at
            switch phase {
            case .idle, .swapping: return []
            case .waiting, .thinking, .streaming: return stop(.typing)
            case .ready: return stop(.typing)
            case .swapped, .copied: return stop(.done)
            }

        case .paused(let text, let target, let at):
            switch gate(text, at: at) {
            case .ask:
                counter += 1
                let request = Request(id: "\(idPrefix)-\(counter)", text: text, target: target)
                lastSuggested = request.hash
                phase = .waiting(request)
                return [.request(request), .thinkingTimer(requestId: request.id, after: rules.thinkingDelay)]
            case .cached:
                let hash = TextHash(text)
                lastSuggested = hash
                guard let s = cache.last(where: { $0.hash == hash })?.suggestion, s.offers else { return [] }
                counter += 1
                phase = .ready(Request(id: "\(idPrefix)-\(counter)", text: text, target: target), s)
                return []
            default:
                return []
            }

        case .thinkingDue(let id):
            guard case .waiting(let r) = phase, r.id == id else { return [] }
            phase = .thinking(r)
            return []

        case .partial(let id, let prompt):
            guard let r = phase.request, r.id == id, phase.asking, !prompt.isEmpty else { return [] }
            phase = .streaming(r, preview: prompt)
            return []

        case .result(let id, let s):
            // A stale answer (the user typed on, a newer request is out) is dropped, not cached: its text is gone.
            guard let r = phase.request, r.id == id, phase.asking else { return [] }
            remember(r.hash, s)
            guard s.offers else {
                exit = .quiet
                phase = .idle
                return []
            }
            phase = .ready(r, s)
            return []

        case .failed(let id, let kind):
            guard let r = phase.request, r.id == id, phase.asking else { return [] }
            exit = .quiet
            phase = .idle
            return [.log("prompt.suggest failed: \(kind.rawValue)")]

        case .tab:
            guard enabled, case .ready(let r, let s) = phase else { return [] }
            phase = .swapping(r, s)
            return [.swap(requestId: r.id, text: s.prompt)]

        case .escape:
            guard let r = phase.request, phase.visible else { return [] }
            append(r.hash, to: &dismissed)
            return stop(.dismissed)

        case .swapFinished(let id, let landed):
            guard case .swapping(let r, let s) = phase, r.id == id else { return [] }
            // What's in the field now is Sotto's: the next pause doesn't coach it.
            append(TextHash(s.prompt), to: &ours)
            if landed {
                phase = .swapped(r, s)
                return [.settleTimer(after: rules.swappedHold)]
            }
            phase = .copied(r, s)
            return [.copy(s.prompt), .settleTimer(after: rules.copiedHold), .log("swap not confirmed; copied instead")]

        case .settled:
            switch phase {
            case .swapped, .copied: return stop(.done)
            default: return []
            }

        case .retract:
            if case .swapping = phase { return [] }
            return stop(.dismissed)

        case .inserted(let text):
            append(TextHash(text), to: &ours)
            return []
        }
    }

    /// Back to idle, cancelling a request still out.
    private mutating func stop(_ how: Exit) -> [Effect] {
        let was = phase
        guard was != .idle else { return [] }
        exit = how
        phase = .idle
        if was.asking, let r = was.request { return [.cancel(requestId: r.id)] }
        return []
    }

    private mutating func remember(_ hash: TextHash, _ s: PromptSuggestion) {
        cache.removeAll { $0.hash == hash }
        cache.append((hash, s))
        if cache.count > rules.cacheSize { cache.removeFirst(cache.count - rules.cacheSize) }
    }

    private func append(_ hash: TextHash, to list: inout [TextHash]) {
        list.removeAll { $0 == hash }
        list.append(hash)
        if list.count > rules.cacheSize { list.removeFirst(list.count - rules.cacheSize) }
    }

    public static func == (a: PromptCoach, b: PromptCoach) -> Bool {
        a.phase == b.phase && a.exit == b.exit && a.enabled == b.enabled && a.counter == b.counter && a.lastSuggested == b.lastSuggested
            && a.dismissed == b.dismissed && a.ours == b.ours && a.cache.map(\.hash) == b.cache.map(\.hash)
    }
}
