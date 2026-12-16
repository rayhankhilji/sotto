import SottoKit
import SwiftUI

/// Agents (DIRECTION-v3 §8): the default agent, then one card per agent with the format Sotto writes for it
/// and the model it targets.
struct AgentsView: View {
    let model: AppModel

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
                            model.actions.setConfig(SottoConfigPatch(defaultTarget: model.settings.target(agent)))
                            model.update { $0.choseDefaultAgent = true }
                        })) {
                        ForEach(CardKeys.targets, id: \.self) { Text($0.productName).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .disabled(model.config == nil)
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(CardKeys.targets, id: \.self) { agent in
                    card(agent)
                }
            }
            .padding(.top, 28)
        }
    }

    private func card(_ agent: AgentKind) -> some View {
        let isDefault = (model.config?.defaultTarget.agent ?? .claudeCode) == agent
        let models = AgentProfiles.models(agent)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(agent.productName)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.color(Theme.C.text))
                if isDefault {
                    Text("Default")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.color(Theme.C.textSecondary))
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Theme.color(Theme.C.control), in: Capsule())
                        .transition(.blurIn(false, blur: 0, scale: 0.9))
                }
            }
            .animation(Motion.appear(false), value: isDefault)
            fact("Format", AgentProfiles.format(agent)).padding(.top, 16)
            Hairline().padding(.vertical, 12)
            HStack {
                Text("Model")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                Spacer()
                if models.isEmpty {
                    Text(AgentProfiles.defaultModel(agent))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.color(Theme.C.text))
                } else {
                    Picker("Model for \(agent.productName)", selection: Binding(
                        get: { model.settings.agentModels[agent] ?? "" },
                        set: { id in model.update { $0.agentModels[agent] = id.isEmpty ? nil : id } })) {
                        Text("\(AgentProfiles.defaultModel(agent)) (default)").tag("")
                        ForEach(models, id: \.id) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.color(Theme.C.card), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 13)).foregroundStyle(Theme.color(Theme.C.textSecondary))
            Spacer()
            Text(value).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.color(Theme.C.text))
        }
    }
}
