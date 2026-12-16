import SottoKit
import SwiftUI

/// The main window (DIRECTION-v3 §8): a 220 pt sidebar beside an inset content panel (radius 16, a 1 px
/// edge). Pages cross-fade; Settings opens as a sheet over both.
public struct MainWindowView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: AppModel) { self.model = model }

    public static let size = CGSize(width: 980, height: 700)
    private let panel = RoundedRectangle(cornerRadius: 16, style: .continuous)

    public var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model)
            VStack(spacing: 0) {
                if let problem = model.engineProblem { EngineBanner(error: problem) }
                ZStack {
                    switch model.section {
                    case .home: HomeView(model: model).transition(.opacity)
                    case .agents: AgentsView(model: model).transition(.opacity)
                    case .lexicon: LexiconView(model: model).transition(.opacity)
                    case .shortcuts: ShortcutsView(model: model).transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(Motion.settle(reduceMotion), value: model.section)
            }
            .background(Theme.color(Theme.C.content))
            .clipShape(panel)
            .overlay(panel.strokeBorder(Theme.color(Theme.C.contentEdge), lineWidth: 1))
            .padding(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 8))
        }
        .overlay { sheet }
        .frame(minWidth: 860, maxWidth: .infinity, minHeight: 580, maxHeight: .infinity)
        .background(Theme.color(Theme.C.sidebar))
        .ignoresSafeArea()
    }

    @ViewBuilder private var sheet: some View {
        ZStack {
            if model.settingsPane != nil {
                Theme.color(Theme.C.scrim)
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
                .padding(.leading, 10)
                .padding(.top, 50)
                .padding(.bottom, 22)
            VStack(spacing: 2) {
                ForEach(AppModel.Section.allCases) { section in
                    item(section)
                }
            }
            Spacer(minLength: 16)
            PlanCard(model: model)
            AccountRow(model: model).padding(.top, 12)
        }
        .padding(EdgeInsets(top: 0, leading: 12, bottom: 14, trailing: 12))
        .frame(width: 220)
    }

    private func item(_ section: AppModel.Section) -> some View {
        NavItem(title: section.title, symbol: section.symbol, on: model.section == section, namespace: selection) {
            withAnimation(Motion.morph(reduceMotion)) { model.section = section }
        }
    }
}

/// A sidebar row: symbol and title, the selection sliding between rows on the morph spring.
struct NavItem: View {
    let title: String
    let symbol: String
    let on: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 15)).frame(width: 20)
                Text(title).font(.system(size: 14, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.color(on ? Theme.C.text : Theme.C.textSecondary))
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.color(Theme.C.selection))
                        .matchedGeometryEffect(id: "selection", in: namespace)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The mark and the lowercase wordmark. Design's v3.1 logo replaces `SottoMark` here when it lands.
struct Lockup: View {
    var body: some View {
        HStack(spacing: 8) {
            SottoMark().frame(width: 22, height: 22)
            Text("sotto")
                .font(.system(size: 20, weight: .semibold))
                .tracking(-0.4)
                .foregroundStyle(Theme.color(Theme.C.text))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sotto")
    }
}

/// What compiles your prompts (`account.usage`): Sotto Cloud with this week's numbers and the reset day, or
/// your own key or a local model with the model Auto picks.
struct PlanCard: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let plan = PlanSummary(model.usage, model: model.autoResolution)
        Button { model.settingsPane = .models } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(plan.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.color(Theme.C.text))
                if let fraction = plan.fraction {
                    Capsule()
                        .fill(Theme.color(Theme.C.control))
                        .frame(height: 4)
                        .overlay(alignment: .leading) {
                            GeometryReader { g in
                                Capsule().fill(Theme.color(Theme.C.text)).frame(width: max(4, g.size.width * fraction))
                            }
                        }
                        .animation(Motion.settle(reduceMotion), value: fraction)
                        .padding(.vertical, 4)
                        .accessibilityHidden(true)
                }
                ForEach(plan.lines, id: \.self) { line in
                    Text(line)
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(Theme.color(Theme.C.textSecondary))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.color(Theme.C.card), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
        HStack(spacing: 10) {
            Text(initials)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.color(Theme.C.text))
                .frame(width: 32, height: 32)
                .background(Theme.color(Theme.C.control), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.userName.isEmpty ? "You" : model.userName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.color(Theme.C.text))
                    .lineLimit(1)
                Text(model.usage?.kind == .cloud ? "Sotto Cloud" : "On this Mac")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.color(Theme.C.textTertiary))
            }
            Spacer(minLength: 4)
            Button { model.settingsPane = .general } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.color(Theme.C.textSecondary))
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)
            .help("Settings")
            .accessibilityLabel("Settings")
        }
        .padding(.leading, 4)
    }

    private var initials: String {
        let letters = model.userName.split(separator: " ").prefix(2).compactMap(\.first)
        return letters.isEmpty ? "S" : String(letters).uppercased()
    }
}

