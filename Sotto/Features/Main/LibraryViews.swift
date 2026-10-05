import SwiftUI
import SwiftData

// MARK: - Dictionary

struct DictionaryView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Query(sort: \DictionaryEntry.createdAt, order: .reverse) private var entries: [DictionaryEntry]
    @State private var editing: DictionaryEntry?
    @State private var adding = false
    @State private var search = ""

    var body: some View {
        ListPage(
            title: "Dictionary",
            subtitle: "Names, jargon and shortcuts Sotto should always get right.",
            tipKey: "dictionary-hero",
            hero: HeroContent(title: "Sotto speaks the way you speak",
                              message: try! AttributedString(markdown: "Sotto learns your unique words: **personal terms, company jargon,** industry lingo."),
                              button: "Add new word", scene: .dictionary),
            search: $search,
            count: filtered.count,
            countLabel: "Your words",
            onAdd: { adding = true }
        ) {
            if filtered.isEmpty {
                EmptyStateView(scene: .dictionary, title: search.isEmpty ? "No words yet" : "No matches",
                               message: search.isEmpty ? "Add names and terms so Sotto spells them perfectly." : "Try a different search.")
                    .frame(maxWidth: .infinity)
            } else {
                RowGroup(items: filtered) { entry in
                    LibraryRow(onEdit: { editing = entry }, onDelete: { delete(entry) }) {
                        if entry.learned {
                        HStack(spacing: 8) {
                            Text(entry.word).foregroundStyle(Theme.ink)
                            Badge(text: "Learned", fill: Theme.highlight, ink: Theme.highlightInk)
                        }
                    } else if let miss = entry.misspelling {
                            HStack(spacing: 8) {
                                Text(miss).foregroundStyle(Theme.inkMuted)
                                Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.inkFaint)
                                Text(entry.word).foregroundStyle(Theme.ink)
                            }
                        } else {
                            Text(entry.word).foregroundStyle(Theme.ink)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $adding) { DictionaryEditor(entry: nil) }
        .sheet(item: $editing) { DictionaryEditor(entry: $0) }
    }

    private var filtered: [DictionaryEntry] {
        guard !search.isEmpty else { return entries }
        return entries.filter { $0.word.localizedCaseInsensitiveContains(search) || ($0.misspelling ?? "").localizedCaseInsensitiveContains(search) }
    }

    private func delete(_ e: DictionaryEntry) {
        withAnimation(Motion.pick(Motion.snappy)) { context.delete(e); try? context.save() }
    }
}

private struct DictionaryEditor: View {
    let entry: DictionaryEntry?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var correctsMisspelling = false
    @State private var word = ""
    @State private var misspelling = ""

    var body: some View {
        EditorSheet(title: entry == nil ? "Add to dictionary" : "Edit word", canSave: canSave, save: save) {
            Toggle(isOn: $correctsMisspelling.animation(Motion.pick(Motion.snappy))) {
                Text("Correct a misspelling").font(Typo.bodyMedium)
            }
            .toggleStyle(.switch).tint(Theme.highlightInk)
            if correctsMisspelling {
                LabeledField(label: "Misspelling", placeholder: "e.g. imo", text: $misspelling)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                LabeledField(label: "Correct spelling", placeholder: "e.g. in my opinion", text: $word)
            } else {
                LabeledField(label: "Word", placeholder: "e.g. Sotto, Kubernetes, Siobhan", text: $word)
            }
        }
        .onAppear {
            word = entry?.word ?? ""
            misspelling = entry?.misspelling ?? ""
            correctsMisspelling = entry?.misspelling != nil
        }
    }

    private var canSave: Bool {
        !word.trimmingCharacters(in: .whitespaces).isEmpty &&
        (!correctsMisspelling || !misspelling.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private func save() {
        let w = word.trimmingCharacters(in: .whitespaces)
        let m = correctsMisspelling ? misspelling.trimmingCharacters(in: .whitespaces) : nil
        if let entry { entry.word = w; entry.misspelling = m } else { context.insert(DictionaryEntry(word: w, misspelling: m)) }
        try? context.save()
        dismiss()
    }
}

// MARK: - Snippets

struct SnippetsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Snippet.createdAt, order: .reverse) private var snippets: [Snippet]
    @State private var editing: Snippet?
    @State private var adding = false
    @State private var search = ""

    var body: some View {
        ListPage(
            title: "Snippets",
            subtitle: "Say a cue, get the full text.",
            tipKey: "snippets-hero",
            hero: HeroContent(title: "The stuff you shouldn't have to re-type",
                              message: try! AttributedString(markdown: "Save shortcuts for text you type often: **emails, links, addresses, bios.** Add them once, say them anytime."),
                              button: "Add new snippet", scene: .snippets),
            search: $search,
            count: filtered.count,
            countLabel: "Your snippets",
            onAdd: { adding = true }
        ) {
            if filtered.isEmpty {
                EmptyStateView(scene: .snippets, title: search.isEmpty ? "No snippets yet" : "No matches",
                               message: search.isEmpty ? "Try “my email address” or “my calendar link”." : "Try a different search.")
                    .frame(maxWidth: .infinity)
            } else {
                RowGroup(items: filtered) { s in
                    LibraryRow(onEdit: { editing = s }, onDelete: { delete(s) }) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(s.trigger).font(Typo.bodyMedium).foregroundStyle(Theme.ink)
                                Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.inkFaint)
                            }
                            Text(s.expansion).foregroundStyle(Theme.inkMuted).lineLimit(3)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $adding) { SnippetEditor(snippet: nil) }
        .sheet(item: $editing) { SnippetEditor(snippet: $0) }
    }

    private var filtered: [Snippet] {
        guard !search.isEmpty else { return snippets }
        return snippets.filter { $0.trigger.localizedCaseInsensitiveContains(search) || $0.expansion.localizedCaseInsensitiveContains(search) }
    }

    private func delete(_ s: Snippet) {
        withAnimation(Motion.pick(Motion.snappy)) { context.delete(s); try? context.save() }
    }
}

private struct SnippetEditor: View {
    let snippet: Snippet?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var trigger = ""
    @State private var expansion = ""

    var body: some View {
        EditorSheet(title: snippet == nil ? "Add snippet" : "Edit snippet", canSave: canSave, save: save) {
            LabeledField(label: "Snippet (what you say)", placeholder: "e.g. my email address", text: $trigger)
            VStack(alignment: .leading, spacing: 6) {
                Text("Expansion").font(Typo.micro).foregroundStyle(Theme.inkMuted)
                TextEditor(text: $expansion)
                    .font(Typo.body).scrollContentBackground(.hidden).padding(8)
                    .frame(height: 140)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusM))
                    .overlay(RoundedRectangle(cornerRadius: Theme.radiusM).strokeBorder(Theme.hairline))
            }
        }
        .onAppear { trigger = snippet?.trigger ?? ""; expansion = snippet?.expansion ?? "" }
    }

    private var canSave: Bool {
        !trigger.trimmingCharacters(in: .whitespaces).isEmpty && !expansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() {
        let t = trigger.trimmingCharacters(in: .whitespaces)
        if let snippet { snippet.trigger = t; snippet.expansion = expansion } else { context.insert(Snippet(trigger: t, expansion: expansion)) }
        try? context.save()
        dismiss()
    }
}

// MARK: - Shared list page

struct HeroContent {
    let title: String
    let message: AttributedString
    let button: String
    let scene: SceneKind
}

struct ListPage<Rows: View>: View {
    @Environment(AppState.self) private var app
    let title: String
    let subtitle: String
    let tipKey: String
    let hero: HeroContent
    @Binding var search: String
    let count: Int
    let countLabel: String
    let onAdd: () -> Void
    @ViewBuilder var rows: Rows
    @State private var visible = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    PageHeader(title: title, subtitle: subtitle) {
                        SearchField(text: $search)
                    }
                    .entrance(0, visible: visible)
                    if !app.prefs.dismissedTips.contains(tipKey) {
                        HeroCard(title: hero.title, message: hero.message, buttonTitle: hero.button,
                                 scene: hero.scene, tint: Color(hex: 0xFBF8E4), action: onAdd) {
                            withAnimation(Motion.pick(Motion.soft)) { _ = app.prefs.dismissedTips.insert(tipKey) }
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                        .entrance(1, visible: visible)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        SectionLabel(text: "\(countLabel) (\(count))")
                        rows
                    }
                    .entrance(2, visible: visible)
                }
                .padding(.horizontal, 36).padding(.top, 34).padding(.bottom, 90)
                .frame(maxWidth: 860)
                .frame(maxWidth: .infinity)
            }
            FloatingAddButton(action: onAdd).padding(28)
        }
        .modifier(AppearFlag(visible: $visible))
    }
}

