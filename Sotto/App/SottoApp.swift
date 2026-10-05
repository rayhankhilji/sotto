import SwiftUI
import AppKit

@main
struct SottoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent()
                .environment(AppState.shared)
                .modelContainer(AppState.shared.container)
        } label: {
            MenuBarIcon(state: AppState.shared.dictation.state)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let windows = WindowManager.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        // One designed theme: Sotto always renders light, whatever the system appearance.
        NSApp.appearance = NSAppearance(named: .aqua)
        #if DEBUG
        if DebugSnapshots.runIfRequested() { return }
        #endif
        let state = AppState.shared
        OverlayController.shared.install(state: state)
        state.startServices()
        windows.showMain()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windows.showMain()
        return true
    }

    /// sotto://upgraded (back from Stripe Checkout) or sotto://activate?key=… refresh the cloud account.
    func application(_ application: NSApplication, open urls: [URL]) {
        let state = AppState.shared
        for url in urls where url.scheme == "sotto" {
            if url.host == "activate", let key = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "key" })?.value {
                Task { await state.cloud.activate(license: key) }
            } else {
                Task { await state.cloud.refresh() }
            }
            windows.showMain()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// Owns the main window (onboarding lives in it too) and toggles Dock presence with it.
@MainActor
final class WindowManager: NSObject, NSWindowDelegate {
    static let shared = WindowManager()
    private var window: NSWindow?

    func showMain() {
        if window == nil {
            let state = AppState.shared
            let root = RootView()
                .environment(state)
                .modelContainer(state.container)
            let hosting = NSHostingController(rootView: root)
            let w = NSWindow(contentViewController: hosting)
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.setContentSize(NSSize(width: 1040, height: 700))
            w.minSize = NSSize(width: 860, height: 600)
            w.center()
            w.setFrameAutosaveName("SottoMain")
            w.delegate = self
            w.isReleasedWhenClosed = false
            window = w
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        // Back to a menu-bar-only app once the window is gone.
        NSApp.setActivationPolicy(.accessory)
    }
}
