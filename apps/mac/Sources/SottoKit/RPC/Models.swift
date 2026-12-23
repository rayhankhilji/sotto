import Foundation

// Swift mirrors of packages/contracts/src/{compile,context,llm,rpc}.ts.
// The TypeScript contract wins; keep these in step with it.

// MARK: - context.ts

/// An agent id as the engine sends it. Open on purpose: the engine's target set grows from a data catalog, so an id
/// this build doesn't know decodes as itself (shown by `productName`'s generic form) instead of failing the whole
/// payload. The named ones are the agents the app has its own copy, icons and keys for.
public struct AgentKind: RawRepresentable, Codable, Sendable, Hashable, CaseIterable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let claudeCode = AgentKind(rawValue: "claude-code")
    public static let codex = AgentKind(rawValue: "codex")
    public static let cursor = AgentKind(rawValue: "cursor")
    public static let geminiCLI = AgentKind(rawValue: "gemini-cli")
    public static let other = AgentKind(rawValue: "other")

    /// The agents this build knows by name, in the app's order.
    public static let allCases: [AgentKind] = [.claudeCode, .codex, .cursor, .geminiCLI, .other]

    /// Whether this build has its own copy for the agent; false for ids from a newer engine or catalog.
    public var isKnown: Bool { Self.allCases.contains(self) }

    public var description: String { rawValue }

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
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
    /// Pack v2: which project the pack is about and how sure the engine is; nil from older engines.
    public let project: ProjectPick?
    /// Pack v2: short lines about what couldn't be gathered ("GitHub: still loading").
    public let notes: [String]
    /// The model the user's agent runs, read from its own files (d0fec6e); nil when nothing local said.
    public let model: ModelPick?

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
        // Optional and new: a shape this build can't read leaves the rest of the pack intact.
        project = try? raw["project"].map { try $0.decode(ProjectPick.self) }
        notes = (try? raw["notes"].map { try $0.decode([String].self) }) ?? []
        model = try? raw["model"].map { try $0.decode(ModelPick.self) }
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

/// The model the user's agent runs (apps/engine contracts.rs `ModelPick`): its id as the agent wrote it, where it
/// was read (session, statusline, config, default), and the catalog harness it was read for.
public struct ModelPick: Codable, Sendable, Hashable {
    public var id: String
    public var source: String
    public var harness: String
    public var observedAt: String?

    public init(id: String, source: String, harness: String, observedAt: String? = nil) {
        self.id = id
        self.source = source
        self.harness = harness
        self.observedAt = observedAt
    }
}

/// Pack v2's project pick (apps/engine contracts.rs `ProjectPick`).
public struct ProjectPick: Codable, Sendable, Hashable {
    public var name: String
    /// The local clone; nil for a GitHub repo with no clone on this Mac.
    public var root: String?
    /// "owner/repo" when it lives on GitHub.
    public var github: String?
    /// The pick's evidence: cwd, editor, browser or user; kept as text so a new source still decodes.
    public var source: String
    /// 0 to 1.
    public var confidence: Double
    /// Whether the pack's repo context is this project; false below the engine's threshold.
    public var used: Bool
    public var reason: String
    public var alternatives: [Alternative]

    public struct Alternative: Codable, Sendable, Hashable {
        public var name: String
        public var root: String
        public var confidence: Double

        public init(name: String, root: String, confidence: Double) {
            self.name = name
            self.root = root
            self.confidence = confidence
        }
    }

    public init(name: String, root: String? = nil, github: String? = nil, source: String, confidence: Double, used: Bool,
                reason: String, alternatives: [Alternative] = []) {
        self.name = name
        self.root = root
        self.github = github
        self.source = source
        self.confidence = confidence
        self.used = used
        self.reason = reason
        self.alternatives = alternatives
    }

    private enum CodingKeys: String, CodingKey { case name, root, github, source, confidence, used, reason, alternatives }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        root = try c.decodeIfPresent(String.self, forKey: .root)
        github = try c.decodeIfPresent(String.self, forKey: .github)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? ""
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence) ?? 0
        used = try c.decodeIfPresent(Bool.self, forKey: .used) ?? false
        reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
        alternatives = try c.decodeIfPresent([Alternative].self, forKey: .alternatives) ?? []
    }
}

// MARK: - compile.ts

public struct Target: Codable, Sendable, Hashable {
    /// One of the contract's five agents, which every engine reads.
    public var agent: AgentKind
    public var model: String?
    /// The catalog harness id (catalog/targets.json) when it says more than `agent` ("qwen-code" under "other");
    /// absent when the agent's own id is the harness. Engines that don't read it ignore it.
    public var harness: String?

