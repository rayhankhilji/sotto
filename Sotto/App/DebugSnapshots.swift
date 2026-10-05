#if DEBUG
import SwiftUI
import SwiftData

/// Debug-only visual QA without driving the UI:
///   `Sotto --snapshot <dir> [--dark]`  every screen → PNG
///   `Sotto --motion <dir>`             filmstrips of the bar's transitions (frames sampled mid-animation)
///   `Sotto --export-icon <dir>`        app icon at 1024 px
@MainActor
enum DebugSnapshots {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        func arg(_ flag: String) -> URL? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            let url = URL(fileURLWithPath: args[i + 1], isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        if let dir = arg("--export-icon") { exportIcon(to: dir); exit(0) }
        #if DEBUG
        if let i = args.firstIndex(of: "--bench"), i + 1 < args.count {
            let path = args[i + 1]
            Task.detached { await Bench.run(pcmPath: path); exit(0) }
            RunLoop.main.run()
        }
        #endif
        if let dir = arg("--export-sounds") {
            for cue in SoundBoard.Cue.allCases {
                try? Synth.wav(Synth.render(cue)).write(to: dir.appendingPathComponent("\(cue).wav"))
            }
            exit(0)
        }
        if let dir = arg("--motion") { motion(to: dir); exit(0) }
        guard let dir = arg("--snapshot") else { return false }
        snapshot(to: dir, dark: args.contains("--dark"))
        exit(0)
    }

    // MARK: Screens

    private static func snapshot(to dir: URL, dark: Bool) {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let app = AppState.shared
        Motion.snapshotting = true
        let saved = (app.prefs.userName, app.prefs.onboardingStep, app.prefs.engineMode)
        let suffix = dark ? "-dark" : ""

        app.prefs.userName = saved.0.isEmpty ? "Alex" : saved.0
        for step in OnboardingStep.allCases {
            if step == .model { app.prefs.engineMode = .local } else if step == .engine { app.prefs.engineMode = .cloud }
            app.prefs.onboardingStep = step.rawValue
            shoot(dir, String(format: "onb-%02d-%@%@", step.rawValue, "\(step)", suffix), wait: 2.6, OnboardingFlow())
        }
        app.prefs.engineMode = .cloud
        for route in MainRoute.allCases {
            app.route = route
            shoot(dir, "main-\(route.rawValue)\(suffix)", wait: 2.2, MainView())
        }
        for tab in SettingsTab.allCases {
            app.settingsTab = tab
            shoot(dir, "settings-\(tab.rawValue)\(suffix)", size: CGSize(width: 800, height: 580), SettingsView())
        }
        shoot(dir, "paywall\(suffix)", size: CGSize(width: 780, height: 520), wait: 2.4, PaywallView())
        shoot(dir, "menubar\(suffix)", size: CGSize(width: 310, height: 460), MenuBarContent())
        shoot(dir, "bar-states", size: CGSize(width: 900, height: 640), wait: 1.2, BarGallery())
        app.prefs.userName = saved.0
        app.prefs.onboardingStep = saved.1
        app.prefs.engineMode = saved.2
    }

    private static func shoot<V: View>(_ dir: URL, _ name: String, size: CGSize = CGSize(width: 1040, height: 700), wait: Double = 1.0, _ view: V) {
        let host = makeHost(view, size: size)
        RunLoop.main.run(until: Date().addingTimeInterval(wait))
        capture(host.view, to: dir.appendingPathComponent("\(name).png"))
        host.window.orderOut(nil)
    }

    private static func makeHost<V: View>(_ view: V, size: CGSize) -> (window: NSWindow, view: NSView) {
        let app = AppState.shared
        let root = view.environment(app).environment(OverlayController.shared.ui).modelContainer(app.container)
            .frame(width: size.width, height: size.height).background(Theme.canvas)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        return (window, host)
    }

