import AppKit
import CoreGraphics
import Carbon.HIToolbox

/// Global shortcut engine on a CGEventTap (needs Accessibility). Matches the user's `ShortcutSet`:
/// hold actions (push-to-talk, command) run while held, triggers fire once, and a quick double-tap of
/// the push-to-talk key starts hands-free.
@MainActor
final class HotkeyMonitor {
    enum Event: Equatable {
        case holdBegan(ShortcutAction)
        case holdEnded(ShortcutAction, held: TimeInterval)
        /// Push-to-talk became Command mode mid-hold (e.g. ⌃ added to fn).
        case upgradedToCommand
        case doubleTap
        case trigger(ShortcutAction)
        /// A regular shortcut was pressed right after the talk key (fn+F3, ⌥+letter): not a dictation.
        case interrupted
    }

    var shortcuts: ShortcutSet = .defaults
    var onEvent: ((Event) -> Void)?
    /// Asked before swallowing the cancel key: only while Sotto is listening or showing a toast.
    var shouldCaptureCancel: () -> Bool = { false }
    /// While recording a new shortcut in Settings, the engine stays quiet.
    var isSuspended = false

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    private var held: Mods = []
    /// Times are the events' own hardware timestamps (seconds since boot), not when we got round to
    /// handling them, so a busy main thread can't turn a quick tap into a "hold" and break double-tap.
    private var active: (action: ShortcutAction, combo: KeyCombo, since: TimeInterval)?
    private var lastQuickTapAt: TimeInterval = -.infinity
    private var swallowedKeyUps: Set<Int64> = []
    private var now: TimeInterval = 0

    /// A press shorter than this is a tap; two taps closer than `doubleTapWindow` start hands-free.
    static let tapThreshold: TimeInterval = 0.3
    static let doubleTapWindow: TimeInterval = 0.5

    /// CGEvent timestamps are nanoseconds since boot on Intel but can be mach ticks on Apple silicon;
    /// pick whichever reading agrees with the system uptime.
    private static let tickScale: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()
    static func seconds(_ ts: CGEventTimestamp) -> TimeInterval {
        let uptime = ProcessInfo.processInfo.systemUptime
        let ns = Double(ts) / 1_000_000_000
        if ts > 0, abs(ns - uptime) < 5 { return ns }
        let ticks = Double(ts) * tickScale / 1_000_000_000
        if ts > 0, abs(ticks - uptime) < 5 { return ticks }
        return uptime
    }

    /// Events are delivered after the tap callback returns, so the system's keyboard stream is never
    /// held up by Sotto starting a recording (a slow callback also gets the tap disabled by macOS).
    private func emit(_ event: Event) {
        DispatchQueue.main.async { [weak self] in self?.onEvent?(event) }
    }

