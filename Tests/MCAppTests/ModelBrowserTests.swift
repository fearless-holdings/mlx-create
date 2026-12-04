import Foundation
import MCCatalog
import MCEngine
import MCFamilies
import MCGeneration
import MCLibrary
import MCModels
import Testing

@testable import MCApp

/// The installer's transport double. Each request follows the next scripted outcome; the last outcome repeats.
/// Partials behave as on disk: a failure or a cancel keeps them, a completion removes them.
final class ScriptedTransport: ModelTransport, @unchecked Sendable {
    enum Outcome: Sendable {
        case completes
        case fails(InstallError)
        /// Reports one download event and never finishes, so only cancellation ends the install.
        case holds
    }

    let modelsRoot: URL
    private let lock = NSLock()
    private let outcomes: [Outcome]
    private var partials: [String: StagedInstall]
    private var requested: [InstallPlan] = []
    private var publishHook: (@Sendable (InstallPlan) -> Void)?

    init(modelsRoot: URL, outcomes: [Outcome], staged: [StagedInstall] = []) {
        self.modelsRoot = modelsRoot
        self.outcomes = outcomes
        partials = Dictionary(uniqueKeysWithValues: staged.map { ($0.plan.modelID, $0) })
    }

    var requests: [InstallPlan] { lock.withLock { requested } }

    /// Runs just before a completing request reports `installed`, as if the engine were about to see the new folder.
    func onPublish(_ hook: @escaping @Sendable (InstallPlan) -> Void) {
        lock.withLock { publishHook = hook }
    }

    func install(_ plan: InstallPlan) -> InstallRun {
        let (outcome, hook) = lock.withLock { () -> (Outcome, (@Sendable (InstallPlan) -> Void)?) in
            requested.append(plan)
            return (outcomes[min(requested.count - 1, outcomes.count - 1)], publishHook)
        }
        switch outcome {
        case .completes:
            publishFolder(plan)
            hook?(plan)
            lock.withLock { partials[plan.modelID] = nil }
            let events = AsyncStream<InstallEvent> { continuation in
                continuation.yield(InstallEvent(phase: .installed, bytesDone: plan.totalBytes, bytesTotal: plan.totalBytes))
                continuation.finish()
            }
            return InstallRun(events: events, cancel: {})
        case .fails(let error):
            keepPartial(plan)
            let events = AsyncStream<InstallEvent> { continuation in
                continuation.yield(InstallEvent(phase: .failed(error), bytesDone: 0, bytesTotal: plan.totalBytes))
                continuation.finish()
            }
            return InstallRun(events: events, cancel: {})
        case .holds:
            keepPartial(plan)
            let (events, continuation) = AsyncStream.makeStream(of: InstallEvent.self)
            continuation.yield(
                InstallEvent(
                    phase: .downloading, bytesDone: 1024, bytesTotal: plan.totalBytes, currentFile: plan.files[0].path))
            // As the downloader does when cancelled before publishing: the install ends cancelled, partials kept.
            return InstallRun(
                events: events,
                cancel: {
                    continuation.yield(InstallEvent(phase: .cancelled, bytesDone: 1024, bytesTotal: plan.totalBytes))
                    continuation.finish()
                })
        }
    }

    func destination(for plan: InstallPlan) -> URL {
        plan.repo.split(separator: "/").reduce(modelsRoot.appending(path: "Weights", directoryHint: .isDirectory)) {
            $0.appending(path: String($1), directoryHint: .isDirectory)
        }
    }

    /// Writes the folder a finished install leaves in `Weights/`, as the downloader publishes it.
    func publishFolder(_ plan: InstallPlan) {
        let folder = destination(for: plan)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in plan.files {
            try? Data(repeating: 1, count: Int(file.size)).write(to: folder.appending(path: file.path))
        }
    }

    func stagedInstalls() -> [StagedInstall] {
        lock.withLock { Array(partials.values) }
    }

    private func keepPartial(_ plan: InstallPlan) {
        let directory = modelsRoot.appending(path: ".partial/\(plan.id)", directoryHint: .isDirectory)
        lock.withLock {
            partials[plan.modelID] = StagedInstall(plan: plan, directory: directory, bytesOnDisk: 0)
        }
    }
}

enum BrowserFixture {
    static let hash = String(repeating: "3", count: 64)
    static let acceptedAt = Date(timeIntervalSince1970: 1_790_000_000)
    static let workingSetGB = 11.9