struct RowGroup<Item: Identifiable, Row: View>: View {
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                row(item)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                if i < items.count - 1 { Divider().overlay(Theme.hairline).padding(.horizontal, 16) }
            }
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous).strokeBorder(Theme.hairline.opacity(0.7)))
    }
}

struct LibraryRow<Content: View>: View {
    let onEdit: () -> Void
    let onDelete: () -> Void
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center) {
            content.font(Typo.body)
            Spacer(minLength: 12)
            HStack(spacing: 2) {
                IconButton(symbol: "pencil", help: "Edit", action: onEdit)
                IconButton(symbol: "trash", help: "Delete", action: onDelete)
            }
            .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(hovering ? Theme.surfaceSunk.opacity(0.5) : .clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onEdit)
        .onHover { hovering = $0 }
        .animation(Motion.fade, value: hovering)
    }
}

struct SearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.inkFaint)
            TextField("Search", text: $text).textFieldStyle(.plain).font(Typo.body).focused($focused)
        }
        .padding(.horizontal, 10).frame(width: focused || !text.isEmpty ? 220 : 160, height: 30)
        .background(Theme.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(focused ? Theme.inkMuted : Theme.hairline))
        .animation(Motion.pick(Motion.snappy), value: focused)
    }
}

struct LabeledField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(Typo.micro).foregroundStyle(Theme.inkMuted)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain).font(Typo.body)
                .padding(.horizontal, 12).frame(height: 38)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusM))
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusM).strokeBorder(Theme.hairline))
        }
    }
}

/// Modal editor chrome: Cancel / title / Save, like Wispr's add sheets.
struct EditorSheet<Content: View>: View {
    let title: String
    let canSave: Bool
    let save: () -> Void
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(.sotto(.ghost, size: .small)).keyboardShortcut(.cancelAction)
                Spacer()
                Text(title).font(Typo.headline).foregroundStyle(Theme.ink)
                Spacer()
                Button("Save", action: save).buttonStyle(.sotto(.primary, size: .small)).disabled(!canSave)
                    .keyboardShortcut(.defaultAction)
            }
            content
        }
        .padding(22)
        .frame(width: 440)
        .background(Theme.canvas)
    }
}
