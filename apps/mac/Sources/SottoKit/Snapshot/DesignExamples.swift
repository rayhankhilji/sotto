import Foundation

/// The real compiler outputs in `design/app/examples.json` (rendered by `@sotto/core`), used by the app's
/// `--snapshot` mode so every view is rendered from genuine data rather than invented text.
public struct DesignExample: Decodable, Sendable, Equatable {
    public struct App: Decodable, Sendable, Equatable {
        public var name: String
        public var agent: AgentKind?
    }

    public struct Repo: Decodable, Sendable, Equatable {
        public var name: String
        public var stack: [String]
    }

    public struct Render: Decodable, Sendable, Equatable {
        public var prompt: String
        public var profile: String
        public var fidelity: FidelityReport
    }

    public var id: String
    public var utterance: String
    public var app: App
    public var repo: Repo?
    public var stages: [CompileStage]
    public var renders: [String: Render]?
    public var terms: [TermUse]?
    public var intent: Intent?
    public var question: ClarifyingQuestion?

    public static func load(from url: URL) throws -> [DesignExample] {
        try JSONDecoder().decode([DesignExample].self, from: Data(contentsOf: url))
    }

    /// The compiled prompt for `agent`, as the daemon would return it.
    public func compiled(for agent: AgentKind) -> CompiledPrompt? {
        guard let render = renders?[agent.rawValue], let intent else { return nil }
        return CompiledPrompt(prompt: render.prompt, intent: intent, terms: terms ?? [], fidelity: render.fidelity,
                              profile: render.profile, timings: Timings(totalMs: 0))
    }

    /// "pool-hall · three.js"
    public var repoLine: String? {
        guard let repo else { return nil }
        return ([repo.name] + repo.stack.prefix(1)).joined(separator: " · ")
    }

    /// "Claude Code · pool-hall"
    public var contextLine: String {
        ([app.agent?.productName ?? app.name] + [repo?.name].compactMap { $0 }).joined(separator: " · ")
    }
}
