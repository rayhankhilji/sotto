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
            Sidebar().frame(width: 232)
            ZStack {
                Theme.surface
                content
                    .id(app.route)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 10)).combined(with: .softBlur),
                                            removal: .opacity.animation(.easeOut(duration: 0.1))))
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
            .shadow(color: .black.opacity(0.04), radius: 8, y: 2)
            .padding(.top, 8).padding(.trailing, 8).padding(.bottom, 8)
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
        VStack(alignment: .leading, spacing: 3) {
            Wordmark(size: 19)
                .padding(.leading, 12)
                .padding(.top, 50)
                .padding(.bottom, 22)

            ForEach(MainRoute.allCases) { route in
                NavItem(symbol: route.symbol, title: route.title, selected: app.route == route, ns: ns) {
                    app.route = route
                }
            }
            Spacer()
            PlanWidget()
                .padding(.bottom, 12)
            ProfileRow()
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 14)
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
                    .font(.system(size: 14, weight: .regular))
                    .frame(width: 20)
                    .symbolEffect(.bounce, value: selected)
                Text(title).font(.system(size: 14, weight: selected ? .medium : .regular))
                Spacer()
            }
            .foregroundStyle(selected || hovering ? Theme.ink : Theme.ink2)
            .padding(.horizontal, 10).frame(height: 36)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.selection)
                        .matchedGeometryEffect(id: "nav", in: ns)
                } else if hovering {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surfaceHover.opacity(0.6))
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

/// Avatar, name, plan and the settings gear (Willow's footer).
private struct ProfileRow: View {
    @Environment(AppState.self) private var app
    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Color(hex: 0x9C8CFF), Brand.violet], startPoint: .topLeading, endPoint: .bottomTrailing))
                Text(String(app.prefs.firstName.prefix(1)).uppercased())
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.prefs.userName.isEmpty ? "You" : app.prefs.userName)
                    .font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(planName).font(.system(size: 12)).foregroundStyle(Theme.ink2)
            }
            Spacer(minLength: 4)
            IconButton(symbol: "gearshape", help: "Settings", size: 30) { app.showSettings = true }
        }
        .padding(.horizontal, 6)
    }

    private var planName: String {
        switch app.prefs.engineMode {
        case .cloud: app.cloud.isPro ? "Pro plan" : "Free plan"
        case .local: "On this Mac"
        case .byok: "Your Groq key"
        }
    }
}

/// Plan / engine status card (Willow's "Free plan · Upgrade").
private struct PlanWidget: View {
    @Environment(AppState.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch app.prefs.engineMode {
            case .cloud:
                if app.cloud.isPro {
                    Label("Sotto Pro", systemImage: "sparkles").font(Typo.headline).foregroundStyle(Theme.ink)
                    Text("Unlimited cloud dictation.").font(Typo.caption).foregroundStyle(Theme.ink2)
                } else {
                    let used = app.cloud.account?.wordsUsed ?? 0
                    let limit = app.cloud.account?.wordsLimit ?? 2000
                    Text("Free plan").font(Typo.headline).foregroundStyle(Theme.ink)
                    Text("\((limit - used).formatted()) of \(limit.formatted()) words left this week.")
                        .font(Typo.caption).foregroundStyle(Theme.ink2)
                        .contentTransition(.numericText())
                    ProgressLine(progress: min(1, Double(used) / Double(max(1, limit))))
                        .padding(.vertical, 4)
                    Button { app.showPaywall = true } label: { Label("Upgrade", systemImage: "bolt.fill") }
                        .buttonStyle(.sotto(.secondary, size: .regular, fullWidth: true))
                }
            case .local:
                HStack(spacing: 7) {
                    Circle().fill(app.isModelReady ? Theme.success : Brand.violet).frame(width: 7, height: 7)
                    Text(app.activeTier.map { "Sotto \($0.name)" } ?? "On device").font(Typo.headline).foregroundStyle(Theme.ink)
                }
                if app.downloader.isActive {
                    ProgressLine(progress: app.downloader.progress).padding(.vertical, 3)
                    Text("Downloading · \(Int(app.downloader.progress * 100))%").font(Typo.caption).foregroundStyle(Theme.ink2)
                } else {
                    Text(app.isModelReady ? "Private and offline. Free forever." : "Model not downloaded yet.")
                        .font(Typo.caption).foregroundStyle(Theme.ink2)
                }
            case .byok:
                HStack(spacing: 7) {
                    Circle().fill(app.isEngineReady ? Theme.success : Brand.ember).frame(width: 7, height: 7)
                    Text("Groq").font(Typo.headline).foregroundStyle(Theme.ink)
                }
                Text(app.isEngineReady ? "Unlimited with your own key." : "Add your key in Settings.").font(Typo.caption).foregroundStyle(Theme.ink2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0xF3F0FF), Color(hex: 0xECE8FC)], startPoint: .top, endPoint: .bottom))
        }
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Brand.violetSoft.opacity(0.6)))
        .animation(Motion.pick(Motion.glide), value: app.prefs.engineMode)
    }
}

// MARK: - Page chrome

/// Page header: title, subtitle, trailing controls.
struct PageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 24, weight: .semibold)).tracking(-0.5).foregroundStyle(Theme.ink)
                if let subtitle { Text(subtitle).font(.system(size: 14.5)).foregroundStyle(Theme.ink2).lineSpacing(2) }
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
    var spacing: CGFloat = 28
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) { content }
                .padding(.horizontal, 44).padding(.top, 40).padding(.bottom, 48)
                .frame(maxWidth: 980)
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
            ProductDemo(driver: demo, app: tab == 2 ? .mail : (tab == 1 ? .notes : .chat), showKey: tab != 3,
                        userName: app.prefs.firstName.isEmpty ? "Alex" : app.prefs.firstName)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding([.horizontal, .bottom], 16)
            Text(caption).font(Typo.body).foregroundStyle(Theme.ink2).padding(.bottom, 18)
                .contentTransition(.opacity)
        }
        .frame(width: 760, height: 620)
        .background(Theme.surface)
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
        case 1: demo.script = .handsFree(written: "Podcast idea: interview founders about the first thing they ever built. Short episodes, weekly.")
        case 2: demo.script = .command(before: "hey maya heres the copy lmk if its ok, can we ship tmrw",
                                       after: "Hi Maya,\n\nHere's the final launch copy. Let me know if it looks good. Could we ship it tomorrow?\n\nThanks!")
        default: demo.script = .hoverTools
        }
        demo.start()
    }
}
