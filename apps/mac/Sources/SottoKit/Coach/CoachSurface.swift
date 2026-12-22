import Foundation

/// Where the prompt coach may read what the user types: the input of an AI agent Sotto already recognises (a
/// desktop agent or chat app, an editor's chat panel, an agent's web page), and nowhere else. It never looks at a
/// secure field, a code editor, a terminal, or an app the user told Sotto to dictate into.
///
/// Terminals are out on purpose. Their Accessibility value is the whole screen (scrollback, the agent's output and
/// its box-drawn input line together) in Terminal and iTerm2, little or nothing in Ghostty, Alacritty, kitty and
/// WezTerm, and nothing in Warp; and a CLI agent's input line can't be replaced through Accessibility, only by
/// typing at it. Neither the read nor the swap would be reliable, so the coach doesn't offer either.
public enum CoachSurface {
    /// The focused element, as Accessibility describes it.
    public struct Field: Sendable, Equatable {
        public var role: String?
        public var subrole: String?
        /// Inside an `AXWebArea`: a web page, or an Electron app's window.
        public var inWebArea: Bool

        public init(role: String?, subrole: String? = nil, inWebArea: Bool = false) {
            self.role = role
            self.subrole = subrole
            self.inWebArea = inWebArea
        }
    }

    /// Why a field isn't watched. Only for tests and the log: nothing about it is shown.
    public enum Skip: Sendable, Equatable {
        /// A password field.
        case secure
        /// Not a text input (a button, a list, the window).
        case notText
        /// An app or page with no agent on the other end.
        case notAgent
        /// A terminal, or an editor's integrated terminal (see above).
        case terminal
        /// An editor's code, not its chat.
        case code
        /// The browser's own address or search field, not the page.
        case browserChrome
        /// The user's rule for this app is "Always dictate".
        case dictateRule
    }

    public enum Verdict: Sendable, Equatable {
        /// Read it, and write suggestions for this target.
        case watch(Target)
        case skip(Skip)
    }

    /// Roles that take typed prose. Chromium and WebKit report a `contenteditable` composer (ProseMirror, Lexical) as
    /// `AXTextArea`; native composers are `AXTextArea` or `AXTextField`.
    public static let textRoles: Set<String> = ["AXTextArea", "AXTextField"]
    public static let secureMarker = "AXSecureTextField"

    /// - Parameters:
    ///   - bundleId: the frontmost app.
    ///   - focus: in an editor or agent app, what had focus (its chat, code or terminal).
    ///   - page: in a browser, the focused tab.
    ///   - override: the user's routing rule for this app. "Always prompt" doesn't make an app an agent: the coach
    ///     only watches surfaces Sotto recognises.
    public static func judge(bundleId: String?, focus: EditorFocus, page: BrowserPage?, field: Field,
                             override: RouteOverride? = nil) -> Verdict {
        // Checked first, so nothing below can ever let a password field through.
        if field.role == secureMarker || field.subrole == secureMarker { return .skip(.secure) }
        guard let role = field.role, textRoles.contains(role) else { return .skip(.notText) }
        if override == .alwaysDictate { return .skip(.dictateRule) }
        switch AppCatalog.kind(bundleId: bundleId) {
        case .terminal:
            return .skip(.terminal)
        case .editor(let editor):
            switch focus {
            case .chat: return .watch(editor.target)
            case .terminal: return .skip(.terminal)
            // Unlike speech, typing in an unlabelled editor field is more likely code than a prompt.
            case .codeEditor, .unknown: return .skip(.code)
            }
        case .agentApp(let entry):
            switch focus {
            case .terminal: return .skip(.terminal)
            case .codeEditor: return .skip(.code)
            case .chat, .unknown: return .watch(entry.target)
            }
        case .browser:
            guard field.inWebArea else { return .skip(.browserChrome) }
            guard let entry = page.flatMap(TargetCatalog.web) else { return .skip(.notAgent) }
            return .watch(entry.target)
        case .other:
            return .skip(.notAgent)
        }
    }

    /// Whether a keystroke in this app could be in a watched field, from its bundle id alone: no Accessibility
    /// call, so the typing-pause timer only runs where the coach could ever look.
    public static func mightWatch(bundleId: String?) -> Bool {
        switch AppCatalog.kind(bundleId: bundleId) {
        case .editor, .agentApp, .browser: true
        case .terminal, .other: false
        }
    }
}

/// How the coach puts its prompt into the field, in order of preference.
public enum SwapStrategy: Sendable, Equatable {
    /// Set the field's `AXValue`. Native text views apply it like an edit and tell their app.
    case setValue
    /// Select everything in the field and paste, the user's clipboard put back after. Web pages and Electron
    /// apps keep the composer's text in their own state (React, ProseMirror) and only hear real input events: a
    /// value set through Accessibility shows, but the app would send the old text.
    case selectAllAndPaste

    /// What to try. A web area always pastes; a native field whose value is settable tries that first and pastes
    /// if the value didn't take.
    public static func plan(settable: Bool, inWebArea: Bool) -> [SwapStrategy] {
        inWebArea || !settable ? [.selectAllAndPaste] : [.setValue, .selectAllAndPaste]
    }
}

/// Whether a swap landed, from the field's value read back. Rich-text composers rewrite whitespace (a newline
/// becomes a paragraph, trailing space goes), so both sides are compared by their words.
public enum SwapCheck {
    public static func landed(expected: String, actual: String?) -> Bool {
        guard let actual else { return false }
        let want = TextHash.normalized(expected), got = TextHash.normalized(actual)
        guard !want.isEmpty else { return got.isEmpty }
        return got == want
    }
}

/// A stable FNV-1a hash of a prompt's words, whitespace collapsed: the same text typed twice is the same text
/// whatever its spacing, and the coach keeps the number, never the words.
public struct TextHash: Hashable, Sendable, CustomStringConvertible {
    public let value: UInt64

    public init(_ text: String) {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in Self.normalized(text).utf8 {
            h ^= UInt64(byte)
            h = h &* 0x0000_0100_0000_01b3
        }
        value = h
    }

    /// Words separated by single spaces.
    public static func normalized(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    public static func words(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).filter { $0.contains { $0.isLetter || $0.isNumber } }.count
    }

    public var description: String { String(value, radix: 16) }
}
