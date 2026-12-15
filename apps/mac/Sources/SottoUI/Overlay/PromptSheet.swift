import SottoKit
import SwiftUI

/// The prompt sheet: agent tabs and context, the prompt with what Sotto added underlined in yellow, and a
/// footer. The overlay shows it morphed out of the pill; History and onboarding embed the same view, so
/// the app has one prompt look.
public struct PromptSheet<Footer: View>: View {
    let text: String
    let terms: [TermUse]
    let target: AgentKind?
    let context: String?
    let landing: Bool
    let onLanded: () -> Void
    let onRetarget: ((AgentKind) -> Void)?
    let draft: Binding<String>?
    let interaction: TermInteraction?
    let footer: () -> Footer
    @State private var contentHeight: CGFloat = 0
    @State private var hiddenBelow: CGFloat = 0
    @FocusState private var editorFocused: Bool

    public static var width: CGFloat { 600 }
    static var bodyMaxHeight: CGFloat { 360 }
    static var lineHeight: CGFloat { 19 }

    /// - Parameters:
    ///   - landing: play the landing (lines rise in, then the underlines sweep) when the body appears.
    ///   - onRetarget: nil hides the tabs' actions (a dictation in History).
    ///   - draft: non-nil turns the body into an editor.
    public init(text: String, terms: [TermUse], target: AgentKind?, context: String?, landing: Bool = false,
                onLanded: @escaping () -> Void = {}, onRetarget: ((AgentKind) -> Void)?, draft: Binding<String>? = nil,
                interaction: TermInteraction? = nil, @ViewBuilder footer: @escaping () -> Footer) {
        self.text = text
        self.terms = terms
        self.target = target
        self.context = context
        self.landing = landing
        self.onLanded = onLanded
        self.onRetarget = onRetarget
        self.draft = draft
        self.interaction = interaction
        self.footer = footer
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let onRetarget {
                    AgentTabs(selected: target, onSelect: onRetarget)
                }
                Spacer(minLength: 8)
                if let context {
                    Text(context)
                        .font(Theme.mono(size: 11))
                        .foregroundStyle(Ink.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 40)

            promptBody
                .padding(EdgeInsets(top: 4, leading: 18, bottom: 0, trailing: 18))

            footer()
                .padding(.horizontal, 16)
                .frame(height: 40)
                .overlay(alignment: .top) { Rectangle().fill(Ink.hairline).frame(height: 0.5) }
        }
        .frame(width: Self.width)
    }

    @ViewBuilder private var promptBody: some View {
        let height = min(max(contentHeight, Self.lineHeight), Self.bodyMaxHeight)
        if let draft {
            TextEditor(text: draft)
                .font(Theme.mono(size: 12.5))
                .lineSpacing(Self.lineHeight - 12.5 * 1.2)
                .foregroundStyle(Ink.body)
                .scrollContentBackground(.hidden)
                .focused($editorFocused)
                .frame(height: min(max(height, 96), Self.bodyMaxHeight))
                .padding(.bottom, 8)
                .onAppear { editorFocused = true }
                .accessibilityLabel("Edit the prompt")
        } else {
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    PromptText(text: text, terms: terms, animate: landing, onStart: onLanded, interaction: interaction)
                        .id(text) // a retarget cross-fades the body
                        .transition(.opacity.animation(.easeInOut(duration: 0.12)))
                        .padding(.bottom, 12)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                }
                .scrollIndicators(.automatic)
                .onScrollGeometryChange(for: CGFloat.self) { g in
                    max(0, g.contentSize.height - g.visibleRect.maxY)
                } action: { _, hidden in hiddenBelow = hidden }
                .mask {
                    // Never a clipped line without the fade.
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, hiddenBelow > 1 ? .clear : .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: 32)
                    }
                }
                if hiddenBelow > 1 {
                    let lines = Int((hiddenBelow / Self.lineHeight).rounded(.up))
                    Text(lines == 1 ? "1 more line ↓" : "\(lines) more lines ↓")
                        .font(Theme.mono(size: 11))
                        .foregroundStyle(Ink.tertiary)
                        .padding(.bottom, 8)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: height)
        }
    }
}

