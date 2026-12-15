import AppKit
import SottoKit
import SwiftUI

/// The overlay's root: the card (or pill), the gloss popover above it, and the margins the panel needs for
/// the shadow. `onSize` reports the whole size so the panel can hug it with its bottom edge fixed.
public struct OverlayRoot: View {
    let model: OverlayModel
    let onSize: (CGSize) -> Void

    public init(model: OverlayModel, onSize: @escaping (CGSize) -> Void = { _ in }) {
        self.model = model
        self.onSize = onSize
    }

    /// Room around the card for its shadow. The bottom margin is the 40 pt gap above the Dock (SPEC §1).
    public static let margins = EdgeInsets(top: 28, leading: 20, bottom: 40, trailing: 20)

    public var body: some View {
        ZStack(alignment: .topLeading) {
            OverlayView(model: model)
            if let anchor = model.gloss, case .ready(let r) = model.phase,
               let term = PromptTextView.highlights(in: r.text, terms: r.result.terms)[safe: anchor.term]?.term {
                // Above the term with an 8 pt gap, left edges aligned; the ZStack grows upward to fit it.
                GlossPopover(term: term)
                    .alignmentGuide(.top) { d in d[.bottom] + 8 - anchor.rect.minY }
                    .alignmentGuide(.leading) { _ in -min(max(0, anchor.rect.minX - 3), OverlayView.width - GlossPopover.width) }
                    .transition(.opacity.combined(with: .offset(y: 2)))
            }
        }
        .animation(SottoTokens.Easing.enter.animation(duration: SottoTokens.Duration.fast), value: model.gloss)
        .padding(Self.margins)
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { onSize($0) }
    }
}

public struct OverlayView: View {
    @Bindable var model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public static let width: CGFloat = 560

    public init(model: OverlayModel) { self.model = model }

    public var body: some View {
        Group {
            switch model.phase {
            case .inserted:
                InsertedPill(name: model.destinationName)
                    .frame(width: Self.width)
            case .idle, .cancelled:
                Color.clear.frame(width: Self.width, height: 0)
            default:
                card
                    .padding(EdgeInsets(top: 14, leading: 16, bottom: 12, trailing: 16))
                    .frame(width: Self.width, alignment: .leading)
                    .floatingSurface()
            }
        }
        .animation(Motion.resize(reduceMotion), value: PhaseKind(model.phase))
    }

    @ViewBuilder private var card: some View {
        switch model.phase {
        case .listening(let l):
            ListeningCard(model: model, mode: l.mode)
        case .transcribing, .compiling:
            CompilingCard(model: model)
        case .question(let a):
            QuestionCard(model: model, question: a.question)
        case .ready(let r):
            ReadyCard(model: model, ready: r)
        case .failed(let f):
            ErrorCard(model: model, error: f.error)
        case .idle, .inserted, .cancelled:
            EmptyView()
        }
    }
}

/// Phase identity for animations, ignoring payload changes such as new partial words.
private enum PhaseKind: Equatable {
    case idle, listening, compiling, question, ready, inserted, cancelled, failed
    init(_ p: DictationSession.Phase) {
        switch p {
        case .idle: self = .idle
        case .listening: self = .listening
        case .transcribing, .compiling: self = .compiling
        case .question: self = .question
        case .ready: self = .ready
        case .inserted: self = .inserted
        case .cancelled: self = .cancelled
        case .failed: self = .failed
        }
    }
}

// MARK: - Header

struct OverlayHeader<Leading: View>: View {
    let status: String
    let context: String?
    @ViewBuilder let leading: () -> Leading

    var body: some View {
        HStack(spacing: 8) {
            leading()
            Text(status)
                .font(.system(size: 13, weight: .semibold))
                .tracking(-0.08)
                .foregroundStyle(Theme.color(Theme.C.text))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let context {
                Text(context)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.color(Theme.C.textTertiary))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .frame(height: 28)
    }
}

// MARK: - Listening (SPEC §1.2)

struct ListeningCard: View {
    let model: OverlayModel
    let mode: DictationSession.InputMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            OverlayHeader(status: "Listening", context: model.contextLine) {
                SottoMark(pointScale: reduceMotion ? 1 : LevelSmoother.pointScale(model.level))
                    .frame(width: 18, height: 18)
            }
            if !(model.spoken + model.volatileTail).isEmpty {
                SpokenWords(stable: model.spoken, tail: model.volatileTail, dimmed: false)
                    .padding(.top, 8)
                    .transition(.opacity)
            }
            HintRow([
                KeyHint(model.hotkey.label, releaseLabel) { model.send(.finishSpeaking) },
                KeyHint("esc", "Cancel") { model.send(.cancel) },
            ])
            .frame(height: 24)
            .padding(.top, 10)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Listening")
    }

