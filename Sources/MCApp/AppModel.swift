import AppKit
import Foundation
import MCCatalog
import MCEngine
import MCFamilies
import MCGeneration
import MCLibrary
import MCModels
import Observation

/// The app's state and actions. Views read it and call its actions; the engine, library and queue actors do the work.
@MainActor
@Observable
public final class AppModel {
    /// The build-time edition this model serves (D68).
    public let edition: Edition
    /// What the edition adds to the core (D69). Set by `live(edition:)` before `start()`; tests may set it directly.
    public var extensions = AppExtensions()
    private static let lastUsedModelKey = "lastUsedModelID"
    /// The defaults key for a user pause (KTD14). Set by `pauseQueue`, cleared by `resumeQueue`.
    static let queuePausedDefaultsKey = "queuePaused"
    /// The defaults key for failed and cancelled jobs the user removed from the strip (I05).
    static let dismissedQueueJobsDefaultsKey = "dismissedQueueJobIDs"
    /// The defaults key for the collection the app shows (D35). A stored id that no longer exists falls back to the default.
    static let currentCollectionDefaultsKey = "currentCollectionID"
    /// The defaults key for whether the composer's "More options" is open.
    static let moreOptionsDefaultsKey = "composerShowsMoreOptions"
    static let windowModeDefaultsKey = "mainWindowMode"
    /// Gallery images per page. Pages load on demand, so every image in the library can be reached.
    static let galleryPageSize = 60
    private static let shutdownLimit: Duration = .seconds(3)

    public let weightsPath: String
    /// The user's bring-your-own Chat/Enhance model choice (D68); empty or missing means the first suitable engine model.
    public static let localLanguageModelDefaultsKey = "localLanguageModelID"
    /// Model installs (U5): the catalog, the installer and the library record. Nil when no catalog is supplied.
    public private(set) var installs: InstallCoordinator?
    /// The model browser (U6). Assigned at the end of init: the install rescan captures `self`, so it must come first.
    private(set) var browser: ModelBrowserModel!
    /// Chat mode (D55). Assigned at the end of init, like `browser`: the model holds `self` unowned.
    private(set) var chat: ChatModel!
    /// Whether the browser sheet is presented.
    var isBrowserPresented = false
    /// Whether the inline enhancer install sheet is presented (U8, R16).
    var isEnhancerInstallPresented = false
    /// Why the last Enhance press did not start, shown under the button (U8).
    var enhanceRefusal: String?
    /// The one-time note that this Enhance reloads the image model (R14). The next press clears it.
    var enhanceReloadNote: String?

