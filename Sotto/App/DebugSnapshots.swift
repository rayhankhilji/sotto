#if DEBUG
import SwiftUI
import SwiftData

/// `Sotto --snapshot <dir>` renders every screen offscreen to PNGs, then quits. Used for visual QA
/// without driving the UI.
@MainActor
enum DebugSnapshots {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return false }
        let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dark = args.contains("--dark")
        let app = AppState.shared
        Motion.snapshotting = true
        let savedName = app.prefs.userName, savedStep = app.prefs.onboardingStep

        func render<V: View>(_ name: String, size: CGSize = CGSize(width: 1040, height: 700), _ view: V) {
            let root = view
                .environment(app)
                .modelContainer(app.container)
                .frame(width: size.width, height: size.height)
                .background(Theme.canvas)
                .environment(\.colorScheme, dark ? .dark : .light)
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let renderer = ImageRenderer(content: root)
            renderer.scale = 2
            guard let cg = renderer.cgImage else { return }
            let rep = NSBitmapImageRep(cgImage: cg)
            try? rep.representation(using: .png, properties: [:])?
                .write(to: dir.appendingPathComponent("\(name)\(dark ? "-dark" : "").png"))
        }

        app.prefs.userName = app.prefs.userName.isEmpty ? "Alex" : app.prefs.userName
        for step in OnboardingStep.allCases {
            app.prefs.onboardingStep = step.rawValue
            render(String(format: "onb-%02d-%@", step.rawValue, "\(step)"), OnboardingFlow())
        }
        app.prefs.userName = savedName
        app.prefs.onboardingStep = savedStep
        for route in MainRoute.allCases {
            app.route = route
            render("main-\(route.rawValue)", MainView())
        }
        for tab in SettingsTab.allCases {
            app.settingsTab = tab
            render("settings-\(tab.rawValue)", size: CGSize(width: 760, height: 540), SettingsView())
        }
        render("menubar", size: CGSize(width: 300, height: 380), MenuBarContent())
        render("bar-states", size: CGSize(width: 460, height: 120), SottoBar())
        exit(0)
    }
}
#endif
