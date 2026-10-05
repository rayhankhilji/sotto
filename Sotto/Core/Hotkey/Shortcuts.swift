import AppKit
import Carbon.HIToolbox

/// Modifier keys, including side-specific variants (so "Right ⌥" can be a talk key without
/// stealing the left ⌥ the user types with).
struct Mods: OptionSet, Codable, Hashable {
    let rawValue: UInt16
    static let fn           = Mods(rawValue: 1 << 0)
    static let control      = Mods(rawValue: 1 << 1)
    static let option       = Mods(rawValue: 1 << 2)
    static let command      = Mods(rawValue: 1 << 3)
    static let shift        = Mods(rawValue: 1 << 4)
    static let rightOption  = Mods(rawValue: 1 << 5)
    static let rightCommand = Mods(rawValue: 1 << 6)

    /// Side-specific bits folded into their generic modifier.
    var generic: Mods {
        var m = self.subtracting([.rightOption, .rightCommand])
        if contains(.rightOption) { m.insert(.option) }
        if contains(.rightCommand) { m.insert(.command) }
        return m
    }

    /// Keycap labels in macOS order: fn ⌃ ⌥ ⇧ ⌘.
    var labels: [String] {
        var out: [String] = []
        if contains(.fn) { out.append("fn") }
        if contains(.control) { out.append("⌃ Ctrl") }
        if contains(.rightOption) { out.append("Right ⌥") } else if contains(.option) { out.append("⌥ Opt") }
        if contains(.shift) { out.append("⇧ Shift") }
        if contains(.rightCommand) { out.append("Right ⌘") } else if contains(.command) { out.append("⌘ Cmd") }
        return out
    }

    /// Compact glyphs for tight spaces (tooltips, menus).
    var glyphs: [String] {
        var out: [String] = []
        if contains(.fn) { out.append("fn") }
        if contains(.control) { out.append("⌃") }
        if contains(.option) || contains(.rightOption) { out.append(contains(.rightOption) ? "R⌥" : "⌥") }
        if contains(.shift) { out.append("⇧") }
        if contains(.command) || contains(.rightCommand) { out.append(contains(.rightCommand) ? "R⌘" : "⌘") }
        return out
    }

    /// Snapshot of what's held, from raw event flags (device-dependent bits give the side).
    static func from(cgFlags flags: CGEventFlags) -> Mods {
        var m: Mods = []
        let raw = flags.rawValue
        if flags.contains(.maskSecondaryFn) { m.insert(.fn) }
        if flags.contains(.maskControl) { m.insert(.control) }
        if flags.contains(.maskShift) { m.insert(.shift) }
        if flags.contains(.maskAlternate) {
            let right = raw & 0x40 != 0, left = raw & 0x20 != 0
            if right && !left { m.insert(.rightOption) } else { m.insert(.option) }
        }
        if flags.contains(.maskCommand) {
            let right = raw & 0x10 != 0, left = raw & 0x08 != 0
            if right && !left { m.insert(.rightCommand) } else { m.insert(.command) }
        }
        return m
    }

    static func from(nsFlags flags: NSEvent.ModifierFlags, rawValue raw: UInt) -> Mods {
        from(cgFlags: CGEventFlags(rawValue: UInt64(raw)))
    }

    /// Does what's held satisfy this binding? Exact on generic modifiers; side-specific bits must match their side.
    func isSatisfied(by held: Mods) -> Bool {
        guard held.generic == generic else { return false }
        if contains(.rightOption), !held.contains(.rightOption) { return false }
        if contains(.rightCommand), !held.contains(.rightCommand) { return false }
        return true
    }

    /// Like `isSatisfied`, but extra held modifiers are fine (used to keep a hold alive).
    func isContained(in held: Mods) -> Bool {
        guard held.generic.isSuperset(of: generic) else { return false }
        if contains(.rightOption), !held.contains(.rightOption) { return false }
        if contains(.rightCommand), !held.contains(.rightCommand) { return false }
        return true
    }
}

/// A shortcut: modifiers plus an optional key. Modifier-only combos ("fn", "fn ⌃") are hold-style.
struct KeyCombo: Codable, Hashable, Identifiable {
    var mods: Mods
    var keyCode: UInt16?

    var id: String { "\(mods.rawValue)-\(keyCode.map(String.init) ?? "_")" }
    var isModifierOnly: Bool { keyCode == nil }
    var isEmpty: Bool { mods.isEmpty && keyCode == nil }

