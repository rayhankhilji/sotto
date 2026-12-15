import AppKit
import SottoUI

@main
enum SottoMain {
    /// The delegate must outlive `run()`; NSApplication only holds it weakly.
    @MainActor static var delegate: AppDelegate?

    @MainActor static func main() {
        // A write to a daemon that just died must fail with EPIPE (ProcessTransport.send throws and the
        // client restarts it), not kill the app with SIGPIPE.
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            Theme.registerFonts()
            let examples = args.firstIndex(of: "--examples").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
            exit(Snapshot.run(to: URL(fileURLWithPath: args[i + 1]), examples: examples.map(URL.init(fileURLWithPath:))))
        }
        let delegate = AppDelegate()
        Self.delegate = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: AppController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Theme.registerFonts()
        let controller = AppController()
        self.controller = controller
        controller.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.shutdown()
    }

    /// Clicking the app in Finder or Spotlight while it runs opens the main window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.showWindow(.history)
        return false
    }
}
