import SottoKit
import SwiftUI

/// The main window (DIRECTION-v4 §4): a 208 pt sidebar on `base` beside the content panel, inset 8 from the
/// window's top, right and bottom, radius `lg` with one hairline. Pages cross-fade; Settings opens as a sheet.
public struct MainWindowView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: AppModel) { self.model = model }

    public static let size = CGSize(width: 980, height: 700)

    public var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model)
            VStack(spacing: 0) {
                if let problem = model.engineProblem { EngineBanner(error: problem) }
                ZStack {
                    switch model.section {
                    case .home: HomeView(model: model).transition(.opacity)
                    case .agents: AgentsView(model: model).transition(.opacity)
                    case .usage: UsageView(model: model).transition(.opacity)
                    case .lexicon: LexiconView(model: model).transition(.opacity)
                    case .shortcuts: ShortcutsView(model: model).transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(Motion.settle(reduceMotion), value: model.section)
            }
            .background(Theme.panel)
            .clipShape(Theme.shape(Theme.Radius.lg))
            .hairline(Theme.Radius.lg)
            .padding(EdgeInsets(top: Theme.Layout.panelInset, leading: 0, bottom: Theme.Layout.panelInset, trailing: Theme.Layout.panelInset))
        }
        .overlay { sheet }
        .frame(minWidth: 860, maxWidth: .infinity, minHeight: 580, maxHeight: .infinity)
        .background(Theme.base)
        .ignoresSafeArea()
        // Usage is read while the window is open, and again every minute (SPEC §4.8).
        .task(id: model.usagePeriod) {
            while !Task.isCancelled {
                model.actions.refreshUsage()
                try? await Task.sleep(for: TokenUsage.refreshInterval)
            }
        }
    }

    @ViewBuilder private var sheet: some View {
        ZStack {
            if model.settingsPane != nil {
                Theme.scrim
                    .contentShape(Rectangle())
                    .onTapGesture { model.settingsPane = nil }
                    .transition(.opacity)
                SettingsSheet(model: model)
                    .padding(EdgeInsets(top: 48, leading: 56, bottom: 40, trailing: 56))
                    .transition(.blurIn(reduceMotion, blur: 0, scale: 0.97))
            }
        }
        .animation(Motion.morph(reduceMotion), value: model.settingsPane == nil)
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @Bindable var model: AppModel
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Lockup()
                .padding(.leading, Theme.Space.pt8)
                .frame(height: Theme.Layout.sidebarRow)
                .padding(.top, Theme.Layout.sidebarTop)
                .padding(.bottom, Theme.Space.pt16)
            VStack(spacing: Theme.Layout.sidebarRowGap) {
                ForEach(AppModel.Section.allCases) { section in
                    item(section)
                }
            }
            Spacer(minLength: Theme.Space.pt16)
            PlanCard(model: model)
            AccountRow(model: model).padding(.top, Theme.Space.pt12)
        }
        .padding(EdgeInsets(top: 0, leading: Theme.Layout.sidebarPadding, bottom: Theme.Layout.sidebarPadding,
                            trailing: Theme.Layout.sidebarPadding))
        .frame(width: Theme.Layout.sidebarWidth)
    }

    private func item(_ section: AppModel.Section) -> some View {
        let number = (AppModel.Section.allCases.firstIndex(of: section) ?? 0) + 1
        return NavItem(title: section.title, icon: section.icon, on: model.section == section, namespace: selection) {
            withAnimation(Motion.morph(reduceMotion)) { model.section = section }
        }
        // ⌘1–⌘5 in sidebar order (SPEC §4.2).
        .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command)
    }
}

