import CoreGraphics
import Foundation
import Observation
import SottoKit

/// Everything the overlay shows. The app owns one, mirrors the session phase into it, and handles `send`.
@MainActor @Observable
public final class OverlayModel {
    /// Keyboard focus on the ready card. Tab order: chips → terms (SPEC §1.5).
    public enum CardFocus: Equatable, Sendable {
        case none, chips, term(Int)
    }

    public var phase: DictationSession.Phase = .idle {
        didSet {
            if !Self.sameCard(oldValue, phase) {
                cardChanged(from: oldValue)
            } else if case .ready(let was) = oldValue, case .ready(let r) = phase, r.editing, !was.editing {
                draft = r.text
            }
        }
    }
    /// Words the recogniser has settled on. Kept after release so compiling can show them dimmed.
    public var spoken = ""
    /// The recogniser's not-yet-final tail of the partial transcript, drawn in full-strength text.
    public var volatileTail = ""
    /// Smoothed input level, 0...1. The app updates it at display rate while listening.
    public var level: Double = 0
    /// True when the words will be inserted as dictation, not compiled.
    public var dictating = false
    /// Header context while listening and compiling: "Claude Code · pool-hall".
    public var contextLine: String?
    /// Card context: "pool-hall · three.js".
    public var repoLine: String?
    /// Repo name for the stage labels ("Reading pool-hall").
    public var repoName: String?
    /// Name used in "Inserted into …".
    public var destinationName = "the app"
    public var hotkey: Hotkey = .fn
    public private(set) var stages = StageTrack()

    // Card interaction state, shared by the key monitor and the views.
    public var draft = ""
    public var questionSelection: Int?
    public var focus: CardFocus = .none
    /// The open gloss popover: which highlighted term, and where it sits in the card (top-left origin).
    public var gloss: GlossAnchor? {
        didSet { if let gloss { lastGloss = gloss } }
    }
    /// The last gloss shown, so Space can reopen it on the focused term.
    public private(set) var lastGloss: GlossAnchor?
    /// Set when the ready card first appears; the settle animation runs from here.
    public private(set) var settleStartedAt: Date?
    public private(set) var settleDone = true

    public var send: (DictationSession.Event) -> Void = { _ in }

    public init() {}

    /// Clears per-utterance state when a new utterance starts.
    public func beginUtterance() {
        spoken = ""
        volatileTail = ""
        level = 0
    }

    public func compileStarted(at date: Date = Date()) { stages.reset(at: date) }

    public func stageStarted(_ stage: CompileStage, detail: String? = nil, at date: Date = Date()) {
        stages.start(stage, detail: detail, at: date)
    }

    /// Any key during the settle completes it instantly (SPEC §1.9).
    public func finishSettle() { settleDone = true }

    public var focusedTerm: Int? {
        if case .term(let i) = focus { return i }
        return nil
    }

    /// The agent whose chip is on.
    public var target: AgentKind? {
        switch phase {
        case .compiling(let c): c.target.agent
        case .ready(let r): r.retargeting ?? r.target.agent
        case .question(let a): a.target.agent
        default: nil
        }
    }

    private func cardChanged(from old: DictationSession.Phase) {
        questionSelection = nil
        focus = .none
        gloss = nil
        if case .ready(let r) = phase {
            draft = r.text
            // The settle plays when a compile lands, not when returning from edit or an error.
            if case .compiling = old {
                settleStartedAt = Date()
                settleDone = false
            } else {
                settleDone = true
            }
        }
    }

    /// Same card (e.g. a ready card entering edit or retargeting) keeps focus and selection.
    private static func sameCard(_ a: DictationSession.Phase, _ b: DictationSession.Phase) -> Bool {
        switch (a, b) {
        case (.ready(let x), .ready(let y)): x.requestId == y.requestId
        case (.question(let x), .question(let y)): x.question.id == y.question.id
        case (.listening, .listening), (.compiling, .compiling), (.idle, .idle): true
        default: false
        }
    }
}

public struct GlossAnchor: Equatable, Sendable {
    public var term: Int
    public var rect: CGRect
    public init(term: Int, rect: CGRect) {
        self.term = term
        self.rect = rect
    }
}
