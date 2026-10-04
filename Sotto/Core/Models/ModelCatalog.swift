import Foundation

/// One downloadable file (a whisper or GGUF model).
struct ModelFile: Hashable, Codable {
    let fileName: String
    let url: URL
    let bytes: Int64
    let sha256: String
}

/// A bundle of speech + language model the user picks during onboarding.
struct ModelTier: Identifiable, Hashable {
    enum ID: String, CaseIterable, Codable { case light, balanced, studio }

    let id: ID
    let name: String
    let tagline: String
    let speechName: String
    let languageName: String
    let speech: ModelFile
    let language: ModelFile
    /// 1…3 meters shown on the onboarding card.
    let speed: Int
    let quality: Int
    let minimumRAMGB: Int
    /// Rough real-time factor on CPU-only Intel Macs, for the recommendation copy.
    let illustration: String

    var files: [ModelFile] { [speech, language] }
    var totalBytes: Int64 { speech.bytes + language.bytes }
    var sizeLabel: String { ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file) }
}

enum ModelCatalog {
    private static func hf(_ path: String) -> URL { URL(string: "https://huggingface.co/\(path)")! }

    static let light = ModelTier(
        id: .light,
        name: "Light",
        tagline: "Snappy on any Mac. Great for messages and notes.",
        speechName: "Whisper Base",
        languageName: "Qwen3 0.6B",
        speech: ModelFile(fileName: "ggml-base-q5_1.bin",
                          url: hf("ggerganov/whisper.cpp/resolve/main/ggml-base-q5_1.bin"),
                          bytes: 59_707_625,
                          sha256: "422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898"),
        language: ModelFile(fileName: "Qwen3-0.6B-Q4_K_M.gguf",
                            url: hf("unsloth/Qwen3-0.6B-GGUF/resolve/main/Qwen3-0.6B-Q4_K_M.gguf"),
                            bytes: 396_705_472,
                            sha256: "ac2d97712095a558e31573f62f466a3f9d93990898b0ec79d7c974c1780d524a"),
        speed: 3, quality: 1, minimumRAMGB: 4, illustration: "illo-walking")

    static let balanced = ModelTier(
        id: .balanced,
        name: "Balanced",
        tagline: "Sharper accuracy and smarter rewrites.",
        speechName: "Whisper Small",
        languageName: "Qwen3 1.7B",
        speech: ModelFile(fileName: "ggml-small-q5_1.bin",
                          url: hf("ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin"),
                          bytes: 190_085_487,
                          sha256: "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb"),
        language: ModelFile(fileName: "Qwen3-1.7B-Q4_K_M.gguf",
                            url: hf("unsloth/Qwen3-1.7B-GGUF/resolve/main/Qwen3-1.7B-Q4_K_M.gguf"),
                            bytes: 1_107_409_472,
                            sha256: "b139949c5bd74937ad8ed8c8cf3d9ffb1e99c866c823204dc42c0d91fa181897"),
        speed: 2, quality: 2, minimumRAMGB: 8, illustration: "illo-laptop")

    static let studio = ModelTier(
        id: .studio,
        name: "Studio",
        tagline: "Near-perfect transcripts in any accent. Needs a powerful Mac.",
        speechName: "Whisper Large v3 Turbo",
        languageName: "Qwen3 4B Instruct",
        speech: ModelFile(fileName: "ggml-large-v3-turbo-q5_0.bin",
                          url: hf("ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin"),
                          bytes: 574_041_195,
                          sha256: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"),
        language: ModelFile(fileName: "Qwen3-4B-Instruct-2507-Q4_K_M.gguf",
                            url: hf("unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/main/Qwen3-4B-Instruct-2507-Q4_K_M.gguf"),
                            bytes: 2_497_281_120,
                            sha256: "3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597"),
        speed: 1, quality: 3, minimumRAMGB: 16, illustration: "illo-headphones")

    static let all: [ModelTier] = [light, balanced, studio]

    static func tier(_ id: ModelTier.ID) -> ModelTier {
        all.first { $0.id == id } ?? light
    }

    static var directory: URL {
        let url = Persistence.supportDirectory.appendingPathComponent("Models", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func localURL(_ file: ModelFile) -> URL { directory.appendingPathComponent(file.fileName) }

    static func isInstalled(_ file: ModelFile) -> Bool {
        let attrs = try? FileManager.default.attributesOfItem(atPath: localURL(file).path)
        return (attrs?[.size] as? NSNumber)?.int64Value == file.bytes
    }

    static func isInstalled(_ tier: ModelTier) -> Bool { tier.files.allSatisfy(isInstalled) }

    static func delete(_ tier: ModelTier, keeping other: ModelTier?) {
        let keep = Set(other?.files.map(\.fileName) ?? [])
        for f in tier.files where !keep.contains(f.fileName) {
            try? FileManager.default.removeItem(at: localURL(f))
        }
    }
}
