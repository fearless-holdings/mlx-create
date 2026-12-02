import Foundation
import MCGeneration
import MCLibrary

/// Following the job a `.result` message records: executor events move `status` and `phase`, and `resultState(for:)`
/// reads a cache the events and reloads refresh (docs/lld/agent.md §8).
extension ChatModel {
    /// A chat image landed: a large view that still shows the image it showed when the job was queued follows to the
    /// new image — and keeps following through a batch — so the newest result is what is open and what the next
    /// message is about. A close or a different large image since the queue ends the follow (D54/F2).
    func imageLanded(jobID: UUID, imageID: UUID) {
        autoOpenFire(jobID: jobID, imageID: imageID)
        guard let follow = largeFollow, follow.jobID == jobID, largeImageID == follow.imageID else { return }
        largeImageID = imageID
        largeFollow = (jobID, imageID)
    }

    /// D63: the first image of an armed job opens itself large when the view never moved since the send — a batch
    /// instead asks the grid to scroll back to the top, so the request's group is in view. The arm is spent either
    /// way, and the checks all read the live view: the epoch, the mode, the collection, nothing open large.
    private func autoOpenFire(jobID: UUID, imageID: UUID) {
        guard let arm = autoOpenArm, arm.jobID == jobID else { return }
        autoOpenArm = nil
        guard arm.epoch == viewEpoch, app.windowMode == .chat,
            app.currentCollection.id == arm.collectionID, largeImageID == nil
        else { return }
        let batch = resultJobs[jobID]?.batchCount ?? app.queueJobs.first(where: { $0.id == jobID })?.batchCount ?? 1
        if batch <= 1 {
            let savedRect = app.galleryTileFrame?(imageID)
            let images = resultImages[jobID] ?? []
            let imageIndex = images.firstIndex(where: { $0.id == imageID }) ?? max(0, (resultCounts[jobID] ?? 1) - 1)
            let pendingRect = app.galleryTileFrame?(PendingTile.id(jobID: jobID, index: imageIndex))
            openLarge(imageID, rect: savedRect ?? pendingRect)
            largeOpenedAutomatically = true
        } else {
            app.galleryScrollToTopRequest += 1
        }
    }

    /// One executor event, forwarded by `AppModel.handle(_:)` after its own projections.
    func handle(_ event: ExecutorEvent) async {
        switch event {
        case .progress(let jobID, let step, let total):
            guard case .generating(jobID) = phase else { return }
            followedProgress = (step, total)
            await updateFollowing()
        case .imageSaved(let jobID, _):
            await refreshJobCache(jobID: jobID, refreshImages: true)
            await updateFollowing()
        case .jobChanged(let jobID):
            // A status event can be the first event the follower sees — the executor can finish before the send's
            // `.result` append and `beginGenerating` land. Refreshing the one job's images here is still bounded,
            // and it is the retry that makes its terminal count and auto-open reliable.
            await refreshJobCache(jobID: jobID, refreshImages: true)
            await updateFollowing()
        case .calibrationChanged:
            // A thinking or still-queued turn waits on the measurement: the status names it while it runs.
            switch phase {
            case .thinking:
                publishStatus(app.isCalibrating ? .measuringSpeed : .thinking)
            case .generating:
                await updateFollowing()
            default:
                break
            }
        }
    }

    /// What a `.result` message's job reports now; nil for other kinds and `.stopped` for a job row that is gone.
    func resultState(for message: ChatMessageRecord) -> ChatResultState? {
        guard case .result(let result) = message.body else { return nil }
        guard let job = resultJobs[result.jobID] else { return .stopped }
        switch job.status {
        case .queued, .running, .paused:
            return .working
        case .done:
            return .done(imageCount: resultCounts[result.jobID] ?? 0)
        case .failed:
            return .failed(message: job.failure?.message ?? "The image could not be made.")
        case .cancelled:
            return .stopped
        }
    }

    /// Whether `jobID` recorded a `.result` in the shown conversation — the saves whose newest image the referent
    /// fallback can pick. A followed job from another collection and a manual render never qualify.
    func isConversationResult(_ jobID: UUID) -> Bool {
        messages.contains {
            if case .result(let result) = $0.body { return result.jobID == jobID }
            return false
        }
    }

    /// Re-reads one result job after one of its events. A save refreshes that job's batch-ordered images; a status
    /// change leaves the other jobs — and this job's image rows — alone, so a batch does not decode the whole
    /// conversation again for every landed image.
    func refreshJobCache(jobID: UUID, refreshImages: Bool) async {
        guard isConversationResult(jobID) || resultJobs[jobID] != nil || phase == .generating(jobID: jobID) else { return }
        if let job = try? await app.store.job(id: jobID) {
            resultJobs[jobID] = job
        } else {
            resultJobs.removeValue(forKey: jobID)
        }
        guard refreshImages else { return }
        let images = (try? await app.store.images(jobID: jobID)) ?? []
        resultImages[jobID] = images
        resultCounts[jobID] = images.count
    }

