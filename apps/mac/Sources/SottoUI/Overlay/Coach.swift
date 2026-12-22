import Observation
import SottoKit
import SwiftUI

/// What the prompt coach shows in its corner. The app owns one, mirrors `PromptCoach`'s phase into it (`show`), and
/// handles `swap` and `dismiss`. Timed shape state lives here, moved on `CoachMotion`'s curves, so the views stay
/// plain functions of it, like `OverlayModel` for the voice pill.
@MainActor @Observable
public final class CoachModel {
    /// The corner the shape is pinned in; it grows toward the middle of the screen from there.
    public var corner: ScreenCorner = .bottomLeft
    /// The largest the panel may be on this screen (`CoachPlacement.Layout.maxSize`); the window is this size.
    public var maxSize = CGSize(width: CoachMotion.panelWidth, height: CoachMotion.panelMaxHeight)
    /// Reduce Motion, from the view's environment: every curve becomes a short crossfade.
    public var reduceMotion = false
    /// Shows every state at rest, with no entrance (snapshots).
    public var instant = false
    /// Tab or the Swap button.
    public var swap: () -> Void = {}
    /// Esc or the Dismiss button.
    public var dismiss: () -> Void = {}
    /// The original text instead of the suggestion, while Compare is on.
    public var comparing = false

    public struct Content: Equatable, Sendable {
        public enum State: Equatable, Sendable {
            /// The prompt so far (`compile.partial`): Swap waits.
            case writing
            case offer
            case swapping
            case swapped
            /// The swap couldn't be confirmed; the prompt is on the clipboard.
            case copied
        }

        public var original: String
        public var prompt: String
        public var upgrades: [VocabularyUpgrade]
        public var gist: String
        public var state: State
        public var requestId: String

        init?(_ phase: PromptCoach.Phase) {
            switch phase {
            case .streaming(let r, let preview):
                self.init(r, prompt: preview, upgrades: [], gist: "", state: .writing)
            case .ready(let r, let s): self.init(r, s, .offer)
            case .swapping(let r, let s): self.init(r, s, .swapping)
            case .swapped(let r, let s): self.init(r, s, .swapped)
            case .copied(let r, let s): self.init(r, s, .copied)
            case .idle, .waiting, .thinking: return nil
            }
        }

        private init(_ r: PromptCoach.Request, _ s: PromptSuggestion, _ state: State) {
            self.init(r, prompt: s.prompt, upgrades: s.upgrades, gist: s.gist, state: state)
        }

        private init(_ r: PromptCoach.Request, prompt: String, upgrades: [VocabularyUpgrade], gist: String, state: State) {
            original = r.text
            self.prompt = prompt
            self.upgrades = upgrades
            self.gist = gist
            self.state = state
            requestId = r.id
        }
    }

    public enum Stage: Sendable, Equatable { case hidden, pill, panel }

    public private(set) var phase: PromptCoach.Phase = .idle
    /// What the panel shows; kept while it folds away.
    public private(set) var content: Content?
    public private(set) var stage: Stage = .hidden
    /// Bumps for every fresh pill, so each appears from its start.
    public private(set) var generation = 0
    /// The 34.5 square has stretched to the pill.
    public private(set) var pillWide = false
    /// The pill has liquified into the panel.
    public private(set) var expanded = false
    /// Going away after Esc or a swap: toward a 34.5 square in the corner.
    public private(set) var squared = false
    public private(set) var visible = false
    /// Shrunk to a point at the pinned corner (the pill leaving).
    public private(set) var collapsed = false
    /// The activity cue in the pill.
    public private(set) var cueIn = false
    public private(set) var contentIn = false
    /// The content's height at the panel's width, measured by the view.
    public var contentHeight = 0.0
    @ObservationIgnored private var pendingExpand = false
    @ObservationIgnored private var motion: Task<Void, Never>?

    public init() {}

    /// The panel's size for its content.
    public var panelSize: CGSize {
        CGSize(width: maxSize.width, height: CoachMotion.panelHeight(content: contentHeight, limit: maxSize.height))
    }

    /// The shape's size now.
    public var shapeSize: CGSize {
        if let frozen { return frozen.size }
        if expanded { return panelSize }
        if squared || !pillWide { return CoachMotion.square }
        return CoachMotion.pill
    }

    // MARK: Phase

    enum Kind { case hidden, pill, panel }

    static func kind(_ phase: PromptCoach.Phase) -> Kind {
        switch phase {
        case .idle, .waiting: .hidden
        case .thinking: .pill
        case .streaming, .ready, .swapping, .swapped, .copied: .panel
        }
    }