    private var releaseLabel: String {
        switch (mode, model.dictating) {
        case (.hold, false): "Release to compile"
        case (.hold, true): "Release to insert"
        case (.handsFree, false): "Press to compile"
        case (.handsFree, true): "Press to insert"
        }
    }
}

/// Live words: system 15/22 in `textSpoken`, the volatile tail in `text`; three lines at most, older lines
/// scrolling up under a 22 pt top fade.
struct SpokenWords: View {
    let stable: String
    let tail: String
    let dimmed: Bool
    @State private var height: CGFloat = 0

    private static let maxHeight: CGFloat = 66

    var body: some View {
        Text(attributed)
            .font(.system(size: 15))
            .tracking(-0.1)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .frame(height: min(max(height, 22), Self.maxHeight), alignment: .bottom)
            .clipped()
            .mask {
                if height > Self.maxHeight {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 22 / Self.maxHeight)],
                                   startPoint: .top, endPoint: .bottom)
                } else {
                    Rectangle()
                }
            }
            .opacity(dimmed ? 0.7 : 1)
            .animation(Motion.instant, value: stable)
            .accessibilityLabel(stable + tail)
    }

    private var attributed: AttributedString {
        var a = AttributedString(stable.isEmpty || tail.isEmpty || stable.hasSuffix(" ") ? stable : stable + " ")
        a.foregroundColor = Theme.color(dimmed ? Theme.C.textTertiary : Theme.C.textSpoken)
        var b = AttributedString(tail)
        b.foregroundColor = Theme.color(dimmed ? Theme.C.textTertiary : Theme.C.text)
        return a + b
    }
}

// MARK: - Compiling (SPEC §1.3)

struct CompilingCard: View {
    let model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            OverlayHeader(status: model.dictating ? "Cleaning up" : "Compiling", context: model.contextLine) {
                // The point holds at 55% and pulses to 100% at 1 Hz; static under Reduce Motion.
                TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { ctx in
                    let t = ctx.date.timeIntervalSinceReferenceDate
                    SottoMark(pointOpacity: reduceMotion ? 0.55 : 0.55 + 0.45 * (0.5 - 0.5 * cos(2 * .pi * t)))
                }
                .frame(width: 18, height: 18)
            }
            if !(model.spoken + model.volatileTail).isEmpty {
                SpokenWords(stable: model.spoken + model.volatileTail, tail: "", dimmed: true)
                    .padding(.top, 8)
            }
            if !model.dictating {
                StageRowView(model: model)
                    .padding(.top, 10)
            }
        }
    }
}

struct StageRowView: View {
    let model: OverlayModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
            let rows = model.stages.visible(at: ctx.date)
            HStack(spacing: 14) {
                ForEach(rows) { row in
                    HStack(spacing: 6) {
                        if row.isDone {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.color(Theme.C.textTertiary))
                        } else {
                            Circle().fill(Theme.color(Theme.C.signal)).frame(width: 6, height: 6)
                        }
                        Text(row.label(repo: model.repoName, agent: model.target ?? .other))
                            .foregroundStyle(Theme.color(row.isDone ? Theme.C.textTertiary : Theme.C.text))
                            .lineLimit(1)
                    }
                    .transition(.opacity)
                }
                Spacer(minLength: 8)
                Text(model.stages.elapsed(at: ctx.date))
                    .monospacedDigit()
                    .foregroundStyle(Theme.color(Theme.C.textTertiary))
                    .accessibilityHidden(true)
            }
            .font(Theme.mono(Theme.T.promptSmall))
            .frame(height: 24)
            .animation(Motion.instant, value: rows.map(\.stage))
        }
    }
}

// MARK: - Question (SPEC §1.4)

struct QuestionCard: View {
    let model: OverlayModel
    let question: ClarifyingQuestion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            OverlayHeader(status: "One question", context: model.contextLine) {
                SottoMark().frame(width: 18, height: 18)
            }
            Text(question.question)
                .font(.system(size: 17, weight: .semibold))
                .tracking(-0.2)
                .lineSpacing(1)
                .foregroundStyle(Theme.color(Theme.C.text))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            if !question.why.isEmpty {
                Text(question.why)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            VStack(spacing: 6) {
                ForEach(Array(question.options.enumerated()), id: \.offset) { i, option in
                    OptionRow(number: i + 1, text: option, selected: model.questionSelection == i) {
                        model.send(.answer(option))
                    }
                    .onHover { inside in if inside { model.questionSelection = i } }
                }
            }
            .padding(.top, 12)
            HintRow([
                KeyHint(question.options.count > 1 ? "1–\(question.options.count)" : "1", "Choose"),
                KeyHint("esc", "Cancel") { model.send(.cancel) },
            ])
            .frame(height: 24)
            .padding(.top, 10)
        }
    }
}