    public private(set) var engineState: EngineState = .stopped
    public private(set) var models: [InstalledModel] = []
    /// Non-image engine models that list `chat`, sorted by id (D68).
    public private(set) var localLanguageModels: [ModelEntry] = []
    /// The chosen local language model id. Nil means automatic; "none" means no local model (D68).
    var localLanguageModelID: String? {
        didSet {
            guard oldValue != localLanguageModelID else { return }
            if let localLanguageModelID {
                defaults.set(localLanguageModelID, forKey: Self.localLanguageModelDefaultsKey)
            } else {
                defaults.removeObject(forKey: Self.localLanguageModelDefaultsKey)
            }
            Task { await self.languageModelChoiceDidChange() }
        }
    }
    /// True while an on-device calibration renders (U6). The executor's calibration events set it.
    var isCalibrating = false
    /// The pinned engine's version, nil under tests that do not run an engine. Speed estimates need it (KTD5).
    let engineVersion: String?
    /// Bumped whenever the speed estimates may have changed, so views re-read them.
    var estimateRevision = 0
    private(set) var modelsLoaded = false
    /// The collection the gallery, queue strip and new jobs use (D35). Set by `ensureCurrentCollection()` and `switchCollection(to:)`.
    var currentCollection = ImageCollection(name: "Untitled", isDefault: true)
    /// Whether `currentCollection` was read from the library. Until then its id is a placeholder that no read uses.
    var collectionResolved = false
    /// Every collection with its image and open-job counts, default first. Refreshed after each change.
    public internal(set) var collections: [CollectionSummary] = []
    /// The name sheet's state: nil while no sheet is up.
    var collectionEditor: CollectionEditor?
    /// The queue strip in display order: the running job, the queue in order, then paused, failed and cancelled jobs.
    public internal(set) var queueJobs: [JobItem] = []
    /// Failed and cancelled jobs the user removed from the strip (I05). A view preference: the job rows are unchanged.
    var dismissedJobIDs: Set<UUID> = [] {
        didSet { defaults.set(dismissedJobIDs.map(\.uuidString), forKey: Self.dismissedQueueJobsDefaultsKey) }
    }
    /// Finished images loaded so far, newest first. Later pages load through `loadMoreImages()`.
    public internal(set) var galleryImages: [LibraryImage] = []
    /// Whether the library holds images past those in `galleryImages`.
    public internal(set) var hasMoreImages = false
    public internal(set) var queueHeader: QueueHeader = .idle
    public internal(set) var runningProgress: RunningProgress?
    private var warmingModelID: String?
    var lastProgressJobID: UUID?
    /// Bumped when a chat batch's first image lands with the grid scrolled away: the collection view scrolls back
    /// to the top once, so the request's group is in view (D63).
    var galleryScrollToTopRequest = 0
    /// Ids of images that just landed and have not entered the grid yet, for the one-time tile entrance (W1).
    var newlyLandedImageIDs: Set<UUID> = []
    /// When the current image of each running job started, for the pending tile's time-left count (W2, D62).
    /// A batch moves the baseline on every save, so the next image never inherits the finished one's elapsed time.
    var runningStartedAt: [UUID: Date] = [:]
    /// When each running job's latest progress sample arrived, so the countdown can hold the finish time that
    /// sample predicted instead of stretching it on every tick.
    var runningStepObservedAt: [UUID: Date] = [:]
    /// The estimate made once per running job, in seconds for one image (W2, D62).
    var runningEstimatedSeconds: [UUID: Double] = [:]
    /// The running jobs whose one estimate attempt already fired (W2): membership, not the nil result, marks the
    /// attempt, so a job without a reference timing is not re-estimated on every projection.
    var runningEstimateAttempts: Set<UUID> = []

    public var selectedModelID: String? {
        didSet {
            if let selectedModelID { defaults.set(selectedModelID, forKey: Self.lastUsedModelKey) }
            fitComposerToSelectedFamily()
        }
    }

