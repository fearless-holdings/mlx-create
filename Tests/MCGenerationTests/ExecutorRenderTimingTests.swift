import Foundation
import MCEngine
import MCGeneration
import MCLibrary
import Testing

@testable import MCLibrary

/// The executor's render observer (D69): one report per saved image, nothing for a render that did not save.
@Suite("JobExecutor render timing") struct ExecutorRenderTimingTests {
    private static let version = "26.10.3"

    /// A generation whose stream reports 3 steps as its total, whatever the request asked for.
    private static let succeeding: @Sendable (Int, EngineStubProtocol.Recorded) -> EngineStubProtocol.Reply = { _, _ in
        .init(status: 200, body: PNGFixture.sseReply(images: 1, width: 512, height: 512, steps: 3), tail: nil)
    }

    private static func request(loras: [LoRAStackEntry]? = nil) -> JobRequest {
        JobRequest(
            modelID: kreaModel, family: "krea-2", prompt: "a lighthouse at dusk", width: 512, height: 512, steps: 4,
            loras: loras)
    }

    @Test func aSavedImageReportsItsStreamTotalFilesSentIndexAndEngineVersion() async throws {
        let log = RenderTimingLog()
        let harness = try await Harness.make(
            engineVersion: Self.version, renderFinished: { await log.record($0) }, script: Self.succeeding)
        let user = try await harness.installLoRA(name: "Pixel art", weight: 0.8)
        let queued = try await harness.insertQueuedJobSkippingChecks(Self.request(loras: [user]))

        try await harness.executor.drain()

        let timings = await log.timings
        #expect(timings.count == 1)
        let timing = try #require(timings.first)
        let image = try #require(try await harness.store.recentImages(collectionID: harness.collectionID, limit: 1).first)
        #expect(timing.job.id == queued.id)
        #expect(timing.index == 0)
        #expect(timing.imageID == image.id)
        #expect(timing.steps == 3)
        #expect(timing.loraCount == 1)
        #expect(timing.engineVersion == Self.version)
        #expect(timing.seconds >= 0)
    }

    @Test func eachImageOfAMultiImageJobReportsItsOwnIndex() async throws {
        let log = RenderTimingLog()
        let harness = try await Harness.make(
            plan: MultiImagePlan(), renderFinished: { await log.record($0) }, script: Self.succeeding)
        _ = try await harness.enqueue(batch: 2)

        try await harness.executor.drain()

        #expect(await log.timings.map(\.index) == [0, 1])
    }

    @Test func aCancelledGenerationReportsNothing() async throws {
        let log = RenderTimingLog()
        // Progress arrives and the completion never does, so the generation is still open when it is cancelled.
        let harness = try await Harness.make(
            engineVersion: Self.version, renderFinished: { await log.record($0) },
            script: { _, _ in .init(status: 200, body: PNGFixture.sseHead(steps: 4), tail: Data()) })
        let queued = try await harness.insertQueuedJobSkippingChecks(Self.request())
        let run = Task { try await harness.executor.drain() }

        try await eventually { harness.requests(to: "v1/images/generations").count == 1 }
        try await harness.executor.cancel(queued.id)
        EngineStubProtocol.finishHeld(harness.endpoint)
        try await run.value

        #expect(try await harness.store.jobs(status: .cancelled).count == 1)
        #expect(await log.timings.isEmpty)
    }

    @Test func aFailedGenerationReportsNothing() async throws {
        let log = RenderTimingLog()
        let harness = try await Harness.make(
            engineVersion: Self.version, renderFinished: { await log.record($0) },
            script: { _, _ in
                .init(
                    status: 400,
                    body: Data(#"{"error":{"message":"bad request","type":"invalid_request_error"}}"#.utf8), tail: nil)
            })
        _ = try await harness.insertQueuedJobSkippingChecks(Self.request())

        try await harness.executor.drain()

        #expect(try await harness.store.jobs(status: .failed).count == 1)
        #expect(await log.timings.isEmpty)
    }
}
