import SottoKit
import SwiftUI

/// Agents (DIRECTION-v3 §8): the default agent; then, for the harnesses in use (prompted for, or installed here),
/// one card at a time with the format Sotto writes, the model it targets and how its prompts read; then every
/// other harness in the catalog (catalog/targets.json), searchable and grouped. Preferences are the daemon's
/// config (`config.agents`), keyed by the contract agent each harness compiles as.
struct AgentsView: View {
    let model: AppModel
    @State private var selected: String?
    @State private var query = ""
    @Namespace private var tabs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var defaultAgent: AgentKind { model.config?.defaultTarget.agent ?? .claudeCode }

    /// In use, plus a catalog harness the user picked from the list below.
    private var shown: [TargetCatalog.Entry] {
        let inUse = HarnessUse.inUse(seen: HarnessUse.seen(model.history), installed: model.installedHarnesses, defaultAgent: defaultAgent)
        guard let selected, !inUse.contains(where: { $0.id == selected }), let picked = TargetCatalog.entry(id: selected) else { return inUse }
        return inUse + [picked]
    }

    var body: some View {
        let shown = self.shown
        let current = shown.first { $0.id == selected } ?? shown.first
        Page(title: "Agents") {
            Text("Sotto writes each prompt the way its agent reads best. When it can't tell which agent you're in, it uses the default.")
                .font(Theme.font(.body))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, Theme.Space.pt24)
            CardGroup {
                SettingRow(title: "Default agent", detail: "For prompts said outside a known agent.", last: true) {
                    Picker("Default agent", selection: Binding(
                        get: { defaultAgent },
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
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Space.pt2) {
                    ForEach(shown, id: \.id) { tab($0, on: $0.id == current?.id) }
                }
                .padding(Theme.Space.pt4)
            }
            .background(Theme.control, in: Theme.shape(Theme.Radius.sm))
            .padding(.top, Theme.Layout.sectionGap)
            .padding(.bottom, Theme.Space.pt16)
            if let current {
                ZStack(alignment: .topLeading) {
                    prefs(current).id(current.id).transition(.opacity)
                }
                .animation(Motion.settle(reduceMotion), value: current.id)
            }
            catalog(shown)
        }
        .disabled(model.config == nil)
    }

    private func tab(_ entry: TargetCatalog.Entry, on: Bool) -> some View {
        let isDefault = entry.id == defaultAgent.rawValue
        return Button {
            withAnimation(Motion.morph(reduceMotion)) { selected = entry.id }
        } label: {
            HStack(spacing: Theme.Space.pt6) {
                HarnessIcon(entry: entry, size: Theme.Layout.iconSmall)
                Text(entry.shortName)
                if isDefault {
                    Text("Default").font(Theme.font(.caption)).foregroundStyle(Theme.textTertiary)
                }
            }
            .lineLimit(1)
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
        .accessibilityLabel(entry.shortName + (isDefault ? ", default" : ""))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Every other harness in the catalog, in Terminal, Editors & desktop and Web; choosing one opens its card.
    private func catalog(_ shown: [TargetCatalog.Entry]) -> some View {
        let groups = HarnessUse.catalog(excluding: shown, query: query)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: Theme.Space.pt16) {
                Text("More agents").textStyle(.title).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Theme.Space.pt12)
                SearchField(prompt: "Search agents", text: $query).frame(width: Theme.Layout.searchWidth)
            }
            .padding(.top, Theme.Layout.sectionGap)
            if groups.isEmpty {
                Text("No agent matches \u{201C}\(query)\u{201D}.")
                    .textStyle(.label)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.top, Theme.Space.pt16)
            }
            ForEach(groups, id: \.group) { group in
                SubHeader(group.group.rawValue)
                CardGroup {
                    ForEach(Array(group.entries.enumerated()), id: \.element.id) { i, entry in
                        CatalogRow(entry: entry, last: i == group.entries.count - 1) {
                            withAnimation(Motion.morph(reduceMotion)) { selected = entry.id }
                        }
                    }
                }
            }
        }
    }

    private func prefs(_ entry: TargetCatalog.Entry) -> some View {
        let agent = entry.wireAgent
        let name = entry.shortName
        let prefs = model.config?.prefs(agent) ?? AgentPrefs()
        let models = AgentProfiles.models(agent)
        return CardGroup(cover: .agent(entry)) {
            HStack(spacing: Theme.Space.pt12) {
                HarnessIcon(entry: entry, size: Theme.Layout.agentIcon)
                VStack(alignment: .leading, spacing: Theme.Space.pt2) {
                    Text(name).textStyle(.title).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                    Text(Self.profileLine(entry)).textStyle(.meta).foregroundStyle(Theme.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Layout.cardPaddingList)
            .padding(.vertical, Theme.Space.pt16)
            .divider(.bottom, leading: Theme.Layout.cardPaddingList)
            SettingRow(title: "Format", detail: "How the prompt is laid out for \(name).") {
                Text(AgentProfiles.format(agent))
                    .font(Theme.font(.label, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            SettingRow(title: "Model", detail: "The prompt is tuned for the model \(name) runs.") {
                if models.isEmpty {
                    Text(AgentProfiles.defaultModel(agent))
                        .font(Theme.font(.label, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    Picker("Model for \(name)", selection: Binding(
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
            SettingRow(title: "Ask one question", detail: "Only when the answer changes what gets built") {
                toggle("Ask one question", prefs.askQuestion) { set(agent, AgentPrefsPatch(askQuestion: .set($0))) }
            }
            SettingRow(title: "Add a Done when section") {
                toggle("Add a Done when section", prefs.doneWhen) { set(agent, AgentPrefsPatch(doneWhen: .set($0))) }
            }
            SettingRow(title: "Keep my wording where possible", last: true) {
                toggle("Keep my wording where possible", prefs.keepVerbatim) { set(agent, AgentPrefsPatch(keepVerbatim: .set($0))) }
            }
        }
    }

    /// Under the name: what it is, and whose settings it shares when it compiles as another agent.
    static func profileLine(_ entry: TargetCatalog.Entry) -> String {
        let detail = HarnessUse.detail(entry)
        let agent = entry.wireAgent
        if entry.id == agent.rawValue { return detail }
        return agent == .other ? "\(detail) · General settings" : "\(detail) · \(agent.productName) settings"
    }

    private func toggle(_ label: String, _ value: Bool?, _ change: @escaping (Bool) -> Void) -> some View {
        RowSwitch(label: label, isOn: Binding(get: { value ?? true }, set: change))
    }

    private func set(_ agent: AgentKind, _ patch: AgentPrefsPatch) {
        model.actions.setConfig(SottoConfigPatch(agents: [agent: patch]))
    }
}

/// One catalog harness, 56 tall like every row (SPEC §4.8): its icon, the name over what it is, and the format
/// Sotto writes for it. Choosing it opens its card above.
private struct CatalogRow: View {
    let entry: TargetCatalog.Entry
    let last: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: Theme.Space.pt12) {
                HarnessIcon(entry: entry, size: Theme.Layout.icon)
                VStack(alignment: .leading, spacing: Theme.Space.pt2) {
                    Text(entry.shortName).textStyle(.body).foregroundStyle(Theme.text)
                    Text(HarnessUse.detail(entry)).textStyle(.label).foregroundStyle(Theme.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Theme.Space.pt12)
                Text(AgentProfiles.format(entry.wireAgent))
                    .textStyle(.label)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, Theme.Layout.cardPaddingList)
            .frame(height: Theme.Layout.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .divider(.bottom, leading: Theme.Layout.cardPaddingList, shown: !last)
        .accessibilityLabel("\(entry.shortName), \(HarnessUse.detail(entry))")
    }
}