    private static func capture(_ view: NSView, to url: URL) {
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    // MARK: Motion filmstrips

    private static func motion(to dir: URL) {
        let stage = BarStage()
        let host = makeHost(BarStageView(stage: stage), size: CGSize(width: 420, height: 150))
        let transitions: [(String, BarModel)] = [
            ("1-idle-to-hover", BarModel(phase: .idle, hovering: true)),
            ("2-hover-tool", BarModel(phase: .idle, hovering: true, hoveredTool: .command)),
            ("3-to-listening", BarModel(phase: .listening(mode: .dictate, handsFree: false), level: 0.6, micNotice: "Using MacBook Pro Microphone")),
            ("4-to-handsfree", BarModel(phase: .listening(mode: .dictate, handsFree: true), level: 0.4)),
            ("5-to-processing", BarModel(phase: .processing(mode: .dictate))),
            ("6-to-done", BarModel(phase: .done(words: 12))),
            ("7-to-toast", BarModel(phase: .toast(.init(kind: .cancelled, text: "Transcript cancelled", duration: 5)))),
            ("8-back-to-idle", BarModel(phase: .idle)),
        ]
        var strips: [[NSImage]] = []
        for (name, model) in transitions {
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            withAnimation(Motion.liquid) { stage.model = model }
            var frames: [NSImage] = []
            for _ in 0..<8 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.055))
                host.view.layoutSubtreeIfNeeded()
                if let rep = host.view.bitmapImageRepForCachingDisplay(in: host.view.bounds) {
                    host.view.cacheDisplay(in: host.view.bounds, to: rep)
                    let img = NSImage(size: host.view.bounds.size); img.addRepresentation(rep); frames.append(img)
                    if frames.count == 4 { try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("frame-\(name).png")) }
                }
            }
            strips.append(frames)
            _ = name
        }
        // Compose: one row per transition, 8 frames across (cropped to the bar area).
        let crop = NSRect(x: 30, y: 0, width: 360, height: 110)
        let sheet = NSImage(size: NSSize(width: crop.width * 4, height: crop.height * CGFloat(strips.count * 2)))
        sheet.lockFocus()
        NSColor(Theme.canvas).setFill(); NSRect(origin: .zero, size: sheet.size).fill()
        for (r, frames) in strips.enumerated() {
            for (c, img) in frames.enumerated() {
                let row = r * 2 + c / 4, col = c % 4
                let dest = NSRect(x: CGFloat(col) * crop.width, y: sheet.size.height - CGFloat(row + 1) * crop.height, width: crop.width, height: crop.height)
                img.draw(in: dest, from: crop, operation: .sourceOver, fraction: 1)
            }
        }
        sheet.unlockFocus()
        if let tiff = sheet.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("bar-motion.png"))
        }
        host.window.orderOut(nil)
    }

    private static func exportIcon(to dir: URL) {
        let icon = SottoMark(size: 824).shadow(color: Color(hex: 0x6A4A00).opacity(0.25), radius: 22, y: 12).frame(width: 1024, height: 1024)
        let r = ImageRenderer(content: icon)
        r.scale = 1
        if let cg = r.cgImage {
            try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("icon-1024.png"))
        }
        for (name, glyph) in [("menubar", MenuBarGlyph.plain), ("menubar-listening", MenuBarGlyph.tile)] {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 72, pixelsHigh: 72, bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = NSSize(width: 18, height: 18)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 18, height: 18).fill()
            glyph.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
            NSGraphicsContext.restoreGraphicsState()
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
        }
    }
}

@MainActor @Observable
private final class BarStage { var model = BarModel() }

private struct BarStageView: View {
    let stage: BarStage
    var body: some View {
        ZStack { ArtBackdrop(plate: .butter); SottoBarView(model: stage.model) }
    }
}

/// Every bar state side by side on the wallpaper.
private struct BarGallery: View {
    private let states: [(String, BarModel)] = [
        ("Idle", BarModel(phase: .idle)),
        ("Hover", BarModel(phase: .idle, hovering: true)),
        ("Hover · Command", BarModel(phase: .idle, hovering: true, hoveredTool: .command)),
        ("Listening (hold)", BarModel(phase: .listening(mode: .dictate, handsFree: false), level: 0.55, micNotice: "Using MacBook Pro Microphone")),
        ("Hands-free", BarModel(phase: .listening(mode: .dictate, handsFree: true), level: 0.35)),
        ("Command", BarModel(phase: .listening(mode: .command, handsFree: false), level: 0.5)),
        ("Processing", BarModel(phase: .processing(mode: .dictate))),
        ("Done", BarModel(phase: .done(words: 12))),
        ("Cancelled + Undo", BarModel(phase: .toast(.init(kind: .cancelled, text: "Transcript cancelled", duration: 60)))),
        ("Upgrade", BarModel(phase: .toast(.init(kind: .upgrade, text: "You've used this week's free words", duration: 60)))),
        ("Error", BarModel(phase: .toast(.init(kind: .error, text: "Didn't catch that. Try speaking up", duration: 60)))),
        ("Copied", BarModel(phase: .toast(.init(kind: .copied, text: "Copied last transcript", duration: 60)))),
    ]
    var body: some View {
        ZStack {
            ArtBackdrop(plate: .butter)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(280), spacing: 10), count: 3), spacing: 6) {
                ForEach(Array(states.enumerated()), id: \.offset) { _, s in
                    VStack(spacing: 0) {
                        SottoBarView(model: s.1).frame(height: 110)
                        Text(s.0).font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.ink2)
                    }
                }
            }
        }
    }
}
#endif
