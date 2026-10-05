import SwiftUI
import SwiftData

// MARK: - Dictionary

struct DictionaryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \DictionaryEntry.createdAt, order: .reverse) private var entries: [DictionaryEntry]
    @State private var editing: DictionaryEntry?
    @State private var adding = false
    @State private var search = ""
    @State private var tab = 0

    var body: some View {
        LibraryPage(title: "Dictionary", subtitle: "Teach Sotto the words that matter to you.",
                    heroTitle: "How your dictionary works",
                    heroMessage: "Add names, jargon and anything Sotto should always spell your way. Sotto also learns words when you fix them.",
                    addTitle: "Add word",
                    tabs: [(0, "Words"), (1, "Replacements")], tabIcons: ["character.book.closed", "arrow.left.arrow.right"], tab: $tab,
                    search: $search, searchPlaceholder: "\(filtered.count) \(tab == 0 ? (filtered.count == 1 ? "word" : "words") : (filtered.count == 1 ? "replacement" : "replacements"))",
                    onAdd: { adding = true }) {
            DictionaryHeroArt()
        } rows: {
            if filtered.isEmpty {
                if search.isEmpty {
                    EmptyStateView(title: tab == 0 ? "No words yet" : "No replacements yet",
                                   message: tab == 0 ? "Add names and terms so Sotto spells them perfectly." : "Say a short form, get the long one: “imo” becomes “in my opinion”.",
                                   actionTitle: tab == 0 ? "Add your first word" : "Add a replacement", action: { adding = true }) {
                        DictionaryEmptyArt()
                    }
                } else {
                    EmptyStateView(symbol: "magnifyingglass", title: "No matches", message: "Try a different search.")
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
                    ForEach(filtered) { entry in
                        TermCard(onEdit: { editing = entry }, onDelete: { delete(entry) }) {
                            HStack(spacing: 8) {
                                if let miss = entry.misspelling {
                                    StruckChip(text: miss)
                                    Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.ink3)
                                }
                                Text(entry.word).font(.system(size: 14.5, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                                if entry.learned { Badge(text: "Learned") }
                            }
                        }
                        .transition(.scale(scale: 0.95).combined(with: .opacity))
                    }
                }
            }
        }
        .sheet(isPresented: $adding) { DictionaryEditor(entry: nil, startAsReplacement: tab == 1) }
        .sheet(item: $editing) { DictionaryEditor(entry: $0) }
        .animation(Motion.pick(Motion.glide), value: tab)
    }

    private var filtered: [DictionaryEntry] {
        let inTab = entries.filter { tab == 0 ? $0.misspelling == nil : $0.misspelling != nil }
        guard !search.isEmpty else { return inTab }
        return inTab.filter { $0.word.localizedCaseInsensitiveContains(search) || ($0.misspelling ?? "").localizedCaseInsensitiveContains(search) }
    }

    private func delete(_ e: DictionaryEntry) {
        withAnimation(Motion.pick(Motion.glide)) { context.delete(e); try? context.save() }
    }
}

/// A misheard word, struck through in a lavender chip.
struct StruckChip: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .strikethrough(true, color: Theme.ink.opacity(0.7))
            .foregroundStyle(Theme.ink.opacity(0.8))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Brand.sunWash, in: Capsule())
            .overlay(Capsule().strokeBorder(Brand.sun))
    }
}

/// Floating correction cards over the sky.
private struct DictionaryHeroArt: View {
    var body: some View {
        ZStack {
            HeroCard { StruckChip(text: "Alan"); Text("Allan") }
                .rotationEffect(.degrees(4)).offset(x: 34, y: -46)
            HeroCard { StruckChip(text: "shivon"); Text("Siobhan") }
                .rotationEffect(.degrees(-3)).offset(x: -18, y: 2)
            HeroCard { StruckChip(text: "YC"); Image(systemName: "arrow.turn.down.right").font(.system(size: 9)).foregroundStyle(Theme.ink3); Text("Y Combinator") }
                .rotationEffect(.degrees(-7)).offset(x: 28, y: 50)
        }
    }
}

