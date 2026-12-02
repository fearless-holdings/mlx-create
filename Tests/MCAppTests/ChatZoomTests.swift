import Foundation
import MCLibrary
import Testing

@testable import MCApp

/// The zoom-from-source state (W6): every open path records where the entrance springs from, a step swaps with no
/// source, and the auto-open uses the tile the grid provider reports. The overlay animation itself is view code.
private let zoomPlan =
    #"{"intent":"","text":"One fox coming up.","action":"generate","model":"m1","prompt":"a sitting fox","size":"square","seed":"new","loras":[],"count":1}"#

@MainActor @Suite struct ChatZoomTests {
    @Test func openingLargeRecordsTheSourceRect() async throws {
        let harness = try await chatHarness(
            script: chatImageNow, chat: { _, _ in planReply(zoomPlan) })
        let chat = harness.model.chat!
        let image = try await harness.saveImage(prompt: "a sitting fox")
        let rect = CGRect(x: 40, y: 80, width: 120, height: 120)

        chat.openLarge(image.id, rect: rect)

        #expect(chat.largeImageID == image.id)
        #expect(chat.largeOpenSource == LargeOpenSource(imageID: image.id, rect: rect))
    }

    @Test func openingWithoutARectRecordsTheFallback() async throws {
        let harness = try await chatHarness(
            script: chatImageNow, chat: { _, _ in planReply(zoomPlan) })
        let chat = harness.model.chat!
        let image = try await harness.saveImage(prompt: "a sitting fox")

        chat.openLarge(image.id, rect: nil)

        #expect(chat.largeOpenSource == LargeOpenSource(imageID: image.id, rect: nil))
    }

    @Test func steppingInsideTheLargeViewRecordsNoSource() async throws {
        let harness = try await chatHarness(
            script: chatImageNow, chat: { _, _ in planReply(zoomPlan) })
        let chat = harness.model.chat!
        harness.model.windowMode = .chat
        let first = try await harness.saveImage(prompt: "first")
        let second = try await harness.saveImage(prompt: "second")
        await harness.model.reloadGallery()
        chat.openLarge(first.id, rect: CGRect(x: 0, y: 0, width: 100, height: 100))

        let order = harness.model.galleryImages.map(\.id)
        let offset = try #require(order.firstIndex(of: second.id)) - order.firstIndex(of: first.id)!
        await harness.model.stepImageSelection(from: first.id, by: offset)

        #expect(chat.largeImageID == second.id)
        #expect(chat.largeOpenSource == nil)
    }

    @Test func theAutoOpenRecordsTheTileRectTheProviderReports() async throws {
        let harness = try await chatHarness(
            script: chatImageNow, chat: { _, _ in planReply(zoomPlan) })
        let chat = harness.model.chat!
        let tileRect = CGRect(x: 12, y: 34, width: 150, height: 150)
        harness.model.galleryTileFrame = { _ in tileRect }

        await chat.send(text: "a sitting fox")
        await chat.turnTask?.value
        try await eventually { chat.phase == .idle }

        let opened = try #require(chat.largeImageID)
        #expect(chat.largeOpenSource == LargeOpenSource(imageID: opened, rect: tileRect))
    }

    @Test func theAutoOpenUsesTheVisiblePendingTileWhenTheImageHasNoTileYet() async throws {
        let harness = try await chatHarness(
            script: chatImageNow, chat: { _, _ in planReply(zoomPlan) })
        let chat = harness.model.chat!
        let pendingRect = CGRect(x: 12, y: 34, width: 150, height: 150)
        harness.model.galleryTileFrame = { id in
            let isSavedResult = chat.resultImages.values.flatMap { $0 }.contains { $0.id == id }
            return isSavedResult ? nil : pendingRect
        }

        await chat.send(text: "a sitting fox")
        await chat.turnTask?.value
        try await eventually { chat.phase == .idle }

        let opened = try #require(chat.largeImageID)
        #expect(chat.largeOpenSource == LargeOpenSource(imageID: opened, rect: pendingRect))
    }

    @Test func theContentSpaceConversionSubtractsTheOrigin() {
        // A tile rect in the window's top-left space moves into the content ZStack's named space by subtracting the
        // content's origin — the toolbar height on this window, so source and destination agree to the point.
        let windowRect = CGRect(x: 40, y: 120, width: 150, height: 150)
        let converted = ChatZoomGeometry.convertToContentSpace(windowRect, contentOrigin: CGPoint(x: 0, y: 52))
        #expect(converted == CGRect(x: 40, y: 68, width: 150, height: 150))
        // A window whose content starts at the very top converts nothing.
        #expect(
            ChatZoomGeometry.convertToContentSpace(windowRect, contentOrigin: .zero) == windowRect)
    }

    @Test func theAutoOpenWithoutAProviderRecordsTheFallback() async throws {
        let harness = try await chatHarness(
            script: chatImageNow, chat: { _, _ in planReply(zoomPlan) })
        let chat = harness.model.chat!
        // No provider: the grid is not on screen or the tile is not visible, so the entrance fades and scales.
        harness.model.galleryTileFrame = nil

        await chat.send(text: "a sitting fox")
        await chat.turnTask?.value
        try await eventually { chat.phase == .idle }

        let opened = try #require(chat.largeImageID)
        #expect(chat.largeOpenSource == LargeOpenSource(imageID: opened, rect: nil))
    }
}
