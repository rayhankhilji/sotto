import Foundation

/// What the Agents page says about each agent (DIRECTION-v3 §8): the prompt format the compiler writes for
/// it, and the models it can target. The model ids are the ones `packages/core/src/profiles.ts` tells apart;
/// any other model falls back to the agent's default family there.
public enum AgentProfiles {
    public struct Model: Hashable, Sendable {
        /// Sent as `Target.model`.
        public let id: String
        public let name: String
    }

    public static func format(_ agent: AgentKind) -> String {
        switch agent {
        case .claudeCode: "XML tags"
        case .codex: "Markdown"
        case .cursor: "Cursor rules"
        case .geminiCLI: "Constraints first"
        case .other: "Markdown"
        }
    }

    /// The model used when none is set: what the agent ships with.
    public static func defaultModel(_ agent: AgentKind) -> String {
        switch agent {
        case .claudeCode: "Claude"
        case .codex: "GPT-6.2"
        case .geminiCLI: "Gemini"
        case .cursor, .other: "Any model"
        }
    }

    static let claude = [Model(id: "claude-opus-5-5", name: "Claude Opus 5.5"), Model(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"),
                         Model(id: "claude-fable-5-2", name: "Claude Fable 5.2")]
    static let gpt = [Model(id: "gpt-6.3", name: "GPT-6.3"), Model(id: "gpt-6.2", name: "GPT-6.2"), Model(id: "gpt-6", name: "GPT-6")]

    /// The models worth choosing between for `agent`; empty when the compiler writes one way for all of them.
    public static func models(_ agent: AgentKind) -> [Model] {
        switch agent {
        case .claudeCode: claude
        case .codex: gpt
        case .cursor: claude + gpt
        case .geminiCLI, .other: []
        }
    }

    /// "Claude Opus 5.5", or the agent's default when `id` is nil or unknown.
    public static func modelName(_ id: String?, for agent: AgentKind) -> String {
        guard let id, let m = models(agent).first(where: { $0.id == id }) else { return defaultModel(agent) }
        return m.name
    }
}
