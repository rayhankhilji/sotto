import AppKit
import ApplicationServices
import SottoKit

/// Puts text at the cursor of the app that was frontmost before the user spoke: pasteboard + ⌘V, then the
/// user's clipboard is put back. ⌘Return also presses Return to send.
@MainActor
final class Inserter {
    enum Failure: Error { case noAccessibility, noTextTarget }

    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    func insert(_ text: String, into app: NSRunningApplication?, submit: Bool) async throws {
        guard AXIsProcessTrusted() else { throw Failure.noAccessibility }
        if let app, !app.isActive {
            _ = app.activate(options: [])
            try? await Task.sleep(for: .milliseconds(120))
        } else {
            // The overlay has just given up key (relinquishKey); let the window server move keyboard focus
            // back to the target's window before ⌘V is routed.
            try? await Task.sleep(for: .milliseconds(50))
        }
        if let pid = app?.processIdentifier, !ContextProbe.hasFocusedTextTarget(pid: pid) { throw Failure.noTextTarget }

        guard submit else { return await Self.paste(text) }
        await Self.paste(text) {
            try? await Task.sleep(for: .milliseconds(150))
            Self.post(key: 36, flags: []) // Return
        }
    }

    /// Pastes `text` where the keyboard focus is, ⌘A first with `selectingAll`, then puts the user's clipboard back
    /// unless something else has written to it since. `then` runs after ⌘V, before the wait (⌘Return's Return).
    static func paste(_ text: String, selectingAll: Bool = false, then: (@MainActor () async -> Void)? = nil) async {
        let pasteboard = NSPasteboard.general
        let saved = Self.save(pasteboard)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        // Clipboard managers skip transient items, so the prompt doesn't pollute their history.
        pasteboard.setData(Data(), forType: Self.transient)
        let ours = pasteboard.changeCount

        if selectingAll {
            Self.post(key: 0, flags: .maskCommand) // A
            try? await Task.sleep(for: .milliseconds(40))
        }
        Self.post(key: 9, flags: .maskCommand) // V
        await then?()
        // Give the target time to read the pasteboard, then restore the user's clipboard unless something
        // else has written to it since.
        try? await Task.sleep(for: .milliseconds(400))
        if pasteboard.changeCount == ours { Self.restore(saved, to: pasteboard) }
    }

    static func copy(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Stamped on every key event Sotto posts (`eventSourceUserData`), so its own event tap can tell them from the
    /// user's typing: a ⌘V Sotto sends is not a keystroke for the prompt coach.
    nonisolated static let marker: Int64 = 0x5077_0000

    private static func post(key: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { continue }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            event.post(tap: .cghidEventTap)
        }
    }

    private static func save(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            var types: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { types[type] = data }
            }
            return types
        }
    }

    private static func restore(_ saved: [[NSPasteboard.PasteboardType: Data]], to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !saved.isEmpty else { return }
        let items = saved.map { types -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: type) }
            return item
        }
        pasteboard.writeObjects(items)
    }
}
