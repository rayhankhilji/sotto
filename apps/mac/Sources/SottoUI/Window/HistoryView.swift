import SottoKit
import SwiftUI

/// History (SPEC §2.1): list grouped by day, detail with what you said and the prompt card.
struct HistoryView: View {
    @Bindable var model: AppModel
    @FocusState private var listFocused: Bool

    var body: some View {
        Group {
            if model.history.isEmpty {
                Text("Nothing yet. Hold \(model.settings.hotkey.label) and say what you want.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    list
                        .frame(width: 300)
                    Rectangle().fill(Theme.color(Theme.C.line)).frame(width: 0.5)
                    if let entry = model.selectedEntry {
                        HistoryDetail(model: model, entry: entry)
                    } else {
                        Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: "Search what you said")
        .background {
            // ⌘Z restores the last deleted entry (this session only).
            Button("Undo delete") { model.actions.undoDelete() }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(model.deleted.isEmpty)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .onAppear {
            if model.selection == nil { model.selection = model.filteredHistory.first?.id }
        }
    }

    private var list: some View {
        let entries = model.filteredHistory
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2, pinnedViews: []) {
                    ForEach(HistoryGrouping.groups(entries)) { group in
                        Text(group.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.color(Theme.C.textTertiary))
                            .padding(EdgeInsets(top: 4, leading: 12, bottom: 6, trailing: 12))
                            .padding(.top, group.id == HistoryGrouping.groups(entries).first?.id ? 0 : 10)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.entries) { entry in
                            HistoryRow(entry: entry, selected: entry.id == model.selection)
                                .id(entry.id)
                                .onTapGesture {
                                    model.selection = entry.id
                                    listFocused = true
                                }
                        }
                    }
                }
                .padding(8)
            }
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onKeyPress(.upArrow) { move(-1, in: entries, proxy: proxy) }
            .onKeyPress(.downArrow) { move(1, in: entries, proxy: proxy) }
            .onKeyPress(.delete) {
                guard let entry = model.selectedEntry else { return .ignored }
                let i = entries.firstIndex(of: entry) ?? 0
                model.actions.delete(entry)
                let rest = entries.filter { $0.id != entry.id }
                model.selection = rest.isEmpty ? nil : rest[min(i, rest.count - 1)].id
                return .handled
            }
        }
    }

    private func move(_ delta: Int, in entries: [HistoryEntry], proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !entries.isEmpty else { return .ignored }
        let i = entries.firstIndex { $0.id == model.selection } ?? -delta
        let next = entries[min(max(i + delta, 0), entries.count - 1)]
        model.selection = next.id
        proxy.scrollTo(next.id)
        return .handled
    }
}

struct HistoryRow: View {
    let entry: HistoryEntry
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.outcome ?? entry.text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.color(Theme.C.text))
                .lineLimit(2)
            Text("“\(entry.utterance)”")
                .font(.system(size: 12))
                .foregroundStyle(Theme.color(Theme.C.textSecondary))
                .lineLimit(1)
            Text(meta)
                .font(.system(size: 11))
                .foregroundStyle(Theme.color(Theme.C.textTertiary))
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Theme.color(Theme.C.text).opacity(0.07) : .clear,
                    in: RoundedRectangle(cornerRadius: Theme.R.md, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    private var meta: String {
        var m = entry.meta()
        if entry.edited { m += " · Edited" }
        if !entry.inserted { m += " · Not inserted" }
        return m
    }
}

struct HistoryDetail: View {
    let model: AppModel
    let entry: HistoryEntry

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("You said")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.color(Theme.C.textTertiary))
                Text(entry.utterance)
                    .font(.system(size: 14))
                    .lineSpacing(7)
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .textSelection(.enabled)
                    .padding(.top, 4)
                card.padding(.top, 16)
                if let notice = model.notice {
                    Text(notice)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.color(Theme.C.textSecondary))
                        .padding(.top, 8)
                }
            }
            .padding(EdgeInsets(top: 4, leading: 24, bottom: 20, trailing: 24))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if entry.kind == .prompt {
                    TargetChips(selected: entry.target?.agent, small: true) { agent in model.actions.retarget(entry, agent) }
                        .disabled(model.retargeting != nil)
                } else {
                    Text("Dictation")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.color(Theme.C.textSecondary))
                }
                Spacer()
                Button { model.actions.copy(entry.text) } label: { Label("Copy", systemImage: "doc.on.doc") }
                    .buttonStyle(SmallButtonStyle())
                Button("Insert again") { model.actions.insertAgain(entry) }
                    .buttonStyle(SmallButtonStyle())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            Rectangle().fill(Theme.color(Theme.C.line)).frame(height: 0.5)
            PromptTextView(text: entry.text, terms: entry.terms, maxHeight: 2000)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            if entry.kind == .prompt {
                Rectangle().fill(Theme.color(Theme.C.line)).frame(height: 0.5)
                FidelityLine(terms: entry.terms.count, specifics: entry.specifics, clean: entry.fidelityOK)
                    .padding(EdgeInsets(top: 8, leading: 16, bottom: 10, trailing: 16))
            }
        }
        .background(Theme.color(Theme.C.surface), in: RoundedRectangle(cornerRadius: Theme.R.lg, style: .continuous))
        .hairline(Theme.R.lg)
        .tokenShadow(SottoTokens.Shadows.card)
    }
}
