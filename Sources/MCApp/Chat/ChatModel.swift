import Foundation
import MCGeneration
import MCLibrary

/// What the agent is doing now (docs/lld/agent.md §2).
enum ChatPhase: Equatable, Sendable {
    case idle
    /// The agent model is planning a reply.
    case thinking
    /// A queued job the turn made is being followed.
    case generating(jobID: UUID)
    /// The after-image check is reading the made image (D59). It never blocks a send.
    case checking(jobID: UUID)
}

/// The pending message's status. Views format it; no user-facing string lives here except in ``ChatCopy``.
enum ChatStatus: Equatable, Sendable {
    case thinking
    /// The job is queued behind other work.
    case waitingInQueue
    /// The turn is waiting on the on-device speed measurement (D48), which runs once per engine version.
    case measuringSpeed
    /// The job is rendering; `image` and `of` are 1-based.
    case rendering(step: Int?, total: Int?, image: Int, of: Int)
    case queuePaused
    /// The check is reading the image (D59).
    case checking
}

/// What a result message shows, read from its job (never stored).
enum ChatResultState: Equatable, Sendable {
    case working
    case done(imageCount: Int)
    case failed(message: String)
    case stopped
}

/// The large-view state a send was claimed with (D63). Planning can take seconds; eligibility is judged against
/// this snapshot, not against whichever image happens to be open when the agent answers.
struct SendViewSnapshot: Equatable {
    var largeImageID: UUID?
    var collectionID: UUID
    var epoch: Int
}

/// Chat mode's state and actions (docs/lld/agent.md §7): the current collection's conversation, the turn in flight and
/// the job it follows. Planning runs through `MCAgent`, generation through the composer and persistence through the
/// store; nothing infers here.
/// Where the large view's open came from (W6): the image and its source rect in the window's top-left space when
/// the open animates from it — a grid tile or a strip thumbnail — nil for a plain fade-scale entrance.
struct LargeOpenSource: Equatable {
    var imageID: UUID
    var rect: CGRect?
}

/// The named coordinate space of Chat mode's content ZStack (W6). The zoom overlay's rects — strip thumbnails, the
/// fitted large image and the converted AppKit tile frames — are all reported in it, so they agree to the point.
enum ChatModeSpace {
    static let coordinateSpace = "chatModeContent"
}

/// The zoom overlay's rect conversion (W6). Pure so the arithmetic is testable.
enum ChatZoomGeometry {
    /// A rect in the window's top-left space moved into the content's named space: the content ZStack's origin in
    /// window space is subtracted. The window's SwiftUI global space and the AppKit y-flip both measure from the
    /// window's top, so this one subtraction is the whole conversion.
    static func convertToContentSpace(_ rect: CGRect, contentOrigin: CGPoint) -> CGRect {
        rect.offsetBy(dx: -contentOrigin.x, dy: -contentOrigin.y)
    }
}

@MainActor @Observable
final class ChatModel {
    unowned let app: AppModel

    /// The current collection's conversation, oldest first (newest 200). `reloadMessages()` fills it.
    private(set) var messages: [ChatMessageRecord] = []
    /// Moves on with every reload start and every whole-conversation replace, so only the newest reload publishes and a
    /// clear drops the reloads in flight.
    @ObservationIgnored private(set) var messagesRevision = 0
    /// The text being composed; ``send()`` clears it.
    var input = ""
    private(set) var phase: ChatPhase = .idle
    /// nil while idle.
    private(set) var status: ChatStatus?
    /// The agent's sentence so far while a reply streams (R32); nil otherwise.
    private(set) var streamingText: String?
    /// The image shown large in Chat mode, set by the view. First choice for the referent (D57).
    /// Every change moves the view epoch on, so an armed auto-open can tell the user touched the view since (D63).
    var largeImageID: UUID? {
        didSet {
            viewEpoch += 1
            // Any change but the auto-open's own is the view's or the user's doing; the auto-open sets the flag
            // again right after its assignment.
            largeOpenedAutomatically = false
        }
    }
    /// The source the current open animates from (W6); nil for a fade-scale entrance or a step. Written by
    /// `openLarge`, cleared when the open is replaced without a zoom.
    var largeOpenSource: LargeOpenSource?
    /// Strip thumbnails report their global frames here, keyed by image id, so an open from the strip can zoom from
    /// the thumbnail. Only visible rows hold entries.
    var stripFrames: [UUID: CGRect] = [:]
    /// Overflow chips report their frames here, keyed by their result job. The fifth image has no measured thumbnail
    /// of its own, so the chip is the zoom source for opening it.
    var stripOverflowFrames: [UUID: CGRect] = [:]
    /// The fitted image frame the open large view reports, in the window's top-left space (W6). The close zoom
    /// springs from it.
    var largeFittedFrame: CGRect?

