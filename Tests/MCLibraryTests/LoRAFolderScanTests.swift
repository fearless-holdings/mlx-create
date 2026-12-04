import Foundation
import GRDB
import Testing

@testable import MCLibrary

/// The LoRAs-folder scan (D69): the community edition's only way a LoRA gets into the library.
@Suite struct LoRAFolderScanTests {
    typealias Lib = LoRALibraryTests

    /// Writes an alpha LoRA straight into the Models root's LoRAs folder, as a user dropping a file in Finder would.
    static func dropAlpha(_ fixture: Lib.Fixture, _ relative: String, fill: UInt8) throws -> URL {
        let url = fixture.models.appending(path: "LoRAs/\(relative)")
        try Lib.writeSafetensors(url, tensor: "lora_unet_double_0.img_attn.lora_down.weight", shape: [1, 3072], fill: fill)
        return url
    }

    static func origin(_ fixture: Lib.Fixture, id: String) async throws -> String? {
        try await fixture.store.dbQueue.read { db in
            try String.fetchOne(db, sql: "SELECT origin FROM lora WHERE id = ?", arguments: [id])
        }
    }

    @Test func aDroppedFileIsListedUnderItsFileNameAtAnyDepth() async throws {
        let fixture = try Lib.makeFixture()
        let file = try Self.dropAlpha(fixture, "mine/deep/Pixel Art.safetensors", fill: 1)

        let result = try await fixture.store.scanLoRAFolder(registry: fixture.registry)

        let record = try #require(result.added.first)
        #expect(result.added.count == 1)
        #expect(record.name == "Pixel Art")
        #expect(record.relativePath == "LoRAs/mine/deep/Pixel Art.safetensors")
        #expect(record.family == "alpha")
        #expect(record.triggerWords.isEmpty)
        #expect(record.origin == LoRARecord.scanOrigin)
        #expect(record.sha256 == (try Sha256File.hex(of: file)))
        #expect(try await fixture.store.loras() == [record])
        #expect(fixture.store.loraFileExists(record))
        #expect(result.unlisted.isEmpty)
    }

    @Test func aFileThatFitsNoFamilyIsNotListedAndSaysWhy() async throws {
        let fixture = try Lib.makeFixture()
        let root = fixture.models.appending(path: "LoRAs", directoryHint: .isDirectory)
        try Lib.writeSafetensors(root.appending(path: "Odd.safetensors"), tensor: "unrelated.weight", shape: [4], fill: 2)
        try Data("not a header".utf8).write(to: root.appending(path: "Broken.safetensors"))
        try Data("notes".utf8).write(to: root.appending(path: "notes.txt"))
        _ = try Self.dropAlpha(fixture, ".Hidden.safetensors", fill: 3)
        _ = try Self.dropAlpha(fixture, "Copying.partial", fill: 4)

        let result = try await fixture.store.scanLoRAFolder(registry: fixture.registry)

        #expect(result.added.isEmpty)
        #expect(try await fixture.store.loras().isEmpty)
        #expect(result.unlisted.map(\.relativePath) == ["LoRAs/Broken.safetensors", "LoRAs/Odd.safetensors"])
        guard case .refused(.safetensors) = result.unlisted[0].reason else {
            Issue.record("expected a header refusal, got \(result.unlisted[0].reason)")
            return
        }
        guard case .refused(.unmatched) = result.unlisted[1].reason else {
            Issue.record("expected an unmatched refusal, got \(result.unlisted[1].reason)")
            return
        }
        #expect(!result.unlisted[1].message(.standard).isEmpty)
    }

