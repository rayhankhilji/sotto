import AppKit
import AVFoundation
import ApplicationServices
import Observation

/// Microphone + Accessibility permission state. Watches continuously until both are granted, so the
/// app reacts the moment you flip the switch in System Settings (no relaunch).
@MainActor @Observable
final class Permissions {
    private(set) var microphone: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    private(set) var accessibility: Bool = AXIsProcessTrusted()
    /// Set after the user went to System Settings but macOS still reports "not trusted" a while later:
    /// almost always a stale entry from an older build of Sotto. The UI then offers a one-click repair.
    private(set) var accessibilitySeemsStuck = false

    /// Called once each time Accessibility flips to granted.
    var onAccessibilityGranted: (() -> Void)?

    private var timer: Timer?
    private var askedAt: Date?
    private var observer: NSObjectProtocol?

    var allGranted: Bool { microphone == .authorized && accessibility }

    init() {
        // Posted by the system when the Accessibility list changes.
        observer = DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.accessibility.api"),
                                                                        object: nil, queue: .main) { _ in
            // The trust database updates a beat after the notification.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated { AppState.shared.permissions.refresh() }
            }
        }
        startWatching()
    }

    func refresh() {
        microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        let trusted = AXIsProcessTrusted()
        if trusted != accessibility {
            accessibility = trusted
            if trusted {
                accessibilitySeemsStuck = false
                onAccessibilityGranted?()
            }
        }
        if !trusted, let askedAt, Date().timeIntervalSince(askedAt) > 8 { accessibilitySeemsStuck = true }
        if allGranted { stopWatching() }
    }

    /// Polls once a second while anything is missing. Cheap (two syscalls).
    func startWatching() {
        guard timer == nil, !allGranted else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { AppState.shared.permissions.refresh() }
        }
    }

    func stopWatching() { timer?.invalidate(); timer = nil }

    // Back-compat with older call sites.
    func startPolling() { startWatching() }
    func stopPolling() {}

    func requestMicrophone() async {
        if microphone == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        } else if microphone != .authorized {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        }
        refresh()
        startWatching()
    }

    func requestAccessibility() {
        askedAt = askedAt ?? Date()
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        }
        refresh()
        startWatching()
    }

    /// Clears Sotto's Accessibility entry (a stale one is ignored by macOS after the app is rebuilt or
    /// moved), then asks again so a fresh, working entry is created.
    func repairAccessibility() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        p.arguments = ["reset", "Accessibility", id]
        try? p.run()
        p.waitUntilExit()
        accessibilitySeemsStuck = false
        askedAt = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            MainActor.assumeIsolated { AppState.shared.permissions.requestAccessibility() }
        }
    }

    private func open(_ s: String) {
        if let url = URL(string: s) { NSWorkspace.shared.open(url) }
    }
}
