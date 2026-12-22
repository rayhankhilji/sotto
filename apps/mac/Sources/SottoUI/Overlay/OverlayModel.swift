import AppKit
import Foundation
import Observation
import SottoKit
import SwiftUI

/// Everything the overlay shows. The app owns one, mirrors the session phase into it, feeds it levels and
/// handles `send`. Timed visual state (the pill opening, the check, the hint) lives here so the views stay
/// plain functions of it.
@MainActor @Observable
public final class OverlayModel {
    public var phase: DictationSession.Phase = .idle {
        didSet { phaseChanged(from: oldValue) }
    }

    // Listening
    /// The smoothed level (attack 50 ms, release 180 ms): the menu bar's point.
    public private(set) var level = 0.0
    /// The last quarter second of the voice's envelope bands, so the outer bars can hear them late.
    public private(set) var bands = BandTrail()
    private var envelope = EnvelopeBands()
    /// Card content groups show at once: the card's content fades and scales in as one (`cardContent`).
    public var contentShown: Bool { true }
    /// When the current phase began (reference-date seconds): the compile wave counts from release.
    public private(set) var phaseStarted = Date.timeIntervalSinceReferenceDate
    /// The utterance's levels, for the error card's waveform.
    public private(set) var recording = Recording()
    private var smoother = LevelSmoother()

    // Context
    /// The app the prompt will land in; its icon tops the pill.
    public var appIcon: NSImage?
    /// True when the words will be inserted as dictation, not compiled.
    public var dictating = false
    public var repoName: String?
    /// Pack v2's project chip ("Using pool-hall" / "Which project?") and its notes, once the pack arrives.
    public var project: ProjectChip?
    public var contextNote: String?
    /// The chip's menu picked a project (its root, or name): gather again with it.
    public var chooseProject: (String) -> Void = { _ in }
    /// The model the engine read from the agent's own files (`pack.model`), for the agent pill.
    public var packModel: ModelPick?
    public var agent: AgentKind?
    /// What VoiceOver hears for the pill ("Writing for Claude Code"); the pill itself shows no text.
    public private(set) var label: String?
    private var stageTerms: Int?

    /// How tall a card may grow (the panel sets it from the screen).
    public var maxCardHeight = 520.0

    // The shapes on screen (WILLOW-STUDY §1–§6). The views draw these; `phaseChanged` moves them on
    // `OverlayMotion`'s curves.
    public enum Stage: Sendable, Equatable { case hidden, pill, card }
    public enum PillWidth: Sendable, Equatable { case square, listening, processing }
    public private(set) var stage: Stage = .hidden
    /// Bumps for every new pill or card, so each one appears fresh from its start.
    public private(set) var generation = 0
    public private(set) var pillWidth: PillWidth = .square
    public private(set) var pillVisible = false
    /// Shrunk to a point at its bottom centre (before the card, or going away).
    public private(set) var pillCollapsed = false
    /// The waveform and live words are in (200 ms after the press).
    public private(set) var pillContent = false
    /// When the talk key was let go, for the bars flattening.
    public private(set) var releasedAt = 0.0
    /// What the card shows: the last card phase, kept while the card folds away after an insert.
    public private(set) var cardPhase: DictationSession.Phase = .idle
    public private(set) var cardVisible = false
    public private(set) var cardGrown = false
    public private(set) var cardRounded = false
    public private(set) var cardContent = false
    public private(set) var cardLeaving = false
    public private(set) var cardShrunk = false
    /// The card's content height at its width, measured by the view.
    public var cardContentHeight = 0.0
    /// Reduce Motion, from the view's environment.
    public var reduceMotion = false
    @ObservationIgnored private var motion: Task<Void, Never>?

    // Card interaction, shared by the key monitor and the views.
    public var draft = ""
    public var questionSelection: Int?
    /// ⌥ held: the primary becomes "Insert what I said". ⌘ held: "Insert and send".
    public var optionHeld = false
    public var commandHeld = false
    /// The next prompt draws its underlines in. Cleared once it starts.
    public var landing = false
    /// "Press Return to insert": in 900 ms after the morph starts (about 400 ms after it settles), out on the
    /// first key, and not back for that card.
    public private(set) var hintVisible = false
    /// The hint has gone for this card (a key, or a click that moves the body text) and stays gone.
    @ObservationIgnored private var hintDone = false
    /// Earlier compiles for the pager, newest first (prompts only, at most nine).
    public var recent: [HistoryEntry] = []
    /// 0 is the card's own prompt; n is `recent[n - 1]`.
    public private(set) var page = 0

