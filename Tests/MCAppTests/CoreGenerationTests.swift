import Foundation
import MCGeneration
import Testing

@testable import MCApp

/// The core edition's generation (D69): one image per job, no idle work, no estimates, no status text, and an agent
/// that may queue one picture per request.
@MainActor @Suite struct CoreGenerationTests {
    @Test func theCoreHooksAreAllAbsent() {
        let hooks = GenerationHooks()
        #expect(hooks.executor.plan is SingleImagePlan)
        #expect(hooks.executor.idleWork == nil)
        #expect(hooks.executor.renderFinished == nil)
        #expect(hooks.queueJob == nil)
        #expect(hooks.composerAccessory == nil)
        #expect(hooks.extraSeedChoices.isEmpty)
        #expect(hooks.composerEstimate == nil)
        #expect(hooks.runningEstimate == nil)
        #expect(hooks.modelEstimate == nil)
        #expect(hooks.maintenanceStatus == nil)
        #expect(hooks.maintenanceDetail == nil)
        #expect(hooks.galleryGrouping == nil)
        #expect(hooks.resultStripOverflow == nil)
        #expect(hooks.queueJobDetail == nil)
        #expect(hooks.handlesLanding == nil)
        #expect(hooks.agentImageLimit == 1)
    }

    @Test func chatMaintenanceShowsTheDetailWhileTheQueueKeepsTheShortStatus() async throws {
        let harness = try await AppHarness.make()
        harness.model.extensions.generation.maintenanceStatus = "Measuring…"
        harness.model.extensions.generation.maintenanceDetail =
            "Measuring this Mac's speed first. This happens once and takes about a minute."
        harness.model.isMaintaining = true

        #expect(harness.model.maintenanceStatus == "Measuring…")
        #expect(
            harness.model.chatMaintenanceStatus
                == "Measuring this Mac's speed first. This happens once and takes about a minute.")

        harness.model.extensions.generation.maintenanceDetail = nil
        #expect(harness.model.chatMaintenanceStatus == "Measuring…")
        harness.model.isMaintaining = false
        #expect(harness.model.chatMaintenanceStatus == nil)
    }

    /// A running job in the core has no estimate (the tile shows step progress only) and the header no status text.
    @Test func aRunningJobHasNoEstimateAndTheHeaderNoStatusText() async throws {
        let harness = try await AppHarness.make(script: { _, _ in
            .init(status: 200, body: PNGFixture.sseHead(steps: 2), tail: PNGFixture.sseTail(width: 512, height: 512))
        })
        let model = harness.model
        await model.start()
        await model.refreshModels()
        model.prompt = "a lighthouse at dusk"

        await model.generate()
        let jobID = try #require(model.selection)
        try await eventually { model.queueJobs.first { $0.id == jobID }?.status == .running }

        #expect(model.queueHeader == .running)
        #expect(model.maintenanceStatus == nil)
        #expect(model.runningEstimateAttempts.isEmpty)
        #expect(model.runningEstimatedSeconds.isEmpty)
        try await harness.engineHasReceived("v1/images/generations")
        EngineStubProtocol.finishHeld(harness.endpoint)
        try await eventually { try await harness.store.jobs(status: .done).count == 1 }
    }

    /// The agent's count cap comes from the hooks: one in the core, the edition's limit within the agent's four.
    @Test func theAgentsCountCapIsOneInTheCoreAndTheEditionsLimitOtherwise() async throws {
        let harness = try await chatHarness()
        let core = await harness.model.chat.buildContext(history: [], newUserText: "two foxes")
        #expect(core.maxCount == 1)

        harness.model.extensions.generation.agentImageLimit = 9
        let edition = await harness.model.chat.buildContext(history: [], newUserText: "two foxes")
        #expect(edition.maxCount == 4)
    }
}
