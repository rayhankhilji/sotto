import AppKit
import SottoKit
import SwiftUI

/// An app by bundle id, as Finder shows it: its display name and icon. Looked up once per bundle id.
@MainActor
struct InstalledApp {
    let bundleId: String
    let name: String
    let icon: NSImage?

    private static var cache: [String: InstalledApp] = [:]

    /// `knownName` is what history recorded, used when the app is no longer installed.
    static func lookup(_ bundleId: String, knownName: String? = nil) -> InstalledApp {
        if let hit = cache[bundleId] { return hit }
        var app = InstalledApp(bundleId: bundleId, name: knownName ?? bundleId, icon: nil)
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            var name = FileManager.default.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name.removeLast(4) }
            app = InstalledApp(bundleId: bundleId, name: name, icon: NSWorkspace.shared.icon(forFile: url.path))
        }
        cache[bundleId] = app
        return app
    }
}

/// How Sotto treats one app: compile a prompt, type plain dictation, or decide from what it detects.
enum RouteChoice: String, CaseIterable, Identifiable {
    case prompt, dictate, automatic

    var id: Self { self }
    var title: String {
        switch self {
        case .prompt: "Prompt"
        case .dictate: "Dictate"
        case .automatic: "Automatic"
        }
    }

    init(_ override: RouteOverride?) {
        switch override {
        case .alwaysPrompt: self = .prompt
        case .alwaysDictate: self = .dictate
        case nil: self = .automatic
        }
    }

    var override: RouteOverride? {
        switch self {
        case .prompt: .alwaysPrompt
        case .dictate: .alwaysDictate
        case .automatic: nil
        }
    }
}

/// Settings → General: the apps where you've told Sotto to always prompt or always dictate.
struct RouteOverridesGroup: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let apps = model.settings.routeOverrides.keys
            .map { InstalledApp.lookup($0, knownName: knownName($0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        CardGroup {
            ForEach(apps, id: \.bundleId) { app in
                AppRouteRow(app: app, choice: choice(app.bundleId))
            }
            SettingRow(title: apps.isEmpty ? "Every app is automatic" : "Add another app",
                       detail: apps.isEmpty ? "Sotto writes a prompt where it finds a coding agent and types what you said everywhere else." : nil,
                       last: true) {
                Button("Add app…") { model.actions.addRouteApp() }
                    .buttonStyle(PillButtonStyle())
            }
        }
    }

    private func choice(_ bundleId: String) -> Binding<RouteChoice> {
        Binding(get: { RouteChoice(model.settings.routeOverrides[bundleId]) }, set: { choice in
            withAnimation(Motion.morph(reduceMotion)) {
                model.update { $0.routeOverrides[bundleId] = choice.override }
            }
        })
    }

    /// The name history recorded for an app that may no longer be installed.
    private func knownName(_ bundleId: String) -> String? {
        model.history.lazy.compactMap { $0.app?.bundleId == bundleId ? $0.app?.name : nil }.first
    }
}

private struct AppRouteRow: View {
    let app: InstalledApp
    @Binding var choice: RouteChoice

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Group {
                    if let icon = app.icon {
                        Image(nsImage: icon).resizable()
                    } else {
                        SottoIconImage(icon: .app, size: 24)
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
                Text(app.name)
                    .font(Theme.font(.body))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 12)
                Picker("Route for \(app.name)", selection: $choice) {
                    ForEach(RouteChoice.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            .padding(.horizontal, Theme.Layout.cardPaddingList)
            .padding(.vertical, Theme.Space.pt12)
            .frame(minHeight: Theme.Layout.rowHeight)
            .divider(.bottom, leading: Theme.Layout.cardPaddingList)
        }
        .accessibilityElement(children: .contain)
    }
}

/// "Always prompt in Notes" and "Always dictate in Notes" for a history row's app. Each is a checkable item;
/// unchecking it returns the app to automatic.
struct RouteMenuItems: View {
    let model: AppModel
    let app: AppContext

    var body: some View {
        if let bundleId = app.bundleId {
            let name = InstalledApp.lookup(bundleId, knownName: app.name).name
            let current = model.settings.routeOverrides[bundleId]
            Toggle("Always prompt in \(name)", isOn: binding(bundleId, .alwaysPrompt, current))
            Toggle("Always dictate in \(name)", isOn: binding(bundleId, .alwaysDictate, current))
        }
    }

    private func binding(_ bundleId: String, _ route: RouteOverride, _ current: RouteOverride?) -> Binding<Bool> {
        Binding(get: { current == route }, set: { on in
            model.update { $0.routeOverrides[bundleId] = on ? route : nil }
        })
    }
}