    static let files = [
        CatalogFile(path: "config.json", size: 1024, sha256: hash),
        CatalogFile(path: "model.safetensors", size: 2048, sha256: hash),
    ]

    /// Fits the Mac: 8 GB against an 11.9 GB working set.
    static let alpha = CatalogModel(
        id: "alpha-4bit", family: "krea-2-turbo", name: "Alpha", quantization: "4-bit", repo: "org/alpha",
        revision: String(repeating: "a", count: 40), downloadBytes: 3072, ramGB: 8,
        license: CatalogLicense(
            id: "license-alpha", name: "Alpha License", url: "https://example.com/alpha", commercialUse: true,
            version: "1", summary: "Commercial use only under US$1,000,000 revenue. Deployments must filter content."),
        files: files)

    /// Exceeds the Mac: the engine's 17.6 GB need against 11.9 GB.
    static let beta = CatalogModel(
        id: "beta-8bit", family: "krea-2-turbo", name: "Beta", quantization: "8-bit", repo: "org/beta",
        revision: String(repeating: "b", count: 40), downloadBytes: 3072, ramGB: 17.6,
        license: CatalogLicense(
            id: "license-beta", name: "Beta License", url: "https://example.com/beta", commercialUse: false,
            version: "2", summary: "Research use only."),
        files: files)

    static let catalog = Catalog(schemaVersion: 1, sequence: 3, issuedAt: acceptedAt, models: [alpha, beta])

    /// A chat model with no family record: its family string names nothing in the registry, on purpose.
    static let enhancer = CatalogModel(
        id: "enhancer-4bit", family: "prompt-enhancer", name: "Enhancer", quantization: "4-bit", repo: "org/enhancer",
        revision: String(repeating: "c", count: 40), downloadBytes: 3072, ramGB: 3,
        license: CatalogLicense(
            id: "license-enhancer", name: "Enhancer License", url: "https://example.com/enhancer", commercialUse: true,
            version: "1", summary: "Commercial use is allowed."),
        files: files, kind: .enhancer)

    static let catalogWithEnhancer = Catalog(
        schemaVersion: 1, sequence: 4, issuedAt: acceptedAt, models: [alpha, beta, enhancer])

    /// The Chat-mode vision LLM (D58): another chat model, in its own group after the enhancers.
    static let agent = CatalogModel(
        id: "agent-5bit", family: "gemma4", name: "Agent", quantization: "5-bit", repo: "org/agent",
        revision: String(repeating: "d", count: 40), downloadBytes: 3072, ramGB: 6.1,
        license: CatalogLicense(
            id: "license-agent", name: "Agent License", url: "https://example.com/agent", commercialUse: true,
            version: "1", summary: "Commercial use is allowed."),
        files: files, kind: .agent)

    static let catalogWithAgent = Catalog(
        schemaVersion: 1, sequence: 5, issuedAt: acceptedAt, models: [alpha, beta, enhancer, agent])

    static func alphaRecord() -> InstalledModelRecord {
        InstalledModelRecord(
            modelID: alpha.id, family: alpha.family, repo: alpha.repo, revision: alpha.revision, catalogSequence: 3,
            files: files.map { .init(path: $0.path, size: $0.size, sha256: $0.sha256) },
            licenseID: alpha.license.id, licenseVersion: alpha.license.version, acceptedAt: acceptedAt,
            installedAt: acceptedAt)
    }

    /// The record a finished agent install leaves, as `alphaRecord()` is for alpha.
    static func agentRecord() -> InstalledModelRecord {
        InstalledModelRecord(
            modelID: agent.id, family: agent.family, repo: agent.repo, revision: agent.revision, catalogSequence: 5,
            files: files.map { .init(path: $0.path, size: $0.size, sha256: $0.sha256) },
            licenseID: agent.license.id, licenseVersion: agent.license.version, acceptedAt: acceptedAt,
            installedAt: acceptedAt)
    }
}

/// The body of `GET /v1/models`, decoded the way the engine client decodes it.
private struct EngineListing: Decodable {
    let data: [ModelEntry]
}

/// A browser model over a real library and a scripted installer. Nothing reaches the network or the engine.
@MainActor
struct BrowserRig {
    let root: URL
    let transport: ScriptedTransport
    let browser: ModelBrowserModel