/// Hover and keyboard focus on terms. The sheet reports where each term sits.
public struct TermInteraction {
    public var focused: Int?
    public var hover: (Int?) -> Void
    public var place: (Int, CGRect) -> Void
}

/// `Claude  Codex  Cursor  Gemini` as text tabs. Switching re-renders from the same intent: no model call.
public struct AgentTabs: View {
    let selected: AgentKind?
    let onSelect: (AgentKind) -> Void
    @State private var hovered: AgentKind?

    public init(selected: AgentKind?, onSelect: @escaping (AgentKind) -> Void) {
        self.selected = selected
        self.onSelect = onSelect
    }

    public var body: some View {
        HStack(spacing: 14) {
            ForEach(Array(CardKeys.targets.enumerated()), id: \.element) { i, agent in
                let on = agent == selected
                Button { onSelect(agent) } label: {
                    Text(agent.shortName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(on ? Ink.primary : hovered == agent ? Ink.secondary : Ink.tertiary)
                        .frame(height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? agent : (hovered == agent ? nil : hovered) }
                .accessibilityLabel("\(agent.productName), \(i + 1) of \(CardKeys.targets.count)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .animation(.easeOut(duration: 0.12), value: selected)
    }
}

/// "● 2 terms added · your words kept", or the warning when one of the user's phrases changed.
public struct FidelityMark: View {
    let terms: Int
    let specifics: Int
    let clean: Bool

    public init(terms: Int, specifics: Int, clean: Bool) {
        self.terms = terms
        self.specifics = specifics
        self.clean = clean
    }

    public var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(clean ? Ink.signal : Ink.danger)
                .frame(width: 6, height: 6)
                .opacity(clean && terms == 0 ? 0 : 1)
            Text(clean ? FidelitySummary.line(terms: terms, specifics: specifics) : FidelitySummary.warning)
                .font(Theme.mono(size: 11))
                .foregroundStyle(clean ? Ink.secondary : Ink.danger)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Marks the terms Sotto added inside the prompt's `Text`, numbered in prompt order.
struct TermMark: TextAttribute {
    let index: Int
}

/// The prompt in Spline Sans Mono 12.5/19. Its renderer lands it: each line rises 4 pt and fades in, 14 ms
/// apart, then each added term gets its 2 pt yellow underline swept left to right.
struct PromptText: View {
    let text: String
    let terms: [TermUse]
    let interaction: TermInteraction?
    let onStart: () -> Void
    private let animate: Bool
    @State private var elapsed: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(text: String, terms: [TermUse], animate: Bool, onStart: @escaping () -> Void, interaction: TermInteraction?) {
        self.text = text
        self.terms = terms
        self.animate = animate
        self.onStart = onStart
        self.interaction = interaction
        _elapsed = State(initialValue: animate ? 0 : .greatestFiniteMagnitude)
    }

    var body: some View {
        let segments = PromptSegments.split(text, terms: terms)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
        Self.compose(segments)
            .font(Theme.mono(size: 12.5))
            .lineSpacing(PromptSheet<EmptyView>.lineHeight - 12.5 * 1.2)
            .textRenderer(PromptRenderer(elapsed: elapsed, lines: lines))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                if let interaction {
                    GeometryReader { proxy in
                        ForEach(Self.termBoxes(layouts, in: proxy), id: \.id) { box in
                            TermHotspot(index: box.index, focused: interaction.focused == box.index, interaction: interaction)
                                .frame(width: box.rect.width + 6, height: box.rect.height + 4)
                                .position(x: box.rect.midX, y: box.rect.midY)
                        }
                    }
                }
            }
            .onAppear {
                guard animate else { return }
                onStart()
                if reduceMotion {
                    elapsed = .greatestFiniteMagnitude // underlines appear without sweeping
                } else {
                    withAnimation(.linear(duration: PromptLanding.duration(lines: lines, terms: terms.count))) {
                        elapsed = PromptLanding.duration(lines: lines, terms: terms.count)
                    }
                }
            }
            .accessibilityLabel(text)
    }

    static func compose(_ segments: [PromptSegments.Segment]) -> Text {
        segments.reduce(Text(verbatim: "")) { text, segment in
            let piece = Text(verbatim: segment.text)
            let styled: Text = switch segment.kind {
            case .plain: piece.foregroundStyle(Ink.body)
            case .label: piece.foregroundStyle(Ink.secondary)
            case .term(let i): piece.foregroundStyle(Ink.strong).customAttribute(TermMark(index: i))
            }
            return Text("\(text)\(styled)")
        }
    }

    struct TermBox {
        var id: Int
        var index: Int
        var rect: CGRect
    }

    /// Each term run's rect in the text's own space, from the laid-out text.
    static func termBoxes(_ layouts: [Text.LayoutKey.AnchoredLayout], in proxy: GeometryProxy) -> [TermBox] {
        var out: [TermBox] = []
        for anchored in layouts {
            let origin = proxy[anchored.origin]
            for line in anchored.layout {
                for run in line {
                    guard let mark = run[TermMark.self] else { continue }
                    out.append(TermBox(id: out.count, index: mark.index, rect: run.typographicBounds.rect.offsetBy(dx: origin.x, dy: origin.y)))
                }
            }
        }
        return out
    }
}

struct PromptRenderer: TextRenderer {
    var elapsed: Double
    let lines: Int

    var animatableData: Double {
        get { elapsed }
        set { elapsed = newValue }
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for (i, line) in layout.enumerated() {
            let v = PromptLanding.line(i, at: elapsed)
            var g = ctx
            g.opacity = min(max(v, 0), 1)
            g.translateBy(x: 0, y: 4 * (1 - v))
            g.draw(line)
            for run in line {
                guard let mark = run[TermMark.self] else { continue }
                let p = PromptLanding.underline(mark.index, lines: lines, at: elapsed)
                guard p > 0 else { continue }
                let bounds = run.typographicBounds
                let bar = CGRect(x: bounds.rect.minX, y: bounds.origin.y + 3, width: bounds.width * p, height: 2)
                g.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(Ink.signal))
            }
        }
    }
}

/// An invisible region over a term: hover opens its gloss, and it reports where the term is.
struct TermHotspot: View {
    let index: Int
    let focused: Bool
    let interaction: TermInteraction

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .strokeBorder(Ink.white(focused ? 0.6 : 0), lineWidth: 1)
            .contentShape(Rectangle())
            .onHover { interaction.hover($0 ? index : nil) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(OverlayRoot.space)) } action: { interaction.place(index, $0) }
    }
}

// MARK: - The overlay's sheets

/// The ready sheet in the overlay: keys and actions go to the session.
struct OverlaySheet: View {
    @Bindable var model: OverlayModel
    let ready: DictationSession.Ready
    @State private var hoverTask: Task<Void, Never>?

    var body: some View {
        PromptSheet(text: ready.text, terms: ready.result.terms, target: model.target, context: model.contextLine,
                    landing: model.landing, onLanded: { model.landing = false },
                    onRetarget: ready.editing ? nil : { model.send(.retarget($0)) },
                    draft: ready.editing ? $model.draft : nil, interaction: interaction) {
            HStack(spacing: 12) {
                FidelityMark(terms: ready.result.terms.count, specifics: ready.result.intent.specifics.count,
                             clean: ready.result.fidelity.isClean)
                Spacer(minLength: 8)
                if ready.editing {
                    InkHint(text: "⌘↵ Insert", primary: true) {
                        model.send(.commitEdit(model.draft))
                        model.send(.insert(submit: true))
                    }
                    InkHint(text: "esc done") { model.send(.commitEdit(model.draft)) }
                } else if model.optionHeld {
                    InkHint(text: "⌥↵ Insert what I said", primary: true) { model.send(.insertSpoken(submit: false)) }
                    InkHint(text: "esc") { model.send(.cancel) }
                } else {
                    InkHint(text: "↵ Insert", primary: true) { model.send(.insert(submit: false)) }
                    InkHint(text: "⌘↵ send") { model.send(.insert(submit: true)) }
                    InkHint(text: "esc") { model.send(.cancel) }
                }
            }
        }
        .help("E edits the prompt. ⇥ switches agent. ⌥↵ inserts what you said.")
    }

    private var interaction: TermInteraction {
        TermInteraction(focused: model.focusedTerm, hover: { term in
            // Hover opens the gloss after 400 ms; leaving closes it unless the keyboard holds a term.
            hoverTask?.cancel()
            hoverTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(term == nil ? 120 : 400))
                guard !Task.isCancelled else { return }
                model.gloss = term ?? model.focusedTerm
            }
        }, place: { model.termRects[$0] = $1 })
    }
}