// MARK: - Page parts

/// A scrolling page in the content panel: 40 pt margins, 820 pt at most.
struct Page<Content: View>: View {
    var title: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let title {
                    Text(title)
                        .font(.system(size: 26, weight: .semibold))
                        .tracking(-0.4)
                        .foregroundStyle(Theme.color(Theme.C.text))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 24)
                }
                content()
            }
            .padding(EdgeInsets(top: 40, leading: 40, bottom: 40, trailing: 40))
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

/// A group's heading: 17 semibold, with an optional trailing control.
struct GroupHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.color(Theme.C.text))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.bottom, 12)
    }
}

extension GroupHeader where Trailing == EmptyView {
    init(_ title: String) { self.init(title: title) { EmptyView() } }
}

/// Rows on a card fill, radius 16.
struct CardGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .background(Theme.color(Theme.C.card), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// A grouped row: title 15 and description 13 secondary, a control on the right, a hairline below unless last.
struct SettingRow<Trailing: View>: View {
    let title: String
    var detail: String?
    var last = false
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 15)).foregroundStyle(Theme.color(Theme.C.text))
                    if let detail {
                        Text(detail)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.color(Theme.C.textSecondary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                trailing()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(minHeight: 60)
            if !last { Hairline().padding(.horizontal, 18) }
        }
        .accessibilityElement(children: .contain)
    }
}

struct Hairline: View {
    var body: some View {
        Rectangle().fill(Theme.color(Theme.C.line)).frame(height: 1)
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

/// The window's search field: a 36 pt capsule on the card fill.
struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13))
                .foregroundStyle(Theme.color(Theme.C.textTertiary))
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(Theme.color(Theme.C.text))
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.color(Theme.C.textTertiary))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(Theme.color(Theme.C.card), in: Capsule())
    }
}

/// Small pill buttons inside cards (Copy, Insert again, Change).
struct PillButtonStyle: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14)
            .frame(height: 30)
            .foregroundStyle(Theme.color(primary ? Theme.C.onPrimary : Theme.C.text))
            .background(Theme.color(primary ? Theme.C.primary : Theme.C.control), in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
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
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Theme.color(Theme.C.danger))
            VStack(alignment: .leading, spacing: 2) {
                Text(error.title).font(.system(size: 13, weight: .semibold))
                Text(error.message).font(.system(size: 12)).foregroundStyle(Theme.color(Theme.C.textSecondary))
            }
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(Theme.color(Theme.C.dangerTint))
        .accessibilityElement(children: .combine)
    }
}

/// Microphone, speech recognition and Accessibility, each with its state or an Allow button.
struct PermissionRows: View {
    let model: AppModel

    var body: some View {
        CardGroup {
            SettingRow(title: "Microphone", detail: "To hear you while you hold the key.") {
                PermissionStatus(state: model.microphone, request: model.actions.requestMicrophone)
            }
            SettingRow(title: "Speech recognition", detail: "To turn what you say into words, on this Mac.") {
                PermissionStatus(state: model.speech, request: model.actions.requestSpeech)
            }
            SettingRow(title: "Accessibility", detail: "To type into your agent or the field you're in.", last: true) {
                PermissionStatus(state: model.accessibility, request: model.actions.requestAccessibility)
            }
        }
    }
}

struct StatusDot: View {
    let color: SottoTokens.ColorPair
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Theme.color(color)).frame(width: 7, height: 7)
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.color(Theme.C.textSecondary))
        }
        .accessibilityElement(children: .combine)
    }
}
