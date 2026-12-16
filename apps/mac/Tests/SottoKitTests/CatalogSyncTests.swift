import Testing
@testable import SottoKit

/// The generated target catalog (catalog/targets.json → Catalog.generated.swift) must agree with the
/// hand-kept detection lists until detection reads from the catalog directly.
@Suite struct CatalogSyncTests {
    @Test func generatedDictionariesHaveNoDuplicateKeys() {
        // A duplicate key in a dictionary literal traps at first use; touching each forces the check.
        #expect(!TargetCatalog.byBundleId.isEmpty)
        #expect(!TargetCatalog.byProcess.isEmpty)
        #expect(!TargetCatalog.byTitleName.isEmpty)
        #expect(Set(TargetCatalog.entries.map(\.id)).count == TargetCatalog.entries.count)
    }

    @Test func everyKnownTerminalAndBrowserIsInTheCatalog() {
        for (id, name) in AppCatalog.terminals { #expect(TargetCatalog.terminals[id] == name, "\(id)") }
        for (id, name) in AppCatalog.browsers { #expect(TargetCatalog.browsers[id] == name, "\(id)") }
    }

    @Test func everyKnownAppMapsToTheSameAgent() {
        for (bundleId, agent) in AppCatalog.editors {
            let entry = TargetCatalog.byBundleId[bundleId].flatMap(TargetCatalog.entry(id:))
            #expect(entry?.kind == .editor, "\(bundleId)")
            #expect(entry?.agent == agent, "\(bundleId)")
        }
        for (bundleId, agent) in AppCatalog.agentApps {
            let entry = TargetCatalog.byBundleId[bundleId].flatMap(TargetCatalog.entry(id:))
            #expect(entry?.agent == agent, "\(bundleId)")
        }
    }

    @Test func everyKnownAgentBinaryMapsToTheSameAgent() {
        for name in ["claude", "codex", "codex-cli", "gemini", "cursor-agent", "opencode", "aider", "amp", "goose", "crush", "qwen"] {
            let entry = TargetCatalog.byProcess[name].flatMap(TargetCatalog.entry(id:))
            #expect(entry?.agent == AgentProcess.agent(name: name), "\(name)")
        }
    }

    @Test func everyKnownWebSiteMapsToTheSameAgent() {
        for site in AIWebTargets.sites {
            let match = TargetCatalog.webSites.first { $0.host == site.host && $0.pathPrefix == site.pathPrefix }
            let entry = match.flatMap { TargetCatalog.entry(id: $0.target) }
            #expect(entry?.agent == site.agent, "\(site.host)\(site.pathPrefix ?? "")")
        }
        for (name, agent) in AIWebTargets.titleNames {
            let entry = TargetCatalog.byTitleName[name].flatMap(TargetCatalog.entry(id:))
            #expect(entry?.agent == agent, "\(name)")
        }
    }
}