    public init(agent: AgentKind, model: String? = nil, harness: String? = nil) {
        self.agent = agent
        self.model = model
        self.harness = harness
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

/// "you said X → Y": a lay phrase from the utterance and the field's precise term the prompt uses instead
/// (`VocabularyUpgrade` in compile.ts). Shown so the user can learn the term.
public struct VocabularyUpgrade: Codable, Sendable, Hashable {
    /// The speaker's words, exactly as they appear in the utterance.
    public var said: String
    /// The term the prompt uses instead, as written in the prompt.
    public var term: String
    /// One plain line on what the term means.
    public var why: String
    /// The lexicon entry the term comes from, when it is in one.
    public var entryId: String?

    public init(said: String, term: String, why: String, entryId: String? = nil) {
        self.said = said
        self.term = term
        self.why = why
        self.entryId = entryId
    }
}

/// Whether prompts use the field's precise vocabulary ("upgrade", the default) or keep the speaker's wording.
public enum Vocabulary: String, Codable, Sendable, Hashable {
    case upgrade, keep

    public init(from decoder: Decoder) throws {
        // A value this build doesn't know reads as the default rather than failing the whole config.
        self = Vocabulary(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .upgrade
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
    /// Lay wording the prompt says in the field's terms. Empty when the vocabulary setting is "keep".
    public var upgrades: [VocabularyUpgrade]
    /// The object exactly as the daemon sent it. `compile.retarget`'s `restore` must hand the result back
    /// as compile.run returned it, including fields this app doesn't model; this keeps them.
    public private(set) var received: JSONValue?

    public init(prompt: String, intent: Intent, terms: [TermUse], fidelity: FidelityReport, profile: String, timings: Timings,
                upgrades: [VocabularyUpgrade] = []) {
        self.prompt = prompt
        self.intent = intent
        self.terms = terms
        self.fidelity = fidelity
        self.profile = profile
        self.timings = timings
        self.upgrades = upgrades
    }

    private struct Fields: Codable {
        var kind = "prompt"
        var prompt: String
        var intent: Intent
        var terms: [TermUse]
        var fidelity: FidelityReport
        var profile: String
        var timings: Timings
        /// Absent on the wire when empty.
        var upgrades: [VocabularyUpgrade]?
    }

    private var fields: Fields {
        Fields(prompt: prompt, intent: intent, terms: terms, fidelity: fidelity, profile: profile, timings: timings,
               upgrades: upgrades.isEmpty ? nil : upgrades)
    }

    public init(from decoder: Decoder) throws {
        let raw = try JSONValue(from: decoder)
        let f = try raw.decode(Fields.self)
        self.init(prompt: f.prompt, intent: f.intent, terms: f.terms, fidelity: f.fidelity, profile: f.profile, timings: f.timings,
                  upgrades: f.upgrades ?? [])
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
            && a.profile == b.profile && a.timings == b.timings && (a.upgrades ?? []) == (b.upgrades ?? []) }
    }

    // Two prompts with the same content are equal whether or not they came over the wire.
    public static func == (a: CompiledPrompt, b: CompiledPrompt) -> Bool { same(a.fields)(b.fields) }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(prompt)
        hasher.combine(profile)
    }
}

/// `prompt.suggest`'s result (`PromptSuggestion` in rpc.ts): what the coach offers for a prompt the user is typing.
/// `worth` false means the typed prompt is already good, or too unclear to improve: show nothing.
public struct PromptSuggestion: Codable, Sendable, Hashable {
    public var worth: Bool
    /// The optimised prompt to swap in.
    public var prompt: String
    /// Lay wording in what they typed that the prompt says in the field's terms.
    public var upgrades: [VocabularyUpgrade]
    /// At most 70 characters: what changes ("Names the layout shift and adds a done-when check").
    public var gist: String
    public var timings: Timings

    public init(worth: Bool, prompt: String, upgrades: [VocabularyUpgrade] = [], gist: String, timings: Timings) {
        self.worth = worth
        self.prompt = prompt
        self.upgrades = upgrades
        self.gist = gist
        self.timings = timings
    }

    private enum Keys: String, CodingKey { case kind, worth, prompt, upgrades, gist, timings }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if let kind = try c.decodeIfPresent(String.self, forKey: .kind), kind != "suggestion" {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "expected a suggestion, got \(kind)")
        }
        worth = try c.decode(Bool.self, forKey: .worth)
        prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        // A malformed upgrade list costs the marks, not the suggestion.
        upgrades = (try? c.decodeIfPresent([VocabularyUpgrade].self, forKey: .upgrades)) ?? []
        gist = try c.decodeIfPresent(String.self, forKey: .gist) ?? ""
        timings = try c.decodeIfPresent(Timings.self, forKey: .timings) ?? Timings(totalMs: 0)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode("suggestion", forKey: .kind)
        try c.encode(worth, forKey: .worth)
        try c.encode(prompt, forKey: .prompt)
        try c.encode(upgrades, forKey: .upgrades)
        try c.encode(gist, forKey: .gist)
        try c.encode(timings, forKey: .timings)
    }

