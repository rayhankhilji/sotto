import AppKit
import SwiftUI
import SottoKit
import SottoUI

/// The menu bar item (BRAND.md): the small cut of the Breath mark as a template image, cropped like
/// design/icon/menubar/SottoTemplate.svg. Idle is design's pixel-fitted PNG (bundled by `bundle.sh`); while
/// listening the mark's ink follows the voice, and while compiling it breathes. The menu: the connected plans'
/// limit meters (SPEC §4.8), the last three prompts, Open Sotto, Usage, Pause, Quit. Nothing else.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    enum Look: Equatable { case idle, listening, compiling }

    struct Actions {
        var recent: () -> [HistoryEntry]
        var copy: (HistoryEntry) -> Void
        var insertAgain: (HistoryEntry) -> Void
        var open: () -> Void
        var isPaused: () -> Bool
        var setPaused: (Bool) -> Void
        /// The plans' windows as last read, and a fresh read for when the menu opens.
        var plans: () -> [TokenUsage.Plan]
        var refreshUsage: () -> Void
        var openUsage: () -> Void
    }

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let actions: Actions
    private var look: Look = .idle
    private var breathe: Task<Void, Never>?
    private var shownStep: Int?
    /// The mark's ink at each step: 0 is the mark at rest; the rest are the pulse's steps, from faint to full.
    private static let steps: [Double] = [1, 0.4, 0.55, 0.7, 0.85, 1]
    private lazy var images = Self.steps.enumerated().map { i, ink in i == 0 ? Self.idle() : Self.mark(ink: ink) }

    init(actions: Actions) {
        self.actions = actions
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        item.button?.setAccessibilityLabel("Sotto")
        show(step: 0)
    }

    func set(_ new: Look) {
        guard new != look else { return }
        look = new
        breathe?.cancel()
        breathe = nil
        switch new {
        case .idle: show(step: 0)
        case .listening: show(step: 2)
        case .compiling:
            show(step: 3)
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            // Breathes at the instrument's 0.9 s period, a few frames a second: a menu bar needs no more.
            breathe = Task { [weak self] in
                var t = 0.0
                while !Task.isCancelled {
                    let phase = 0.5 - 0.5 * cos(2 * Double.pi * t / 0.9)
                    self?.show(step: 2 + Int((phase * 3).rounded()))
                    t += 0.1
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
    }

    /// The voice level while listening (30 Hz); the image only changes when the step does.
    func level(_ level: Double) {
        guard look == .listening, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        show(step: 1 + Int((min(max(level, 0), 1) * Double(Self.steps.count - 2)).rounded()))
    }

    private func show(step: Int) {
        guard step != shownStep else { return }
        shownStep = step
        item.button?.image = images[step]
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        actions.refreshUsage()
        let plans = actions.plans()
        if plans.contains(where: { $0.windows != nil }) {
            let meters = NSHostingView(rootView: UsageMenuMeters(plans: plans))
            meters.frame = NSRect(origin: .zero, size: meters.fittingSize)
            let item = NSMenuItem()
            item.view = meters
            menu.addItem(item)
            menu.addItem(.separator())
        }
        for entry in actions.recent().prefix(3) {
            let title = Self.truncate(entry.utterance, to: 48)
            let copy = NSMenuItem(title: title, action: #selector(copyEntry(_:)), keyEquivalent: "")
            copy.target = self
            copy.representedObject = entry.id
            copy.toolTip = "Click to copy the prompt. Option-click to insert it again."
            menu.addItem(copy)
            let insert = NSMenuItem(title: "Insert again: \(title)", action: #selector(insertEntry(_:)), keyEquivalent: "")
            insert.target = self
            insert.representedObject = entry.id
            insert.isAlternate = true
            insert.keyEquivalentModifierMask = .option
            menu.addItem(insert)
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let open = NSMenuItem(title: "Open Sotto", action: #selector(openMain), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        let usage = NSMenuItem(title: "Usage", action: #selector(openUsage), keyEquivalent: "")
        usage.target = self
        menu.addItem(usage)
        let pause = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "")
        pause.target = self
        pause.state = actions.isPaused() ? .on : .off
        menu.addItem(pause)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Sotto", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func copyEntry(_ sender: NSMenuItem) {
        if let entry = entry(sender) { actions.copy(entry) }
    }

    @objc private func insertEntry(_ sender: NSMenuItem) {
        if let entry = entry(sender) { actions.insertAgain(entry) }
    }

    @objc private func openMain() { actions.open() }
    @objc private func openUsage() { actions.openUsage() }
    @objc private func togglePause() { actions.setPaused(!actions.isPaused()) }

    private func entry(_ sender: NSMenuItem) -> HistoryEntry? {
        guard let id = sender.representedObject as? UUID else { return nil }
        return actions.recent().first { $0.id == id }
    }

    private static func truncate(_ s: String, to n: Int) -> String {
        let line = s.split(separator: "\n").first.map(String.init) ?? s
        return line.count > n ? String(line.prefix(n - 1)) + "…" : line
    }

    /// Design's menu bar template (`Resources/SottoTemplate-16pt.png` and its @2x), else the drawn small cut.
    nonisolated static func idle() -> NSImage {
        guard let image = Bundle.main.image(forResource: "SottoTemplate-16pt") else { return mark(ink: 1) }
        image.isTemplate = true
        image.accessibilityDescription = "Sotto"
        return image
    }

    /// The small cut filled as a 16 pt tall template image (BRAND.md's menu bar size), cropped to
    /// `Logo.markSmallBox`, its ink at `ink` opacity.
    nonisolated static func mark(ink: Double) -> NSImage {
        let box = Logo.markSmallBox
        let height = 16.0
        let size = NSSize(width: (height * box.width / box.height).rounded(), height: height)
        let image = NSImage(size: size, flipped: true, drawingHandler: { rect in
            let s = rect.height / box.height
            let x0 = (rect.width - box.width * s) / 2
            func map(_ p: Logo.Point) -> NSPoint { NSPoint(x: x0 + (p.x - box.x) * s, y: (p.y - box.y) * s) }
            let path = NSBezierPath()
            for segment in Logo.cubics(Logo.markSmall) {
                switch segment {
                case .move(let p): path.move(to: map(p))
                case .line(let p): path.line(to: map(p))
                case .cubic(let p, let c1, let c2): path.curve(to: map(p), controlPoint1: map(c1), controlPoint2: map(c2))
                case .quad: break // cubics(_:) raises every quad to a cubic
                case .close: path.close()
                }
            }
            NSColor.black.withAlphaComponent(ink).setFill()
            path.fill()
            return true
        })
        image.isTemplate = true
        image.accessibilityDescription = "Sotto"
        return image
    }
}