    /// Mirrors the coach. `exit` says how a panel or pill that's going should go.
    public func show(_ next: PromptCoach.Phase, exit: PromptCoach.Exit) {
        let was = Self.kind(phase), now = Self.kind(next)
        if let c = Content(next) {
            if c.requestId != content?.requestId { comparing = false }
            content = c
        }
        phase = next
        switch (was, now) {
        case (.hidden, .pill): appear(expand: false)
        case (.hidden, .panel): appear(expand: true)
        case (.pill, .panel): liquify()
        case (.pill, .hidden): collapsePill()
        case (.panel, .hidden): exit == .typing ? foldIntoPill() : shrinkAway()
        case (.panel, .pill): foldIntoPill()
        default: break
        }
    }

    // MARK: Motion

    /// A fresh 34.5 square, invisible, until its view appears and calls `appeared`.
    private func appear(expand: Bool) {
        motion?.cancel()
        frozen = nil
        generation += 1
        stage = expand ? .panel : .pill
        squared = false
        collapsed = false
        pendingExpand = expand
        let rest = instant
        pillWide = rest
        visible = rest
        cueIn = rest && !expand
        expanded = rest && expand
        contentIn = rest && expand
    }

    /// The shape is on screen at its start: it stretches to the pill and fades in; with a suggestion already here (a
    /// cached one), it liquifies straight on into the panel.
    public func appeared() {
        guard stage != .hidden, !instant, !visible else { return }
        animate(CoachMotion.pillGrow) { $0.pillWide = true }
        animate(CoachMotion.pillAppear) { $0.visible = true }
        if pendingExpand {
            liquify()
        } else {
            run([Step(CoachMotion.cueDelay) { $0.animate(CoachMotion.cueIn) { $0.cueIn = true } }])
        }
    }

    /// Width and height grow from the pinned corner on (0, 0, 0.3, 1) for 800 ms, the radius held; the content
    /// arrives 300 ms in, fading and scaling from 0.98.
    private func liquify() {
        stage = .panel
        pendingExpand = false
        animate(CoachMotion.liquify) { $0.expanded = true }
        animate(CoachMotion.cueIn) { $0.cueIn = false }
        run([Step(CoachMotion.contentDelay) { $0.animate(CoachMotion.contentIn) { $0.contentIn = true } }])
    }

    /// Typing again: the content goes, the panel narrows back into the pill, and the pill collapses to a point.
    private func foldIntoPill() {
        guard !instant else { return hide() }
        animate(CoachMotion.contentOut) { $0.contentIn = false }
        run([
            Step(CoachMotion.solidifyDelay) { $0.animate(CoachMotion.solidify) { $0.expanded = false } },
            Step(CoachMotion.pillOutDelay) { m in
                m.animate(CoachMotion.pillCollapse) { $0.collapsed = true }
                m.animate(CoachMotion.pillFade) { $0.visible = false }
            },
            Step(CoachMotion.foldGone) { $0.hide() },
        ])
    }

    /// Esc, a swap done, focus elsewhere: the voice card's dismiss, toward a 34.5 square in the corner.
    private func shrinkAway() {
        guard !instant else { return hide() }
        animate(CoachMotion.contentOut) { $0.contentIn = false }
        run([
            Step(CoachMotion.shrinkDelay) { $0.animate(CoachMotion.shrink) { m in m.expanded = false; m.squared = true } },
            Step(CoachMotion.shrinkDelay + CoachMotion.shrinkFadeDelay) { $0.animate(CoachMotion.shrinkFade) { $0.visible = false } },
            Step(CoachMotion.dismissGone) { $0.hide() },
        ])
    }

    /// Nothing to show after all: the pill collapses to a point and fades.
    private func collapsePill() {
        guard !instant else { return hide() }
        animate(CoachMotion.pillCollapse) { $0.collapsed = true }
        animate(CoachMotion.pillFade) { $0.visible = false }
        run([Step(OverlayMotion.pillGone) { $0.hide() }])
    }

    private func hide() {
        motion?.cancel()
        stage = .hidden
        visible = false
        content = nil
        comparing = false
    }

    // MARK: Snapshot poses

    /// A still frame for snapshots (with `instant`): `t` seconds into the liquify.
    public enum Pose: Sendable { case liquifying(at: Double) }
    /// Set by `pose`: the shape's size and the content's opacity at that moment.
    public private(set) var frozen: (size: CGSize, content: Double)?

    public func pose(_ pose: Pose) {
        switch pose {
        case .liquifying(let t):
            frozen = (CoachMotion.liquifying(from: CoachMotion.pill, to: panelSize, at: t), CoachMotion.contentOpacity(at: t))
        }
    }

