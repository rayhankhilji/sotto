import AppKit
import ApplicationServices
import SottoKit

/// Captures the situation at key-down: the frontmost app, what has focus in it, and for terminals which
/// tab is focused, what runs there and its working directory. Reads only; never reads secure text fields.
@MainActor
enum ContextProbe {
    struct Capture {
        var situation: Situation
        var app: NSRunningApplication?
        /// The focused window's frame in Cocoa screen coordinates, for placing the overlay on its screen.
        var windowFrame: CGRect?
    }

    static func capture() -> Capture {
        let app = NSWorkspace.shared.frontmostApplication
        let bundleId = app?.bundleIdentifier
        let name = app?.localizedName
        let pid = app?.processIdentifier ?? 0
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.25)
        let window = element(axApp, "AXFocusedWindow")
        let title = window.flatMap { string($0, "AXTitle") }
        let frame = window.flatMap(frameOf)

        var terminalAgent: AgentKind?
        var cwd: String?
        var focus = EditorFocus.unknown
        switch AppCatalog.kind(bundleId: bundleId) {
        case .terminal:
            (terminalAgent, cwd) = terminal(appPid: pid, windowTitle: title)
        case .editor:
            focus = EditorFocus.classify(labels: focusLabels(axApp))
            // The editor's terminals tell us the repo even when the chat or code has focus.
            (terminalAgent, cwd) = terminal(appPid: pid, windowTitle: title)
            if focus != .terminal { terminalAgent = nil }
        case .agentApp, .other:
            break
        }
        let situation = Situation.resolve(bundleId: bundleId, name: name, terminalAgent: terminalAgent, cwd: cwd, focus: focus)
        return Capture(situation: situation, app: app, windowFrame: frame)
    }

    /// The focused session's agent and cwd under a terminal (or an editor's integrated terminal).
    private static func terminal(appPid: Int32, windowTitle: String?) -> (AgentKind?, String?) {
        let sessions = TerminalResolver.sessions(appPid: appPid, processes: ProcessTable.snapshot())
        guard !sessions.isEmpty else { return (nil, nil) }
        var cwds: [Int32: String] = [:]
        for s in sessions { cwds[s.foreground.pid] = ProcessTable.cwd(pid: s.foreground.pid) }
        let lastInput = ProcessTable.lastInput(ttys: sessions.map(\.tty))
        guard let focused = TerminalResolver.focused(sessions, lastInput: lastInput, windowTitle: windowTitle, cwds: cwds) else {
            return (nil, nil)
        }
        return (focused.agent, cwds[focused.foreground.pid])
    }

    /// Labels of the focused element and a few ancestors: Electron editors expose aria-labels here.
    private static func focusLabels(_ axApp: AXUIElement) -> [String?] {
        guard var node = element(axApp, "AXFocusedUIElement") else { return [] }
        if string(node, "AXSubrole") == "AXSecureTextField" { return [] }
        var labels: [String?] = []
        for _ in 0..<4 {
            labels += ["AXDescription", "AXTitle", "AXPlaceholderValue", "AXRoleDescription", "AXHelp"].map { string(node, $0) }
            guard let parent = element(node, "AXParent") else { break }
            node = parent
        }
        return labels
    }

    /// Whether the frontmost app has a focused element that accepts text, for "Couldn't type into …".
    static func hasFocusedTextTarget(pid: Int32) -> Bool {
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.25)
        guard let focused = element(axApp, "AXFocusedUIElement") else { return false }
        // Terminals and editors expose text areas; web views expose AXTextField / AXTextArea / AXComboBox,
        // and contenteditable regions report AXGroup with an editable value. Be generous: anything focused
        // that isn't a plain button counts.
        let role = string(focused, "AXRole") ?? ""
        return !["AXButton", "AXMenuItem", "AXMenuBarItem", "AXImage", "AXWindow", "AXApplication"].contains(role)
    }

    // MARK: AX helpers (attribute names as strings: the kAX… constants are C globals, not Sendable in Swift 6)

    static func element(_ el: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attribute as CFString, &value) == .success, let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        // Type checked above.
        return (value as! AXUIElement)
    }

    static func string(_ el: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func frameOf(_ window: AXUIElement) -> CGRect? {
        var pos: CFTypeRef?
        var size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, "AXPosition" as CFString, &pos) == .success,
              AXUIElementCopyAttributeValue(window, "AXSize" as CFString, &size) == .success,
              let pos, let size, CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        // Type IDs checked above.
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        // AX uses a top-left origin on the primary screen; Cocoa uses bottom-left.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: origin.x, y: primaryHeight - origin.y - extent.height, width: extent.width, height: extent.height)
    }
}
