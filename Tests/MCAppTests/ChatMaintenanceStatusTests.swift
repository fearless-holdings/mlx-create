import Foundation
import MCEngine
import MCGeneration
import Testing

@testable import MCApp

/// A thinking turn's status shows the edition's maintenance text while its idle work runs, and returns to the ordinary
/// line when the work ends (D69). `chatImageHeld` holds every render — the work's and the turn's — so each can be
/// released in order.
private let maintenancePlan =
    #"{"intent":"","text":"One fox coming up.","action":"generate","model":"m1","prompt":"a fox","size":"square","seed":"new","loras":[],"count":1}"#

@MainActor @Suite struct ChatMaintenanceStatusTests {
    private static let status = "Measuring…"
    private static let detail = "Measuring this Mac's speed first. This happens once and takes about a minute."

    private func imageCalls(_ harness: AppHarness) -> Int {
        EngineStubProtocol.requests(harness.endpoint).filter { $0.path.hasPrefix("v1/images") }.count
    }

    @Test func aThinkingTurnShowsTheMaintenanceStatusUntilTheWorkEnds() async throws {
        var generation = GenerationHooks()
        generation.executor.idleWork = ProbeIdleWork(modelID: kreaModel)
        generation.maintenanceStatus = Self.status
        generation.maintenanceDetail = Self.detail
        let harness = try await chatHarness(
            script: chatImageHeld, chat: { _, _ in heldPlanReply(maintenancePlan) }, generation: generation)
        try await eventually { harness.model.isMaintaining }
        let chat = harness.model.chat!

        await chat.send(text: "a fox")
        try await eventually { chat.phase == .thinking }
        #expect(chat.status == .maintenance(Self.detail))
        #expect(harness.model.queueHeader == .maintenance(Self.status))

        try await eventually { self.imageCalls(harness) >= 1 }
        EngineStubProtocol.finishHeld(harness.endpoint)
        try await eventually { !harness.model.isMaintaining }
        try await eventually { chat.status == .thinking }

        // The plan, then the held job render, then the check's held reply. The render's baseline is taken before the
        // plan is released: read after, a fast render could already be counted and the wait would miss it.
        try await harness.engineHasReceived(agentChatPath)
        let seen = imageCalls(harness)
        EngineStubProtocol.finishHeld(harness.endpoint)
        try await eventually(timeout: .seconds(30)) { self.imageCalls(harness) > seen }
        EngineStubProtocol.finishHeld(harness.endpoint)
        try await harness.engineHasReceived(agentChatPath, count: 2)
        EngineStubProtocol.finishHeld(harness.endpoint)
        try await eventually { chat.phase == .idle }
    }
}
