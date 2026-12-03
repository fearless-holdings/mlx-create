import Foundation
import Testing

@testable import MCLibrary

/// D67 compatibility for libraries that still contain a hidden always-on row (LoRALibraryTests owns ordinary imports).
@Suite struct LoRALibraryLegacyHiddenTests {
    @Test func importingContentNamedByALegacyHiddenRowMakesThatRowUserVisible() async throws {
        let fixture = try LoRALibraryTests.makeFixture()
        let first = try LoRALibraryTests.alphaFile(fixture, "a/hidden.safetensors", fill: 9)
        let second = try LoRALibraryTests.alphaFile(fixture, "b/hidden.safetensors", fill: 9)
        let record = try LoRALibraryTests.addedRecord(
            try await fixture.store.importLoRA(from: first, registry: fixture.registry, name: "Legacy"))
        try await fixture.store.dbQueue.write { db in
            try db.execute(sql: "UPDATE lora SET always_on_scale = 0.7 WHERE id = ?", arguments: [record.id])
        }
        #expect(try await fixture.store.loras().isEmpty)

        let outcome = try await fixture.store.importLoRA(from: second, registry: fixture.registry)

        #expect(outcome == .duplicate(existing: record))
        #expect(try await fixture.store.loras() == [record])
        let stillHidden = try await fixture.store.dbQueue.read { db in
            try Bool.fetchOne(db, sql: "SELECT always_on_scale IS NOT NULL FROM lora WHERE id = ?", arguments: [record.id])
        }
        #expect(stillHidden == false)
    }
}
