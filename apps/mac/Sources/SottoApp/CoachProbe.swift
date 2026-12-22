import AppKit
import ApplicationServices
import SottoKit

/// The prompt coach's reads and writes through Accessibility: what the focused agent input holds after a typing
/// pause, whether focus is still there, and putting the suggestion in it. It reads only the focused element of the
/// frontmost app, only where `CoachSurface` says it's an agent's input, and never a secure field's value. Nothing
/// here keeps or logs the text.
@MainActor
enum CoachProbe {
    /// The field a suggestion is for.
    struct Field {
        var element: AXUIElement
        var pid: pid_t
        var bundleId: String?
        var text: String
        /// Its `AXValue` can be set (a native text view).
        var settable: Bool
        var inWebArea: Bool
        /// Its frame, Cocoa screen coordinates: picks the screen the coach shows on.
        var frame: CGRect?
        /// The target `CoachSurface` judged it to be.
        var target: Target
    }

    /// The focused field of the frontmost app, read if it's a watched agent input; nil otherwise.
    static func read(overrides: [String: RouteOverride]) -> Field? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
        let bundleId = app.bundleIdentifier
        guard CoachSurface.mightWatch(bundleId: bundleId) else { return nil }
        let pid = app.processIdentifier
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.25)
        guard let focused = ContextProbe.element(axApp, "AXFocusedUIElement") else { return nil }
        let role = ContextProbe.string(focused, "AXRole")
        let subrole = ContextProbe.string(focused, "AXSubrole")
        // Judged before anything else is read: a password field's value is never asked for.
        if role == CoachSurface.secureMarker || subrole == CoachSurface.secureMarker { return nil }
        let web = webArea(of: focused)
        var focus = EditorFocus.unknown
        var page: BrowserPage?
        switch AppCatalog.kind(bundleId: bundleId) {
        case .editor, .agentApp:
            focus = EditorFocus.classify(labels: ContextProbe.focusLabels(axApp))
        case .browser:
            let title = ContextProbe.element(axApp, "AXFocusedWindow").flatMap { ContextProbe.string($0, "AXTitle") }
            if let url = web?.url { page = BrowserPage(url: url, title: title) }
        case .terminal, .other:
            return nil
        }
        let field = CoachSurface.Field(role: role, subrole: subrole, inWebArea: web != nil)
        guard case .watch(let target) = CoachSurface.judge(bundleId: bundleId, focus: focus, page: page, field: field,
                                                          override: bundleId.flatMap { overrides[$0] }) else { return nil }
        guard let text = ContextProbe.string(focused, "AXValue") else { return nil }
        var settable = DarwinBoolean(false)
        let canSet = AXUIElementIsAttributeSettable(focused, "AXValue" as CFString, &settable) == .success && settable.boolValue
        return Field(element: focused, pid: pid, bundleId: bundleId, text: text, settable: canSet, inWebArea: web != nil,
                     frame: ContextProbe.frameOf(focused), target: target)
    }

    /// Whether `field` still has the keyboard focus: its app frontmost and it the app's focused element.
    static func isFocused(_ field: Field) -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == field.pid else { return false }
        let axApp = AXUIElementCreateApplication(field.pid)
        AXUIElementSetMessagingTimeout(axApp, 0.1)
        guard let focused = ContextProbe.element(axApp, "AXFocusedUIElement") else { return false }
        return CFEqual(focused, field.element)
    }

    /// Puts `text` in `field` (`SwapStrategy.plan`): sets its value where that's safe, else selects all and pastes,
    /// and reads the field back each time. Returns the strategy that landed, or nil when none could be confirmed.
    static func swap(_ field: Field, to text: String) async -> SwapStrategy? {
        for strategy in SwapStrategy.plan(settable: field.settable, inWebArea: field.inWebArea) {
            // The user may have clicked away while the panel showed the check; never paste into another field.
            guard isFocused(field) else { return nil }
            switch strategy {
            case .setValue:
                guard AXUIElementSetAttributeValue(field.element, "AXValue" as CFString, text as CFString) == .success else { continue }
                try? await Task.sleep(for: .milliseconds(80))
            case .selectAllAndPaste:
                await Inserter.paste(text, selectingAll: true)
            }
            if SwapCheck.landed(expected: text, actual: ContextProbe.string(field.element, "AXValue")) { return strategy }
        }
        return nil
    }

    /// The `AXWebArea` holding `element`, and its address when it has one. Electron apps' windows are web areas
    /// too, with no address.
    private struct WebArea { var url: String? }

    private static func webArea(of element: AXUIElement) -> WebArea? {
        var node = element
        for _ in 0..<40 {
            if ContextProbe.string(node, "AXRole") == "AXWebArea" {
                var value: CFTypeRef?
                guard AXUIElementCopyAttributeValue(node, "AXURL" as CFString, &value) == .success else { return WebArea() }
                let url = (value as? URL)?.absoluteString ?? (value as? String)
                return WebArea(url: url?.isEmpty == false ? url : nil)
            }
            guard let parent = ContextProbe.element(node, "AXParent") else { break }
            node = parent
        }
        return nil
    }
}
