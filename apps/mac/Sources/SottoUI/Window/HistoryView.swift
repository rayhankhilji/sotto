import SottoKit
import SwiftUI

/// History (DIRECTION-v3 §14): search, filter chips, export and clear; day headers that stick while their
/// day scrolls; prompt cards and compact dictation rows. A card springs open in place.
struct HistorySection: View {
    @Bindable var model: AppModel
    @State private var confirmClear = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let count = model.history.filter { $0.kind != .silent }.count
        let visible = model.filteredHistory
        VStack(alignment: .leading, spacing: 0) {
            GroupHeader(title: "History") {
                Menu {
                    Button("Export…") { model.actions.exportHistory() }
                    Divider()
                    Button("Clear history…", role: .destructive) { confirmClear = true }
                } label: {
                    RoundIcon(icon: .more)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(model.history.isEmpty)
                .accessibilityLabel("History options")
                SearchField(prompt: "Search \(HistoryStats.grouped(count)) \(count == 1 ? "prompt" : "prompts")", text: $model.search)
                    .frame(width: 260)
            }
            if !model.history.isEmpty { FilterChips(model: model).padding(.bottom, 16) }
            if let notice = model.notice {
                Text(notice)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .padding(.bottom, 12)
            }
            if model.history.isEmpty {
                empty("Nothing yet. Hold \(model.settings.hotkey.label) in your agent and say what you want built.")
            } else if visible.isEmpty {
                empty(model.search.isEmpty ? "Nothing here yet." : "Nothing you said matches “\(model.search)”.")
            }
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                ForEach(HistoryGrouping.groups(visible)) { group in
                    Section {
                        let rows = HistoryRow.rows(group.entries)
                        VStack(spacing: 8) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                                Group {
                                    switch row {
                                    case .entry(let entry) where entry.kind == .prompt:
                                        PromptCard(model: model, entry: entry, expanded: model.expanded == entry.id) { toggle(entry) }
                                    case .entry(let entry):
                                        DictationRow(model: model, entry: entry)
                                    case .silent(let first, let n):
                                        SilentRow(date: first.date, count: n) { model.settingsPane = .dictation }
                                    }
                                }
                                .modifier(StaggerIn(index: i))
                            }
                        }
                        .padding(.bottom, 24)
                    } header: {
                        DayHeader(title: group.title)
                    }
                }
            }
        }
        .confirmationDialog("Clear all history?", isPresented: $confirmClear) {
            Button("Clear history", role: .destructive) { model.actions.clearHistory() }
        } message: {
            Text("Everything you said and every prompt is removed from this Mac.")
        }
        .background {
            // ⌘Z restores the last deleted entry (this session only).
            Button("Undo delete") { model.actions.undoDelete() }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(model.deleted.isEmpty)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15))
            .foregroundStyle(Theme.color(Theme.C.textSecondary))
            .padding(.vertical, 24)
    }

    private func toggle(_ entry: HistoryEntry) {
        withAnimation(Motion.morph(reduceMotion)) {
            model.expanded = model.expanded == entry.id ? nil : entry.id
        }
    }
}

/// A day's title, pinned to the top while its entries scroll under it.
private struct DayHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.color(Theme.C.textTertiary))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
            .background(Theme.color(Theme.C.content))
            .accessibilityAddTraits(.isHeader)
    }
}