    /// Something to show: worth it, and a prompt that isn't empty.
    public var offers: Bool { worth && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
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
    /// Prompt preferences per agent (the Agents page). Missing agents use Sotto's defaults.
    public var agents: [AgentKind: AgentPrefs]
    /// "upgrade": prompts use the field's precise vocabulary and record each replacement; "keep": the speaker's
    /// wording. Older engines don't send it: the default.
    public var vocabulary: Vocabulary
    /// Project memory: the daemon keeps each project's recent asks locally and joins what came of them.
    /// Off stops recording and leaves memory out of the pack. Older engines don't send it: on.
    public var memory: Bool

    public init(compileModel: String, providerOrder: [ProviderKind], learn: Bool, defaultTarget: Target,
                readSessions: Bool, readGitHub: Bool, agents: [AgentKind: AgentPrefs] = [:],
                vocabulary: Vocabulary = .upgrade, memory: Bool = true) {
        self.compileModel = compileModel
        self.providerOrder = providerOrder
        self.learn = learn
        self.defaultTarget = defaultTarget
        self.readSessions = readSessions
        self.readGitHub = readGitHub
        self.agents = agents
        self.vocabulary = vocabulary
        self.memory = memory
    }

    /// The preferences for `agent`, defaults filled in.
    public func prefs(_ agent: AgentKind) -> AgentPrefs { agents[agent] ?? AgentPrefs() }

    private enum Keys: String, CodingKey { case compileModel, providerOrder, learn, vocabulary, defaultTarget, readSessions, readGitHub, agents, memory }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        compileModel = try c.decode(String.self, forKey: .compileModel)
        providerOrder = try c.decode([ProviderKind].self, forKey: .providerOrder)
        learn = try c.decode(Bool.self, forKey: .learn)
        vocabulary = try c.decodeIfPresent(Vocabulary.self, forKey: .vocabulary) ?? .upgrade
        defaultTarget = try c.decode(Target.self, forKey: .defaultTarget)
        readSessions = try c.decode(Bool.self, forKey: .readSessions)
        readGitHub = try c.decode(Bool.self, forKey: .readGitHub)
        memory = try c.decodeIfPresent(Bool.self, forKey: .memory) ?? true
        // Keyed by the agent's wire name; agents this build doesn't know are kept, so saving doesn't drop them.
        let raw = try c.decodeIfPresent([String: AgentPrefs].self, forKey: .agents) ?? [:]
        agents = Dictionary(uniqueKeysWithValues: raw.map { k, v in (AgentKind(rawValue: k), v) })
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(compileModel, forKey: .compileModel)
        try c.encode(providerOrder, forKey: .providerOrder)
        try c.encode(learn, forKey: .learn)
        try c.encode(vocabulary, forKey: .vocabulary)
        try c.encode(defaultTarget, forKey: .defaultTarget)
        try c.encode(readSessions, forKey: .readSessions)
        try c.encode(readGitHub, forKey: .readGitHub)
        try c.encode(memory, forKey: .memory)
        if !agents.isEmpty {
            try c.encode(Dictionary(uniqueKeysWithValues: agents.map { ($0.key.rawValue, $0.value) }), forKey: .agents)
        }
    }
}

/// How the user wants prompts for one agent (`AgentPrefs` in compile.ts). Absent fields mean on, and no model.
public struct AgentPrefs: Codable, Sendable, Hashable {
    public var askQuestion: Bool?
    public var doneWhen: Bool?
    public var keepVerbatim: Bool?
    /// The model the agent runs, e.g. "claude-opus-5-5". Overrides `Target.model`.
    public var model: String?

    public init(askQuestion: Bool? = nil, doneWhen: Bool? = nil, keepVerbatim: Bool? = nil, model: String? = nil) {
        self.askQuestion = askQuestion
        self.doneWhen = doneWhen
        self.keepVerbatim = keepVerbatim
        self.model = model
    }
}

/// One agent's change in a `config.set` patch. A set field is sent; `.reset` sends null, so the daemon drops
/// the field back to its default; anything else is left out and kept.
public struct AgentPrefsPatch: Encodable, Sendable, Hashable {
    public enum Change<V: Encodable & Sendable & Hashable>: Sendable, Hashable {
        case set(V)
        case reset
    }

    public var askQuestion: Change<Bool>?
    public var doneWhen: Change<Bool>?
    public var keepVerbatim: Change<Bool>?
    public var model: Change<String>?

