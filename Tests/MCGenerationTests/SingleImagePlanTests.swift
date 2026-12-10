import Foundation
import MCEngine
import MCGeneration
import Testing

@testable import MCLibrary

/// The core's one image per job: the executor's default plan.
@Suite struct SingleImagePlanTests {
    private static let image: @Sendable (Int, EngineStubProtocol.Recorded) -> EngineStubProtocol.Reply = { _, _ in
        .init(status: 200, body: PNGFixture.sseReply(images: 1, width: 512, height: 512), tail: nil)
    }

    @Test func aJobMakesExactlyOneImage() async throws {
        let harness = try await Harness.make(script: Self.image)
        let job = try await harness.enqueue(batch: 1)

        try await harness.executor.drain()

        #expect(try harness.generationSeeds().count == 1)
        #expect(try await harness.store.savedImageCount(jobID: job.id) == 1)
        #expect(try await harness.store.jobs(status: .done).map(\.id) == [job.id])
    }

    /// A multi-image job another edition queued (one image already made) fails before any render, offers no retry, and
    /// keeps the image it saved.
    @Test func aLeftoverMultiImageJobFailsWithTheNoticeAndKeepsItsImages() async throws {
        let harness = try await Harness.make(script: Self.image)
        let job = try await harness.enqueue(batch: 4)
        let saved = try await harness.store.saveImage(
            NewImage(
                collectionID: harness.collectionID, jobID: job.id, pngData: PNGFixture.make(width: 512, height: 512),
                settings: ImageSettings(
                    prompt: "a lighthouse at dusk", modelID: kreaModel, family: "krea-2-turbo", requestedWidth: 512,
                    requestedHeight: 512, seed: 5, width: 512, height: 512, steps: 4)))

        try await harness.executor.drain()

        let failed = try await harness.store.jobs(status: .failed)
        #expect(failed.map(\.id) == [job.id])
        let failure = try #require(failed.first?.failure)
        #expect(
            failure.message
                == "This job asked for several pictures. This edition makes one picture per job; the pictures already made are in the gallery."
        )
        #expect(failure.retryable == false)
        #expect(harness.requests(to: "v1/images/generations").isEmpty)
        #expect(harness.requests(to: "v1/load-model").isEmpty)
        #expect(try await harness.store.savedImageCount(jobID: job.id) == 1)
        #expect(try await harness.store.image(id: saved.id) != nil)
    }

    /// A paused leftover multi-image job fails the same way once the queue resumes, and the next job still runs.
    @Test func aPausedLeftoverMultiImageJobFailsOnResumeAndTheNextJobRuns() async throws {
        let harness = try await Harness.make(script: Self.image)
        await harness.queue.pause()
        let leftover = try await harness.enqueue(batch: 2)
        let next = try await harness.enqueue(batch: 1)
        try await harness.executor.drain()
        try await harness.queue.resume()

        try await harness.executor.drain()

        #expect(try await harness.store.jobs(status: .failed).map(\.id) == [leftover.id])
        #expect(try await harness.store.jobs(status: .done).map(\.id) == [next.id])
        #expect(try harness.generationSeeds().count == 1)
    }

    @Test func aFixedSeedIsTheSeedTheEngineGetsAndTheImageRecords() async throws {
        let harness = try await Harness.make(script: Self.image)
        _ = try await harness.enqueue(batch: 1, seedPolicy: .fixed(4_000_000_123))

        try await harness.executor.drain()

        #expect(try harness.generationSeeds() == [4_000_000_123])
        let image = try #require(try await harness.store.recentImages(collectionID: harness.collectionID, limit: 1).first)
        #expect(image.settings.seed == 4_000_000_123)
    }

    @Test func randomSeedsDifferBetweenJobsAndEachImageRecordsItsOwn() async throws {
        let harness = try await Harness.make(script: Self.image)
        for _ in 0..<3 { _ = try await harness.enqueue(batch: 1, seedPolicy: .random) }

        try await harness.executor.drain()

        let requested = try harness.generationSeeds()
        let saved = try await harness.store.recentImages(collectionID: harness.collectionID, limit: 10)
            .map { UInt32(truncatingIfNeeded: $0.settings.seed) }
        #expect(requested.count == 3)
        #expect(Set(requested).count > 1)
        #expect(saved.sorted() == requested.sorted())
    }

    /// An `increment:N` row with one image written by an older build still runs, with its base seed.
    @Test func aSingleImageIncrementRowRunsWithItsBaseSeed() async throws {
        let harness = try await Harness.make(script: Self.image)
        _ = try await harness.enqueue(batch: 1, encodedSeedPolicy: "increment:100")

        try await harness.executor.drain()

        #expect(try harness.generationSeeds() == [100])
        #expect(try await harness.store.jobs(status: .done).count == 1)
    }

    @Test func anUnreadableSeedPolicyFailsTheJobWithoutRetry() async throws {
        let harness = try await Harness.make(script: Self.image)
        _ = try await harness.enqueue(batch: 1, encodedSeedPolicy: "bogus")

        try await harness.executor.drain()

        let failed = try await harness.store.jobs(status: .failed)
        #expect(failed.count == 1)
        #expect(failed.first?.failure?.retryable == false)
        #expect(harness.requests(to: "v1/images/generations").isEmpty)
    }
}
