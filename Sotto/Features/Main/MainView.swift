import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()
            if app.prefs.onboardingComplete {
                MainView().transition(.opacity.combined(with: .scale(scale: 0.99)))
            } else {
                OnboardingFlow().transition(.opacity)
            }
        }
        .animation(Motion.pick(Motion.glide), value: app.prefs.onboardingComplete)
        .frame(minWidth: 900, minHeight: 620)
    }
}

struct MainView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var app = app
        HStack(spacing: 0) {
            Sidebar().frame(width: 220)
            ZStack {
                Theme.surface
                content
                    .id(app.route)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)).combined(with: .softBlur),
                                            removal: .opacity))
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
            .padding(.top, 10).padding(.trailing, 10).padding(.bottom, 10)
        }
        .background(Theme.canvas)
        .animation(Motion.pick(Motion.glide), value: app.route)
        .sheet(isPresented: $app.showSettings) { SettingsView().environment(app) }
        .sheet(isPresented: $app.showPaywall) { PaywallView().environment(app) }
        .sheet(isPresented: $app.showDemo) { DemoSheet().environment(app) }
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

// MARK: - Sidebar

private struct Sidebar: View {
    @Environment(AppState.self) private var app
    @Namespace private var ns

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                SottoMark(size: 24)
                Wordmark(size: 26)
            }
            .padding(.leading, 14)
            .padding(.top, 46)
            .padding(.bottom, 20)

            ForEach(MainRoute.allCases) { route in
                NavItem(symbol: route.symbol, title: route.title, selected: app.route == route, ns: ns) {
                    app.route = route
                }
            }
            Spacer()
            PlanWidget()
                .padding(.horizontal, 4)
                .padding(.bottom, 10)
            NavItem(symbol: "gearshape", title: "Settings", selected: false, ns: ns) { app.showSettings = true }
            NavItem(symbol: "keyboard", title: "Shortcuts", selected: false, ns: ns) {
                app.settingsTab = .shortcuts; app.showSettings = true
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
    }
}

private struct NavItem: View {
    let symbol: String
    let title: String
    let selected: Bool
    let ns: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                    .frame(width: 18)
                    .symbolEffect(.bounce, value: selected)
                Text(title).font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                Spacer()
            }
            .foregroundStyle(selected ? Theme.ink : (hovering ? Theme.ink : Theme.ink2))
            .padding(.horizontal, 10).frame(height: 34)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.surface)
                        .elevation(1)
                        .matchedGeometryEffect(id: "nav", in: ns)
                } else if hovering {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.surfaceMuted)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.pick(Motion.morph), value: selected)
        .animation(Motion.fade, value: hovering)
    }
}

