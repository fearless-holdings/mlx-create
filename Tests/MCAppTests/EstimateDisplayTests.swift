import Foundation
import MCCatalog
import MCGeneration
import Testing

@testable import MCApp
@testable import MCLibrary

/// Speed estimates for the browser rows and the composer (plan U7, KTD6).
@MainActor
final class EstimateDisplayTests {
    private func harness(withBaseline: Bool = true, holdLoads: Set<String> = []) async throws -> AppHarness {
        let harness = try await AppHarness.make(
            models: CalibrationTriggerTests.timedModels, script: CalibrationTriggerTests.succeeds,
            catalog: CalibrationTriggerTests.timedCatalog, holdLoads: holdLoads, engineVersion: "1.0")
        if withBaseline {
            try await harness.store.saveBaseline(
                CalibrationBaseline(
                    engineVersion: "1.0", modelID: CalibrationTriggerTests.timed.repo, width: 512, height: 512, steps: 2,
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
        #expect(harness.model.browser.estimates[CalibrationTriggerTests.timed.repo] != nil)
    }

    @Test func noBaselineMeansNoEstimate() async throws {
        // Hold the engine load so the first-launch calibration cannot write a baseline while the rows load.
        let harness = try await harness(withBaseline: false, holdLoads: [CalibrationTriggerTests.timed.repo])
        await harness.model.refreshModels()
        try #require(harness.model.browser.rows.contains { $0.model?.referenceTiming != nil })
        await harness.model.refreshEstimates()
        #expect(harness.model.browser.estimates.isEmpty)
        #expect(await harness.model.composerEstimate() == nil)
        EngineStubProtocol.finishHeld(harness.endpoint)
    }

}
