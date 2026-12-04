import Foundation
import MCLibrary
import Testing

@testable import MCApp

/// A large view that still shows the image a turn started from follows to each image the turn lands (D54/F2): the
/// newest result stays open and becomes the next turn's explicit referent. Closing the large view or opening another
/// image in the meantime ends the follow.
private let lfFirstPlan =
    #"{"intent":"","text":"One fox coming up.","action":"generate","model":"m1","prompt":"a sitting fox","size":"square","seed":"new","loras":[],"count":1}"#
private let lfNextPlan =
    #"{"intent":"","text":"Same again.","action":"generate","model":"m1","prompt":"a standing fox","size":"square","seed":"new","loras":[],"count":1}"#
private let lfPairPlan =
    #"{"intent":"","text":"Two foxes.","action":"generate","model":"m1","prompt":"a standing fox","size":"square","seed":"new","loras":[],"count":2}"#

@MainActor @Suite struct ChatLargeFollowTests {
    /// Drives one turn to idle and returns its saved images.
    @discardableResult
    private func turn(_ harness: AppHarness, _ text: String) async throws -> [LibraryImage] {
        let chat = harness.model.chat!
        let before = Set(chat.messages.map(\.id))
        await chat.send(text: text)
        await chat.turnTask?.value
        try await eventually { chat.phase == .idle }
        let result = chat.messages.last { message in
            if case .result = message.body, !before.contains(message.id) { return true }
            return false
        }
        guard let jobID = result?.jobID else { return [] }
        return try await harness.store.images(jobID: jobID)
    }

    /// Sends while the image render is held, changes `largeImageID` mid-render, releases and waits for idle.
    private func sendHeldThenRelease(
        _ harness: AppHarness, _ text: String, changeLargeImageTo imageID: UUID?
    ) async throws {
        let chat = harness.model.chat!
        await chat.send(text: text)
        try await harness.engineHasReceived("v1/images/generations")
        chat.largeImageID = imageID
        EngineStubProtocol.finishHeld(harness.endpoint)
        await chat.turnTask?.value
        try await eventually { chat.phase == .idle }
    }

    @Test func aLandedImageTakesTheLargeViewAndBecomesTheNextReferent() async throws {
        let harness = try await chatHarness(
            script: chatImageNow,
            chat: { number, _ in number == 1 ? planReply(lfFirstPlan) : planReply(lfNextPlan) })
        let chat = harness.model.chat!

        // Turn 1 lands A; the user has it large when turn 2's job is queued.
        let imageA = try #require(try await turn(harness, "a sitting fox").first)
        chat.largeImageID = imageA.id

        // Turn 2's image lands: the large view switches to it.
        let imageB = try #require(try await turn(harness, "make it stand").first)
        try await eventually { chat.largeImageID == imageB.id }

        // Turn 3's referent is the image now open — B, the one the large view followed to — marked explicit.
        let context = await chat.buildContext(history: [], newUserText: "make it jump")
        #expect(context.referent?.isExplicit == true)
        #expect(context.referent?.settings == imageB.settings)
        _ = try await turn(harness, "make it jump")
    }

    @Test func aClosedLargeViewStaysClosedWhenTheImageLands() async throws {
        let harness = try await chatHarness(
            script: chatImageHeld, chat: { _, _ in planReply(lfFirstPlan) })
        let imageA = try await harness.saveImage(prompt: "a sitting fox")
        harness.model.chat!.largeImageID = imageA.id

        try await sendHeldThenRelease(harness, "make it stand", changeLargeImageTo: nil)
        #expect(harness.model.chat!.largeImageID == nil)
    }

    @Test func anotherImageOpenedLargeEndsTheFollow() async throws {
        let harness = try await chatHarness(
            script: chatImageHeld, chat: { _, _ in planReply(lfFirstPlan) })
        let imageA = try await harness.saveImage(prompt: "a sitting fox")
        let imageC = try await harness.saveImage(prompt: "a running fox")
        harness.model.chat!.largeImageID = imageA.id

        try await sendHeldThenRelease(harness, "make it stand", changeLargeImageTo: imageC.id)
        #expect(harness.model.chat!.largeImageID == imageC.id)
    }

    /// Through an edition's multi-image plan (D69).
    @Test func aMultiImageJobFollowsToTheImageThatLandedLast() async throws {
        let harness = try await chatHarness(
            script: chatImageNow, chat: { _, _ in planReply(lfPairPlan) }, configure: { $0.makeImagesPerJob(1) })
        let imageA = try await harness.saveImage(prompt: "a sitting fox")
        harness.model.chat!.largeImageID = imageA.id

        let images = try await turn(harness, "two foxes")
        #expect(images.count == 2)
        try await eventually { harness.model.chat!.largeImageID == images.last?.id }
    }

    @Test func nothingOpenLargeAutoOpensTheSingleImage() async throws {
        // D63 amends D54 here: the single image of a turn sent with nothing open opens large by itself.
        let harness = try await chatHarness(
            script: chatImageNow, chat: { _, _ in planReply(lfFirstPlan) })
        #expect(harness.model.chat!.largeImageID == nil)

        let images = try await turn(harness, "a sitting fox")
        try await eventually { harness.model.chat!.largeImageID == images.first?.id }
    }

    @Test func aFilteredOutLandingStillTakesTheLargeView() async throws {
        let harness = try await chatHarness(
            script: chatImageNow,
            chat: { number, _ in number == 1 ? planReply(lfFirstPlan) : planReply(lfNextPlan) })
        let chat = harness.model.chat!

        // Turn 1 lands A, opened large; a search that hides the next result keeps it out of the grid.
        let imageA = try #require(try await turn(harness, "a sitting fox").first)
        chat.largeImageID = imageA.id
        await harness.model.setGallerySearch("a lighthouse")

        // Turn 2's image never reaches the grid, but the large-view follow is the turn's, not the grid's
        // (D54/F2): it still takes the large view and becomes the next message's referent.
        let imageB = try #require(try await turn(harness, "make it stand").first)
        #expect(!harness.model.galleryImages.contains { $0.id == imageB.id })
        try await eventually { chat.largeImageID == imageB.id }
        let context = await chat.buildContext(history: [], newUserText: "make it jump")
        #expect(context.referent?.isExplicit == true)
        #expect(context.referent?.settings == imageB.settings)
    }
}
