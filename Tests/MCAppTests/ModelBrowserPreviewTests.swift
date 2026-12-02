import AppKit
import CryptoKit
import Foundation
import MCCatalog
import Testing

@testable import MCApp

/// The catalog preview path (D66): a signed entry reaches a browser row, its bytes pass the content-addressed
/// cache, and those bytes decode as the image `PreviewThumbnail` displays.
@MainActor @Suite struct ModelBrowserPreviewTests {
    private final class Transport: CatalogTransport, @unchecked Sendable {
        let body: Data
        private(set) var calls = 0

        init(body: Data) {
            self.body = body
        }

        func get(_ url: URL, ifNoneMatch: String?) async throws -> CatalogHTTPResponse {
            calls += 1
            return CatalogHTTPResponse(status: 200, body: body, etag: nil)
        }
    }

    private static func png() throws -> Data {
        try #require(
            Data(
                base64Encoded:
                    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="))
    }

    @Test func aSignedPreviewReachesTheRowAndDecodesForDisplay() async throws {
        let bytes = try Self.png()
        let sha = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let preview = PreviewImage(
            url: try #require(URL(string: "https://previews.example.test/alpha.png")), sha256: sha, width: 1, height: 1)
        let alpha = BrowserFixture.alpha
        let previewed = CatalogModel(
            id: alpha.id, family: alpha.family, name: alpha.name, quantization: alpha.quantization,
            repo: alpha.repo, revision: alpha.revision, downloadBytes: alpha.downloadBytes, ramGB: alpha.ramGB,
            license: alpha.license, files: alpha.files, previewImage: preview)
        let unsigned = Catalog(
            schemaVersion: 1, sequence: 4, issuedAt: BrowserFixture.acceptedAt, models: [previewed, BrowserFixture.beta])
        let signed = try SignedCatalogFixture.signed(unsigned)
        _ = try CatalogSignature.verify(
            catalogBytes: signed.bytes, signatureBytes: signed.signature, keys: SignedCatalogFixture.pinned)
        let catalog = try Catalog.decodeValidated(signed.bytes)

        let transport = Transport(body: bytes)
        let store = PreviewImageStore(directory: SignedCatalogFixture.scratchDirectory(), transport: transport)
        let browser = ModelBrowserModel(
            catalog: catalog, installs: nil, weightsRoot: SignedCatalogFixture.scratchDirectory(),
            workingSetGB: BrowserFixture.workingSetGB, engineModelIDs: [], license: LicensePrompt(), previewStore: store)

        let row = try #require(browser.rows.first { $0.id == alpha.id })
        #expect(row.model?.previewImage == preview)
        #expect(browser.previewStore != nil)

        let file = try await #require(store.image(for: preview))
        #expect(NSImage(contentsOf: file) != nil)
        #expect(transport.calls == 1)
    }
}
