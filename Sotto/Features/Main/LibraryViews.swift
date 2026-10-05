import SwiftUI
import SwiftData

// MARK: - Dictionary

struct DictionaryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \DictionaryEntry.createdAt, order: .reverse) private var entries: [DictionaryEntry]
    @State private var editing: DictionaryEntry?
    @State private var adding = false
    @State private var search = ""

    var body: some View {
        LibraryPage(title: "Dictionary", subtitle: "Names, jargon and shortcuts Sotto should always get right.",
                    tipKey: "dictionary-hero",
                    heroTitle: "Sotto speaks the way you speak",
                    heroMessage: "Add your unique words: **people's names, company jargon, industry terms.** Sotto also learns them when you fix a word.",
                    heroSymbol: "character.book.closed",
                    addTitle: "Add word", search: $search, count: filtered.count, onAdd: { adding = true }) {
            if filtered.isEmpty {
                EmptyStateView(symbol: "character.book.closed", title: search.isEmpty ? "No words yet" : "No matches",
                               message: search.isEmpty ? "Add names and terms so Sotto spells them perfectly." : "Try a different search.")
            } else {
                Rows(items: filtered) { entry in
                    LibraryRow(onEdit: { editing = entry }, onDelete: { delete(entry) }) {
                        HStack(spacing: 8) {
                            if let miss = entry.misspelling {
                                Text(miss).foregroundStyle(Theme.ink2)
                                Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.ink3)
                            }
                            Text(entry.word).foregroundStyle(Theme.ink)
                            if entry.learned { Badge(text: "Learned") }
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
        withAnimation(Motion.pick(Motion.glide)) { context.delete(e); try? context.save() }
    }
}

private struct DictionaryEditor: View {
    let entry: DictionaryEntry?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var replaces = false
    @State private var word = ""
    @State private var misspelling = ""

    var body: some View {
        EditorSheet(title: entry == nil ? "Add to dictionary" : "Edit word", canSave: canSave, save: save) {
            HStack {
                Text("Replace a word or phrase").font(Typo.bodyMedium).foregroundStyle(Theme.ink)
                Spacer()
                SottoSwitch(isOn: $replaces.animation(Motion.pick(Motion.glide)))
            }
            if replaces {
                LabeledField(label: "When I say", placeholder: "e.g. imo", text: $misspelling)
                    .transition(.opacity.combined(with: .offset(y: -6)))
                LabeledField(label: "Write", placeholder: "e.g. in my opinion", text: $word)
            } else {
                LabeledField(label: "Word", placeholder: "e.g. Siobhan, Kubernetes, Sotto", text: $word)
            }
        }
        .onAppear {
            word = entry?.word ?? ""
            misspelling = entry?.misspelling ?? ""
            replaces = entry?.misspelling != nil
        }
    }

    private var canSave: Bool {
        !word.trimmingCharacters(in: .whitespaces).isEmpty && (!replaces || !misspelling.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private func save() {
        let w = word.trimmingCharacters(in: .whitespaces)
        let m = replaces ? misspelling.trimmingCharacters(in: .whitespaces) : nil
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
        LibraryPage(title: "Snippets", subtitle: "Say a cue, get the full text.",
                    tipKey: "snippets-hero",
                    heroTitle: "The stuff you shouldn't have to re-type",
                    heroMessage: "Save text you type often: **emails, links, addresses, bios.** Say the cue and Sotto pastes the whole thing.",
                    heroSymbol: "text.badge.plus",
                    addTitle: "Add snippet", search: $search, count: filtered.count, onAdd: { adding = true }) {
            if filtered.isEmpty {
                EmptyStateView(symbol: "text.badge.plus", title: search.isEmpty ? "No snippets yet" : "No matches",
                               message: search.isEmpty ? "Try “my email address” or “my calendar link”." : "Try a different search.")
            } else {
                Rows(items: filtered) { s in
                    LibraryRow(onEdit: { editing = s }, onDelete: { delete(s) }) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Image(systemName: "waveform").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.irisInk)
                                Text("“\(s.trigger)”").font(Typo.bodyMedium).foregroundStyle(Theme.ink)
                            }
                            Text(s.expansion).font(Typo.callout).foregroundStyle(Theme.ink2).lineLimit(2)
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
        withAnimation(Motion.pick(Motion.glide)) { context.delete(s); try? context.save() }
    }
}

private struct SnippetEditor: View {
    let snippet: Snippet?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var trigger = ""
    @State private var expansion = ""
    @FocusState private var bodyFocused: Bool

    var body: some View {
        EditorSheet(title: snippet == nil ? "Add snippet" : "Edit snippet", canSave: canSave, save: save) {
            LabeledField(label: "When I say", placeholder: "e.g. my calendar link", text: $trigger)
            VStack(alignment: .leading, spacing: 6) {
                Text("Paste").font(Typo.micro).foregroundStyle(Theme.ink2)
                TextEditor(text: $expansion)
                    .font(Typo.body).scrollContentBackground(.hidden)
                    .focused($bodyFocused)
                    .padding(6)
                    .frame(height: 130)
                    .sottoField(focused: bodyFocused)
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

// MARK: - Shared

struct LibraryPage<Rows: View>: View {
    @Environment(AppState.self) private var app
    let title: String
    let subtitle: String
    let tipKey: String
    let heroTitle: String
    let heroMessage: String
    let heroSymbol: String
    let addTitle: String
    @Binding var search: String
    let count: Int
    let onAdd: () -> Void
    @ViewBuilder var rows: Rows

    var body: some View {
        Page {
            PageHeader(title: title, subtitle: subtitle) {
                HStack(spacing: 8) {
                    SearchField(text: $search)
                    Button { onAdd() } label: { Label(addTitle, systemImage: "plus") }
                        .buttonStyle(.sotto(.primary, size: .small))
                }
            }
            .appears(0)
            if !app.prefs.dismissedTips.contains(tipKey) {
                HStack(alignment: .center, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(heroTitle).font(Typo.serif(30)).foregroundStyle(Theme.ink)
                        Text(LocalizedStringKey(heroMessage)).font(Typo.body).foregroundStyle(Theme.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(addTitle, action: onAdd).buttonStyle(.sotto(.primary, size: .small)).padding(.top, 4)
                    }
                    Spacer()
                    ZStack {
                        Circle().fill(Theme.irisWash).frame(width: 96, height: 96)
                        Image(systemName: heroSymbol).font(.system(size: 36, weight: .light)).foregroundStyle(Theme.irisInk)
                    }
                }
                .padding(24)
                .background(Color.dynamic(light: 0xFBF8EC, dark: 0x1E241D), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    IconButton(symbol: "xmark", help: "Hide") {
                        withAnimation(Motion.pick(Motion.glide)) { _ = app.prefs.dismissedTips.insert(tipKey) }
                    }
                    .padding(8)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                .appears(1)
            }
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "\(count) \(count == 1 ? "item" : "items")")
                rows
            }
            .appears(2)
        }
    }
}

struct Rows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                row(item).transition(.opacity.combined(with: .offset(y: -6)))
                if i < items.count - 1 { RowDivider().padding(.horizontal, 16) }
            }
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
    }
}

struct LibraryRow<Content: View>: View {
    let onEdit: () -> Void
    let onDelete: () -> Void
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        HStack {
            content.font(Typo.body)
            Spacer(minLength: 12)
            HStack(spacing: 2) {
                IconButton(symbol: "pencil", help: "Edit", size: 26, action: onEdit)
                IconButton(symbol: "trash", help: "Delete", size: 26, action: onDelete)
            }
            .opacity(hovering ? 1 : 0)
            .offset(x: hovering ? 0 : 6)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(hovering ? Theme.surfaceMuted.opacity(0.55) : .clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onEdit)
        .onHover { hovering = $0 }
        .animation(Motion.pick(Motion.pop), value: hovering)
    }
}

struct LabeledField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(Typo.micro).foregroundStyle(Theme.ink2)
            TextField(placeholder, text: $text).focused($focused).sottoField(focused: focused)
        }
    }
}

/// Modal editor chrome (Wispr-style): title, fields, Cancel / Save.
struct EditorSheet<Content: View>: View {
    let title: String
    let canSave: Bool
    let save: () -> Void
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(Typo.serif(28)).foregroundStyle(Theme.ink)
            content
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.sotto(.secondary)).keyboardShortcut(.cancelAction)
                Button("Save", action: save).buttonStyle(.sotto(.primary)).disabled(!canSave).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)
        }
        .padding(24)
        .frame(width: 460)
        .background(Theme.canvas)
    }
}