struct OptionRow: View {
    let number: Int
    let text: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Keycap("\(number)")
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.color(Theme.C.text))
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .background(selected ? Theme.color(Theme.C.surface) : Theme.color(Theme.C.surfaceSunken).opacity(0.8),
                        in: RoundedRectangle(cornerRadius: Theme.R.md, style: .continuous))
            .hairline(Theme.R.md, color: selected ? Theme.C.lineStrong : Theme.C.line)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Option \(number), \(text)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Ready (SPEC §1.5, §1.6, §1.9)

struct ReadyCard: View {
    @Bindable var model: OverlayModel
    let ready: DictationSession.Ready
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var moreBelow = false
    @State private var hoverTask: Task<Void, Never>?

    /// Where the prompt text starts inside the card: card padding 14 / 16, header 28, gap 10, then the
    /// well's padding 14 / 16.
    private static let textOrigin = CGPoint(x: 16 + 16, y: 14 + 28 + 10 + 14)
    private static let wellTextMaxHeight: CGFloat = 380 - 28

    var body: some View {
        let termCount = PromptTextView.highlights(in: ready.text, terms: ready.result.terms).count
        TimelineView(.animation(minimumInterval: nil, paused: model.settleDone)) { ctx in
            let settle = Settle(elapsed: model.settleDone ? nil : model.settleStartedAt.map { ctx.date.timeIntervalSince($0) },
                                terms: termCount, reduceMotion: reduceMotion)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    TargetChips(selected: model.target, focused: model.focus == .chips) { agent in
                        model.send(.retarget(agent))
                    }
                    .disabled(ready.editing)
                    Spacer(minLength: 8)
                    if let repo = model.repoLine {
                        Text(repo)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.color(Theme.C.textTertiary))
                            .lineLimit(1)
                    }
                }
                .frame(height: 28)

                well(settle)
                    .padding(.top, 10)

                footer(settle)
                    .frame(height: 24)
                    .padding(.top, 10)
            }
        }
        .task(id: model.settleStartedAt) {
            guard !model.settleDone else { return }
            try? await Task.sleep(for: .seconds(Settle.duration(terms: termCount, reduceMotion: reduceMotion)))
            model.finishSettle()
        }
    }

    private func well(_ settle: Settle) -> some View {
        PromptTextView(text: ready.text, terms: ready.result.terms, maxHeight: Self.wellTextMaxHeight, editable: ready.editing,
                       draft: $model.draft, highlightProgress: settle.highlights, focusedTerm: model.focusedTerm,
                       onHover: hovered, onMoreBelow: { moreBelow = $0 },
                       onFocusAnchor: { model.gloss = GlossAnchor(term: $0.term, rect: cardRect($0.rect)) })
            .id(ready.result.prompt)
            .transition(.opacity.animation(Motion.instant))
            .opacity(settle.textOpacity)
            .offset(y: settle.textOffset)
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.color(Theme.C.surface), in: RoundedRectangle(cornerRadius: Theme.R.lg, style: .continuous))
            .overlay(alignment: .bottom) {
                if moreBelow {
                    LinearGradient(colors: [Theme.color(Theme.C.surface).opacity(0), Theme.color(Theme.C.surface)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 16)
                        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: Theme.R.lg, bottomTrailingRadius: Theme.R.lg))
                        .allowsHitTesting(false)
                }
            }
            .hairline(Theme.R.lg)
            .overlay {
                if ready.editing {
                    RoundedRectangle(cornerRadius: Theme.R.lg + 4, style: .continuous)
                        .strokeBorder(Theme.color(Theme.C.focus), lineWidth: 2)
                        .padding(-4)
                }
            }
            .animation(Motion.standard(reduceMotion), value: ready.text)
    }

    @ViewBuilder private func footer(_ settle: Settle) -> some View {
        HStack(spacing: 12) {
            FidelityLine(result: ready.result)
                .opacity(settle.fidelityOpacity)
                .layoutPriority(0)
            Spacer(minLength: 8)
            if ready.editing {
                HintRow([
                    KeyHint("⌘↩", "Insert and send") { commitAndInsert() },
                    KeyHint("esc", "Stop editing") { model.send(.commitEdit(model.draft)) },
                ])
                .layoutPriority(1)
            } else {
                HintRow([
                    KeyHint("↩", "Insert") { model.send(.insert(submit: false)) },
                    KeyHint("⌘↩", "Insert and send") { model.send(.insert(submit: true)) },
                    KeyHint("E", "Edit") { model.send(.edit) },
                    KeyHint("esc") { model.send(.cancel) },
                ])
                .layoutPriority(1)
            }
        }
    }

    private func commitAndInsert() {
        model.send(.commitEdit(model.draft))
        model.send(.insert(submit: true))
    }

    private func cardRect(_ textRect: CGRect) -> CGRect {
        textRect.offsetBy(dx: Self.textOrigin.x, dy: Self.textOrigin.y)
    }

    /// Hover opens the gloss after 300 ms and closes it 100 ms after the pointer leaves (SPEC §1.5).
    private func hovered(_ hover: PromptTextView.Hover?) {
        hoverTask?.cancel()
        hoverTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(hover == nil ? 100 : 300))
            guard !Task.isCancelled else { return }
            if let hover {
                model.gloss = GlossAnchor(term: hover.term, rect: cardRect(hover.rect))
            } else if model.focusedTerm == nil {
                model.gloss = nil
            }
        }
    }
}

