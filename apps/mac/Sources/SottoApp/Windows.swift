import AppKit
import SottoUI
import SwiftUI

/// The main window and onboarding. The app is a menu bar app (LSUIElement); it shows in the Dock and
/// takes a menu bar only while one of these windows is open.
@MainActor
final class WindowManager: NSObject, NSWindowDelegate {
    private let model: AppModel
    private var main: NSWindow?
    private var onboarding: NSWindow?

    init(model: AppModel) {
        self.model = model
    }

    var onboardingVisible: Bool { onboarding?.isVisible ?? false }

    /// Opens the window on `section`, or with the settings sheet on `settings`.
    /// Does nothing while onboarding is on screen: the main window is never ordered in front of or behind it.
    func showMain(_ section: AppModel.Section? = nil, settings: AppModel.SettingsPane? = nil) {
        guard !onboardingVisible else { return }
        if let section { model.section = section }
        if let settings { model.settingsPane = settings }
        let window = main ?? makeMain()
        main = window
        bringForward(window)
    }

    /// Brings onboarding forward. `alone` (the first run) orders out any main window, so onboarding is the only
    /// window until it finishes.
    func showOnboarding(alone: Bool) {
        let first = !(onboarding?.isVisible ?? false)
        let window = onboarding ?? makeOnboarding()
        onboarding = window
        if alone { main?.orderOut(nil) }
        if first { window.center() }
        bringForward(window)
    }

    func closeOnboarding() {
        onboarding?.close()
    }

    private func bringForward(_ window: NSWindow) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeMain() -> NSWindow {
        let controller = NSHostingController(rootView: MainWindowView(model: model))
        controller.sceneBridgingOptions = []
        let window = NSWindow(contentViewController: controller)
        // The sidebar runs under the traffic lights; the content panel sits inset beside it.
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "Sotto"
        window.isMovableByWindowBackground = true
        window.setContentSize(MainWindowView.size)
        window.minSize = NSSize(width: 860, height: 580)
        window.setFrameAutosaveName("SottoMainV3")
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    private func makeOnboarding() -> NSWindow {
        let controller = NSHostingController(rootView: OnboardingView(model: model))
        // The window follows the view's fixed size.
        controller.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "Welcome to Sotto"
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        return window
    }

    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        let others = [main, onboarding].compactMap { $0 }.filter { $0 !== closing && $0.isVisible }
        if others.isEmpty { NSApp.setActivationPolicy(.accessory) }
        updateOnScreen(closing: closing)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        updateOnScreen(closing: nil)
    }

    /// Image textures animate only while a window that shows them can be seen (not closed, minimised, hidden
    /// or covered).
    private func updateOnScreen(closing: NSWindow?) {
        SlotTextures.shared.onScreen = [main, onboarding].contains { window in
            guard let window, window !== closing else { return false }
            return window.isVisible && window.occlusionState.contains(.visible)
        }
    }
}

/// The app's menus while a window is open: without an Edit menu, ⌘C, ⌘V and ⌘Z don't reach text fields.
@MainActor
enum MainMenu {
    static func install(settings: Selector, target: AnyObject) {
        let bar = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let prefs = NSMenuItem(title: "Settings…", action: settings, keyEquivalent: ",")
        prefs.target = target
        appMenu.addItem(prefs)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Hide Sotto", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(NSMenuItem(title: "Quit Sotto", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        bar.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        bar.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowItem.submenu = windowMenu
        bar.addItem(windowItem)
        NSApp.mainMenu = bar
        NSApp.windowsMenu = windowMenu
    }
}
