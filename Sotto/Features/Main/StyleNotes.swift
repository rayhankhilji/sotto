import SwiftUI
import SwiftData

// MARK: - Style

struct StyleView: View {
    @Environment(AppState.self) private var app
    @State private var category: StyleCategory = .email

    private let order: [StyleCategory] = [.email, .work, .personal, .other]

    var body: some View {
        @Bindable var prefs = app.prefs
        Page(spacing: 24) {
            PageHeader(title: "Style", subtitle: "Sotto writes the way you write, app by app. Pick a tone for each kind of conversation.")
                .appears(0)
            SegmentedTabs(items: order.map { ($0, $0.title) }, icons: order.map(\.symbol), selection: $category)
                .appears(1)

            HStack(spacing: 16) {
                AppIconStack(apps: category.installedApps)
                VStack(alignment: .leading, spacing: 3) {
                    Text("This style applies in \(category.title.lowercased())").font(.system(size: 14.5, weight: .medium)).foregroundStyle(Theme.ink)
                    Text("\(category.apps). Sotto matches your tone when you dictate there.").font(Typo.callout).foregroundStyle(Theme.ink2)
                }
                Spacer()
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.line))
            .shadow(color: .black.opacity(0.03), radius: 8, y: 2)
            .id("apps-\(category)")
            .transition(.opacity.combined(with: .softBlur))
            .appears(2)

            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(text: "Tone")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    ForEach(StyleTone.allCases) { tone in
                        ToneCard(tone: tone, category: category, selected: app.prefs.styles[category] == tone) {
                            withAnimation(Motion.pick(Motion.morph)) { app.prefs.styles[category] = tone }
                        }
                    }
                }
                .id(category)
                .transition(.opacity.combined(with: .offset(y: 8)).combined(with: .softBlur))
            }
            .appears(3)

            RowGroup {
                SettingRow(title: "Smart rewriting", detail: "Removes filler and false starts, applies spoken corrections (“2… actually 3”), and formats lists.") {
                    SottoSwitch(isOn: $prefs.aiPolish)
                }
            }
            .appears(4)
        }
        .animation(Motion.pick(Motion.glide), value: category)
    }
}

private struct ToneCard: View {
    let tone: StyleTone
    let category: StyleCategory
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    CheckCircle(selected: selected, size: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tone.title).font(Typo.brand(16.5, 600)).foregroundStyle(Theme.ink)
                        Text(tone.detail).font(.system(size: 13)).foregroundStyle(Theme.ink2)
                    }
                    Spacer()
                }
                Preview(text: tone.example(for: category), category: category)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .optionCard(selected: selected, radius: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(scale: 0.985))
    }
}

