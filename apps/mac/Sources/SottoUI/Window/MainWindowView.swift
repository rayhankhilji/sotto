import SottoKit
import SwiftUI

/// The main window (DIRECTION-v2): one column, the mark and a segmented History · Lexicon · Settings in the
/// toolbar. Paper in light mode, graphite in dark.
public struct MainWindowView: View {
    @Bindable var model: AppModel

    public init(model: AppModel) { self.model = model }

    public var body: some View {
        VStack(spacing: 0) {
            if let problem = model.engineProblem {
                EngineBanner(error: problem)
            }
            switch model.section {
            case .history: HistoryView(model: model)
            case .lexicon: LexiconView(model: model)
            case .settings: SettingsView(model: model)
            }
        }
        .frame(minWidth: 720, maxWidth: .infinity, minHeight: 560, maxHeight: .infinity)
        .background(Theme.color(Theme.C.bg))
        .navigationTitle("Sotto")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                SottoMark().frame(width: 16, height: 16)
            }
            ToolbarItem(placement: .principal) {
                Picker("Section", selection: $model.section) {
                    ForEach(AppModel.Section.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
            }
        }
    }
}

/// One column of content, 640 wide at most, centred.
struct Column<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(EdgeInsets(top: 20, leading: 32, bottom: 32, trailing: 32))
            .frame(maxWidth: 704, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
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
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Theme.color(Theme.C.dangerTint))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Grouped form

struct FormGroup<Content: View>: View {
    let title: String
    var trailing: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.color(Theme.C.textTertiary))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let trailing {
                    Text(trailing).font(.system(size: 11)).foregroundStyle(Theme.color(Theme.C.textTertiary))
                }
            }
            .padding(EdgeInsets(top: 16, leading: 4, bottom: 6, trailing: 4))
            VStack(spacing: 0) {
                content()
            }
            .background(Theme.color(Theme.C.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .hairline(12)
        }
    }
}

struct FormRow<Trailing: View>: View {
    let title: String
    var detail: String?
    var icon: String?
    var last = false
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.color(Theme.C.textSecondary))
                        .frame(width: 28, height: 28)
                        .background(Theme.color(Theme.C.surfaceSunken), in: RoundedRectangle(cornerRadius: Theme.R.sm, style: .continuous))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13)).foregroundStyle(Theme.color(Theme.C.text))
                    if let detail {
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.color(Theme.C.textSecondary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                trailing()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 48)
            if !last {
                Rectangle().fill(Theme.color(Theme.C.line)).frame(height: 0.5).padding(.leading, icon == nil ? 14 : 54)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Small buttons in cards: height 24, padding 0 10, 12 medium (SPEC §2.1).
struct SmallButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: 24)
            .foregroundStyle(Theme.color(Theme.C.text))
            .background(Theme.color(Theme.C.surface), in: RoundedRectangle(cornerRadius: Theme.R.sm, style: .continuous))
            .hairline(Theme.R.sm, color: Theme.C.lineStrong)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