    var weightsRoot: URL { root.appending(path: "Models/Weights", directoryHint: .isDirectory) }

    static func make(
        outcomes: [ScriptedTransport.Outcome] = [.completes],
        staged: [StagedInstall] = [],
        engineIDs: Set<String> = [],
        installedAlpha: Bool = false,
        workingSetGB: Double? = BrowserFixture.workingSetGB,
        catalog: Catalog = BrowserFixture.catalog
    ) async throws -> BrowserRig {
        let root = FileManager.default.temporaryDirectory.appending(path: "browser-\(UUID().uuidString)")
        let store = try LibraryStore(libraryRoot: root, modelsRoot: root.appending(path: "Models"))
        let transport = ScriptedTransport(
            modelsRoot: root.appending(path: "Models", directoryHint: .isDirectory), outcomes: outcomes, staged: staged)
        let installs = InstallCoordinator(catalog: catalog, store: store, transport: transport, rescan: {})
        if installedAlpha {
            transport.publishFolder(InstallCoordinator.plan(for: BrowserFixture.alpha))
            try await store.recordInstalledModel(BrowserFixture.alphaRecord())
        }
        let browser = ModelBrowserModel(
            catalog: catalog, installs: installs,
            weightsRoot: root.appending(path: "Models/Weights", directoryHint: .isDirectory),
            workingSetGB: workingSetGB, engineModelIDs: engineIDs, license: LicensePrompt())
        return BrowserRig(root: root, transport: transport, browser: browser)
    }
}

@MainActor
func browserRow(_ rows: [ModelBrowserRow], _ id: String) -> ModelBrowserRow? {
    rows.first { $0.id == id }
}

@MainActor
@Suite struct ModelBrowserTests {
    @Test func installedAvailableAndUnverifiedRowsFollowTheRecordAndTheFolders() async throws {
        let rig = try await BrowserRig.make(engineIDs: [BrowserFixture.alpha.repo], installedAlpha: true)
        try FileManager.default.createDirectory(
            at: rig.weightsRoot.appending(path: "org/third", directoryHint: .isDirectory), withIntermediateDirectories: true)

        await rig.browser.refresh()

        let rows = rig.browser.rows
        #expect(rows.count == 3)
        #expect(browserRow(rows, BrowserFixture.alpha.id)?.state == .installed(inEngine: true))
        #expect(browserRow(rows, BrowserFixture.beta.id)?.state == .available)
        let unverified = try #require(rows.first { $0.id != BrowserFixture.alpha.id && $0.id != BrowserFixture.beta.id })
        guard case .unverified = unverified.state else {
            Issue.record("a folder without a record must read as unverified")
            return
        }
        #expect(unverified.action == nil, "unverified folders offer no Install")
    }

    @Test func flatFolderNamedLikeTheRepoIsUnverifiedWithoutInstall() async throws {
        let rig = try await BrowserRig.make()
        let flat = rig.weightsRoot.appending(path: "alpha", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: flat.appending(path: "transformer", directoryHint: .isDirectory), withIntermediateDirectories: true)

        await rig.browser.refresh()

        let rows = rig.browser.rows
        #expect(rows.count == 2, "the flat folder must not add a second row or a row for its subfolders")
        #expect(Set(rows.map(\.id)).count == rows.count)
        let alpha = try #require(browserRow(rows, BrowserFixture.alpha.id))
        #expect(alpha.state == .unverified(path: flat.path))
        #expect(alpha.title == BrowserFixture.alpha.name)
        #expect(alpha.action == nil, "a flat folder is never overwritten, so no Install")
        #expect(alpha.canAct == false)
    }

    @Test func orgRepoFolderWithoutRecordIsUnverifiedWithoutInstall() async throws {
        let rig = try await BrowserRig.make()
        try FileManager.default.createDirectory(
            at: rig.weightsRoot.appending(path: "org/alpha", directoryHint: .isDirectory), withIntermediateDirectories: true)

        await rig.browser.refresh()

        let rows = rig.browser.rows
        #expect(rows.count == 2)
        let alpha = try #require(browserRow(rows, BrowserFixture.alpha.id))
        guard case .unverified = alpha.state else {
            Issue.record("an org/repo folder without a record must read as unverified")
            return
        }
        #expect(alpha.action == nil)
    }

