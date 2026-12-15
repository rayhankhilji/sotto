import AppKit
import Foundation
import Observation
import SottoKit

/// Everything the overlay shows. The app owns one, mirrors the session phase into it, feeds it levels and
/// handles `send`. Timed visual state (the pill opening, the check, the hint) lives here so the views stay
/// plain functions of it.
@MainActor @Observable
public final class OverlayModel {
    public var phase: DictationSession.Phase = .idle {
        didSet { phaseChanged(from: oldValue) }
    }

    // Listening
    /// The smoothed level (attack 50 ms, release 180 ms) that drives the dots and the rim.
    public private(set) var level = 0.0
    /// The utterance's levels, for the error card's waveform.
    public private(set) var recording = Recording()
    private var smoother = LevelSmoother()

    // Context
    /// The app the prompt will land in; its icon tops the pill.
    public var appIcon: NSImage?
    /// True when the words will be inserted as dictation, not compiled.
    public var dictating = false
    public var repoName: String?
    public var agent: AgentKind?
    /// What VoiceOver hears for the pill ("Writing for Claude Code"); the pill itself shows no text.
    public private(set) var label: String?
    private var stageTerms: Int?

    // Where the panel put the pill (its SwiftUI space), and how tall a card may grow.
    public var pill = CGRect(x: 24, y: 432, width: 40, height: 112)
    public var maxCardHeight = 520.0

    /// The pill is open (full height, content in); false while it is a 40 pt circle appearing or leaving.
    public private(set) var pillOpen = false

    // Card interaction, shared by the key monitor and the views.
    public var draft = ""
    public var questionSelection: Int?
    /// ⌥ held: the primary becomes "Insert what I said". ⌘ held: "Insert and send".
    public var optionHeld = false
    public var commandHeld = false
    /// The next prompt draws its underlines in. Cleared once it starts.
    public var landing = false
    /// "Press Return to insert": in 400 ms after the card settles, out on any key.
    public var hintVisible = false
    /// Earlier compiles for the pager, newest first (prompts only, at most nine).
    public var recent: [HistoryEntry] = []
    /// 0 is the card's own prompt; n is `recent[n - 1]`.
    public private(set) var page = 0

    /// Shows every state at rest, with no entrance (snapshots).
    public var instant = false

    public var send: (DictationSession.Event) -> Void = { _ in }
    public var copy: (String) -> Void = { _ in }

    private var timer: Task<Void, Never>?

    public init() {}

    /// Clears per-utterance state when a new utterance starts.
    public func beginUtterance() {
        stageTerms = nil
        smoother = LevelSmoother()
        level = 0
        recording = Recording()
    }

    /// A 30 Hz level sample (normalised RMS, 0…1).
    public func push(level raw: Double) {
        level = smoother.step(toward: raw, dt: 1 / Recording.rate)
        recording.push(raw)
    }

    /// A `compile.progress` stage, for VoiceOver.
    public func stageStarted(_ stage: CompileStage, detail: String? = nil) {
        if stage == .lexicon, let n = PillLabel.terms(fromDetail: detail) { stageTerms = n }
        label = compilingLabel(stage)
    }

    /// Hands-free: the pill shows the lock.
    public var locked: Bool {
        if case .listening(let l) = phase { return l.mode == .handsFree }
        return false
    }

    /// The agent whose name the footer pill shows.
    public var target: AgentKind? {
        switch phase {
        case .compiling(let c): c.target.agent
        case .ready(let r): r.retargeting ?? r.target.agent
        case .question(let a): a.target.agent
        default: nil
        }
    }

    /// What the card shows: its own prompt, or an earlier one when paged back.
    public struct Shown: Equatable {
        public var utterance: String
        public var text: String
        public var terms: [TermUse]
        public var agent: AgentKind?
        public var isCurrent: Bool
    }

    public var shown: Shown? {
        guard case .ready(let r) = phase else { return nil }
        if page > 0, let e = recent[safe: page - 1] {
            return Shown(utterance: e.utterance, text: e.text, terms: e.terms, agent: e.target?.agent, isCurrent: false)
        }
        return Shown(utterance: r.utterance, text: r.text, terms: r.result.terms, agent: target, isCurrent: true)
    }

    /// Pager position as the header shows it: oldest first, so the card's own prompt is "n/n".
    public var pagerPosition: (index: Int, count: Int) { (recent.count + 1 - page, recent.count + 1) }

    /// ‹ (older) or › (newer). Returns false at either end.
    @discardableResult
    public func turnPage(older: Bool) -> Bool {
        let next = page + (older ? 1 : -1)
        guard next >= 0, next <= recent.count, case .ready(let r) = phase, !r.editing else { return false }
        page = next
        landing = true
        return true
    }

    /// Return (or the Insert capsule): the prompt on screen, the earlier one if paged back.
    public func insert(submit: Bool) {
        guard let s = shown else { return }
        send(s.isCurrent ? .insert(submit: submit) : .insertRecent(text: s.text, terms: s.terms.count, submit: submit))
    }

    /// ⌥↵ or the quote button: the cleaned words, not the prompt.
    public func insertSpoken(submit: Bool) {
        guard let s = shown else { return }
        send(s.isCurrent ? .insertSpoken(submit: submit) : .insertRecent(text: DictationCleaner.clean(s.utterance), terms: 0, submit: submit))
    }

    private func phaseChanged(from old: DictationSession.Phase) {
        let kind = Kind(phase)
        let wasVisible = ![.idle, .cancelled].contains(Kind(old))
        guard kind != Kind(old) || Self.newSheet(old, phase) else {
            if case .ready(let was) = old, case .ready(let r) = phase, r.editing, !was.editing { draft = r.text }
            return
        }
        questionSelection = nil
        optionHeld = false
        hintVisible = false
        timer?.cancel()
        switch phase {
        case .listening, .transcribing, .compiling:
            if !wasVisible, !instant { open(after: .milliseconds(16)) } else { pillOpen = true }
            if kind == .compiling { label = compilingLabel(nil) } else { label = "Listening" }
        case .ready(let r):
            draft = r.text
            landing = true
            page = 0
            pillOpen = true
            later(.milliseconds(900)) { $0.hintVisible = true }
        case .inserted:
            // The card folds back into the pill, which shows the check for 600 ms, then shrinks to a circle.
            pillOpen = true
            label = "Inserted"
            later(.milliseconds(600)) { $0.pillOpen = false }
        case .question, .failed:
            pillOpen = true
        case .idle, .cancelled:
            pillOpen = false
        }
    }

    /// The pill appears as a 40 pt circle and stretches open a frame later, so the stretch animates.
    private func open(after delay: Duration) {
        pillOpen = false
        later(delay) { $0.pillOpen = true }
    }

    private func later(_ delay: Duration, _ body: @escaping @MainActor (OverlayModel) -> Void) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            body(self)
        }
    }

    private func compilingLabel(_ stage: CompileStage?) -> String {
        PillLabel.compiling(stage: stage, place: repoName, terms: stageTerms, agent: target ?? agent ?? .other, dictating: dictating)
    }

    /// A different card of the same kind (a new prompt or question) resets the card's state.
    private static func newSheet(_ a: DictationSession.Phase, _ b: DictationSession.Phase) -> Bool {
        switch (a, b) {
        case (.ready(let x), .ready(let y)): x.requestId != y.requestId
        case (.question(let x), .question(let y)): x.question.id != y.question.id
        default: false
        }
    }

    /// Phase identity, ignoring payload changes such as new partial words.
    enum Kind: Equatable {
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
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