    /// Re-reads the job rows and saved-image counts of every `.result` in the shown conversation. A reload or a clear
    /// that starts during the reads may replace the conversation, so the read repeats against the messages shown then;
    /// it is never dropped, because the caller (an executor event) reads the followed job's new status right after.
    func refreshJobCache() async {
        while true {
            let revision = messagesRevision
            let cache = await readJobCache(for: messages)
            guard messagesRevision == revision else { continue }
            publishJobCache(cache)
            return
        }
    }

    /// The job rows, saved-image counts and batch-ordered images of every `.result` in `records`, read without
    /// publishing them. The images come from one `IN` query over every result job (D62); the counts are the same
    /// rows' lengths, which is what `savedImageCount` counts — rows keyed by job, no other filter either way.
    func readJobCache(for records: [ChatMessageRecord]) async -> (jobs: [UUID: Job], counts: [UUID: Int], images: [UUID: [LibraryImage]]) {
        var jobs: [UUID: Job] = [:]
        var counts: [UUID: Int] = [:]
        var resultIDs: [UUID] = []
        for record in records {
            guard case .result(let result) = record.body else { continue }
            if let job = try? await app.store.job(id: result.jobID) { jobs[result.jobID] = job }
            resultIDs.append(result.jobID)
        }
        var images = ((try? await app.store.images(jobIDs: resultIDs)) ?? [:])
        for id in resultIDs { counts[id] = images[id]?.count ?? 0 }
        // The followed job can sit in another collection after a switch mid-render; the conversation's `.result`
        // rows alone would then miss it and the pending status would reset to the batch's first image.
        if case .generating(let jobID) = phase, jobs[jobID] == nil {
            if let job = try? await app.store.job(id: jobID) { jobs[jobID] = job }
            let followedImages = (try? await app.store.images(jobID: jobID)) ?? []
            images[jobID] = followedImages
            counts[jobID] = followedImages.count
        }
        return (jobs, counts, images)
    }

    /// Makes `cache` the one `resultState(for:)`, `status` and the result strip read.
    func publishJobCache(_ cache: (jobs: [UUID: Job], counts: [UUID: Int], images: [UUID: [LibraryImage]])) {
        resultJobs = cache.jobs
        resultCounts = cache.counts
        resultImages = cache.images
    }

    /// When the conversation's newest `.result` job is still queued, running or paused, the turn follows it again so a
    /// relaunch or a collection switch mid-render keeps the status line (KTD18). The turn's user text is remembered
    /// for a later failure's retry.
    func resumeFollowing() async {
        guard phase == .idle else { return }
        guard
            let record = messages.last(where: {
                if case .result = $0.body { return true }
                return false
            }),
            case .result(let result) = record.body,
            let job = resultJobs[result.jobID],
            [.queued, .running, .paused].contains(job.status)
        else { return }
        turnUserText = messages.lazy.prefix(while: { $0.id < record.id }).last {
            if case .userText = $0.body { return true }
            return false
        }.flatMap {
            if case .userText(let text) = $0.body { return text }
            return nil
        }
        followedFromCurrentTurn = false
        beginGenerating(result.jobID)
        await updateFollowing()
    }

    /// Re-derives the pending status from the followed job, and ends the phase when the job ends. A finished job calls
    /// `turnDidFinish`; a failed one appends a retryable error; a cancelled or missing one just goes idle. After a
    /// collection switch the followed job is outside the shown conversation's cache, so it is read from the store.
    func updateFollowing() async {
        guard case .generating(let jobID) = phase else { return }
        var followed = resultJobs[jobID]
        if followed == nil {
            followed = try? await app.store.job(id: jobID)
            guard case .generating(jobID) = phase else { return }
            // A job outside the shown conversation has no cached image count either; it is read alongside.
            if followed != nil {
                let followedImages = (try? await app.store.images(jobID: jobID)) ?? []
                resultImages[jobID] = followedImages
                resultCounts[jobID] = followedImages.count
            }
        }
        guard let job = followed else {
            endPhase()
            await resumeHeldRequests()
            return
        }
        switch job.status {
        case .queued:
            let paused = await app.queue.isPauseRequested
            guard case .generating(jobID) = phase else { return }
            publishStatus(app.isCalibrating ? .measuringSpeed : paused ? .queuePaused : .waitingInQueue)
        case .paused:
            let paused = await app.queue.isPauseRequested
            guard case .generating(jobID) = phase else { return }
            publishStatus(paused ? .queuePaused : .waitingInQueue)
        case .running:
            publishStatus(
                .rendering(
                    step: followedProgress?.step, total: followedProgress?.total,
                    image: (resultCounts[jobID] ?? 0) + 1, of: job.batchCount))
        case .done:
            endPhase()
            turnDidFinish(jobID: jobID)
            await resumeHeldRequests()
        case .failed:
            // The phase ends first, so a pause or event that re-enters during the append does not record it twice.
            let message = job.failure?.message ?? "The image could not be made."
            let retryRequest = turnUserText
            endPhase()
            await append(.error(ChatFailure(text: message, retryRequest: retryRequest)), collectionID: job.collectionID)
            await resumeHeldRequests()
        case .cancelled:
            endPhase()
            await resumeHeldRequests()
        }
    }

}
