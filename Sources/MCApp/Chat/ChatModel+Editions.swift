import Foundation
import MCLibrary

/// A request an edition held back behind one of its messages, for example an offer card (D60, D69), to run later as
/// the turn it interrupted.
public struct HeldChatRequest: Sendable, Equatable {
    /// The user's request. Its `.userText` was recorded when it was held, so the replay does not record it again.
    public var text: String
    /// The collection the request belongs to.
    public var collectionID: UUID
    /// The message the request waited behind. The send-time view state Chat kept for it is used once.
    public var messageID: Int64
    /// The referent the request was pinned to (D59), if any.
    public var referentImageID: UUID?
    /// The agent-only note the request carried, if any.
    public var agentNote: String?
    /// Whether the recorded user text to leave out of the agent's history is the newest one above `messageID` (an
    /// offer the turn wrote right after it) rather than the newest overall.
    public var recordedAboveMessage: Bool

    public init(
        text: String, collectionID: UUID, messageID: Int64, referentImageID: UUID? = nil, agentNote: String? = nil,
        recordedAboveMessage: Bool = true
    ) {
        self.text = text
        self.collectionID = collectionID
        self.messageID = messageID
        self.referentImageID = referentImageID
        self.agentNote = agentNote
        self.recordedAboveMessage = recordedAboveMessage
    }
}

/// What an edition's Chat features may do with the conversation (D69).
extension ChatModel {
    /// Records a message in `collectionID` and shows it while that collection is current. Nil when the write fails;
    /// the app's error line then holds the store's message.
    @discardableResult
    public func appendMessage(
        _ body: ChatMessageBody, author: ChatAuthor = .agent, collectionID: UUID
    ) async -> ChatMessageRecord? {
        await append(body, author: author, collectionID: collectionID)
    }

    /// Writes `body` back over `record` in the store and the shown conversation.
    public func updateMessage(_ record: ChatMessageRecord, body: ChatMessageBody) async {
        do {
            try await app.store.updateChatMessage(id: record.id, body: body)
        } catch {
            app.lastError = app.message(for: error)
        }
        replaceMessage(
            ChatMessageRecord(
                id: record.id, collectionID: record.collectionID, author: record.author,
                body: body, jobID: record.jobID, createdAt: record.createdAt))
    }

    /// Whether Chat can start a turn now: the models are loaded and no turn runs.
    public var canStartHeldRequest: Bool {
        app.modelsLoaded && phase == .idle
    }

    /// Starts `held` as the turn it interrupted: claims the turn, runs `prepare` (for example to clear the request
    /// from its card), then plans it again with its referent and note. Returns false, running nothing, when a turn is
    /// already running or the models are not loaded yet. Held requests are offered again when the turn ends.
    @discardableResult
    public func replayHeldRequest(_ held: HeldChatRequest, prepare: @MainActor () async -> Void = {}) async -> Bool {
        guard canStartHeldRequest, beginTurn() else { return false }
        turnCollectionID = held.collectionID
        turnReferentImageID = held.referentImageID
        turnAgentNote = held.agentNote
        let viewSnapshot = heldViewSnapshots.removeValue(forKey: held.messageID)
        await prepare()
        turnTask = Task {
            await self.runTurn(
                text: held.text, collectionID: held.collectionID,
                replayingUserText: true, replayingBelowMessageID: held.recordedAboveMessage ? held.messageID : nil,
                viewSnapshot: viewSnapshot)
            await self.resumeHeldRequests()
        }
        return true
    }
}