/// All · Prompts · Dictation · one per agent, with its brand icon.
private struct FilterChips: View {
    @Bindable var model: AppModel
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            ForEach(HistoryFilter.chips(for: model.history), id: \.self) { filter in
                let on = model.historyFilter == filter
                Button {
                    withAnimation(Motion.morph(reduceMotion)) { model.historyFilter = filter }
                } label: {
                    HStack(spacing: 6) {
                        if case .agent(let agent) = filter { BrandIcon(agent: agent, size: 14) }
                        Text(filter.title).font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(Theme.color(on ? Theme.C.text : Theme.C.textSecondary))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background {
                        if on { Capsule().fill(Theme.color(Theme.C.control)).matchedGeometryEffect(id: "chip", in: selection) }
                    }
                    .overlay(Capsule().strokeBorder(Theme.color(Theme.C.line), lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// A prompt (DIRECTION-v3 §14): the time and the app it went to; what you said as a quoted line, a thin
/// connector, the prompt's first line and the next in secondary; the added terms; the agent; the meta line.
/// Open, an aura header fades in over the full prompt, the agents to rewrite it for, Copy, Insert again, ⋯.
struct PromptCard: View {
    let model: AppModel
    let entry: HistoryEntry
    let expanded: Bool
    let toggle: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let agent = entry.target?.agent
        SpringHeight {
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 8) {
                    Text(entry.date.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(Theme.color(Theme.C.textTertiary))
                    BrandIcon(bundleId: entry.app?.bundleId, agent: agent, size: 24)
                }
                .frame(width: 52)
                VStack(alignment: .leading, spacing: 0) {
                    Text("“\(entry.utterance)”")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.color(Theme.C.text).opacity(0.64))
                        .lineLimit(expanded ? nil : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Rectangle()
                        .fill(Theme.color(Theme.C.line))
                        .frame(width: 1, height: 14)
                        .padding(.leading, 8)
                        .padding(.vertical, 6)
                    if expanded { open } else { preview }
                    HStack(spacing: 8) {
                        AgentChip(agent: agent)
                        Text(entry.metaLine)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.color(Theme.C.textTertiary))
                            .lineLimit(1)
                    }
                    .padding(.top, 12)
                    if expanded { actions.padding(.top, 14) }
                }
            }
            .padding(16)
            .background(alignment: .top) {
                if expanded {
                    AuraImage(seed: agent?.rawValue ?? "prompt", tint: AgentTint.color(agent))
                        .frame(height: 120)
                        .mask { LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom) }
                        .transition(.opacity.animation(Motion.appear(reduceMotion).delay(0.08)))
                }
            }
            .overlay(alignment: .leading) {
                // The agent's tint as a short accent rule.
                Capsule().fill(AgentTint.color(agent)).frame(width: 2, height: 24).padding(.leading, 1).opacity(0.7)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .raisedCard(hovered: hovered && !expanded)
            .contentShape(Rectangle())
            .onTapGesture(perform: toggle)
            .onHover { hovered = $0 }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: expanded ? "Close" : "Open", toggle)
        .contextMenu {
            Button("Copy") { model.actions.copy(entry.text) }
            Button("Insert again") { model.actions.insertAgain(entry) }
            Divider()
            HistoryMenuItems(model: model, entry: entry)
        }
    }

    /// The prompt's first line in full white, the next in secondary, then the added terms.
    private var preview: some View {
        let lines = entry.text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 4) {
            if let first = lines.first {
                Text(first).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.color(Theme.C.text)).lineLimit(1)
            }
            if lines.count > 1 {
                Text(lines[1]).font(.system(size: 14)).foregroundStyle(Theme.color(Theme.C.textSecondary)).lineLimit(1)
            }
            if !entry.terms.isEmpty { TermChips(terms: entry.terms).padding(.top, 8) }
        }
    }

    private var open: some View {
        PromptText(text: entry.text, terms: entry.terms, ink: Theme.color(Theme.C.text), accent: Theme.color(Theme.C.accent), animate: false)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if let agent = entry.target?.agent {
                HStack(spacing: 2) {
                    ForEach(CardKeys.targets, id: \.self) { target in
                        Button { model.actions.retarget(entry, target) } label: {
                            HStack(spacing: 6) {
                                BrandIcon(agent: target, size: 14)
                                Text(AgentPill.name(target)).font(.system(size: 12, weight: .medium))
                            }
                            .foregroundStyle(Theme.color(target == agent ? Theme.C.text : Theme.C.textSecondary))
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(target == agent ? Theme.color(Theme.C.control) : .clear, in: Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(target == agent ? .isSelected : [])
                    }
                }
                .padding(2)
                .background(Theme.color(Theme.C.cardHover), in: Capsule())
                .disabled(model.retargeting != nil)
                if model.retargeting == entry.id { ProgressView().controlSize(.small) }
            }
            Spacer(minLength: 8)
            Menu { HistoryMenuItems(model: model, entry: entry) } label: { RoundIcon(icon: .more, size: 30) }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More")
            Button("Copy") { model.actions.copy(entry.text) }.buttonStyle(PillButtonStyle())
            Button("Insert again") { model.actions.insertAgain(entry) }.buttonStyle(PillButtonStyle(primary: true))
        }
    }
}

/// A dictation, on one line: the time, the app's icon, what was typed and where.
struct DictationRow: View {
    let model: AppModel
    let entry: HistoryEntry
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 12) {
            Text(entry.date.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(Theme.color(Theme.C.textTertiary))
                .frame(width: 52)
            BrandIcon(bundleId: entry.app?.bundleId, size: 18)
            Text(entry.text)
                .font(.system(size: 14))
                .foregroundStyle(Theme.color(Theme.C.text))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let typedIn = entry.typedIn {
                Text(typedIn).font(.system(size: 12)).foregroundStyle(Theme.color(Theme.C.textTertiary)).lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .raisedCard(radius: 12, hovered: hovered)
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine)
        .contextMenu {
            Button("Copy") { model.actions.copy(entry.text) }
            Button("Insert again") { model.actions.insertAgain(entry) }
            Divider()
            HistoryMenuItems(model: model, entry: entry)
        }
    }
}

/// The tail of a row's menus: where its app should prompt, then Delete.
struct HistoryMenuItems: View {
    let model: AppModel
    let entry: HistoryEntry

    var body: some View {
        if let app = entry.app, app.bundleId != nil {
            RouteMenuItems(model: model, app: app)
            Divider()
        }
        Button("Delete") { model.actions.delete(entry) }
    }
}

/// The agent: its brand icon and name in its tint. The icon flips when the agent changes.
struct AgentChip: View {
    let agent: AgentKind?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tint = AgentTint.color(agent)
        HStack(spacing: 5) {
            ZStack {
                BrandIcon(agent: agent, size: 14)
                    .id(agent)
                    .transition(.flip(reduceMotion))
            }
            Text(AgentPill.name(agent)).font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(tint)
        .padding(.leading, 5)
        .padding(.trailing, 9)
        .frame(height: 24)
        .background(tint.opacity(0.12), in: Capsule())
        .animation(Motion.appear(reduceMotion), value: agent)
    }
}

/// The added terms as yellow-outlined chips that pop in with a small overshoot, 30 ms apart.
struct TermChips: View {
    let terms: [TermUse]
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(Array(terms.enumerated()), id: \.offset) { i, term in
                Text(term.term)
                    .font(Theme.mono(size: 12))
                    .foregroundStyle(Theme.color(Theme.C.text))
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .overlay(Capsule().strokeBorder(Theme.color(Theme.C.accent), lineWidth: 1))
                    .scaleEffect(shown || reduceMotion ? 1 : 0.6)
                    .opacity(shown || reduceMotion ? 1 : 0)
                    .animation(Motion.appear(reduceMotion).delay(0.03 * Double(min(i, 6))), value: shown)
            }
        }
        .onAppear { shown = true }
    }
}