    /// Opens an image large recording where the entrance zooms from (W6). `rect` is in the window's top-left space;
    /// nil means the fallback fade-scale.
    func openLarge(_ id: UUID, rect: CGRect?) {
        largeOpenSource = LargeOpenSource(imageID: id, rect: rect)
        largeImageID = id
    }
    /// How many times the large view, the mode or the collection changed. An armed auto-open records it and fires
    /// only while it stands still (D63).
    private(set) var viewEpoch = 0
    /// The auto-open a queued turn armed: job, collection and the epoch at queue time (D63). Nil once it fires or
    /// the turn never qualified.
    var autoOpenArm: (jobID: UUID, collectionID: UUID, epoch: Int)?
    /// True while the open large view was opened by the auto-open, so it must not pull focus out of the chat input.
    var largeOpenedAutomatically = false
    /// The job and the image the large view showed when that job was queued. While the large view still shows that
    /// image, each of the job's images takes the large view as it lands; a close or another large image ends the
    /// follow (D54/F2).
    var largeFollow: (jobID: UUID, imageID: UUID)?
    /// The task of the turn in flight, kept so a test can await it (as `enhanceTask` is).
    var turnTask: Task<Void, Never>?
    /// The task of the check in flight (D59); a send cancels it.
    var checkTask: Task<Void, Never>?
    /// The cards whose Accept flow is running now, so a reload or refresh can tell a live install from one a
    /// relaunch left behind.
    var activeDownloadMessageIDs: Set<Int64> = []
    /// Mutual exclusion for `offerGreetingIfNeeded`: a concurrent run raises the flag and the in-flight run
    /// repeats, so two overlapping model refreshes cannot append the greeting twice.
    var greetingRunning = false
    var greetingAgain = false

    /// The collection the running turn writes to, captured when the turn is claimed — `send` or a card's held
    /// request — so a switch mid-turn never misfiles a message and a clear can tell whose work the phase is.
    var turnCollectionID: UUID?
    /// The user text of the running turn; a failed job's error offers it again.
    var turnUserText: String?
    /// A referent the sender pinned (D59's Fix it), first choice ahead of `largeImageID` for that one turn.
    var turnReferentImageID: UUID?
    /// Text appended to the user turn the agent sees, never stored or shown.
    var turnAgentNote: String?
    /// The send-time view state of requests parked on download cards, keyed by the card message. It is session
    /// state, not conversation data: after a relaunch a replayed request must not inherit an auto-open arm (D63).
    var heldViewSnapshots: [Int64: SendViewSnapshot] = [:]
    /// Whether the followed job's turn ran in this session; a relaunched job's finish never starts the check (D59).
    var followedFromCurrentTurn = false
    /// The newest `.progress` step and total the followed job reported.
    var followedProgress: (step: Int, total: Int)?
    /// The job rows and saved-image counts behind `resultState(for:)` and `status`, refreshed on events and reload.
    var resultJobs: [UUID: Job] = [:]
    var resultCounts: [UUID: Int] = [:]
    /// The images of every result job, batch order, behind the result strip (D62). Read in the same batched query
    /// the counts come from, so both always agree.
    var resultImages: [UUID: [LibraryImage]] = [:]

