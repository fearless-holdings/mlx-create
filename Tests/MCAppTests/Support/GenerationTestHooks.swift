import Foundation
import MCEngine
import MCGeneration
import MCLibrary

@testable import MCApp

/// Idle work for app tests (D69): due until it has run once, and its run loads `modelID` and renders one image, so a
/// test can hold it with a held load or a held generation.
final class ProbeIdleWork: IdleWork, @unchecked Sendable {
    private let lock = NSLock()
    private var started = 0
    let modelID: String

    init(modelID: String) {
        self.modelID = modelID
    }

    var runs: Int { lock.withLock { started } }

    func isDue() async -> Bool { lock.withLock { started == 0 } }

    func run(engine: EngineClient) async throws {
        lock.withLock { started += 1 }
        // Like a real measurement, the work empties the engine first.
        for resident in try await engine.models().filter(\.loaded).map(\.id) {
            try await engine.unload(model: resident)
        }
        try await engine.load(model: modelID)
        for try await _ in engine.generateImage(ImageRequest(model: modelID, prompt: "probe", width: 512, height: 512, seed: 1)) {}
    }
}

/// A plan that makes every image a job asks for, as an edition with several images per job does.
struct MultiImagePlan: JobPlan {
    var unsupportedMessage: String { "unused" }

    func imageCount(for job: Job) -> Int? { job.batchCount }

    func seed(for job: Job, index: Int, using rng: inout some RandomNumberGenerator) throws -> UInt32 {
        guard let policy = SeedPolicy(encoded: job.seedPolicy) else { throw ExecutorError.invalidSeedPolicy(job.seedPolicy) }
        return policy.seed(using: &rng)
    }
}

extension AppHarness {
    /// Makes every composer job ask for `count` images and Chat jobs for the agent's count (up to four), through the
    /// generation hooks an edition with several images per job installs (D69): a multi-image landing scrolls the grid
    /// to the top instead of opening large. Call it before `model.start()`, which installs the executor plan.
    @MainActor
    func makeImagesPerJob(_ count: Int) {
        let store = store
        let composer = model.composer
        model.extensions.generation.executor.plan = MultiImagePlan()
        model.extensions.generation.agentImageLimit = 4
        let app = model
        model.extensions.generation.handlesLanding = { _, planned in
            guard planned > 1 else { return false }
            app.requestGalleryScrollToTop()
            return true
        }
        model.extensions.generation.queueJob = { request in
            let images: Int
            switch request.origin {
            case .composer: images = count
            case .chat(let agentImages): images = agentImages
            }
            return try await store.enqueueJob(
                collectionID: request.collectionID, request: composer.request(for: request.draft), batchCount: images,
                seedPolicy: request.draft.seedPolicy.encoded)
        }
    }
}