/// One ambiguity: the question in the app's one editorial face, why it matters, numbered options.
struct QuestionSheet: View {
    let model: OverlayModel
    let question: ClarifyingQuestion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(question.question)
                    .font(Theme.display(size: 17, weight: .medium))
                    .lineSpacing(22 - 17 * 1.2)
                    .foregroundStyle(Ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if !question.why.isEmpty {
                    Text(question.why)
                        .font(Theme.mono(size: 11))
                        .foregroundStyle(Ink.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                }
                VStack(spacing: 2) {
                    ForEach(Array(question.options.enumerated()), id: \.offset) { i, option in
                        Button { model.send(.answer(option)) } label: {
                            HStack(spacing: 12) {
                                Text("\(i + 1)").font(Theme.mono(size: 11)).foregroundStyle(Ink.tertiary)
                                Text(option).font(.system(size: 13)).foregroundStyle(Ink.body).lineLimit(2)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .frame(minHeight: 36)
                            .background(model.questionSelection == i ? Ink.hairline : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { if $0 { model.questionSelection = i } }
                        .accessibilityLabel("Option \(i + 1), \(option)")
                    }
                }
                .padding(.top, 14)
                .padding(.horizontal, -10)
            }
            .padding(EdgeInsets(top: 18, leading: 18, bottom: 12, trailing: 18))
            HStack(spacing: 12) {
                Text("Say it, or press a number")
                    .font(Theme.mono(size: 11))
                    .foregroundStyle(Ink.tertiary)
                Spacer()
                InkHint(text: question.options.count > 1 ? "1–\(question.options.count)" : "1") {}
                InkHint(text: "esc") { model.send(.cancel) }
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            .overlay(alignment: .top) { Rectangle().fill(Ink.hairline).frame(height: 0.5) }
        }
        .frame(width: 480)
    }
}

/// What a term means and why it's in this prompt: the gloss when "Explain added terms" asked for one,
/// else what the term settles.
struct GlossPopover: View {
    let term: TermUse
    static let width: CGFloat = 280

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(term.term)
                .font(Theme.mono(size: 12))
                .foregroundStyle(Ink.strong)
            if let gloss = term.gloss, !gloss.isEmpty {
                Text(gloss)
                    .font(.system(size: 12))
                    .foregroundStyle(Ink.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(term.use.flatMap { $0.isEmpty ? nil : $0 } ?? term.settles)
                .font(Theme.mono(size: 11))
                .foregroundStyle(Ink.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .padding(12)
        .frame(width: Self.width, alignment: .leading)
        .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Ink.raised).shadow(color: .black.opacity(0.35), radius: 12, y: 8) }
        .accessibilityElement(children: .combine)
    }
}
