import Foundation
import Testing

@testable import MCFamilies
@testable import MCLibrary

@Suite struct LoRALibraryTests {
    struct Fixture {
        let store: LibraryStore
        let models: URL
        let sources: URL
        let registry: FamilyRegistry
    }

    static func makeFixture() throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appending(path: "lora-lib-\(UUID().uuidString)", directoryHint: .isDirectory)
        let models = root.appending(path: "Models", directoryHint: .isDirectory)
        let store = try LibraryStore(libraryRoot: root.appending(path: "Library", directoryHint: .isDirectory), modelsRoot: models)
        return Fixture(
            store: store, models: models, sources: root.appending(path: "Sources", directoryHint: .isDirectory), registry: registry())
    }

    /// Writes a minimal safetensors file with one F16 tensor whose data range matches its shape. `fill` varies the
    /// payload so content differs.
    static func writeSafetensors(_ url: URL, tensor: String, shape: [Int], fill: UInt8) throws {
        let byteCount = shape.reduce(1, *) * 2
        let header: [String: Any] = [
            tensor: ["dtype": "F16", "shape": shape, "data_offsets": [0, byteCount]],
            "__metadata__": ["format": "pt"],
        ]
        let json = try JSONSerialization.data(withJSONObject: header, options: [.sortedKeys])
        var bytes = withUnsafeBytes(of: UInt64(json.count).littleEndian) { Data($0) }
        bytes.append(json)
        bytes.append(Data(repeating: fill, count: byteCount))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url)
    }

    static func alphaFile(_ fixture: Fixture, _ relative: String, fill: UInt8) throws -> URL {
        let url = fixture.sources.appending(path: relative)
        try writeSafetensors(url, tensor: "lora_unet_double_0.img_attn.lora_down.weight", shape: [1, 3072], fill: fill)
        return url
    }

    static func registry() -> FamilyRegistry {
        FamilyRegistry(families: [
            family(
                "alpha",
                fingerprint: LoRAFingerprint(
                    tensorPatterns: [
                        TensorNamePattern(kind: .prefix, text: "lora_unet_double_"),
                        TensorNamePattern(kind: .suffix, text: ".lora_down.weight"),
                    ],
                    shapeHints: [LoRAShapeHint(pattern: TensorNamePattern(kind: .contains, text: "img_attn"), dimension: 1, size: 3072)])),
            family(
                "beta",
                fingerprint: LoRAFingerprint(tensorPatterns: [
                    TensorNamePattern(kind: .prefix, text: "lora_te1_"),
                    TensorNamePattern(kind: .suffix, text: ".lora_down.weight"),
                ])),
        ])
    }

    static func family(_ id: String, fingerprint: LoRAFingerprint) -> ModelFamily {
        ModelFamily(
            id: id, displayName: id.uppercased(), architectures: [id],
            sizeGrid: SizeGrid(multiple: 16, min: 256, max: 2048),
            sizePresets: [ImageSize(width: 512, height: 512)],
            defaultSize: ImageSize(width: 512, height: 512),
            steps: StepsCapability(defaultSteps: 4, min: 1, max: 100),
            guidance: nil, supportsNegativePrompt: false,
            loraFingerprints: [fingerprint])
    }

    static func caughtError(_ body: () async throws -> Void) async -> Error? {
        do {
            try await body()
            return nil
        } catch { return error }
    }

    /// Records an alpha LoRA the way an edition's import does (D69): its file under `LoRAs/alpha/` and a `lora` row with
    /// no origin, written through the store's database passthrough. Returns the stored record.
    static func importedAlpha(_ fixture: Fixture, fill: UInt8, name: String = "Pixel") async throws -> LoRARecord {
        let relativePath = "LoRAs/alpha/\(name)-\(fill).safetensors"
        let url = fixture.models.appending(path: relativePath)
        try writeSafetensors(url, tensor: "lora_unet_double_0.img_attn.lora_down.weight", shape: [1, 3072], fill: fill)
        let record = LoRARecord(
            id: UUID().uuidString, name: name, family: "alpha", sha256: try Sha256File.hex(of: url), relativePath: relativePath,
            sizeBytes: Int64(try Data(contentsOf: url).count), triggerWords: [], notes: nil, createdAt: Date())
        try await fixture.store.writeDatabase { db in try record.insert(db) }
        return try #require(try await fixture.store.loraRecord(id: record.id))
    }

    /// Enqueues a job whose stack names `record`.
    static func enqueue(_ fixture: Fixture, using record: LoRARecord) async throws -> Job {
        let collection = try await fixture.store.defaultCollection()
        let request = JobRequest(
            modelID: "alpha-model", family: "alpha", prompt: "fox", width: 512, height: 512,
            loras: [LoRAStackEntry(id: record.id, name: record.name, sha256: record.sha256, weight: 1, relativePath: record.relativePath)])
        return try await fixture.store.enqueueJob(collectionID: collection.id, request: request, batchCount: 1, seedPolicy: "fixed")
    }

    // MARK: Listing and files

    /// D69: a `.safetensors` file in the LoRAs folder is the user's, listed or not, so opening the library never deletes
    /// one. Only `.partial` leftovers go.
    @Test func openingTheLibraryKeepsEveryLoRAFileAndSweepsOnlyPartials() async throws {
        let fixture = try Self.makeFixture()
        let record = try await Self.importedAlpha(fixture, fill: 16)
        let unreferenced = fixture.models.appending(path: "LoRAs/alpha/unreferenced.safetensors")
        try Data("unreferenced".utf8).write(to: unreferenced)
        let nested = fixture.models.appending(path: "LoRAs/mine/deep/Nested.SAFETENSORS")
        try FileManager.default.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("nested".utf8).write(to: nested)
        let partial = fixture.models.appending(path: "LoRAs/alpha/\(UUID().uuidString).partial")
        try Data("partial".utf8).write(to: partial)
        let weights = fixture.models.appending(path: "Weights/keep.txt")
        try FileManager.default.createDirectory(at: weights.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("weights".utf8).write(to: weights)
        let libraryRoot = fixture.models.deletingLastPathComponent().appending(path: "Library", directoryHint: .isDirectory)

        let reopened = try LibraryStore(libraryRoot: libraryRoot, modelsRoot: fixture.models)

        #expect(FileManager.default.fileExists(atPath: unreferenced.path))
        #expect(FileManager.default.fileExists(atPath: nested.path))
        #expect(!FileManager.default.fileExists(atPath: partial.path))
        #expect(reopened.loraFileExists(record))
        #expect(FileManager.default.fileExists(atPath: weights.path))
    }

    @Test func listingReportsARowWhoseFileWasRemoved() async throws {
        let fixture = try Self.makeFixture()
        let record = try await Self.importedAlpha(fixture, fill: 11)
        try FileManager.default.removeItem(at: fixture.store.loraAbsoluteURL(of: record))

        let listed = try await fixture.store.loras()

        #expect(listed == [record])
        #expect(!fixture.store.loraFileExists(record))
    }

    @Test func enqueueWithAMissingLoRAThrowsAndInsertsNothing() async throws {
        let fixture = try Self.makeFixture()
        let collection = try await fixture.store.defaultCollection()
        let ghost = LoRAStackEntry(
            id: "ghost", name: "Ghost", sha256: String(repeating: "c", count: 64), weight: 1,
            relativePath: "LoRAs/alpha/cccccccccc-ghost.safetensors")
        let request = JobRequest(modelID: "alpha-model", family: "alpha", prompt: "fox", width: 512, height: 512, loras: [ghost])

        let error = await Self.caughtError {
            _ = try await fixture.store.enqueueJob(collectionID: collection.id, request: request, batchCount: 1, seedPolicy: "fixed")
        }

        #expect(error as? LibraryError == .loraUnavailable(name: "Ghost"))
        #expect(try await fixture.store.jobs(status: .queued).isEmpty)
    }

    @Test func enqueueWithAPresentLoRASucceeds() async throws {
        let fixture = try Self.makeFixture()
        let record = try await Self.importedAlpha(fixture, fill: 12)

        _ = try await Self.enqueue(fixture, using: record)

        #expect(try await fixture.store.jobs(status: .queued).count == 1)
    }

    @Test func enqueueRejectsAStackEntryWhosePathIsNotTheRowsOrEscapesTheLoRAFolder() async throws {
        let fixture = try Self.makeFixture()
        let record = try await Self.importedAlpha(fixture, fill: 23)
        let escaping = LoRARecord(
            id: "escape", name: "Escape", family: "alpha", sha256: String(repeating: "e", count: 64),
            relativePath: "../../x.safetensors", sizeBytes: 1, triggerWords: [], notes: nil, createdAt: Date())
        try await fixture.store.dbQueue.write { db in try escaping.insert(db) }
        let collection = try await fixture.store.defaultCollection()
        let mismatched = LoRAStackEntry(
            id: record.id, name: record.name, sha256: record.sha256, weight: 1,
            relativePath: "LoRAs/alpha/elsewhere.safetensors")
        let traversing = LoRAStackEntry(
            id: "escape", name: "Escape", sha256: escaping.sha256, weight: 1, relativePath: escaping.relativePath)

        for entry in [mismatched, traversing] {
            let request = JobRequest(
                modelID: "alpha-model", family: "alpha", prompt: "fox", width: 512, height: 512, loras: [entry])
            let error = await Self.caughtError {
                _ = try await fixture.store.enqueueJob(collectionID: collection.id, request: request, batchCount: 1, seedPolicy: "fixed")
            }
            #expect(error as? LibraryError == .loraUnavailable(name: entry.name))
        }
        #expect(try await fixture.store.jobs(status: .queued).isEmpty)
    }

    // MARK: Database passthrough (D69)

    @Test func aPassthroughWriteThatThrowsRollsBackAndAReadSeesCommittedRows() async throws {
        let fixture = try Self.makeFixture()
        let record = LoRARecord(
            id: "pass", name: "Pass", family: "alpha", sha256: String(repeating: "p", count: 64),
            relativePath: "LoRAs/alpha/pass.safetensors", sizeBytes: 1, triggerWords: [], notes: nil, createdAt: Date())

        let error = await Self.caughtError {
            try await fixture.store.writeDatabase { db in
                try record.insert(db)
                throw TestError.failed("abort")
            }
        }

        #expect(error != nil)
        #expect(try await fixture.store.readDatabase { db in try LoRARecord.fetchCount(db) } == 0)
        try await fixture.store.writeDatabase { db in try record.insert(db) }
        #expect(try await fixture.store.readDatabase { db in try LoRARecord.fetchOne(db, key: "pass")?.name } == "Pass")
    }
}
