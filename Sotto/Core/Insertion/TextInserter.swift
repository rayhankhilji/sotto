import AppKit
import ApplicationServices

/// Puts text into whatever app is focused: copies to the pasteboard, sends ⌘V, then restores the
/// user's previous clipboard so Sotto never clobbers it.
@MainActor
enum TextInserter {
    /// Pastes immediately and returns; the previous clipboard comes back a moment later in the background.
    static func insert(_ text: String) {
        guard !text.isEmpty else { return }
        let pb = NSPasteboard.general
        let saved = snapshot(pb)

        pb.clearContents()
        pb.setString(text, forType: .string)
        // Mark as transient so clipboard managers skip it.
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        let changeCount = pb.changeCount

        postKey(9, flags: .maskCommand) // V

        // Give the target app time to read the pasteboard before restoring.
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if pb.changeCount == changeCount { restore(saved, to: pb) }
        }
    }

    /// Copies the current selection via ⌘C (fallback when the AX API can't read it).
    static func copySelection() async -> String? {
        let pb = NSPasteboard.general
        let saved = snapshot(pb)
        let before = pb.changeCount
        postKey(8, flags: .maskCommand) // C
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(25))
            if pb.changeCount != before { break }
        }
        let text = pb.changeCount != before ? pb.string(forType: .string) : nil
        restore(saved, to: pb)
        return text
    }

    private static func postKey(_ code: CGKeyCode, flags: CGEventFlags) {
        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private typealias Snapshot = [[NSPasteboard.PasteboardType: Data]]

    private static func snapshot(_ pb: NSPasteboard) -> Snapshot {
        (pb.pasteboardItems ?? []).map { item in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types { if let d = item.data(forType: type) { dict[type] = d } }
            return dict
        }
    }

    private static func restore(_ snap: Snapshot, to pb: NSPasteboard) {
        pb.clearContents()
        guard !snap.isEmpty else { return }
        let items = snap.map { dict -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in dict { item.setData(data, forType: type) }
            return item
        }
        pb.writeObjects(items)
    }
}

/// Reads the focused element's selected text through Accessibility.
enum SelectionReader {
    @MainActor
    static func selectedText() async -> String? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        if AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
           let element = focused {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(element as! AXUIElement, kAXSelectedTextAttribute as CFString, &value) == .success,
               let text = value as? String, !text.isEmpty {
                return text
            }
        }
        return await TextInserter.copySelection()
    }
}

/// Frontmost app → style category.
struct ActiveAppContext {
    let name: String?
    let bundleID: String?

    static var current: ActiveAppContext {
        let app = NSWorkspace.shared.frontmostApplication
        return ActiveAppContext(name: app?.localizedName, bundleID: app?.bundleIdentifier)
    }

    var category: StyleCategory {
        guard let id = bundleID?.lowercased() else { return .other }
        let personal = ["com.apple.mobilesms", "net.whatsapp.whatsapp", "desktop.whatsapp", "ru.keepcoder.telegram",
                        "org.telegram.desktop", "org.whispersystems.signal-desktop", "com.facebook.archon", "com.apple.ichat"]
        let work = ["com.tinyspeck.slackmacgap", "com.microsoft.teams", "com.microsoft.teams2", "com.hnc.discord",
                    "com.linear", "com.figma.desktop", "notion.id", "com.atlassian.trello"]
        let email = ["com.apple.mail", "com.microsoft.outlook", "com.superhuman.electron", "com.readdle.smartemail-mac",
                     "com.readdle.spark", "com.airmail", "com.mimestream.mimestream", "com.google.gmail"]
        if personal.contains(where: id.hasPrefix) { return .personal }
        if work.contains(where: id.hasPrefix) { return .work }
        if email.contains(where: id.hasPrefix) { return .email }
        return .other
    }
}
