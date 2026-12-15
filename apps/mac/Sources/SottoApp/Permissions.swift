import AppKit
import ApplicationServices
import AVFoundation
import SottoUI

/// Microphone and Accessibility status, and the System Settings deep links.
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

    static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    /// Shows the system prompt that offers to open Accessibility settings.
    static func requestAccessibility() {
        // "AXTrustedCheckOptionPrompt" is the value of kAXTrustedCheckOptionPrompt, a C global that Swift 6
        // can't read from concurrent code.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    enum Pane: String {
        case accessibility = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case microphone = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case sound = "x-apple.systempreferences:com.apple.Sound-Settings.extension"
    }

    static func open(_ pane: Pane) {
        if let url = URL(string: pane.rawValue) { NSWorkspace.shared.open(url) }
    }
}
