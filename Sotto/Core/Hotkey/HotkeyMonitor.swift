import AppKit
import CoreGraphics

/// Which modifier the user holds to talk. Modifier-only keys, like Wispr's fn.
enum Hotkey: String, CaseIterable, Identifiable, Codable {
    case fn, rightOption, rightCommand, controlOption

    var id: String { rawValue }
    var title: String {
        switch self {
        case .fn: "fn"
        case .rightOption: "Right ⌥"
        case .rightCommand: "Right ⌘"
        case .controlOption: "⌃ ⌥"
        }
    }
    var keycaps: [String] {
        switch self {
        case .fn: ["fn"]
        case .rightOption: ["⌥"]
        case .rightCommand: ["⌘"]
        case .controlOption: ["⌃", "⌥"]
        }
    }
    var commandKeycaps: [String] {
        self == .controlOption ? ["⌃", "⌥", "⌘"] : keycaps + ["⌃"]
    }

    /// Whether this hotkey is currently held, given an event's flags and keycode.
    fileprivate func isDown(flags: CGEventFlags, keyCode: Int64, wasDown: Bool) -> Bool {
        switch self {
        case .fn:
            return flags.contains(.maskSecondaryFn)
        case .rightOption:
            // flagsChanged for keycode 61 toggles; other option key (58) must not count.
            if keyCode == 61 { return flags.contains(.maskAlternate) }
            return wasDown && flags.contains(.maskAlternate)
        case .rightCommand:
            if keyCode == 54 { return flags.contains(.maskCommand) }
            return wasDown && flags.contains(.maskCommand)
        case .controlOption:
            return flags.contains(.maskControl) && flags.contains(.maskAlternate)
        }
    }

    fileprivate func commandModifier(_ flags: CGEventFlags) -> Bool {
        self == .controlOption ? flags.contains(.maskCommand) : flags.contains(.maskControl)
    }
}

/// Global key monitoring through a CGEventTap (requires Accessibility permission).
@MainActor
final class HotkeyMonitor {
    enum Event {
        case down(command: Bool)
        case up(held: TimeInterval)
        case commandModifier
        case doubleTap
        case escape
        case interrupted
        /// ⌃⌘V: paste the last transcript again.
        case pasteLast
    }

    var hotkey: Hotkey = .fn
    var onEvent: ((Event) -> Void)?
    /// Asked before swallowing Esc: only eat it while Sotto is listening.
    var shouldCaptureEscape: () -> Bool = { false }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var isDown = false
    private var downAt = Date.distantPast
    private var lastTapUpAt = Date.distantPast
    private var commandSent = false

    var isRunning: Bool { tap != nil }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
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
        isDown = false
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)

        case .flagsChanged:
            let flags = event.flags
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let nowDown = hotkey.isDown(flags: flags, keyCode: keyCode, wasDown: isDown)
            if nowDown && !isDown {
                isDown = true
                downAt = Date()
                commandSent = hotkey.commandModifier(flags)
                if downAt.timeIntervalSince(lastTapUpAt) < 0.35 {
                    onEvent?(.doubleTap)
                } else {
                    onEvent?(.down(command: commandSent))
                }
            } else if !nowDown && isDown {
                isDown = false
                let held = Date().timeIntervalSince(downAt)
                if held < 0.25 { lastTapUpAt = Date() }
                onEvent?(.up(held: held))
            } else if isDown, !commandSent, hotkey.commandModifier(flags) {
                commandSent = true
                onEvent?(.commandModifier)
            }
            return Unmanaged.passUnretained(event)

        case .keyDown:
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let f = event.flags
            if keyCode == 9, f.contains(.maskControl), f.contains(.maskCommand), !f.contains(.maskShift), !isDown {
                onEvent?(.pasteLast)
                return nil
            }
            if keyCode == 53, shouldCaptureEscape() {
                onEvent?(.escape)
                return nil
            }
            // A regular shortcut like fn+F3 or ⌥+letter: the user isn't dictating.
            if isDown, Date().timeIntervalSince(downAt) < 0.4 {
                onEvent?(.interrupted)
            }
            return Unmanaged.passUnretained(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }
}
