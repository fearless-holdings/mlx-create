import Foundation
import MCEngine
import MCGeneration
import MCLibrary

/// A plan that makes every image a job asks for, as an edition with several images per job does (D69). Seeds: `random`
/// and `fixed:N` as in the core, plus the test-only `step:N`, which gives image `index` the seed N + index so a test can
/// see which index the executor asked for.
struct MultiImagePlan: JobPlan {
    var unsupportedMessage: String { "unused" }

    func imageCount(for job: Job) -> Int? { job.batchCount }

    func seed(for job: Job, index: Int, using rng: inout some RandomNumberGenerator) throws -> UInt32 {
        if let policy = SeedPolicy(encoded: job.seedPolicy) { return policy.seed(using: &rng) }
        let parts = job.seedPolicy.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0] == "step", let base = UInt32(parts[1]) else {
            throw ExecutorError.invalidSeedPolicy(job.seedPolicy)
        }
        return base &+ UInt32(index)
    }
}

/// Idle work for executor tests: due until it has run once (or `runs` reaches `limit`), and each run loads `modelID`
/// and renders one image through the engine, so a test can hold it with a held load or a held generation.
final class ProbeIdleWork: IdleWork, @unchecked Sendable {
    private let lock = NSLock()
    private var started = 0
    private let limit: Int
    let modelID: String

    init(modelID: String, limit: Int = 1) {
        self.modelID = modelID
        self.limit = limit
    }

    var runs: Int { lock.withLock { started } }

    func isDue() async -> Bool { lock.withLock { started < limit } }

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

/// Records every render timing the executor reports.
actor RenderTimingLog {
    private(set) var timings: [RenderTiming] = []
    func record(_ timing: RenderTiming) { timings.append(timing) }
}
