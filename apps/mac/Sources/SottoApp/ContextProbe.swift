import AppKit
import ApplicationServices
import SottoKit

/// Captures the situation at key-down: the frontmost app, what has focus in it, for terminals which tab is
/// focused, what runs there and its working directory, and for browsers which page the focused tab shows.
/// Reads only; never reads secure text fields.
@MainActor
enum ContextProbe {
    struct Capture {
        var situation: Situation
        var app: NSRunningApplication?
        /// Where the text will go, for placing the pill beside it.
        var anchor: Anchor
        /// In a browser whose page Accessibility couldn't name: what's needed to ask the browser and route again.
        var browser: BrowserLookup?
    }

    /// A browser press to finish off the main thread (`BrowserPageProbe`): ask for the tab's address, then
    /// resolve the situation again with it.
    struct BrowserLookup {
        var evidence: BrowserPageProbe.Evidence
        var bundleId: String
        var name: String?
        var title: String?
        var override: RouteOverride?
        var promptAgent: AgentKind

        func situation(for page: BrowserPage) -> Situation {
            Situation.resolve(bundleId: bundleId, name: name, terminal: nil, cwd: nil, focus: .unknown, page: page,
                              override: override, promptAgent: promptAgent)
        }
    }

    /// Frames in Cocoa screen coordinates; any of them may be missing (many terminals expose no caret).
    struct Anchor {
        var caret: CGRect?
        var focused: CGRect?
        var window: CGRect?
    }

    /// - Parameters:
    ///   - overrides: Settings' per-app routing, by bundle id.
    ///   - promptAgent: the agent "Always prompt" compiles for where no agent is detected.
    static func capture(overrides: [String: RouteOverride] = [:], promptAgent: AgentKind = .claudeCode) -> Capture {
        let app = NSWorkspace.shared.frontmostApplication
        let bundleId = app?.bundleIdentifier
        let name = app?.localizedName
        let pid = app?.processIdentifier ?? 0
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.25)
        let window = element(axApp, "AXFocusedWindow")
        let title = window.flatMap { string($0, "AXTitle") }
        let frame = window.flatMap(frameOf)
        let focused = element(axApp, "AXFocusedUIElement")
        let isSecure = focused.flatMap { string($0, "AXSubrole") } == "AXSecureTextField"

        var terminalTarget: TargetCatalog.Entry?
        var cwd: String?
        var focus = EditorFocus.unknown
        var page: BrowserPage?
        var browser: BrowserLookup?
        switch AppCatalog.kind(bundleId: bundleId) {
        case .terminal:
            (terminalTarget, cwd) = terminal(appPid: pid, bundleId: bundleId, windowTitle: title)
        case .editor:
            focus = EditorFocus.classify(labels: focusLabels(axApp))
            // The editor's terminals tell us the repo even when the chat or code has focus.
            (terminalTarget, cwd) = terminal(appPid: pid, bundleId: bundleId, windowTitle: title)
            if focus != .terminal { terminalTarget = nil }
        case .browser:
            let evidence: BrowserPageProbe.Evidence = isSecure ? .secure : focused.map(pageEvidence) ?? .noWebArea(focusedRole: nil)
            if case .url(let url) = evidence {
                page = BrowserPage(url: url, title: title)
            } else {
                page = BrowserPage(url: nil, title: title)
                if let bundleId, BrowserPageProbe.steps(evidence: evidence, bundleId: bundleId).contains(.appleEvents) {
                    browser = BrowserLookup(evidence: evidence, bundleId: bundleId, name: name, title: title,
                                            override: overrides[bundleId], promptAgent: promptAgent)
                }
            }
        case .agentApp:
            // Agent apps with code views or terminals of their own (paradev runs CLI agents in terminals): the
            // composer's model picker is read only when the focus isn't code or a terminal.
            focus = EditorFocus.classify(labels: focusLabels(axApp))
        case .other:
            break
        }
        let situation = Situation.resolve(bundleId: bundleId, name: name, terminal: terminalTarget, cwd: cwd, focus: focus,
                                          page: page, windowTitle: title, override: bundleId.flatMap { overrides[$0] }, promptAgent: promptAgent)
        let anchor = Anchor(caret: isSecure ? nil : focused.flatMap(caretRect), focused: focused.flatMap(frameOf), window: frame)
        return Capture(situation: situation, app: app, anchor: anchor, browser: browser)
    }

    /// The focused session's harness and cwd under a terminal (or an editor's integrated terminal).
    private static func terminal(appPid: Int32, bundleId: String?, windowTitle: String?) -> (TargetCatalog.Entry?, String?) {
        let processes = ProcessTable.snapshot()
        let roots = TerminalResolver.hostRoots(bundleId: bundleId, processes: processes)
        let sessions = TerminalResolver.sessions(appPid: appPid, hostRoots: roots, processes: processes)
        guard !sessions.isEmpty else { return (nil, nil) }
        var cwds: [Int32: String] = [:]
        for s in sessions { cwds[s.foreground.pid] = ProcessTable.cwd(pid: s.foreground.pid) }
        let lastInput = ProcessTable.lastInput(ttys: sessions.map(\.tty))
        guard let focused = TerminalResolver.focused(sessions, lastInput: lastInput, windowTitle: windowTitle, cwds: cwds) else {
            return (nil, nil)
        }
        return (focused.target, cwds[focused.foreground.pid])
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

    /// The address of the page holding the focused element: the `AXURL` of its `AXWebArea` ancestor (Safari and
    /// Firefox always expose one; Chromium once `BrowserAccess` has asked it to build its tree). Without a web
    /// area, the focused role tells the browser's own chrome (the address bar) from a tree not built yet.
    private static func pageEvidence(_ focused: AXUIElement) -> BrowserPageProbe.Evidence {
        var node = focused
        for _ in 0..<40 {
            if string(node, "AXRole") == "AXWebArea" {
                var value: CFTypeRef?
                guard AXUIElementCopyAttributeValue(node, "AXURL" as CFString, &value) == .success,
                      let url = (value as? URL)?.absoluteString ?? (value as? String), !url.isEmpty else { return .webArea }
                return .url(url)
            }
            guard let parent = element(node, "AXParent") else { break }
            node = parent
        }
        return .noWebArea(focusedRole: string(focused, "AXRole"))
    }

    /// Whether the frontmost app's focused element may take a paste, for "Couldn't type into …".
    static func hasFocusedTextTarget(pid: Int32) -> Bool {
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.25)
        return TextTarget.accepts(focusedRole: element(axApp, "AXFocusedUIElement").flatMap { string($0, "AXRole") })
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

    /// The insertion point: the bounds of the selected range (`AXBoundsForRange` on `AXSelectedTextRange`).
    private static func caretRect(_ el: AXUIElement) -> CGRect? {
        var range: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, "AXSelectedTextRange" as CFString, &range) == .success, let range,
              CFGetTypeID(range) == AXValueGetTypeID() else { return nil }
        var bounds: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(el, "AXBoundsForRange" as CFString, range, &bounds) == .success, let bounds,
              CFGetTypeID(bounds) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        // Type ID checked above.
        guard AXValueGetValue(bounds as! AXValue, .cgRect, &rect), rect.height > 0 else { return nil }
        return OverlayPlacement.cocoa(fromAX: rect, primaryHeight: Double(NSScreen.screens.first?.frame.height ?? 0))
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
        guard extent.width > 0, extent.height > 0 else { return nil }
        return OverlayPlacement.cocoa(fromAX: CGRect(origin: origin, size: extent), primaryHeight: Double(NSScreen.screens.first?.frame.height ?? 0))
    }
}