/// The example, rendered like the app it would appear in.
private struct Preview: View {
    let text: String
    let category: StyleCategory

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(Color(hex: 0xF0EBDA)).frame(height: 1)
            content
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        }
        .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(hex: 0xEAE4CF)))
    }

    private var app: KnownApp { KnownApp.pick(category.knownApps, count: 1, fallback: [.messages, .mail, .notes]).first ?? .notes }

    @ViewBuilder private var header: some View {
        HStack(spacing: 7) {
            switch category {
            case .email:
                HStack(spacing: 4) { ForEach(0..<3, id: \.self) { _ in Circle().fill(Color(hex: 0xDAD6E8)).frame(width: 5, height: 5) } }
                Spacer().frame(width: 6)
                Text("Sam Rivera").font(.system(size: 12, weight: .medium)).foregroundStyle(Color(hex: 0x6B675A))
            default:
                AppIconView(app: app, size: 15)
                Text(category == .work ? "#launch" : (category == .personal ? "Jamie" : app.name))
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color(hex: 0x6B675A))
            }
            Spacer()
        }
        .padding(.horizontal, 12).frame(height: 32)
    }

    @ViewBuilder private var content: some View {
        switch category {
        case .personal:
            HStack {
                Spacer(minLength: 24)
                Text(text).font(.system(size: 12.5)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color(hex: 0x2F7CF6), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .work:
            HStack(alignment: .top, spacing: 9) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(LinearGradient(colors: [Brand.sun, Brand.blossom], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 28, height: 28)
                    .overlay(Text("A").font(Typo.brand(12, 650)).foregroundStyle(Brand.ink))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Alex").font(.system(size: 12, weight: .bold)).foregroundStyle(Color(hex: 0x2A2820))
                    Text(text).font(.system(size: 12.5)).foregroundStyle(Color(hex: 0x2A2820)).fixedSize(horizontal: false, vertical: true)
                }
            }
        case .email, .other:
            Text(text).font(.system(size: 12.5)).foregroundStyle(Color(hex: 0x2A2820)).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Notes

/// A scratchpad for things you say out loud. Each note's first line is its title.
struct NotesView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Query(sort: \Note.updatedAt, order: .reverse) private var notes: [Note]
    @State private var draft = ""
    @State private var search = ""
    @FocusState private var focused: Bool

    var body: some View {
        Page(spacing: 24) {
            PageHeader(title: "Notes",
                       subtitle: "Catch a thought before it's gone. Say it, and Sotto writes it down here.")
                .appears(0)

            Composer(draft: $draft, focused: $focused, listening: isNoteListening,
                     noteKeys: app.prefs.shortcuts.glyphs(.quickNote),
                     speak: { app.dictation.toggle(mode: .note) }, save: add)
                .appears(1)

            if notes.isEmpty {
                EmptyStateView(title: "Your first note is one sentence away",
                               message: "Press \(app.prefs.shortcuts.glyphs(.quickNote).joined(separator: " ")) in any app, or hover the pill and tap the note button. Sotto saves it here, cleaned up.") {
                    NotesEmptyArt()
                }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        SectionLabel(text: "\(notes.count) \(notes.count == 1 ? "note" : "notes")")
                        Spacer()
                        SearchField(text: $search, placeholder: "Search notes", width: 240)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 14, alignment: .top)], spacing: 14) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { i, note in
                            NoteCard(note: note, tint: NoteCard.tints[i % NoteCard.tints.count])
                                .transition(.scale(scale: 0.94).combined(with: .opacity))
                        }
                    }
                }
                .appears(2)
            }
        }
        .animation(Motion.pick(Motion.morph), value: notes.count)
    }

    private var isNoteListening: Bool {
        if case .listening(.note, _) = app.dictation.state { return true }
        return false
    }

    private var filtered: [Note] {
        guard !search.isEmpty else { return notes }
        return notes.filter { $0.body.localizedCaseInsensitiveContains(search) }
    }

    private func add() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        withAnimation(Motion.pick(Motion.morph)) { context.insert(Note(body: text)) }
        try? context.save()
        draft = ""
    }
}

