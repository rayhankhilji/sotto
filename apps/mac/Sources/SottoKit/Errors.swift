import Foundation

/// What the user can do about a failure. The app maps each to a button.
public enum RecoveryAction: String, Sendable, Codable, Hashable {
    case tryAgain
    case openMicrophoneSettings
    case openAccessibilitySettings
    case openSpeechSettings
    case openModels
    case restartEngine
    case reinstall
}

/// A failure as the user sees it: what happened, what to do, and the one action that helps.
/// Every error that can reach the UI is converted to this at the edge.
public struct SottoError: Error, Sendable, Hashable, Codable {
    public var title: String
    public var message: String
    public var action: RecoveryAction?

    public init(_ title: String, _ message: String, action: RecoveryAction? = nil) {
        self.title = title
        self.message = message
        self.action = action
    }
}

/// Errors from talking to the daemon.
public enum DaemonError: Error, Sendable, Equatable {
    /// No daemon binary at any of the places we look.
    case notFound(searched: [String])
    case launchFailed(path: String, reason: String)
    /// The process ended while requests were in flight. `stderr` is the tail of what it printed.
    case exited(status: Int32, stderr: String?)
    /// It kept crashing on start; automatic restarts stopped.
    case gaveUp(lastStatus: Int32, stderr: String?)
    case incompatible(daemonVersion: String, protocol: Int)
    case timeout(method: String, seconds: Double)
    case rpc(JSONRPC.ErrorObject)
    case badResponse(method: String, detail: String)
    case stopped

    public var userFacing: SottoError {
        switch self {
        case .notFound:
            return SottoError("Sotto's engine is missing",
                              "The app bundle is incomplete. Download Sotto again and replace this copy.", action: .reinstall)
        case .launchFailed(_, let reason):
            return SottoError("Sotto's engine didn't start", "macOS refused to run it (\(reason)). Download Sotto again and replace this copy.",
                              action: .reinstall)
        case .exited(_, let stderr):
            return SottoError("Sotto's engine stopped", Self.withTail("It's restarting on its own. Try again in a moment.", stderr),
                              action: .tryAgain)
        case .gaveUp(_, let stderr):
            return SottoError("Sotto's engine keeps stopping", Self.withTail("Restart it, and if it keeps happening, reinstall Sotto.", stderr),
                              action: .restartEngine)
        case .incompatible(let version, _):
            return SottoError("Engine version mismatch",
                              "The bundled engine (\(version)) doesn't match this app. Download Sotto again to get a matching pair.",
                              action: .reinstall)
        case .timeout(let method, let seconds):
            let what = method.hasPrefix("compile") ? "Compiling" : method.hasPrefix("transcribe") ? "Transcribing" : "The engine"
            return SottoError("That took too long", "\(what) didn't finish in \(Int(seconds)) seconds. Check your model in Models, then try again.",
                              action: .openModels)
        case .rpc(let e):
            return SottoError("Couldn't finish that", e.message, action: e.code == JSONRPC.ErrorObject.methodNotFound ? .reinstall : .tryAgain)
        case .badResponse(let method, _):
            return SottoError("Unexpected reply from the engine", "\(method) answered in a shape this app doesn't understand. Update Sotto.",
                              action: .reinstall)
        case .stopped:
            return SottoError("Sotto's engine is off", "Restart it to keep going.", action: .restartEngine)
        }
    }

    private static func withTail(_ message: String, _ stderr: String?) -> String {
        guard let line = stderr?.split(separator: "\n").last.map(String.init), !line.isEmpty else { return message }
        return "\(message) Last message: \(line.prefix(160))"
    }
}