    /// Shows every state at rest, with no entrance (snapshots).
    public var instant = false

    /// The icon button that just ran: its circle flashes for 350 ms.
    private(set) var flash: SottoIcon?
    /// The error card's recording: the app plays it, from memory, while `playing`.
    public var play: (() -> Void)?
    public var playing = false

    public var send: (DictationSession.Event) -> Void = { _ in }
    public var copy: (String) -> Void = { _ in }

    private var timer: Task<Void, Never>?
    private var flashTimer: Task<Void, Never>?

    public init() {}

    /// Clears per-utterance state when a new utterance starts.
    public func beginUtterance() {
        stageTerms = nil
        smoother = LevelSmoother()
        level = 0
        bands = BandTrail()
        envelope = EnvelopeBands()
        recording = Recording()
        play = nil
        playing = false
    }

    /// A 30 Hz level sample (normalised RMS, 0…1).
    public func push(level raw: Double, at time: Double = Date.timeIntervalSinceReferenceDate) {
        level = smoother.step(toward: raw, dt: 1 / Recording.rate)
        envelope.push(raw, dt: 1 / Recording.rate)
        bands.push(envelope, at: time)
        recording.push(raw)
    }

    /// Counts Confirm presses (click or Return), so the button plays its press either way.
    public private(set) var confirmPresses = 0

    public func confirmPressed() { confirmPresses += 1 }

    /// Copy (C) and recompile (R) from the card, with the button's flash.
    public func copyShown() {
        guard let s = shown, !s.pending else { return }
        copy(s.text)
        flash(.copy)
    }

    public func recompile() {
        guard shown?.isCurrent == true else { return }
        flash(.retry)
        send(.recompile)
    }

    /// A question option by number or click: the row fills for 120 ms and holds 320 ms, then the card folds
    /// back to the compiling pill with the answer.
    public func choose(_ index: Int) {
        guard case .question(let a) = phase, let option = a.question.options[safe: index] else { return }
        questionSelection = index
        later(.milliseconds(440)) { $0.send(.answer(option)) }
    }

    private func flash(_ icon: SottoIcon) {
        flash = icon
        flashTimer?.cancel()
        flashTimer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.flash = nil
        }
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

    /// The whole target being compiled for, harness included.
    private var compileTarget: Target? {
        switch phase {
        case .compiling(let c): c.target
        case .question(let a): a.target
        default: nil
        }
    }

    /// What the card shows: its own prompt, or an earlier one when paged back.
    public struct Shown: Equatable {
        public var utterance: String
        public var text: String
        public var terms: [TermUse]
        /// Where the prompt says in the field's terms what you said in your own words; marked with a note on hover.
        public var upgrades: [VocabularyUpgrade] = []
        public var agent: AgentKind?
        /// The pill's text: the harness, and the model the chat's picker named ("Claude · Opus 5.5").
        public var name: String
        /// For a multi-model harness with no provider of its own: the detected model's, shown as a tile.
        public var provider: String? = nil
        public var isCurrent: Bool
        /// The prompt so far (`compile.partial`): Confirm and the tools wait for the result.
        public var pending = false
        /// Stays the same while one prompt's text changes in place (previews, then the result), so it doesn't swap.
        public var key: String
    }

    public var shown: Shown? {
        if case .compiling(let c) = cardPhase, let preview = c.preview {
            return Shown(utterance: c.utterance, text: preview, terms: [], agent: c.target.agent,
                         name: c.target.pillName(packModel: packModel), isCurrent: true, pending: true, key: c.requestId)
        }
        guard case .ready(let r) = cardPhase else { return nil }
        if page > 0, let e = recent[safe: page - 1] {
            return Shown(utterance: e.utterance, text: e.text, terms: e.terms, agent: e.target?.agent,
                         name: e.target?.pillName ?? AgentPill.name(nil), provider: e.target?.modelProvider(), isCurrent: false,
                         key: "page-\(page)")
        }
        // Cycling to another agent re-renders for it: the chat's model no longer applies.
        let name = r.retargeting.map { AgentPill.name($0) } ?? r.target.pillName(packModel: packModel)
        let provider = r.retargeting == nil ? r.target.modelProvider(packModel: packModel) : nil
        return Shown(utterance: r.utterance, text: r.text, terms: r.result.terms, upgrades: r.result.upgrades, agent: target, name: name,
                     provider: provider, isCurrent: true, key: r.requestId)
    }

    /// Pager position as the header shows it: oldest first, so the card's own prompt is "n/n".
    public var pagerPosition: (index: Int, count: Int) { (recent.count + 1 - page, recent.count + 1) }

