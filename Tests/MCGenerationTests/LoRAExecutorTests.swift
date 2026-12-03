import Foundation
import MCEngine
import MCFamilies
import MCGeneration
import Testing

@testable import MCLibrary

@Suite("JobExecutor LoRA handling")
struct LoRAExecutorTests {
    private static let fakeImage: @Sendable (Int, EngineStubProtocol.Recorded) -> EngineStubProtocol.Reply = { _, _ in
        EngineStubProtocol.Reply(status: 200, body: PNGFixture.sseReply(images: 1, width: 512, height: 512), tail: nil)
    }

    @Test func savedImageRecordsTheNameQueuedEvenAfterTheLibraryRenamesTheLoRA() async throws {
        let harness = try await Harness.make(script: Self.fakeImage)
        let lora = try await harness.installLoRA(name: "Pixel art", weight: 0.8)
        let job = try await harness.enqueue(batch: 1, loras: [lora])
        // An edition's rename writes the row in place (D69).
        try await harness.store.writeDatabase { db in
            try db.execute(sql: "UPDATE lora SET name = 'Renamed' WHERE id = ?", arguments: [lora.id])
        }

        try await harness.executor.drain()

        let image = try #require(try await harness.store.recentImages(collectionID: harness.collectionID, limit: 1).first)
        #expect(image.settings.loras == [ImageLoRA(name: "Pixel art", sha256: lora.sha256, weight: 0.8)])
        #expect(try await harness.store.savedImageCount(jobID: job.id) == 1)

        let body = try #require(harness.requests(to: "v1/images/generations").first?.body)
        let sent = try #require(try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        #expect(sent["lora_paths"] as? [String] == [harness.modelsRoot.appending(path: lora.relativePath).path])
        #expect(sent["lora_scales"] as? [Double] == [0.8])
    }

    @Test func aLoRAFileGoneAtRunTimeFailsRetryableAndRetryAfterReimportSucceeds() async throws {
        let harness = try await Harness.make(script: Self.fakeImage)
        let lora = try await harness.installLoRA(name: "Pixel art")
        let job = try await harness.enqueue(batch: 1, loras: [lora])
        let file = harness.modelsRoot.appending(path: lora.relativePath)
        try FileManager.default.removeItem(at: file)

        try await harness.executor.drain()

        let failed = try #require(try await harness.store.jobs(status: .failed).first)
        #expect(failed.id == job.id)
        let failure = try #require(failed.failure)
        #expect(failure.message.contains("Pixel art"))
        #expect(!failure.message.contains(kreaModel))
        #expect(failure.retryable)
        #expect(harness.requests(to: "v1/images/generations").isEmpty)

        try Data("lora".utf8).write(to: file)
        try await harness.queue.retry(job.id)
        try await harness.executor.drain()
        #expect(try await harness.store.savedImageCount(jobID: job.id) == 1)
    }

    @Test func aSameSizeReplacementOfAScannedLoRAFailsNonRetryablyBeforeTheEngineIsAsked() async throws {
        let harness = try await Harness.make(script: Self.fakeImage)
        let file = harness.modelsRoot.appending(path: "LoRAs/Ink.safetensors")
        try Self.writeAlphaLoRA(file, fill: 31)
        let scanned = try #require(try await harness.store.scanLoRAFolder(registry: Self.alphaRegistry()).added.first)
        let entry = LoRAStackEntry(
            id: scanned.id, name: scanned.name, sha256: scanned.sha256, weight: 0.8, relativePath: scanned.relativePath)
        _ = try await harness.enqueue(batch: 1, loras: [entry])
        try Self.writeAlphaLoRA(file, fill: 32)
        let reconciled = try await harness.store.scanLoRAFolder(registry: Self.alphaRegistry())

        try await harness.executor.drain()

        let failed = try #require(try await harness.store.jobs(status: .failed).first)
        let failure = try #require(failed.failure)
        #expect(failure.message.contains("Ink"))
        #expect(!failure.message.contains(kreaModel))
        #expect(failure.retryable == false)
        #expect(harness.requests(to: "v1/images/generations").isEmpty)

        let replacement = try #require(reconciled.added.first)
        #expect(reconciled.removedIDs == [scanned.id])
        #expect(replacement.sha256 != scanned.sha256)
    }

