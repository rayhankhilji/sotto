import AppKit
import Observation

/// Sotto Cloud account state: plan, weekly usage, checkout and license activation.
/// There are no accounts. A device is identified by an anonymous install ID; buying Pro mints a
/// license key that can activate up to 3 Macs.
@MainActor @Observable
final class SottoCloud {
    nonisolated static var baseURL: URL {
        if let s = ProcessInfo.processInfo.environment["SOTTO_CLOUD_URL"] ?? (Bundle.main.object(forInfoDictionaryKey: "SottoCloudURL") as? String),
           let url = URL(string: s) { return url }
        return URL(string: "https://sotto-cloud.vercel.app")!
    }

    enum Plan: String, Codable { case free, pro }

    struct Account: Codable, Equatable {
        var plan: Plan
        var wordsUsed: Int
        var wordsLimit: Int?
        var resetsAt: Date?
        var licenseKey: String?
        var status: String?
    }

    private(set) var account: Account?
    private(set) var isLoading = false
    private(set) var lastError: String?
    /// nil until the first check. false when the service isn't deployed or can't be reached.
    private(set) var isReachable: Bool?

    let deviceID = Keychain.deviceID
    var licenseKey: String? {
        get { Keychain.get("license-key") }
        set { Keychain.set(newValue, for: "license-key") }
    }

    var isPro: Bool { account?.plan == .pro }
    var remainingWords: Int? {
        guard let a = account, let limit = a.wordsLimit else { return nil }
        return max(0, limit - a.wordsUsed)
    }

    var client: CloudClient { CloudClient(backend: .sottoCloud(deviceID: deviceID, licenseKey: licenseKey)) }

    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let data = try await get("api/account")
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let acct = try decoder.decode(Account.self, from: data)
            account = acct
            if let key = acct.licenseKey, key != licenseKey { licenseKey = key }
            lastError = nil
            isReachable = true
        } catch {
            lastError = error.localizedDescription
            if case CloudError.unavailable = error { isReachable = false }
            else if (error as? URLError) != nil { isReachable = false }
        }
    }

    /// Opens Stripe Checkout in the browser. The app refreshes when it comes back via sotto://upgraded.
    func upgrade(yearly: Bool) async {
        do {
            let data = try await post("api/checkout", ["interval": yearly ? "year" : "month"])
            if let url = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["url"] as? String,
               let u = URL(string: url) {
                NSWorkspace.shared.open(u)
            }
        } catch { lastError = error.localizedDescription }
    }

    func manageBilling() async {
        do {
            let data = try await post("api/portal", [:])
            if let url = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["url"] as? String,
               let u = URL(string: url) {
                NSWorkspace.shared.open(u)
            }
        } catch { lastError = error.localizedDescription }
    }

    @discardableResult
    func activate(license: String) async -> Bool {
        let key = license.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            _ = try await post("api/license/activate", ["license_key": key])
            licenseKey = key
            await refresh()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func clearError() { lastError = nil }

    /// Optimistic local bump after a dictation so the counter moves instantly.
    func noteUsage(words: Int) {
        account?.wordsUsed += words
    }

    /// Sends a bug report. Throws when the service can't be reached (the app then falls back to email/GitHub).
    func sendFeedback(message: String, diagnostics: String?) async throws {
        var body: [String: Any] = ["message": message]
        if let diagnostics { body["diagnostics"] = diagnostics }
        _ = try await post("api/v1/feedback", body)
    }

    // MARK: HTTP

    private func request(_ path: String) -> URLRequest {
        var r = URLRequest(url: Self.baseURL.appendingPathComponent(path))
        r.setValue(deviceID, forHTTPHeaderField: "X-Sotto-Device")
        if let licenseKey { r.setValue("Bearer \(licenseKey)", forHTTPHeaderField: "Authorization") }
        r.setValue(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, forHTTPHeaderField: "X-Sotto-Version")
        r.timeoutInterval = 20
        return r
    }

    private func get(_ path: String) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request(path))
        try CloudClient.check(response, data)
        return data
    }

    private func post(_ path: String, _ body: [String: Any]) async throws -> Data {
        var r = request(path)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: r)
        try CloudClient.check(response, data)
        return data
    }
}

/// Which engine does the work.
enum EngineMode: String, CaseIterable, Identifiable, Codable {
    case cloud, local, byok, openai
    var id: String { rawValue }
    /// Bring-your-own-key engines and the Keychain account their key lives in.
    var keyAccount: String? {
        switch self {
        case .byok: "groq-key"
        case .openai: "openai-key"
        default: nil
        }
    }
    var title: String {
        switch self {
        case .cloud: "Sotto Cloud"
        case .local: "On this Mac"
        case .byok: "Your Groq key"
        case .openai: "Your OpenAI key"
        }
    }
    var detail: String {
        switch self {
        case .cloud: "Instant setup and the smartest rewriting. 2,000 free words a week, unlimited with Pro."
        case .local: "Private and free forever. Downloads a model that runs offline."
        case .byok: "Use your own Groq API key. Free tier, very fast."
        case .openai: "Use your own OpenAI API key. GPT-Transcribe: the most accurate, best with accents. About $0.27 an hour of talking."
        }
    }
}
