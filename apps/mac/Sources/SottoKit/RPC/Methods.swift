import Foundation

/// One daemon method: its wire name and typed params/result, mirroring `DaemonMethods` in rpc.ts.
public protocol RPCMethod {
    associatedtype Params: Encodable & Sendable
    associatedtype Result: Decodable & Sendable
    static var name: String { get }
}

/// `Record<string, never>`: encodes as `{}`.
public struct NoParams: Codable, Sendable, Hashable {
    public init() {}
}

public enum RPC {
    public enum Hello: RPCMethod {
        public static let name = "sotto.hello"
        public struct Params: Codable, Sendable { public var client: String; public var version: String }
        public struct Result: Codable, Sendable { public var version: String; public var `protocol`: Int }
    }

    public enum ContextGather: RPCMethod {
        public static let name = "context.gather"
        public struct Params: Codable, Sendable, Equatable {
            public var cwd: String?
            public var app: AppContext?
            /// The frontmost editor window's title, which names its workspace.
            public var windowTitle: String?
            /// The focused browser tab.
            public var page: BrowserPage?
            /// A root path or name the user picked: overrides the engine's own pick.
            public var project: String?
            /// The catalog harness the words are for, so the engine reads that harness's model into `pack.model`.
            public var harness: String?

            public init(cwd: String?, app: AppContext?, windowTitle: String? = nil, page: BrowserPage? = nil, project: String? = nil,
                        harness: String? = nil) {
                self.cwd = cwd
                self.app = app
                self.windowTitle = windowTitle
                self.page = page
                self.project = project
                self.harness = harness
            }

            /// What a key-down's situation asks for, with the user's earlier pick for the same place.
            public init(_ situation: Situation, project: String? = nil) {
                self.init(cwd: situation.cwd, app: situation.app, windowTitle: situation.windowTitle, page: situation.page, project: project,
                          harness: situation.warmTarget.flatMap { TargetCatalog.entry(id: $0.harnessId)?.id })
            }
        }
        public typealias Result = ContextPack
    }

    public enum CompileRun: RPCMethod {
        public static let name = "compile.run"
        /// `CompileRequest & { requestId }`, flattened on the wire.
        public struct Params: Encodable, Sendable {
            public var request: CompileRequest
            public var requestId: String
            public init(request: CompileRequest, requestId: String) { self.request = request; self.requestId = requestId }
            private enum Keys: String, CodingKey { case requestId }
            public func encode(to encoder: Encoder) throws {
                try request.encode(to: encoder)
                var c = encoder.container(keyedBy: Keys.self)
                try c.encode(requestId, forKey: .requestId)
            }
        }
        public typealias Result = CompileResult
    }

    /// The prompt coach: the text the user is typing into an agent's input, rewritten as the prompt an expert
    /// would send, with `worth` saying whether it's worth offering. Streams `compile.partial` under the same
    /// `requestId`, and `compile.cancel` stops it.
    public enum PromptSuggest: RPCMethod {
        public static let name = "prompt.suggest"
        public struct Params: Encodable, Sendable, Equatable {
            public var requestId: String
            public var text: String
            public var target: Target
            public var context: ContextPack

            public init(requestId: String, text: String, target: Target, context: ContextPack) {
                self.requestId = requestId
                self.text = text
                self.target = target
                self.context = context
            }
        }
        public typealias Result = PromptSuggestion
    }

    public enum CompileCancel: RPCMethod {
        public static let name = "compile.cancel"
        public struct Params: Codable, Sendable { public var requestId: String }
        public struct Result: Codable, Sendable { public var cancelled: Bool }
    }

    public enum CompileRetarget: RPCMethod {
        public static let name = "compile.retarget"
        public struct Params: Codable, Sendable {
            public var requestId: String
            public var target: Target
            public var restore: RetargetRestore?
        }
        public typealias Result = CompileResult
    }

    public enum TranscribeRun: RPCMethod {
        public static let name = "transcribe.run"
        public struct Params: Codable, Sendable {
            public var audioBase64: String
            public var mimeType: String
            public var provider: ProviderKind?
            public var prompt: String?
            public var language: String?
            public init(audioBase64: String, mimeType: String, provider: ProviderKind? = nil, prompt: String? = nil, language: String? = nil) {
                self.audioBase64 = audioBase64
                self.mimeType = mimeType
                self.provider = provider
                self.prompt = prompt
                self.language = language
            }
        }
        public struct Result: Codable, Sendable { public var text: String; public var ms: Double }
    }

    /// Key-down: open the connection to the provider the next compile will use, so TLS and DNS are paid while
    /// the user talks. Never sends a prompt.
    public enum ProviderWarm: RPCMethod {
        public static let name = "provider.warm"
        public struct Params: Codable, Sendable {
            public var target: Target?
            public init(target: Target?) { self.target = target }
        }
        public struct Result: Codable, Sendable { public var warmed: Bool; public var ms: Double }
    }

    public enum ProvidersList: RPCMethod {
        public static let name = "providers.list"
        public typealias Params = NoParams
        public typealias Result = [ProviderInfo]
    }

    public enum ProvidersDetectLocal: RPCMethod {
        public static let name = "providers.detectLocal"
        public typealias Params = NoParams
        public typealias Result = [ProviderInfo]
    }

    public enum ProvidersTest: RPCMethod {
        public static let name = "providers.test"
        public struct Params: Codable, Sendable { public var kind: ProviderKind; public var model: String }
        public struct Result: Codable, Sendable { public var ok: Bool; public var ms: Double; public var error: String? }
    }

