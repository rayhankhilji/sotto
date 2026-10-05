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
                AppIconStack(apps: KnownApp.pick(category.knownApps, count: 3, fallback: category == .other ? [.notes, .safari, .pages] : [.messages, .mail, .notes]))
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
                        Text(tone.title).font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.ink)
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
            Rectangle().fill(Color(hex: 0xEFEDF6)).frame(height: 1)
            content
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        }
        .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(hex: 0xEAE8F2)))
    }

    private var app: KnownApp { KnownApp.pick(category.knownApps, count: 1, fallback: [.messages, .mail, .notes]).first ?? .notes }

    @ViewBuilder private var header: some View {
        HStack(spacing: 7) {
            switch category {
            case .email:
                HStack(spacing: 4) { ForEach(0..<3, id: \.self) { _ in Circle().fill(Color(hex: 0xDAD6E8)).frame(width: 5, height: 5) } }
                Spacer().frame(width: 6)
                Text("Sam Rivera").font(.system(size: 12, weight: .medium)).foregroundStyle(Color(hex: 0x6B6488))
            default:
                AppIconView(app: app, size: 15)
                Text(category == .work ? "#launch" : (category == .personal ? "Jamie" : app.name))
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color(hex: 0x6B6488))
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
                    .fill(LinearGradient(colors: [Color(hex: 0xD3B8FF), Color(hex: 0x9B7BF2)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 28, height: 28)
                    .overlay(Text("A").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Alex").font(.system(size: 12, weight: .bold)).foregroundStyle(Color(hex: 0x2B2640))
                    Text(text).font(.system(size: 12.5)).foregroundStyle(Color(hex: 0x2B2640)).fixedSize(horizontal: false, vertical: true)
                }
            }
        case .email, .other:
            Text(text).font(.system(size: 12.5)).foregroundStyle(Color(hex: 0x2B2640)).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Notes

struct NotesView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Query(sort: \Note.updatedAt, order: .reverse) private var notes: [Note]
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        Page {
            PageHeader(title: "Notes", subtitle: "A scratchpad for thoughts. Speak or type.") {
                Button {
                    app.dictation.toggle(mode: .note)
                } label: {
                    Label(app.dictation.state.isListening ? "Stop" : "Speak a note", systemImage: app.dictation.state.isListening ? "stop.fill" : "mic.fill")
                }
                .buttonStyle(.sotto(.primary, size: .small))
            }
            .appears(0)
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Write a note…", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain).font(Typo.body)
                    .lineLimit(1...6)
                    .focused($focused)
                    .onSubmit(add)
                Button("Add", action: add).buttonStyle(.sotto(.secondary, size: .small))
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(12)
            .sottoField(focused: focused)
            .appears(1)
            if notes.isEmpty {
                EmptyStateView(symbol: "note.text", title: "Capture ideas at the speed of thought",
                               message: "Press \(app.prefs.shortcuts.glyphs(.quickNote).joined(separator: " ")) anywhere, or hover the Sotto bar.")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12)], spacing: 12) {
                    ForEach(notes) { note in NoteCard(note: note).transition(.scale(scale: 0.94).combined(with: .opacity)) }
                }
                .appears(2)
            }
        }
        .animation(Motion.pick(Motion.morph), value: notes.count)
    }

    private func add() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        withAnimation(Motion.pick(Motion.morph)) { context.insert(Note(body: text)) }
        try? context.save()
        draft = ""
    }
}

private struct NoteCard: View {
    @Bindable var note: Note
    @Environment(\.modelContext) private var context
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("", text: $note.body, axis: .vertical)
                .textFieldStyle(.plain).font(Typo.body).foregroundStyle(Theme.ink)
                .lineLimit(2...12)
                .onChange(of: note.body) { note.updatedAt = Date() }
            HStack {
                Text(note.createdAt.formatted(.relative(presentation: .named))).font(.system(size: 11)).foregroundStyle(Theme.ink3)
                Spacer()
                IconButton(symbol: "doc.on.doc", help: "Copy", size: 24) {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(note.body, forType: .string)
                }
                IconButton(symbol: "trash", help: "Delete", size: 24) {
                    withAnimation(Motion.pick(Motion.morph)) { context.delete(note); try? context.save() }
                }
            }
            .opacity(hovering ? 1 : 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
        .background(Color(hex: 0xFFFDF5), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line))
        .elevation(hovering ? 2 : 0)
        .pressable(false, hovering: hovering, lift: 2)
        .onHover { hovering = $0 }
    }
}

// MARK: - Chat

struct ChatMessage: Identifiable, Equatable {
    let id = UUID()
    let role: Role
    var text: String
    enum Role { case user, assistant }
}

@MainActor @Observable
final class ChatModel {
    var messages: [ChatMessage] = []
    var input = ""
    var isResponding = false
    private var cancel = CancelToken()

