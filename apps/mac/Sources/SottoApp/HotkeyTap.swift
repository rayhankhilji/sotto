import AppKit
import CoreGraphics

/// A session event tap for the talk key (flagsChanged) and for keys typed while it's held or while the
/// overlay is busy. Needs Accessibility permission; `start()` returns false without it.
@MainActor
final class HotkeyTap {
    enum Event {
        case flags(keyCode: UInt16, rawFlags: UInt64)
        /// `synthetic`: a key Sotto posted itself (`Inserter.marker`), not one the user typed.
        case keyDown(keyCode: UInt16, rawFlags: UInt64, synthetic: Bool)
    }

    /// Return true to swallow the event (only key-downs are ever swallowed).
    var handler: (Event) -> Bool = { _ in false }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func start() -> Bool {
        if tap != nil { return true }
        let mask = (CGEventMask(1) << CGEventType.flagsChanged.rawValue) | (CGEventMask(1) << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: hotkeyTapCallback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    fileprivate func handle(_ type: CGEventType, keyCode: UInt16, rawFlags: UInt64, synthetic: Bool) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // The system turns slow taps off; turn it straight back on.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        case .flagsChanged:
            _ = handler(.flags(keyCode: keyCode, rawFlags: rawFlags))
            return false
        case .keyDown:
            return handler(.keyDown(keyCode: keyCode, rawFlags: rawFlags, synthetic: synthetic))
        default:
            return false
        }
    }
}

/// The tap's C callback. It can't capture context, so the tap object travels through `userInfo`.
private func hotkeyTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                               userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    // Only Sendable values cross into the main-actor closure: CGEvent and raw pointers are not Sendable,
    // and Swift 6 rejects sending them ("sending 'event' risks causing data races").
    let tapAddress = UInt(bitPattern: userInfo)
    let keyCode = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
    let rawFlags = event.flags.rawValue
    let synthetic = event.getIntegerValueField(.eventSourceUserData) == Inserter.marker
    // The tap's run loop source is on the main run loop, so this always runs on the main thread.
    let swallow = MainActor.assumeIsolated { () -> Bool in
        guard let pointer = UnsafeRawPointer(bitPattern: tapAddress) else { return false }
        return Unmanaged<HotkeyTap>.fromOpaque(pointer).takeUnretainedValue().handle(type, keyCode: keyCode, rawFlags: rawFlags, synthetic: synthetic)
    }
    return swallow ? nil : Unmanaged.passUnretained(event)
}