    @Test func flatFolderWithARecordReadsAsInstalled() async throws {
        let rig = try await BrowserRig.make(engineIDs: [BrowserFixture.alpha.repo], installedAlpha: true)
        try FileManager.default.createDirectory(
            at: rig.weightsRoot.appending(path: "alpha", directoryHint: .isDirectory), withIntermediateDirectories: true)

        await rig.browser.refresh()

        #expect(browserRow(rig.browser.rows, BrowserFixture.alpha.id)?.state == .installed(inEngine: true))
        #expect(rig.browser.rows.count == 2)
    }

    @Test func exceedsRowStillOffersInstallWithAWarning() async throws {
        let rig = try await BrowserRig.make(workingSetGB: 11.9)

        await rig.browser.refresh()

        let beta = try #require(browserRow(rig.browser.rows, BrowserFixture.beta.id))
        #expect(beta.fit == .exceeds)
        #expect(beta.action == .install)
        #expect(beta.canAct)
        #expect(beta.fitWarning != nil)
    }

    /// The tight band still gets a caution after V05 removed its capsule badge.
    @Test func tightRowStillOffersInstallWithAWarning() async throws {
        let tight = CatalogModel(
            id: "tight-4bit", family: BrowserFixture.alpha.family, name: "Tight", quantization: "4-bit",
            repo: "org/tight", revision: BrowserFixture.alpha.revision,
            downloadBytes: BrowserFixture.alpha.downloadBytes, ramGB: 10.5,
            license: BrowserFixture.alpha.license, files: BrowserFixture.files)
        let catalog = Catalog(
            schemaVersion: 1, sequence: 5, issuedAt: BrowserFixture.acceptedAt, models: [tight])
        let rig = try await BrowserRig.make(workingSetGB: 11.9, catalog: catalog)

        await rig.browser.refresh()

        let row = try #require(browserRow(rig.browser.rows, tight.id))
        #expect(row.fit == .tight)
        #expect(row.action == .install)
        #expect(row.canAct)
        #expect(row.fitWarning != nil)
    }

    @Test func confirmStaysDisabledUntilAcceptedAndStartsTheInstallExactlyOnce() async throws {
        let rig = try await BrowserRig.make()

        rig.browser.beginInstall(BrowserFixture.alpha.id)
        #expect(rig.browser.license.pending?.model.id == BrowserFixture.alpha.id)
        #expect(rig.browser.license.canConfirm == false)
        rig.browser.confirmLicense()
        #expect(rig.browser.license.pending != nil, "confirm does nothing before the checkbox is set")
        #expect(rig.transport.requests.isEmpty)

        rig.browser.license.accepted = true
        #expect(rig.browser.license.canConfirm)
        rig.browser.confirmLicense()
        rig.browser.confirmLicense()
        await rig.browser.installTask?.value

        #expect(rig.transport.requests.map(\.modelID) == [BrowserFixture.alpha.id])
        #expect(rig.browser.license.pending == nil)
    }

    @Test func installAcceptedNowNeverQueuesBehindAnActiveInstall() async throws {
        let rig = try await BrowserRig.make(outcomes: [.holds])

        let first = try #require(rig.browser.installAcceptedNow(BrowserFixture.alpha.id))
        #expect(rig.browser.installAcceptedNow(BrowserFixture.alpha.id) == nil, "a fast second click does not queue")
        #expect(rig.browser.installAcceptedNow(BrowserFixture.beta.id) == nil, "another model does not queue either")

        rig.browser.cancelInstall()
        await first.value

        #expect(rig.transport.requests.map(\.modelID) == [BrowserFixture.alpha.id])
        guard case .interrupted = browserRow(rig.browser.rows, BrowserFixture.alpha.id)?.state else {
            Issue.record("the cancelled install must read as interrupted")
            return
        }
    }

    @Test func licenseSheetRendersTheCatalogSummaryLinkAndCommercialFlag() async throws {
        let rig = try await BrowserRig.make()

        rig.browser.beginInstall(BrowserFixture.beta.id)

        let content = try #require(rig.browser.license.pending?.content)
        #expect(content.licenseName == BrowserFixture.beta.license.name)
        #expect(content.summary == BrowserFixture.beta.license.summary)
        #expect(content.url == URL(string: BrowserFixture.beta.license.url))
        #expect(content.commercialUse == BrowserFixture.beta.license.commercialUse)
        #expect(content.version == BrowserFixture.beta.license.version)
    }