/// The note composer: type, or tap the mic and talk.
private struct Composer: View {
    @Binding var draft: String
    var focused: FocusState<Bool>.Binding
    let listening: Bool
    let noteKeys: [String]
    let speak: () -> Void
    let save: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("What's on your mind?", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .lineLimit(2...8)
                .focused(focused)
                .onSubmit(save)
            HStack(spacing: 10) {
                Button(action: speak) {
                    HStack(spacing: 7) {
                        Image(systemName: listening ? "stop.fill" : "mic.fill").font(.system(size: 11.5, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                        Text(listening ? "Listening…" : "Say it").font(Typo.brand(13, 560))
                    }
                    .foregroundStyle(listening ? Brand.cream : Theme.ink)
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(listening ? Brand.ink : Brand.sunWash, in: Capsule())
                }
                .buttonStyle(PressScale(scale: 0.95))
                HStack(spacing: 5) {
                    Text("or press").font(Typo.caption).foregroundStyle(Theme.ink3)
                    KeysView(keys: noteKeys)
                    Text("anywhere").font(Typo.caption).foregroundStyle(Theme.ink3)
                }
                Spacer()
                Button("Save note", action: save)
                    .buttonStyle(.sotto(.primary, size: .small))
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(focused.wrappedValue ? Brand.ink.opacity(0.6) : Theme.line, lineWidth: focused.wrappedValue ? 1.5 : 1))
        .elevation(1)
        .animation(Motion.fade, value: focused.wrappedValue)
        .animation(Motion.pick(Motion.pop), value: listening)
    }
}

private struct NoteCard: View {
    @Bindable var note: Note
    let tint: Color
    @Environment(\.modelContext) private var context
    @State private var hovering = false
    @State private var copied = false

    static let tints: [Color] = [Brand.sunWash, Brand.blossomWash, Brand.hazeWash, Brand.leafWash]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Typo.brand(15.5, 620)).foregroundStyle(Theme.ink).lineLimit(2)
            if !rest.isEmpty {
                Text(rest).font(.system(size: 13.5)).foregroundStyle(Theme.ink2).lineSpacing(2.5).lineLimit(6)
            }
            Spacer(minLength: 6)
            HStack(spacing: 2) {
                Text(note.updatedAt.formatted(.relative(presentation: .named))).font(.system(size: 11.5)).foregroundStyle(Theme.ink3)
                Spacer()
                Group {
                    IconButton(symbol: copied ? "checkmark" : "doc.on.doc", help: "Copy", size: 26) {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(note.body, forType: .string)
                        withAnimation(Motion.pick(Motion.pop)) { copied = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { withAnimation { copied = false } }
                    }
                    IconButton(symbol: "trash", help: "Delete", size: 26) {
                        withAnimation(Motion.pick(Motion.morph)) { context.delete(note); try? context.save() }
                    }
                }
                .opacity(hovering ? 1 : 0)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(tint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.black.opacity(hovering ? 0.08 : 0.04)))
        .shadow(color: Color(hex: 0x4A3F10).opacity(hovering ? 0.08 : 0), radius: 12, y: 5)
        .offset(y: hovering ? -2 : 0)
        .onHover { hovering = $0 }
        .animation(Motion.pick(Motion.pop), value: hovering)
    }

    private var lines: [Substring] { note.body.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true) }
    private var title: String {
        let first = lines.first.map(String.init) ?? note.body
        if lines.count > 1 || first.count <= 60 { return first }
        // One long line: title is the first sentence.
        if let end = first.firstIndex(where: { ".!?".contains($0) }) { return String(first[...end]) }
        return String(first.prefix(60)) + "…"
    }
    private var rest: String {
        if lines.count > 1 { return String(lines[1]).trimmingCharacters(in: .whitespacesAndNewlines) }
        return String(note.body.dropFirst(title.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Three little sticky notes, fanned.
private struct NotesEmptyArt: View {
    var body: some View {
        ZStack {
            mini("Podcast idea", "Founders on the first thing they built", Brand.hazeWash).rotationEffect(.degrees(-8)).offset(x: -112, y: 10)
            mini("Groceries", "Oat milk, lemons, basil", Brand.blossomWash).rotationEffect(.degrees(7)).offset(x: 112, y: 12)
            mini("Launch plan", "Ship Tuesday, review Monday at 3", Brand.sunWash).offset(y: -6)
        }
        .frame(width: 420, height: 150)
    }

    private func mini(_ t: String, _ b: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(t).font(Typo.brand(12.5, 620)).foregroundStyle(Theme.ink)
            Text(b).font(.system(size: 11)).foregroundStyle(Theme.ink2).lineLimit(2)
        }
        .padding(12)
        .frame(width: 150, height: 96, alignment: .topLeading)
        .background(c, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.black.opacity(0.05)))
        .shadow(color: Color(hex: 0x4A3F10).opacity(0.1), radius: 10, y: 4)
    }
}