    public enum ConfigSetSecrets: RPCMethod {
        public static let name = "config.setSecrets"
        public struct Params: Encodable, Sendable {
            public var secrets: [ProviderKind: String]
            private enum Keys: String, CodingKey { case secrets }
            public func encode(to encoder: Encoder) throws {
                // Keyed by the provider's wire name, not Swift's array-of-pairs encoding for enum keys.
                var c = encoder.container(keyedBy: Keys.self)
                try c.encode(Dictionary(uniqueKeysWithValues: secrets.map { ($0.key.rawValue, $0.value) }), forKey: .secrets)
            }
        }
        public struct Result: Codable, Sendable { public var ok: Bool }
    }

    public enum ConfigGet: RPCMethod {
        public static let name = "config.get"
        public typealias Params = NoParams
        public typealias Result = SottoConfig
    }

    public enum ConfigSet: RPCMethod {
        public static let name = "config.set"
        public struct Params: Encodable, Sendable { public var patch: SottoConfigPatch }
        public typealias Result = SottoConfig
    }

    /// The Lexicon page: built-in terms a page at a time, every field's count, the user's own terms, and with
    /// `cwd` names from that repo to suggest. Suggestions are never saved by the daemon.
    public enum LexiconList: RPCMethod {
        public static let name = "lexicon.list"
        public struct Params: Codable, Sendable, Hashable {
            public var field: String?
            public var query: String?
            public var offset: Int?
            public var limit: Int?
            public var cwd: String?
            public init(field: String? = nil, query: String? = nil, offset: Int? = nil, limit: Int? = nil, cwd: String? = nil) {
                self.field = field
                self.query = query
                self.offset = offset
                self.limit = limit
                self.cwd = cwd
            }
        }
        public struct Field: Codable, Sendable, Hashable {
            public var field: String
            public var title: String
            public var count: Int
            public init(field: String, title: String, count: Int) { self.field = field; self.title = title; self.count = count }
        }
        public struct Result: Codable, Sendable, Hashable {
            public var fields: [Field]
            public var entries: [LexiconTermInfo]
            /// Entries matching field and query, before paging.
            public var total: Int
            public var user: [UserTerm]
            public var suggestions: [String]?
            public init(fields: [Field], entries: [LexiconTermInfo], total: Int, user: [UserTerm], suggestions: [String]? = nil) {
                self.fields = fields
                self.entries = entries
                self.total = total
                self.user = user
                self.suggestions = suggestions
            }
        }
    }

    /// Replaces the user's own terms; the daemon trims and dedupes them and returns what it saved.
    public enum LexiconSetUserTerms: RPCMethod {
        public static let name = "lexicon.setUserTerms"
        public struct Params: Codable, Sendable { public var terms: [UserTerm] }
        public struct Result: Codable, Sendable { public var terms: [UserTerm] }
    }

    public enum AccountUsageGet: RPCMethod {
        public static let name = "account.usage"
        public typealias Params = NoParams
        public typealias Result = AccountUsage
    }

    /// What the agents on this Mac used over `days`, built from `usage.summary` and `usage.limits`
    /// (apps/usage/RPC.md). A daemon that doesn't serve it answers method-not-found.
    public enum UsageReport: RPCMethod {
        public static let name = "usage.report"
        public struct Params: Codable, Sendable { public var days: Int }
        public typealias Result = TokenUsage.Report
    }

    /// Whether Claude Code's status line runs through Sotto (`usage.statusline.*`).
    public enum StatusLineStatus: RPCMethod {
        public static let name = "usage.statusline.status"
        public typealias Params = NoParams
        public typealias Result = ClaudeStatusLine
    }

    /// Routes Claude Code's status line through Sotto: the engine edits its settings.json atomically, keeps a
    /// backup, and chains to the user's own command.
    public enum StatusLineInstall: RPCMethod {
        public static let name = "usage.statusline.install"
        public typealias Params = NoParams
        public typealias Result = ClaudeStatusLine
    }

    /// Puts the user's own status line back exactly; one they changed since is left alone.
    public enum StatusLineUninstall: RPCMethod {
        public static let name = "usage.statusline.uninstall"
        public typealias Params = NoParams
        public typealias Result = ClaudeStatusLine
    }
}

/// Daemon → app notifications (`DaemonNotifications` in rpc.ts).
public enum DaemonNotification: Sendable, Equatable {
    case compileProgress(requestId: String, stage: CompileStage, detail: String?)
    /// The prompt rendered so far while the model's reply streams in (`compile.partial`): at most one every 80 ms,
    /// never after the `compile.run` result, which replaces it (and may differ, or be a question).
    case compilePartial(requestId: String, prompt: String)
    /// The engine read new usage (`usage.changed`); `generation` only ever grows.
    case usageChanged(generation: Int)
    /// A notification this build does not know. Kept so newer daemons don't break older apps.
    case unknown(method: String)

    static func parse(method: String, params: JSONValue?) -> DaemonNotification? {
        switch method {
        case "compile.progress":
            struct P: Decodable { var requestId: String; var stage: CompileStage; var detail: String? }
            guard let params, let p = try? params.decode(P.self) else { return nil }
            return .compileProgress(requestId: p.requestId, stage: p.stage, detail: p.detail)
        case "compile.partial":
            struct P: Decodable { var requestId: String; var prompt: String }
            guard let params, let p = try? params.decode(P.self) else { return nil }
            return .compilePartial(requestId: p.requestId, prompt: p.prompt)
        case "usage.changed":
            struct P: Decodable { var generation: Int }
            // The generation is advisory: a refresh is right even if it's missing or shaped differently.
            let p = params.flatMap { try? $0.decode(P.self) }
            return .usageChanged(generation: p?.generation ?? 0)
        default:
            return .unknown(method: method)
        }
    }
}
