import Foundation

/// Keyboard control of the overlay card, without taking focus from the app the user is in.
/// The app's event tap asks this for every key-down while a card is up; a non-nil event is
/// consumed (the key never reaches the terminal) and fed to the session.
public enum CardKeys {
    public enum Code {
        public static let returnKey: UInt16 = 36
        public static let keypadEnter: UInt16 = 76
        public static let escape: UInt16 = 53
        public static let tab: UInt16 = 48
        public static let e: UInt16 = 14
        public static let one: UInt16 = 18
        public static let two: UInt16 = 19
        public static let three: UInt16 = 20
        public static let keypadOne: UInt16 = 83
        public static let keypadTwo: UInt16 = 84
        public static let keypadThree: UInt16 = 85
    }

    private static let command: UInt64 = 0x0010_0000
    private static let shift: UInt64 = 0x0002_0000
    private static let control: UInt64 = 0x0004_0000
    private static let option: UInt64 = 0x0008_0000

    /// The target chips, in display order. Tab moves right, ⇧Tab left.
    public static let targets: [AgentKind] = [.claudeCode, .codex, .cursor, .geminiCLI]

    public static func event(keyCode: UInt16, rawFlags: UInt64, phase: DictationSession.Phase) -> DictationSession.Event? {
        // Leave ⌃ and ⌥ shortcuts to the user's apps.
        guard rawFlags & (control | option) == 0 else { return nil }
        let cmd = rawFlags & command != 0
        let isReturn = keyCode == Code.returnKey || keyCode == Code.keypadEnter

        switch phase {
        case .ready(let r):
            if r.editing { return nil } // the editor has focus and handles its own keys
            if isReturn { return .insert(submit: cmd) }
            if cmd { return nil }
            switch keyCode {
            case Code.escape: return .cancel
            case Code.e: return r.retargeting == nil ? .edit : nil
            case Code.tab:
                let i = targets.firstIndex(of: r.retargeting ?? r.target.agent) ?? 0
                let step = rawFlags & shift != 0 ? targets.count - 1 : 1
                return .retarget(targets[(i + step) % targets.count])
            default: return nil
            }
        case .question(let a):
            if cmd { return nil }
            if keyCode == Code.escape { return .cancel }
            let index: Int? = switch keyCode {
            case Code.one, Code.keypadOne: 0
            case Code.two, Code.keypadTwo: 1
            case Code.three, Code.keypadThree: 2
            default: nil
            }
            guard let index, index < a.question.options.count else { return nil }
            return .answer(a.question.options[index])
        case .failed(let f):
            if isReturn, f.transcript != nil { return .insert(submit: cmd) }
            return keyCode == Code.escape && !cmd ? .cancel : nil
        case .transcribing, .compiling:
            return keyCode == Code.escape && !cmd ? .cancel : nil
        case .idle, .listening, .inserted, .cancelled:
            // Escape while listening is the talk-key gesture's job.
            return nil
        }
    }
}
