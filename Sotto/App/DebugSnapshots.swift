#if DEBUG
import SwiftUI
import SwiftData

/// Debug-only visual QA without driving the UI:
///   `Sotto --snapshot <dir> [--dark]` renders every screen to PNGs via offscreen windows, then quits.
///   `Sotto --export-icon <dir>` renders the vector app icon at 1024 px.
@MainActor
enum DebugSnapshots {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--export-icon"), i + 1 < args.count {
            exportIcon(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return false }
        let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dark = args.contains("--dark")
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let app = AppState.shared
        Motion.snapshotting = true
        let savedName = app.prefs.userName, savedStep = app.prefs.onboardingStep, savedMode = app.prefs.engineMode

        func shoot<V: View>(_ name: String, size: CGSize = CGSize(width: 1040, height: 700), wait: Double = 0.9, _ view: V) {
            let root = view.environment(app).modelContainer(app.container)
                .frame(width: size.width, height: size.height)
                .background(Theme.canvas)
            let host = NSHostingView(rootView: root)
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            window.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(wait))
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: dir.appendingPathComponent("\(name)\(dark ? "-dark" : "").png"))
            }
            window.orderOut(nil)
        }

        app.prefs.userName = savedName.isEmpty ? "Alex" : savedName
        for step in OnboardingStep.allCases {
            if step == .model { app.prefs.engineMode = .local } else if step == .engine { app.prefs.engineMode = .cloud }
            app.prefs.onboardingStep = step.rawValue
            shoot(String(format: "onb-%02d-%@", step.rawValue, "\(step)"), wait: 1.3, OnboardingFlow())
        }
        app.prefs.engineMode = .cloud
        for route in MainRoute.allCases {
            app.route = route
            shoot("main-\(route.rawValue)", MainView())
        }
        for tab in SettingsTab.allCases {
            app.settingsTab = tab
            shoot("settings-\(tab.rawValue)", size: CGSize(width: 760, height: 540), SettingsView())
        }
        shoot("paywall", size: CGSize(width: 760, height: 520), PaywallView())
        shoot("menubar", size: CGSize(width: 300, height: 420), MenuBarContent())
        shoot("scenes", size: CGSize(width: 1200, height: 640), wait: 2.0, SceneGallery())
        app.prefs.userName = savedName
        app.prefs.onboardingStep = savedStep
        app.prefs.engineMode = savedMode
        exit(0)
    }

    private static func exportIcon(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let icon = SottoMark(size: 824).shadow(color: .black.opacity(0.28), radius: 18, y: 10)
            .frame(width: 1024, height: 1024)
        let r = ImageRenderer(content: icon)
        r.scale = 1
        if let cg = r.cgImage {
            try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?
                .write(to: dir.appendingPathComponent("icon-1024.png"))
        }
    }
}

/// Every scene + bar state on one sheet, for design review.
private struct SceneGallery: View {
    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 16) {
                ForEach(Array([SceneKind.orb, .polish, .apps, .keycap(["fn"]), .privacy, .cloud].enumerated()), id: \.offset) { _, k in
                    SceneArt(kind: k).frame(width: 180, height: 150).background(Brand.lilac, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            HStack(spacing: 16) {
                ForEach(Array([SceneKind.dictionary, .snippets, .notes, .celebrate, .download(progress: 0.62), .mic(level: 0.6)].enumerated()), id: \.offset) { _, k in
                    SceneArt(kind: k).frame(width: 180, height: 150).background(Color(hex: 0xF1EDE1), in: RoundedRectangle(cornerRadius: 16))
                }
            }
            HStack(spacing: 24) {
                SottoMark(size: 96)
                SottoMark(size: 48)
                SottoMark(size: 22)
                Wordmark(size: 54)
                MiniBar(listening: true)
            }
        }
        .padding(24)
    }
}
#endif
