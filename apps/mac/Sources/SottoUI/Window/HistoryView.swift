import SottoKit
import SwiftUI

/// History (DIRECTION-v3 §14, v4 §4): search, filter chips, export and clear; for each day a header (meta,
/// tertiary) that sticks while its day scrolls, 12 pt, then one list card whose rows have a 64 pt time column
/// and hairline dividers that start at the body. A prompt row springs open in place.
struct HistorySection: View {
    @Bindable var model: AppModel
    @State private var confirmClear = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let count = model.history.filter { $0.kind != .silent }.count
        let visible = model.filteredHistory
        VStack(alignment: .leading, spacing: 0) {
            GroupHeader(title: "History") {
                if !model.history.isEmpty { tools(count) }
            }
            if !model.history.isEmpty { FilterChips(model: model).padding(.bottom, Theme.Space.pt24) }
            if let notice = model.notice {
                Text(notice)
                    .textStyle(.label)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.bottom, Theme.Space.pt12)
            }
            if model.history.isEmpty {
                HistoryEmpty(key: model.settings.hotkey.label)
            } else if visible.isEmpty {
                empty(model.search.isEmpty ? "Nothing here yet." : "Nothing you said matches “\(model.search)”.")
            }
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                ForEach(HistoryGrouping.groups(visible)) { group in
                    Section {
                        let rows = HistoryRow.rows(group.entries)
                        VStack(spacing: 0) {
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
                                .divider(.top, leading: Theme.Layout.historyRowX + Theme.Layout.historyTime,
                                         trailing: Theme.Layout.historyRowX, shown: i > 0)
                                .modifier(StaggerIn(index: i))
                            }
                        }
                        .clipShape(Theme.shape(Theme.Radius.md))
                        .surface(Theme.panel, edge: Theme.line)
                        .padding(.bottom, Theme.Space.pt24)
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

    /// The menu and the search field, once there is history to act on.
    @ViewBuilder private func tools(_ count: Int) -> some View {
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
        .accessibilityLabel("History options")
        SearchField(prompt: "Search \(HistoryStats.grouped(count)) \(count == 1 ? "prompt" : "prompts")", text: $model.search)
            .frame(width: Theme.Layout.searchWidth)
    }

    private func empty(_ text: String) -> some View {
        Text(text)
            .textStyle(.body)
            .foregroundStyle(Theme.textSecondary)
            .padding(.vertical, Theme.Space.pt24)
    }

    private func toggle(_ entry: HistoryEntry) {
        withAnimation(Motion.morph(reduceMotion)) {
            model.expanded = model.expanded == entry.id ? nil : entry.id
        }
    }
}

/// A day's title (meta, tertiary), pinned to the top while its entries scroll under it, 12 pt above its card.
private struct DayHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .textStyle(.meta)
            .foregroundStyle(Theme.textTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Theme.Space.pt4)
            .padding(.bottom, Theme.Space.pt12)
            .background(Theme.panel)
            .accessibilityAddTraits(.isHeader)
    }
}