    var labels: [String] { mods.labels + (keyCode.map { [KeyNames.name(for: $0)] } ?? []) }
    var glyphs: [String] { mods.glyphs + (keyCode.map { [KeyNames.name(for: $0)] } ?? []) }
    var display: String { glyphs.joined(separator: " ") }

    static let fn = KeyCombo(mods: .fn)
    static let fnControl = KeyCombo(mods: [.fn, .control])
    static let fnSpace = KeyCombo(mods: .fn, keyCode: UInt16(kVK_Space))
    static let escape = KeyCombo(mods: [], keyCode: UInt16(kVK_Escape))
    static let pasteLast = KeyCombo(mods: [.control, .command], keyCode: UInt16(kVK_ANSI_V))
    static let copyLast = KeyCombo(mods: [.control, .command], keyCode: UInt16(kVK_ANSI_C))
    static let quickNote = KeyCombo(mods: [.control, .option], keyCode: UInt16(kVK_ANSI_N))
}

/// Everything you can bind, mirroring Wispr's list.
enum ShortcutAction: String, CaseIterable, Codable, CodingKeyRepresentable, Identifiable {
    case pushToTalk, handsFree, commandMode, pasteLast, copyLast, quickNote, cancel
    var id: String { rawValue }

    var title: String {
        switch self {
        case .pushToTalk: "Push to talk"
        case .handsFree: "Hands-free mode"
        case .commandMode: "Command mode"
        case .pasteLast: "Paste last transcript"
        case .copyLast: "Copy last transcript"
        case .quickNote: "Quick note"
        case .cancel: "Cancel"
        }
    }

    var detail: String {
        switch self {
        case .pushToTalk: "Hold to say something short. Let go to paste."
        case .handsFree: "Press to start talking, press again to finish."
        case .commandMode: "Select text, hold, and say how to change it."
        case .pasteLast: "Paste the last thing you dictated."
        case .copyLast: "Copy the last thing you dictated."
        case .quickNote: "Speak a thought straight into Notes."
        case .cancel: "Dismiss a dictation in progress."
        }
    }

    /// Hold actions run while the combo is held; the rest fire once on press.
    var isHold: Bool { self == .pushToTalk || self == .commandMode }
    /// Trigger actions need a real key (a lone modifier would fire while typing).
    var allowsModifierOnly: Bool { isHold }
}

/// The user's bindings (several per action allowed, like Wispr's "+").
struct ShortcutSet: Codable, Equatable {
    var bindings: [ShortcutAction: [KeyCombo]]
    /// Double-tap the push-to-talk key to start hands-free.
    var doubleTapHandsFree: Bool

    static let defaults = ShortcutSet(bindings: [
        .pushToTalk: [.fn],
        .handsFree: [.fnSpace],
        .commandMode: [.fnControl],
        .pasteLast: [.pasteLast],
        .copyLast: [.copyLast],
        .quickNote: [.quickNote],
        .cancel: [.escape],
    ], doubleTapHandsFree: true)

    /// Usable bindings (placeholders from "Add" are skipped so they can never fire).
    func combos(_ action: ShortcutAction) -> [KeyCombo] { (bindings[action] ?? []).filter { !$0.isEmpty } }
    /// Everything, including an empty placeholder being recorded.
    func editableCombos(_ action: ShortcutAction) -> [KeyCombo] { bindings[action] ?? [] }
    func primary(_ action: ShortcutAction) -> KeyCombo? { combos(action).first }

    /// Glyphs of the first binding, for hints ("Hold fn to talk").
    func glyphs(_ action: ShortcutAction) -> [String] { primary(action)?.glyphs ?? [] }

    /// Which other action already uses this combo, if any.
    func conflict(for combo: KeyCombo, excluding action: ShortcutAction) -> ShortcutAction? {
        for (a, list) in bindings where a != action && list.contains(combo) { return a }
        return nil
    }
}

/// Human names for key codes, using the active keyboard layout for printable keys.
enum KeyNames {
    private static let special: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_Escape: "esc", kVK_Delete: "Delete",
        kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down", kVK_CapsLock: "Caps Lock",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15",
        kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_ANSI_KeypadEnter: "Enter",
    ]

    static func name(for keyCode: UInt16) -> String {
        if let s = special[Int(keyCode)] { return s }
        return translate(keyCode)?.uppercased() ?? "Key \(keyCode)"
    }

    private static func translate(_ keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String? in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var dead: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars)
            guard status == noErr, length > 0 else { return nil }
            let s = String(utf16CodeUnits: chars, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
            return s.isEmpty ? nil : s
        }
    }
}
