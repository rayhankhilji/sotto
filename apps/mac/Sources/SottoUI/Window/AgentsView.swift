import SottoKit
import SwiftUI

/// Agents (DIRECTION-v3 §8): the default agent, then for one agent at a time the format Sotto writes, the
/// model it targets and how its prompts read. Everything is the daemon's config (`config.agents`).
struct AgentsView: View {
    let model: AppModel
    @State private var agent: AgentKind = .claudeCode
    @Namespace private var tabs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Page(title: "Agents") {
            Text("Sotto writes each prompt the way its agent reads best. When it can't tell which agent you're in, it uses the default.")
                .font(.system(size: 15))
                .foregroundStyle(Theme.color(Theme.C.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 24)
            CardGroup {
                SettingRow(title: "Default agent", detail: "For prompts said outside a known agent.", last: true) {
                    Picker("Default agent", selection: Binding(
                        get: { model.config?.defaultTarget.agent ?? .claudeCode },
                        set: { agent in
                            model.actions.setConfig(SottoConfigPatch(defaultTarget: Target(agent: agent)))
                            model.update { $0.choseDefaultAgent = true }
                        })) {
                        ForEach(CardKeys.targets, id: \.self) { Text($0.productName).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
            }
            HStack(spacing: 2) {
                ForEach(CardKeys.targets, id: \.self) { tab($0) }
            }
            .padding(3)
            .background(Theme.color(Theme.C.card), in: Capsule())
            .padding(.top, 32)
            .padding(.bottom, 16)
            ZStack(alignment: .topLeading) {
                prefs(agent).id(agent).transition(.opacity)
            }
            .animation(Motion.settle(reduceMotion), value: agent)
        }
        .disabled(model.config == nil)
    }

    private func tab(_ kind: AgentKind) -> some View {
        let on = kind == agent
        let isDefault = (model.config?.defaultTarget.agent ?? .claudeCode) == kind
        return Button {
            withAnimation(Motion.morph(reduceMotion)) { agent = kind }
        } label: {
            HStack(spacing: 6) {
                Text(kind.productName)
                if isDefault { Circle().fill(Theme.color(Theme.C.accent)).frame(width: 6, height: 6) }
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.color(on ? Theme.C.text : Theme.C.textSecondary))
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background {
                if on { Capsule().fill(Theme.color(Theme.C.control)).matchedGeometryEffect(id: "tab", in: tabs) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind.productName + (isDefault ? ", default" : ""))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func prefs(_ agent: AgentKind) -> some View {
        let prefs = model.config?.prefs(agent) ?? AgentPrefs()
        let models = AgentProfiles.models(agent)
        return CardGroup {
            SettingRow(title: "Format", detail: "How the prompt is laid out for \(agent.productName).") {
                Text(AgentProfiles.format(agent))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
            }
            SettingRow(title: "Model", detail: "The prompt is tuned for the model \(agent.productName) runs.") {
                if models.isEmpty {
                    Text(AgentProfiles.defaultModel(agent))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.color(Theme.C.textSecondary))
                } else {
                    Picker("Model for \(agent.productName)", selection: Binding(
                        get: { prefs.model ?? "" },
                        set: { id in set(agent, AgentPrefsPatch(model: id.isEmpty ? .reset : .set(id))) })) {
                        Text("\(AgentProfiles.defaultModel(agent)) (default)").tag("")
                        ForEach(models, id: \.id) { Text($0.name).tag($0.id) }
                        if let other = prefs.model, !models.contains(where: { $0.id == other }) { Text(other).tag(other) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
            }
            SettingRow(title: "Ask one question when it changes what gets built",
                       detail: "Only when two readings would build different things.") {
                toggle("Ask one question", prefs.askQuestion) { set(agent, AgentPrefsPatch(askQuestion: .set($0))) }
            }
            SettingRow(title: "Add a Done when section", detail: "Checks the agent can run to know it's finished.") {
                toggle("Add a Done when section", prefs.doneWhen) { set(agent, AgentPrefsPatch(doneWhen: .set($0))) }
            }
            SettingRow(title: "Keep my wording verbatim where possible",
                       detail: "Off, Sotto writes the brief in its own words; names, numbers and files stay.", last: true) {
                toggle("Keep my wording verbatim", prefs.keepVerbatim) { set(agent, AgentPrefsPatch(keepVerbatim: .set($0))) }
            }
        }
    }

    private func toggle(_ label: String, _ value: Bool?, _ change: @escaping (Bool) -> Void) -> some View {
        RowSwitch(label: label, isOn: Binding(get: { value ?? true }, set: change))
    }

    private func set(_ agent: AgentKind, _ patch: AgentPrefsPatch) {
        model.actions.setConfig(SottoConfigPatch(agents: [agent: patch]))
    }
}
