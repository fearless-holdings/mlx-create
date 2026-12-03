import Foundation
import MCEngine
import MCGeneration
import Testing

@testable import MCLibrary

/// A complete 512x512 generation with its PNG.
private func completeGeneration(_: Int, _: EngineStubProtocol.Recorded) -> EngineStubProtocol.Reply {
    .init(status: 200, body: PNGFixture.sseReply(images: 1, width: 512, height: 512), tail: nil)
}

/// The first generation is held: its progress is delivered and the connection stays open until `finishHeld`.
private func holdFirstGeneration(_ number: Int, _ request: EngineStubProtocol.Recorded) -> EngineStubProtocol.Reply {
    guard number == 1 else { return completeGeneration(number, request) }
    return .init(status: 200, body: PNGFixture.sseHead(), tail: PNGFixture.sseTail(width: 512, height: 512))
}

/// The first generation ends after its progress events, without `complete`, the way a dropped stream does.
private func dropFirstGeneration(_ number: Int, _ request: EngineStubProtocol.Recorded) -> EngineStubProtocol.Reply {
    guard number == 1 else { return completeGeneration(number, request) }
    return .init(status: 200, body: PNGFixture.sseHead(), tail: nil)
}

/// Records the `maintenanceChanged` values one subscriber sees, in arrival order.
private actor MaintenanceChanges {
    private(set) var values: [Bool] = []
    func record(_ running: Bool) { values.append(running) }
}

/// Subscribes now, so no event emitted after this call is missed.
private func watchMaintenance(_ executor: JobExecutor) -> MaintenanceChanges {
    let log = MaintenanceChanges()
    let stream = executor.events
    Task {
        for await event in stream {
            if case .maintenanceChanged(let running) = event { await log.record(running) }
        }
    }
    return log
}

/// Records every event one subscriber sees, in arrival order.
private actor EventRecorder {
    private(set) var events: [ExecutorEvent] = []
    func record(_ event: ExecutorEvent) { events.append(event) }
}