    func send(app: AppState) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isResponding else { return }
        guard app.router.canUseLanguageModel else {
            messages.append(ChatMessage(role: .assistant, text: EngineError.noLanguageModel.localizedDescription))
            return
        }
        input = ""
        messages.append(ChatMessage(role: .user, text: text))
        messages.append(ChatMessage(role: .assistant, text: ""))
        isResponding = true
        cancel = CancelToken()
        let token = cancel
        let history = messages.dropLast().suffix(8).map { ($0.role == .user ? "User: " : "Assistant: ") + $0.text }
        let prompt = history.count > 1 ? history.joined(separator: "\n\n") + "\n\nAssistant:" : text
        Task {
            do {
                _ = try await app.router.complete(.chat, system: Prompts.chat, user: prompt, maxTokens: 900, temperature: 0.6, cancel: token) { piece in
                    Task { @MainActor in
                        guard let i = self.messages.indices.last else { return }
                        self.messages[i].text += piece
                    }
                }
            } catch is CancellationError {
            } catch CloudError.quotaExceeded {
                if let i = messages.indices.last { messages[i].text = "You've used this week's free cloud words. Upgrade to Pro for unlimited chat." }
                app.showPaywall = true
            } catch {
                if let i = messages.indices.last { messages[i].text = error.localizedDescription }
            }
            isResponding = false
        }
    }

    func stop() { cancel.cancel() }
}

struct ChatView: View {
    @Environment(AppState.self) private var app
    @State private var model = ChatModel()
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if model.messages.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    SottoMark(size: 52).appears(0)
                    Text("Ask anything").font(.system(size: 32, weight: .semibold)).tracking(-0.8).foregroundStyle(Theme.ink).appears(1)
                    Text("Type, or tap the mic and speak.").font(Typo.body).foregroundStyle(Theme.ink2).appears(2)
                    HStack(spacing: 8) {
                        ForEach(["Draft a polite follow-up", "Explain it like I'm five", "Name ideas for a podcast"], id: \.self) { s in
                            Button(s) { model.input = s; model.send(app: app) }.buttonStyle(.sotto(.secondary, size: .small))
                        }
                    }
                    .appears(3)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            ForEach(model.messages) { m in
                                Bubble(message: m, thinking: model.isResponding && m.id == model.messages.last?.id && m.text.isEmpty)
                                    .id(m.id)
                                    .transition(.opacity.combined(with: .offset(y: 10)).combined(with: .softBlur))
                            }
                        }
                        .padding(.horizontal, 40).padding(.vertical, 32)
                        .frame(maxWidth: 760).frame(maxWidth: .infinity)
                    }
                    .onChange(of: model.messages.last?.text) {
                        if let id = model.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                    }
                }
            }
            composer
        }
        .animation(Motion.pick(Motion.glide), value: model.messages.count)
        .onAppear { focused = true }
        .onDisappear { app.dictation.captureHandler = nil }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Message Sotto…", text: $model.input, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 14))
                .lineLimit(1...6).focused($focused)
                .onSubmit { model.send(app: app) }
                .padding(.vertical, 7)
            IconButton(symbol: app.dictation.state.isListening ? "stop.circle.fill" : "mic", help: "Speak", size: 32) {
                app.dictation.captureHandler = { text in
                    model.input += (model.input.isEmpty ? "" : " ") + text
                    app.dictation.captureHandler = nil
                }
                app.dictation.toggle()
            }
            Button { model.isResponding ? model.stop() : model.send(app: app) } label: {
                Image(systemName: model.isResponding ? "stop.fill" : "arrow.up")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.onPrimary)
                    .frame(width: 32, height: 32)
                    .background(Theme.primary, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!model.isResponding && model.input.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(focused ? Brand.violet.opacity(0.45) : Theme.line))
        .elevation(1)
        .padding(.horizontal, 40).padding(.bottom, 24).padding(.top, 8)
        .frame(maxWidth: 760)
    }
}

private struct Bubble: View {
    let message: ChatMessage
    let thinking: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if message.role == .user { Spacer(minLength: 80) }
            if message.role == .assistant { SottoMark(size: 24).padding(.top, 2) }
            Group {
                if thinking {
                    VoiceDots(level: 0, mode: .working, count: 5, color: Theme.ink3, dot: 4, spacing: 3, maxHeight: 10)
                        .padding(.vertical, 8)
                } else {
                    Text(LocalizedStringKey(message.text)).textSelection(.enabled).lineSpacing(2.5)
                }
            }
            .font(.system(size: 14))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, message.role == .user ? 14 : 0).padding(.vertical, message.role == .user ? 9 : 2)
            .background(message.role == .user ? Theme.surfaceMuted : .clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if message.role == .assistant { Spacer(minLength: 40) }
        }
    }
}