    init(app: AppModel) {
        self.app = app
    }

    /// A mode change or a collection switch moves the view epoch on, disarming any auto-open in wait (D63).
    func noteViewChange() {
        viewEpoch += 1
    }

    /// Whether a turn is planning or generating: Send is a no-op meanwhile. The check does not count (D59), so Send
    /// stays live while it reads the image.
    var isWorking: Bool {
        if case .checking = phase { return false }
        return phase != .idle
    }

    /// Idle with a non-blank `input`.
    var canSend: Bool {
        !isWorking && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Sends `input` as the user's message and clears it.
    func send() async {
        guard canSend else { return }
        let text = input
        input = ""
        await send(text: text)
    }

    /// Sends `text` as the user's message; suggestion and retry buttons use this. Ignored while a turn runs or when
    /// the text is blank.
    /// `agentNote` is appended to the text the agent sees only: the stored and shown `.userText` stays `text`.
    func send(text: String, referentImageID: UUID? = nil, agentNote: String? = nil) async {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if case .checking = phase {
            // A send during the check cancels it silently and starts the turn instead (D59).
            checkTask?.cancel()
            endPhase()
        }
        await app.ensureCurrentCollection()
        guard beginTurn() else { return }
        let collectionID = app.currentCollection.id
        let viewSnapshot = SendViewSnapshot(largeImageID: largeImageID, collectionID: collectionID, epoch: viewEpoch)
        turnCollectionID = collectionID
        turnReferentImageID = referentImageID
        turnAgentNote = agentNote
        turnTask = Task {
            await self.runTurn(text: text, collectionID: collectionID, viewSnapshot: viewSnapshot)
            await self.resumeHeldRequests()
        }
    }

    /// Claims the turn synchronously: true while it was idle, marking it thinking so a send racing this one returns
    /// instead of starting a second turn. `runTurn` marks the same state again.
    func beginTurn() -> Bool {
        guard phase == .idle else { return false }
        beginThinking()
        return true
    }

    /// Stops the turn (AE5): a planning reply is cancelled mid-stream and records nothing beyond the user's message;
    /// a generating job is cancelled and the job's own event ends the phase.
    func stop() async {
        switch phase {
        case .thinking:
            turnTask?.cancel()
        case .generating(let jobID):
            try? await app.executor.cancel(jobID)
        case .checking:
            checkTask?.cancel()
        case .idle:
            break
        }
    }

    /// Records the chosen suggestion on its question, then sends it as the user's message.
    func chooseSuggestion(_ suggestion: String, messageID: Int64) async {
        guard let record = messages.first(where: { $0.id == messageID }),
            case .question(let question) = record.body
        else { return }
        let marked = ChatQuestion(text: question.text, suggestions: question.suggestions, chosen: suggestion)
        do {
            try await app.store.updateChatMessage(id: messageID, body: .question(marked))
        } catch {
            app.lastError = app.message(for: error)
        }
        replaceMessage(
            ChatMessageRecord(
                id: record.id, collectionID: record.collectionID, author: record.author,
                body: .question(marked), jobID: record.jobID, createdAt: record.createdAt))
        await send(text: suggestion)
    }

    /// An `.error` message's retry button sends its `retryRequest` again.
    func retry(messageID: Int64) async {
        guard let record = messages.first(where: { $0.id == messageID }),
            case .error(let failure) = record.body, let request = failure.retryRequest
        else { return }
        await send(text: request)
    }

    /// Removes every message of `collectionID` — the collection the confirmation named. A turn or followed job
    /// that belongs to it is stopped first; work still followed from another collection keeps running, because a
    /// mid-render switch leaves it following there and its conversation is not the one cleared. Images and jobs
    /// are untouched.
    func clearConversation(collectionID: UUID) async {
        if await phaseBelongs(to: collectionID) {
            await stop()
            if phase != .thinking { endPhase() }
            followedProgress = nil
        }
        do {
            try await app.store.clearChatMessages(collectionID: collectionID)
        } catch {
            app.lastError = app.message(for: error)
        }
        // The shown messages are this collection's only while it is still current; a switch that landed during
        // the confirmation would have made them another's.
        guard collectionID == app.currentCollection.id else { return }
        loadMessages([])
        resultJobs = [:]
        resultCounts = [:]
        resultImages = [:]
    }

    /// Whether the phase's work belongs to `collectionID`: a thinking turn's collection was captured when the turn
    /// was claimed, and a followed or checked job's comes from its row.
    private func phaseBelongs(to collectionID: UUID) async -> Bool {
        switch phase {
        case .idle:
            return false
        case .thinking:
            return turnCollectionID == collectionID
        case .generating(let jobID), .checking(let jobID):
            if let job = resultJobs[jobID] { return job.collectionID == collectionID }
            return (try? await app.store.job(id: jobID))?.collectionID == collectionID
        }
    }

    /// Loads the current collection's conversation (newest 200) and refreshes the result cache, so launch and a
    /// collection switch show what the library holds. An in-flight `.result` job is followed again (KTD18).
    func reloadMessages() async {
        let collectionID = app.currentCollection.id
        messagesRevision += 1
        let revision = messagesRevision
        do {
            let records = try await app.store.chatMessages(collectionID: collectionID, limit: 200)
            // The cache is read first and published with the messages, so a row never appears stopped and then turns
            // done, which would announce an old result.
            let cache = await readJobCache(for: records)
            // A later reload or a clear during these reads owns the conversation now; these records are stale.
            guard app.currentCollection.id == collectionID, messagesRevision == revision else { return }
            loadMessages(records)
            publishJobCache(cache)
        } catch {
            app.lastError = app.message(for: error)
            await refreshJobCache()
        }
        await resumeFollowing()
        await reconcileCards()
        await offerGreetingIfNeeded()
        await resumeHeldRequests()
    }
}

/// The writes the turn, context and jobs files make; `private(set)` keeps them inside this file.
extension ChatModel {
    /// Appends the record to the shown conversation.
    func recordMessage(_ record: ChatMessageRecord) {
        messages.append(record)
    }

