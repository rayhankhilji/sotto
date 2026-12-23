import Foundation

/// The first run's steps (design/app/ONBOARDING.md §3): one thing per step, each ending in evidence. Speech
/// Recognition is a step only when dictation runs on Apple's engine; with Parakeet there's no such permission.
public enum OnboardingStep: String, Sendable, Hashable, CaseIterable {
    case welcome, microphone, speech, accessibility, model, tryIt, done

    /// The progress label's name for the step ("2 of 6 · Microphone").
    public var progressName: String {
        switch self {
        case .welcome: "Welcome"
        case .microphone: "Microphone"
        case .speech: "Speech"
        case .accessibility: "Typing"
        case .model: "Model"
        case .tryIt: "Try it"
        case .done: "Done"
        }
    }
}

/// The steps shown on this Mac, in order, and where each sits in them.
public struct OnboardingFlow: Sendable, Equatable {
    public let steps: [OnboardingStep]

    /// - Parameter needsSpeech: dictation runs on Apple's recogniser, which needs its own permission.
    public init(needsSpeech: Bool) {
        steps = OnboardingStep.allCases.filter { $0 != .speech || needsSpeech }
    }

    /// The step's index among the steps shown; a step that isn't shown counts as the one before it would.
    public func index(of step: OnboardingStep) -> Int {
        if let i = steps.firstIndex(of: step) { return i }
        let order = OnboardingStep.allCases
        let rank = order.firstIndex(of: step) ?? 0
        return steps.lastIndex { (order.firstIndex(of: $0) ?? 0) < rank } ?? 0
    }

    public func next(after step: OnboardingStep) -> OnboardingStep {
        steps[min(index(of: step) + 1, steps.count - 1)]
    }

    public func previous(before step: OnboardingStep) -> OnboardingStep {
        steps[max(index(of: step) - 1, 0)]
    }

    /// "2 of 6 · Microphone": only the steps shown are counted.
    public func progressLabel(_ step: OnboardingStep) -> String {
        "\(index(of: step) + 1) of \(steps.count) · \(step.progressName)"
    }

    /// The progress bar's fill, 0…1: the share of steps reached, full on the last.
    public func progress(_ step: OnboardingStep) -> Double {
        guard steps.count > 1 else { return 1 }
        return Double(index(of: step) + 1) / Double(steps.count)
    }

    /// Where onboarding picks up after a relaunch: the saved step if this Mac still shows it, else Welcome.
    public func resume(_ saved: String?) -> OnboardingStep {
        guard let saved, let step = OnboardingStep(rawValue: saved), steps.contains(step) else { return .welcome }
        return step
    }

    /// Where onboarding opens once it has been completed and is shown again (a permission revoked since): the first
    /// step shown whose permission is missing, else Done. Never Welcome: the user has been through it.
    public func reopen(missing: Set<OnboardingStep>) -> OnboardingStep {
        steps.first { missing.contains($0) } ?? .done
    }

    /// Whether moving from `old` to `new` goes forward, for the direction of the step transition.
    public func isForward(from old: OnboardingStep, to new: OnboardingStep) -> Bool {
        index(of: new) >= index(of: old)
    }
}

/// Which window a request for the main window (Dock click, menu bar Open, corner icon, Settings) brings
/// forward. Until onboarding completes it's onboarding, so the dashboard never shows behind or before it.
public enum WindowRoute: Sendable, Equatable {
    case main, onboarding

    public static func forShowMain(onboardingComplete: Bool, onboardingVisible: Bool) -> WindowRoute {
        onboardingComplete && !onboardingVisible ? .main : .onboarding
    }
}

/// The shell line that reopens Sotto after it quits (Accessibility's "Restart Sotto"). It waits for this
/// process to exit, up to 10 s, before `open`, so `open` can't find the old process and bring it forward.
/// Run as `/bin/sh -c <script> <bundle path> <pid>`.
public enum Relaunch {
    public static let script = #"n=0; while kill -0 "$1" 2>/dev/null && [ $n -lt 100 ]; do sleep 0.1; n=$((n+1)); done; /usr/bin/open "$0""#

    public static func arguments(bundlePath: String, pid: Int32) -> [String] {
        ["-c", script, bundlePath, String(pid)]
    }
}

/// The provider a pasted API key belongs to, read from its prefix (ONBOARDING.md §3.5). Longer prefixes first:
/// "sk-ant-" and "sk-or-" are also "sk-".
public enum APIKeyPrefix {
    static let prefixes: [(String, ProviderKind)] = [
        ("sk-ant-", .anthropic), ("sk-or-", .openrouter), ("gsk_", .groq), ("AIza", .gemini), ("sk-", .openai),
    ]

    public static func provider(for key: String) -> ProviderKind? {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return prefixes.first { key.hasPrefix($0.0) }?.1
    }
}

/// Which of a local server's models Sotto starts with: the largest coding model, else the largest model, else
/// the first listed (ONBOARDING.md §3.5, "Sotto picks the largest coding model").
public enum LocalModelPick {
    /// The parameter count in billions named in a model id ("qwen3-coder:30b" → 30, "llama3.2:3b" → 3,
    /// "qwen2.5-coder-7b-instruct" → 7, "mixtral-8x7b" → 56), or nil when it doesn't say.
    public static func billions(_ id: String) -> Double? {
        let s = id.lowercased()
        guard let regex = try? NSRegularExpression(pattern: #"(?:(\d+)x)?(\d+(?:\.\d+)?)b(?![a-z])"#) else { return nil }
        let matches = regex.matches(in: s, range: NSRange(s.startIndex..., in: s))
        var best: Double?
        for m in matches {
            guard let sizeRange = Range(m.range(at: 2), in: s), let size = Double(s[sizeRange]) else { continue }
            var total = size
            if let expertsRange = Range(m.range(at: 1), in: s), let experts = Double(s[expertsRange]) { total *= experts }
            best = max(best ?? 0, total)
        }
        return best
    }

    /// Whether the id names a model tuned for code.
    public static func isCoding(_ id: String) -> Bool {
        let s = id.lowercased()
        return ["coder", "code", "codestral", "devstral"].contains { s.contains($0) }
    }

    public static func best(_ ids: [String]) -> String? {
        guard !ids.isEmpty else { return nil }
        let coding = ids.filter(isCoding)
        let pool = coding.isEmpty ? ids : coding
        // Stable: among equal sizes (or none named) the first listed wins.
        var pick = pool[0]
        var pickSize = billions(pick) ?? -1
        for id in pool.dropFirst() {
            let size = billions(id) ?? -1
            if size > pickSize {
                pick = id
                pickSize = size
            }
        }
        return pick
    }
}
