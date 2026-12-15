import Foundation

// Swift mirrors of packages/contracts/src/{compile,context,llm,rpc}.ts.
// The TypeScript contract wins; keep these in step with it.

// MARK: - context.ts

public enum AgentKind: String, Codable, Sendable, CaseIterable, Hashable {
    case claudeCode = "claude-code"
    case codex
    case cursor
    case geminiCLI = "gemini-cli"
    case other
}

public struct AppContext: Codable, Sendable, Hashable {
    public var bundleId: String?
    public var name: String?
    public var agent: AgentKind?

    public init(bundleId: String? = nil, name: String? = nil, agent: AgentKind? = nil) {
        self.bundleId = bundleId
        self.name = name
        self.agent = agent
    }
}

public struct CommitRef: Codable, Sendable, Hashable {
    public var sha: String
    public var subject: String
    public var date: String
}

public struct RepoContext: Codable, Sendable, Hashable {
    public var root: String
    public var name: String
    public var remote: String?
    public var branch: String?
    public var stack: [String]
    public var tree: [String]
    public var readme: String?
    public var agentInstructions: [String: String]?
    public var recentCommits: [CommitRef]
    public var dirty: [String]
}

public struct SessionTurn: Codable, Sendable, Hashable {
    public enum Role: String, Codable, Sendable { case user, assistant, tool }
    public var role: Role
    public var text: String
}

public struct SessionContext: Codable, Sendable, Hashable {
    public var agent: AgentKind
    public var recentTurns: [SessionTurn]
}

public struct IssueRef: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable { case issue, pr }
    public var kind: Kind
    public var number: Int
    public var title: String
    public var url: String?
}

/// What the daemon gathered about where the user is speaking.
///
/// The app reads a few fields for display (repo name, branch, session agent) but sends the pack back
/// to `compile.run` exactly as received, so fields added to the contract later survive the round trip.
public struct ContextPack: Codable, Sendable, Hashable {
    public let raw: JSONValue
    public let app: AppContext?
    public let repo: RepoContext?
    public let session: SessionContext?
    public let gatheredAt: String

    public init(from decoder: Decoder) throws {
        raw = try JSONValue(from: decoder)
        guard case .object = raw else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "ContextPack must be an object"))
        }
        let view = try raw.decode(View.self)
        app = view.app
        repo = view.repo
        session = view.session
        gatheredAt = view.gatheredAt
    }

    public func encode(to encoder: Encoder) throws {
        try raw.encode(to: encoder)
    }

    /// A pack with nothing in it but the app, for when the daemon could not gather context.
    /// The compiler is required to degrade gracefully with an empty pack.
    public static func minimal(app: AppContext?, at date: Date = Date()) -> ContextPack {
        var object: [String: JSONValue] = ["gatheredAt": .string(ISO8601DateFormatter().string(from: date))]
        if let app, let value = try? JSONValue.from(app) { object["app"] = value }
        // Built from known-good values, so decoding cannot fail.
        return try! JSONValue.object(object).decode(ContextPack.self)
    }

    private struct View: Decodable {
        var app: AppContext?
        var repo: RepoContext?
        var session: SessionContext?
        var gatheredAt: String
    }
}

// MARK: - compile.ts

public struct Target: Codable, Sendable, Hashable {
    public var agent: AgentKind
    public var model: String?

    public init(agent: AgentKind, model: String? = nil) {
        self.agent = agent
        self.model = model
    }
}

public enum CompileMode: String, Codable, Sendable {
    case compile, followup, verbatim
}

public struct CompileRequest: Codable, Sendable, Hashable {
    public var utterance: String
    public var target: Target
    public var context: ContextPack
    public var mode: CompileMode?
    public var learn: Bool?
    public var answers: [String: String]?

    public init(utterance: String, target: Target, context: ContextPack, mode: CompileMode? = nil,
                learn: Bool? = nil, answers: [String: String]? = nil) {
        self.utterance = utterance
        self.target = target
        self.context = context
        self.mode = mode
        self.learn = learn
        self.answers = answers
    }
}

public struct Intent: Codable, Sendable, Hashable {
    public enum Scope: String, Codable, Sendable { case minimal, normal, ambitious }
    public var outcome: String
    public var specifics: [String]
    public var constraints: [String]
    public var avoid: [String]
    public var doneWhen: [String]
    /// For follow-ups: what is wrong now, in the user's terms.
    public var symptom: String?
    public var keep: [String]
    public var suggestions: [String]
    public var scope: Scope
}

