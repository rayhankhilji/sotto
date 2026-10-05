import SwiftUI
import AppKit

/// Settings → Data & Privacy → Report a bug. Sends to Sotto Cloud when it's reachable; otherwise opens a
/// prefilled issue and copies the full report, so nothing is lost.
struct BugReportSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var message = ""
    @State private var includeDiagnostics = true
    @State private var showDetails = false
    @State private var sending = false
    @State private var result: Result?
    @FocusState private var focused: Bool

    enum Result { case sent, openedIssue }

    /// Where reports go when Sotto Cloud isn't available. Override with `SottoIssuesURL` in Info.plist.
    static var issuesURL: URL {
        (Bundle.main.object(forInfoDictionaryKey: "SottoIssuesURL") as? String).flatMap(URL.init(string:))
            ?? URL(string: "https://github.com/rayhankhilji/sotto/issues/new")!
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Report a bug").font(Typo.title(22)).foregroundStyle(Theme.ink)
                    Text("Tell us what went wrong. We read every one.").font(Typo.callout).foregroundStyle(Theme.ink2)
                }
                Spacer()
                IconButton(symbol: "xmark", help: "Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }

            if let result {
                done(result).transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                form.transition(.opacity)
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(Theme.panel)
        .animation(Motion.pick(Motion.glide), value: result)
        .onAppear { focused = true }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .topLeading) {
                if message.isEmpty {
                    Text("What happened, and what did you expect? Steps to reproduce help a lot.")
                        .font(Typo.body).foregroundStyle(Theme.ink3)
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $message)
                    .font(Typo.body).foregroundStyle(Theme.ink)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 9).padding(.vertical, 8)
                    .focused($focused)
            }
            .frame(height: 150)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(focused ? Theme.ink : Theme.line, lineWidth: focused ? 1.5 : 1))

            RowGroup {
                SettingRow(title: "Include diagnostics",
                           detail: "App and macOS version, engine, timings and recent errors. Never your transcripts.") {
                    SottoSwitch(isOn: $includeDiagnostics)
                }
                if includeDiagnostics {
                    RowDivider()
                    VStack(alignment: .leading, spacing: 8) {
                        Button(showDetails ? "Hide details" : "See exactly what's sent") {
                            withAnimation(Motion.pick(Motion.glide)) { showDetails.toggle() }
                        }
                        .buttonStyle(.plain).font(Typo.caption.weight(.medium)).foregroundStyle(Theme.ink)
                        if showDetails {
                            ScrollView {
                                Text(Diagnostics.report(app))
                                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.ink2)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(height: 120)
                            .padding(10)
                            .background(Theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .padding(.vertical, 12)
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.sotto(.ghost))
                Button {
                    send()
                } label: {
                    HStack(spacing: 8) {
                        if sending { ProgressView().controlSize(.small) }
                        Text("Send report")
                    }
                }
                .buttonStyle(.sotto(.primary))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).count < 4 || sending)
            }
        }
    }

    private func done(_ result: Result) -> some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Brand.leafWash).frame(width: 64, height: 64)
                CheckCircle(selected: true, size: 30)
            }
            Text(result == .sent ? "Thanks, it's on its way." : "Almost there")
                .font(Typo.brand(19, 640)).foregroundStyle(Theme.ink)
            Text(result == .sent
                 ? "We'll look into it. If we need more detail we'll ask in a future update."
                 : "We opened a prefilled report in your browser. The full report is also on your clipboard, so just paste it if anything got cut off.")
                .font(Typo.callout).foregroundStyle(Theme.ink2).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("Done") { dismiss() }.buttonStyle(.sotto(.primary)).keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
    }

    private func send() {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let diagnostics = includeDiagnostics ? Diagnostics.report(app) : nil
        sending = true
        Task {
            defer { sending = false }
            if app.cloud.isReachable != false {
                do {
                    try await app.cloud.sendFeedback(message: text, diagnostics: diagnostics)
                    result = .sent
                    return
                } catch {}
            }
            let full = text + (diagnostics.map { "\n\n---\nDiagnostics\n```\n\($0)\n```" } ?? "")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(full, forType: .string)
            var c = URLComponents(url: Self.issuesURL, resolvingAgainstBaseURL: false)
            let title = String(text.split(whereSeparator: \.isNewline).first ?? "Bug report").prefix(80)
            c?.queryItems = [URLQueryItem(name: "title", value: "Bug: \(title)"),
                             URLQueryItem(name: "body", value: String(full.prefix(5500)))]
            if let url = c?.url { NSWorkspace.shared.open(url) }
            result = .openedIssue
        }
    }
}

/// What a bug report includes. Deliberately no transcripts, dictionary words or notes.
@MainActor
enum Diagnostics {
    static func report(_ app: AppState) -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let hw = app.hardware
        let prefs = app.prefs
        var lines = [
            "Sotto \(version) · macOS \(os)",
            "Mac: \(model()) · \(hw.chipName) · \(hw.memoryGB) GB",
            "Engine: \(prefs.engineMode.rawValue)" + (prefs.engineMode == .local ? " · \(app.activeTier?.name ?? "no model")" : ""),
            "Language: \(prefs.language) · rewriting \(prefs.aiPolish ? "on" : "off") · context \(prefs.contextAware ? "on" : "off")",
            "Talk key: \(prefs.shortcuts.glyphs(.pushToTalk).joined(separator: " ")) · double-tap \(prefs.shortcuts.doubleTapHandsFree ? "on" : "off") · globe key setting \(fnUsage())",
            "Permissions: microphone \(app.permissions.microphone == .authorized ? "yes" : "no") · accessibility \(app.permissions.accessibility ? "yes" : "no")",
        ]
        let timings = app.dictation.timings.prefix(6)
        if !timings.isEmpty {
            lines.append("Recent dictations:")
            lines += timings.map { "  " + $0.summary }
        }
        if !app.dictation.recentErrors.isEmpty {
            lines.append("Recent errors:")
            lines += app.dictation.recentErrors.prefix(6).map { "  " + $0 }
        }
        return lines.joined(separator: "\n")
    }

    private static func model() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(1, size))
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    /// System Settings → Keyboard → "Press 🌐 key to". Anything but "Do Nothing" can fight a fn shortcut.
    static func fnUsage() -> String {
        let v = UserDefaults(suiteName: "com.apple.HIToolbox")?.object(forKey: "AppleFnUsageType") as? Int
        switch v {
        case 0: return "do nothing"
        case 1: return "change input source"
        case 2: return "emoji"
        case 3: return "dictation"
        default: return "unknown"
        }
    }
}
