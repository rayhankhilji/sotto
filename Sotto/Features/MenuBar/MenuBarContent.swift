import SwiftUI
import SwiftData

struct MenuBarIcon: View {
    let state: DictationController.State
    var body: some View {
        Image(systemName: state.isListening ? "waveform.circle.fill" : "waveform")
            .symbolRenderingMode(.hierarchical)
    }
}

/// Menu bar popover: status, actions with their shortcuts, recent dictations.
struct MenuBarContent: View {
    @Environment(AppState.self) private var app
    @Query(sort: \Dictation.createdAt, order: .reverse) private var history: [Dictation]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                SottoMark(size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(statusTitle).font(Typo.headline).foregroundStyle(Theme.ink)
                    Text(statusSubtitle).font(Typo.caption).foregroundStyle(Theme.ink2).lineLimit(1)
                }
                Spacer()
            }
            .padding(8)
            RowDivider().padding(.vertical, 4)
            MenuAction(symbol: "mic", title: "Dictate", keys: app.prefs.shortcuts.glyphs(.pushToTalk)) { app.dictation.toggle(mode: .dictate) }
            MenuAction(symbol: "wand.and.sparkles", title: "Command", keys: app.prefs.shortcuts.glyphs(.commandMode)) { app.dictation.toggle(mode: .command) }
            MenuAction(symbol: "square.and.pencil", title: "Quick note", keys: app.prefs.shortcuts.glyphs(.quickNote)) { app.dictation.toggle(mode: .note) }
            MenuAction(symbol: "doc.on.clipboard", title: "Paste last transcript", keys: app.prefs.shortcuts.glyphs(.pasteLast)) { app.dictation.trigger(.pasteLast) }
            if !history.isEmpty {
                RowDivider().padding(.vertical, 4)
                SectionLabel(text: "Recent").padding(.horizontal, 8).padding(.bottom, 2)
                ForEach(history.prefix(3)) { item in RecentRow(item: item) }
            }
            RowDivider().padding(.vertical, 4)
            HStack(spacing: 4) {
                Button("Open Sotto") { WindowManager.shared.showMain() }
                Button("Settings") { app.showSettings = true; WindowManager.shared.showMain() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.sotto(.ghost, size: .small))
        }
        .padding(8)
        .frame(width: 310)
        .background(Theme.canvas)
    }

    private var statusTitle: String {
        switch app.dictation.state {
        case .listening: "Listening…"
        case .processing: "Working…"
        default: app.isEngineReady ? "Ready" : "Almost ready"
        }
    }

    private var statusSubtitle: String {
        if app.prefs.engineMode == .local, app.downloader.isActive { return "Downloading model · \(Int(app.downloader.progress * 100))%" }
        if !app.permissions.accessibility { return "Needs Accessibility access" }
        if let reason = app.router.readiness { return reason }
        return "Hold \(app.prefs.talkKeyName) anywhere to talk"
    }
}

private struct MenuAction: View {
    let symbol: String
    let title: String
    var keys: [String] = []
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 18).foregroundStyle(Theme.ink2)
                Text(title).font(Typo.body).foregroundStyle(Theme.ink)
                Spacer()
                KeysView(keys: keys)
            }
            .padding(.horizontal, 8).frame(height: 32)
            .background(hovering ? Theme.surfaceMuted : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct RecentRow: View {
    let item: Dictation
    @State private var copied = false
    @State private var hovering = false
    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.text, forType: .string)
            withAnimation(Motion.pick(Motion.pop)) { copied = true }
        } label: {
            HStack {
                Text(item.text).lineLimit(1).font(Typo.caption).foregroundStyle(Theme.ink)
                Spacer()
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 10)).foregroundStyle(Theme.ink3)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(hovering ? Theme.surfaceMuted : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Copy")
    }
}