public struct TermUse: Codable, Sendable, Hashable {
    public var term: String
    public var entryId: String
    public var replaces: String?
    public var settles: String
    /// The sentence that applies the term to this request, built from the user's own details.
    public var use: String?
    /// Only present when learn mode is on.
    public var gloss: String?

    public init(term: String, entryId: String, replaces: String? = nil, settles: String, use: String? = nil, gloss: String? = nil) {
        self.term = term
        self.entryId = entryId
        self.replaces = replaces
        self.settles = settles
        self.use = use
        self.gloss = gloss
    }
}

public struct FidelityReport: Codable, Sendable, Hashable {
    public var specificsPreserved: Bool
    public var untracedClaims: [String]
    public var ungroundedTerms: [String]

    public init(specificsPreserved: Bool, untracedClaims: [String], ungroundedTerms: [String]) {
        self.specificsPreserved = specificsPreserved
        self.untracedClaims = untracedClaims
        self.ungroundedTerms = ungroundedTerms
    }
}

public struct Timings: Codable, Sendable, Hashable {
    public var totalMs: Double
    public var llmMs: Double?

    public init(totalMs: Double, llmMs: Double? = nil) {
        self.totalMs = totalMs
        self.llmMs = llmMs
    }
}

public struct CompiledPrompt: Codable, Sendable, Hashable {
    public var prompt: String
    public var intent: Intent
    public var terms: [TermUse]
    public var fidelity: FidelityReport
    public var profile: String
    public var timings: Timings
    /// The object exactly as the daemon sent it. `compile.retarget`'s `restore` must hand the result back
    /// as compile.run returned it, including fields this app doesn't model; this keeps them.
    public private(set) var received: JSONValue?

    public init(prompt: String, intent: Intent, terms: [TermUse], fidelity: FidelityReport, profile: String, timings: Timings) {
        self.prompt = prompt
        self.intent = intent
        self.terms = terms
        self.fidelity = fidelity
        self.profile = profile
        self.timings = timings
    }

    private struct Fields: Codable {
        var kind = "prompt"
        var prompt: String
        var intent: Intent
        var terms: [TermUse]
        var fidelity: FidelityReport
        var profile: String
        var timings: Timings
    }

    private var fields: Fields {
        Fields(prompt: prompt, intent: intent, terms: terms, fidelity: fidelity, profile: profile, timings: timings)
    }

    public init(from decoder: Decoder) throws {
        let raw = try JSONValue(from: decoder)
        let f = try raw.decode(Fields.self)
        self.init(prompt: f.prompt, intent: f.intent, terms: f.terms, fidelity: f.fidelity, profile: f.profile, timings: f.timings)
        received = raw
    }

    /// Encodes the received object while the modelled fields still match it, so nothing the daemon sent
    /// is lost; a prompt built or changed here encodes its own fields.
    public func encode(to encoder: Encoder) throws {
        if let received, (try? received.decode(Fields.self)).map(Self.same(fields)) == true {
            try received.encode(to: encoder)
        } else {
            try fields.encode(to: encoder)
        }
    }

    private static func same(_ a: Fields) -> (Fields) -> Bool {
        { b in a.prompt == b.prompt && a.intent == b.intent && a.terms == b.terms && a.fidelity == b.fidelity
            && a.profile == b.profile && a.timings == b.timings }
    }

    // Two prompts with the same content are equal whether or not they came over the wire.
    public static func == (a: CompiledPrompt, b: CompiledPrompt) -> Bool { same(a.fields)(b.fields) }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(prompt)
        hasher.combine(profile)
    }
}

/// `compile.retarget`'s `restore`: a prompt the daemon may no longer hold, handed back exactly as
/// compile.run took and returned it. History keeps one per prompt.
public struct RetargetRestore: Codable, Sendable, Hashable {
    public var request: CompileRequest
    public var result: CompiledPrompt

    public init(request: CompileRequest, result: CompiledPrompt) {
        self.request = request
        self.result = result
    }

    /// After a retarget the daemon holds the same request with the new target and the new result.
    public func retargeted(to target: Target, result: CompiledPrompt) -> RetargetRestore {
        var request = request
        request.target = target
        return RetargetRestore(request: request, result: result)
    }
}