/// Plan / engine status, à la Wispr's "2,000 words remaining" card.
private struct PlanWidget: View {
    @Environment(AppState.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch app.prefs.engineMode {
            case .cloud:
                if app.cloud.isPro {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles").foregroundStyle(Theme.irisInk)
                        Text("Sotto Pro").font(Typo.headline).foregroundStyle(Theme.ink)
                    }
                    Text("Unlimited cloud dictation").font(Typo.caption).foregroundStyle(Theme.ink2)
                } else {
                    let used = app.cloud.account?.wordsUsed ?? 0
                    let limit = app.cloud.account?.wordsLimit ?? 2000
                    Text("\((limit - used).formatted()) words left")
                        .font(Typo.headline).foregroundStyle(Theme.irisInk)
                        .contentTransition(.numericText())
                    Text("Free every week. Unlimited with Pro.").font(Typo.caption).foregroundStyle(Theme.ink2)
                    ProgressLine(progress: min(1, Double(used) / Double(max(1, limit))))
                    Button("Upgrade to Pro") { app.showPaywall = true }
                        .buttonStyle(.sotto(.primary, size: .small))
                        .padding(.top, 2)
                }
            case .local:
                HStack(spacing: 7) {
                    Circle().fill(app.isModelReady ? Theme.success : Brand.iris).frame(width: 7, height: 7)
                    Text(app.activeTier.map { "\($0.name) · on device" } ?? "On device").font(Typo.headline).foregroundStyle(Theme.ink)
                }
                if app.downloader.isActive {
                    ProgressLine(progress: app.downloader.progress)
                    Text("Downloading · \(Int(app.downloader.progress * 100))%").font(Typo.caption).foregroundStyle(Theme.ink2)
                } else {
                    Text(app.isModelReady ? "Private, offline, free forever" : "Model not downloaded").font(Typo.caption).foregroundStyle(Theme.ink2)
                }
            case .byok:
                HStack(spacing: 7) {
                    Circle().fill(app.isEngineReady ? Theme.success : Brand.ember).frame(width: 7, height: 7)
                    Text("Your Groq key").font(Typo.headline).foregroundStyle(Theme.ink)
                }
                Text(app.isEngineReady ? "Unlimited via Groq" : "Add your key in Settings").font(Typo.caption).foregroundStyle(Theme.ink2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.irisWash.opacity(app.prefs.engineMode == .cloud && !app.cloud.isPro ? 1 : 0), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .background(Theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(Motion.pick(Motion.glide), value: app.prefs.engineMode)
    }
}

// MARK: - Page chrome

/// Page header: serif title, subtitle, trailing controls.
struct PageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Typo.serif(36)).foregroundStyle(Theme.ink)
                if let subtitle { Text(subtitle).font(Typo.body).foregroundStyle(Theme.ink2) }
            }
            Spacer()
            trailing
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) { self.init(title: title, subtitle: subtitle) { EmptyView() } }
}

/// Standard scrolling page with consistent margins.
struct Page<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) { content }
                .padding(.horizontal, 40).padding(.top, 38).padding(.bottom, 48)
                .frame(maxWidth: 940)
                .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
    }
}

/// "See how it works": a full product demo sheet.
struct DemoSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var app
    @State private var tab = 0
    @State private var demo = DemoDriver(.dictate(heard: "", written: ""))

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                SegmentedTabs(items: [(0, "Dictate"), (1, "Hands-free"), (2, "Command"), (3, "Bar")], selection: $tab)
                Spacer()
                IconButton(symbol: "xmark", help: "Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(16)
            ProductDemo(driver: demo, showKey: tab != 3)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding([.horizontal, .bottom], 16)
            Text(caption).font(Typo.body).foregroundStyle(Theme.ink2).padding(.bottom, 18)
                .contentTransition(.opacity)
        }
        .frame(width: 720, height: 560)
        .background(Theme.canvas)
        .onAppear(perform: update)
        .onChange(of: tab) { update() }
    }

    private var caption: String {
        switch tab {
        case 0: "Hold \(app.prefs.talkKeyName), speak, let go. Sotto cleans it up and types it."
        case 1: "Double-tap \(app.prefs.talkKeyName) to talk without holding. Tap again, or click ✓, to finish."
        case 2: "Select text, hold \(app.prefs.shortcuts.glyphs(.commandMode).joined(separator: " ")) and say what to change."
        default: "Hover the bar at the bottom of your screen for quick actions."
        }
    }

    private func update() {
        demo.setKeys(talk: app.prefs.shortcuts.glyphs(.pushToTalk), command: app.prefs.shortcuts.glyphs(.commandMode))
        switch tab {
        case 0: demo.script = .dictate(heard: "", written: "Sounds good! I'll send the final copy over in five minutes.")
        case 1: demo.script = .handsFree(written: "Here's the plan: ship on Tuesday, review Monday at 3.")
        case 2: demo.script = .command(before: "hey can u send me the copy by friday thx",
                                       after: "Hi! Could you send me the final copy by Friday? Thank you!")
        default: demo.script = .hoverTools
        }
        demo.start()
    }
}