/// All · Prompts · Dictation · one per agent, with its real icon. The selected chip is `selected`.
private struct FilterChips: View {
    @Bindable var model: AppModel
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Theme.Space.pt6) {
            ForEach(HistoryFilter.chips(for: model.history), id: \.self) { filter in
                let on = model.historyFilter == filter
                Button {
                    withAnimation(Motion.morph(reduceMotion)) { model.historyFilter = filter }
                } label: {
                    HStack(spacing: Theme.Space.pt6) {
                        if case .agent(let agent) = filter { BrandIcon(agent: agent, size: Theme.Layout.iconSmall) }
                        Text(filter.title).font(Theme.font(.label, weight: .medium))
                    }
                    .foregroundStyle(on ? Theme.text : Theme.textSecondary)
                    .padding(.horizontal, Theme.Space.pt12)
                    .frame(height: 28)
                    .background {
                        if on { Capsule().fill(Theme.selected).matchedGeometryEffect(id: "chip", in: selection) }
                    }
                    .overlay(Capsule().strokeBorder(Theme.line, lineWidth: Theme.hairline))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// A prompt row (DIRECTION-v3 §14, SPEC §4.3): the time in the 64 pt column on the first line's baseline; what
/// you said in body, the prompt's first line in label secondary behind a hairline, then the agent and the meta
/// line, each one line, in a fixed 102 pt row so rows line up. Open, it springs to the full prompt with the added
/// terms underlined, the agents to rewrite it for, Copy, Insert again and ⋯.
struct PromptCard: View {
    let model: AppModel
    let entry: HistoryEntry
    let expanded: Bool
    let toggle: () -> Void
    @State private var hovered = false

    var body: some View {
        let agent = entry.target?.agent
        SpringHeight {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                TimeLabel(date: entry.date)
                    .frame(width: Theme.Layout.historyTime, alignment: .leading)
                VStack(alignment: .leading, spacing: Theme.Space.pt8) {
                    Text(entry.utterance)
                        .textStyle(.body)
                        .foregroundStyle(Theme.text)
                        .lineLimit(expanded ? nil : 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if expanded {
                        PromptText(text: entry.text, terms: entry.terms, ink: Theme.text, accent: Theme.accent, animate: false)
                        if !entry.terms.isEmpty { TermChips(terms: entry.terms) }
                    } else {
                        Text(entry.text)
                            .textStyle(.label)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .padding(.leading, Theme.Space.pt12)
                            .overlay(alignment: .leading) { Rectangle().fill(Theme.lineRaised).frame(width: Theme.hairline) }
                    }
                    HStack(spacing: Theme.Space.pt8) {
                        AgentChip(agent: agent)
                        Text(entry.metaLine)
                            .textStyle(.meta)
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                    }
                    if expanded { actions.padding(.top, Theme.Space.pt8) }
                }
                .truncationMode(.tail)
            }
            .padding(.vertical, Theme.Layout.historyRowY)
            .padding(.horizontal, Theme.Layout.historyRowX)
            .frame(height: expanded ? nil : Theme.Layout.historyRowCollapsed, alignment: .top)
            .background(hovered && !expanded ? Theme.hover : .clear)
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

    private var actions: some View {
        HStack(spacing: Theme.Space.pt8) {
            if let agent = entry.target?.agent {
                HStack(spacing: Theme.Space.pt2) {
                    ForEach(CardKeys.targets, id: \.self) { target in
                        let on = target == agent
                        Button { model.actions.retarget(entry, target) } label: {
                            HStack(spacing: Theme.Space.pt6) {
                                BrandIcon(agent: target, size: Theme.Layout.iconSmall)
                                Text(AgentPill.name(target)).font(Theme.font(.label, weight: on ? .medium : .regular))
                            }
                            .foregroundStyle(on ? Theme.text : Theme.textSecondary)
                            .padding(.horizontal, Theme.Space.pt8)
                            .frame(height: 24)
                            .background(on ? Theme.selected : .clear, in: Theme.shape(Theme.Radius.nested(in: Theme.Radius.sm, inset: Theme.Space.pt4)))
                            .contentShape(Theme.shape(Theme.Radius.xs))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(Theme.Space.pt4)
                .background(Theme.control, in: Theme.shape(Theme.Radius.sm))
                .disabled(model.retargeting != nil)
                if model.retargeting == entry.id { ProgressView().controlSize(.small) }
            }
            Spacer(minLength: Theme.Space.pt8)
            Menu { HistoryMenuItems(model: model, entry: entry) } label: { RoundIcon(icon: .more) }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More")
            Button("Copy") { model.actions.copy(entry.text) }.buttonStyle(SottoButtonStyle(.secondary))
            Button("Insert again") { model.actions.insertAgain(entry) }.buttonStyle(SottoButtonStyle(.primary))
        }
    }
}

/// A time in the 64 pt column: caption, tertiary, tabular.
struct TimeLabel: View {
    let date: Date

    var body: some View {
        Text(date.formatted(date: .omitted, time: .shortened))
            .textStyle(.caption)
            .foregroundStyle(Theme.textTertiary)
    }
}

/// A dictation, on one line: the time, then the app's icon, what was typed and where.
struct DictationRow: View {
    let model: AppModel
    let entry: HistoryEntry
    @State private var hovered = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            TimeLabel(date: entry.date).frame(width: Theme.Layout.historyTime, alignment: .leading)
            HStack(spacing: Theme.Space.pt8) {
                BrandIcon(bundleId: entry.app?.bundleId, size: Theme.Layout.icon)
                Text(entry.text)
                    .textStyle(.body)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let typedIn = entry.typedIn {
                    Text(typedIn).textStyle(.meta).foregroundStyle(Theme.textTertiary).lineLimit(1)
                }
            }
        }
        .padding(.vertical, Theme.Layout.historyRowY)
        .padding(.horizontal, Theme.Layout.historyRowX)
        .background(hovered ? Theme.hover : .clear)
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

/// The agent: its real icon and name, in secondary. Agents are told apart by their icons only (v4 §2).
struct AgentChip: View {
    let agent: AgentKind?

    var body: some View {
        HStack(spacing: Theme.Space.pt4) {
            BrandIcon(agent: agent, size: Theme.Layout.iconSmall)
            Text(AgentPill.name(agent)).textStyle(.meta).foregroundStyle(Theme.textSecondary)
        }
    }
}

/// The added terms as small `control` tags (radius `xs`, caption) that pop in once, 30 ms apart.
struct TermChips: View {
    let terms: [TermUse]
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        FlowLayout(spacing: Theme.Space.pt6) {
            ForEach(Array(terms.enumerated()), id: \.offset) { i, term in
                Text(term.term)
                    .textStyle(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, Theme.Space.pt6)
                    .frame(height: Theme.Layout.keycapSmall)
                    .background(Theme.control, in: Theme.shape(Theme.Radius.xs))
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
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            TimeLabel(date: date).frame(width: Theme.Layout.historyTime, alignment: .leading)
            HStack(spacing: Theme.Space.pt12) {
                Text(count > 1 ? "Nothing heard ×\(count)" : "Nothing heard")
                    .textStyle(.body)
                    .foregroundStyle(Theme.textSecondary)
                Button("Check the microphone", action: check).buttonStyle(SottoButtonStyle(.tertiary))
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, Theme.Layout.historyRowY)
        .padding(.horizontal, Theme.Layout.historyRowX)
    }
}

/// An icon button face: 32 pt, `control`, radius `sm`.
struct RoundIcon: View {
    let icon: SottoIcon
    var size: CGFloat = 32

    var body: some View {
        SottoIconImage(icon: icon, size: 16)
            .foregroundStyle(Theme.textSecondary)
            .frame(width: size, height: size)
            .background(Theme.control, in: Theme.shape(Theme.Radius.sm))
    }
}

/// Rows rise into place as they first appear, 30 ms apart (at most six steps), once per row.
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

/// An empty state (§6): the photograph at 16:9, 360 wide, and one line under it.
struct EmptyState: View {
    let slot: ImageCatalog.Slot
    let text: String

    var body: some View {
        VStack(spacing: Theme.Space.pt16) {
            ImageSlot(slot, radius: Theme.Radius.md)
                .frame(width: Theme.Layout.emptyWidth, height: Theme.Layout.emptyWidth * 9 / 16)
            Text(text)
                .textStyle(.body)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: Theme.Layout.emptyWidth)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Space.pt24)
    }
}

/// History before the first prompt (`home-empty-*.png`): the painting in glyphs, growing in from the card on
/// first show (TEXTURES.md §3), then a title and one line of help, in a card.
struct HistoryEmpty: View {
    let key: String

    var body: some View {
        VStack(spacing: Theme.Space.pt16) {
            ImageSlot(.emptyHistory, radius: Theme.Radius.md)
                .frame(width: Theme.Layout.emptyWidth, height: Theme.Layout.emptyWidth * 9 / 16)
            VStack(spacing: Theme.Space.pt4) {
                Text("No prompts yet").textStyle(.title).foregroundStyle(Theme.text)
                Text("Hold \(key) in Claude Code and say what you want built.")
                    .textStyle(.label)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.Space.pt24)
        .surface(Theme.panel, edge: Theme.line)
        .accessibilityElement(children: .combine)
    }
}
