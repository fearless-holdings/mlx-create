import Foundation
import OSLog

/// The edition's idle work inside the executor's drain (D69). It runs only when the queue has no job to claim, and it
/// creates no job, image or prompt-history row. The core edition has none, so none of this runs there.
extension JobExecutor {
    private static let idleWorkLog = Logger(subsystem: "app.mlx-create", category: "generation")

    /// Whether the edition's idle work is due. The drain asks before it reads the queue, so no suspension separates that
    /// read from the re-check that starts the run.
    func idleWorkDue() async -> Bool {
        guard let work = hooks.idleWork else { return false }
        return await work.isDue()
    }

    /// Runs the idle work when `due`. Returns true when the drain should look at the queue again: the work ran, or a lease
    /// or job started while the queue read was suspended. Returns false when nothing is due.
    func runIdleWorkIfDue(_ due: Bool) async throws -> Bool {
        guard due, let work = hooks.idleWork else { return false }
        // Re-checked in the same synchronous segment that starts the run, so a lease that began during the queue read
        // waits for the next pass instead of sharing the engine with the work.
        guard !enhancerLeaseHeld, currentJobID == nil else { return true }
        hub.send(.maintenanceChanged(true))
        defer { hub.send(.maintenanceChanged(false)) }
        let engine = client
        do {
            // Serialized with model switches, so a job or lease that follows waits for the work to finish.
            try await serialized { try await work.run(engine: engine) }
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            // Failed idle work fails no job. Whether it runs again is the work's own `isDue` decision.
            Self.idleWorkLog.error("Idle work did not finish: \(String(describing: error))")
        }
        return true
    }

    /// Starts the drain when idle work is due. Called when an Enhance lease releases and when the model list changes, so
    /// work that waited is not left until the next queue event.
    public func kickIfIdleWorkDue() async {
        if await idleWorkDue() { start() }
    }
}
