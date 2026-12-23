import Foundation

/// Keyboard control of the overlay card (design/app/SPEC.md §1). The panel becomes key while a card is
/// up; its key monitor asks this for every key-down. A non-nil event is consumed and fed to the session;
/// nil lets the key through to SwiftUI (Tab focus, arrows, Space on a term, the editor).
public enum CardKeys {
    public enum Code {
        public static let returnKey: UInt16 = 36
        public static let keypadEnter: UInt16 = 76
        public static let escape: UInt16 = 53
        public static let e: UInt16 = 14
        public static let digits: [UInt16] = [18, 19, 20, 21] // 1 2 3 4
        public static let keypadDigits: [UInt16] = [83, 84, 85, 86]
    }

    private static let command: UInt64 = 0x0010_0000
    private static let shift: UInt64 = 0x0002_0000
    private static let control: UInt64 = 0x0004_0000
    private static let option: UInt64 = 0x0008_0000

    /// The target chips, in display order; ⌘1–⌘4 pick them.
    public static let targets: [AgentKind] = [.claudeCode, .codex, .cursor, .geminiCLI]

    /// - Parameter selection: the question option selected with the arrow keys, if any.
    public static func event(keyCode: UInt16, rawFlags: UInt64, phase: DictationSession.Phase,
                             selection: Int? = nil) -> DictationSession.Event? {
        let cmd = rawFlags & command != 0
        let isReturn = keyCode == Code.returnKey || keyCode == Code.keypadEnter
        // ⌥↵ inserts what was said: the cleaned transcript on a sheet, and on an error too.
        if isReturn, rawFlags & option != 0, rawFlags & control == 0 {
            switch phase {
            case .ready(let r) where !r.editing: return .insertSpoken(submit: cmd)
            case .failed(let f) where f.words != nil: return .recover(.insertAsSpoken)
            default: return nil
            }
        }
        // Leave other ⌃ and ⌥ shortcuts alone.
        guard rawFlags & (control | option) == 0 else { return nil }
        let digit = Code.digits.firstIndex(of: keyCode) ?? Code.keypadDigits.firstIndex(of: keyCode)

        switch phase {
        case .ready(let r):
            if r.editing { return nil } // the editor handles its own keys (⌘↩, Esc)
            if isReturn { return .insert(submit: cmd) }
            if cmd, let digit { return .retarget(targets[digit]) }
            if cmd || rawFlags & shift != 0 { return nil }
            switch keyCode {
            case Code.escape: return .cancel
            case Code.e: return r.retargeting == nil ? .edit : nil
            default: return nil
            }
        case .question(let a):
            if cmd { return nil }
            if keyCode == Code.escape { return .cancel }
            if isReturn, let selection, selection < a.question.options.count { return .answer(a.question.options[selection]) }
            guard let digit, digit < a.question.options.count else { return nil }
            return .answer(a.question.options[digit])
        case .failed(let f):
            if isReturn { return f.error.primary.map { .recover($0) } ?? .cancel }
            return keyCode == Code.escape && !cmd ? .cancel : nil
        case .transcribing, .compiling:
            return keyCode == Code.escape && !cmd ? .cancel : nil
        case .idle, .listening, .inserted, .cancelled:
            // Escape while listening is the talk-key gesture's job (the panel isn't key then).
            return nil
        }
    }
}
