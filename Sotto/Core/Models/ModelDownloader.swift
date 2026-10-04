import Foundation
import CryptoKit
import Observation

/// Downloads a tier's model files into Application Support. Resumable (HTTP Range on a `.part`
/// file), SHA-256 verified while streaming, and observable for progress UI.
@MainActor @Observable
final class ModelDownloader {
    enum Phase: Equatable {
        case idle
        case downloading
        case verifying
        case finished
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var tier: ModelTier?
    private(set) var bytesDone: Int64 = 0
    private(set) var bytesTotal: Int64 = 0
    private(set) var bytesPerSecond: Double = 0

    var progress: Double { bytesTotal > 0 ? min(1, Double(bytesDone) / Double(bytesTotal)) : 0 }
    var isActive: Bool { phase == .downloading || phase == .verifying }

    var etaText: String? {
        guard phase == .downloading, bytesPerSecond > 1 else { return nil }
        let seconds = Double(bytesTotal - bytesDone) / bytesPerSecond
        if seconds < 60 { return "Less than a minute left" }
        let f = DateComponentsFormatter()
        f.allowedUnits = seconds > 3600 ? [.hour, .minute] : [.minute]
        f.unitsStyle = .full
        return "About \(f.string(from: seconds) ?? "") left"
    }

    private var task: Task<Void, Never>?
    var onFinished: ((ModelTier) -> Void)?

    func start(_ tier: ModelTier) {
        if self.tier == tier, isActive { return }
        cancel()
        self.tier = tier
        bytesTotal = tier.totalBytes
        bytesDone = tier.files.filter(ModelCatalog.isInstalled).reduce(0) { $0 + $1.bytes }
        phase = .downloading
        task = Task { [weak self] in
            guard let self else { return }
            do {
                for file in tier.files where !ModelCatalog.isInstalled(file) {
                    try await self.fetch(file)
                }
                self.phase = .finished
                self.onFinished?(tier)
            } catch is CancellationError {
                self.phase = .idle
            } catch {
                self.phase = .failed(Self.describe(error))
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        if isActive { phase = .idle }
    }

    func retry() { if let tier { start(tier) } }

    private func fetch(_ file: ModelFile) async throws {
        let dest = ModelCatalog.localURL(file)
        let part = dest.appendingPathExtension("part")
        let baseline = bytesDone
        let fetcher = FileFetcher(url: file.url, part: part, expectedBytes: file.bytes) { [weak self] written, speed in
            Task { @MainActor in
                guard let self, self.phase == .downloading else { return }
                self.bytesDone = baseline + written
                if speed > 0 { self.bytesPerSecond = self.bytesPerSecond == 0 ? speed : self.bytesPerSecond * 0.7 + speed * 0.3 }
            }
        }
        let digest = try await withTaskCancellationHandler {
            try await fetcher.run()
        } onCancel: {
            fetcher.cancel()
        }
        bytesDone = baseline + file.bytes
        phase = .verifying
        guard digest == file.sha256 else {
            try? FileManager.default.removeItem(at: part)
            throw DownloadError.checksum
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.moveItem(at: part, to: dest)
        phase = .downloading
    }

    enum DownloadError: Error { case http(Int), checksum }

    private static func describe(_ error: Error) -> String {
        switch error {
        case DownloadError.checksum: return "The download got corrupted. Try again."
        case DownloadError.http(let code): return "The model server answered \(code). Try again in a moment."
        case let e as URLError where e.code == .notConnectedToInternet: return "You're offline. Reconnect to finish downloading."
        default: return error.localizedDescription
        }
    }
}

/// Streams one URL into a `.part` file on a background queue, resuming with HTTP Range and hashing
/// as it goes. Returns the hex SHA-256 of the complete file.
private final class FileFetcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let url: URL
    private let part: URL
    private let expectedBytes: Int64
    private let onProgress: (Int64, Double) -> Void
    private let queue = OperationQueue()
    private var session: URLSession?
    private var writer: FileHandle?
    private var hasher = SHA256()
    private var written: Int64 = 0
    private var windowStart = Date()
    private var windowBytes: Int64 = 0
    private var continuation: CheckedContinuation<String, Error>?

    init(url: URL, part: URL, expectedBytes: Int64, onProgress: @escaping (Int64, Double) -> Void) {
        self.url = url
        self.part = part
        self.expectedBytes = expectedBytes
        self.onProgress = onProgress
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
    }

    func run() async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            queue.addOperation { self.begin(cont) }
        }
    }

    func cancel() {
        queue.addOperation { self.finish(.failure(CancellationError())) }
    }

    private func begin(_ cont: CheckedContinuation<String, Error>) {
        continuation = cont
        let fm = FileManager.default
        if !fm.fileExists(atPath: part.path) { fm.createFile(atPath: part.path, contents: nil) }
        // Hash what we already have so a resumed download is still fully verified.
        if let reader = try? FileHandle(forReadingFrom: part) {
            while let chunk = try? reader.read(upToCount: 8 << 20), !chunk.isEmpty {
                hasher.update(data: chunk)
                written += Int64(chunk.count)
            }
            try? reader.close()
        }
        if written > expectedBytes {
            try? fm.removeItem(at: part); fm.createFile(atPath: part.path, contents: nil)
            hasher = SHA256(); written = 0
        }
        onProgress(written, 0)
        if written == expectedBytes { return finish(.success(digest())) }

        do {
            writer = try FileHandle(forWritingTo: part)
            try writer?.seekToEnd()
        } catch { return finish(.failure(error)) }

        var request = URLRequest(url: url)
        if written > 0 { request.setValue("bytes=\(written)-", forHTTPHeaderField: "Range") }
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        session?.dataTask(with: request).resume()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, [200, 206].contains(http.statusCode) else {
            completionHandler(.cancel)
            return finish(.failure(ModelDownloader.DownloadError.http((response as? HTTPURLResponse)?.statusCode ?? 0)))
        }
        if http.statusCode == 200, written > 0 {
            // Server ignored our Range header: start the file over.
            try? writer?.truncate(atOffset: 0)
            hasher = SHA256(); written = 0
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do { try writer?.write(contentsOf: data) } catch {
            dataTask.cancel(); return finish(.failure(error))
        }
        hasher.update(data: data)
        written += Int64(data.count)
        windowBytes += Int64(data.count)
        let elapsed = Date().timeIntervalSince(windowStart)
        if elapsed > 0.5 {
            onProgress(written, Double(windowBytes) / elapsed)
            windowStart = Date(); windowBytes = 0
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { return finish(.failure(error)) }
        finish(.success(digest()))
    }

    private func digest() -> String { hasher.finalize().map { String(format: "%02x", $0) }.joined() }

    private func finish(_ result: Result<String, Error>) {
        guard let cont = continuation else { return }
        continuation = nil
        try? writer?.close(); writer = nil
        session?.invalidateAndCancel(); session = nil
        cont.resume(with: result)
    }
}
