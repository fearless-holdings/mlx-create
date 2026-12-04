import Foundation
import MCGeneration
import Testing

@testable import MCApp

/// The queue header shows the edition's maintenance status while its idle work renders, with no pause or resume
/// control (D69). The core has no idle work and no status text.
@MainActor
final class MaintenanceHeaderTests {
    private static let status = "Measuring this Mac's speed…"

    private static let succeeds: FakeEngine.Script = { _, _ in
        .init(status: 200, body: PNGFixture.sseReply(width: 512, height: 512), tail: nil)
    }

    @Test func headerShowsTheMaintenanceStatusWhileIdleWorkRunsAndReturnsAfter() async throws {
        var generation = GenerationHooks()
        generation.executor.idleWork = ProbeIdleWork(modelID: kreaModel)
        generation.maintenanceStatus = Self.status
        let harness = try await AppHarness.make(script: Self.succeeds, holdLoads: [kreaModel], generation: generation)
        await harness.model.start()

        try await eventually { harness.model.queueHeader == .maintenance(Self.status) }
        // On a fresh library nothing is queued or in the gallery, yet the window must show the strip for this state.
        #expect(harness.model.showsQueueStrip)
        #expect(!harness.model.queueHeader.offersPause)
        #expect(!harness.model.queueHeader.offersResume)

        try await harness.engineHasReceived("v1/load-model")
        EngineStubProtocol.finishHeld(harness.endpoint)
        try await eventually { harness.model.isMaintaining == false }
        try await eventually { harness.model.queueHeader == .idle }
    }

    /// Idle work without a status text changes nothing the user sees.
    @Test func idleWorkWithoutAStatusTextLeavesTheHeaderIdle() async throws {
        var generation = GenerationHooks()
        let work = ProbeIdleWork(modelID: kreaModel)
        generation.executor.idleWork = work
        let harness = try await AppHarness.make(script: Self.succeeds, holdLoads: [kreaModel], generation: generation)
        await harness.model.start()

        try await eventually { harness.model.isMaintaining }
        #expect(harness.model.queueHeader == .idle)
        #expect(!harness.model.showsQueueStrip)
        try await harness.engineHasReceived("v1/load-model")
        EngineStubProtocol.finishHeld(harness.endpoint)
        try await eventually { harness.model.isMaintaining == false }
    }

    @Test func aRunningJobKeepsItsHeaderEvenWhileMaintenanceRuns() {
        #expect(QueuePresentation.header(isRunning: true, pauseRequested: false, maintenanceStatus: Self.status) == .running)
        #expect(QueuePresentation.header(isRunning: true, pauseRequested: true, maintenanceStatus: Self.status) == .pausing)
    }

    @Test func maintenanceTakesPrecedenceOverIdleAndPausedButNotRunning() {
        #expect(
            QueuePresentation.header(isRunning: false, pauseRequested: false, maintenanceStatus: Self.status)
                == .maintenance(Self.status))
        #expect(
            QueuePresentation.header(isRunning: false, pauseRequested: true, maintenanceStatus: Self.status)
                == .maintenance(Self.status))
        #expect(QueuePresentation.header(isRunning: false, pauseRequested: true, maintenanceStatus: nil) == .paused)
    }

    @Test func onlyTheRunningAndPausedHeadersOfferControls() {
        #expect(QueueHeader.running.offersPause)
        #expect(QueueHeader.paused.offersResume)
        for header in [QueueHeader.idle, .pausing, .maintenance(Self.status)] {
            #expect(!header.offersPause)
            #expect(!header.offersResume)
        }
    }
}
