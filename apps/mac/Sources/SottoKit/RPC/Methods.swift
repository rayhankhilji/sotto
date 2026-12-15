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
        public struct Params: Codable, Sendable {
            public var cwd: String?
            public var app: AppContext?
            public init(cwd: String?, app: AppContext?) { self.cwd = cwd; self.app = app }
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
        public struct Params: Codable, Sendable { public var patch: SottoConfigPatch }
        public typealias Result = SottoConfig
    }
}

/// Daemon → app notifications (`DaemonNotifications` in rpc.ts).
public enum DaemonNotification: Sendable, Equatable {
    case compileProgress(requestId: String, stage: CompileStage, detail: String?)
    /// A notification this build does not know. Kept so newer daemons don't break older apps.
    case unknown(method: String)

    static func parse(method: String, params: JSONValue?) -> DaemonNotification? {
        switch method {
        case "compile.progress":
            struct P: Decodable { var requestId: String; var stage: CompileStage; var detail: String? }
            guard let params, let p = try? params.decode(P.self) else { return nil }
            return .compileProgress(requestId: p.requestId, stage: p.stage, detail: p.detail)
        default:
            return .unknown(method: method)
        }
    }
}
