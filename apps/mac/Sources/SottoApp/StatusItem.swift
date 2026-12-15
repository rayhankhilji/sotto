import AppKit
import SottoKit
import SottoUI

/// The menu bar item (DIRECTION-v2): the hairpin as a template image. Idle has no point; listening shows
/// the point pulsing with the voice; compiling breathes it. The menu: the last three prompts, Open Sotto,
/// Pause, Quit. Nothing else.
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
    }

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let actions: Actions
    private var look: Look = .idle
    private var breathe: Task<Void, Never>?
    private var shownStep: Int?
    /// Point radii on the mark's 64-unit grid: 0 is no point; the rest are the pulse's steps.
    private static let steps: [Double] = [0, 3.5, 4.25, 5, 5.75, 6.5]
    private lazy var images = Self.steps.map { Self.mark(point: $0) }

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
    @objc private func togglePause() { actions.setPaused(!actions.isPaused()) }

    private func entry(_ sender: NSMenuItem) -> HistoryEntry? {
        guard let id = sender.representedObject as? UUID else { return nil }
        return actions.recent().first { $0.id == id }
    }

    private static func truncate(_ s: String, to n: Int) -> String {
        let line = s.split(separator: "\n").first.map(String.init) ?? s
        return line.count > n ? String(line.prefix(n - 1)) + "…" : line
    }

    /// The hairpin as an 18 pt template image, with a point of `point` units (0: none).
    nonisolated static func mark(point: Double) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true, drawingHandler: { rect in
            let s = min(rect.width, rect.height) / 64
            let hairpin = NSBezierPath()
            hairpin.lineWidth = 5.5 * s
            hairpin.lineCapStyle = .round
            hairpin.move(to: NSPoint(x: 8 * s, y: 19 * s))
            hairpin.line(to: NSPoint(x: 45.5 * s, y: 30.6 * s))
            hairpin.move(to: NSPoint(x: 8 * s, y: 45 * s))
            hairpin.line(to: NSPoint(x: 45.5 * s, y: 33.4 * s))
            NSColor.black.setStroke()
            hairpin.stroke()
            if point > 0 {
                let r = point * s
                NSColor.black.setFill()
                NSBezierPath(ovalIn: NSRect(x: 55 * s - r, y: 32 * s - r, width: 2 * r, height: 2 * r)).fill()
            }
            return true
        })
        image.isTemplate = true
        image.accessibilityDescription = "Sotto"
        return image
    }
}