/// A sidebar row (32 tall, radius `sm`): the icon and the title in body, the `selected` fill sliding between
/// rows like liquid.
struct NavItem: View {
    let title: String
    let icon: SottoIcon
    let on: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Layout.sidebarIconGap) {
                SottoIconImage(icon: icon, size: Theme.Layout.iconSmall).frame(width: Theme.Layout.icon)
                Text(title).font(Theme.font(.body, weight: on ? .medium : .regular))
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? Theme.text : Theme.textSecondary)
            .padding(.horizontal, Theme.Space.pt8)
            .frame(height: Theme.Layout.sidebarRow)
            .background {
                if on {
                    Theme.shape(Theme.Radius.sm)
                        .fill(Theme.selected)
                        .matchedGeometryEffect(id: "selection", in: namespace)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// What compiles your prompts (`account.usage`): Sotto Cloud with this week's numbers and the reset day, or
/// your own key or a local model with the model Auto picks. A raised card with the plan photograph as a 56 pt
/// strip at its top (§6).
struct PlanCard: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let plan = PlanSummary(model.usage, model: model.autoResolution)
        Button { model.settingsPane = .models } label: {
            VStack(alignment: .leading, spacing: 0) {
                ImageSlot(cover: .plan, radius: Theme.Radius.md).frame(height: Theme.Layout.planStrip)
                VStack(alignment: .leading, spacing: Theme.Space.pt4) {
                    Text(plan.title).font(Theme.font(.label, weight: .medium)).foregroundStyle(Theme.text)
                    if let fraction = plan.fraction {
                        Capsule()
                            .fill(Theme.control)
                            .frame(height: 4)
                            .overlay(alignment: .leading) {
                                GeometryReader { g in
                                    Capsule().fill(Theme.accent).frame(width: max(4, g.size.width * fraction))
                                }
                            }
                            .animation(Motion.settle(reduceMotion), value: fraction)
                            .padding(.vertical, Theme.Space.pt4)
                            .accessibilityHidden(true)
                    }
                    ForEach(plan.lines, id: \.self) { line in
                        Text(line)
                            .font(Theme.font(.meta))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(Theme.Space.pt12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens model settings")
    }
}

struct AccountRow: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: Theme.Space.pt8) {
            Text(initials)
                .font(Theme.font(.label, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 28, height: 28)
                .background(Theme.control, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(model.userName.isEmpty ? "You" : model.userName)
                    .font(Theme.font(.label, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(model.usage?.kind == .cloud ? "Sotto Cloud" : "On this Mac")
                    .font(Theme.font(.meta))
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: Theme.Space.pt4)
            Button { model.settingsPane = .general } label: {
                SottoIconImage(icon: .general, size: 16)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Theme.shape(Theme.Radius.sm))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)
            .help("Settings")
            .accessibilityLabel("Settings")
        }
        .padding(.leading, Theme.Space.pt4)
    }

    private var initials: String {
        let letters = model.userName.split(separator: " ").prefix(2).compactMap(\.first)
        return letters.isEmpty ? "S" : String(letters).uppercased()
    }
}

// MARK: - Page parts

/// A scrolling page in the content panel (§4): 32 top and 36 side padding, the title in the headline style,
/// sections 40 apart (the page's content sets its own gaps from `Theme.Layout.sectionGap`).
struct Page<Content: View>: View {
    var title: String?
    var subtitle: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let title {
                    Text(title)
                        .textStyle(.headline)
                        .foregroundStyle(Theme.text)
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle {
                        Text(subtitle)
                            .textStyle(.label)
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, Theme.Space.pt4)
                    }
                    Spacer().frame(height: Theme.Layout.sectionGap)
                }
                content()
            }
            .padding(EdgeInsets(top: Theme.Layout.panelPaddingTop, leading: Theme.Layout.panelPaddingX, bottom: Theme.Layout.sectionGap,
                                trailing: Theme.Layout.panelPaddingX))
            .frame(maxWidth: Theme.Layout.windowMinWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        // Content fades into the panel over its last 48 pt instead of being cut at the edge (SPEC §4.3).
        .scrollEdgeEffectStyle(.soft, for: .bottom)
    }
}

/// A section header row (§4): 32 tall, the title in the title style, an optional trailing control, then 16
/// to the section's content.
struct GroupHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: Theme.Space.pt12) {
            Text(title)
                .textStyle(.title)
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Theme.Space.pt12)
            trailing()
        }
        .frame(height: Theme.Layout.sectionHeader)
        .padding(.bottom, Theme.Space.pt16)
    }
}

