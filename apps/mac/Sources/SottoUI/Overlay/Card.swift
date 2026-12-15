import SottoKit
import SwiftUI

/// The ready card (DIRECTION-v3 §2): pager and close, what you said, the prompt with the added terms
/// underlined, the hint, and the footer (agent pill, icon buttons, Insert). Its parts blur in 30 ms apart
/// once the shape has grown out of the pill.
struct ReadyCard: View {
    @Bindable var model: OverlayModel
    let ready: DictationSession.Ready
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 440

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if appeared || model.instant, let shown = model.shown {
                header.transition(.blurIn(reduceMotion, delay: 0.08))
                VStack(alignment: .leading, spacing: 16) {
                    TranscriptBox(text: shown.utterance)
                    prompt(shown)
                }
                .id(model.page) // paging cross-fades what you said and the prompt
                .padding(.top, 16)
                .transition(.blurIn(reduceMotion, delay: 0.11, blur: 6))
                Text("Press Return to insert")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Ink.text)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .opacity(model.hintVisible && !ready.editing ? 1 : 0)
                    .animation(.easeOut(duration: 0.2), value: model.hintVisible)
                    .padding(.top, 14)
                    .accessibilityHidden(true)
                footer(shown).padding(.top, 12).transition(.blurIn(reduceMotion, delay: 0.17))
            }
        }
        .padding(20)
        .frame(width: Self.width, alignment: .leading)
        .frame(maxHeight: model.maxCardHeight)
        .onAppear { withAnimation(Motion.morph(reduceMotion)) { appeared = true } }
    }

    private var header: some View {
        let (index, count) = model.pagerPosition
        return HStack(spacing: 0) {
            HStack(spacing: 10) {
                pagerButton("chevron.left", label: "Earlier prompt", enabled: index > 1) { model.turnPage(older: true) }
                Text("\(index)/\(count)")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ink.text)
                    .monospacedDigit()
                pagerButton("chevron.right", label: "Later prompt", enabled: index < count) { model.turnPage(older: false) }
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Ink.raised, in: Capsule())
            Spacer(minLength: 8)
            CloseButton { model.send(.cancel) }
        }
        .frame(height: 32)
    }

    private func pagerButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.tertiary).opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// The prompt: scrolls past the card's height with a bottom fade, never a hard-clipped line.
    @ViewBuilder private func prompt(_ shown: OverlayModel.Shown) -> some View {
        // Header, transcript (up to three lines), gaps, hint and footer take about this much of the card.
        let maxHeight = max(84, model.maxCardHeight - 275)
        if ready.editing, shown.isCurrent {
            TextEditor(text: $model.draft)
                .font(.system(size: 15))
                .lineSpacing(PromptText.lineSpacing)
                .foregroundStyle(Ink.text)
                .scrollContentBackground(.hidden)
                .frame(height: min(maxHeight, 220))
                .accessibilityLabel("Edit the prompt")
        } else {
            FadingScroll(maxHeight: maxHeight) {
                PromptText(text: shown.text, terms: shown.terms, animate: model.landing, onStart: { model.landing = false })
                    .id(shown.text) // a retarget cross-fades the body with a 6 pt blur
                    .transition(.blurIn(reduceMotion, blur: 6))
            }
        }
    }

    private func footer(_ shown: OverlayModel.Shown) -> some View {
        HStack(spacing: 0) {
            AgentPill(agent: shown.agent, enabled: shown.isCurrent && !ready.editing) { next in model.send(.retarget(next)) }
            Spacer(minLength: 12)
            if !ready.editing {
                HStack(spacing: 2) {
                    IconButton(symbol: "doc.on.doc", label: "Copy the prompt") { model.copy(shown.text) }
                    if shown.isCurrent {
                        IconButton(symbol: "arrow.clockwise", label: "Compile again") { model.send(.recompile) }
                    }
                    IconButton(symbol: "text.quote", label: "Insert what I said (⌥↵)") { model.insertSpoken(submit: model.commandHeld) }
                }
                .padding(.trailing, 14)
            }
            PrimaryCapsule(title: primaryTitle, key: ready.editing ? "⌘↵" : "↵") {
                if ready.editing {
                    model.send(.commitEdit(model.draft))
                    model.send(.insert(submit: true))
                } else if model.optionHeld {
                    model.insertSpoken(submit: model.commandHeld)
                } else {
                    model.insert(submit: model.commandHeld)
                }
            }
        }
        .frame(height: 36)
    }

    private var primaryTitle: String {
        if ready.editing { return "Insert" }
        if model.optionHeld { return "Insert what I said" }
        return model.commandHeld ? "Insert and send" : "Insert"
    }
}

