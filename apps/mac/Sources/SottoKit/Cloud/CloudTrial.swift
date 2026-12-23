import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// "Sign in" to Sotto Cloud: a device mints its free trial key (`POST /v1/license/trial {deviceId}` →
/// `{apiKey, account}`, apps/cloud/README.md). The key goes to the Keychain like any provider key.
public enum CloudTrial {
    /// The Cloud's base URL. Its domain isn't final, so it can be overridden with `SOTTO_CLOUD_URL`,
    /// the same variable the daemon reads.
    public static func baseURL(environment: [String: String]) -> URL {
        if let raw = environment["SOTTO_CLOUD_URL"], let url = URL(string: raw), url.scheme != nil { return url }
        // A literal, known-valid URL.
        return URL(string: "https://api.sotto.dev")!
    }

    /// A stable random id in the format the Cloud accepts: 16–128 of `[A-Za-z0-9_-]`.
    public static func newDeviceId() -> String { UUID().uuidString.lowercased() }

    public static func isValidDeviceId(_ id: String) -> Bool {
        (16...128).contains(id.count) && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    public static func request(baseURL: URL, deviceId: String) -> URLRequest {
        var r = URLRequest(url: baseURL.appendingPathComponent("v1/license/trial"))
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONEncoder().encode(["deviceId": deviceId])
        r.timeoutInterval = 15
        return r
    }

    /// The new key, or the Cloud's own error message turned into product copy.
    public static func parse(status: Int, body: Data) -> Result<String, SottoError> {
        struct OK: Decodable { var apiKey: String }
        struct Failure: Decodable { struct E: Decodable { var message: String?; var code: String? }; var error: E }
        if (200..<300).contains(status), let ok = try? JSONDecoder().decode(OK.self, from: body), !ok.apiKey.isEmpty {
            return .success(ok.apiKey)
        }
        let e = try? JSONDecoder().decode(Failure.self, from: body).error
        switch (status, e?.code) {
        case (429, "trial_limit"?):
            return .failure(SottoError("Too many new trials from this network today",
                                       "Try again tomorrow, or paste a key from another provider in Models.", actions: [.openModels]))
        case (500..., _):
            return .failure(SottoError("Sotto Cloud isn't answering", "Try again in a minute, or use another model in Models.",
                                       actions: [.openModels]))
        default:
            return .failure(SottoError("Couldn't sign in to Sotto Cloud", e?.message ?? "Try again, or use another model in Models.",
                                       actions: [.openModels]))
        }
    }
}

extension SottoError {
    public static func speechUnsupported(language: String) -> SottoError {
        SottoError("Sotto can't hear \(language) yet",
                   "Apple's on-device recogniser doesn't support it. Choose Groq or OpenAI in Models › Speech to text.",
                   actions: [.openModels], primary: .openModels)
    }

    public static let speechFailed = SottoError(
        "Couldn't turn that into words",
        "The recogniser stopped before you finished. Hold the key and try again.",
        actions: [.openSoundSettings])

    public static let unreachableCloud = SottoError(
        "Couldn't reach Sotto Cloud", "Check your connection, or use another model in Models.", actions: [.openModels])
}
