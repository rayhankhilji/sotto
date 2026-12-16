import Foundation

/// The photographs that fill the window's image slots (DIRECTION-v4 §6, design/IMAGES.md), by name. Each slot
/// loads `<name>.jpg` (or .jpeg, .png, .heic) from the user's folder first, so they can swap in their own, then
/// from the app's bundled `Images`. With neither, the slot draws its flat fallback.
public enum ImageCatalog {
    public enum Slot: String, CaseIterable, Sendable {
        case onboardWelcome = "onboard-1-welcome"
        case onboardMicrophone = "onboard-2-microphone"
        case onboardAccessibility = "onboard-3-accessibility"
        case onboardDictation = "onboard-4-dictation"
        case onboardReady = "onboard-5-ready"
        case setupFirstPrompt = "setup-1-first-prompt"
        case setupModel = "setup-2-model"
        case setupGitHub = "setup-3-github"
        case setupDefaultAgent = "setup-4-default-agent"
        case agentClaudeCode = "agent-claude-code"
        case agentCodex = "agent-codex"
        case agentCursor = "agent-cursor"
        case agentGemini = "agent-gemini"
        case agentOther = "agent-other"
        case plan
        case emptyHistory = "empty-history"
        case emptyLexicon = "empty-lexicon"

        /// The agent card header for `agent`.
        public static func agent(_ agent: AgentKind) -> Slot {
            switch agent {
            case .claudeCode: .agentClaudeCode
            case .codex: .agentCodex
            case .cursor: .agentCursor
            case .geminiCLI: .agentGemini
            case .other: .agentOther
            }
        }
    }

    public static let extensions = ["jpg", "jpeg", "png", "heic"]

    /// `~/Library/Application Support/Sotto/Images/`, where the user can drop their own photographs.
    public static func userFolder(fileManager: FileManager = .default) -> URL? {
        fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Sotto", isDirectory: true).appendingPathComponent("Images", isDirectory: true)
    }

    /// The file for `slot`: the first folder in `folders` (the user's, then the bundle's) that has it, in any
    /// of the extensions, matched without regard to case. Nil when none does.
    public static func url(for slot: Slot, in folders: [URL], fileManager: FileManager = .default) -> URL? {
        for folder in folders {
            let files = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            if let hit = files.first(where: {
                $0.deletingPathExtension().lastPathComponent.lowercased() == slot.rawValue
                    && extensions.contains($0.pathExtension.lowercased())
            }) {
                return hit
            }
        }
        return nil
    }
}