    public var prompt = "" {
        didSet { promptDidChange() }
    }
    public var negativePrompt = ""
    /// The Enhance run in progress or the result card it left (U7). Nil when no card is up.
    var enhanceRun: EnhanceRun?
    /// The task behind the latest Enhance press, kept after the run ends so a test can await it.
    var enhanceTask: Task<Void, Never>?
    /// The prompt an accepted enhancement replaced (KTD7, R17). The next generation records it in the image's metadata.
    var originalPrompt: String?
    /// The enhanced text the user used; the provenance holds while the prompt still derives from it.
    var acceptedEnhancedPrompt: String?
    /// The memory tier the engine residency follows (KTD5). Below 24 GiB an Enhance unloads the image model.
    let memoryTier: MemoryTier
    public var size = ImageSize(width: 1024, height: 1024)
    public var steps: Int?
    public var guidance: Double?
    public var batchCount = 1
    /// Whether the composer's "More options" (seed, steps, CFG, negative prompt) is open. Stored, so it opens as the user
    /// left it; ``applyStoredSettings(_:)`` opens it for the current composer without storing that.
    public var showsMoreOptions = false {
        didSet {
            guard !opensMoreOptionsTransiently else { return }
            defaults.set(showsMoreOptions, forKey: Self.moreOptionsDefaultsKey)
        }
    }
    /// The main window's view mode (D54, KTD9). Stored as the case's name; a value the old Boolean wrote still reads
    /// back (``MainWindowMode.stored(in:key:)``).
    public var windowMode: MainWindowMode = .chat {
        didSet {
            defaults.set(windowMode.rawValue, forKey: Self.windowModeDefaultsKey)
            // A mode change disarms a waiting auto-open (D63).
            if windowMode != oldValue { chat?.noteViewChange() }
        }
    }
    /// The gallery fills the window in every mode but Canvas (D54): Chat and Gallery share the full-window layout.
    var showsFullGallery: Bool { windowMode != .canvas }
    /// Set only while ``applyStoredSettings(_:)`` opens the disclosure, so a reuse does not pin it open for the next launch.
    var opensMoreOptionsTransiently = false
    public var seedChoice: SeedChoice = .random
    public var seedText = ""
    public var lastError: String?
    /// The banner for the last dropped image (D38). Cleared by a successful Generate or `dismissDropNotice()`.
    public internal(set) var dropNotice: DropNotice?
    /// Counts drops so a slow earlier read cannot overwrite a newer drop's result.
    var dropCounter = 0
    public var selection: UUID?
    /// Jobs whose saved images take the canvas as they land (I02). Generate adds its job; a click in the gallery or the
    /// queue strip clears the set, handing the canvas back to the user.
    var canvasFollowedJobs: Set<UUID> = []
    /// The image the canvas keeps showing while a followed job has not saved one yet (I02).
    var canvasFallbackImageID: UUID?
    /// The images the gallery actions work on (D37). Separate from `selection`, which is what the canvas shows.
    var gallerySelection: Set<UUID> = []
    /// The last image clicked without ⇧, where a ⇧-click range starts.
    var galleryAnchor: UUID?
    /// The gallery search text and filters. Change them through `setGallerySearch`, `toggleGalleryModel`,
    /// `toggleGalleryLoRA` and `clearGalleryFilters`, which also reload the gallery.
    var gallerySearch = ""
    var galleryModelFilter: Set<String> = []
    var galleryLoRAFilter: Set<String> = []
    /// The model and LoRA choices for the current query, and how many images match it.
    var galleryFacets = GalleryFacets()
    var galleryMatchCount = 0
    /// The last delete or export result, shown under the grid until the next action.
    var galleryStatus: String?
    /// Set while a delete runs, so no second action starts.
    var galleryBulk: GalleryBulkProgress?
    /// Side effects of the gallery actions, injected so tests run without the Trash, Finder or panels (KTD7).
    @ObservationIgnored var trashFile: TrashFunction = AppModel.systemTrash
    @ObservationIgnored var revealFiles: @MainActor ([URL]) -> Void = AppModel.systemReveal
    @ObservationIgnored var chooseExportTarget: @MainActor (ExportRequest) -> URL? = AppModel.exportPanel

    /// The curated LoRA shelf (D43), read from the signed catalog.
    let shelf: ShelfModel

    /// LoRA state (U6). The stack is plain state: rows derive from it, so a model switch never edits it.
    var loraSlots: [LoRAStackSlot] = []
    /// The LoRA library as last read from the store.
    var loraRecords: [LoRARecord] = []
    /// Library LoRAs whose file is missing from disk, as of the last refresh.
    var loraMissingFileIDs: Set<String> = []
    /// The tier the LoRA memory hint reads. The app keeps the current tier; tests set another.
    var loraMemoryTier = MemoryTier.current
    /// A neutral one-line note about the stack, for example LoRAs a reuse left out.
    public var loraNotice: String?
    public var isLoRALibraryPresented = false
    /// Files in the LoRAs folder the last scan did not list, with the reason (D69). In memory only.
    public internal(set) var loraUnlistedFiles: [LoRAUnlistedFile] = []