    @Test func contentTheLibraryAlreadyRecordsIsListedOnce() async throws {
        let fixture = try Lib.makeFixture()
        let imported = try await Lib.importedAlpha(fixture, fill: 5, name: "Pixel")
        _ = try Self.dropAlpha(fixture, "Pixel copy.safetensors", fill: 5)
        _ = try Self.dropAlpha(fixture, "a/Grain.safetensors", fill: 6)
        _ = try Self.dropAlpha(fixture, "b/Grain again.safetensors", fill: 6)

        let result = try await fixture.store.scanLoRAFolder(registry: fixture.registry)

        #expect(result.added.map(\.relativePath) == ["LoRAs/a/Grain.safetensors"])
        #expect(try await fixture.store.loras().map(\.name) == ["Grain", "Pixel"])
        #expect(
            result.unlisted
                == [
                    LoRAUnlistedFile(relativePath: "LoRAs/Pixel copy.safetensors", reason: .duplicate(listedAs: imported.name)),
                    LoRAUnlistedFile(relativePath: "LoRAs/b/Grain again.safetensors", reason: .duplicate(listedAs: "Grain")),
                ].sorted { $0.relativePath < $1.relativePath })
    }

    @Test func aCopyOfAHiddenRowsContentNeverUnhidesIt() async throws {
        let fixture = try Lib.makeFixture()
        let hidden = try await Lib.importedAlpha(fixture, fill: 7, name: "Legacy")
        try await fixture.store.dbQueue.write { db in
            try db.execute(sql: "UPDATE lora SET always_on_scale = 0.7 WHERE id = ?", arguments: [hidden.id])
        }
        _ = try Self.dropAlpha(fixture, "Legacy copy.safetensors", fill: 7)

        let result = try await fixture.store.scanLoRAFolder(registry: fixture.registry)

        #expect(result.added.isEmpty)
        #expect(try await fixture.store.loras().isEmpty)
        #expect(result.unlisted.map(\.reason) == [.duplicate(listedAs: nil)])
        let stillHidden = try await fixture.store.dbQueue.read { db in
            try Bool.fetchOne(db, sql: "SELECT always_on_scale IS NOT NULL FROM lora WHERE id = ?", arguments: [hidden.id])
        }
        #expect(stillHidden == true)
    }

    @Test func aScanRowWhoseFileVanishedIsRemovedAndAnImportedRowStays() async throws {
        let fixture = try Lib.makeFixture()
        let imported = try await Lib.importedAlpha(fixture, fill: 8, name: "Imported")
        let file = try Self.dropAlpha(fixture, "Dropped.safetensors", fill: 9)
        let scanned = try #require(try await fixture.store.scanLoRAFolder(registry: fixture.registry).added.first)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.removeItem(at: fixture.store.loraAbsoluteURL(of: imported))

        let result = try await fixture.store.scanLoRAFolder(registry: fixture.registry)

        #expect(result.removedIDs == [scanned.id])
        #expect(try await fixture.store.loras().map(\.id) == [imported.id])
        #expect(try await fixture.store.loraRecord(id: scanned.id) == nil)
    }

    @Test func filesARowAlreadyNamesAreLeftAloneAndASecondScanAddsNothing() async throws {
        let fixture = try Lib.makeFixture()
        let imported = try await Lib.importedAlpha(fixture, fill: 10, name: "Imported")
        _ = try Self.dropAlpha(fixture, "Dropped.safetensors", fill: 11)
        let first = try await fixture.store.scanLoRAFolder(registry: fixture.registry)

        let second = try await fixture.store.scanLoRAFolder(registry: fixture.registry)

        #expect(first.added.map(\.name) == ["Dropped"])
        #expect(second == LoRAScanResult())
        #expect(try await Self.origin(fixture, id: imported.id) == nil)
        #expect(try await fixture.store.loras().count == 2)
    }

    @Test func aNameAnotherLoRAHasGetsANumber() async throws {
        let fixture = try Lib.makeFixture()
        _ = try await Lib.importedAlpha(fixture, fill: 12, name: "Pixel")
        _ = try Self.dropAlpha(fixture, "Pixel.safetensors", fill: 13)

        let result = try await fixture.store.scanLoRAFolder(registry: fixture.registry)

        #expect(result.added.map(\.name) == ["Pixel 2"])
    }

    @Test func aListedFileReplacedByOtherContentIsListedAfresh() async throws {
        let fixture = try Lib.makeFixture()
        let file = try Self.dropAlpha(fixture, "Swap.safetensors", fill: 14)
        let before = try #require(try await fixture.store.scanLoRAFolder(registry: fixture.registry).added.first)
        try Lib.writeSafetensors(file, tensor: "lora_unet_double_0.img_attn.lora_down.weight", shape: [2, 3072], fill: 15)

        let result = try await fixture.store.scanLoRAFolder(registry: fixture.registry)

        #expect(result.removedIDs == [before.id])
        let after = try #require(result.added.first)
        #expect(after.relativePath == before.relativePath)
        #expect(after.sha256 != before.sha256)
        #expect(try await fixture.store.loras().map(\.id) == [after.id])
    }

    @Test func reopeningKeepsASafetensorsFileInsideAPartialDirectoryAndSweepsPartialFiles() async throws {
        let fixture = try Lib.makeFixture()
        let nested = try Self.dropAlpha(fixture, "Archive.partial/Ink.safetensors", fill: 20)
        let partial = fixture.models.appending(path: "LoRAs/Copying.partial")
        try Data("interrupted".utf8).write(to: partial)
        let libraryRoot = fixture.models.deletingLastPathComponent().appending(path: "Library", directoryHint: .isDirectory)

        let reopened = try LibraryStore(libraryRoot: libraryRoot, modelsRoot: fixture.models)

        #expect(FileManager.default.fileExists(atPath: nested.path))
        #expect(!FileManager.default.fileExists(atPath: partial.path))
        let result = try await reopened.scanLoRAFolder(registry: fixture.registry)
        #expect(result.added.map(\.relativePath) == ["LoRAs/Archive.partial/Ink.safetensors"])
    }

    @Test func aListedFileReplacedBySameSizeContentIsListedAfresh() async throws {
        let fixture = try Lib.makeFixture()
        let file = try Self.dropAlpha(fixture, "Same size.safetensors", fill: 21)
        let before = try #require(try await fixture.store.scanLoRAFolder(registry: fixture.registry).added.first)
        try Lib.writeSafetensors(file, tensor: "lora_unet_double_0.img_attn.lora_down.weight", shape: [1, 3072], fill: 22)

        let result = try await fixture.store.scanLoRAFolder(registry: fixture.registry)

        #expect(result.removedIDs == [before.id])
        let after = try #require(result.added.first)
        #expect(after.relativePath == before.relativePath)
        #expect(after.sizeBytes == before.sizeBytes)
        #expect(after.sha256 != before.sha256)
        #expect(after.fileRevision != nil)
        #expect(try await fixture.store.loras().map(\.id) == [after.id])
    }

    @Test func rewritingTheSameBytesOnlyRefreshesTheStoredRevision() async throws {
        let fixture = try Lib.makeFixture()
        let file = try Self.dropAlpha(fixture, "Same bytes.safetensors", fill: 23)
        let before = try #require(try await fixture.store.scanLoRAFolder(registry: fixture.registry).added.first)
        let bytes = try Data(contentsOf: file)
        try bytes.write(to: file, options: .atomic)

        let result = try await fixture.store.scanLoRAFolder(registry: fixture.registry)
        let after = try #require(try await fixture.store.loraRecord(id: before.id))

        #expect(result == LoRAScanResult())
        #expect(after.sha256 == before.sha256)
        #expect(after.fileRevision != nil)
        #expect(after.fileRevision != before.fileRevision)
    }

    // MARK: An edition that keeps import-only records

    static let importOnly = LoRAFolderOptions(scansFolder: false, listsScannedLoRAs: false)

    @Test func withTheScanOffADroppedFileIsNotListed() async throws {
        let fixture = try Lib.makeFixture()
        await fixture.store.setLoRAFolderOptions(Self.importOnly)
        _ = try Self.dropAlpha(fixture, "Dropped.safetensors", fill: 16)

        let result = try await fixture.store.scanLoRAFolder(registry: fixture.registry)

        #expect(result == LoRAScanResult())
        #expect(try await fixture.store.loras().isEmpty)
    }

    @Test func hiddenScanRowsAreLeftOutOfEveryLookupAndImportsStayListed() async throws {
        let fixture = try Lib.makeFixture()
        let imported = try await Lib.importedAlpha(fixture, fill: 17, name: "Imported")
        let file = try Self.dropAlpha(fixture, "Dropped.safetensors", fill: 18)
        let scanned = try #require(try await fixture.store.scanLoRAFolder(registry: fixture.registry).added.first)

        await fixture.store.setLoRAFolderOptions(Self.importOnly)
        try FileManager.default.removeItem(at: file)
        _ = try await fixture.store.scanLoRAFolder(registry: fixture.registry)

        #expect(try await fixture.store.loras() == [imported])
        #expect(try await fixture.store.loraRecord(id: scanned.id) == nil)
        #expect(try await fixture.store.loraRecord(sha256: scanned.sha256) == nil)
        #expect(try await fixture.store.loraTotalBytes() == imported.sizeBytes)
        // The scan is off, so it does not remove its own row either; the row only stops being user-facing.
        #expect(try await Self.origin(fixture, id: scanned.id) == LoRARecord.scanOrigin)
    }

    @Test func importingContentAHiddenScanRowNamesMakesThatRowAnImport() async throws {
        let fixture = try Lib.makeFixture()
        _ = try Self.dropAlpha(fixture, "Dropped.safetensors", fill: 19)
        let scanned = try #require(try await fixture.store.scanLoRAFolder(registry: fixture.registry).added.first)
        await fixture.store.setLoRAFolderOptions(Self.importOnly)
        let source = try Lib.alphaFile(fixture, "incoming/Dropped.safetensors", fill: 19)

        let outcome = try await fixture.store.importLoRA(from: source, registry: fixture.registry)

        guard case .duplicate(let existing) = outcome else {
            Issue.record("expected a duplicate, got \(outcome)")
            return
        }
        #expect(existing.id == scanned.id)
        #expect(existing.origin == nil)
        #expect(try await fixture.store.loras().map(\.id) == [scanned.id])
    }
}