    public init(askQuestion: Change<Bool>? = nil, doneWhen: Change<Bool>? = nil, keepVerbatim: Change<Bool>? = nil,
                model: Change<String>? = nil) {
        self.askQuestion = askQuestion
        self.doneWhen = doneWhen
        self.keepVerbatim = keepVerbatim
        self.model = model
    }

    private enum Keys: String, CodingKey { case askQuestion, doneWhen, keepVerbatim, model }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        func put<V>(_ change: Change<V>?, _ key: Keys) throws {
            switch change {
            case .set(let v): try c.encode(v, forKey: key)
            case .reset: try c.encodeNil(forKey: key)
            case nil: break
            }
        }
        try put(askQuestion, .askQuestion)
        try put(doneWhen, .doneWhen)
        try put(keepVerbatim, .keepVerbatim)
        try put(model, .model)
    }
}

/// `Partial<SottoConfig>` for `config.set`: only the fields that are set are sent.
public struct SottoConfigPatch: Encodable, Sendable, Hashable {
    public var compileModel: String?
    public var providerOrder: [ProviderKind]?
    public var learn: Bool?
    public var defaultTarget: Target?
    public var readSessions: Bool?
    public var readGitHub: Bool?
    /// Merged per agent by the daemon.
    public var agents: [AgentKind: AgentPrefsPatch]?
    public var vocabulary: Vocabulary?
    public var memory: Bool?

    public init(compileModel: String? = nil, providerOrder: [ProviderKind]? = nil, learn: Bool? = nil,
                defaultTarget: Target? = nil, readSessions: Bool? = nil, readGitHub: Bool? = nil,
                agents: [AgentKind: AgentPrefsPatch]? = nil, vocabulary: Vocabulary? = nil, memory: Bool? = nil) {
        self.compileModel = compileModel
        self.providerOrder = providerOrder
        self.learn = learn
        self.defaultTarget = defaultTarget
        self.readSessions = readSessions
        self.readGitHub = readGitHub
        self.agents = agents
        self.vocabulary = vocabulary
        self.memory = memory
    }

    private enum Keys: String, CodingKey { case compileModel, providerOrder, learn, vocabulary, defaultTarget, readSessions, readGitHub, agents, memory }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encodeIfPresent(compileModel, forKey: .compileModel)
        try c.encodeIfPresent(providerOrder, forKey: .providerOrder)
        try c.encodeIfPresent(learn, forKey: .learn)
        try c.encodeIfPresent(vocabulary, forKey: .vocabulary)
        try c.encodeIfPresent(defaultTarget, forKey: .defaultTarget)
        try c.encodeIfPresent(readSessions, forKey: .readSessions)
        try c.encodeIfPresent(readGitHub, forKey: .readGitHub)
        try c.encodeIfPresent(memory, forKey: .memory)
        try c.encodeIfPresent(agents.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.rawValue, $0.value) }) }, forKey: .agents)
    }
}

/// A word of the user's own (a name, a project word): its spelling is never changed.
public struct UserTerm: Codable, Sendable, Hashable {
    public var term: String
    public var definition: String?

    public init(term: String, definition: String? = nil) {
        self.term = term
        self.definition = definition
    }
}

/// A built-in lexicon entry as the Lexicon page shows it (`LexiconTermInfo` in rpc.ts).
public struct LexiconTermInfo: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var term: String
    public var field: String
    public var definition: String
    /// The decision the term commits the agent to.
    public var settles: String

    public init(id: String, term: String, field: String, definition: String, settles: String) {
        self.id = id
        self.term = term
        self.field = field
        self.definition = definition
        self.settles = settles
    }
}

/// `account.usage`'s result: what compiles prompts, and for Sotto Cloud this week's numbers.
public struct AccountUsage: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable {
        case cloud
        case ownKey = "own-key"
        case local
    }

    public var kind: Kind
    public var compilesUsed: Int?
    /// Absent on Pro: unlimited.
    public var compilesLimit: Int?
    public var transcriptionsUsed: Int?
    public var transcriptionsLimit: Int?
    /// ISO 8601 time the weekly counts reset.
    public var resetsAt: String?

    public init(kind: Kind, compilesUsed: Int? = nil, compilesLimit: Int? = nil, transcriptionsUsed: Int? = nil,
                transcriptionsLimit: Int? = nil, resetsAt: String? = nil) {
        self.kind = kind
        self.compilesUsed = compilesUsed
        self.compilesLimit = compilesLimit
        self.transcriptionsUsed = transcriptionsUsed
        self.transcriptionsLimit = transcriptionsLimit
        self.resetsAt = resetsAt
    }

    /// When the counts reset, parsed from `resetsAt` (with or without fractional seconds).
    public var resetDate: Date? {
        guard let resetsAt else { return nil }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: resetsAt) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: resetsAt)
    }
}
