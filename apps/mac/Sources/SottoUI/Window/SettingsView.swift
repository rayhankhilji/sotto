import SottoKit
import SwiftUI

/// Settings (SPEC §2.4).
struct SettingsView: View {
    let model: AppModel

    var body: some View {
        FormPage {
            FormGroup(title: "Talking") {
                FormRow(title: "Hotkey", detail: "Hold to talk, release to compile.") {
                    HStack(spacing: 8) {
                        Keycap(model.settings.hotkey.label)
                        Menu("Change") {
                            ForEach(Hotkey.allCases, id: \.self) { key in
                                Button(key.title) { update { $0.hotkey = key } }
                            }
                        }
                        .menuStyle(.button)
                        .fixedSize()
                        .accessibilityLabel("Change hotkey, now \(model.settings.hotkey.spokenLabel)")
                    }
                }
                FormRow(title: "Open at login", last: true) {
                    toggle("Open at login", Binding(get: { model.openAtLogin }, set: { model.actions.setOpenAtLogin($0) }))
                }
            }
            FormGroup(title: "Prompts") {
                FormRow(title: "Default target", detail: "Used when Sotto can't tell which agent you're talking to.") {
                    Picker("Default target", selection: Binding(
                        get: { model.config?.defaultTarget.agent ?? .claudeCode },
                        set: { model.actions.setConfig(SottoConfigPatch(defaultTarget: Target(agent: $0))) })) {
                        ForEach(CardKeys.targets, id: \.self) { Text($0.productName).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(model.config == nil)
                }
                FormRow(title: "Explain added terms", detail: "Show what each highlighted term means and the decision it settles.", last: true) {
                    configToggle("Explain added terms", \.learn) { SottoConfigPatch(learn: $0) }
                }
            }
            FormGroup(title: "What Sotto reads") {
                FormRow(title: "Agent sessions",
                        detail: "The last few turns of Claude Code and Codex sessions for the current repo, so follow-ups make sense. Read on this Mac only.") {
                    configToggle("Agent sessions", \.readSessions) { SottoConfigPatch(readSessions: $0) }
                }
                FormRow(title: "GitHub issues", detail: "Look up issues and pull requests you mention by number, using gh.", last: true) {
                    configToggle("GitHub issues", \.readGitHub) { SottoConfigPatch(readGitHub: $0) }
                }
            }
            Text("Your repo, sessions and words stay on this Mac. When you use a hosted model, only the trimmed request for that prompt is sent. Sotto never sends telemetry and never stores keys outside your Keychain.")
                .font(.system(size: 12))
                .lineSpacing(5)
                .foregroundStyle(Theme.color(Theme.C.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
                .padding(EdgeInsets(top: 16, leading: 4, bottom: 0, trailing: 4))
        }
    }

    private func update(_ change: (inout AppSettings) -> Void) {
        var s = model.settings
        change(&s)
        model.actions.updateSettings(s)
    }

    private func toggle(_ label: String, _ binding: Binding<Bool>) -> some View {
        Toggle(label, isOn: binding)
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Theme.color(Theme.C.primary))
            .labelsHidden()
    }

    private func configToggle(_ label: String, _ key: KeyPath<SottoConfig, Bool>, patch: @escaping (Bool) -> SottoConfigPatch) -> some View {
        toggle(label, Binding(get: { model.config?[keyPath: key] ?? false }, set: { model.actions.setConfig(patch($0)) }))
            .disabled(model.config == nil)
    }
}