    // MARK: Timing

    private func animate(_ curve: TimingCurve, _ change: @escaping (CoachModel) -> Void) {
        if instant {
            change(self)
            return
        }
        withAnimation(Motion.overlay(curve, reduceMotion)) { change(self) }
    }

    private struct Step: Sendable {
        let at: Double
        let body: @MainActor @Sendable (CoachModel) -> Void

        init(_ at: Double, _ body: @escaping @MainActor @Sendable (CoachModel) -> Void) {
            self.at = at
            self.body = body
        }
    }

    /// Runs each step at its time (seconds from now), replacing whatever sequence was running.
    private func run(_ steps: [Step]) {
        motion?.cancel()
        motion = Task { [weak self] in
            var elapsed = 0.0
            for step in steps {
                if step.at > elapsed { try? await Task.sleep(for: .seconds(step.at - elapsed)) }
                elapsed = max(elapsed, step.at)
                guard !Task.isCancelled, let self else { return }
                step.body(self)
            }
        }
    }
}

extension ScreenCorner {
    /// The corner as a SwiftUI alignment (top-left space).
    var alignment: Alignment {
        switch self {
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        }
    }

    var unitPoint: UnitPoint {
        switch self {
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        }
    }
}

/// The coach's window content: a fixed transparent canvas the size of the largest panel, with the shape pinned in its
/// corner. The window never moves or resizes while shown; every change of shape happens in here.
public struct CoachRoot: View {
    let model: CoachModel
    let onShape: (CGRect) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    nonisolated static let space = "coach"

    /// `onShape` reports the shape's bounds (top-left origin), so the window hit-tests only it.
    public init(model: CoachModel, onShape: @escaping (CGRect) -> Void = { _ in }) {
        self.model = model
        self.onShape = onShape
    }

    public var body: some View {
        ZStack(alignment: model.corner.alignment) {
            if model.stage != .hidden {
                CoachShape(model: model, onShape: onShape).id(model.generation)
            }
        }
        .frame(width: model.maxSize.width, height: model.maxSize.height, alignment: model.corner.alignment)
        .coordinateSpace(.named(Self.space))
        .onChange(of: reduceMotion, initial: true) { _, reduce in model.reduceMotion = reduce }
        .environment(\.colorScheme, .dark)
    }
}

/// The pill or the panel: one rounded rectangle of the overlay's glass, radius 12 throughout, pinned at its corner.
/// The panel's content is laid out at the panel's final size and place from the start, and the glass reveals it as
/// it grows, so nothing inside moves or re-wraps.
struct CoachShape: View {
    let model: CoachModel
    let onShape: (CGRect) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let size = model.shapeSize
        let panel = model.panelSize
        let corner = model.corner
        let shape = RoundedRectangle(cornerRadius: CoachMotion.radius, style: .continuous)
        let contentOpacity = model.frozen?.content ?? (model.contentIn ? 1 : 0)
        ZStack(alignment: corner.alignment) {
            shape.fill(Ink.glass)
                .frame(width: size.width, height: size.height)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CoachRoot.space)) } action: { onShape($0) }
            Spinner(color: Ink.white(0.75))
                .frame(width: 12, height: 12)
                .frame(width: CoachMotion.pillWidth, height: CoachMotion.pillHeight)
                .opacity(model.cueIn && !model.expanded ? 1 : 0)
                .accessibilityHidden(true)
            if let content = model.content {
                CoachPanelContent(model: model, content: content)
                    .frame(width: panel.width, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.contentHeight = $0 }
                    .frame(width: panel.width, height: panel.height, alignment: .top)
                    .opacity(contentOpacity)
                    .scaleEffect(CoachMotion.contentScale + (1 - CoachMotion.contentScale) * contentOpacity, anchor: corner.unitPoint)
                    .mask(alignment: corner.alignment) { shape.frame(width: size.width, height: size.height) }
                    .allowsHitTesting(model.expanded && model.contentIn)
            }
        }
        .scaleEffect(model.collapsed ? 0.01 : 1, anchor: corner.unitPoint)
        .opacity(model.frozen != nil || model.visible ? 1 : 0)
        .animation(Motion.overlay(CoachMotion.liquify, reduceMotion), value: panel.height)
        .onAppear { model.appeared() }
        .accessibilityElement(children: model.expanded ? .contain : .ignore)
        .accessibilityLabel(model.expanded ? "Change your prompt?" : "Sotto is writing a better prompt")
    }
}