    public let store: LibraryStore
    /// The Civitai Browse tab. It owns the Civitai client, downloader and Keychain, so downloads outlive the sheet.
    let civitai: CivitaiBrowseModel
    let client: EngineClient
    private let gate: EngineGate
    public let registry: FamilyRegistry
    private let states: AsyncStream<EngineState>
    private let supervisor: EngineSupervisor?
    let defaults: UserDefaults
    /// The license prompt the model browser and the generation panel share (U8).
    let license = LicensePrompt()
    private let installTransport: (any ModelTransport)?
    private let catalogStore: CatalogStore?
    /// The shared preview-picture cache (D66). Nil in tests that do not need it.
    let previewStore: PreviewImageStore?
    /// The visible grid tile's frame in the window's top-left space, registered by the gallery's coordinator (W6).
    /// Nil answers mean the item is off-screen or no grid is mounted.
    @ObservationIgnored var galleryTileFrame: ((UUID) -> CGRect?)?
    /// The chat content ZStack's origin in the window's top-left space, written by ChatModeView as it lays out (W6).
    /// The tile-frame provider subtracts it, so tile frames share the overlay's named coordinate space.
    @ObservationIgnored var chatZStackOrigin: CGPoint = .zero
    let queue: JobQueue
    let executor: JobExecutor
    let composer: GenerationComposer
    let libraryPaths: LibraryPaths
    var galleryLoaded = false
    /// Bumped whenever what the gallery shows changes: a page, a prepended image, a move or a collection switch. It is
    /// never reset, so a read that started earlier can never match a later value. See `reloadGallery`.
    var galleryRevision = 0
    var isLoadingMoreImages = false
    private var tasks: [Task<Void, Never>] = []
    private var started = false
    private var queueRecovered = false
    var heldByEngineFailure = false