extension GroupHeader where Trailing == EmptyView {
    init(_ title: String) { self.init(title: title) { EmptyView() } }
}

/// Rows on a flat card: `panel` with one hairline, radius `md`.
struct CardGroup<Content: View>: View {
    /// A photograph across the top (§6): the agent cards' 72 pt header.
    var cover: ImageCatalog.Slot?
    @ViewBuilder let content: () -> Content
    /// The pointer is inside the card: the header's dither turns to glyphs (TEXTURES.md §3).
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let cover {
                ImageSlot(cover: cover, radius: Theme.Radius.md, inputs: .init(hovered: hovered))
                    .frame(height: Theme.Layout.agentHeader)
            }
            content()
        }
        .surface(Theme.panel, edge: Theme.line)
        .onHover { inside in if cover != nil { hovered = inside } }
    }
}

/// A grouped row, 56 tall at least (SPEC §4.8): a title, a description in label secondary, a control on the right,
/// a hairline below unless last. Text that doesn't fit on one line wraps and the row grows: nothing truncates.
struct SettingRow<Trailing: View>: View {
    let title: String
    var detail: String?
    var last = false
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.pt16) {
                VStack(alignment: .leading, spacing: Theme.Space.pt2) {
                    Text(title).textStyle(.body).foregroundStyle(Theme.text)
                    if let detail {
                        Text(detail)
                            .textStyle(.label)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Theme.Space.pt12)
                trailing().fixedSize()
            }
            .padding(.horizontal, Theme.Layout.cardPaddingList)
            .padding(.vertical, Theme.Space.pt8)
            .frame(minHeight: Theme.Layout.rowHeight)
            .divider(.bottom, leading: Theme.Layout.cardPaddingList, shown: !last)
        }
        .accessibilityElement(children: .contain)
    }
}

/// A native switch with its label hidden (the row carries it).
struct RowSwitch: View {
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(label, isOn: $isOn)
            .toggleStyle(.switch)
            .labelsHidden()
    }
}

/// The window's search field: a 32 pt `control` capsule.
struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: Theme.Space.pt8) {
            SottoIconImage(icon: .search, size: 16)
                .foregroundStyle(Theme.textTertiary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(Theme.font(.body))
                .foregroundStyle(Theme.text)
            if !text.isEmpty {
                Button { text = "" } label: {
                    SottoIconImage(icon: .close, size: 13).foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Theme.Space.pt12)
        .frame(height: Theme.Layout.control)
        .background(Theme.control, in: Capsule())
    }
}

/// Buttons inside cards (Copy, Insert again, Change): v4's primary (the accent capsule, one per screen) or
/// secondary (`control`).
struct PillButtonStyle: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        SottoButtonStyle(primary ? .primary : .secondary).makeBody(configuration: configuration)
    }
}

/// Shows its content at its natural height through a frame that follows on the morph spring, so a height
/// change reveals or hides it in place instead of jumping (DIRECTION-v3 §6).
struct SpringHeight<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content()
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .frame(height: height, alignment: .top)
            .clipped()
            .animation(Motion.morph(reduceMotion), value: height)
    }
}

/// The engine (daemon) is down: say so plainly, with the way out.
struct EngineBanner: View {
    let error: SottoError

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            SottoIconImage(icon: .warning, size: 16)
                .foregroundStyle(Theme.danger)
            VStack(alignment: .leading, spacing: 2) {
                Text(error.title).font(Theme.font(.label, weight: .semibold))
                Text(error.message).font(Theme.font(.meta)).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
        }
        .padding(.horizontal, Theme.Space.pt24)
        .padding(.vertical, Theme.Space.pt12)
        .background(Theme.dangerTint)
        .accessibilityElement(children: .combine)
    }
}

