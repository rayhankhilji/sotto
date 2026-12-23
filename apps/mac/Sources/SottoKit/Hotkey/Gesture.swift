import Foundation

/// The talk key. Modifier-only keys, so holding one never types anything into the focused app.
public enum Hotkey: String, Codable, Sendable, CaseIterable, Hashable {
    case fn
    case rightOption
    case rightCommand
    case rightControl

    /// Virtual key code carried by the `flagsChanged` event when this key goes down or up.
    public var keyCode: UInt16 {
        switch self {
        case .fn: 63
        case .rightOption: 61
        case .rightCommand: 54
        case .rightControl: 62
        }
    }

    /// Whether a `flagsChanged` event's key code is this key. Apple keyboards with a globe key may report
    /// it as 179 instead of kVK_Function (63); both mean the same fn/globe key.
    public func matches(keyCode code: UInt16) -> Bool {
        code == keyCode || (self == .fn && code == 179)
    }

    /// Whether the key is down, from a `flagsChanged` event's raw flags.
    /// Side-specific keys use the device-dependent bits (NX_DEVICER*KEYMASK) so the left key stays free.
    public func isDown(rawFlags flags: UInt64) -> Bool {
        switch self {
        case .fn: flags & 0x0080_0000 != 0           // NX_SECONDARYFNMASK
        case .rightOption: flags & 0x0000_0040 != 0  // NX_DEVICERALTKEYMASK
        case .rightCommand: flags & 0x0000_0010 != 0 // NX_DEVICERCMDKEYMASK
        case .rightControl: flags & 0x0000_2000 != 0 // NX_DEVICERCTLKEYMASK
        }
    }

    /// Whether ⌘ is held besides the talk key itself (fn with ⌘ on a card asks a follow-up). With Right ⌘ as the
    /// talk key ⌘ is always down while it's held, so only the left ⌘ (NX_DEVICELCMDKEYMASK) counts.
    public func commandHeldBeyond(rawFlags flags: UInt64) -> Bool {
        switch self {
        case .rightCommand: flags & 0x0000_0008 != 0              // NX_DEVICELCMDKEYMASK
        case .fn, .rightOption, .rightControl: flags & 0x0010_0000 != 0 // NX_COMMANDMASK
        }
    }

    public var label: String {
        switch self {
        case .fn: "fn"
        case .rightOption: "Right ⌥"
        case .rightCommand: "Right ⌘"
        case .rightControl: "Right ⌃"
        }
    }

    /// Menu and picker title.
    public var title: String {
        switch self {
        case .fn: "fn"
        case .rightOption: "Right Option"
        case .rightCommand: "Right Command"
        case .rightControl: "Right Control"
        }
    }

    public var spokenLabel: String {
        switch self {
        case .fn: "the fn key"
        case .rightOption: "the right Option key"
        case .rightCommand: "the right Command key"
        case .rightControl: "the right Control key"
        }
    }
}

/// Turns raw talk-key presses into intentions. Pure: times are passed in (event timestamps, seconds).
///
/// - Hold the key: listening while held, transcribe on release.
/// - A press shorter than `tapMax` is a tap, not speech: discarded.
/// - Two taps within `doubleTapWindow`: hands-free; the next press finishes.
/// - Another key pressed within `interruptWindow` of the talk key going down means the user is typing a
///   shortcut that happens to use it (fn+F3, ⌥+letter): discarded.
/// - Escape cancels whatever is active.
public struct GestureRecognizer: Sendable, Equatable {
    public struct Timing: Sendable, Equatable {
        public var tapMax: Double
        public var doubleTapWindow: Double
        public var interruptWindow: Double

        public init(tapMax: Double = 0.25, doubleTapWindow: Double = 0.4, interruptWindow: Double = 0.35) {
            self.tapMax = tapMax
            self.doubleTapWindow = doubleTapWindow
            self.interruptWindow = interruptWindow
        }
    }

    public enum Output: Sendable, Equatable {
        case startHold
        case startHandsFree
        case finish
        case discard
        case cancel
    }

    private enum Mode: Sendable, Equatable {
        case idle
        case holding(since: Double)
        case handsFree
        /// Hands-free was finished by a key-down; swallow the matching key-up.
        case finishing
    }

    public var timing: Timing
    public var doubleTapEnabled: Bool
    private var mode: Mode = .idle
    private var lastTapUp: Double = -.infinity
    private var keyIsDown = false

    public init(timing: Timing = Timing(), doubleTapEnabled: Bool = true) {
        self.timing = timing
        self.doubleTapEnabled = doubleTapEnabled
    }

    public var isActive: Bool {
        switch mode {
        case .holding, .handsFree: true
        case .idle, .finishing: false
        }
    }

    public mutating func keyDown(at t: Double) -> Output? {
        guard !keyIsDown else { return nil } // autorepeat or a duplicate event
        keyIsDown = true
        switch mode {
        case .idle, .finishing:
            if doubleTapEnabled, t - lastTapUp <= timing.doubleTapWindow {
                lastTapUp = -.infinity
                mode = .handsFree
                return .startHandsFree
            }
            mode = .holding(since: t)
            return .startHold
        case .handsFree:
            mode = .finishing
            return .finish
        case .holding:
            return nil
        }
    }

    public mutating func keyUp(at t: Double) -> Output? {
        guard keyIsDown else { return nil }
        keyIsDown = false
        switch mode {
        case .holding(let since):
            mode = .idle
            if t - since < timing.tapMax {
                lastTapUp = t
                return .discard
            }
            return .finish
        case .finishing:
            mode = .idle
            return nil
        case .idle, .handsFree:
            return nil
        }
    }

    /// Any other key pressed while the talk key is down.
    public mutating func otherKey(at t: Double) -> Output? {
        guard case .holding(let since) = mode, t - since < timing.interruptWindow else { return nil }
        mode = .idle
        lastTapUp = -.infinity
        return .discard
    }

    public mutating func escape() -> Output? {
        guard isActive else { return nil }
        mode = keyIsDown ? .finishing : .idle
        return .cancel
    }

    /// The session ended for another reason (an error, the card was dismissed). Forget any hands-free state.
    public mutating func sessionEnded() {
        if case .holding = mode, keyIsDown {
            mode = .finishing
        } else if case .handsFree = mode {
            mode = .idle
        }
    }
}