    /// The first key, or a click that moves the body text: the hint goes and does not come back for this card.
    public func dismissHint() {
        hintDone = true
        if hintVisible { hintVisible = false }
    }

    /// ‹ (older) or › (newer). Returns false at either end.
    @discardableResult
    public func turnPage(older: Bool) -> Bool {
        let next = page + (older ? 1 : -1)
        guard next >= 0, next <= recent.count, case .ready(let r) = phase, !r.editing else { return false }
        page = next
        dismissHint()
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
        if Self.isCard(kind) { cardPhase = phase }
        guard kind != Kind(old) || Self.newSheet(old, phase) else {
            if case .ready(let was) = old, case .ready(let r) = phase, r.editing, !was.editing { draft = r.text }
            return
        }
        questionSelection = nil
        optionHeld = false
        hintVisible = false
        hintDone = false
        phaseStarted = Date.timeIntervalSinceReferenceDate
        timer?.cancel()
        switch phase {
        case .listening, .transcribing, .compiling:
            label = kind == .listening ? "Listening" : compilingLabel(nil)
        case .ready(let r):
            draft = r.text
            // After a preview the prompt is already on the card: the result swaps in place, with no sweep.
            landing = Kind(old) != .previewing
            page = 0
        case .inserted:
            label = "Inserted"
        default:
            break
        }
        move(to: kind)
    }

    // MARK: Motion (WILLOW-STUDY §2–§5)

    private static func isCard(_ kind: Kind) -> Bool { [.previewing, .ready, .question, .failed].contains(kind) }

    private var pillTarget: PillWidth { Kind(phase) == .listening ? .listening : .processing }

    /// Takes the shapes to what `kind` shows: the pill stretching or contracting, the pill collapsing before a
    /// card blooms, or whatever is up folding away.
    private func move(to kind: Kind) {
        switch kind {
        case .listening, .compiling:
            if stage == .pill, !pillCollapsed {
                let target = pillTarget
                guard target != pillWidth else { return }
                if target == .processing { releasedAt = Date.timeIntervalSinceReferenceDate }
                animate(target == .processing ? OverlayMotion.release : OverlayMotion.expand) { $0.pillWidth = target }
            } else if stage == .card {
                foldCard { $0.showPill() }
            } else {
                showPill()
            }
        case .previewing, .question, .ready, .failed:
            if stage == .card, !cardLeaving { return } // the same card, new content: its height follows
            if stage == .pill { collapsePill(then: OverlayMotion.cardStart) { $0.showCard() } } else { showCard() }
        case .inserted, .cancelled, .idle:
            if stage == .card, !cardLeaving {
                foldCard { $0.hide() }
            } else if stage == .pill {
                // Also when it was collapsing toward a card that is no longer coming.
                collapsePill(then: OverlayMotion.pillGone) { $0.hide() }
            }
        }
    }

    /// A fresh pill: a 34.5 square, invisible, until its view appears and calls `pillAppeared`.
    private func showPill() {
        motion?.cancel()
        generation += 1
        stage = .pill
        pillCollapsed = false
        cardVisible = false
        if instant {
            pillWidth = pillTarget
            pillVisible = true
            pillContent = true
            return
        }
        pillWidth = .square
        pillVisible = false
        pillContent = false
    }

    /// The pill's view is on screen at its start: stretch and fade in, the content 200 ms later.
    public func pillAppeared() {
        guard stage == .pill, !instant, !pillVisible else { return }
        let target = pillTarget
        if target == .processing { releasedAt = Date.timeIntervalSinceReferenceDate - OverlayMotion.flatten }
        animate(OverlayMotion.expand) { $0.pillWidth = target }
        animate(OverlayMotion.appear) { $0.pillVisible = true }
        run([Step(OverlayMotion.contentDelay) { $0.animate(OverlayMotion.barsIn) { $0.pillContent = true } }])
    }

    /// The pill shrinks to a point at its bottom centre and fades; `then` runs `after` seconds.
    private func collapsePill(then after: Double, _ then: @escaping @MainActor @Sendable (OverlayModel) -> Void) {
        animate(OverlayMotion.collapse) { $0.pillCollapsed = true }
        animate(OverlayMotion.collapseFade) { $0.pillVisible = false }
        run([Step(instant ? 0 : after, then)])
    }