/// "Change your prompt?", what changes, the suggestion with its upgraded words marked (or what you wrote, under
/// Compare), and the footer: Compare, Dismiss (esc), Swap in (⇥).
struct CoachPanelContent: View {
    @Bindable var model: CoachModel
    let content: CoachModel.Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let padding: CGFloat = 18
    /// Everything but the prompt: padding, title, two lines of gist, gaps, footer.
    static let chrome: CGFloat = 18 + 20 + 2 + 34 + 12 + 14 + 36 + 18

    private var settledState: Bool { content.state == .swapped || content.state == .copied }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Change your prompt?")
                .font(OverlayType.name)
                .foregroundStyle(Ink.text)
                .accessibilityAddTraits(.isHeader)
            Text(gist)
                .font(OverlayType.support)
                .foregroundStyle(Ink.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
                .id(gist)
                .transition(.swap(reduceMotion, blur: 0))
            FadingScroll(maxHeight: max(84, model.maxSize.height - Self.chrome)) {
                ZStack(alignment: .topLeading) {
                    if model.comparing {
                        Text(content.original)
                            .font(OverlayType.body)
                            .lineSpacing(PromptText.lineSpacing)
                            .foregroundStyle(Ink.transcript)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("What you wrote: \(content.original)")
                            .transition(.swap(reduceMotion, blur: 0))
                    } else {
                        PromptText(text: content.prompt, terms: [], upgrades: content.upgrades, verb: "wrote", animate: false)
                            .transition(.swap(reduceMotion, blur: 0))
                    }
                }
            }
            .padding(.top, 12)
            .animation(Motion.overlay(CoachMotion.liquify, reduceMotion), value: content.prompt)
            footer.padding(.top, 14)
        }
        .padding(Self.padding)
    }

    private var gist: String {
        switch content.state {
        case .writing: "Sotto is writing a sharper version."
        case .copied: "Couldn't confirm the swap, so it's on your clipboard. Paste with \u{2318}V."
        case .offer, .swapping, .swapped:
            content.gist.isEmpty ? "A sharper version of what you wrote." : content.gist
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if !settledState {
                CompareToggle(on: $model.comparing)
                    .disabled(content.state == .writing)
                    .opacity(content.state == .writing ? 0.4 : 1)
                    .transition(.leave(reduceMotion))
            }
            Spacer(minLength: 8)
            if !settledState {
                Button { model.dismiss() } label: {
                    HStack(spacing: 8) {
                        Text("Dismiss").font(OverlayType.action).foregroundStyle(Ink.secondary)
                        KeyChip(key: "esc")
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss. Escape.")
                .transition(.leave(reduceMotion))
            }
            SwapButton(state: content.state) { model.swap() }
        }
        .frame(height: 36)
        .animation(Motion.overlay(CoachMotion.contentIn, reduceMotion), value: content.state)
    }
}

/// Compare: shows what you wrote in place of the suggestion while it's on.
struct CompareToggle: View {
    @Binding var on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { withAnimation(Motion.select(reduceMotion)) { on.toggle() } } label: {
            Text("Compare")
                .font(OverlayType.action)
                .foregroundStyle(on ? Ink.text : Ink.secondary)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(on ? Ink.raisedHover : Ink.raised, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Show what you wrote")
        .accessibilityLabel(on ? "Compare, showing what you wrote" : "Compare with what you wrote")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The one white primary: "Swap in" and its ⇥ chip; while the prompt is still writing, dimmed with the spinner in the
/// chip's place; once swapped, a check.
struct SwapButton: View {
    let state: CoachModel.Content.State
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var waiting: Bool { state == .writing || state == .swapping }
    private var done: Bool { state == .swapped || state == .copied }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                SwapLabel(text: state == .swapped ? "Swapped in" : state == .copied ? "Copied" : "Swap in", font: OverlayType.name,
                          color: Ink.onPrimary)
                ZStack {
                    if done {
                        SottoIconImage(icon: .check, size: 15)
                            .foregroundStyle(Ink.onPrimary)
                            .frame(width: 26, height: 22)
                            .transition(.blurIn(reduceMotion, scale: 0.5))
                    } else if waiting {
                        Spinner(color: Ink.onPrimary).frame(width: 12, height: 12).frame(width: 26, height: 22)
                    } else {
                        KeyChip(key: "\u{21E5}", light: true)
                    }
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 7)
            .frame(height: 36)
            .background(Ink.primary, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(state != .offer)
        .opacity(state == .writing ? 0.5 : 1)
        .accessibilityLabel(state == .writing ? "Swap in, still writing" : done ? "Swapped in" : "Swap in. Tab.")
    }
}