/// What you said: a `#1C1C1E` box, three lines, then "Show all".
struct TranscriptBox: View {
    let text: String
    var fill = Ink.raised
    var ink = Ink.transcript
    @State private var all = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .font(.system(size: 15))
                .lineSpacing(PromptText.lineSpacing)
                .foregroundStyle(ink)
                .lineLimit(all ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
            if !all, text.count > 150 {
                Button("Show all") { withAnimation(Motion.settle(false)) { all = true } }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ink)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: RoundedRectangle(cornerRadius: SottoTokens.Radius.box, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("You said: \(text)")
    }
}

/// The agent pill: the target's name and a `⇥` chip. Click or ⇥ cycles Claude Code → Codex → Cursor →
/// Gemini CLI: a re-render from the same intent, no model call.
struct AgentPill: View {
    let agent: AgentKind?
    let enabled: Bool
    let onSelect: (AgentKind) -> Void

    var body: some View {
        Button {
            let all = CardKeys.targets
            let next = agent.flatMap { all.firstIndex(of: $0) }.map { all[($0 + 1) % all.count] } ?? all[0]
            onSelect(next)
        } label: {
            HStack(spacing: 10) {
                Text(agent?.productName ?? "Agent")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ink.text)
                    .contentTransition(.opacity)
                if enabled { KeyChip(key: "⇥") }
            }
            .padding(.leading, 14)
            .padding(.trailing, enabled ? 6 : 14)
            .frame(height: 36)
            .background(Ink.raised, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .animation(.easeOut(duration: 0.12), value: agent)
        .accessibilityLabel("Agent: \(agent?.productName ?? "none"). Press Tab for the next.")
    }
}

/// Scrolls its content past `maxHeight`, fading the last 28 pt while more is hidden below.
struct FadingScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat = 0
    @State private var hiddenBelow: CGFloat = 0

    var body: some View {
        ScrollView {
            content()
                .padding(.bottom, 4)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollIndicators(.automatic)
        .onScrollGeometryChange(for: CGFloat.self) { g in max(0, g.contentSize.height - g.visibleRect.maxY) } action: { _, hidden in
            hiddenBelow = hidden
        }
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, hiddenBelow > 1 ? .clear : .black], startPoint: .top, endPoint: .bottom).frame(height: 28)
            }
        }
        .frame(height: min(max(height, PromptText.lineHeight), maxHeight))
    }
}

/// Marks the terms Sotto added inside the prompt's `Text`, numbered in prompt order.
struct TermMark: TextAttribute {
    let index: Int
}

/// The prompt in SF Pro 15/21: white text, labels semibold, and under each added term a 1.5 pt accent
/// underline (3 pt below the baseline) that draws in left to right after the card's content lands.
struct PromptText: View {
    let text: String
    let terms: [TermUse]
    var ink = Ink.text
    let onStart: () -> Void
    private let animate: Bool
    @State private var elapsed: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let lineHeight: CGFloat = 21
    static let lineSpacing: CGFloat = 21 - 15 * 1.2

    init(text: String, terms: [TermUse], ink: Color = Ink.text, animate: Bool, onStart: @escaping () -> Void = {}) {
        self.text = text
        self.terms = terms
        self.ink = ink
        self.animate = animate
        self.onStart = onStart
        _elapsed = State(initialValue: animate ? 0 : .greatestFiniteMagnitude)
    }

    var body: some View {
        Self.compose(PromptSegments.split(text, terms: terms), ink: ink)
            .font(.system(size: 15))
            .lineSpacing(Self.lineSpacing)
            .textRenderer(PromptRenderer(elapsed: elapsed))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onAppear {
                guard animate else { return }
                onStart()
                if reduceMotion {
                    elapsed = .greatestFiniteMagnitude // underlines appear without drawing in
                } else {
                    let total = PromptLanding.duration(terms: terms.count)
                    withAnimation(.linear(duration: total)) { elapsed = total }
                }
            }
            .accessibilityLabel(text)
    }

    static func compose(_ segments: [PromptSegments.Segment], ink: Color) -> Text {
        segments.reduce(Text(verbatim: "")) { text, segment in
            let piece = Text(verbatim: segment.text).foregroundStyle(ink)
            let styled: Text = switch segment.kind {
            case .plain: piece
            case .label: piece.fontWeight(.semibold)
            case .term(let i): piece.customAttribute(TermMark(index: i))
            }
            return Text("\(text)\(styled)")
        }
    }
}

struct PromptRenderer: TextRenderer {
    var elapsed: Double

