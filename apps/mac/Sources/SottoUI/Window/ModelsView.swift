import SottoKit
import SwiftUI
import UniformTypeIdentifiers

/// Models (SPEC §2.2): which model compiles, the providers in preference order, and speech to text.
struct ModelsView: View {
    @Bindable var model: AppModel
    @State private var sheet: ProviderInfo?

    var body: some View {
        FormPage {
            FormGroup(title: "Compile with") {
                FormRow(title: "Model", detail: "Auto uses the first available model in the order below.", last: true) {
                    Picker("Model", selection: compileModel) {
                        Text(model.autoResolution.map { "Auto · \($0)" } ?? "Auto").tag("auto")
                        ForEach(model.providers.filter(\.available), id: \.kind) { p in
                            ForEach(p.models, id: \.id) { m in
                                Text("\(p.label)/\(m.label ?? m.id)").tag("\(p.kind.rawValue)/\(m.id)")
                            }
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 260)
                    .disabled(model.config == nil)
                }
            }
            FormGroup(title: "Providers", trailing: "Drag to reorder") {
                let providers = model.orderedProviders
                ForEach(Array(providers.enumerated()), id: \.element.kind) { i, p in
                    ProviderRow(model: model, provider: p, last: i == providers.count - 1) { sheet = p }
                        .draggable(p.kind.rawValue)
                        .dropDestination(for: String.self) { items, _ in
                            guard let raw = items.first, let moved = ProviderKind(rawValue: raw) else { return false }
                            reorder(moved, before: p.kind)
                            return true
                        }
                }
                if providers.isEmpty {
                    FormRow(title: "Looking for providers", detail: "Sotto checks this Mac for Ollama and LM Studio, and your Keychain for keys.", last: true) {
                        EmptyView()
                    }
                }
            }
            FormGroup(title: "Speech to text") {
                FormRow(title: "Recogniser", detail: "Apple's on-device recogniser keeps audio on this Mac.", last: true) {
                    Picker("Recogniser", selection: speechEngine) {
                        Text("On this Mac").tag(SpeechEngine.apple)
                        Text("Groq").tag(SpeechEngine.provider(.groq))
                        Text("OpenAI").tag(SpeechEngine.provider(.openai))
                    }
                    .labelsHidden()
                    .frame(maxWidth: 200)
                }
            }
        }
        .sheet(item: $sheet) { p in
            ProviderSheet(model: model, provider: p) { sheet = nil }
        }
        .onAppear { model.actions.refreshProviders() }
    }

    private var compileModel: Binding<String> {
        Binding(get: { model.config?.compileModel ?? "auto" },
                set: { model.actions.setConfig(SottoConfigPatch(compileModel: $0)) })
    }

    private var speechEngine: Binding<SpeechEngine> {
        Binding(get: { model.settings.speechEngine }, set: { value in
            var s = model.settings
            s.speechEngine = value
            model.actions.updateSettings(s)
        })
    }

    private func reorder(_ moved: ProviderKind, before target: ProviderKind) {
        guard moved != target else { return }
        var order = model.orderedProviders.map(\.kind)
        order.removeAll { $0 == moved }
        order.insert(moved, at: order.firstIndex(of: target) ?? order.endIndex)
        model.actions.setConfig(SottoConfigPatch(providerOrder: order))
    }
}

struct ProviderRow: View {
    let model: AppModel
    let provider: ProviderInfo
    let last: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            FormRow(title: provider.label, detail: detail, icon: icon, last: last) { status }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens settings for \(provider.label)")
    }

    private var icon: String {
        if provider.kind == .sottoCloud { return "cloud" }
        if provider.kind == .openaiCompatible, !provider.local { return "link" }
        return provider.local ? "laptopcomputer" : "key"
    }

