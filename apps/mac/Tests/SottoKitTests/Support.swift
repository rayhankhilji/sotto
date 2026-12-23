import Foundation
@testable import SottoKit

/// An in-memory daemon. Tests script how it answers each request; every launch is recorded.
final class FakeDaemon: @unchecked Sendable {
    struct Request: Sendable {
        let id: Int
        let method: String
        let params: JSONValue
    }

    enum Reply: Sendable {
        case result(JSONValue)
        case error(Int, String)
        case notify(String, JSONValue)
        case exit(Int32)
        case raw(String)
    }

    private let lock = NSLock()
    private var continuation: AsyncStream<TransportEvent>.Continuation?
    private var _requests: [Request] = []
    private var _launches = 0
    private var _launchError: Error?
    /// Decides the replies to a request. Return [] to leave it unanswered (answer later with `send`).
    var handler: @Sendable (Request, Int) -> [Reply] = { request, _ in FakeDaemon.standard(request) }

    var requests: [Request] { lock.withLock { _requests } }
    var launches: Int { lock.withLock { _launches } }

    func failLaunches(with error: Error?) { lock.withLock { _launchError = error } }

    func transport() throws -> any DaemonTransport {
        if let e = lock.withLock({ _launchError }) { throw e }
        return Transport(daemon: self)
    }

    static func standard(_ r: Request) -> [Reply] {
        switch r.method {
        case "sotto.hello": [.result(["version": "1.2.3", "protocol": 1])]
        case "config.setSecrets": [.result(["ok": true])]
        default: [.error(-32601, "Method not found: \(r.method)")]
        }
    }

    func send(_ reply: Reply, to id: Int? = nil) {
        let c = lock.withLock { continuation }
        switch reply {
        case .result(let v):
            c?.yield(.line(Self.line(["jsonrpc": "2.0", "id": .number(Double(id ?? 0)), "result": v])))
        case .error(let code, let message):
            c?.yield(.line(Self.line(["jsonrpc": "2.0", "id": .number(Double(id ?? 0)),
                                      "error": ["code": .number(Double(code)), "message": .string(message)]])))
        case .notify(let method, let params):
            c?.yield(.line(Self.line(["jsonrpc": "2.0", "method": .string(method), "params": params])))
        case .exit(let code):
            lock.withLock { continuation = nil }
            c?.yield(.exit(status: code, stderr: "boom"))
            c?.finish()
        case .raw(let s):
            c?.yield(.line(s))
        }
    }

    /// Waits (up to 2 s) for the n-th request with this method.
    func waitFor(_ method: String, count: Int = 1) async throws -> Request {
        for _ in 0..<400 {
            let matching = requests.filter { $0.method == method }
            if matching.count >= count { return matching[count - 1] }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw FakeError.timedOut(method)
    }

    private static func line(_ o: [String: JSONValue]) -> String {
        String(decoding: try! JSONEncoder().encode(JSONValue.object(o)), as: UTF8.self)
    }

    fileprivate func started(_ c: AsyncStream<TransportEvent>.Continuation) {
        lock.withLock {
            continuation = c
            _launches += 1
        }
    }

    fileprivate func received(_ line: String) {
        guard let v = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)), let id = v["id"]?.intValue,
              let method = v["method"]?.stringValue else { return }
        let r = Request(id: id, method: method, params: v["params"] ?? .null)
        let launch = lock.withLock { () -> Int in
            _requests.append(r)
            return _launches
        }
        for reply in handler(r, launch) { send(reply, to: id) }
    }

    fileprivate func stopped() {
        send(.exit(0))
    }

    private struct Transport: DaemonTransport {
        let daemon: FakeDaemon
        func start() throws -> AsyncStream<TransportEvent> {
            let (stream, c) = AsyncStream<TransportEvent>.makeStream()
            daemon.started(c)
            return stream
        }
        func send(_ line: String) throws { daemon.received(line) }
        func stop() { daemon.stopped() }
    }
}

enum FakeError: Error { case timedOut(String) }

enum Fixtures {
    static let promptJSON = """
    {
      "kind": "prompt",
      "prompt": "<task>Make the hallway light reach a wall the sun never touches. Use global illumination, baked.</task>",
      "intent": {
        "outcome": "Bounce light into the hallway in the three.js scene.",
        "specifics": ["a wall the sun never touches"],
        "constraints": ["keep 60 fps"],
        "avoid": ["a scientific dashboard look"],
        "doneWhen": ["the far wall is lit"],
        "keep": [],
        "suggestions": ["bake a lightmap"],
        "scope": "normal"
      },
      "terms": [
        {"term": "global illumination", "entryId": "graphics/global-illumination", "replaces": "light bouncing",
         "settles": "Light bounces off surfaces, baked rather than computed per frame.", "gloss": "Light that bounces."}
      ],
      "fidelity": {"specificsPreserved": true, "untracedClaims": [], "ungroundedTerms": []},
      "profile": "claude/xml@1",
      "timings": {"totalMs": 1840, "llmMs": 1700}
    }
    """

    static let questionJSON = """
    {
      "kind": "question",
      "id": "q1",
      "question": "Should the light move with the sun?",
      "options": ["Baked, fixed sun", "Realtime, moving sun"],
      "why": "Baked is cheap; realtime needs a different pipeline.",
      "timings": {"totalMs": 900}
    }
    """

    static var prompt: CompiledPrompt {
        guard case .prompt(let p) = try! JSONDecoder().decode(CompileResult.self, from: Data(promptJSON.utf8)) else { fatalError() }
        return p
    }

    static var question: ClarifyingQuestion {
        guard case .question(let q) = try! JSONDecoder().decode(CompileResult.self, from: Data(questionJSON.utf8)) else { fatalError() }
        return q
    }

    static var context: ContextPack {
        // A fixture written above; decoding it is part of what the tests check.
        try! JSONDecoder().decode(ContextPack.self, from: Data(contextJSON.utf8))
    }

    static let contextJSON = """
    {"gatheredAt": "2026-12-15T10:00:00Z",
     "repo": {"root": "/Users/a/game", "name": "game", "branch": "main", "stack": ["three.js", "vite"], "tree": ["src/"],
              "recentCommits": [], "dirty": [], "futureField": {"x": 1}},
     "app": {"bundleId": "com.mitchellh.ghostty", "name": "Ghostty", "agent": "claude-code"},
     "somethingNew": [1, 2, 3]}
    """
}