private struct DictionaryEmptyArt: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Thank you so much!").font(.system(size: 11)).foregroundStyle(Theme.ink3)
            Text("Best,").font(.system(size: 12)).foregroundStyle(Theme.ink)
            HStack(spacing: 6) { StruckChip(text: "Alan"); Text("Allan").font(.system(size: 12)).foregroundStyle(Theme.ink) }
            HStack(spacing: 8) {
                Image(systemName: "paperclip"); Image(systemName: "at"); Spacer(); Image(systemName: "mic")
            }
            .font(.system(size: 11)).foregroundStyle(Theme.ink3).padding(.top, 12)
        }
        .padding(16)
        .frame(width: 230, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
        .shadow(color: .black.opacity(0.07), radius: 14, y: 6)
        .padding(18)
        .background(DotGrid().opacity(0.6))
    }
}

/// Faint dotted backdrop for empty-state art.
struct DotGrid: View {
    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 14
            var y: CGFloat = step / 2
            while y < size.height {
                var x: CGFloat = step / 2
                while x < size.width {
                    let d = hypot(x - size.width / 2, y - size.height / 2) / (max(size.width, size.height) / 2)
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(Theme.lineStrong.opacity(max(0, 1 - d))))
                    x += step
                }
                y += step
            }
        }
    }
}

private struct DictionaryEditor: View {
    let entry: DictionaryEntry?
    var startAsReplacement = false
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
            replaces = entry.map { $0.misspelling != nil } ?? startAsReplacement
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
                    heroTitle: "Stop re-typing the same things",
                    heroMessage: "Save text you type often, like links, addresses and bios. Say the cue and Sotto writes the whole thing.",
                    addTitle: "Add snippet",
                    search: $search, searchPlaceholder: "\(filtered.count) \(filtered.count == 1 ? "snippet" : "snippets")",
                    onAdd: { adding = true }) {
            SnippetHeroArt()
        } rows: {
            if filtered.isEmpty {
                if search.isEmpty {
                    EmptyStateView(title: "No snippets yet", message: "Try “my calendar link” or “my address”.",
                                   actionTitle: "Add your first snippet", action: { adding = true }) {
                        SnippetEmptyArt()
                    }
                } else {
                    EmptyStateView(symbol: "magnifyingglass", title: "No matches", message: "Try a different search.")
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12)], spacing: 12) {
                    ForEach(filtered) { s in
                        TermCard(onEdit: { editing = s }, onDelete: { delete(s) }) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Image(systemName: "waveform").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.ink)
                                    Text("“\(s.trigger)”").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink)
                                }
                                Text(s.expansion).font(Typo.callout).foregroundStyle(Theme.ink2).lineLimit(2)
                            }
                        }
                        .transition(.scale(scale: 0.95).combined(with: .opacity))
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

/// You say the cue, the whole thing lands.
private struct SnippetEmptyArt: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "waveform").font(.system(size: 10, weight: .semibold))
                Text("“my calendar link”").font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(Brand.cream)
            .padding(.horizontal, 10).frame(height: 26)
            .background(Brand.ink, in: Capsule())
            Image(systemName: "arrow.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink3).padding(.leading, 12)
            Text("Grab a time that works for you: cal.com/alex/30min")
                .font(.system(size: 12.5)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 2)
                .background(Brand.sunWash, in: RoundedRectangle(cornerRadius: 3))
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line))
        .shadow(color: Color(hex: 0x4A3F10).opacity(0.08), radius: 14, y: 6)
        .padding(18)
        .background(DotGrid().opacity(0.6))
    }
}

private struct SnippetHeroArt: View {
    var body: some View {
        ZStack {
            HeroCard {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Calendar link").font(.system(size: 10)).foregroundStyle(Theme.ink3)
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.turn.down.right").font(.system(size: 9)).foregroundStyle(Theme.ink3)
                        Text("cal.com/alex/30min")
                    }
                }
            }
            .rotationEffect(.degrees(-5)).offset(x: 20, y: -34)
            HeroCard {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Home address").font(.system(size: 10)).foregroundStyle(Theme.ink3)
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.turn.down.right").font(.system(size: 9)).foregroundStyle(Theme.ink3)
                        Text("12 Wren Lane, London N1")
                    }
                }
            }
            .rotationEffect(.degrees(3)).offset(x: -6, y: 30)
        }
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
                Text("Write").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.ink2)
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