    private var detail: String {
        let models = provider.models.count
        if provider.local {
            guard provider.available else { return "Not running on this Mac" }
            let host = Format.host(provider.baseUrl)
            return [models == 1 ? "1 model" : "\(models) models", host].compactMap { $0 }.joined(separator: " · ")
        }
        if provider.kind == .sottoCloud {
            return model.keys.contains(.sottoCloud) ? "Signed in on this Mac" : "Sign in and we run the model for you."
        }
        return model.keys.contains(provider.kind) ? "Key in your Keychain" : "Paste a key to use \(provider.label)."
    }

    @ViewBuilder private var status: some View {
        switch model.providerStatus[provider.kind] ?? defaultStatus {
        case .detected(let ms):
            StatusDot(color: Theme.C.success, text: ms.map { "Detected · \(Format.latency(ms: $0))" } ?? "Detected")
        case .tested(let ms):
            StatusDot(color: Theme.C.success, text: "Tested · \(Format.latency(ms: ms))")
        case .testing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Testing").font(.system(size: 12)).foregroundStyle(Theme.color(Theme.C.textSecondary))
            }
        case .failed:
            StatusDot(color: Theme.C.danger, text: "Didn't answer")
        case .notSet:
            if provider.kind == .sottoCloud {
                Button("Sign in") { model.actions.signInToCloud() }.buttonStyle(SmallButtonStyle())
            } else if SecretNames.keyed.contains(provider.kind), !model.keys.contains(provider.kind) {
                Button("Add key", action: open).buttonStyle(SmallButtonStyle())
            } else {
                StatusDot(color: Theme.C.textTertiary, text: "Not set")
            }
        }
    }

    private var defaultStatus: AppModel.ProviderStatus {
        if provider.local, provider.available { return .detected(ms: nil) }
        if model.keys.contains(provider.kind) { return .detected(ms: nil) }
        return .notSet
    }
}

struct StatusDot: View {
    let color: SottoTokens.ColorPair
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Theme.color(color)).frame(width: 7, height: 7)
            Text(text).font(.system(size: 12)).foregroundStyle(Theme.color(Theme.C.textSecondary))
        }
        .accessibilityElement(children: .combine)
    }
}

/// A provider's sheet: key, model, Test.
struct ProviderSheet: View {
    let model: AppModel
    let provider: ProviderInfo
    let close: () -> Void
    @State private var key = ""
    @State private var chosenModel: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(provider.label).font(.system(size: 17, weight: .semibold))
            if SecretNames.keyed.contains(provider.kind) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(provider.kind == .sottoCloud ? "Sotto Cloud key" : "API key").font(.system(size: 12, weight: .medium))
                    HStack {
                        SecureField(model.keys.contains(provider.kind) ? "Saved in your Keychain" : "Paste the key", text: $key)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("\(provider.label) API key")
                        Button("Save") {
                            model.actions.saveKey(provider.kind, key.trimmingCharacters(in: .whitespacesAndNewlines))
                            key = ""
                        }
                        .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if model.keys.contains(provider.kind) {
                            Button("Remove") { model.actions.removeKey(provider.kind) }
                        }
                    }
                    Text("Stored in your Keychain. Sent only to \(provider.label) when you compile with it.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.color(Theme.C.textSecondary))
                }
            }
            if !provider.models.isEmpty {
                Picker("Model", selection: Binding(get: { chosenModel ?? provider.models.first?.id ?? "" }, set: { chosenModel = $0 })) {
                    ForEach(provider.models, id: \.id) { m in Text(m.label ?? m.id).tag(m.id) }
                }
                .frame(maxWidth: 320)
            }
            HStack {
                Button("Test") { model.actions.testProvider(provider.kind, chosenModel ?? provider.models.first?.id) }
                if case .failed(let message) = model.providerStatus[provider.kind] {
                    Text(message).font(.system(size: 12)).foregroundStyle(Theme.color(Theme.C.danger)).lineLimit(2)
                } else if case .tested(let ms) = model.providerStatus[provider.kind] {
                    StatusDot(color: Theme.C.success, text: "Answered in \(Format.latency(ms: ms))")
                }
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}
