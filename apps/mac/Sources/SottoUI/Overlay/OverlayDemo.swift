import AppKit
import SottoKit
import SwiftUI

/// The overlay playing by itself, on the same views the panel uses: onboarding's welcome runs a real
/// compiler output (the pill listening, then the card); History's empty state runs only the pill. It plays
/// only while on screen (`task` stops with the view).
public struct OverlayDemo: View {
    let utterance: String
    let agent: AgentKind
    let result: CompiledPrompt?
    let stages: [CompileStage]
    @State private var model = OverlayModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `result` nil plays only the listening pill, on a loop.
    public init(utterance: String, agent: AgentKind, result: CompiledPrompt? = nil, stages: [CompileStage] = []) {
        self.utterance = utterance
        self.agent = agent
        self.result = result
        self.stages = stages
    }

    public var body: some View {
        ZStack(alignment: .bottomLeading) {
            if Overlay.isVisible(model.phase) {
                Overlay(model: model).transition(.blurIn(reduceMotion))
            }
        }
        .animation(Motion.morph(reduceMotion), value: Overlay.Form(model.phase))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sotto turning “\(utterance)” into a prompt")
        .task { await play() }
    }

    private func play() async {
        let target = Target(agent: agent)
        model.agent = agent
        model.appIcon = Self.terminalIcon
        let frames = utterance.split(whereSeparator: \.isWhitespace).count * 6
        while !Task.isCancelled {
            model.beginUtterance()
            model.phase = .idle
            guard await pause(0.7) else { return }
            model.phase = .listening(.init(mode: .hold, partial: "", answering: nil))
            for frame in 0..<(frames + 12) {
                model.push(level: frame < frames ? Self.voice(frame) : 0)
                guard await pause(1 / Recording.rate) else { return }
            }
            guard let result else { continue }
            model.phase = .compiling(.init(utterance: utterance, requestId: "demo", target: target, mode: .compile, stage: nil, answers: [:]))
            for stage in stages where stage != .done {
                model.stageStarted(stage)
                guard await pause(0.45) else { return }
            }
            model.phase = .ready(.init(utterance: utterance, requestId: "demo", target: target, result: result, edited: nil,
                                       editing: false, retargeting: nil))
            guard await pause(6) else { return }
        }
    }

    private func pause(_ seconds: Double) async -> Bool {
        (try? await Task.sleep(for: .seconds(seconds))) != nil
    }

    /// Terminal's icon, the most common place a prompt lands.
    public static var terminalIcon: NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal").map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    /// A deterministic, speech-like level: syllables riding a slower phrase contour.
    public static func voice(_ frame: Int) -> Double {
        let t = Double(frame)
        return min(1, 0.25 + 0.55 * abs(sin(t * 0.85)) * (0.65 + 0.35 * sin(t * 0.21)))
    }
}