    @Test func failedInstallShowsTheMappedMessageAndRetryContinuesFromThePartials() async throws {
        let failure = InstallError.network(path: "model.safetensors", reason: "the connection was lost")
        let rig = try await BrowserRig.make(outcomes: [.fails(failure), .completes])

        rig.browser.beginInstall(BrowserFixture.beta.id)
        rig.browser.license.accepted = true
        rig.browser.confirmLicense()
        await rig.browser.installTask?.value

        let failed = try #require(browserRow(rig.browser.rows, BrowserFixture.beta.id))
        guard case .failed(let message) = failed.state else {
            Issue.record("the failed install must show a failed row")
            return
        }
        #expect(message == ModelBrowserModel.failureMessage(for: failure))
        #expect(message.contains("model.safetensors"))
        #expect(failed.action == .retry)

        rig.browser.continueInstall(BrowserFixture.beta.id)
        #expect(rig.browser.license.pending == nil, "the license accepted this session carries over to Retry")
        await rig.browser.installTask?.value

        #expect(rig.transport.requests.count == 2)
        #expect(rig.transport.requests[0] == rig.transport.requests[1], "Retry asks for the same plan, so partials resume")
        #expect(browserRow(rig.browser.rows, BrowserFixture.beta.id)?.state == .installed(inEngine: false))
    }

    @Test func whileOneInstallIsActiveEveryOtherRowIsDisabledWithAOneLineReason() async throws {
        let rig = try await BrowserRig.make(outcomes: [.holds])

        rig.browser.beginInstall(BrowserFixture.alpha.id)
        rig.browser.license.accepted = true
        rig.browser.confirmLicense()
        try await eventually {
            if case .installing(let progress) = browserRow(rig.browser.rows, BrowserFixture.alpha.id)?.state {
                return progress.bytesDone == 1024
            }
            return false
        }

        let active = try #require(browserRow(rig.browser.rows, BrowserFixture.alpha.id))
        guard case .installing(let progress) = active.state else {
            Issue.record("the active row must show progress")
            return
        }
        #expect(progress.bytesTotal == 3072)
        #expect(abs(progress.fraction - 1.0 / 3.0) < 0.0001)
        #expect(active.action == .cancel)

        let other = try #require(browserRow(rig.browser.rows, BrowserFixture.beta.id))
        #expect(other.action == .install)
        #expect(other.canAct == false)
        let reason = try #require(other.actionBlockedReason)
        #expect(!reason.contains("\n"))

        rig.browser.beginInstall(BrowserFixture.beta.id)
        #expect(rig.browser.license.pending == nil, "no second install can be requested while one runs")

        rig.browser.cancelInstall()
        await rig.browser.installTask?.value

        let cancelled = try #require(browserRow(rig.browser.rows, BrowserFixture.alpha.id))
        guard case .interrupted = cancelled.state else {
            Issue.record("a cancelled install keeps its partials and reads as interrupted")
            return
        }
        #expect(cancelled.action == .resume)
        #expect(browserRow(rig.browser.rows, BrowserFixture.beta.id)?.canAct == true)

        rig.browser.continueInstall(BrowserFixture.alpha.id)
        try await eventually { rig.transport.requests.count == 2 }
        #expect(rig.transport.requests.count == 2, "Resume sends the request again")
        rig.browser.cancelInstall()
        await rig.browser.installTask?.value
    }

    @Test func interruptedInstallsAreListedAfterRelaunchAndNeverResumeOnTheirOwn() async throws {
        let plan = InstallCoordinator.plan(for: BrowserFixture.beta)
        let staged = StagedInstall(
            plan: plan, directory: FileManager.default.temporaryDirectory.appending(path: "partial-\(plan.id)"),
            bytesOnDisk: 1024)
        let rig = try await BrowserRig.make(staged: [staged])

        await rig.browser.refresh()

        let beta = try #require(browserRow(rig.browser.rows, BrowserFixture.beta.id))
        #expect(beta.state == .interrupted(bytesOnDisk: 1024, bytesTotal: plan.totalBytes))
        #expect(beta.action == .resume)
        #expect(rig.transport.requests.isEmpty, "a relaunch never starts an install by itself")
    }

    @Test func zeroInstalledModelsCanvasOffersBrowseModels() async throws {
        let harness = try await AppHarness.make(models: [])
        await harness.model.start()
        await harness.model.refreshModels()

        #expect(harness.model.canvasMode == .noModels)
        #expect(harness.model.isBrowserPresented == false)
        harness.model.openBrowser()
        #expect(harness.model.isBrowserPresented)
    }