/// Microphone, speech recognition and Accessibility, each with its state or an Allow button.
/// The three permissions, each with its status in a fixed one-line column and its own action: "Allow" asks,
/// "Open Settings" goes to its pane in System Settings once asking is no longer possible. A status that turns to
/// allowed pops in on its own (`Motion.pop`).
struct PermissionRows: View {
    let model: AppModel

    var body: some View {
        CardGroup {
            PermissionRow(title: "Microphone", detail: "Hears you only while you hold the key.", state: model.microphone,
                          allow: model.actions.requestMicrophone) { model.actions.openPermissionSettings(.microphone) }
            PermissionRow(title: "Speech recognition", detail: "Turns what you say into words, on this Mac.", state: model.speech,
                          allow: model.actions.requestSpeech) { model.actions.openPermissionSettings(.speech) }
            PermissionRow(title: "Accessibility", detail: "Types the prompt where your cursor is.", state: model.accessibility,
                          allow: model.actions.requestAccessibility, last: true) { model.actions.openPermissionSettings(.accessibility) }
        }
    }
}

struct PermissionRow: View {
    let title: String
    let detail: String
    let state: AppModel.Permission
    let allow: () -> Void
    var last = false
    let openSettings: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.pt12) {
            VStack(alignment: .leading, spacing: Theme.Space.pt2) {
                Text(title).textStyle(.body).foregroundStyle(Theme.text)
                Text(detail).textStyle(.label).foregroundStyle(Theme.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: Theme.Space.pt6) {
                PermissionBadge(state: state)
                switch state {
                case .allowed: EmptyView()
                case .notRequested: Button("Allow", action: allow).buttonStyle(SottoButtonStyle(.primary)).fixedSize()
                case .waiting: Button("Open Settings", action: openSettings).buttonStyle(SottoButtonStyle(.secondary)).fixedSize()
                }
            }
        }
        .padding(.horizontal, Theme.Layout.cardPaddingList)
        .padding(.vertical, Theme.Space.pt12)
        .frame(minHeight: Theme.Layout.rowHeight)
        .divider(.bottom, leading: Theme.Layout.cardPaddingList, shown: !last)
        .accessibilityElement(children: .contain)
    }
}

/// A permission's status: one line in a column of fixed width, so the three rows line up. Turning to allowed, the
/// check pops in.
struct PermissionBadge: View {
    let state: AppModel.Permission
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 96

    var body: some View {
        HStack(spacing: Theme.Space.pt6) {
            Spacer(minLength: 0)
            Group {
                switch state {
                case .allowed:
                    ZStack {
                        Circle().fill(Theme.success)
                        CheckMark(color: Theme.onAccent, lineWidth: Tokens.Stroke.focus)
                            .frame(width: Theme.Space.pt8, height: Theme.Space.pt6)
                    }
                    .frame(width: Theme.Space.pt12, height: Theme.Space.pt12)
                    .transition(Motion.popIn(reduceMotion))
                default:
                    Circle().strokeBorder(Theme.textTertiary, lineWidth: 1).frame(width: Theme.Space.pt8, height: Theme.Space.pt8)
                }
            }
            Text(Self.text(state)).textStyle(.label).foregroundStyle(state == .allowed ? Theme.text : Theme.textSecondary)
                .fixedSize()
                .contentTransition(.opacity)
        }
        .frame(width: Self.width, alignment: .trailing)
        .animation(Motion.pop(reduceMotion), value: state)
        .accessibilityElement(children: .combine)
    }

    static func text(_ state: AppModel.Permission) -> String {
        switch state {
        case .allowed: "Allowed"
        case .waiting: "Not on yet"
        case .notRequested: "Not asked"
        }
    }
}

/// A permission's status where a row has room for one control: the badge once asked, else "Allow".
struct PermissionStatus: View {
    let state: AppModel.Permission
    let request: () -> Void

    var body: some View {
        if state == .notRequested {
            Button("Allow", action: request).buttonStyle(PillButtonStyle())
        } else {
            PermissionBadge(state: state)
        }
    }
}

struct StatusDot: View {
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: Theme.Space.pt6) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(Theme.font(.label)).foregroundStyle(Theme.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}
