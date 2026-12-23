import Foundation

/// What each image slot carries and how it moves (TEXTURES.md §3). A slot has at most one texture at rest; its
/// `veil` is how much of that texture shows, 1 all texture, 0 the painting (the shader's `dissolve` is 1 − veil).
/// Agent headers add glyphs over their dither on hover. The pill and the overlay are never textured.
public struct SlotTreatment: Equatable, Sendable {
    /// What a slot is doing, from the view that holds it.
    public struct Inputs: Equatable, Sendable {
        /// The pointer is inside the slot's card.
        public var hovered = false
        /// The slot's set-up step is done.
        public var done = false
        /// The mic test hears you: the meter's smoothed level, 0…1; nil while it doesn't.
        public var listening: Double?

        public init(hovered: Bool = false, done: Bool = false, listening: Double? = nil) {
            self.hovered = hovered
            self.done = done
            self.listening = listening
        }
    }

    /// A move toward a new veil: how long it takes and how long it waits first.
    public struct Move: Equatable, Sendable {
        public var duration: Double
        public var delay: Double
        public init(_ duration: Double, delay: Double = 0) {
            self.duration = duration
            self.delay = delay
        }
    }

    /// The texture at rest, or while it moves; nil leaves the slot raw for good.
    public var texture: TextureSpec?
    /// Veiled cells show bare paper instead of the painting (the empty state's glyphs growing in).
    public var overPaper = false
    /// Agent headers: glyphs that dissolve in over the dither on hover.
    public var hoverGlyphs: TextureSpec?
    /// The veil when the slot first shows, and what it moves to straight after (onboarding develops from a
    /// dither, the empty state's glyphs appear from paper).
    public var initial: Double = 1
    public var appear: Move?
    /// Moves for each change of input (nil: the input doesn't move this slot).
    public var hoverIn: Move?
    public var hoverOut: Move?
    public var finish: Move?
    public var listenIn: Move?
    public var listenOut: Move?
    /// The mic test's drift: one turn per `driftPeriod` seconds, spread `0.03 + 0.10 × level`.
    public var drifts = false
    public static let driftPeriod = 4.0
    /// How long the pointer must rest before a hover dissolve starts, so sweeping across covers doesn't flicker.
    public static let hoverIntent = 0.06
    /// Reduce Motion cross-fades between the still states instead.
    public static let reducedFade = 0.15

    public init() {}

    /// The veil a slot's inputs ask for.
    public func veil(_ inputs: Inputs, appeared: Bool) -> Double {
        guard texture != nil else { return 0 }
        if listenIn != nil, inputs.listening != nil { return 1 }
        if finish != nil, inputs.done { return 0 }
        if hoverIn != nil, hoverGlyphs == nil, inputs.hovered { return 0 }
        if appear != nil { return appeared ? (initial == 1 ? 0 : 1) : initial }
        return listenIn != nil ? 0 : 1
    }

    /// The veil at first show: a done cover is raw from the start.
    public func startingVeil(_ inputs: Inputs) -> Double {
        guard texture != nil else { return 0 }
        if finish != nil, inputs.done { return 0 }
        return appear != nil ? initial : veil(inputs, appeared: false)
    }

    /// How the veil moves from `old` inputs to `new` ones toward `target`.
    public func move(from old: Inputs, to new: Inputs, current: Double, target: Double) -> Move {
        if new.done != old.done, let finish { return finish }
        if (new.listening != nil) != (old.listening != nil) {
            if let m = new.listening != nil ? listenIn : listenOut { return m }
        }
        if target < current, let hoverIn { return Move(hoverIn.duration, delay: Self.hoverIntent) }
        return hoverOut ?? Move(0.3)
    }

    /// The glyph veil on agent headers: 1 while hovered.
    public func glyphVeil(_ inputs: Inputs) -> Double { hoverGlyphs != nil && inputs.hovered ? 1 : 0 }

    public func glyphMove(toward target: Double) -> Move {
        target > 0 ? Move(hoverIn?.duration ?? 0.42, delay: Self.hoverIntent) : (hoverOut ?? Move(0.3))
    }

    /// The dither spread while listening at `level`.
    public static func listeningSpread(level: Double) -> Double { 0.03 + 0.10 * min(max(level, 0), 1) }

    /// TEXTURES.md §3, slot by slot.
    public static func forSlot(_ slot: ImageCatalog.Slot, micTest: Bool = false) -> SlotTreatment {
        var t = SlotTreatment()
        switch slot {
        case .setupFirstPrompt, .setupModel, .setupGitHub, .setupDefaultAgent:
            t.texture = .preset(.dither, for: slot)
            t.hoverIn = Move(0.32)
            t.hoverOut = Move(0.24)
            t.finish = Move(0.6)
        case .agentClaudeCode, .agentCodex, .agentCursor, .agentGemini, .agentOther:
            t.texture = .preset(.dither, for: slot)
            t.hoverGlyphs = .make(.ascii, cell: 6, for: slot)
            t.hoverIn = Move(0.42)
            t.hoverOut = Move(0.3)
        case .plan:
            t.texture = .preset(.dither, for: slot)
        case .emptyHistory:
            t.texture = .preset(.ascii, for: slot)
            t.overPaper = true
            t.initial = 0
            t.appear = Move(0.9)
        case .emptyLexicon:
            t.texture = .preset(.halftone, for: slot)
        case .onboardWelcome, .onboardMicrophone, .onboardAccessibility, .onboardDictation, .onboardReady:
            t.texture = .make(.dither, cell: 3, for: slot)
            t.appear = Move(0.9, delay: 0.15)
            if micTest {
                t.listenIn = Move(0.4)
                t.listenOut = Move(0.6)
                t.drifts = true
            }
        }
        return t
    }
}

/// A veil moving between two values on a cubic ease-out (TEXTURES.md §2.6). Going back starts from wherever
/// the veil is, so a hover that ends half way reverses smoothly.
public struct TextureTransition: Equatable, Sendable {
    public var from: Double
    public var to: Double
    /// Seconds on any steady clock.
    public var start: Double
    public var duration: Double
    public var delay: Double

    public init(at value: Double) {
        from = value
        to = value
        start = 0
        duration = 0
        delay = 0
    }

    public static func ease(_ x: Double) -> Double {
        let c = min(max(x, 0), 1)
        return 1 - (1 - c) * (1 - c) * (1 - c)
    }

    public func value(at time: Double) -> Double {
        guard duration > 0 else { return time >= start + delay ? to : from }
        return from + (to - from) * Self.ease((time - start - delay) / duration)
    }

    public func settled(at time: Double) -> Bool { time >= start + delay + duration }

    /// When it lands, on the same clock.
    public var end: Double { start + delay + duration }

    /// Heads for `target` from where the veil is at `time`.
    public func retargeted(_ target: Double, at time: Double, move: SlotTreatment.Move) -> TextureTransition {
        var next = self
        next.from = value(at: time)
        next.to = target
        next.start = time
        next.duration = move.duration
        next.delay = move.delay
        return next
    }
}
