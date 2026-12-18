import AppKit
import ApplicationServices
import AVFoundation
import SottoKit
import SottoUI
import Speech

/// Microphone, speech recognition and Accessibility status, and the System Settings deep links.
@MainActor
enum Permissions {
    static var microphone: AppModel.Permission {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .allowed
        case .notDetermined: .notRequested
        default: .waiting
        }
    }

    static func accessibility(requested: Bool) -> AppModel.Permission {
        if AXIsProcessTrusted() { return .allowed }
        return requested ? .waiting : .notRequested
    }

    static var speech: AppModel.Permission {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: .allowed
        case .notDetermined: .notRequested
        default: .waiting
        }
    }

    /// The handler runs on an arbitrary queue, so it must not inherit the main actor: `@Sendable` keeps
    /// Swift 6 from asserting isolation when Speech calls it back.
    static func requestSpeech() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            SFSpeechRecognizer.requestAuthorization { @Sendable _ in done.resume() }
        }
    }

    static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    /// Shows the system prompt that offers to open Accessibility settings.
    static func requestAccessibility() {
        // "AXTrustedCheckOptionPrompt" is the value of kAXTrustedCheckOptionPrompt, a C global that Swift 6
        // can't read from concurrent code.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Removes this app's Accessibility entry, which macOS keeps for the signature that was granted (an earlier
    /// build's, for ad hoc signed builds), then asks again so a fresh entry for this build appears in the list.
    static func resetAccessibility() async {
        let id = Bundle.main.bundleIdentifier ?? "app.sotto.mac"
        // tccutil off the main thread: the window keeps drawing while it runs.
        await Task.detached {
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            reset.arguments = ["reset", "Accessibility", id]
            try? reset.run()
            reset.waitUntilExit()
        }.value
        requestAccessibility()
        open(.accessibility)
    }

    /// Quits and opens this copy of Sotto again: the fallback when System Settings shows Accessibility on but this
    /// process still isn't trusted. A shell outlives the quit, waits half a second and opens the bundle.
    static func relaunch() {
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = Relaunch.arguments(bundlePath: Bundle.main.bundleURL.path,
                                                pid: ProcessInfo.processInfo.processIdentifier)
        try? relaunch.run()
        NSApp.terminate(nil)
    }

    enum Pane: String {
        case accessibility = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case microphone = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case speech = "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
        case sound = "x-apple.systempreferences:com.apple.Sound-Settings.extension"
    }

    static func open(_ pane: Pane) {
        if let url = URL(string: pane.rawValue) { NSWorkspace.shared.open(url) }
    }
}
