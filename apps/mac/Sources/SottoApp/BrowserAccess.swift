import AppKit
import ApplicationServices
import SottoKit

/// Makes Chromium browsers and Electron apps build their accessibility trees, so the focused tab's address and
/// the editor's widgets can be read (`BrowserPageProbe.accessibilityAttributes`). Each app is asked once per
/// process, when it first comes to the front. `AXEnhancedUserInterface` is turned back off when Sotto quits,
/// since some apps skip window animations while it's on.
@MainActor
final class BrowserAccess {
    private var asked: Set<pid_t> = []
    /// Processes where Sotto turned on `AXEnhancedUserInterface`, to turn it off again.
    private var enhanced: Set<pid_t> = []
    private var observer: NSObjectProtocol?

    func start() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier
            let bundleId = app?.bundleIdentifier
            MainActor.assumeIsolated { if let pid { self?.prepare(pid: pid, bundleId: bundleId) } }
        }
        if let app = NSWorkspace.shared.frontmostApplication { prepare(pid: app.processIdentifier, bundleId: app.bundleIdentifier) }
    }

    /// Sets the attributes for this app once. Needs Accessibility; without it nothing is set and it tries again
    /// on the next activation.
    func prepare(pid: pid_t, bundleId: String?) {
        let attributes = BrowserPageProbe.accessibilityAttributes(bundleId: bundleId)
        guard !attributes.isEmpty, !asked.contains(pid), AXIsProcessTrusted() else { return }
        asked.insert(pid)
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.25)
        for attribute in attributes {
            let result = AXUIElementSetAttributeValue(element, attribute as CFString, kCFBooleanTrue)
            if result == .success, attribute == "AXEnhancedUserInterface" { enhanced.insert(pid) }
        }
    }

    /// Turns `AXEnhancedUserInterface` back off in the apps still running.
    func reset() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        for pid in enhanced where NSRunningApplication(processIdentifier: pid) != nil {
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element, 0.25)
            AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
        }
        enhanced.removeAll()
    }
}

/// Asks a browser for its active tab's address with AppleScript. Scripts run one at a time on their own queue
/// (NSAppleScript isn't safe to use from several threads at once); a press that finds the queue busy gets no
/// answer rather than waiting. macOS asks the user once per browser, on the first press there; until they
/// allow it the script fails and the window title decides.
final class AppleEventsURLAsker: BrowserURLAsking, @unchecked Sendable {
    private let queue = DispatchQueue(label: "Sotto.AppleEvents", qos: .userInitiated)
    private let lock = NSLock()
    private var busy = false
    /// Compiled once per script; touched only on `queue`.
    private var compiled: [String: NSAppleScript] = [:]

    func activeTabURL(bundleId: String, script: String) async -> String? {
        let claimed = lock.withLock { () -> Bool in
            if busy { return false }
            busy = true
            return true
        }
        guard claimed else { return nil }
        return await withCheckedContinuation { continuation in
            queue.async {
                let answer = self.run(script)
                self.lock.withLock { self.busy = false }
                continuation.resume(returning: answer)
            }
        }
    }

    private func run(_ source: String) -> String? {
        let script = compiled[source] ?? NSAppleScript(source: source)
        guard let script else { return nil }
        compiled[source] = script
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        guard error == nil else { return nil }
        return result.stringValue
    }
}
