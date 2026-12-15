import Foundation

/// The real compiler outputs in `design/examples/examples.json` (rendered by `@sotto/core`), used by the app's
/// `--snapshot` mode so every view is rendered from genuine data rather than invented text.
public struct DesignExample: Decodable, Sendable, Equatable {
    /// `kind: "question"` examples carry only the question's text.
    public struct Question: Decodable, Sendable, Equatable {
        public var question: String
        public var options: [String]
        public var why: String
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
    public var title: String
    public var utterance: String
    public var agent: AgentKind
    public var repo: Repo?
    /// What the agent said last, when the example is a follow-up; "" otherwise.
    public var lastAgentTurn: String?
    public var stages: [String]
    public var renders: [String: Render]?
    public var terms: [TermUse]?
    public var intent: Intent?
    public var question: Question?

    /// The stages the compiler reported, in order (unknown names are skipped).
    public var compileStages: [CompileStage] { stages.compactMap(CompileStage.init(rawValue:)) }

    /// The question as the daemon would send it.
    public var clarifyingQuestion: ClarifyingQuestion? {
        question.map { ClarifyingQuestion(id: "q-\(id)", question: $0.question, options: $0.options, why: $0.why, timings: Timings(totalMs: 0)) }
    }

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
        ([agent.productName] + [repo?.name].compactMap { $0 }).joined(separator: " · ")
    }
}
