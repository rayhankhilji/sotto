import SwiftUI
import SwiftData

// MARK: - Notes

struct NotesView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Query(sort: \Note.updatedAt, order: .reverse) private var notes: [Note]
    @State private var draft = ""
    @State private var visible = false
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PageHeader(title: "Notes", subtitle: "A scratchpad for thoughts. Speak or type, nothing leaves your Mac.") {
                    Button {
                        app.dictation.toggle(mode: .note)
                    } label: {
                        Label(app.dictation.state.isListening ? "Stop" : "Speak a note", systemImage: app.dictation.state.isListening ? "stop.fill" : "mic.fill")
                    }
                    .buttonStyle(.sotto(app.dictation.state.isListening ? .accent : .primary, size: .small))
                }
                .entrance(0, visible: visible)

                composer.entrance(1, visible: visible)

                if notes.isEmpty {
                    EmptyStateView(scene: .notes, title: "Capture ideas at the speed of thought",
                                   message: "Use “Quick note” from the menu bar, or type above.")
                        .frame(maxWidth: .infinity)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], spacing: 12) {
                        ForEach(notes) { note in NoteCard(note: note) }
                    }
                    .entrance(2, visible: visible)
                }
            }
            .padding(.horizontal, 36).padding(.top, 34).padding(.bottom, 40)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .modifier(AppearFlag(visible: $visible))
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Write a note…", text: $draft, axis: .vertical)
                .textFieldStyle(.plain).font(Typo.body)
                .lineLimit(1...6)
                .focused($focused)
                .onSubmit(add)
            Button("Add", action: add).buttonStyle(.sotto(.primary, size: .small))
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous).strokeBorder(focused ? Theme.inkMuted : Theme.hairline))
    }

    private func add() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        withAnimation(Motion.pick(Motion.snappy)) { context.insert(Note(body: text)) }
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
                .textFieldStyle(.plain).font(Typo.body).foregroundStyle(Brand.forest)
                .lineLimit(2...10)
                .onChange(of: note.body) { note.updatedAt = Date() }
            HStack {
                Text(note.createdAt.formatted(.relative(presentation: .named)))
                    .font(.system(size: 11)).foregroundStyle(Brand.forest.opacity(0.5))
                Spacer()
                IconButton(symbol: "doc.on.doc", help: "Copy", size: 22) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(note.body, forType: .string)
                }
                IconButton(symbol: "trash", help: "Delete", size: 22) {
                    withAnimation(Motion.pick(Motion.snappy)) { context.delete(note); try? context.save() }
                }
            }
            .opacity(hovering ? 1 : 0.0)
            .environment(\.colorScheme, .light)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .background(Color(hex: 0xFBF8E4), in: RoundedRectangle(cornerRadius: Theme.radiusL, style: .continuous))
        .rotationEffect(.degrees(hovering ? 0 : 0))
        .scaleEffect(hovering ? 1.01 : 1)
        .onHover { h in withAnimation(Motion.pick(Motion.snappy)) { hovering = h } }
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
        guard !text.isEmpty, !isResponding, app.router.canUseLanguageModel else { return }
        input = ""
        messages.append(ChatMessage(role: .user, text: text))
        messages.append(ChatMessage(role: .assistant, text: ""))
        isResponding = true
        cancel = CancelToken()
        let token = cancel
        // Small context: replay the last few turns as a transcript.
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
                emptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(model.messages) { m in
                                Bubble(message: m, thinking: model.isResponding && m.id == model.messages.last?.id && m.text.isEmpty)
                                    .id(m.id)
                                    .transition(.opacity.combined(with: .offset(y: 8)))
                            }
                        }
                        .padding(.horizontal, 36).padding(.vertical, 30)
                        .frame(maxWidth: 760)
                        .frame(maxWidth: .infinity)
                    }
                    .onChange(of: model.messages.last?.text) {
                        if let id = model.messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                    }
                }
            }
            inputBar
        }
        .animation(Motion.pick(Motion.soft), value: model.messages.count)
        .onAppear { focused = true }
        .onDisappear { app.dictation.captureHandler = nil }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            SceneArt(kind: .orb).frame(width: 220, height: 180)
            Text("Ask anything").font(Typo.serif(44)).foregroundStyle(Theme.ink)
            Text("A private assistant running on your Mac. Type, or tap the mic and speak.")
                .font(Typo.body).foregroundStyle(Theme.inkMuted)
            HStack(spacing: 8) {
                ForEach(["Draft a polite follow-up email", "Explain this like I'm five", "Give me 5 names for a podcast"], id: \.self) { s in
                    Button(s) { model.input = s; model.send(app: app) }
                        .buttonStyle(.sotto(.secondary, size: .small))
                }
            }
            .padding(.top, 6)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Message Sotto…", text: $model.input, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 14))
                .lineLimit(1...6)
                .focused($focused)
                .onSubmit { model.send(app: app) }
                .padding(.vertical, 6)
            IconButton(symbol: app.dictation.state.isListening ? "stop.circle.fill" : "mic", help: "Speak", size: 32) {
                app.dictation.captureHandler = { text in
                    model.input += (model.input.isEmpty ? "" : " ") + text
                    app.dictation.captureHandler = nil
                }
                app.dictation.toggle()
            }
            Button {
                model.isResponding ? model.stop() : model.send(app: app)
            } label: {
                Image(systemName: model.isResponding ? "stop.fill" : "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.primaryInk)
                    .frame(width: 32, height: 32)
                    .background(Theme.primaryFill, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!model.isResponding && model.input.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(focused ? Theme.inkMuted : Theme.hairline))
        .shadow(color: .black.opacity(0.04), radius: 8, y: 2)
        .padding(.horizontal, 36).padding(.bottom, 24).padding(.top, 8)
        .frame(maxWidth: 760)
    }
}

private struct Bubble: View {
    let message: ChatMessage
    let thinking: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if message.role == .user { Spacer(minLength: 80) }
            if message.role == .assistant {
                SottoMark(size: 24).padding(.top, 2)
            }
            Group {
                if thinking {
                    ThinkingDots(color: Theme.inkFaint).padding(.vertical, 6)
                } else {
                    Text(LocalizedStringKey(message.text)).textSelection(.enabled)
                }
            }
            .font(.system(size: 14))
            .foregroundStyle(message.role == .user ? Brand.forest : Theme.ink)
            .padding(.horizontal, message.role == .user ? 14 : 0).padding(.vertical, message.role == .user ? 9 : 2)
            .background(message.role == .user ? Brand.lavender : .clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            if message.role == .assistant { Spacer(minLength: 40) }
        }
    }
}
