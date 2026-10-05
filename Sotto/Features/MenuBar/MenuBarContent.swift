import SwiftUI
import SwiftData

struct MenuBarIcon: View {
    let state: DictationController.State
    var body: some View {
        Image(systemName: state.isListening ? "waveform.circle.fill" : "waveform")
            .symbolRenderingMode(.hierarchical)
    }
}

/// Menu bar popover, modeled on the brand board's command menu.
struct MenuBarContent: View {
    @Environment(AppState.self) private var app
    @Query(sort: \Dictation.createdAt, order: .reverse) private var history: [Dictation]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            Divider().padding(.vertical, 4)
            MenuRow(symbol: "pencil.line", title: "Write", subtitle: "Dictate text", keys: app.prefs.hotkey.keycaps) {
                app.dictation.toggle(mode: .dictate)
            }
            MenuRow(symbol: "sparkles", title: "Edit", subtitle: "Improve or transform selection", keys: app.prefs.hotkey.commandKeycaps) {
                app.dictation.toggle(mode: .command)
            }
            MenuRow(symbol: "bubble.left", title: "Chat", subtitle: "Ask anything, on-device") {
                app.route = .chat; WindowManager.shared.showMain()
            }
            MenuRow(symbol: "note.text.badge.plus", title: "Quick note", subtitle: "Speak a note to Notes") {
                app.dictation.toggle(mode: .note)
            }
            if !history.isEmpty {
                Divider().padding(.vertical, 4)
                Text("Recent").font(Typo.micro).foregroundStyle(Theme.inkMuted).padding(.horizontal, 10)
                ForEach(history.prefix(3)) { item in
                    RecentRow(item: item)
                }
            }
            Divider().padding(.vertical, 4)
            HStack {
                Button("Open Sotto") { WindowManager.shared.showMain() }
                Spacer()
                Button("Settings") { app.showSettings = true; WindowManager.shared.showMain() }
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.sotto(.ghost, size: .small))
        }
        .padding(10)
        .frame(width: 300)
        .background(Theme.canvas)
    }

    private var header: some View {
        HStack(spacing: 10) {
            SottoMark(size: 28, animated: app.dictation.state.isListening)
            VStack(alignment: .leading, spacing: 1) {
                Text(statusTitle).font(Typo.headline).foregroundStyle(Theme.ink)
                Text(statusSubtitle).font(Typo.caption).foregroundStyle(Theme.inkMuted)
            }
            Spacer()
            if app.dictation.state.isListening { Keycap(text: "esc") }
        }
        .padding(.horizontal, 6).padding(.top, 4)
    }

    private var statusTitle: String {
        switch app.dictation.state {
        case .listening: "Listening…"
        case .processing: "Transcribing…"
        default: app.isEngineReady ? "Ready" : "Setting up"
        }
    }

    private var statusSubtitle: String {
        if app.prefs.engineMode == .local, app.downloader.isActive { return "Downloading model · \(Int(app.downloader.progress * 100))%" }
        if let reason = app.router.readiness { return reason }
        if !app.permissions.accessibility { return "Needs Accessibility access" }
        return "Hold \(app.prefs.hotkey.title) anywhere to talk"
    }
}

private struct MenuRow: View {
    let symbol: String
    let title: String
    let subtitle: String
    var keys: [String] = []
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 20).foregroundStyle(Theme.ink)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Typo.bodyMedium).foregroundStyle(Theme.ink)
                    Text(subtitle).font(Typo.caption).foregroundStyle(Theme.inkMuted)
                }
                Spacer()
                HStack(spacing: 3) { ForEach(keys, id: \.self) { Keycap(text: $0) } }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(hovering ? Theme.highlight : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct RecentRow: View {
    let item: Dictation
    @State private var copied = false
    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.text, forType: .string)
            copied = true
        } label: {
            HStack {
                Text(item.text).lineLimit(1).font(Typo.caption).foregroundStyle(Theme.ink)
                Spacer()
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 10)).foregroundStyle(Theme.inkMuted)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Copy")
    }
}