    /// `states` replays the supervisor's current state, then streams every change. `gate` must be the one the
    /// `client`'s endpoint closure waits on, so requests wait out a restart and fail once the engine has given up.
    public init(
        store: LibraryStore,
        client: EngineClient,
        gate: EngineGate,
        registry: FamilyRegistry,
        states: AsyncStream<EngineState>,
        weightsPath: String,
        libraryPaths: LibraryPaths,
        supervisor: EngineSupervisor? = nil,
        engineVersion: String? = nil,
        edition: Edition = .community,
        defaults: UserDefaults = .standard,
        catalog: Catalog? = nil,
        transport: (any ModelTransport)? = nil,
        catalogStore: CatalogStore? = nil,
        previewStore: PreviewImageStore? = nil,
        civitaiTransport: (any CivitaiTransport)? = nil,
        civitaiFileTransport: (any CivitaiFileTransport)? = nil,
        civitaiKeychain: any CivitaiKeyStore = CivitaiKeychain(),
        civitaiPreviewFetch: (@Sendable (URL) async -> Data?)? = nil,
        memoryTier: MemoryTier = .current
    ) {
        self.store = store
        self.client = client
        self.gate = gate
        self.registry = registry
        self.states = states
        self.weightsPath = weightsPath
        self.supervisor = supervisor
        self.engineVersion = engineVersion
        self.edition = edition
        self.defaults = defaults
        self.installTransport = transport
        self.catalogStore = catalogStore
        self.previewStore = previewStore
        self.memoryTier = memoryTier
        let queue = JobQueue(store: store)
        self.queue = queue
        let targetSource = CalibrationTargetSource()
        self.executor = JobExecutor(
            store: store, modelsRoot: libraryPaths.modelsRoot, client: client, queue: queue,
            crashKind: { await gate.currentCrash() }, engineVersion: engineVersion, memoryTier: memoryTier,
            calibrationTargets: { await targetSource.targets() })
        self.composer = GenerationComposer(registry: registry, store: store)
        self.libraryPaths = libraryPaths
        self.selectedModelID = defaults.string(forKey: Self.lastUsedModelKey)
        self.showsMoreOptions = defaults.bool(forKey: Self.moreOptionsDefaultsKey)
        self.windowMode = MainWindowMode.stored(in: defaults, key: Self.windowModeDefaultsKey)
        self.localLanguageModelID = defaults.string(forKey: Self.localLanguageModelDefaultsKey)
        queueHeader = QueuePresentation.header(
            isRunning: false, pauseRequested: defaults.bool(forKey: Self.queuePausedDefaultsKey))
        let civitaiClient = CivitaiClient(
            transport: civitaiTransport ?? URLSessionCivitaiTransport(userAgent: "mlx-create"),
            savedKey: { try? civitaiKeychain.read() })
        let civitaiDownloader = CivitaiDownloader(transport: civitaiFileTransport ?? URLSessionCivitaiFileTransport())
        civitai = CivitaiBrowseModel(
            client: civitaiClient,
            downloader: civitaiDownloader,
            keychain: civitaiKeychain, store: store, registry: registry,
            stagingDirectory: libraryPaths.civitaiStagingDirectory,
            previewFetch: civitaiPreviewFetch ?? CivitaiPreviewFetch.fetch)
        shelf = ShelfModel(
            fetcher: LiveShelfFetcher(
                client: civitaiClient, civitaiDownloader: civitaiDownloader,
                huggingFace: HuggingFaceLoRADownloader(
                    configuration: .init(stagingDirectory: libraryPaths.civitaiStagingDirectory, userAgent: "mlx-create")),
                keychain: civitaiKeychain, stagingDirectory: libraryPaths.civitaiStagingDirectory),
            store: store, registry: registry)
        shelf.setEntries(catalog?.loraShelf ?? [])
        installs = makeInstalls(catalog: catalog, transport: transport)
        browser = ModelBrowserModel(
            catalog: catalog, installs: installs,
            weightsRoot: URL(fileURLWithPath: weightsPath, isDirectory: true),
            workingSetGB: ModelBrowserModel.systemUsableWorkingSetGB(), engineModelIDs: [], license: license,
            previewStore: previewStore)
        civitai.connect(
            selection: { [weak self] in self?.civitaiSelection },
            libraryChanged: { [weak self] in
                if let self { await self.refreshLoRALibrary() }
            },
            loraCommitted: { [weak self] record in self?.attachDownloadedLoRA(record) ?? false })
        shelf.connect { [weak self] id, scale in
            guard let self else { return }
            await self.refreshLoRALibrary()
            self.addToLoRAStack(id: id, weight: scale)
        }
        // Last, so every stored property is initialized before the property's observer writes the defaults.
        let storedDismissals = defaults.stringArray(forKey: Self.dismissedQueueJobsDefaultsKey) ?? []
        dismissedJobIDs = Set(storedDismissals.compactMap { UUID(uuidString: $0) })
        targetSource.model = self
        chat = ChatModel(app: self)
    }

    /// The install coordinator for a verified catalog and a transport. Nil when either is missing, which leaves installs off.
    private func makeInstalls(catalog: Catalog?, transport: (any ModelTransport)?) -> InstallCoordinator? {
        guard let catalog, let transport else { return nil }
        // The installer's rescan refreshes the picker as well as asking the engine to rescan (R10).
        return InstallCoordinator(
            catalog: catalog, store: store, transport: transport,
            rescan: { [weak self] in
                guard let self else { return }
                await self.refreshModels()
            })
    }

    /// Asks the store for a newer signed catalog and applies it when accepted (R8, R9). A refused, unreachable or
    /// unchanged catalog changes nothing and shows nothing.
    func refreshCatalog(from source: CatalogStore) async -> CatalogRefreshOutcome {
        let outcome = await source.refresh()
        guard case .replaced = outcome else { return outcome }
        // Reading and verifying the cache is file and signature work, so it runs off the main actor.
        guard let verified = await Task.detached { try? source.current() }.value else { return outcome }
        await adopt(verified.catalog)
        return outcome
    }

