import AppKit
import SottoKit
import SottoUI

/// The menu bar item (SPEC §4): the mark as a template image, and the menu.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    enum Look: Equatable { case idle, listening, compiling }

    struct Actions {
        var status: () -> String
        var recent: () -> [HistoryEntry]
        var copy: (HistoryEntry) -> Void
        var insertAgain: (HistoryEntry) -> Void
        var targetOverride: () -> AgentKind?
        var setTarget: (AgentKind?) -> Void
        var detectedTarget: () -> AgentKind
        var models: () -> (current: String, options: [(id: String, title: String)])
        var setModel: (String) -> Void
        var open: () -> Void
        var openSettings: () -> Void
    }

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let actions: Actions
    private var pulse: Timer?
    private var pulseOn = false

    init(actions: Actions) {
        self.actions = actions
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        menu.minimumWidth = 300
        item.menu = menu
        item.button?.setAccessibilityLabel("Sotto")
        set(.idle)
    }

    func set(_ look: Look) {
        pulse?.invalidate()
        pulse = nil
        item.button?.image = Self.mark(big: look == .listening, dim: false)
        guard look == .compiling, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        // The point pulses at 1 Hz while compiling.
        pulse = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pulseOn.toggle()
                self.item.button?.image = Self.mark(big: false, dim: self.pulseOn)
            }
        }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let header = NSMenuItem(title: actions.status(), action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let recent = actions.recent()
        if !recent.isEmpty {
            menu.addItem(NSMenuItem.sectionHeader(title: "Recent"))
            for entry in recent.prefix(3) {
                let title = Self.truncate(entry.outcome ?? entry.text, to: 44)
                let copy = NSMenuItem(title: title, action: #selector(copyEntry(_:)), keyEquivalent: "")
                copy.target = self
                copy.representedObject = entry.id
                copy.toolTip = "Click to copy the prompt. Option-click to insert it again."
                menu.addItem(copy)
                let insert = NSMenuItem(title: title, action: #selector(insertEntry(_:)), keyEquivalent: "")
                insert.target = self
                insert.representedObject = entry.id
                insert.isAlternate = true
                insert.keyEquivalentModifierMask = .option
                menu.addItem(insert)
            }
            menu.addItem(.separator())
        }

        let override = actions.targetOverride()
        let targetTitle = override.map(\.productName) ?? "Auto · \(actions.detectedTarget().productName)"
        let target = NSMenuItem(title: "Target", action: nil, keyEquivalent: "")
        let targetMenu = NSMenu()
        let auto = NSMenuItem(title: "Auto", action: #selector(chooseTarget(_:)), keyEquivalent: "")
        auto.target = self
        auto.state = override == nil ? .on : .off
        targetMenu.addItem(auto)
        for agent in CardKeys.targets {
            let i = NSMenuItem(title: agent.shortName, action: #selector(chooseTarget(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = agent.rawValue
            i.state = override == agent ? .on : .off
            targetMenu.addItem(i)
        }
        target.submenu = targetMenu
        target.attributedTitle = Self.titled("Target", detail: targetTitle)
        menu.addItem(target)

        let models = actions.models()
        let model = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
        let modelMenu = NSMenu()
        for option in models.options {
            let i = NSMenuItem(title: option.title, action: #selector(chooseModel(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = option.id
            i.state = option.id == models.current ? .on : .off
            modelMenu.addItem(i)
        }
        model.submenu = modelMenu
        let currentTitle = models.options.first { $0.id == models.current }?.title ?? models.current
        model.attributedTitle = Self.titled("Model", detail: currentTitle)
        menu.addItem(model)
        menu.addItem(.separator())

        let open = NSMenuItem(title: "Open Sotto", action: #selector(openMain), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Sotto", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func copyEntry(_ sender: NSMenuItem) {
        guard let entry = entry(sender) else { return }
        actions.copy(entry)
    }

    @objc private func insertEntry(_ sender: NSMenuItem) {
        guard let entry = entry(sender) else { return }
        actions.insertAgain(entry)
    }

    @objc private func chooseTarget(_ sender: NSMenuItem) {
        actions.setTarget((sender.representedObject as? String).flatMap(AgentKind.init(rawValue:)))
    }

    @objc private func chooseModel(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { actions.setModel(id) }
    }

    @objc private func openMain() { actions.open() }
    @objc private func openSettings() { actions.openSettings() }

    private func entry(_ sender: NSMenuItem) -> HistoryEntry? {
        guard let id = sender.representedObject as? UUID else { return nil }
        return actions.recent().first { $0.id == id }
    }

    private static func truncate(_ s: String, to n: Int) -> String {
        let line = s.split(separator: "\n").first.map(String.init) ?? s
        return line.count > n ? String(line.prefix(n - 1)) + "…" : line
    }

    /// "Target            Auto · Claude Code": the current value right-aligned in secondary colour.
    private static func titled(_ title: String, detail: String) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.tabStops = [NSTextTab(textAlignment: .right, location: 250)]
        let s = NSMutableAttributedString(string: "\(title)\t", attributes: [.font: NSFont.menuFont(ofSize: 0), .paragraphStyle: p])
        s.append(NSAttributedString(string: detail, attributes: [.font: NSFont.menuFont(ofSize: 0), .foregroundColor: NSColor.secondaryLabelColor,
                                                                 .paragraphStyle: p]))
        return s
    }

    /// The mark (hairpin + point) as a 18 pt template image. Listening draws the point larger.
    nonisolated static func mark(big: Bool, dim: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true, drawingHandler: { rect in
            Self.drawMark(in: rect, big: big, dim: dim)
        })
        image.isTemplate = true
        image.accessibilityDescription = "Sotto"
        return image
    }

    nonisolated private static func drawMark(in rect: NSRect, big: Bool, dim: Bool) -> Bool {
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
        let r = (big ? 6.5 : 4.75) * s
        NSColor.black.withAlphaComponent(dim ? 0.55 : 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 55 * s - r, y: 32 * s - r, width: 2 * r, height: 2 * r)).fill()
        return true
    }
}
