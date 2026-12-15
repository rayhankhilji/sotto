import SottoKit
import SwiftUI

/// The instrument playing by itself, on the same views the overlay uses: onboarding's welcome runs a real
/// compiler output (loose words in, the prompt sheet out); History's empty state runs only the meter on a
/// sample utterance. It plays only while on screen (`task` stops with the view).
public struct InstrumentDemo: View {
    let utterance: String
    let agent: AgentKind
    let repo: String?
    let context: String?
    let result: CompiledPrompt?
    let stages: [CompileStage]
    @State private var model = OverlayModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `result` nil plays only the listening pill, on a loop.
    public init(utterance: String, agent: AgentKind, repo: String? = nil, context: String? = nil, result: CompiledPrompt? = nil,
                stages: [CompileStage] = []) {
        self.utterance = utterance
        self.agent = agent
        self.repo = repo
        self.context = context
        self.result = result
        self.stages = stages
    }

    public var body: some View {
        let showsWords = OverlayModel.Kind(model.phase) == .listening && !model.words.words.isEmpty
        VStack(spacing: 8) {
            if showsWords {
                LiveWordsCapsule(model: model)
                    .transition(.scale(scale: 0.9, anchor: .bottom).combined(with: .opacity))
            }
            if Instrument.isVisible(model.phase) {
                Instrument(model: model)
                    .transition(.asymmetric(insertion: .scale(scale: 0.72, anchor: .bottom).combined(with: .opacity),
                                            removal: .opacity.animation(Motion.exit)))
            }
        }
        .animation(Motion.snappy(reduceMotion), value: showsWords)
        .animation(Motion.pop(reduceMotion), value: Instrument.isVisible(model.phase))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sotto turning “\(utterance)” into a prompt")
        .task { await play() }
    }

    private func play() async {
        let words = utterance.split(whereSeparator: \.isWhitespace).map(String.init)
        let target = Target(agent: agent)
        model.agent = agent
        model.repoName = repo
        model.contextLine = context
        while !Task.isCancelled {
            model.beginUtterance()
            model.phase = .idle
            guard await pause(0.7) else { return }
            model.phase = .listening(.init(mode: .hold, partial: "", answering: nil))
            // Words arrive every 200 ms; the meter gets a voice-shaped level at 30 Hz.
            let frames = words.count * 6 + 12
            for frame in 0..<frames {
                let speaking = frame < words.count * 6
                model.push(level: speaking ? Self.voice(frame) : 0)
                if frame % 6 == 5, frame / 6 < words.count {
                    let shown = frame / 6 + 1
                    model.spoken = words.prefix(max(shown - 1, 0)).joined(separator: " ")
                    model.volatileTail = words[shown - 1]
                }
                guard await pause(1 / LevelRing.rate) else { return }
            }
            model.spoken = utterance
            model.volatileTail = ""
            guard let result else { continue }
            model.phase = .compiling(.init(utterance: utterance, requestId: "demo", target: target, mode: .compile, stage: nil, answers: [:]))
            for stage in stages where stage != .done {
                model.stageStarted(stage, detail: stage == .lexicon ? "\(result.terms.count) terms found" : nil)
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

    /// A deterministic, speech-like level: syllables riding a slower phrase contour.
    public static func voice(_ frame: Int) -> Double {
        let t = Double(frame)
        return min(1, 0.25 + 0.55 * abs(sin(t * 0.85)) * (0.65 + 0.35 * sin(t * 0.21)))
    }
}