/// A run of silent recordings, as one row.
struct SilentRow: View {
    let date: Date
    let count: Int
    let check: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(date.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(Theme.color(Theme.C.textTertiary))
                .frame(width: 52)
            Text(count > 1 ? "Nothing heard ×\(count)" : "Nothing heard")
                .font(.system(size: 14))
                .foregroundStyle(Theme.color(Theme.C.textSecondary))
            Button("Check the microphone", action: check)
                .buttonStyle(.plain)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.color(Theme.C.text))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
    }
}

/// A 36 pt icon button face in a card-coloured circle.
struct RoundIcon: View {
    let icon: SottoIcon
    var size: CGFloat = 36

    var body: some View {
        SottoIconImage(icon: icon, size: 16)
            .foregroundStyle(Theme.color(Theme.C.textSecondary))
            .frame(width: size, height: size)
            .background(Theme.color(Theme.C.control), in: Circle())
    }
}

/// Cards rise into place as they first appear, 30 ms apart (at most six steps), once per row.
struct StaggerIn: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 10)
            .onAppear {
                withAnimation(Motion.appear(reduceMotion).delay(0.03 * Double(min(index, 6)))) { shown = true }
            }
    }
}

extension AnyTransition {
    /// A quarter turn about the vertical axis out and in: the agent's icon changing.
    /// A brand mark flipping once on an agent switch (§15): the old turns edge-on, then the new turns back
    /// from the other side, so the two are never both showing. Reduce Motion: a cross-fade.
    static func flip(_ reduce: Bool) -> AnyTransition {
        if reduce { return AnyTransition.opacity.animation(Motion.fade) }
        let half = 0.12
        return .asymmetric(insertion: .modifier(active: Flip(angle: -90), identity: Flip(angle: 0))
                               .animation(Motion.settle(false).delay(half)),
                           removal: .modifier(active: Flip(angle: 90), identity: Flip(angle: 0))
                               .animation(.easeIn(duration: half)))
    }
}

struct Flip: ViewModifier {
    let angle: Double

    func body(content: Content) -> some View {
        content.rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0)).opacity(abs(angle) < 89 ? 1 : 0)
    }
}