/// The settle (SPEC §1.9) as a function of time since the card appeared. `elapsed` nil means done.
struct Settle {
    var textOpacity = 1.0
    var textOffset = 0.0
    var highlights: [Double]
    var fidelityOpacity = 1.0

    static let termGap = 0.04

    static func duration(terms: Int, reduceMotion: Bool) -> Double {
        let d = SottoTokens.Duration.self
        return reduceMotion ? d.fast : d.base + Double(max(terms - 1, 0)) * termGap + d.fast + d.fast
    }

    init(elapsed: Double?, terms: Int, reduceMotion: Bool) {
        highlights = Array(repeating: 1, count: terms)
        guard let t = elapsed else { return }
        let d = SottoTokens.Duration.self
        if reduceMotion {
            // Movement becomes a cross-fade; the highlighter pass is instant.
            textOpacity = min(1, t / d.fast)
            fidelityOpacity = textOpacity
            return
        }
        let e = SottoTokens.Easing.self
        let textP = CubicBezier.value(x1: e.enter.x1, y1: e.enter.y1, x2: e.enter.x2, y2: e.enter.y2, at: t / d.base)
        textOpacity = textP
        textOffset = 4 * (1 - textP)
        for i in 0..<terms {
            let start = d.base + Double(i) * Self.termGap
            highlights[i] = CubicBezier.value(x1: e.highlight.x1, y1: e.highlight.y1, x2: e.highlight.x2, y2: e.highlight.y2,
                                              at: (t - start) / d.fast)
        }
        let fidelityStart = d.base + Double(max(terms - 1, 0)) * Self.termGap + d.fast
        fidelityOpacity = min(max((t - fidelityStart) / d.fast, 0), 1)
    }
}

/// Target chips: a segmented control, Claude · Codex · Cursor · Gemini (SPEC §1.5, §2.1 small variant).
public struct TargetChips: View {
    let selected: AgentKind?
    let focused: Bool
    let small: Bool
    let onSelect: (AgentKind) -> Void

    public init(selected: AgentKind?, focused: Bool = false, small: Bool = false, onSelect: @escaping (AgentKind) -> Void) {
        self.selected = selected
        self.focused = focused
        self.small = small
        self.onSelect = onSelect
    }

