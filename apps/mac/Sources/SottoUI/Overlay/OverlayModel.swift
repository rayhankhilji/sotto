import CoreGraphics
import Foundation
import Observation
import SottoKit

/// Everything the instrument shows. The app owns one, mirrors the session phase into it, feeds it levels
/// and words, and handles `send`. Timed visual state (the converge, the delayed labels) lives here so the
/// views stay plain functions of it.
@MainActor @Observable
public final class OverlayModel {
    /// What the meter is doing.
    public enum Meter: Equatable, Sendable {
        case flowing
        /// Released: the bars travel into the point.
        case converging(since: Date)
        /// Nothing left but the point.
        case gone
    }

    public var phase: DictationSession.Phase = .idle {
        didSet { phaseChanged(from: oldValue) }
    }

    // Listening
    /// Words the recogniser has settled on.
    public var spoken = ""
    /// The recogniser's not-yet-final tail.
    public var volatileTail = ""
    public private(set) var ring = LevelRing()
    /// When `ring` last moved, so the meter can slide between ticks.
    public private(set) var tickAt = Date.distantPast
    public private(set) var meter: Meter = .gone

    // Context
    /// True when the words will be inserted as dictation, not compiled.
    public var dictating = false
    public var repoName: String?
    public var agent: AgentKind?
    /// The sheet's top-right context: "pool-hall · three.js".
    public var contextLine: String?
    /// The lexicon's term count for this compile, once it has spoken.
    private var stageTerms: Int?
    public var hotkey: Hotkey = .fn

    /// The pill's label, nil when there is nothing worth saying yet.
    public private(set) var label: String?

    // Sheet interaction, shared by the key monitor and the views.
    public var draft = ""
    public var questionSelection: Int?
    public var focusedTerm: Int?
    public var gloss: Int?
    /// Where each term sits in the overlay's coordinate space, reported by the sheet.
    public var termRects: [Int: CGRect] = [:]
    /// ⌥ is held: the primary action becomes "Insert what I said".
    public var optionHeld = false
    /// The next prompt body plays the landing (lines, then underlines). Cleared once it starts.
    public var landing = false
    public private(set) var errorShakes = 0
    /// Bumped on every insert, to flash the point.
    public private(set) var flashes = 0

    public var send: (DictationSession.Event) -> Void = { _ in }

    private var labelTask: Task<Void, Never>?
    private var armedAt = Date.distantPast
    private var meterTask: Task<Void, Never>?

    public init() {}

    /// Clears per-utterance state when a new utterance starts.
    public func beginUtterance() {
        spoken = ""
        volatileTail = ""
        stageTerms = nil
        ring = LevelRing()
    }

    /// A 30 Hz meter sample (smoothed RMS, 0…1).
    public func push(level: Double, at date: Date = Date()) {
        ring.push(level)
        tickAt = date
    }

    /// A `compile.progress` stage. The label rolls only once the stage has run for 120 ms.
    public func stageStarted(_ stage: CompileStage, detail: String? = nil) {
        if stage == .lexicon, let n = PillLabel.terms(fromDetail: detail) { stageTerms = n }
        let text = compilingLabel(stage)
        relabel(after: PillLabel.showAfter) { text }
    }

    /// The agent whose tab is on.
    public var target: AgentKind? {
        switch phase {
        case .compiling(let c): c.target.agent
        case .ready(let r): r.retargeting ?? r.target.agent
        case .question(let a): a.target.agent
        default: nil
        }
    }

    public var words: (words: [LiveWords.Word], clipped: Bool) { LiveWords.window(settled: spoken, tail: volatileTail) }

    private func phaseChanged(from old: DictationSession.Phase) {
        let kind = Kind(phase)
        guard kind != Kind(old) || Self.newSheet(old, phase) else {
            if case .ready(let was) = old, case .ready(let r) = phase, r.editing, !was.editing { draft = r.text }
            return
        }
        questionSelection = nil
        focusedTerm = nil
        gloss = nil
        optionHeld = false
        switch phase {
        case .listening:
            if Kind(old) != .listening {
                meter = .flowing
                label = nil
                // The repo name joins the pill 300 ms after arm, so the arm itself stays one clean move.
                armedAt = Date()
                relabel(after: .milliseconds(300)) { [weak self] in self.flatMap { PillLabel.listening(repo: $0.repoName, agent: $0.agent) } }
            }
        case .transcribing, .compiling:
            if case .listening = old { converge() }
            if Kind(old) != .compiling {
                relabel(compilingLabel(nil))
            }
        case .ready(let r):
            draft = r.text
            landing = Kind(old) == .compiling
            meter = .gone
        case .inserted(let i):
            meter = .gone
            flashes += 1
            relabel(PillLabel.inserted(terms: i.terms))
        case .failed(let f):
            meter = .gone
            errorShakes += 1
            relabel(f.error.title)
        case .question, .idle, .cancelled:
            meter = .gone
        }
    }

    /// The repo arrives from context gathering, usually after arm; refresh the listening label.
    public func contextArrived() {
        guard case .listening = phase, Date().timeIntervalSince(armedAt) >= 0.3 else { return }
        label = PillLabel.listening(repo: repoName, agent: agent)
    }

    private func compilingLabel(_ stage: CompileStage?) -> String {
        PillLabel.compiling(stage: stage, place: contextLine ?? repoName, terms: stageTerms, agent: target ?? agent ?? .other, dictating: dictating)
    }

    private func relabel(_ text: String?) {
        labelTask?.cancel()
        label = text
    }

    private func relabel(after delay: Duration, _ make: @escaping @MainActor () -> String?) {
        labelTask?.cancel()
        labelTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.label = make()
        }
    }

    private func converge() {
        meter = .converging(since: Date())
        meterTask?.cancel()
        meterTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Hairpin.convergeDuration))
            guard !Task.isCancelled, let self, case .converging = self.meter else { return }
            self.meter = .gone
        }
    }

    /// A different card of the same kind (a new prompt or question) resets the sheet's state.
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