public struct ClarifyingQuestion: Codable, Sendable, Hashable {
    public var id: String
    public var question: String
    public var options: [String]
    public var why: String
    public var timings: Timings

    public init(id: String, question: String, options: [String], why: String, timings: Timings) {
        self.id = id
        self.question = question
        self.options = options
        self.why = why
        self.timings = timings
    }
}

/// `CompiledPrompt | ClarifyingQuestion`, discriminated by `kind`.
public enum CompileResult: Codable, Sendable, Hashable {
    case prompt(CompiledPrompt)
    case question(ClarifyingQuestion)

    private enum Kind: String, Codable { case prompt, question }
    private enum Keys: String, CodingKey { case kind }

    public init(from decoder: Decoder) throws {
        let kind = try decoder.container(keyedBy: Keys.self).decode(Kind.self, forKey: .kind)
        switch kind {
        case .prompt: self = .prompt(try CompiledPrompt(from: decoder))
        case .question: self = .question(try ClarifyingQuestion(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .prompt(let p):
            try p.encode(to: encoder) // CompiledPrompt writes its own `kind`.
        case .question(let q):
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(Kind.question, forKey: .kind)
            try q.encode(to: encoder)
        }
    }
}

// MARK: - llm.ts

public enum ProviderKind: String, Codable, Sendable, CaseIterable, Hashable {
    case sottoCloud = "sotto-cloud"
    case openrouter
    case anthropic
    case openai
    case groq
    case gemini
    case ollama
    case lmstudio
    case openaiCompatible = "openai-compatible"
}

public struct ModelInfo: Codable, Sendable, Hashable {
    public enum Tier: String, Codable, Sendable { case fast, balanced, best }
    public var id: String
    public var label: String?
    public var contextWindow: Int?
    public var tier: Tier?

    public init(id: String, label: String? = nil, contextWindow: Int? = nil, tier: Tier? = nil) {
        self.id = id
        self.label = label
        self.contextWindow = contextWindow
        self.tier = tier
    }
}

public struct ProviderInfo: Codable, Sendable, Hashable, Identifiable {
    public var id: ProviderKind { kind }
    public var kind: ProviderKind
    public var label: String
    public var local: Bool
    public var available: Bool
    public var baseUrl: String?
    public var models: [ModelInfo]

    public init(kind: ProviderKind, label: String, local: Bool, available: Bool, baseUrl: String? = nil, models: [ModelInfo]) {
        self.kind = kind
        self.label = label
        self.local = local
        self.available = available
        self.baseUrl = baseUrl
        self.models = models
    }
}

// MARK: - rpc.ts

public enum CompileStage: String, Codable, Sendable, CaseIterable {
    case context, lexicon, intent, question, render, fidelity, done
}

public struct SottoConfig: Codable, Sendable, Hashable {
    public var compileModel: String
    public var providerOrder: [ProviderKind]
    public var learn: Bool
    public var defaultTarget: Target
    public var readSessions: Bool
    public var readGitHub: Bool

    public init(compileModel: String, providerOrder: [ProviderKind], learn: Bool, defaultTarget: Target,
                readSessions: Bool, readGitHub: Bool) {
        self.compileModel = compileModel
        self.providerOrder = providerOrder
        self.learn = learn
        self.defaultTarget = defaultTarget
        self.readSessions = readSessions
        self.readGitHub = readGitHub
    }
}

/// `Partial<SottoConfig>` for `config.set`: only the fields that are set are sent.
public struct SottoConfigPatch: Codable, Sendable, Hashable {
    public var compileModel: String?
    public var providerOrder: [ProviderKind]?
    public var learn: Bool?
    public var defaultTarget: Target?
    public var readSessions: Bool?
    public var readGitHub: Bool?

    public init(compileModel: String? = nil, providerOrder: [ProviderKind]? = nil, learn: Bool? = nil,
                defaultTarget: Target? = nil, readSessions: Bool? = nil, readGitHub: Bool? = nil) {
        self.compileModel = compileModel
        self.providerOrder = providerOrder
        self.learn = learn
        self.defaultTarget = defaultTarget
        self.readSessions = readSessions
        self.readGitHub = readGitHub
    }
}