/// A one-shot gate: `wait` returns once `release` has run, whether before or after the wait begins.
private actor OneShotGate {
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if released { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        released = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

/// The number of engine calls whose index satisfies `position` and which are generations.
private func generationCount(_ calls: [String], where position: (Int) -> Bool) -> Int {
    calls.enumerated().filter { position($0.offset) && $0.element.hasPrefix("generate") }.count
}

/// The edition's idle work inside the executor's drain (D69): it runs only with nothing to claim, owns the engine while
/// it runs, and announces itself with `maintenanceChanged`. The probe work loads its model and renders once.
@Suite("Idle work in the executor drain") struct ExecutorIdleWorkTests {
    @Test func withoutIdleWorkAnIdleDrainTouchesNothing() async throws {
        let harness = try await Harness.make(script: completeGeneration)
        let changes = watchMaintenance(harness.executor)

        try await harness.executor.drain()

        try await Task.sleep(for: .milliseconds(50))
        #expect(await changes.values.isEmpty)
        #expect(harness.engineCalls().isEmpty)
    }

    @Test func anIdleQueueRunsDueWorkOnceThenQueuedJobsRunAsUsual() async throws {
        let work = ProbeIdleWork(modelID: otherModel)
        let harness = try await Harness.make(idleWork: work, script: completeGeneration)
        let changes = watchMaintenance(harness.executor)

        await harness.executor.start()
        try await eventually { await changes.values == [true, false] }
        #expect(work.runs == 1)

        _ = try await harness.enqueue(batch: 1)
        await harness.executor.start()
        try await eventually { try await harness.store.jobs(status: .done).count == 1 }
        #expect(work.runs == 1)
        #expect(await changes.values == [true, false])
    }

    /// Queued jobs run before due work, and a job queued while the work runs goes after it.
    @Test func dueWorkWaitsForEveryQueuedJobAndLaterJobsGoAfterIt() async throws {
        let harness = try await Harness.make(
            heldLoadModels: [otherModel], idleWork: ProbeIdleWork(modelID: otherModel), script: holdFirstGeneration)
        let changes = watchMaintenance(harness.executor)
        for _ in 0..<3 { _ = try await harness.enqueue(batch: 1) }

        await harness.executor.start()
        try await eventually { harness.requests(to: "v1/images/generations").count == 1 }
        #expect(await changes.values.isEmpty)

        EngineStubProtocol.finishHeld(harness.endpoint)
        try await eventually { await changes.values == [true] }
        try await eventually { harness.engineCalls().contains("load \(otherModel)") }
        #expect(try await harness.store.jobs(status: .done).count == 3)

        _ = try await harness.enqueue(batch: 1)
        EngineStubProtocol.finishHeld(harness.endpoint)
        try await eventually { await changes.values == [true, false] }
        try await eventually { try await harness.store.jobs(status: .done).count == 4 }

        let calls = harness.engineCalls()
        let workLoad = try #require(calls.firstIndex(of: "load \(otherModel)"))
        let lateLoad = try #require(calls.lastIndex(of: "load \(kreaModel)"))
        #expect(lateLoad > workLoad)
        #expect(generationCount(calls) { $0 < workLoad } == 3)
    }

    /// An Enhance lease held when the work becomes due: the work starts only after the lease releases.
    @Test func dueWorkWaitsForAnEnhanceLeaseHeldWhenItBecomesDue() async throws {
        let harness = try await Harness.make(
            heldLoadModels: [otherModel], idleWork: ProbeIdleWork(modelID: otherModel), script: completeGeneration)
        let changes = watchMaintenance(harness.executor)
        let executor = harness.executor
        let gate = OneShotGate()
        let lease = Task { () async throws -> Int in
            try await executor.withEnhancerLease(enhancerModelID: enhancerModel) { () async throws -> Int in
                await gate.wait()
                return 7
            }
        }
        try await eventually { harness.engineCalls().contains("load \(enhancerModel)") }

        await executor.start()
        try await Task.sleep(for: .milliseconds(100))
        #expect(await changes.values.isEmpty)
        #expect(!harness.engineCalls().contains("load \(otherModel)"))

        await gate.release()
        #expect(try await lease.value == 7)
        try await eventually { await changes.values == [true] }
        try await eventually { harness.engineCalls().contains("load \(otherModel)") }
        EngineStubProtocol.finishHeld(harness.endpoint)
        try await eventually { await changes.values == [true, false] }

        let calls = harness.engineCalls()
        let unload = try #require(calls.firstIndex(of: "unload \(enhancerModel)"))
        let workLoad = try #require(calls.firstIndex(of: "load \(otherModel)"))
        #expect(unload < workLoad)
    }

    /// An Enhance lease requested while the work runs starts only after it ends.
    @Test func anEnhanceLeaseRequestedDuringTheWorkStartsAfterIt() async throws {
        let harness = try await Harness.make(
            heldLoadModels: [otherModel], idleWork: ProbeIdleWork(modelID: otherModel), script: completeGeneration)
        let changes = watchMaintenance(harness.executor)
        let executor = harness.executor

        await executor.start()
        try await eventually { harness.engineCalls().contains("load \(otherModel)") }
        let lease = Task { () async throws -> Int in
            try await executor.withEnhancerLease(enhancerModelID: enhancerModel) { () async throws -> Int in 1 }
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!harness.engineCalls().contains("load \(enhancerModel)"))
        #expect(await changes.values == [true])

        EngineStubProtocol.finishHeld(harness.endpoint)
        #expect(try await lease.value == 1)
        try await eventually { await changes.values == [true, false] }

        let calls = harness.engineCalls()
        let lastRender = try #require(calls.lastIndex { $0.hasPrefix("generate") })
        let enhancerLoad = try #require(calls.firstIndex(of: "load \(enhancerModel)"))
        #expect(lastRender < enhancerLoad)
    }

    @Test func aPausedQueueWithNothingQueuedStillRunsDueWork() async throws {
        let work = ProbeIdleWork(modelID: kreaModel)
        let harness = try await Harness.make(idleWork: work, script: completeGeneration)
        let changes = watchMaintenance(harness.executor)
        await harness.queue.pause()

        await harness.executor.start()
        try await eventually { await changes.values == [true, false] }
        #expect(work.runs == 1)
        #expect(await harness.queue.isPauseRequested)
    }

    /// A paused queue that still holds a job runs no idle work, and the job is neither run nor lost.
    @Test func aPausedQueueWithAQueuedJobRunsNoWork() async throws {
        let work = ProbeIdleWork(modelID: kreaModel)
        let harness = try await Harness.make(idleWork: work, script: completeGeneration)
        let changes = watchMaintenance(harness.executor)
        await harness.queue.pause()
        _ = try await harness.enqueue(batch: 1)

        await harness.executor.start()
        try await Task.sleep(for: .milliseconds(100))

        #expect(await changes.values.isEmpty)
        #expect(work.runs == 0)
        #expect(harness.requests(to: "v1/images/generations").isEmpty)
        let queued = try await harness.store.jobs(status: .queued).count
        let paused = try await harness.store.jobs(status: .paused).count
        #expect(queued + paused == 1)
    }

    /// The work creates no job, image or prompt-history row, and emits no job or image event.
    @Test func idleWorkCreatesNoRowsAndNoJobEvents() async throws {
        let harness = try await Harness.make(idleWork: ProbeIdleWork(modelID: kreaModel), script: completeGeneration)
        let changes = watchMaintenance(harness.executor)
        let log = EventRecorder()
        let stream = harness.executor.events
        Task { for await event in stream { await log.record(event) } }

        await harness.executor.start()
        try await eventually { await changes.values == [true, false] }
        try await eventually { await log.events.contains(.maintenanceChanged(false)) }

        for status in JobStatus.allCases {
            #expect(try await harness.store.jobs(status: status).isEmpty)
        }
        #expect(try await harness.store.recentImages(collectionID: harness.collectionID, limit: 10).isEmpty)
        #expect(try await harness.store.promptHistory(collectionID: harness.collectionID).isEmpty)
        let rowEvents = await log.events.filter { event -> Bool in
            if case .jobChanged = event { return true }
            if case .imageSaved = event { return true }
            return false
        }
        #expect(rowEvents.isEmpty)
    }

    /// Failed work fails no job: the flag clears and a job queued meanwhile still runs.
    @Test func failedWorkFailsNoJobAndTheQueuedJobStillRuns() async throws {
        let harness = try await Harness.make(
            heldLoadModels: [otherModel], idleWork: ProbeIdleWork(modelID: otherModel), script: dropFirstGeneration)
        let changes = watchMaintenance(harness.executor)

        await harness.executor.start()
        try await eventually { await changes.values == [true] }
        try await eventually { harness.engineCalls().contains("load \(otherModel)") }
        _ = try await harness.enqueue(batch: 1)
        EngineStubProtocol.finishHeld(harness.endpoint)

        try await eventually { try await harness.store.jobs(status: .done).count == 1 }
        try await eventually { await changes.values == [true, false] }
        #expect(try await harness.store.jobs(status: .failed).isEmpty)
    }

    /// `selectModel` during the work waits for it, then applies the selection.
    @Test func aModelSelectionDuringTheWorkWaitsForItThenApplies() async throws {
        let harness = try await Harness.make(
            heldLoadModels: [otherModel], idleWork: ProbeIdleWork(modelID: otherModel), script: completeGeneration)
        let changes = watchMaintenance(harness.executor)
        let executor = harness.executor

        await executor.start()
        try await eventually { harness.engineCalls().contains("load \(otherModel)") }
        let selection = Task { try await executor.selectModel(kreaModel) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!harness.engineCalls().contains("load \(kreaModel)"))

        EngineStubProtocol.finishHeld(harness.endpoint)
        try await selection.value
        try await eventually { await changes.values == [true, false] }

        let calls = harness.engineCalls()
        let lastRender = try #require(calls.lastIndex { $0.hasPrefix("generate") })
        let selected = try #require(calls.lastIndex(of: "load \(kreaModel)"))
        #expect(selected > lastRender)
    }
}
