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
                .font(Theme.font(.body))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, Theme.Space.pt24)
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
            HStack(spacing: Theme.Space.pt2) {
                ForEach(CardKeys.targets, id: \.self) { tab($0) }
            }
            .padding(Theme.Space.pt4)
            .background(Theme.control, in: Theme.shape(Theme.Radius.sm))
            .padding(.top, Theme.Layout.sectionGap)
            .padding(.bottom, Theme.Space.pt16)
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
            HStack(spacing: Theme.Space.pt6) {
                BrandIcon(agent: kind, size: Theme.Layout.iconSmall)
                Text(kind.productName)
                if isDefault {
                    Text("Default").font(Theme.font(.caption)).foregroundStyle(Theme.textTertiary)
                }
            }
            .font(Theme.font(.label, weight: .medium))
            .foregroundStyle(on ? Theme.text : Theme.textSecondary)
            .padding(.horizontal, Theme.Space.pt12)
            .frame(height: Theme.Layout.control - 2 * Theme.Space.pt4)
            .background {
                if on {
                    Theme.shape(Theme.Radius.nested(in: Theme.Radius.sm, inset: Theme.Space.pt4))
                        .fill(Theme.selected)
                        .matchedGeometryEffect(id: "tab", in: tabs)
                }
            }
            .contentShape(Theme.shape(Theme.Radius.xs))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind.productName + (isDefault ? ", default" : ""))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func prefs(_ agent: AgentKind) -> some View {
        let prefs = model.config?.prefs(agent) ?? AgentPrefs()
        let models = AgentProfiles.models(agent)
        return CardGroup(cover: .agent(agent)) {
            HStack(spacing: Theme.Space.pt12) {
                BrandIcon(agent: agent, size: Theme.Layout.agentIcon)
                Text(agent.productName).textStyle(.title).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Layout.cardPaddingList)
            .padding(.vertical, Theme.Space.pt16)
            .divider(.bottom, leading: Theme.Layout.cardPaddingList)
            SettingRow(title: "Format", detail: "How the prompt is laid out for \(agent.productName).") {
                Text(AgentProfiles.format(agent))
                    .font(Theme.font(.label, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            SettingRow(title: "Model", detail: "The prompt is tuned for the model \(agent.productName) runs.") {
                if models.isEmpty {
                    Text(AgentProfiles.defaultModel(agent))
                        .font(Theme.font(.label, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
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