    @Test func retrySucceedsWhenTheScanRecreatesARowForTheExactRestoredLoRA() async throws {
        let harness = try await Harness.make(script: Self.fakeImage)
        let file = harness.modelsRoot.appending(path: "LoRAs/Ink.safetensors")
        let bytes = Self.alphaLoRAData(fill: 33)
        try Self.writeAlphaLoRA(file, bytes: bytes)
        let scanned = try #require(try await harness.store.scanLoRAFolder(registry: Self.alphaRegistry()).added.first)
        let entry = LoRAStackEntry(
            id: scanned.id, name: scanned.name, sha256: scanned.sha256, weight: 0.8, relativePath: scanned.relativePath)
        let job = try await harness.enqueue(batch: 1, loras: [entry])
        try FileManager.default.removeItem(at: file)
        _ = try await harness.store.scanLoRAFolder(registry: Self.alphaRegistry())

        try await harness.executor.drain()

        let failed = try #require(try await harness.store.jobs(status: .failed).first)
        #expect(failed.id == job.id)
        #expect(failed.failure?.retryable == true)
        #expect(harness.requests(to: "v1/images/generations").isEmpty)

        try Self.writeAlphaLoRA(file, bytes: bytes)
        let restoredScan = try await harness.store.scanLoRAFolder(registry: Self.alphaRegistry())
        let restored = try #require(restoredScan.added.first)
        #expect(restored.id != scanned.id)
        #expect(restored.sha256 == scanned.sha256)
        #expect(restored.relativePath == scanned.relativePath)
        try await harness.queue.retry(job.id)
        try await harness.executor.drain()

        #expect(try await harness.store.savedImageCount(jobID: job.id) == 1)
        #expect(harness.requests(to: "v1/images/generations").count == 1)
    }

