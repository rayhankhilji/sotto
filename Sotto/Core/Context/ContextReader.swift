import AppKit
import ApplicationServices
import CoreAudio

/// What Sotto knows about where you're typing: the app, the text around the cursor, and the field
/// itself (so it can check later whether you corrected a word).
struct DictationContext: @unchecked Sendable {
    var appName: String?
    var bundleID: String?
    var windowTitle: String?
    /// Up to ~600 characters before the cursor, for spelling and continuity.
    var textBeforeCursor: String?
    var focusedElement: AXUIElement?

    var category: StyleCategory { ActiveAppContext(name: appName, bundleID: bundleID).category }

    var isDeveloperApp: Bool {
        guard let id = bundleID?.lowercased() else { return false }
        let dev = ["com.todesktop.230313mzl4w4u92", "com.microsoft.vscode", "com.apple.dt.xcode", "com.apple.terminal",
                   "com.googlecode.iterm2", "dev.warp.warp", "com.exafunction.windsurf", "com.jetbrains", "dev.zed.zed",
                   "com.sublimetext", "com.github.atom", "co.zeit.hyper", "net.kovidgoyal.kitty", "com.mitchellh.ghostty",
                   "com.anthropic.claudefordesktop"]
        return dev.contains(where: id.hasPrefix) || (appName?.lowercased().contains("cursor") ?? false)
    }

    var isTerminal: Bool {
        guard let id = bundleID?.lowercased() else { return false }
        return ["com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp", "net.kovidgoyal.kitty", "com.mitchellh.ghostty", "co.zeit.hyper"].contains(where: id.hasPrefix)
    }

    @MainActor
    static func capture() -> DictationContext {
        let app = NSWorkspace.shared.frontmostApplication
        return read(appName: app?.localizedName, bundleID: app?.bundleIdentifier, pid: app?.processIdentifier)
    }

    /// Accessibility reads, safe off the main thread. Each call gives up after 250 ms so a busy app can
    /// never stall dictation.
    nonisolated static func read(appName: String?, bundleID: String?, pid: pid_t?) -> DictationContext {
        var ctx = DictationContext(appName: appName, bundleID: bundleID)
        guard AXIsProcessTrusted() else { return ctx }
        if let pid {
            let axApp = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(axApp, 0.25)
            if let window: AXUIElement = axApp.attribute(kAXFocusedWindowAttribute) {
                ctx.windowTitle = window.attribute(kAXTitleAttribute)
            }
        }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.5)
        guard let focused: AXUIElement = system.attribute(kAXFocusedUIElementAttribute) else { return ctx }
        AXUIElementSetMessagingTimeout(focused, 0.25)
        ctx.focusedElement = focused
        // Never read secure fields.
        if let role: String = focused.attribute(kAXRoleAttribute), role == "AXSecureTextField" { return ctx }
        if let subrole: String = focused.attribute(kAXSubroleAttribute), subrole == "AXSecureTextField" { return ctx }

        guard let value: String = focused.attribute(kAXValueAttribute), !value.isEmpty else { return ctx }
        var cursor = value.utf16.count
        if let rangeValue: AXValue = focused.attribute(kAXSelectedTextRangeAttribute) {
            var range = CFRange()
            if AXValueGetValue(rangeValue, .cfRange, &range) { cursor = min(range.location, value.utf16.count) }
        }
        let utf16 = Array(value.utf16)
        let start = max(0, cursor - 600)
        ctx.textBeforeCursor = String(utf16CodeUnits: Array(utf16[start..<cursor]), count: cursor - start)
        return ctx
    }

    /// Current full text of the field we pasted into (used for auto-learning corrections).
    @MainActor
    func currentFieldText() -> String? {
        focusedElement?.attribute(kAXValueAttribute)
    }
}

extension AXUIElement {
    func attribute<T>(_ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success, let value else { return nil }
        if T.self == AXUIElement.self { return (value as! AXUIElement) as? T }
        if T.self == AXValue.self { return (value as! AXValue) as? T }
        return value as? T
    }
}

/// Learns spelling fixes: if you change a word Sotto just typed ("Shivon" → "Siobhan"), it's added to
/// your dictionary so it's right next time.
enum CorrectionLearner {
    struct Correction: Equatable { let heard: String; let fixed: String }

    static func corrections(inserted: String, fieldNow: String) -> [Correction] {
        let ins = words(inserted), now = words(fieldNow)
        guard ins.count >= 2, !now.isEmpty else { return [] }
        let nowSet = Set(now.map { $0.lowercased() })
        let insSet = Set(ins.map { $0.lowercased() })
        // The dictation must still be mostly present, otherwise the user replaced it wholesale.
        let kept = ins.filter { nowSet.contains($0.lowercased()) }.count
        guard Double(kept) / Double(ins.count) >= 0.6 else { return [] }

        var out: [Correction] = []
        for (i, w) in ins.enumerated() where !nowSet.contains(w.lowercased()) && w.count >= 3 {
            // Find the word now sitting where `w` was, by anchoring on its neighbours.
            let prev = i > 0 ? ins[i - 1].lowercased() : nil
            guard let anchor = prev, let j = now.firstIndex(where: { $0.lowercased() == anchor }), j + 1 < now.count else { continue }
            let candidate = now[j + 1]
            guard !insSet.contains(candidate.lowercased()), candidate.count >= 3,
                  // Position-anchored, so a loose match is enough: phonetic mishearings ("Shivon" → "Siobhan")
                  // share little spelling but usually the first letter.
                  similarity(w.lowercased(), candidate.lowercased()) >= 0.45
                    || (w.first?.lowercased() == candidate.first?.lowercased() && similarity(w.lowercased(), candidate.lowercased()) >= 0.2)
            else { continue }
            out.append(Correction(heard: w, fixed: candidate))
        }
        return Array(out.prefix(3))
    }

    private static func words(_ s: String) -> [String] {
        s.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'-")).inverted).filter { !$0.isEmpty }
    }

    /// 1 - normalized Levenshtein distance.
    static func similarity(_ a: String, _ b: String) -> Double {
        let a = Array(a), b = Array(b)
        if a.isEmpty || b.isEmpty { return 0 }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return 1 - Double(prev[b.count]) / Double(max(a.count, b.count))
    }
}

/// Mutes the default output device while dictating (so music/video doesn't bleed into the mic), then restores it.
enum MediaDucker {
    private static var wasMuted: UInt32?

    static func mute() {
        guard let dev = defaultOutput(), wasMuted == nil else { return }
        var current: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = muteAddress
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &current) == noErr else { return }
        wasMuted = current
        var on: UInt32 = 1
        AudioObjectSetPropertyData(dev, &addr, 0, nil, size, &on)
    }

    static func restore() {
        guard let previous = wasMuted, let dev = defaultOutput() else { return }
        var addr = muteAddress
        var value = previous
        AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        wasMuted = nil
    }

    private static var muteAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                                mScope: kAudioDevicePropertyScopeOutput,
                                                                mElement: kAudioObjectPropertyElementMain)

    private static func defaultOutput() -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr ? id : nil
    }
}

/// Whisper mode: lifts quiet speech to a healthy level before transcription.
enum Loudness {
    static func normalize(_ samples: [Float]) -> [Float] {
        var peak: Float = 0
        for s in samples { peak = max(peak, abs(s)) }
        guard peak > 0.0005 else { return samples }
        let gain = min(10, 0.9 / peak)
        guard gain > 1.15 else { return samples }
        return samples.map { $0 * gain }
    }
}