    @Test func afterTheInstalledEventAndRescanTheModelIsSelectableInThePicker() async throws {
        let transport = ScriptedTransport(
            modelsRoot: FileManager.default.temporaryDirectory.appending(path: "picker-\(UUID().uuidString)"),
            outcomes: [.completes])
        let harness = try await AppHarness.make(models: [], catalog: BrowserFixture.catalog, transport: transport)
        let engine = harness.engine
        transport.onPublish { plan in
            engine.setModels([(id: plan.repo, architecture: "krea2_turbo")])
        }
        await harness.model.start()
        await harness.model.refreshModels()
        #expect(harness.model.models.isEmpty)

        harness.model.browser.beginInstall(BrowserFixture.beta.id)
        harness.model.license.accepted = true
        harness.model.browser.confirmLicense()
        await harness.model.browser.installTask?.value

        let installed = try #require(harness.model.models.first { $0.id == BrowserFixture.beta.repo })
        #expect(ModelSelection.isSelectable(installed))
        #expect(harness.model.canvasMode == .emptyHint)
    }

    @Test func installProgressIsObservedWithoutAView() async throws {
        let rig = try await BrowserRig.make(outcomes: [.holds])
        rig.browser.beginInstall(BrowserFixture.alpha.id)
        rig.browser.license.accepted = true
        rig.browser.confirmLicense()
        try await eventually { rig.browser.active?.event.bytesDone == 1024 }

        rig.browser.cancelInstall()
        await rig.browser.installTask?.value
    }

    @Test func deletedInstalledFolderOffersInstallAgainAndReinstallRestoresTheRow() async throws {
        let rig = try await BrowserRig.make(engineIDs: [BrowserFixture.alpha.repo], installedAlpha: true)
        await rig.browser.refresh()
        #expect(browserRow(rig.browser.rows, BrowserFixture.alpha.id)?.state == .installed(inEngine: true))

        try FileManager.default.removeItem(
            at: rig.transport.destination(for: InstallCoordinator.plan(for: BrowserFixture.alpha)))
        await rig.browser.refresh()

        let missing = try #require(browserRow(rig.browser.rows, BrowserFixture.alpha.id))
        guard case .missingFiles = missing.state else {
            Issue.record("a record whose folder is gone must read as missing files")
            return
        }
        #expect(missing.action == .install)
        #expect(missing.canAct)

        rig.browser.beginInstall(BrowserFixture.alpha.id)
        rig.browser.license.accepted = true
        rig.browser.confirmLicense()
        await rig.browser.installTask?.value

        #expect(rig.transport.requests.count == 1, "Install requests the model again")
        #expect(browserRow(rig.browser.rows, BrowserFixture.alpha.id)?.state == .installed(inEngine: true))
    }

    @Test func failureThatRepeatsOnEveryRetryOffersNoRetry() async throws {
        let failure = InstallError.httpStatus(path: "model.safetensors", status: 404)
        let rig = try await BrowserRig.make(outcomes: [.fails(failure), .completes])

        rig.browser.beginInstall(BrowserFixture.beta.id)
        rig.browser.license.accepted = true
        rig.browser.confirmLicense()
        await rig.browser.installTask?.value

        let row = try #require(browserRow(rig.browser.rows, BrowserFixture.beta.id))
        guard case .failed(let message) = row.state else {
            Issue.record("the failed install must show a failed row")
            return
        }
        #expect(message == ModelBrowserModel.failureMessage(for: failure))
        #expect(row.action == nil, "a revision that is no longer served repeats on every retry, so no Retry")
        #expect(row.canAct == false)

        rig.browser.continueInstall(BrowserFixture.beta.id)
        await rig.browser.installTask?.value
        #expect(rig.transport.requests.count == 1, "nothing is requested again")
    }