    /// A fresh card in the pill's old footprint, invisible, until its view appears and calls `cardAppeared`.
    private func showCard() {
        motion?.cancel()
        generation += 1
        stage = .card
        pillVisible = false
        cardLeaving = false
        cardShrunk = false
        let rest = instant
        cardVisible = rest
        cardGrown = rest
        cardRounded = rest
        cardContent = rest
    }

    /// The card's view is on screen at its start: fade in, grow, round, and the content 300 ms later.
    public func cardAppeared() {
        guard stage == .card, !instant, !cardVisible, !cardLeaving else { return }
        animate(OverlayMotion.cardIn) { $0.cardVisible = true }
        animate(OverlayMotion.cardGrow) { $0.cardGrown = true }
        animate(OverlayMotion.cardRound) { $0.cardRounded = true }
        run([Step(OverlayMotion.cardContentDelay) { $0.animate(OverlayMotion.cardContent) { $0.cardContent = true } }])
    }

    /// The content fades and scales to 0.98; the card shrinks toward a 34.5 square at its bottom centre and fades
    /// out well before the shrink ends; `then` runs once it's gone.
    private func foldCard(_ then: @escaping @MainActor @Sendable (OverlayModel) -> Void) {
        motion?.cancel()
        guard !instant else {
            then(self)
            return
        }
        animate(OverlayMotion.contentOut) { $0.cardLeaving = true }
        let shrinkAt = OverlayMotion.shrinkDelay
        run([
            Step(shrinkAt) { $0.animate(OverlayMotion.shrink) { $0.cardShrunk = true } },
            Step(shrinkAt + OverlayMotion.shrinkFadeDelay) { $0.animate(OverlayMotion.shrinkFade) { $0.cardVisible = false } },
            Step(OverlayMotion.cardGone, then),
        ])
    }

    /// A still frame for snapshots (with `instant`): the pill at its first frame, or a card folding away midway.
    public enum Pose: Sendable { case pillStart, cardFolding }
    /// Set by `pose(.cardFolding)`: the card's size and opacity 360 ms into its dismiss.
    public private(set) var foldingFrame: (size: CGSize, opacity: Double)?

    public func pose(_ pose: Pose) {
        switch pose {
        case .pillStart:
            stage = .pill
            pillWidth = .square
            pillVisible = true
            pillContent = false
        case .cardFolding:
            let t = 0.36
            let height = OverlayMotion.cardHeight(content: cardContentHeight, limit: maxCardHeight)
            let p = OverlayMotion.shrink.progress(at: t - OverlayMotion.shrinkDelay)
            let fade = OverlayMotion.shrinkFade.progress(at: t - OverlayMotion.shrinkDelay - OverlayMotion.shrinkFadeDelay)
            let side = OverlayMotion.height
            let size = CGSize(width: OverlayMotion.cardWidth + (side - OverlayMotion.cardWidth) * p,
                              height: height + (side - height) * p)
            cardLeaving = true
            foldingFrame = (size, 1 - fade)
        }
    }

    private func hide() {
        stage = .hidden
        pillVisible = false
        cardVisible = false
    }

    private func animate(_ curve: TimingCurve, _ change: @escaping (OverlayModel) -> Void) {
        if instant {
            change(self)
            return
        }
        withAnimation(Motion.overlay(curve, reduceMotion)) { change(self) }
    }

    /// One step of a sequence: `body` at `at` seconds from the start.
    private struct Step: Sendable {
        let at: Double
        let body: @MainActor @Sendable (OverlayModel) -> Void

        init(_ at: Double, _ body: @escaping @MainActor @Sendable (OverlayModel) -> Void) {
            self.at = at
            self.body = body
        }
    }

    /// Runs each step at its time (seconds from now), in order, replacing whatever sequence was running.
    private func run(_ steps: [Step]) {
        motion?.cancel()
        motion = Task { [weak self] in
            var elapsed = 0.0
            for step in steps {
                if step.at > elapsed { try? await Task.sleep(for: .seconds(step.at - elapsed)) }
                elapsed = max(elapsed, step.at)
                guard !Task.isCancelled, let self else { return }
                step.body(self)
            }
        }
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
        PillLabel.compiling(stage: stage, place: repoName, terms: stageTerms, target: compileTarget ?? Target(agent: agent ?? .other),
                            dictating: dictating)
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
        /// `previewing`: still compiling, but the first preview is in, so the card is up.
        case idle, listening, compiling, previewing, question, ready, inserted, cancelled, failed
        init(_ p: DictationSession.Phase) {
            switch p {
            case .idle: self = .idle
            case .listening: self = .listening
            case .transcribing: self = .compiling
            case .compiling(let c): self = c.preview == nil ? .compiling : .previewing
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
