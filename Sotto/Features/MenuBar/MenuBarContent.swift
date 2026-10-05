import SwiftUI
import AppKit
import SwiftData

/// The Sotto "s" and voice dot as a menu bar template image (matches the app icon). While listening it
/// becomes the solid tile, so you can see at a glance that Sotto is hearing you.
struct MenuBarIcon: View {
    let state: DictationController.State
    var body: some View {
        Image(nsImage: state.isListening ? MenuBarGlyph.tile : MenuBarGlyph.plain)
    }
}

@MainActor
enum MenuBarGlyph {
    static let plain = make(tile: false)
    static let tile = make(tile: true)

    private static func make(tile: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let font = BrandFont.nsFont(size: tile ? 14.5 : 17, weight: 780)
            let s = NSAttributedString(string: "s", attributes: [.font: font, .foregroundColor: NSColor.black])
            let glyph = s.size()
            let origin = NSPoint(x: (rect.width - glyph.width) / 2 - (tile ? 0.6 : 1.2),
                                 y: (rect.height - glyph.height) / 2 + (tile ? 0.9 : 1.3))
            let dot = tile ? NSRect(x: 11.6, y: 10.6, width: 2.8, height: 2.8) : NSRect(x: 12.9, y: 10.4, width: 3.3, height: 3.3)
            if tile {
                // Solid tile with the mark knocked out.
                NSColor.black.setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4.8, yRadius: 4.8).fill()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                s.draw(at: origin)
                NSBezierPath(ovalIn: dot).fill()
            } else {
                s.draw(at: origin)
                NSColor.black.setFill()
                NSBezierPath(ovalIn: dot).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Sotto"
        return image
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
