import Foundation
import Testing

@testable import MCApp

/// The result strip's data (D62): the conversation caches each result job's images in making order beside the job and
/// the count, refreshed as images land, and a deleted image drops out of the strip. Multi-image jobs come from an
/// edition's plan (D69, `makeImagesPerJob`).
private let riPairPlan =
    #"{"intent":"","text":"Two foxes.","action":"generate","model":"m1","prompt":"a sitting fox","size":"square","seed":"new","loras":[],"count":2}"#

@MainActor @Suite struct ChatResultImagesTests {
    @Test func aFinishedMultiImageJobCachesBothImagesInOrder() async throws {
        let harness = try await chatHarness(
            script: chatImageNow, chat: { _, _ in planReply(riPairPlan) }, configure: { $0.makeImagesPerJob(1) })
        let chat = harness.model.chat!

        await chat.send(text: "two foxes")
        await chat.turnTask?.value
        try await eventually { chat.phase == .idle }

        let result = chat.messages.last { message in
            if case .result = message.body { return true }
            return false
        }
        let jobID = try #require(result?.jobID)
        let stored = try await harness.store.images(jobID: jobID)
        #expect(stored.count == 2)
        #expect(chat.resultImages[jobID]?.map(\.id) == stored.map(\.id))
        #expect(chat.resultCounts[jobID] == 2)
    }

    @Test func aDeletedImageDropsOutOfTheStripCache() async throws {
        let harness = try await chatHarness(
            script: chatImageNow, chat: { _, _ in planReply(riPairPlan) }, configure: { $0.makeImagesPerJob(1) })
        let chat = harness.model.chat!

        await chat.send(text: "two foxes")
        await chat.turnTask?.value
        try await eventually { chat.phase == .idle }
        let jobID = try #require(chat.resultImages.keys.first)
        let first = try #require(chat.resultImages[jobID]?.first)

        await harness.model.reload()
        harness.model.gallerySelection = [first.id]
        await harness.model.deleteSelected()
        #expect(chat.resultImages[jobID]?.contains { $0.id == first.id } == false)
        #expect(chat.resultImages[jobID]?.count == 1)
        #expect(chat.resultCounts[jobID] == 1)
    }

    @Test func aLandedImageIsRecordedForTheEntrance() async throws {
        let harness = try await chatHarness(
            script: chatImageNow, chat: { _, _ in planReply(riPairPlan) }, configure: { $0.makeImagesPerJob(1) })
        let chat = harness.model.chat!
        // The entrance is recorded only once the grid is up: the first load shows the image anyway.
        await harness.model.reload()
        try await eventually { harness.model.galleryLoaded }
        #expect(harness.model.newlyLandedImageIDs.isEmpty)

        await chat.send(text: "two foxes")
        await chat.turnTask?.value
        try await eventually { chat.phase == .idle }
        // The store write lands before the model's projection of it, so wait on the projection itself. No
        // collection view runs in the harness, so the entrance ids stay recorded: proof they came from the
        // landing path. A direct store write (import, tests) never lands in the set.
        try await eventually { harness.model.newlyLandedImageIDs.count == 2 }
    }

    /// A landed image that opens large leaves no grid on screen, so its entrance marker is consumed at once rather
    /// than animating when the preview later closes.
    @Test func anAutoOpenedImageConsumesItsEntranceMarker() async throws {
        let harness = try await chatHarness(
            script: chatImageNow,
            chat: { _, _ in
                planReply(
                    #"{"intent":"","text":"One fox.","action":"generate","model":"m1","prompt":"a sitting fox","size":"square","seed":"new","loras":[],"count":1}"#
                )
            })
        let chat = harness.model.chat!
        await harness.model.reload()
        try await eventually { harness.model.galleryLoaded }

        await chat.send(text: "a sitting fox")
        await chat.turnTask?.value
        try await eventually { chat.phase == .idle }

        #expect(chat.largeImageID != nil)
        #expect(harness.model.newlyLandedImageIDs.isEmpty)
    }

    @Test func aDirectStoreWriteRecordsNoEntrance() async throws {
        let harness = try await chatHarness()
        _ = try await harness.saveImage(prompt: "a sitting fox")
        #expect(harness.model.newlyLandedImageIDs.isEmpty)
    }
}
