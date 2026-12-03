import Foundation
import MCEngine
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
        try await harness.store.renameLoRA(id: lora.id, name: "Renamed")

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
                == JobFailure(
                    message:
                        "LoRA \"Legacy Hidden\" is no longer in your LoRA library. Import it again, then press Try Again.",
                    detail: nil, retryable: true))
        #expect(harness.requests(to: "v1/images/generations").isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.path))

        let reopened = try LibraryStore(
            libraryRoot: harness.modelsRoot.deletingLastPathComponent(), modelsRoot: harness.modelsRoot)
        #expect(try await reopened.loras().isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

}