    public var body: some View {
        let targets = CardKeys.targets
        HStack(spacing: 2) {
            ForEach(Array(targets.enumerated()), id: \.element) { i, agent in
                let on = agent == selected
                Button { onSelect(agent) } label: {
                    Text(agent.shortName)
                        .font(.system(size: small ? 11.5 : 12, weight: .medium))
                        .padding(.horizontal, small ? 8 : 10)
                        .frame(height: small ? 22 : 24)
                        .foregroundStyle(Theme.color(on ? Theme.C.onPrimary : Theme.C.textSecondary))
                        .background {
                            if on { RoundedRectangle(cornerRadius: Theme.R.sm, style: .continuous).fill(Theme.color(Theme.C.primary)) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Target, \(agent.shortName), \(i + 1) of \(targets.count)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.color(Theme.C.surfaceSunken).opacity(0.85), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(Theme.color(Theme.C.focus), lineWidth: 2)
                    .padding(-4)
            }
        }
        .animation(Motion.instant, value: selected)
    }
}

/// "● 1 term added · 4 phrases kept" ("· your words checked" with no kept phrases), or the warning when a phrase changed (SPEC §1.5).
public struct FidelityLine: View {
    let terms: Int
    let specifics: Int
    let clean: Bool

    public init(terms: Int, specifics: Int, clean: Bool) {
        self.terms = terms
        self.specifics = specifics
        self.clean = clean
    }

    public init(result: CompiledPrompt) {
        self.init(terms: result.terms.count, specifics: result.intent.specifics.count, clean: result.fidelity.isClean)
    }

    public var body: some View {
        Group {
            if clean {
                HStack(spacing: 6) {
                    if terms > 0 {
                        Circle().fill(Theme.color(Theme.C.signalStrong)).frame(width: 6, height: 6)
                    }
                    Text(FidelitySummary.line(terms: terms, specifics: specifics))
                        .foregroundStyle(Theme.color(Theme.C.textTertiary))
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 11, weight: .medium))
                    Text(FidelitySummary.warning)
                }
                .foregroundStyle(Theme.color(Theme.C.danger))
            }
        }
        .font(Theme.mono(Theme.T.promptSmall))
        .lineLimit(1)
        .truncationMode(.tail)
    }
}

/// What a highlighted term means and the decision it settles (SPEC §1.5).
struct GlossPopover: View {
    let term: TermUse
    static let width: CGFloat = 288

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(term.term)
                .font(Theme.mono(size: 12, weight: .semibold))
                .foregroundStyle(Theme.color(Theme.C.signalStrong))
            if let gloss = term.gloss, !gloss.isEmpty {
                Text(gloss)
                    .font(.system(size: 13))
                    .lineSpacing(2)
                    .foregroundStyle(Theme.color(Theme.C.text))
                    .padding(.top, 4)
            }
            if let use = term.use, !use.isEmpty {
                label("In this prompt").padding(.top, 10)
                Text(use)
                    .font(.system(size: 12))
                    .lineSpacing(2)
                    .foregroundStyle(Theme.color(Theme.C.text))
                    .padding(.top, 2)
            }
            label("Settles").padding(.top, 10)
            Text(term.settles)
                .font(.system(size: 12))
                .lineSpacing(2)
                .foregroundStyle(Theme.color(Theme.C.textSecondary))
                .padding(.top, 2)
            if let said = term.replaces, !said.isEmpty {
                label("You said").padding(.top, 10)
                Text("“\(said)”")
                    .font(Theme.mono(Theme.T.promptSmall))
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .padding(.top, 2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .frame(width: Self.width, alignment: .leading)
        .background(Theme.color(Theme.C.surfaceRaised), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .hairline(12, color: Theme.C.lineStrong)
        .tokenShadow(SottoTokens.Shadows.popover)
        .accessibilityElement(children: .combine)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Theme.color(Theme.C.textTertiary))
    }
}

// MARK: - Inserted (SPEC §1.7)

struct InsertedPill: View {
    let name: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 18))
                .foregroundStyle(Theme.color(Theme.C.success))
            Text("Inserted into \(name)")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.color(Theme.C.text))
        }
        .padding(.leading, 14)
        .padding(.trailing, 18)
        .frame(height: 44)
        .floatingSurface(radius: 22)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Error (SPEC §1.8)

struct ErrorCard: View {
    let model: OverlayModel
    let error: SottoError

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            OverlayHeader(status: error.title, context: model.contextLine) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.color(Theme.C.danger))
                    .frame(width: 18, height: 18)
                    .accessibilityLabel("Error")
            }
            Text(error.message)
                .font(.system(size: 13))
                .lineSpacing(3)
                .foregroundStyle(Theme.color(Theme.C.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 500, alignment: .leading)
                .padding(.top, 8)
            HStack(spacing: 8) {
                ForEach(error.actions.filter { $0 != error.primary }, id: \.self) { action in
                    Button(action.title) { model.send(.recover(action)) }
                        .buttonStyle(SottoButtonStyle(.secondary))
                }
                Spacer(minLength: 8)
                HintRow(hints)
            }
            .padding(.top, 12)
        }
    }

    private var hints: [KeyHint] {
        var hints: [KeyHint] = []
        if let primary = error.primary {
            hints.append(KeyHint("↩", primary.title) { model.send(.recover(primary)) })
        }
        hints.append(KeyHint("esc") { model.send(.cancel) })
        return hints
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