struct LibraryPage<Art: View, Rows: View>: View {
    let title: String
    let subtitle: String
    let heroTitle: String
    let heroMessage: String
    let addTitle: String
    var tabs: [(Int, String)] = []
    var tabIcons: [String] = []
    var tab: Binding<Int> = .constant(0)
    @Binding var search: String
    let searchPlaceholder: String
    let onAdd: () -> Void
    @ViewBuilder var art: Art
    @ViewBuilder var rows: Rows

    var body: some View {
        Page(spacing: 24) {
            PageHeader(title: title, subtitle: subtitle).appears(0)
            HeroBanner(title: heroTitle, message: heroMessage, actionTitle: nil, action: onAdd) { art }
                .appears(1)
            VStack(alignment: .leading, spacing: 16) {
                if !tabs.isEmpty {
                    SegmentedTabs(items: tabs, icons: tabIcons, selection: tab)
                }
                HStack(spacing: 12) {
                    SearchField(text: $search, placeholder: searchPlaceholder, width: 300)
                    Spacer()
                    Button { onAdd() } label: { Label(addTitle, systemImage: "plus") }
                        .buttonStyle(.sotto(.primary))
                }
                rows.padding(.top, 4)
            }
            .appears(2)
        }
    }
}

/// Explainer banner: copy on the left, a painted sky with floating example cards on the right.
struct HeroBanner<Art: View>: View {
    let title: String
    let message: String
    let actionTitle: String?
    let action: () -> Void
    @ViewBuilder var art: Art

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(Typo.brand(17, 620)).foregroundStyle(Theme.ink)
                Text(message).font(.system(size: 14)).foregroundStyle(Theme.ink2).lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                if let actionTitle {
                    Button(actionTitle, action: action).buttonStyle(.sotto(.soft, size: .small)).padding(.top, 10)
                }
            }
            .padding(24)
            .frame(maxWidth: 380, alignment: .leading)
            Spacer(minLength: 360)
        }
        .frame(height: 188)
        .background(alignment: .trailing) {
            ZStack {
                ArtBackdrop(plate: .butter)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.45)],
                                         startPoint: .leading, endPoint: .trailing))
                art
            }
            .frame(width: 400)
        }
        .background(Theme.surfaceMuted)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.line))
    }
}

/// White example card floating on hero art.
struct HeroCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 7) { content }
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(width: 210, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.black.opacity(0.05)))
            .shadow(color: Color(hex: 0x6A4A10).opacity(0.14), radius: 14, y: 7)
    }
}

/// A card in a library grid, with hover actions.
struct TermCard<Content: View>: View {
    let onEdit: () -> Void
    let onDelete: () -> Void
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        HStack {
            content
            Spacer(minLength: 8)
            HStack(spacing: 0) {
                IconButton(symbol: "pencil", help: "Edit", size: 26, action: onEdit)
                IconButton(symbol: "trash", help: "Delete", size: 26, action: onDelete)
            }
            .opacity(hovering ? 1 : 0)
        }
        .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 14)
        .frame(minHeight: 58)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(hovering ? Theme.lineStrong : Theme.line))
        .shadow(color: .black.opacity(hovering ? 0.06 : 0.025), radius: hovering ? 10 : 3, y: hovering ? 4 : 1)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onEdit)
        .onHover { hovering = $0 }
        .animation(Motion.pick(Motion.pop), value: hovering)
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
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line))
    }
}

struct LabeledField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.ink2)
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
            Text(title).font(.system(size: 19, weight: .semibold)).tracking(-0.3).foregroundStyle(Theme.ink)
            content
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.sotto(.secondary)).keyboardShortcut(.cancelAction)
                Button("Save", action: save).buttonStyle(.sotto(.primary)).disabled(!canSave).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)
        }
        .padding(26)
        .frame(width: 460)
        .background(Theme.surface)
    }
}
