import Foundation

/// Where the aura images come from (DIRECTION-v3 §11): the bundled set and the user's own folder, and which
/// one a card gets. The choice is stable for a seed (an agent, a card), so a card keeps its landscape.
public enum AuraCatalog {
    public static let extensions: Set<String> = ["jpg", "jpeg", "png", "heic"]

    /// `~/Library/Application Support/Sotto/Auras/`, where the user can drop their own.
    public static func userFolder(fileManager: FileManager = .default) -> URL? {
        fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Sotto", isDirectory: true).appendingPathComponent("Auras", isDirectory: true)
    }

    /// Every image in `folders`, sorted by name so the choice doesn't depend on directory order; a folder that
    /// doesn't exist adds nothing.
    public static func files(in folders: [URL], fileManager: FileManager = .default) -> [URL] {
        folders.flatMap { folder in
            ((try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { extensions.contains($0.pathExtension.lowercased()) && !$0.lastPathComponent.hasPrefix(".") }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
    }

    /// The aura for `seed`. The user's own images take precedence: one named after the seed ("claude-code"
    /// picks `claude-code.jpg`), then one of theirs by a stable hash of the seed; only with none of theirs does
    /// a bundled image get the same treatment. Nil with no images at all.
    public static func pick(seed: String, user: [URL], bundled: [URL]) -> URL? {
        for files in [user, bundled] where !files.isEmpty {
            if let named = files.first(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == seed.lowercased() }) {
                return named
            }
            // FNV-1a: Swift's hashValue changes per launch.
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            for byte in seed.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x0000_0100_0000_01b3
            }
            return files[Int(hash % UInt64(files.count))]
        }
        return nil
    }
}