    /// Hands an accepted catalog to the installer and the browser, so it applies without a relaunch (R10).
    private func adopt(_ catalog: Catalog) async {
        if let installs {
            await installs.replaceCatalog(catalog)
        } else {
            installs = makeInstalls(catalog: catalog, transport: installTransport)
        }
        shelf.setEntries(catalog.loraShelf)
        await browser.replaceCatalog(catalog, installs: installs)
        await refreshEstimates()
        await executor.kickIfCalibrationDue()
    }

    // MARK: Derived state

    public var banner: EngineBanner? {
        switch engineState {
        case .stopped, .starting: EngineBanner.starting
        case .restarting: EngineBanner.restarting
        case .failed(let crash): EngineBanner.failed(crash.message)
        case .ready: warmingModelID.map { EngineBanner.warmingModel(displayName(for: $0)) }
        }
    }

    public var selectedModel: InstalledModel? {
        models.first { $0.id == selectedModelID }
    }

    /// The local language model the user chose, or the first suitable one the engine lists. Chat requires `vision`;
    /// Enhance needs only `chat` (D68).
    func localLanguageModel(requiresVision: Bool) -> ModelEntry? {
        if let chosen = localLanguageModelID {
            guard chosen != "none" else { return nil }
            if let entry = localLanguageModels.first(where: {
                $0.id == chosen && (!requiresVision || $0.capabilities.contains("vision"))
            }) {
                return entry
            }
        }
        return localLanguageModels.first { !requiresVision || $0.capabilities.contains("vision") }
    }

    /// The enhancer: catalog enhancer, then catalog agent (one model can serve both), then the local language model.
    var enhancer: LLMStatus? {
        if let status = browser.enhancerStatus ?? browser.agentStatus { return status }
        guard let entry = localLanguageModel(requiresVision: false) else { return nil }
        return LLMStatus(isInstalled: true, engineModelID: entry.id)
    }

    /// The chat agent: the catalog agent when one is configured, otherwise the local vision-capable language model.
    var agent: LLMStatus? {
        #if DEBUG
            // A local pack linked into `Weights/` has no install record, so a run can name it (launch argument
            // `-MLXCAgentModelID ORG/NAME`); the smoke uses this to reach Chat mode.
            if let override = defaults.string(forKey: "MLXCAgentModelID"),
                browser.engineModelIDs.contains(override)
            {
                return LLMStatus(isInstalled: true, engineModelID: override)
            }
        #endif
        if let status = browser.agentStatus { return status }
        guard let entry = localLanguageModel(requiresVision: true) else { return nil }
        return LLMStatus(isInstalled: true, engineModelID: entry.id)
    }

    /// Reapplies the residency and Chat-readiness consequences of a language-model choice (D68).
    private func languageModelChoiceDidChange() async {
        await executor.setKeptResidentModels(Set([agent?.engineModelID].compactMap { $0 }))
        await chat.readinessDidChange()
    }

    /// Whether a catalog supplies the agent. The community Settings window shows the language-model picker only then not.
    var usesCatalogAgent: Bool { browser.agentStatus != nil }

