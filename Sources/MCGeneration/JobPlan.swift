import Foundation
import MCEngine
import MCLibrary

/// How many images a job makes and which seed each one uses (D69). The executor asks its plan before it claims a job and
/// before every image. The core edition makes one image per job (``SingleImagePlan``); another edition injects its own
/// plan through ``ExecutorHooks``.
public protocol JobPlan: Sendable {
    /// Images this edition makes for `job`, or nil when it cannot run it (the job then fails with `unsupportedMessage`).
    func imageCount(for job: Job) -> Int?
    /// The seed for image `index` (0-based; equals saved count on resume).
    func seed(for job: Job, index: Int, using rng: inout some RandomNumberGenerator) throws -> UInt32
    /// The failure message of a job `imageCount(for:)` refuses. Such a job fails before any render, keeps the images it
    /// already saved and offers no retry.
    var unsupportedMessage: String { get }
}

/// The core plan: one image per job (D69). A job asking for more (one queued by another edition in a shared library)
/// is refused, and the seed decodes only `random` and `fixed:N`.
public struct SingleImagePlan: JobPlan {
    public static let notice =
        "This job asked for several pictures, which needs the paid edition. The pictures already made are in the gallery."

    public init() {}

    public var unsupportedMessage: String { Self.notice }

    public func imageCount(for job: Job) -> Int? {
        job.batchCount == 1 ? 1 : nil
    }

    /// `random` draws, `fixed:N` repeats N. An `increment:N` row written before D69 or by another edition reaches this plan
    /// only with one image (more are refused by `imageCount`), and its first image always used N, so it runs as `fixed:N`
    /// and an old single-image job keeps its seed.
    public func seed(for job: Job, index: Int, using rng: inout some RandomNumberGenerator) throws -> UInt32 {
        if let policy = SeedPolicy(encoded: job.seedPolicy) {
            return policy.seed(using: &rng)
        }
        if let base = SeedPolicy.legacyIncrementBase(job.seedPolicy) {
            return base
        }
        throw ExecutorError.invalidSeedPolicy(job.seedPolicy)
    }
}

/// Engine work an edition runs while the queue has nothing to claim (D69), for example a one-off measurement. The core
/// has none. The executor runs it with the engine to itself: jobs, model switches and Enhance leases wait until it ends.
public protocol IdleWork: Sendable {
    /// Whether the work should run at the next idle moment. The drain asks before every queue read, so it must be cheap,
    /// and it must turn false once the work has run (or given up), or the drain runs it again.
    func isDue() async -> Bool
    /// Runs the work. It may load and unload any model; the executor re-loads what a job needs. An error is logged and
    /// fails no job; cancellation propagates.
    func run(engine: EngineClient) async throws
}

/// One finished render, reported after its image is saved and before `.imageSaved` is announced (D69).
public struct RenderTiming: Sendable, Equatable {
    public var job: Job
    /// The image's 0-based index in the job.
    public var index: Int
    public var imageID: UUID
    /// From opening the generation stream to its completed frame; model loads are outside it.
    public var seconds: Double
    /// The step total the stream reported, nil when it reported none.
    public var steps: Int?
    /// The LoRA files the engine received.
    public var loraCount: Int
    /// The engine version written into the image's settings.
    public var engineVersion: String?

    public init(
        job: Job, index: Int, imageID: UUID, seconds: Double, steps: Int?, loraCount: Int, engineVersion: String?
    ) {
        self.job = job
        self.index = index
        self.imageID = imageID
        self.seconds = seconds
        self.steps = steps
        self.loraCount = loraCount
        self.engineVersion = engineVersion
    }
}

/// What an edition plugs into the executor (D69). The defaults are the core edition: one image per job, no idle work,
/// no render observer.
public struct ExecutorHooks: Sendable {
    public var plan: any JobPlan
    public var idleWork: (any IdleWork)?
    /// Awaited after each saved image. Best-effort: it cannot fail the job.
    public var renderFinished: (@Sendable (RenderTiming) async -> Void)?

    public init(
        plan: any JobPlan = SingleImagePlan(), idleWork: (any IdleWork)? = nil,
        renderFinished: (@Sendable (RenderTiming) async -> Void)? = nil
    ) {
        self.plan = plan
        self.idleWork = idleWork
        self.renderFinished = renderFinished
    }
}
