import Foundation
import MCEngine
import MCGeneration
import Testing

@testable import MCApp

/// When the on-device calibration starts, skips, and records its baseline (plan U6, KTD9).
@MainActor
final class CalibrationTriggerTests {
    /// An installed image model the edition supplies a reference timing for (D69).
    static let timed = "org/timed"

    static let timedReferences = [timed: ReferenceTiming(width: 512, height: 512, steps: 2, seconds: 1.0)]

    static let timedModels: [(id: String, architecture: String)] = [(timed, "krea2_turbo")]

    static let succeeds: FakeEngine.Script = { _, _ in
        .init(status: 200, body: PNGFixture.sseReply(width: 512, height: 512), tail: nil)
    }

    @Test func firstImageModelWithAReferenceTimingCalibratesWithoutInput() async throws {
        let harness = try await AppHarness.make(
            models: Self.timedModels, script: Self.succeeds, engineVersion: "1.0", referenceTimings: Self.timedReferences)
        await harness.model.start()
        await harness.model.refreshModels()

        try await eventually { try await harness.store.baseline(engineVersion: "1.0") != nil }
        try await eventually { harness.model.isCalibrating == false }
    }

    @Test func aModelWithoutAReferenceTimingNeverCalibrates() async throws {
        let harness = try await AppHarness.make(
            models: [("org/untimed", "krea2_turbo")], script: Self.succeeds, engineVersion: "1.0")
        await harness.model.start()
        await harness.model.refreshModels()
        #expect(harness.model.calibrationTargets().isEmpty)
        _ = try await harness.enqueue(model: "org/untimed", batch: 1)
        await harness.model.startDraining()

        try await eventually { try await harness.store.jobs(status: .done).count == 1 }
        #expect(try await harness.store.baseline(engineVersion: "1.0") == nil)
    }

    @Test func noCalibrationTargetsWhileTheEngineIsFailed() async throws {
        let crash = EngineCrash(
            kind: .outOfMemory, message: "The engine ran out of memory.", detail: "out_of_memory", exit: .code(1))
        let harness = try await AppHarness.make(
            models: Self.timedModels, initialState: { _ in .failed(crash) }, script: Self.succeeds,
            engineVersion: "1.0", referenceTimings: Self.timedReferences)
        await harness.model.start()
        await harness.model.refreshModels()

        #expect(harness.model.calibrationTargets().isEmpty)
        #expect(try await harness.store.baseline(engineVersion: "1.0") == nil)
    }

    @Test func isCalibratingIsTrueWhileTheCalibrationRendersAndFalseAfter() async throws {
        let harness = try await AppHarness.make(
            models: Self.timedModels, script: Self.succeeds, holdLoads: [Self.timed], engineVersion: "1.0",
            referenceTimings: Self.timedReferences)
        await harness.model.start()
        await harness.model.refreshModels()

        try await eventually { harness.model.isCalibrating }
        try await harness.engineHasReceived("v1/load-model")
        EngineStubProtocol.finishHeld(harness.endpoint)

        try await eventually { try await harness.store.baseline(engineVersion: "1.0") != nil }
        try await eventually { harness.model.isCalibrating == false }
    }

    @Test func aBaselineForTheSameEngineVersionIsNotRerun() async throws {
        let first = try await AppHarness.make(
            models: Self.timedModels, script: Self.succeeds, engineVersion: "1.0", referenceTimings: Self.timedReferences)
        await first.model.start()
        await first.model.refreshModels()
        try await eventually { try await first.store.baseline(engineVersion: "1.0") != nil }
        let measuredAt = try await first.store.baseline(engineVersion: "1.0")?.measuredAt

        let second = try await first.relaunch(
            models: Self.timedModels, script: Self.succeeds, engineVersion: "1.0", referenceTimings: Self.timedReferences)
        await second.model.start()
        await second.model.refreshModels()
        _ = try await second.enqueue(model: Self.timed, batch: 1)
        await second.model.startDraining()
        try await eventually { try await second.store.jobs(status: .done).count == 1 }

        #expect(try await second.store.baseline(engineVersion: "1.0")?.measuredAt == measuredAt)
    }

    @Test func aNewerEngineVersionCalibratesAgainAndKeepsTheOlderBaseline() async throws {
        let first = try await AppHarness.make(
            models: Self.timedModels, script: Self.succeeds, engineVersion: "1.0", referenceTimings: Self.timedReferences)
        await first.model.start()
        await first.model.refreshModels()
        try await eventually { try await first.store.baseline(engineVersion: "1.0") != nil }

        let second = try await first.relaunch(
            models: Self.timedModels, script: Self.succeeds, engineVersion: "2.0", referenceTimings: Self.timedReferences)
        await second.model.start()
        await second.model.refreshModels()

        try await eventually { try await second.store.baseline(engineVersion: "2.0") != nil }
        #expect(try await second.store.baseline(engineVersion: "1.0") != nil)
    }
}
