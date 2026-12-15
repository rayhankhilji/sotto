import SottoKit
import SwiftUI

/// The ready card (SPEC §3.5): pager and close, what you said, the prompt with the added terms underlined,
/// the hint, and the footer (agent pill, icon buttons, Insert). Once the shape has grown out of the pill,
/// its parts blur in at 80, 110, 140 and 170 ms.
struct ReadyCard: View {
    @Bindable var model: OverlayModel
    let ready: DictationSession.Ready
    @State private var appeared = false
    /// The first reveal is over; later swaps (pager, ⇥) are cross-fades with their own delays.
    @State private var revealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 440
    /// Everything but the prompt: padding, header, gaps, a three-line transcript box, hint and footer.
    static let chrome: CGFloat = 20 + 32 + 16 + 91 + 16 + 12 + 18 + 12 + 36 + 20

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if appeared || model.instant, let shown = model.shown {
                header.transition(.blurIn(reduceMotion, delay: 0.08))
                TranscriptBox(text: shown.utterance)
                    .id(model.page) // the pager cross-fades what you said 40 ms ahead of the prompt
                    .transition(revealed ? .blurIn(reduceMotion, delay: 0.04, blur: 6, scale: 1) : .blurIn(reduceMotion, delay: 0.11))
                    .padding(.top, 16)
                prompt(shown)
                    .padding(.top, 16)
                    .transition(.blurIn(reduceMotion, delay: 0.14))
                ZStack {
                    if model.hintVisible, !ready.editing {
                        Text("Press Return to insert")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Ink.text)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .transition(.blurIn(reduceMotion))
                    }
                }
                .frame(height: 18)
                .padding(.top, 12)
                .animation(Motion.settle(reduceMotion), value: model.hintVisible)
                .accessibilityHidden(true)
                footer(shown).padding(.top, 12).transition(.blurIn(reduceMotion, delay: 0.17))
            }
        }
        .padding(20)
        .frame(width: Self.width, alignment: .leading)
        .frame(maxHeight: model.maxCardHeight)
        .onAppear { withAnimation(Motion.morph(reduceMotion)) { appeared = true } }
        .task {
            try? await Task.sleep(for: .seconds(SottoTokens.Duration.settle))
            revealed = true
        }
    }

    private var header: some View {
        let (index, count) = model.pagerPosition
        return HStack(spacing: 0) {
            HStack(spacing: 10) {
                pagerButton("chevron.left", label: "Earlier prompt", enabled: index > 1) { model.turnPage(older: true) }
                Text("\(index) / \(count)")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ink.text)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .frame(minWidth: 44)
                    .accessibilityLabel("Prompt \(index) of \(count)")
                pagerButton("chevron.right", label: "Later prompt", enabled: index < count) { model.turnPage(older: false) }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Ink.raised, in: Capsule())
            .animation(Motion.settle(reduceMotion), value: index)
            Spacer(minLength: 8)
            CloseButton { model.send(.cancel) }
        }
        .frame(height: 32)
    }

    private func pagerButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.tertiary).opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// The prompt: scrolls past the card's height with a 28 pt bottom fade, never a hard-clipped line. ⇥
    /// and the pager cross-fade it (old out to blur 6, new in at 60 ms from blur 6, no scale).
    @ViewBuilder private func prompt(_ shown: OverlayModel.Shown) -> some View {
        let maxHeight = max(84, model.maxCardHeight - Self.chrome)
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
                    .id(shown.text)
                    .transition(revealed ? .blurIn(reduceMotion, delay: 0.06, blur: 6, scale: 1) : .identity)
            }
            .animation(Motion.morph(reduceMotion), value: shown.text)
        }
    }

    private func footer(_ shown: OverlayModel.Shown) -> some View {
        HStack(spacing: 0) {
            AgentPill(agent: shown.agent, enabled: shown.isCurrent && !ready.editing) { next in model.send(.retarget(next)) }
            Spacer(minLength: 12)
            if !ready.editing {
                HStack(spacing: 6) {
                    IconButton(symbol: "doc.on.doc", label: "Copy the prompt (C)", flashed: model.flash == "doc.on.doc") { model.copyShown() }
                    if shown.isCurrent {
                        IconButton(symbol: "arrow.clockwise", label: "Compile again (R)", flashed: model.flash == "arrow.clockwise") { model.recompile() }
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

/// What you said: a `raised` box, three lines (15/21); if it truncates, "Show all" over a 44 pt fade expands
/// it. `compact` is the History row's version: 13/18, two lines, tighter padding and corners.
struct TranscriptBox: View {
    let text: String
    var fill = Ink.raised
    var ink = Ink.transcript
    var compact = false
    @State private var all = false
    @State private var fullHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let size: CGFloat = compact ? 13 : 15
        let lineHeight: CGFloat = compact ? 18 : 21
        let lines = compact ? 2 : 3
        let truncated = !compact && !all && fullHeight > CGFloat(lines) * lineHeight + 1
        let label = Text(text).font(.system(size: size)).lineSpacing(lineHeight - size * 1.2)
        label
            .foregroundStyle(ink)
            .lineLimit(all ? nil : lines)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .topLeading) {
                label.fixedSize(horizontal: false, vertical: true).hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
            }
            .overlay(alignment: .bottomTrailing) {
                if truncated {
                    Button("Show all") { withAnimation(Motion.morph(reduceMotion)) { all = true } }
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Ink.text)
                        .padding(.leading, 44)
                        .background(LinearGradient(colors: [fill.opacity(0), fill], startPoint: .leading, endPoint: UnitPoint(x: 0.45, y: 0.5)))
                }
            }
            .padding(.vertical, compact ? 10 : 14)
            .padding(.horizontal, compact ? 12 : 16)
            .background(fill, in: RoundedRectangle(cornerRadius: compact ? SottoTokens.Radius.row : SottoTokens.Radius.box, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("You said: \(text)")
    }
}

/// The agent pill: the target's name and a `⇥` chip. Click or ⇥ cycles Claude Code → Codex → Cursor →
/// Gemini: a re-render from the same intent, no model call. Its width follows the name on `settle`.
struct AgentPill: View {
    let agent: AgentKind?
    let enabled: Bool
    let onSelect: (AgentKind) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func name(_ agent: AgentKind?) -> String {
        guard let agent else { return "Agent" }
        return agent == .geminiCLI ? "Gemini" : agent.productName
    }

    var body: some View {
        Button {
            let all = CardKeys.targets
            let next = agent.flatMap { all.firstIndex(of: $0) }.map { all[($0 + 1) % all.count] } ?? all[0]
            onSelect(next)
        } label: {
            HStack(spacing: 8) {
                Text(Self.name(agent))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ink.text)
                    .id(agent)
                    .transition(.blurIn(reduceMotion, blur: 6, scale: 1))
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
        .animation(Motion.settle(reduceMotion), value: agent)
        .accessibilityLabel("Agent: \(Self.name(agent)). Press Tab for the next.")
    }
}

/// Scrolls its content past `maxHeight`, fading the last 28 pt while more is hidden below.
struct FadingScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat = 0
    @State private var hiddenBelow: CGFloat = 0
    @State private var scrolled = false

    var body: some View {
        ScrollView {
            content()
                .padding(.bottom, 4)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollIndicators(scrolled ? .automatic : .hidden)
        .onScrollGeometryChange(for: CGFloat.self) { g in max(0, g.contentSize.height - g.visibleRect.maxY) } action: { old, hidden in
            hiddenBelow = hidden
            if old != hidden, height > maxHeight { scrolled = true }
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

/// The prompt in SF Pro 15/21, exactly as returned: white, and under each added term a 1.5 pt accent
/// underline 3 pt below the baseline that sweeps in from 620 ms (240 ms a term, 80 ms apart).
struct PromptText: View {
    let text: String
    let terms: [TermUse]
    var ink = Ink.text
    var accent = Ink.accent
    let onStart: () -> Void
    private let animate: Bool
    @State private var elapsed: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let lineHeight: CGFloat = 21
    static let lineSpacing: CGFloat = 21 - 15 * 1.2

    init(text: String, terms: [TermUse], ink: Color = Ink.text, accent: Color = Ink.accent, animate: Bool, onStart: @escaping () -> Void = {}) {
        self.text = text
        self.terms = terms
        self.ink = ink
        self.accent = accent
        self.animate = animate
        self.onStart = onStart
        _elapsed = State(initialValue: animate ? 0 : .greatestFiniteMagnitude)
    }

    var body: some View {
        Self.compose(PromptSegments.split(text, terms: terms), ink: ink)
            .font(.system(size: 15))
            .lineSpacing(Self.lineSpacing)
            .textRenderer(PromptRenderer(elapsed: elapsed, accent: accent))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onAppear {
                guard animate else { return }
                onStart()
                if reduceMotion {
                    elapsed = .greatestFiniteMagnitude // underlines appear without sweeping
                } else {
                    let total = PromptLanding.duration(terms: terms.count)
                    withAnimation(.linear(duration: total)) { elapsed = total }
                }
            }
            .accessibilityLabel(Self.spoken(text, terms: terms))
    }

    /// VoiceOver reads "added term" after each added term.
    static func spoken(_ text: String, terms: [TermUse]) -> String {
        PromptSegments.split(text, terms: terms).map { s in
            if case .term = s.kind { return "\(s.text), added term," }
            return s.text
        }.joined()
    }

    static func compose(_ segments: [PromptSegments.Segment], ink: Color) -> Text {
        segments.reduce(Text(verbatim: "")) { text, segment in
            let piece = Text(verbatim: segment.text).foregroundStyle(ink)
            let styled: Text = switch segment.kind {
            case .plain: piece
            case .term(let i): piece.customAttribute(TermMark(index: i))
            }
            return Text("\(text)\(styled)")
        }
    }
}

struct PromptRenderer: TextRenderer {
    var elapsed: Double
    var accent: Color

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
                ctx.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(accent))
            }
        }
    }
}

/// One ambiguity (SPEC §3.7): the question, why it matters, and numbered options. Speak or press 1–3;
/// the chosen row fills, holds, then the card folds back to the compiling pill.
struct QuestionCard: View {
    let model: OverlayModel
    let question: ClarifyingQuestion
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if appeared || model.instant {
                VStack(alignment: .leading, spacing: 4) {
                    Text(question.question)
                        .font(.system(size: 17, weight: .semibold))
                        .lineSpacing(22 - 17 * 1.2)
                        .foregroundStyle(Ink.text)
                        .frame(width: 340, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if !question.why.isEmpty {
                        Text(question.why)
                            .font(.system(size: 13))
                            .lineSpacing(18 - 13 * 1.2)
                            .foregroundStyle(Ink.secondary)
                            .frame(width: 360, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 2)
                .transition(.blurIn(reduceMotion, delay: 0.08))
                VStack(spacing: 6) {
                    ForEach(Array(question.options.enumerated()), id: \.offset) { i, option in
                        Button { model.choose(i) } label: {
                            HStack(spacing: 12) {
                                KeyChip(key: "\(i + 1)")
                                Text(option)
                                    .font(.system(size: 15))
                                    .lineSpacing(19 - 15 * 1.2)
                                    .foregroundStyle(Ink.text)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.leading, 11)
                            .padding(.trailing, 12)
                            .padding(.vertical, 6)
                            .frame(minHeight: 44)
                            .background(model.questionSelection == i ? Ink.raisedHover : Ink.raised,
                                        in: RoundedRectangle(cornerRadius: SottoTokens.Radius.row, style: .continuous))
                            .animation(.easeOut(duration: 0.12), value: model.questionSelection)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Option \(i + 1), \(option)")
                        .transition(.blurIn(reduceMotion, delay: 0.11 + SottoTokens.Duration.blurStagger * Double(i)))
                    }
                }
                .padding(.top, 14)
                Text(question.options.count > 1 ? "Say it or press 1–\(question.options.count)" : "Say it or press 1")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Ink.text)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, 8)
                    .transition(.blurIn(reduceMotion, delay: 0.2))
            }
        }
        .padding(20)
        .frame(width: ReadyCard.width, alignment: .leading)
        .overlay(alignment: .topTrailing) { CloseButton { model.send(.cancel) }.padding(20) }
        .onAppear { withAnimation(Motion.morph(reduceMotion)) { appeared = true } }
    }
}

/// A failure (SPEC §3.8): the glyph in red beside what happened and what to do; for audio problems the
/// recording, playable from memory; and one full-width fix. Errors stay until a key, a click or 8 s.
struct ErrorCard: View {
    let model: OverlayModel
    let failure: DictationSession.Failure
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 380

    var body: some View {
        let error = failure.error
        VStack(alignment: .leading, spacing: 0) {
            if appeared || model.instant {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: error.symbol)
                        .font(.system(size: 20))
                        .foregroundStyle(Ink.danger)
                        .frame(width: 20, height: 22)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(error.title)
                            .font(.system(size: 17, weight: .semibold))
                            .lineSpacing(22 - 17 * 1.2)
                            .foregroundStyle(Ink.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text(error.message)
                            .font(.system(size: 15))
                            .lineSpacing(PromptText.lineSpacing)
                            .foregroundStyle(Ink.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.trailing, 64) // 40 pt clear of the close button
                .transition(.blurIn(reduceMotion, delay: 0.08))
                let wave = model.recording.waveform(46)
                if error.isAudio, !wave.isEmpty {
                    HStack(spacing: 12) {
                        if let play = model.play {
                            Button(action: play) {
                                Image(systemName: model.playing ? "stop.fill" : "play.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Ink.onPrimary)
                                    .frame(width: 28, height: 28)
                                    .background(Ink.primary, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(model.playing ? "Stop the recording" : "Play the recording")
                        }
                        Waveform(levels: wave).frame(height: 20)
                    }
                    .frame(height: 28)
                    .padding(.top, 18)
                    .transition(.blurIn(reduceMotion, delay: 0.11))
                }
                if let fix = error.fix {
                    PrimaryCapsule(title: fix.fixTitle, height: 44, fullWidth: true) { model.send(.recover(fix)) }
                        .padding(.top, 18)
                        .transition(.blurIn(reduceMotion, delay: 0.14))
                }
                if failure.words != nil, error.fix != .insertAsSpoken {
                    Button { model.send(.recover(.insertAsSpoken)) } label: {
                        HStack(spacing: 8) {
                            Text("Insert what I said").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.secondary)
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
        .frame(width: Self.width, alignment: .leading)
        .overlay(alignment: .topTrailing) { CloseButton { model.send(.cancel) }.padding(16) }
        .onAppear { withAnimation(Motion.morph(reduceMotion)) { appeared = true } }
        .accessibilityElement(children: .contain)
    }
}

/// The recording as 3 pt bars, 3 pt apart, up to 20 pt tall with a 3 pt floor.
struct Waveform: View {
    let levels: [Double]

    var body: some View {
        Canvas { g, size in
            for (i, level) in levels.enumerated() {
                let h = 3 + (size.height - 3) * level
                let rect = CGRect(x: Double(i) * 6, y: (size.height - h) / 2, width: 3, height: h)
                guard rect.maxX <= size.width else { break }
                g.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(Ink.meterIdle))
            }
        }
        .accessibilityLabel("The recording")
    }
}