    var isRunning: Bool { tap != nil }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        let ref = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: CGEventMask(mask),
                                          callback: { _, type, event, ref in
            let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(ref!).takeUnretainedValue()
            return MainActor.assumeIsolated { monitor.handle(type: type, event: event) }
        }, userInfo: ref) else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        active = nil
        held = []
    }

    // MARK: Event handling

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return pass
        default: break
        }
        guard !isSuspended else { return pass }
        now = Self.seconds(event.timestamp)

        switch type {
        case .flagsChanged:
            held = Mods.from(cgFlags: event.flags)
            modifiersChanged()
            return pass

        case .keyDown:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            let mods = Mods.from(cgFlags: event.flags)
            return keyDown(code: UInt16(code), mods: mods, isRepeat: isRepeat) ? nil : pass

        case .keyUp:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            if let a = active, a.combo.keyCode == UInt16(code) {
                active = nil
                emit(.holdEnded(a.action, held: now - a.since))
                return nil
            }
            if swallowedKeyUps.remove(code) != nil { return nil }
            return pass

        default:
            return pass
        }
    }

    /// Modifier-only hold bindings: start, upgrade to command, or end.
    private func modifiersChanged() {
        let ptt = shortcuts.combos(.pushToTalk).filter(\.isModifierOnly)
        let cmd = shortcuts.combos(.commandMode).filter(\.isModifierOnly)

        if let a = active, a.combo.isModifierOnly {
            if a.action == .pushToTalk, let c = cmd.first(where: { $0.mods.isSatisfied(by: held) }) {
                active = (.commandMode, c, a.since)
                emit(.upgradedToCommand)
                return
            }
            // Keep the hold alive while the base key is still down (releasing ⌃ first is fine).
            let base = a.action == .commandMode ? (ptt.first(where: { $0.mods.isContained(in: a.combo.mods) }) ?? a.combo) : a.combo
            if !base.mods.isContained(in: held) {
                active = nil
                let duration = now - a.since
                if duration < Self.tapThreshold { lastQuickTapAt = now }
                emit(.holdEnded(a.action, held: duration))
            }
            return
        }

        guard active == nil else { return }
        if let c = cmd.first(where: { $0.mods.isSatisfied(by: held) }) {
            active = (.commandMode, c, now)
            emit(.holdBegan(.commandMode))
        } else if let c = ptt.first(where: { $0.mods.isSatisfied(by: held) }) {
            active = (.pushToTalk, c, now)
            if shortcuts.doubleTapHandsFree, now - lastQuickTapAt < Self.doubleTapWindow {
                lastQuickTapAt = -.infinity
                emit(.doubleTap)
            } else {
                emit(.holdBegan(.pushToTalk))
            }
        }
    }

    /// Returns true when the event is consumed.
    private func keyDown(code: UInt16, mods: Mods, isRepeat: Bool) -> Bool {
        // Key-based hold bindings (e.g. ⌥ Space as push-to-talk).
        if let a = active, a.combo.keyCode == code { return true } // swallow autorepeat
        for action in [ShortcutAction.commandMode, .pushToTalk] {
            if let c = shortcuts.combos(action).first(where: { $0.keyCode == code && $0.mods.isSatisfied(by: mods) }) {
                guard !isRepeat, active == nil else { return true }
                active = (action, c, now)
                emit(.holdBegan(action))
                return true
            }
        }
        // Triggers.
        for action in [ShortcutAction.handsFree, .pasteLast, .copyLast, .quickNote, .cancel] {
            guard shortcuts.combos(action).contains(where: { $0.keyCode == code && $0.mods.isSatisfied(by: mods) }) else { continue }
            if action == .cancel, !shouldCaptureCancel() { return false }
            if action == .handsFree, let a = active, a.combo.isModifierOnly {
                // fn held then Space: hands-free takes over the hold.
                active = nil
            }
            if !isRepeat { emit(.trigger(action)) }
            swallowedKeyUps.insert(Int64(code))
            return true
        }
        // Something else typed right after the talk key went down: user is doing a normal shortcut.
        if let a = active, a.combo.isModifierOnly, now - a.since < 0.4 {
            active = nil
            emit(.interrupted)
        }
        return false
    }
}

/// Records a new shortcut inside Sotto's own window (local monitor), Wispr-style.
@MainActor
final class ShortcutRecorder {
    private var monitor: Any?
    private var maxMods: Mods = []
    private var onUpdate: ((Mods) -> Void)?
    private var onFinish: ((KeyCombo?) -> Void)?
    private var allowsModifierOnly = true

    func begin(allowsModifierOnly: Bool, onUpdate: @escaping (Mods) -> Void, onFinish: @escaping (KeyCombo?) -> Void) {
        end()
        self.allowsModifierOnly = allowsModifierOnly
        self.onUpdate = onUpdate
        self.onFinish = onFinish
        maxMods = []
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            guard let self else { return event }
            let mods = Mods.from(nsFlags: event.modifierFlags, rawValue: event.modifierFlags.rawValue)
            switch event.type {
            case .flagsChanged:
                if mods.isEmpty {
                    if !self.maxMods.isEmpty, self.allowsModifierOnly { self.finish(KeyCombo(mods: self.maxMods)) }
                } else {
                    if mods.generic.isSuperset(of: self.maxMods.generic) || self.maxMods.isEmpty { self.maxMods = mods }
                    self.onUpdate?(self.maxMods)
                }
            case .keyDown:
                // A bare esc while recording cancels, unless that's what you're binding (cancel).
                if event.keyCode == UInt16(kVK_Escape), mods.isEmpty, self.allowsModifierOnly { self.finish(nil); return nil }
                self.finish(KeyCombo(mods: mods.subtracting([]), keyCode: event.keyCode))
            default: break
            }
            return nil
        }
    }

    func end() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func finish(_ combo: KeyCombo?) {
        let done = onFinish
        end()
        done?(combo)
    }
}