    @Test func engineRejectingALoRANamesTheLoRAWithoutTheModelAndIsNotRetryable() async throws {
        let harness = try await Harness.make { _, _ in
            .init(
                status: 400,
                body: Data(#"{"error":{"message":"no modules matching the model","type":"invalid_request_error"}}"#.utf8),
                tail: nil)
        }
        let lora = try await harness.installLoRA(name: "Pixel art")
        _ = try await harness.enqueue(batch: 1, loras: [lora])

        try await harness.executor.drain()

        let failed = try #require(try await harness.store.jobs(status: .failed).first)
        let failure = try #require(failed.failure)
        #expect(failure.message.contains("Pixel art"))
        #expect(!failure.message.contains(kreaModel))
        #expect(failure.retryable == false)
    }

    @Test func aLoRAFileChangedSinceImportFailsNonRetryablyBeforeTheEngineIsAsked() async throws {
        let harness = try await Harness.make(script: Self.fakeImage)
        let lora = try await harness.installLoRA(name: "Pixel art")
        _ = try await harness.enqueue(batch: 1, loras: [lora])
        // The import recorded 4 bytes; a different size means the file is no longer the one that was imported.
        try Data("changed lora bytes".utf8).write(to: harness.modelsRoot.appending(path: lora.relativePath))

        try await harness.executor.drain()

        let failed = try #require(try await harness.store.jobs(status: .failed).first)
        let failure = try #require(failed.failure)
        #expect(failure.message.contains("Pixel art"))
        #expect(!failure.message.contains(kreaModel))
        #expect(failure.retryable == false)
        #expect(harness.requests(to: "v1/images/generations").isEmpty)
    }

    @Test func aTamperedStackEntryFailsTheJobBeforeTheEngineIsAsked() async throws {
        let harness = try await Harness.make(script: Self.fakeImage)
        let lora = try await harness.installLoRA(name: "Pixel art")
        // A file that the traversal path would reach if the executor trusted the stored path.
        let outside = harness.modelsRoot.deletingLastPathComponent().appending(path: "escape.safetensors")
        try Data("x".utf8).write(to: outside)
        let tampered = LoRAStackEntry(
            id: lora.id, name: lora.name, sha256: lora.sha256, weight: 0.8, relativePath: "LoRAs/../../escape.safetensors")
        let job = try await harness.insertQueuedJobSkippingChecks(
            JobRequest(
                modelID: kreaModel, family: "krea-2", prompt: "a lighthouse at dusk", width: 512, height: 512, steps: 4,
                loras: [tampered]))

        try await harness.executor.drain()

        let failed = try #require(try await harness.store.jobs(status: .failed).first)
        #expect(failed.id == job.id)
        #expect(failed.failure?.retryable == true)
        #expect(harness.requests(to: "v1/images/generations").isEmpty)
    }

    @Test func aJobWithoutLoRAsSendsNoLoRAFields() async throws {
        let harness = try await Harness.make(script: Self.fakeImage)
        _ = try await harness.enqueue(batch: 1)

        try await harness.executor.drain()

        let body = try #require(harness.requests(to: "v1/images/generations").first?.body)
        let sent = try #require(try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        #expect(sent["lora_paths"] == nil)
        #expect(sent["lora_scales"] == nil)
    }

    /// D67: an upgraded library can still hold a legacy hidden `always_on_scale` row. It is not listed, its file survives
    /// the open-time sweep, and a frozen stack entry naming its id resolves as missing before the engine is asked.
    @Test func aLegacyHiddenLoRAIsNeverSentToTheEngine() async throws {
        let harness = try await Harness.make(script: Self.fakeImage)
        let hidden = try await harness.installLoRA(name: "Legacy Hidden", weight: 0.9)
        try await harness.store.dbQueue.write { db in
            try db.execute(sql: "UPDATE lora SET always_on_scale = 0.9 WHERE id = ?", arguments: [hidden.id])
        }
        let file = harness.modelsRoot.appending(path: hidden.relativePath)
        let job = try await harness.insertQueuedJobSkippingChecks(
            JobRequest(
                modelID: kreaModel, family: "krea-2", prompt: "a lighthouse at dusk", width: 512, height: 512, steps: 4,
                loras: [hidden]))

        try await harness.executor.drain()

        #expect(try await harness.store.loras().isEmpty)
        #expect(try await harness.store.loraRecord(id: hidden.id) == nil)
        let failed = try #require(try await harness.store.jobs(status: .failed).first)
        #expect(failed.id == job.id)
        #expect(
            failed.failure
                == FailureMapping.failure(for: ExecutorError.loraMissing(name: "Legacy Hidden", modelID: kreaModel)))
        #expect(failed.failure?.retryable == true)
        #expect(harness.requests(to: "v1/images/generations").isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.path))

        let reopened = try LibraryStore(
            libraryRoot: harness.modelsRoot.deletingLastPathComponent(), modelsRoot: harness.modelsRoot)
        #expect(try await reopened.loras().isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// A minimal safetensors file matching the alpha test family's fingerprint.
    private static func alphaLoRAData(fill: UInt8) -> Data {
        let tensor = "lora_unet_double_0.img_attn.lora_down.weight"
        let byteCount = 3072 * 4
        let header: [String: Any] = [
            tensor: [
                "dtype": "F32",
                "shape": [1, 3072],
                "data_offsets": [0, byteCount],
            ]
        ]
        let json = try! JSONSerialization.data(withJSONObject: header, options: [.sortedKeys])
        var bytes = withUnsafeBytes(of: UInt64(json.count).littleEndian) { Data($0) }
        bytes.append(json)
        bytes.append(Data(repeating: fill, count: byteCount))
        return bytes
    }

    private static func writeAlphaLoRA(_ url: URL, fill: UInt8) throws {
        try writeAlphaLoRA(url, bytes: alphaLoRAData(fill: fill))
    }

    private static func writeAlphaLoRA(_ url: URL, bytes: Data) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url)
    }

    private static func alphaRegistry() -> FamilyRegistry {
        FamilyRegistry(families: [
            ModelFamily(
                id: "alpha", displayName: "Alpha", architectures: ["alpha"],
                sizeGrid: SizeGrid(multiple: 16, min: 256, max: 2048),
                sizePresets: [ImageSize(width: 512, height: 512)],
                defaultSize: ImageSize(width: 512, height: 512),
                steps: StepsCapability(defaultSteps: 4, min: 1, max: 100),
                guidance: nil, supportsNegativePrompt: false,
                loraFingerprints: [
                    LoRAFingerprint(
                        tensorPatterns: [
                            TensorNamePattern(kind: .prefix, text: "lora_unet_double_"),
                            TensorNamePattern(kind: .suffix, text: ".lora_down.weight"),
                        ],
                        shapeHints: [
                            LoRAShapeHint(
                                pattern: TensorNamePattern(kind: .contains, text: "img_attn"), dimension: 1, size: 3072)
                        ])
                ])
        ])
    }

}
