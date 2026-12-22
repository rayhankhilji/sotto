import SottoKit
import SwiftUI

/// The ready card (WILLOW-STUDY §6): the pager and close, what you said, the prompt with its added terms
/// underlined, then four small buttons (copy, good, bad, try again), Ask follow up and the one white primary,
/// Confirm. Laid out at the card's width from the first frame, so nothing re-wraps while the card grows; the
/// content arrives as one (`CardShape`).
struct ReadyCard: View {
    @Bindable var model: OverlayModel
    /// Nil while the card shows a preview (`compile.partial`): Confirm, the tools and Ask follow up wait for it.
    let ready: DictationSession.Ready?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var editing: Bool { ready?.editing ?? false }
    private var pending: Bool { ready == nil }

    static let width = CGFloat(OverlayMotion.cardWidth)
    /// Everything but the prompt: padding, header, gaps, a three-line transcript box and the two footer rows.
    static let chrome: CGFloat = 20 + 28 + 14 + 91 + 14 + 14 + 30 + 8 + 36 + 20

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let shown = model.shown {
                header
                // The pager swaps the words inside one box, whose height follows; the prompt swaps 20 ms later.
                TranscriptBox(text: shown.utterance, page: model.page, onExpand: { model.dismissHint() })
                    .padding(.top, 14)
                prompt(shown)
                    .padding(.top, 14)
                tools(shown).padding(.top, 14)
                actions.padding(.top, 8)
            }
        }
        .padding(20)
        .frame(width: Self.width, alignment: .leading)
        .frame(maxHeight: model.maxCardHeight)
    }

    /// The pager ("1 / 1" with one prompt) and close (esc).
    private var header: some View {
        let (index, count) = model.pagerPosition
        return HStack(spacing: 0) {
            HStack(spacing: 8) {
                pagerButton(.chevronLeft, label: "Earlier prompt", enabled: index > 1) { model.turnPage(older: true) }
                Text("\(index) / \(count)")
                    .font(OverlayType.support)
                    .foregroundStyle(Ink.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .accessibilityLabel("Prompt \(index) of \(count)")
                pagerButton(.chevronRight, label: "Later prompt", enabled: index < count) { model.turnPage(older: false) }
            }
            .animation(Motion.settle(reduceMotion), value: index)
            Spacer(minLength: 8)
            CloseButton { model.send(.cancel) }
                .help("Close (esc)")
        }
        .frame(height: 28)
    }

    private func pagerButton(_ icon: SottoIcon, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SottoIconImage(icon: icon, size: 15).foregroundStyle(Ink.tertiary).opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// The prompt: scrolls past the card's height with a 28 pt bottom fade, never a hard-clipped line. The pager
    /// swaps it in place (no blur, no scale: large text stays at frame rate).
    @ViewBuilder private func prompt(_ shown: OverlayModel.Shown) -> some View {
        let maxHeight = max(84, model.maxCardHeight - Self.chrome)
        if editing, shown.isCurrent {
            TextEditor(text: $model.draft)
                .font(OverlayType.body)
                .lineSpacing(PromptText.lineSpacing)
                .foregroundStyle(Ink.text)
                .scrollContentBackground(.hidden)
                .frame(height: min(maxHeight, 220))
                .accessibilityLabel("Edit the prompt")
        } else {
            FadingScroll(maxHeight: maxHeight) {
                // One prompt at a time: the old leaves before the new arrives, in the same place.
                ZStack(alignment: .topLeading) {
                    PromptText(text: shown.text, terms: shown.terms, upgrades: shown.upgrades, animate: model.landing,
                               onStart: { model.landing = false })
                        .id(shown.key)
                        .transition(.swap(reduceMotion, after: 0.02, blur: 0))
                }
            }
            .animation(Motion.overlay(OverlayMotion.cardGrow, reduceMotion), value: shown.text)
        }
    }

    /// Copy (C), good, bad and try again (R): small, together.
    private func tools(_ shown: OverlayModel.Shown) -> some View {
        HStack(spacing: 2) {
            IconButton(icon: .copy, label: "Copy the prompt (C)", flashed: model.flash == .copy) { model.copyShown() }
            if shown.isCurrent {
                SymbolButton(symbol: "hand.thumbsup", label: "Good prompt", on: ready?.rating == .good) { model.send(.rate(.good)) }
                SymbolButton(symbol: "hand.thumbsdown", label: "Bad prompt", on: ready?.rating == .bad) { model.send(.rate(.bad)) }
                IconButton(icon: .retry, label: "Try again (R)", flashed: model.flash == .retry) { model.recompile() }
            }
            Spacer(minLength: 0)
        }
        .frame(height: 30)
        .disabled(editing || pending)
        .opacity(pending ? 0.4 : 1)
        .animation(Motion.overlay(OverlayMotion.cardIn, reduceMotion), value: pending)
    }

    /// Ask follow up (hold fn ⌘, or hold the button) and Confirm (↵).
    private var actions: some View {
        HStack(spacing: 8) {
            if !editing, model.shown?.isCurrent == true {
                FollowUpButton(model: model)
                    .disabled(pending)
                    .opacity(pending ? 0.4 : 1)
            }
            Spacer(minLength: 8)
            ConfirmButton(model: model, key: editing ? "⌘↵" : "↵", pending: pending) {
                if editing {
                    model.send(.commitEdit(model.draft))
                    model.send(.insert(submit: false))
                } else if model.optionHeld {
                    model.insertSpoken(submit: model.commandHeld)
                } else {
                    model.insert(submit: model.commandHeld)
                }
            }
        }
        .frame(height: 36)
        .animation(Motion.overlay(OverlayMotion.cardIn, reduceMotion), value: pending)
    }
}

/// The one white primary: "Confirm" and its ↵ chip. Pressing (click or Return) dips it to 0.95 at 80% over
/// 150 ms, then springs it to 1.05 over 300 ms (WILLOW-STUDY §5, the one give in the overlay).
struct ConfirmButton: View {
    let model: OverlayModel
    let key: String
    /// The prompt on the card is still a preview: Confirm is dimmed, its ↵ chip turns to the spinner, and it does
    /// nothing until the result arrives.
    var pending = false
    let action: () -> Void
    @State private var scale: CGFloat = 1
    @State private var dimmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            model.confirmPressed()
            action()
        } label: {
            HStack(spacing: 10) {
                Text("Confirm").font(OverlayType.name).foregroundStyle(Ink.onPrimary)
                ZStack {
                    KeyChip(key: key, light: true).opacity(pending ? 0 : 1)
                    if pending { Spinner(color: Ink.onPrimary).frame(width: 12, height: 12) }
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 7)
            .frame(height: 36)
            .background(Ink.primary, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(pending)
        .scaleEffect(scale)
        .opacity(pending ? 0.5 : dimmed ? OverlayMotion.pressOpacity : 1)
        .onChange(of: model.confirmPresses) { if !pending { press() } }
        .accessibilityLabel(pending ? "Confirm, still writing" : "Confirm")
    }

    private func press() {
        guard !reduceMotion else { return }
        withAnimation(OverlayMotion.pressDown.animation) {
            scale = OverlayMotion.pressScales.down
            dimmed = true
        }
        Task {
            try? await Task.sleep(for: .seconds(OverlayMotion.pressDown.duration))
            withAnimation(OverlayMotion.pressUp.animation) {
                scale = OverlayMotion.pressScales.up
                dimmed = false
            }
        }
    }
}

/// Ask follow up: hold it (or fn with ⌘) and speak a change; the prompt is compiled again with it applied and the
/// card's prompt moves to the pager.
struct FollowUpButton: View {
    let model: OverlayModel
    @State private var holding = false

    var body: some View {
        HStack(spacing: 8) {
            Text("Ask follow up").font(OverlayType.action).foregroundStyle(Ink.secondary)
            HStack(spacing: 4) {
                KeyChip(key: "fn")
                KeyChip(key: "⌘")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(holding ? Ink.raisedHover : Ink.raised, in: Capsule())
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard !holding else { return }
                holding = true
                model.send(.startFollowUp(.hold))
            }
            .onEnded { _ in
                holding = false
                model.send(.finishSpeaking)
            })
        .help("Hold and say what to change")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ask follow up. Hold fn and command, then speak.")
    }
}

/// A small SF Symbol button for the card's good and bad: lit while chosen.
struct SymbolButton: View {
    let symbol: String
    let label: String
    let on: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: on ? symbol + ".fill" : symbol)
                .font(OverlayType.support)
                .foregroundStyle(on ? Ink.text : Ink.white(0.9))
                .frame(width: 30, height: 30)
                .background(hovered || on ? Ink.raised : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Which project the prompt's context came from (context pack v2): "Using pool-hall", or "Which project?" when
/// the engine wasn't sure enough to use one. Its menu lists the other candidates; picking one gathers again and
/// compiles the prompt again with it.
struct ProjectChipMenu: View {
    let chip: ProjectChip
    let enabled: Bool
    let choose: (String) -> Void

    var body: some View {
        Menu {
            if chip.choices.isEmpty {
                Text("No other projects found")
            } else {
                Section(chip.used ? "Not this project?" : "Use one of these") {
                    ForEach(chip.choices, id: \.project) { choice in
                        Button(choice.name) { choose(choice.project) }
                    }
                }
            }
        } label: {
            Text(chip.title)
                .font(OverlayType.support)
                .foregroundStyle(chip.used ? Ink.secondary : Ink.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(Ink.raised, in: Capsule())
                .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!enabled)
        .accessibilityLabel(chip.used ? "\(chip.title). Choose another project." : "Which project? Choose one.")
    }
}

/// What you said: a `raised` box, three lines (overlayPrompt); if it truncates, "Show all" over a 44 pt fade expands
/// it. `compact` is the History row's version: 13/18, two lines, tighter padding and corners. `page` changes
/// when the pager turns: the words swap inside the one box, whose height follows, and Show all goes with them.
struct TranscriptBox: View {
    let text: String
    var page = 0
    var fill = Ink.raised
    var ink = Ink.transcript
    var compact = false
    var onExpand: () -> Void = {}
    @State private var all = false
    @State private var fullHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let lineHeight = compact ? OverlayType.compactLineHeight : OverlayType.bodyLineHeight
        let lines = compact ? 2 : 3
        let truncated = !compact && !all && fullHeight > CGFloat(lines) * lineHeight + 1
        let label = Text(text).font(compact ? OverlayType.compact : OverlayType.body).lineSpacing(OverlayType.leading(compact: compact))
        let edge = lineHeight * 0.6
        ZStack(alignment: .topLeading) {
            label
                .foregroundStyle(ink)
                .lineLimit(all ? nil : lines)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(page)
                .transition(.swap(reduceMotion, blur: 0))
        }
        .background(alignment: .topLeading) {
            label.fixedSize(horizontal: false, vertical: true).hidden()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
        }
        // While Show all grows the box, the lines it has not reached yet fade in under a soft edge instead of
        // drawing past it.
        .mask(alignment: .top) {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [Ink.mask, .clear], startPoint: .top, endPoint: .bottom).frame(height: edge)
            }
            .padding(.bottom, -edge)
        }
        .overlay(alignment: .bottomTrailing) {
            if truncated {
                Button("Show all") { expand() }
                    .buttonStyle(.plain)
                    .font(OverlayType.action)
                    .foregroundStyle(Ink.text)
                    .padding(.leading, 44)
                    .background(LinearGradient(colors: [fill.opacity(0), fill], startPoint: .leading, endPoint: UnitPoint(x: 0.45, y: 0.5)))
                    .id(page)
                    // It goes before the lines it uncovers can pass under it, and comes back with its page's words.
                    .transition(.swap(reduceMotion, blur: 0))
            }
        }
        .padding(.vertical, compact ? 10 : 14)
        .padding(.horizontal, compact ? 12 : 16)
        .background(fill, in: RoundedRectangle(cornerRadius: compact ? OverlayGeometry.row : OverlayGeometry.box, style: .continuous))
        .onChange(of: page) { withAnimation(Motion.morph(reduceMotion)) { all = false } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("You said: \(text)")
    }

    private func expand() {
        onExpand()
        withAnimation(Motion.morph(reduceMotion)) { all = true }
    }
}

/// The agent pill: the target's name and a `⇥` chip. Click or ⇥ cycles Claude Code → Codex → Cursor →
/// Gemini: a re-render from the same intent, no model call. The name swaps in place and the pill's width
/// follows it on `settle` (`SwapLabel`): a longer name grows the pill first, a shorter one waits for the old.
struct AgentPill: View {
    let agent: AgentKind?
    let name: String
    /// The detected model's provider, for a harness without one: a tile before the name.
    var provider: String? = nil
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
            HStack(spacing: 0) {
                if let provider { ProviderTile(provider: provider).padding(.trailing, 8) }
                SwapLabel(text: name, font: OverlayType.name, color: Ink.text)
                if enabled { KeyChip(key: "⇥").padding(.leading, 8) }
            }
            .padding(.leading, 14)
            .padding(.trailing, enabled ? 6 : 14)
            .frame(height: 36)
            .background(Ink.raised, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel("Agent: \(name). Press Tab for the next.")
    }
}

/// Scrolls its content past `maxHeight`, fading the last 28 pt while more is hidden below. The fade is worked
/// out from the content's own height and the scroll offset, so it is there on the first frame, before any
/// overflowing line can show under the footer.
struct FadingScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat = 0
    @State private var offset: CGFloat = 0
    @State private var scrolled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let frame = min(max(height, PromptText.lineHeight), maxHeight)
        let hiddenBelow = height - offset - frame
        ScrollView {
            content()
                .padding(.bottom, 4)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollIndicators(scrolled ? .automatic : .hidden)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { old, new in
            offset = new
            if old != new, height > maxHeight { scrolled = true }
        }
        .mask {
            VStack(spacing: 0) {
                Ink.mask
                LinearGradient(colors: [Ink.mask, hiddenBelow > 1 ? .clear : Ink.mask], startPoint: .top, endPoint: .bottom).frame(height: 28)
            }
        }
        .frame(height: frame)
        .animation(Motion.morph(reduceMotion), value: height)
    }
}

/// Marks the terms Sotto added, and the words it upgraded, inside the prompt's `Text`. `index` orders the underlines'
/// sweep: added terms in prompt order, then upgrades that aren't added terms.
struct TermMark: TextAttribute {
    let index: Int
    /// The vocabulary upgrade under this mark, for its hover note.
    var upgrade: Int?
    /// An upgrade that isn't an added term: a quieter underline.
    var quiet = false
}

/// Where each upgrade's mark was drawn, written by the renderer and read on hover. Rendering can't hand values back
/// to the view, so the renderer records into this box; the view reads it when the pointer moves.
final class UpgradeMarks: @unchecked Sendable {
    // @unchecked: every access holds the lock.
    private let lock = NSLock()
    private var rects: [Int: [CGRect]] = [:]

    func record(_ found: [Int: [CGRect]]) {
        lock.withLock { rects = found }
    }

    /// The upgrade under `point` (the text's own coordinates) and the line rect it was hit on.
    func hit(_ point: CGPoint) -> UpgradeHover? {
        lock.withLock {
            for (i, list) in rects {
                if let r = list.first(where: { $0.insetBy(dx: -2, dy: -3).contains(point) }) { return UpgradeHover(index: i, rect: r) }
            }
            return nil
        }
    }
}

struct UpgradeHover: Equatable {
    var index: Int
    var rect: CGRect
}

/// The prompt in SF Pro (overlayPrompt), drawn from its Markdown or XML (`PromptMarkup`) while copy and insert
/// keep the text exactly as returned: white, and under each added term a 1.5 pt accent
/// underline 3 pt below the baseline that sweeps in from 620 ms (240 ms a term, 80 ms apart). Upgraded words
/// (`VocabularyUpgrade`) are marked too, more quietly when Sotto didn't add them as terms, and hovering one says
/// what you said and what the term means.
struct PromptText: View {
    let text: String
    let terms: [TermUse]
    var upgrades: [VocabularyUpgrade] = []
    /// "said" on the voice card, "wrote" in the coach.
    var verb = "said"
    var ink = Ink.text
    var accent = Ink.accent
    let onStart: () -> Void
    private let animate: Bool
    @State private var elapsed: Double
    @State private var marks = UpgradeMarks()
    @State private var hovered: UpgradeHover?
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let lineHeight = OverlayType.bodyLineHeight
    static let lineSpacing = OverlayType.leading(compact: false)
    static let tipWidth: CGFloat = 240

    init(text: String, terms: [TermUse], upgrades: [VocabularyUpgrade] = [], verb: String = "said", ink: Color = Ink.text,
         accent: Color = Ink.accent, animate: Bool, onStart: @escaping () -> Void = {}) {
        self.text = text
        self.terms = terms
        self.upgrades = upgrades
        self.verb = verb
        self.ink = ink
        self.accent = accent
        self.animate = animate
        self.onStart = onStart
        _elapsed = State(initialValue: animate ? 0 : .greatestFiniteMagnitude)
    }

    var body: some View {
        Self.compose(PromptMarkup.runs(text, terms: terms, upgrades: upgrades), ink: ink)
            .font(OverlayType.body)
            .lineSpacing(Self.lineSpacing)
            .textRenderer(PromptRenderer(elapsed: elapsed, accent: accent, marks: upgrades.isEmpty ? nil : marks))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onContinuousHover { phase in
                guard !upgrades.isEmpty else { return }
                switch phase {
                case .active(let point): hovered = marks.hit(point)
                case .ended: hovered = nil
                }
            }
            .overlay(alignment: .topLeading) { tip }
            .onAppear {
                guard animate else { return }
                onStart()
                if reduceMotion {
                    elapsed = .greatestFiniteMagnitude // underlines appear without sweeping
                } else {
                    let total = PromptLanding.duration(terms: terms.count + upgrades.count)
                    withAnimation(.linear(duration: total)) { elapsed = total }
                }
            }
            .accessibilityLabel(Self.spoken(text, terms: terms, upgrades: upgrades, verb: verb))
    }

    /// The hovered upgrade's note: above its word, or below it on the first line, kept inside the text's width.
    @ViewBuilder private var tip: some View {
        if let h = hovered, let upgrade = upgrades[safe: h.index] {
            let width = self.width
            UpgradeTip(text: PromptMarkup.upgradeNote(upgrade, verb: verb))
                .alignmentGuide(.leading) { d in -min(max(0, h.rect.minX), max(0, width - d.width)) }
                .alignmentGuide(.top) { d in
                    let above = h.rect.minY - d.height - 6
                    return above >= 0 ? -above : -(h.rect.maxY + 6)
                }
                .allowsHitTesting(false)
                .transition(.blurIn(reduceMotion, scale: 1))
                .id(h.index)
        }
    }

    /// VoiceOver reads the prompt as shown (no markers), with "added term" after each added term and what you said
    /// after each upgrade.
    static func spoken(_ text: String, terms: [TermUse], upgrades: [VocabularyUpgrade] = [], verb: String = "said") -> String {
        PromptMarkup.runs(text, terms: terms, upgrades: upgrades).map { r in
            if let u = r.upgrade.flatMap({ upgrades[safe: $0] }) { return "\(r.text), \(PromptMarkup.upgradeNote(u, verb: verb))," }
            return r.term == nil ? r.text : "\(r.text), added term,"
        }.joined()
    }

    /// The prompt's runs as one `Text` (`PromptMarkup`): headings and bold in semibold, inline code and code
    /// blocks in the monospaced face, XML section tags and bullets quieter. Added terms and upgrades carry their mark.
    static func compose(_ runs: [PromptMarkup.Run], ink: Color) -> Text {
        let termCount = (runs.compactMap(\.term).max() ?? -1) + 1
        var quietOrder: [Int: Int] = [:]
        return runs.reduce(Text(verbatim: "")) { text, run in
            var piece = Text(verbatim: run.text).foregroundStyle(run.style.contains(.tag) || run.style.contains(.marker) ? Ink.tertiary : ink)
            if run.style.contains(.heading) || run.style.contains(.bold) { piece = piece.fontWeight(.semibold) }
            if run.style.contains(.code) || run.style.contains(.codeBlock) || run.style.contains(.tag) { piece = piece.monospaced() }
            if let i = run.term {
                piece = piece.customAttribute(TermMark(index: i, upgrade: run.upgrade))
            } else if let u = run.upgrade {
                let order = quietOrder[u] ?? quietOrder.count
                quietOrder[u] = order
                piece = piece.customAttribute(TermMark(index: termCount + order, upgrade: u, quiet: true))
            }
            return Text("\(text)\(piece)")
        }
    }
}

/// An upgrade's note: one small dark bubble, the overlay's raised fill.
struct UpgradeTip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(OverlayType.support)
            .foregroundStyle(Ink.text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: PromptText.tipWidth, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Ink.raisedHover, in: RoundedRectangle(cornerRadius: OverlayGeometry.keycap, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct PromptRenderer: TextRenderer {
    var elapsed: Double
    var accent: Color
    /// Where to record the upgrades' marks, when the prompt has any.
    var marks: UpgradeMarks? = nil

    var animatableData: Double {
        get { elapsed }
        set { elapsed = newValue }
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        var found: [Int: [CGRect]] = [:]
        for line in layout {
            ctx.draw(line)
            for run in line {
                guard let mark = run[TermMark.self] else { continue }
                let bounds = run.typographicBounds
                if let u = mark.upgrade { found[u, default: []].append(bounds.rect) }
                let p = PromptLanding.underline(mark.index, at: elapsed)
                guard p > 0 else { continue }
                // An upgrade Sotto didn't add as a term: thinner and softer, the word still reads as yours.
                let bar = CGRect(x: bounds.rect.minX, y: bounds.origin.y + 3, width: bounds.width * p, height: mark.quiet ? 1 : 1.5)
                ctx.fill(Capsule().path(in: bar), with: .color(mark.quiet ? accent.opacity(0.6) : accent))
            }
        }
        marks?.record(found)
    }
}

/// One ambiguity (SPEC §3.7): the question, why it matters, and numbered options. Speak or press 1–3;
/// the chosen row fills, holds, then the card folds back to the compiling pill.
struct QuestionCard: View {
    let model: OverlayModel
    let question: ClarifyingQuestion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let on = model.contentShown
            VStack(alignment: .leading, spacing: 4) {
                Text(question.question)
                    .font(OverlayType.heading)
                    .lineSpacing(OverlayType.headingLeading)
                    .foregroundStyle(Ink.text)
                    .frame(width: ReadyCard.width - 64, alignment: .leading) // clear of the close button
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if !question.why.isEmpty {
                    Text(question.why)
                        .font(OverlayType.support)
                        .lineSpacing(18 - 13 * 1.2)
                        .foregroundStyle(Ink.secondary)
                        .frame(width: ReadyCard.width - 40, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 2)
            .reveal(on, group: 0)
            VStack(spacing: 6) {
                ForEach(Array(question.options.enumerated()), id: \.offset) { i, option in
                    Button { model.choose(i) } label: {
                        HStack(spacing: 12) {
                            KeyChip(key: "\(i + 1)")
                            Text(option)
                                .font(OverlayType.body)
                                .lineSpacing(OverlayType.leading(compact: false))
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
                                    in: RoundedRectangle(cornerRadius: OverlayGeometry.row, style: .continuous))
                        .animation(Motion.select(reduceMotion), value: model.questionSelection)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Option \(i + 1), \(option)")
                    .reveal(on, group: 1 + i)
                }
            }
            .padding(.top, 14)
            Text(question.options.count > 1 ? "Say it or press 1–\(question.options.count)" : "Say it or press 1")
                .font(OverlayType.action)
                .foregroundStyle(Ink.text)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.top, 8)
                .reveal(on, group: 4)
        }
        .padding(20)
        .frame(width: ReadyCard.width, alignment: .leading)
        .overlay(alignment: .topTrailing) { CloseButton { model.send(.cancel) }.padding(20) }
    }
}

/// A failure (SPEC §3.8): the glyph in red beside what happened and what to do; for audio problems the
/// recording, playable from memory; and one full-width fix. Errors stay until a key, a click or 8 s.
struct ErrorCard: View {
    let model: OverlayModel
    let failure: DictationSession.Failure

    static let width = CGFloat(OverlayMotion.cardWidth)

    var body: some View {
        let error = failure.error
        VStack(alignment: .leading, spacing: 0) {
            let on = model.contentShown
            HStack(alignment: .top, spacing: 12) {
                SottoIconImage(icon: error.isAudio ? .microphone : .warning, size: 20)
                    .foregroundStyle(Ink.danger)
                    .frame(width: 20, height: 22)
                VStack(alignment: .leading, spacing: 0) {
                    Text(error.title)
                        .font(OverlayType.heading)
                        .lineSpacing(OverlayType.headingLeading)
                        .foregroundStyle(Ink.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(error.message)
                        .font(OverlayType.body)
                        .lineSpacing(PromptText.lineSpacing)
                        .foregroundStyle(Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.trailing, 64) // 40 pt clear of the close button
            .reveal(on, group: 0)
            let wave = model.recording.waveform(46)
            if error.isAudio, !wave.isEmpty {
                HStack(spacing: 12) {
                    if let play = model.play {
                        Button(action: play) {
                            SottoIconImage(icon: model.playing ? .stop : .play, size: 15)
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
                .reveal(on, group: 1)
            }
            if let fix = error.fix {
                PrimaryCapsule(title: fix.fixTitle, height: 44, fullWidth: true) { model.send(.recover(fix)) }
                    .padding(.top, 18)
                    .reveal(on, group: 2)
            }
            if failure.words != nil, error.fix != .insertAsSpoken {
                Button { model.send(.recover(.insertAsSpoken)) } label: {
                    HStack(spacing: 8) {
                        Text("Insert what I said").font(OverlayType.action).foregroundStyle(Ink.secondary)
                        KeyChip(key: "⌥↵")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .padding(.top, 12)
                .reveal(on, group: 3)
            }
        }
        .padding(20)
        .frame(width: Self.width, alignment: .leading)
        .overlay(alignment: .topTrailing) { CloseButton { model.send(.cancel) }.padding(16) }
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
                g.fill(Capsule().path(in: rect), with: .color(Ink.meterIdle))
            }
        }
        .accessibilityLabel("The recording")
    }
}
