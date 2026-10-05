import SwiftUI

struct MainView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var app = app
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: 214)
            ZStack {
                Theme.canvas
                content
                    .id(app.route)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline))
            .padding(.vertical, 8).padding(.trailing, 8)
        }
        .background(Theme.sidebar)
        .animation(Motion.pick(Motion.snappy), value: app.route)
        .sheet(isPresented: $app.showSettings) {
            SettingsView().environment(app)
        }
        .sheet(isPresented: $app.showPaywall) {
            PaywallView().environment(app)
        }
    }

    @ViewBuilder private var content: some View {
        switch app.route {
        case .home: HomeView()
        case .dictionary: DictionaryView()
        case .snippets: SnippetsView()
        case .style: StyleView()
        case .notes: NotesView()
        case .chat: ChatView()
        }
    }
}

private struct Sidebar: View {
    @Environment(AppState.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                SottoMark(size: 26)
                Wordmark(size: 28)
            }
            .padding(.horizontal, 12)
            .padding(.top, 40)
            .padding(.bottom, 22)
            ForEach(MainRoute.allCases) { route in
                SidebarItem(route: route, selected: app.route == route) { app.route = route }
            }
            Spacer()
            EngineStatusChip()
                .padding(.bottom, 6)
            SidebarButton(symbol: "gearshape", title: "Settings") { app.showSettings = true }
            SidebarButton(symbol: "questionmark.circle", title: "Shortcuts") {
                app.settingsTab = .shortcuts; app.showSettings = true
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 14)
    }
}

private struct SidebarItem: View {
    let route: MainRoute
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: route.symbol)
                    .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                    .frame(width: 20)
                Text(route.title).font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                Spacer()
            }
            .foregroundStyle(selected ? Theme.ink : Theme.inkMuted)
            .padding(.horizontal, 10).frame(height: 34)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.surface)
                        .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
                } else if hovering {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.surface.opacity(0.5))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.fade, value: hovering)
    }
}

private struct SidebarButton: View {
    let symbol: String
    let title: String
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 20)
                Text(title).font(.system(size: 13))
                Spacer()
            }
            .foregroundStyle(hovering ? Theme.ink : Theme.inkMuted)
            .padding(.horizontal, 10).frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Engine status at the bottom of the sidebar: cloud usage meter, or local model state.
private struct EngineStatusChip: View {
    @Environment(AppState.self) private var app
    var body: some View {
        if app.prefs.engineMode == .cloud {
            CloudUsageMeter(compact: true)
                .padding(10)
                .background(Theme.surface.opacity(0.7), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        } else {
            localChip
        }
    }

    private var localChip: some View {
        Button {
            app.settingsTab = app.prefs.engineMode == .local ? .models : .engine; app.showSettings = true
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle().fill(dot).frame(width: 7, height: 7)
                    Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.ink)
                    Spacer()
                }
                Text(subtitle).font(.system(size: 10.5)).foregroundStyle(Theme.inkMuted).lineLimit(2)
                if app.downloader.isActive {
                    DownloadBar(progress: app.downloader.progress).frame(height: 5)
                }
            }
            .padding(10)
            .background(Theme.surface.opacity(0.7), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var dot: Color {
        if !app.permissions.accessibility { return Brand.orange }
        return app.isEngineReady ? Theme.success : Brand.lavender
    }
    private var title: String {
        if app.prefs.engineMode == .byok { return "Your Groq key" }
        guard let tier = app.activeTier else { return "No model" }
        return "\(tier.name) model"
    }
    private var subtitle: String {
        if app.downloader.isActive { return "Downloading · \(Int(app.downloader.progress * 100))%" }
        if !app.permissions.accessibility { return "Allow Accessibility to use your shortcut" }
        if app.prefs.engineMode == .byok { return app.isEngineReady ? "Cloud via Groq · Unlimited" : "Add your key in Settings" }
        return app.isModelReady ? "On-device · Free forever" : "Not downloaded"
    }
}

/// Common page header used by every main screen.
struct PageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Typo.serif(38)).foregroundStyle(Theme.ink)
                if let subtitle { Text(subtitle).font(Typo.body).foregroundStyle(Theme.inkMuted) }
            }
            Spacer()
            trailing
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}
