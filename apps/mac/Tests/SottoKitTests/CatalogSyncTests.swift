import Testing
@testable import SottoKit

/// The generated target catalog (catalog/targets.json → Catalog.generated.swift) is what detection reads, so
/// every signal must lead to an entry, and every browser it lists must be one Sotto can ask for its tab.
@Suite struct CatalogSyncTests {
    @Test func generatedDictionariesHaveNoDuplicateKeys() {
        // A duplicate key in a dictionary literal traps at first use; touching each forces the check.
        #expect(!TargetCatalog.byBundleId.isEmpty)
        #expect(!TargetCatalog.byProcess.isEmpty)
        #expect(!TargetCatalog.byTitleName.isEmpty)
        #expect(Set(TargetCatalog.entries.map(\.id)).count == TargetCatalog.entries.count)
    }

    @Test func everySignalLeadsToAnEntry() {
        for (bundleId, id) in TargetCatalog.byBundleId { #expect(TargetCatalog.entry(id: id) != nil, "\(bundleId)") }
        for (name, id) in TargetCatalog.byProcess { #expect(TargetCatalog.process(name: name)?.id == id, "\(name)") }
        for (name, id) in TargetCatalog.byTitleName { #expect(TargetCatalog.entry(id: id) != nil, "\(name)") }
        for site in TargetCatalog.webSites { #expect(TargetCatalog.entry(id: site.target)?.kind != nil, "\(site.host)") }
    }

    @Test func terminalsAndBrowsersAreNotHarnesses() {
        for id in TargetCatalog.terminals.keys { #expect(AppCatalog.kind(bundleId: id) == .terminal, "\(id)") }
        for id in TargetCatalog.browsers.keys { #expect(AppCatalog.kind(bundleId: id) == .browser, "\(id)") }
    }

    @Test func everyHarnessCompilesAsAContractAgent() {
        for entry in TargetCatalog.entries {
            #expect(AgentKind.allCases.contains(entry.wireAgent), "\(entry.id)")
            #expect(entry.target.harnessId == entry.id, "\(entry.id)")
        }
    }
}
