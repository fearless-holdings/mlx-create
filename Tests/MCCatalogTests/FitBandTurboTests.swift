import Foundation
import Testing

@testable import MCCatalog

@Suite struct FitBandCatalogEntryTests {
    private func entry(id: String, family: String, ramGB: Double) throws -> CatalogModel {
        let base = try #require(try Catalog.decodeValidated(CatalogFixture.catalogJSON()).models.first)
        return CatalogModel(
            id: id, family: family, name: id, quantization: base.quantization, repo: "org/\(id)",
            revision: base.revision, downloadBytes: base.downloadBytes, ramGB: ramGB, license: base.license,
            files: base.files)
    }

    @Test func turboExceedsA16GBWorkingSetAndIsTightOn24GB() throws {
        let turbo = try entry(id: "fixture-qwen-turbo", family: "qwen-image-2.1-turbo", ramGB: 14.5)
        #expect(turbo.family == "qwen-image-2.1-turbo")
        #expect(FitBand(needGB: turbo.ramGB, usableGB: 11.9) == .exceeds)
        #expect(FitBand(needGB: turbo.ramGB, usableGB: 16.5) == .tight)
    }

    @Test func kleinStaysComfortableOn16GB() throws {
        let klein = try entry(id: "fixture-flux-klein", family: "flux2-klein", ramGB: 7)
        #expect(FitBand(needGB: klein.ramGB, usableGB: 11.9) == .comfortable)
    }
}
