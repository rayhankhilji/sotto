import Foundation

/// Newline-delimited JSON-RPC 2.0 framing, as specified in rpc.ts: one object per line, UTF-8.
public enum JSONRPC {
    public struct ErrorObject: Codable, Sendable, Hashable, Error {
        public var code: Int
        public var message: String
        public var data: JSONValue?

        public init(code: Int, message: String, data: JSONValue? = nil) {
            self.code = code
            self.message = message
            self.data = data
        }

        public static let methodNotFound = -32601
    }

    /// Something the daemon wrote on stdout.
    public enum Incoming: Sendable, Equatable {
        case response(id: Int, result: Result<JSONValue, ErrorObject>)
        case notification(method: String, params: JSONValue?)
        /// A line that is not a JSON-RPC message we can act on. Never fatal: the daemon may print noise.
        case invalid(String)
    }

    public static func encodeRequest<P: Encodable>(id: Int, method: String, params: P) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(RequestEnvelope(id: id, method: method, params: params))
        // JSONEncoder never emits raw newlines (they are escaped inside strings), so one line per message holds.
        return String(decoding: data, as: UTF8.self)
    }

    public static func decode(line: String) -> Incoming {
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)), case .object(let o) = value else {
            return .invalid(line)
        }
        if let method = o["method"]?.stringValue, o["id"] == nil || o["id"] == .null {
            return .notification(method: method, params: o["params"])
        }
        guard let id = o["id"]?.intValue else { return .invalid(line) }
        if let error = o["error"], let e = try? error.decode(ErrorObject.self) {
            return .response(id: id, result: .failure(e))
        }
        if let result = o["result"] {
            return .response(id: id, result: .success(result))
        }
        // `result: undefined` serialises to a missing key; treat it as null, which is what the sender meant.
        if o.keys.contains("id"), o["error"] == nil {
            return .response(id: id, result: .success(.null))
        }
        return .invalid(line)
    }
}

private struct RequestEnvelope<P: Encodable>: Encodable {
    var jsonrpc = "2.0"
    let id: Int
    let method: String
    let params: P
}

/// Splits a byte stream into lines. Handles chunks that end mid-line and mid-UTF-8 sequence.
public struct LineSplitter: Sendable {
    private var buffer = Data()

    public init() {}

    public mutating func feed(_ chunk: Data) -> [String] {
        buffer.append(chunk)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            var line = buffer[buffer.startIndex..<newline]
            if line.last == UInt8(ascii: "\r") { line = line.dropLast() }
            buffer = Data(buffer[buffer.index(after: newline)...])
            if !line.isEmpty { lines.append(String(decoding: line, as: UTF8.self)) }
        }
        return lines
    }

    /// Whatever is left when the stream ends without a trailing newline.
    public mutating func flush() -> String? {
        defer { buffer = Data() }
        guard !buffer.isEmpty else { return nil }
        return String(decoding: buffer, as: UTF8.self)
    }
}