    /// Replaces the whole conversation, as a load or a clear does.
    func loadMessages(_ records: [ChatMessageRecord]) {
        messages = records
        messagesRevision += 1
    }

    /// Replaces one record in place, as a marked `chosen` does.
    func replaceMessage(_ record: ChatMessageRecord) {
        if let index = messages.firstIndex(where: { $0.id == record.id }) { messages[index] = record }
    }

    /// The turn entered its planning phase. While the once-per-version speed measurement runs, that is what the
    /// status says instead of "Thinking…" (D48); the `.calibrationChanged` event switches it back.
    func beginThinking() {
        phase = .thinking
        status = app.isCalibrating ? .measuringSpeed : .thinking
        streamingText = ""
    }

    /// The turn is following `jobID`.
    func beginGenerating(_ jobID: UUID) {
        phase = .generating(jobID: jobID)
        status = .waitingInQueue
    }

    /// The after-image check started on `jobID` (D59).
    func beginChecking(_ jobID: UUID) {
        phase = .checking(jobID: jobID)
        status = .checking
    }

    /// The turn ended: idle, nothing pending. `streamingText` is cleared by the turn's own cleanup.
    func endPhase() {
        phase = .idle
        status = nil
    }

    /// Updates the pending status a job event derived.
    func publishStatus(_ value: ChatStatus?) {
        status = value
    }

    /// Publishes the sentence the agent reply has streamed so far (R32).
    func publishStream(_ text: String?) {
        streamingText = text
    }
}
