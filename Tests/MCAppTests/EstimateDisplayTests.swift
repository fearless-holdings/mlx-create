import Foundation
import MCGeneration
import Testing

@testable import MCApp
@testable import MCLibrary

/// Speed estimates for the model chip and the composer (plan U7, KTD6).
@MainActor
final class EstimateDisplayTests {
    private func harness(withBaseline: Bool = true, holdLoads: Set<String> = []) async throws -> AppHarness {
        let harness = try await AppHarness.make(
            models: CalibrationTriggerTests.timedModels, script: CalibrationTriggerTests.succeeds,
            holdLoads: holdLoads, engineVersion: "1.0",
            referenceTimings: CalibrationTriggerTests.timedReferences)
        if withBaseline {
            try await harness.store.saveBaseline(
                CalibrationBaseline(
                    engineVersion: "1.0", modelID: CalibrationTriggerTests.timed, width: 512, height: 512, steps: 2,
                    seconds: 2.0, referenceSeconds: 1.0, measuredAt: Date()))
        }
        await harness.model.start()
        return harness
    }

    private func seconds(_ estimate: SpeedEstimate?) -> Double? {
        switch estimate {
        case .measured(let value), .estimated(let value): value
        case nil: nil
        }
    }

    @Test func aRowWithAReferenceTimingAndABaselineShowsAnEstimate() async throws {
        let harness = try await harness()
        await harness.model.refreshModels()
        await harness.model.refreshEstimates()
        #expect(harness.model.modelEstimates[CalibrationTriggerTests.timed] != nil)
    }

    @Test func noBaselineMeansNoEstimate() async throws {
        // Hold the engine load so the first-launch calibration cannot write a baseline while the rows load.
        let harness = try await harness(withBaseline: false, holdLoads: [CalibrationTriggerTests.timed])
        await harness.model.refreshModels()
        try #require(harness.model.referenceTiming(for: CalibrationTriggerTests.timed) != nil)
        await harness.model.refreshEstimates()
        #expect(harness.model.modelEstimates.isEmpty)
        #expect(await harness.model.composerEstimate() == nil)
        EngineStubProtocol.finishHeld(harness.endpoint)
    }

}