    /// Opens the weights folder in Finder for bring-your-own models.
    func showModelsFolder() {
        let url = URL(fileURLWithPath: weightsPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    public var controls: SettingsControls? {
        ModelSelection.controls(for: selectedModel)
    }

    public var canvasMode: CanvasMode {
        if !modelsLoaded {
            // Before the first scan the models are unknown, so the canvas must not claim there are none.
            return hasQueueOrGallery ? .content : .emptyHint
        }
        if models.isEmpty { return .noModels }
        if !models.contains(where: ModelSelection.isSelectable) {
            return .onlyUnavailable(ModelSelection.unavailableRows(models))
        }
        if !hasQueueOrGallery { return .emptyHint }
        return .content
    }

    public var canGenerate: Bool {
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard let model = selectedModel, ModelSelection.isSelectable(model) else { return false }
        return !engineFailed
    }

    public var selectedImage: LibraryImage? {
        galleryImages.first { $0.id == selection }
    }

    /// Reuse works on one image: the gallery selection when it holds one, else the image shown in the canvas. With
    /// several selected it is unavailable (R8).
    public var canReuse: Bool {
        reuseTarget != nil
    }

    var engineFailed: Bool {
        if case .failed = engineState { return true }
        return false
    }

    /// Whether the canvas has anything to show: a queue strip entry or a gallery image.
    private var hasQueueOrGallery: Bool {
        !queueJobs.isEmpty || !galleryImages.isEmpty
    }

    public func fileURL(for image: LibraryImage) -> URL {
        libraryPaths.url(relativePath: image.filePath)
    }

    public func thumbnailURL(for image: LibraryImage) -> URL {
        libraryPaths.url(relativePath: image.thumbPath)
    }

    // MARK: Lifecycle

    /// Recovers the queue, then follows the engine's states and the executor's events. Idempotent.
    public func start() async {
        guard !started else { return }
        started = true
        await ensureCurrentCollection()
        await chat.reloadMessages()
        // The user's pause outlives the app (KTD14): a flag left by Pause pauses the queue before anything drains.
        if defaults.bool(forKey: Self.queuePausedDefaultsKey) { await queue.pause() }
        do {
            try await queue.recoverAfterRelaunch()
        } catch {
            lastError = message(for: error)
        }
        queueRecovered = true
        // The edition's LoRA folder rules and words apply before the first scan and the first drained job (D69).
        await store.setLoRAFolderOptions(extensions.loras.folderOptions)
        await executor.setLoRATerms(loraTerms)
        await refreshLoRALibrary()
        let events = executor.events
        tasks = [
            Task { for await state in self.states { await self.apply(state) } },
            Task { for await event in events { await self.handle(event) } },
        ]
        if let catalogStore {
            // Off the launch path, so the window never waits on the network. The store allows one check a day (R9).
            tasks.append(Task { _ = await self.refreshCatalog(from: catalogStore) })
        }
        if let supervisor {
            await supervisor.start()
        }
    }

    /// User "Restart engine": clears the supervisor's backoff and relaunches the engine.
    public func restartEngine() async {
        await supervisor?.restart()
    }

    /// Quit path (LLD §5.8): cancels the long-lived tasks, then stops the engine. Returns after at most `shutdownLimit`
    /// so quitting never waits on a slow teardown. A stop that outlives the limit finishes in the background, and the
    /// PID file lets the next launch reap what remains.
    public func shutdown() async {
        let pending = tasks
        tasks = []
        for task in pending { task.cancel() }
        guard let supervisor else { return }
        let (finished, signal) = AsyncStream<Void>.makeStream()
        Task {
            await supervisor.stop()
            signal.yield()
        }
        Task {
            try? await Task.sleep(for: Self.shutdownLimit)
            signal.yield()
        }
        for await _ in finished { break }
    }

    // MARK: Engine

    private func apply(_ state: EngineState) async {
        engineState = state
        switch state {
        case .failed:
            // The queue keeps its jobs queued while the engine is down: pause the drain before the gate fails
            // requests, so no queued job is taken and failed by the dead engine.
            // This hold lives in memory only and writes no flag (KTD14), so a healthy relaunch drains without a Resume press.
            if !(await queue.isPauseRequested) {
                await queue.pause()
                heldByEngineFailure = true
            }
            await gate.update(state)
        case .ready:
            await gate.update(state)
            if heldByEngineFailure {
                heldByEngineFailure = false
                do {
                    try await queue.resume()
                } catch {
                    lastError = message(for: error)
                }
            }
            Task { await self.refreshModels() }
        case .stopped, .starting, .restarting:
            await gate.update(state)
        }
        await startDraining()
        await reload()
    }

    func startDraining() async {
        guard queueRecovered, !engineFailed else { return }
        await executor.start()
    }

    /// Rescans the models folder and lists the image models the engine reports.
    public func refreshModels() async {
        do {
            let installed = InstalledModels(registry: registry, weightsRoot: URL(fileURLWithPath: weightsPath, isDirectory: true))
            models = try await installed.refresh(using: client)
            // The picker keeps image models only, so the browser gets every engine id: a language model is not an image model.
            let engineEntries = try await client.models()
            browser.setEngineModelIDs(Set(engineEntries.map(\.id)))
            localLanguageModels =
                engineEntries
                .filter { !$0.isImage && $0.capabilities.contains("chat") }
                .sorted { $0.id < $1.id }
            await browser.refresh()
            modelsLoaded = true
            chooseSelection()
            await refreshEstimates()
            await executor.kickIfCalibrationDue()
            // At 24 GiB and up the agent model stays resident so a turn's planning never pays a load (KTD7).
            await executor.setKeptResidentModels(Set([agent?.engineModelID].compactMap { $0 }))
            // A first-launch card finishes when the engine lists what it installed; a missing one is offered (R26).
            await chat.readinessDidChange()
        } catch is CancellationError {
            return
        } catch {
            if !engineFailed { lastError = message(for: error) }
        }
    }

    /// Makes `modelID` the resident model. Skipped while a job runs, since loading would unload the model in use;
    /// the executor loads the chosen model before its next image.
    public func selectModel(_ modelID: String) async {
        selectedModelID = modelID
        guard !engineFailed, let model = selectedModel, ModelSelection.isSelectable(model) else { return }
        if let snapshot = try? await queue.snapshot(), snapshot.running != nil { return }
        warmingModelID = modelID
        defer { warmingModelID = nil }
        do {
            try await executor.selectModel(modelID)
        } catch {
            lastError = message(for: error)
        }
    }

    // MARK: Composer

    /// Validates the composer, queues one job and selects its placeholder so the canvas shows its progress.
    public func generate() async {
        await ensureCurrentCollection()
        guard collectionResolved else {
            lastError = "The library is not ready yet. Try again in a moment."
            return
        }
        guard canGenerate, let model = selectedModel else { return }
        guard let seedPolicy = currentSeedPolicy() else {
            lastError = "Seed must be a whole number from 0 to 4294967295."
            return
        }
        let loras: [LoRAStackEntry]
        do {
            loras = try frozenLoRAStack()
        } catch {
            lastError = message(for: error)
            return
        }
        let draft = GenerationDraft(
            model: model, prompt: prompt, negativePrompt: negativePrompt, size: size,
            steps: steps, guidance: guidance, batchCount: min(max(batchCount, 1), edition.maxBatchCount), seedPolicy: seedPolicy,
            loras: loras,
            originalPrompt: originalPrompt)
        do {
            let job = try await composer.enqueue(draft, collectionID: currentCollection.id)
            if let shown = selectedImage?.id { canvasFallbackImageID = shown }
            selection = job.id
            canvasFollowedJobs.insert(job.id)
            lastError = nil
            dropNotice = nil
            await reload()
            await startDraining()
        } catch {
            lastError = message(for: error)
            await refreshLoRALibrary()
        }
    }

    private func currentSeedPolicy() -> SeedPolicy? {
        switch seedChoice {
        case .random:
            return .random
        case .fixed:
            return UInt32(seedText.trimmingCharacters(in: .whitespaces)).map { SeedPolicy.fixed($0) }
        case .increment:
            return UInt32(seedText.trimmingCharacters(in: .whitespaces)).map { SeedPolicy.increment(base: $0) }
        }
    }
}
