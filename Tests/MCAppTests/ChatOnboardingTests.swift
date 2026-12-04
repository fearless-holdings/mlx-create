import Foundation
import MCLibrary
import Testing

@testable import MCApp

/// First-launch readiness (D60, amended 2026-11-24; D68): Chat shows its setup screen until the engine lists a
/// local language model that can see pictures, then greets an empty conversation once. Image models are not part of
/// readiness: a turn without one records the not-ready error.
private let setupSayPlan = #"{"intent":"","text":"Of course.","action":"say"}"#

@MainActor @Suite struct ChatOnboardingTests {
    /// A fresh install: nothing but `models` on the engine and the greeting not yet shown.
    private func freshHarness(
        models: [(id: String, architecture: String)] = [],
        chat: @escaping FakeEngine.ChatScript = { _, _ in planReply(setupSayPlan) }
    ) async throws -> AppHarness {
        try await chatHarness(chat: chat, models: models, hasSeenGreeting: false)
    }

    /// Adds the agent the way a user does: its folder lands in the Models folder and the engine lists it.
    private func installAgent(_ harness: AppHarness) {
        harness.engine.setModels([(id: agentModel, architecture: "gemma4")])
    }

    private func greetingCount(_ chat: ChatModel) -> Int {
        chat.messages.filter {
            if case .agentText(let text) = $0.body { return text == ChatCopy.greeting }
            return false
        }.count
    }

    private func downloadCards(_ chat: ChatModel) -> [ChatDownload] {
        chat.messages.compactMap {
            if case .download(let card) = $0.body { return card }
            return nil
        }
    }

    @Test func aFirstLaunchPostsNoSetupCardAndNoGreeting() async throws {
        let harness = try await freshHarness()
        let chat = harness.model.chat!
        await harness.model.refreshModels()

        #expect(!chat.chatReady)
        #expect(chat.messages.isEmpty)
        #expect(downloadCards(chat).isEmpty)
    }

    @Test func theGreetingPostsOnceWhenTheAgentIsListedOnAnEmptyConversation() async throws {
        let harness = try await freshHarness()
        let chat = harness.model.chat!
        await harness.model.refreshModels()
        #expect(chat.messages.isEmpty)

        installAgent(harness)

        // Two overlapping refreshes must not post the greeting twice.
        async let firstRefresh = harness.model.refreshModels()
        async let secondRefresh = harness.model.refreshModels()
        await firstRefresh
        await secondRefresh

        try await eventually { greetingCount(chat) == 1 }
        #expect(chat.chatReady)
        #expect(chat.messages.count == 1)
        #expect(downloadCards(chat).isEmpty)
    }

    @Test func chatIsReadyWithTheAgentListedAndNoImageModel() async throws {
        // The engine lists only the agent; `app.models` holds it as an unavailable non-image entry, so no
        // selectable image model exists — readiness must not ask for one.
        let harness = try await chatHarness(models: [(agentModel, "gemma4")], hasSeenGreeting: false)
        let chat = harness.model.chat!

        #expect(chat.chatReady)
        #expect(!harness.model.models.contains(where: ModelSelection.isSelectable))
        try await eventually { greetingCount(chat) == 1 }
    }

    @Test func aSendWithNoModelOptionsAtAllFailsNotReady() async throws {
        // No image model is listed and the edition offers none: the agent has nothing to plan with, so the
        // request fails instead of asking it.
        let harness = try await freshHarness(models: [(agentModel, "gemma4")])
        let chat = harness.model.chat!
        #expect(chat.chatReady)

        await chat.send(text: "a fox")
        await chat.turnTask?.value

        #expect(agentChatRequests(harness).isEmpty)
        guard case .error(let failure) = chat.messages.last?.body else {
            Issue.record("the turn did not record the not-ready error")
            return
        }
        #expect(failure.text == ChatCopy.noImageModel)
        #expect(failure.retryRequest == "a fox")
    }

    @Test func clearingOrSwitchingCollectionsDoesNotRepostTheGreeting() async throws {
        let harness = try await freshHarness()
        let chat = harness.model.chat!
        await harness.model.refreshModels()
        installAgent(harness)
        await harness.model.refreshModels()
        try await eventually { greetingCount(chat) == 1 }

        await chat.clearConversation(collectionID: harness.model.currentCollection.id)
        await harness.model.refreshModels()
        #expect(chat.messages.isEmpty, "a cleared conversation stays empty after the one greeting")

        _ = try await harness.model.createCollection(name: "Elsewhere")
        #expect(chat.messages.isEmpty, "a new empty collection does not receive the one greeting either")
    }

    @Test func anUpgradedUsersExistingConversationMarksTheGreetingAsShown() async throws {
        let harness = try await freshHarness()
        let chat = harness.model.chat!
        _ = await chat.append(.userText("already here"), author: .user, collectionID: harness.collectionID)

        installAgent(harness)
        await harness.model.refreshModels()

        #expect(greetingCount(chat) == 0, "a pre-upgrade conversation is not greeted later")
        #expect(harness.defaults.bool(forKey: ChatModel.greetingDefaultsKey))

        await chat.clearConversation(collectionID: harness.model.currentCollection.id)
        await harness.model.refreshModels()
        #expect(chat.messages.isEmpty, "the upgraded user's cleared conversation stays empty")
    }

    @Test func aStoredOfferCardStaysReadableAndUntouchedWithoutAnEdition() async throws {
        // A library an edition wrote may hold `.download` messages (D60). The core decodes them, shows none and
        // leaves them as they are (D69).
        let harness = try await chatHarness(chat: { _, _ in planReply(setupSayPlan) })
        let chat = harness.model.chat!
        let item = ChatDownloadItem(kind: .model, id: "agent-5bit", name: "Agent", sizeBytes: 3072)
        let card = ChatDownload(text: "Set up Chat", items: [item], state: .accepted, pendingRequest: "a fox")
        let record = try #require(await chat.appendMessage(.download(card), collectionID: harness.collectionID))

        await chat.reloadMessages()
        await harness.model.refreshModels()

        guard case .download(let stored) = chat.messages.first(where: { $0.id == record.id })?.body else {
            Issue.record("the stored offer card did not load")
            return
        }
        #expect(stored == card)
        #expect(agentChatRequests(harness).isEmpty)
    }
}