    /// The browser model observes installs itself, so Downloading and Cancel show with no view observer. A second
    /// Install press while it runs does not reopen the license sheet.
    @Test func enhancerInstallSheetShowsDownloadingAndRefusesASecondStart() async throws {
        let rig = try await BrowserRig.make(outcomes: [.holds], catalog: BrowserFixture.catalogWithEnhancer)

        rig.browser.beginInstall(BrowserFixture.enhancer.id)
        rig.browser.license.accepted = true
        rig.browser.confirmLicense()
        try await eventually {
            if case .downloading = EnhancerInstallPhase.phase(for: rig.browser.rows(of: .enhancer).first) {
                return true
            }
            return false
        }

        rig.browser.beginInstall(BrowserFixture.enhancer.id)
        #expect(rig.browser.license.pending == nil, "a second Install cannot reopen the license while one runs")

        rig.browser.cancelInstall()
        await rig.browser.installTask?.value
    }

    /// The enhancer is its own group after the image models. Its family names no record, and it still offers Install.
    @Test func enhancerRowsSitInTheirOwnGroupAndOfferInstallWithoutAFamilyRecord() async throws {
        let rig = try await BrowserRig.make(catalog: BrowserFixture.catalogWithEnhancer)

        await rig.browser.refresh()

        #expect(rig.browser.rows.map(\.id) == [BrowserFixture.alpha.id, BrowserFixture.beta.id, BrowserFixture.enhancer.id])
        #expect(rig.browser.rows(of: .image).map(\.id) == [BrowserFixture.alpha.id, BrowserFixture.beta.id])
        #expect(rig.browser.rows(of: .enhancer).map(\.id) == [BrowserFixture.enhancer.id])
        let enhancer = try #require(browserRow(rig.browser.rows, BrowserFixture.enhancer.id))
        #expect(enhancer.state == .available)
        #expect(enhancer.action == .install)
        #expect(enhancer.canAct)
    }

    /// The enhancer installs through the same installer as any model. Once its record and folder exist the app reports
    /// it installed, and its engine id appears only when the engine lists it.
    @Test func installingTheEnhancerRecordsItAndTheAppReportsItInstalled() async throws {
        let rig = try await BrowserRig.make(catalog: BrowserFixture.catalogWithEnhancer)
        #expect(rig.browser.enhancerStatus == LLMStatus(isInstalled: false, engineModelID: nil))

        rig.browser.beginInstall(BrowserFixture.enhancer.id)
        rig.browser.license.accepted = true
        rig.browser.confirmLicense()
        await rig.browser.installTask?.value

        #expect(rig.transport.requests.map(\.modelID) == [BrowserFixture.enhancer.id])
        #expect(rig.browser.statuses[BrowserFixture.enhancer.id] == .installed)
        #expect(rig.browser.enhancerStatus == LLMStatus(isInstalled: true, engineModelID: nil))

        rig.browser.setEngineModelIDs([BrowserFixture.enhancer.repo])
        #expect(
            rig.browser.enhancerStatus
                == LLMStatus(
                    isInstalled: true, engineModelID: BrowserFixture.enhancer.repo))
    }

    /// The engine lists the enhancer but no install record exists: the app does not report it installed.
    @Test func engineListingWithoutAnInstallRecordIsNotInstalled() async throws {
        let rig = try await BrowserRig.make(
            engineIDs: [BrowserFixture.enhancer.repo], catalog: BrowserFixture.catalogWithEnhancer)

        await rig.browser.refresh()

        #expect(rig.browser.enhancerStatus == LLMStatus(isInstalled: false, engineModelID: nil))
    }

    @Test func licenseTitleReadsNaturally() {
        #expect(LicenseSheet.licenseTitle(name: "Apache License 2.0", version: "2.0").contains("version 2.0"))
        #expect(
            !LicenseSheet.licenseTitle(name: "Qwen Research License Agreement", version: "Release Date: September 20, 2026")
                .contains("version Release"))
    }

    /// The picker reads the engine listing and keeps image models only, so an enhancer the engine lists never appears.
    @Test func installedEnhancerNeverAppearsInTheImagePicker() throws {
        let listing = Data(
            """
            {"object":"list","data":[
              {"id":"org/alpha","loaded":false,"state":"ready","capabilities":["image"],"meta":{"architecture":"krea2_turbo"}},
              {"id":"\(BrowserFixture.enhancer.repo)","loaded":false,"state":"ready","capabilities":["chat"],"meta":{"architecture":"gemma4"}}
            ]}
            """.utf8)
        let entries = try JSONDecoder().decode(EngineListing.self, from: listing).data

        let registry = try FamilyRegistry.bundled()
        let picker = InstalledModel.make(from: entries, registry: registry)

        #expect(picker.map(\.id) == ["org/alpha"])
    }
}