    var animatableData: Double {
        get { elapsed }
        set { elapsed = newValue }
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for line in layout {
            ctx.draw(line)
            for run in line {
                guard let mark = run[TermMark.self] else { continue }
                let p = PromptLanding.underline(mark.index, at: elapsed)
                guard p > 0 else { continue }
                let bounds = run.typographicBounds
                let bar = CGRect(x: bounds.rect.minX, y: bounds.origin.y + 3, width: bounds.width * p, height: 1.5)
                ctx.fill(Path(roundedRect: bar, cornerRadius: 0.75), with: .color(Ink.accent))
            }
        }
    }
}

/// One ambiguity: the question, why it matters, and numbered options. Speak or press 1–3.
struct QuestionCard: View {
    let model: OverlayModel
    let question: ClarifyingQuestion
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if appeared || model.instant {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(question.question)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Ink.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        if !question.why.isEmpty {
                            Text(question.why)
                                .font(.system(size: 15))
                                .foregroundStyle(Ink.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    CloseButton { model.send(.cancel) }
                }
                .transition(.blurIn(reduceMotion, delay: 0.08))
                VStack(spacing: 8) {
                    ForEach(Array(question.options.enumerated()), id: \.offset) { i, option in
                        Button { model.send(.answer(option)) } label: {
                            HStack(spacing: 12) {
                                KeyChip(key: "\(i + 1)")
                                Text(option).font(.system(size: 15)).foregroundStyle(Ink.text).lineLimit(2)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(model.questionSelection == i ? Ink.raisedHover : Ink.raised,
                                        in: RoundedRectangle(cornerRadius: SottoTokens.Radius.row, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { if $0 { model.questionSelection = i } }
                        .accessibilityLabel("Option \(i + 1), \(option)")
                        .transition(.blurIn(reduceMotion, delay: 0.11 + 0.03 * Double(i)))
                    }
                }
                .padding(.top, 16)
                Text(question.options.count > 1 ? "Say it, or press 1–\(question.options.count)" : "Say it, or press 1")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Ink.tertiary)
                    .padding(.top, 14)
            }
        }
        .padding(20)
        .frame(width: ReadyCard.width, alignment: .leading)
        .onAppear { withAnimation(Motion.morph(reduceMotion)) { appeared = true } }
    }
}

/// A failure: the glyph in red, what happened and what to do, the recording for audio problems, and one
/// full-width fix. Sotto keeps the levels, not the audio, so the recording is a waveform without playback.
struct ErrorCard: View {
    let model: OverlayModel
    let failure: DictationSession.Failure
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let error = failure.error
        VStack(alignment: .leading, spacing: 0) {
            if appeared || model.instant {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: error.symbol)
                        .font(.system(size: 20))
                        .foregroundStyle(Ink.danger)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(error.title)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Ink.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(error.message)
                            .font(.system(size: 15))
                            .foregroundStyle(Ink.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    CloseButton { model.send(.cancel) }
                }
                .transition(.blurIn(reduceMotion, delay: 0.08))
                let wave = model.recording.waveform(44)
                if error.isAudio, !wave.isEmpty {
                    Waveform(levels: wave)
                        .frame(height: 28)
                        .padding(.top, 18)
                        .padding(.leading, 36)
                        .transition(.blurIn(reduceMotion, delay: 0.11))
                }
                if let fix = error.fix {
                    PrimaryCapsule(title: fix.fixTitle, height: 44, fullWidth: true) { model.send(.recover(fix)) }
                        .padding(.top, 20)
                        .transition(.blurIn(reduceMotion, delay: 0.14))
                }
                if failure.words != nil, error.fix != .insertAsSpoken {
                    Button { model.send(.recover(.insertAsSpoken)) } label: {
                        HStack(spacing: 8) {
                            Text("Insert what I said").font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.secondary)
                            KeyChip(key: "⌥↵")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 12)
                    .transition(.blurIn(reduceMotion, delay: 0.17))
                }
            }
        }
        .padding(20)
        .frame(width: 380, alignment: .leading)
        .onAppear { withAnimation(Motion.morph(reduceMotion)) { appeared = true } }
        .accessibilityElement(children: .contain)
    }
}

/// The recording as dots: each 3 pt wide, as tall as the loudest moment in its slice.
struct Waveform: View {
    let levels: [Double]

    var body: some View {
        Canvas { g, size in
            let pitch = size.width / Double(max(levels.count, 1))
            for (i, level) in levels.enumerated() {
                let h = 3 + (size.height - 3) * level
                let rect = CGRect(x: Double(i) * pitch, y: (size.height - h) / 2, width: 3, height: h)
                g.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(Ink.meterIdle))
            }
        }
        .accessibilityLabel("The recording")
    }
}
