import Foundation
import Testing

@testable import MCCatalog

@Suite struct RecommenderTests {
    private func base() throws -> Catalog {
        try Catalog.decodeValidated(CatalogFixture.catalogJSON())
    }

    private func model(_ id: String, ram: Double, rank: Int?, kind: CatalogModelKind = .image, from base: CatalogModel)
        -> CatalogModel
    {
        CatalogModel(
            id: id, family: base.family, name: id, quantization: base.quantization, repo: "org/\(id)",
            revision: base.revision, downloadBytes: base.downloadBytes, ramGB: ram, license: base.license,
            files: base.files, kind: kind, recommendRank: rank)
    }

    private func catalog(_ models: [CatalogModel]) throws -> Catalog {
        let base = try base()
        return Catalog(schemaVersion: 1, sequence: base.sequence, issuedAt: base.issuedAt, models: models)
    }

    private func pick(_ catalog: Catalog, _ usable: Double?, skipping: Set<String> = []) -> String? {
        Recommender.pick(from: catalog, usableGB: usable) { !skipping.contains($0.id) }?.id
    }

    private func fixtureCatalog() throws -> Catalog {
        let base = try #require(try base().models.first)
        return try catalog([
            model("klein", ram: 10, rank: 3, from: base),
            model("krea", ram: 14, rank: 2, from: base),
            model("qwen", ram: 16, rank: 1, from: base),
        ])
    }

    @Test func workingSetChoosesBestRankedModelThatFits() throws {
        let catalog = try fixtureCatalog()
        #expect(pick(catalog, 11.9) == "klein")
        #expect(pick(catalog, 16.5) == "krea")
        #expect(pick(catalog, 40) == "qwen")
    }

    @Test func nothingFitsOrUnreadableMemoryYieldsNoPick() throws {
        let catalog = try fixtureCatalog()
        #expect(pick(catalog, 5) == nil)
        #expect(pick(catalog, nil) == nil)
    }

    @Test func ineligibleTopRankFallsThroughToTheNext() throws {
        let catalog = try fixtureCatalog()
        #expect(pick(catalog, 40, skipping: ["qwen"]) == "krea")
        #expect(pick(catalog, 40, skipping: ["qwen", "krea"]) == "klein")
        #expect(pick(catalog, 40, skipping: ["qwen", "krea", "klein"]) == nil)
    }

    @Test func unrankedModelsAndNonImageKindsAreNeverPicked() throws {
        let base = try #require(try base().models.first)
        let unranked = try catalog([
            model("a", ram: 1, rank: nil, from: base),
            model("e", ram: 1, rank: 1, kind: .enhancer, from: base),
            model("g", ram: 1, rank: 1, kind: .agent, from: base),
        ])
        #expect(pick(unranked, 40) == nil)
    }

    @Test func equalRanksResolveToTheOneListedFirst() throws {
        let base = try #require(try base().models.first)
        let tied = try catalog([
            model("first", ram: 1, rank: 2, from: base),
            model("second", ram: 1, rank: 2, from: base),
        ])
        #expect(pick(tied, 40) == "first")
    }
}
