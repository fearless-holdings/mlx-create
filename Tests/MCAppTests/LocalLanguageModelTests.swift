import Foundation
import Testing

@testable import MCApp

/// Community bring-your-own language-model resolution (D68): a chosen engine entry wins, a missing choice falls
/// back to the first chat model, Chat additionally requires vision, and `none` switches both uses off.
@MainActor
@Suite struct LocalLanguageModelTests {
    private func harness(
        models: [(id: String, architecture: String)], choice: String?
    ) async throws -> AppHarness {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        if let choice { defaults.set(choice, forKey: AppModel.localLanguageModelDefaultsKey) }
        let harness = try await AppHarness.make(models: models, defaults: defaults)
        await harness.model.start()
        await harness.model.refreshModels()
        return harness
    }

    @Test func theChoiceIsHonouredAndAnUnsetOrMissingChoiceFallsBackToTheFirstChatModel() async throws {
        let models = [(kreaModel, "krea2_turbo"), ("org/a-gemma", "gemma4"), ("org/b-gemma", "gemma4")]

        let fallback = try await harness(models: models, choice: nil)
        #expect(fallback.model.agent?.engineModelID == "org/a-gemma")
        #expect(fallback.model.enhancer?.engineModelID == "org/a-gemma")

        let chosen = try await harness(models: models, choice: "org/b-gemma")
        #expect(chosen.model.agent?.engineModelID == "org/b-gemma")
        #expect(chosen.model.enhancer?.engineModelID == "org/b-gemma")

        let stale = try await harness(models: models, choice: "org/not-there")
        #expect(stale.model.agent?.engineModelID == "org/a-gemma")
    }

    @Test func chatRequiresVisionWhileEnhanceAcceptsATextOnlyChatModel() async throws {
        let harness = try await harness(
            models: [(kreaModel, "krea2_turbo"), ("org/text-only", "text-llm")], choice: nil)

        #expect(harness.model.enhancer?.engineModelID == "org/text-only")
        #expect(harness.model.agent?.engineModelID == nil)
    }

    @Test func noneDisablesTheLocalLanguageModel() async throws {
        let harness = try await harness(
            models: [(kreaModel, "krea2_turbo"), ("org/a-gemma", "gemma4")], choice: "none")

        #expect(harness.model.enhancer?.engineModelID == nil)
        #expect(harness.model.agent?.engineModelID == nil)
    }
    @Test func changingTheChoiceUpdatesTheAgentAndChatReadiness() async throws {
        let harness = try await harness(
            models: [(kreaModel, "krea2_turbo"), ("org/a-gemma", "gemma4")], choice: "none")
        #expect(harness.model.agent?.engineModelID == nil)
        #expect(harness.model.chat.messages.isEmpty)

        harness.model.localLanguageModelID = "org/a-gemma"

        #expect(harness.model.agent?.engineModelID == "org/a-gemma")
        #expect(harness.model.chat.chatReady)
        try await eventually {
            harness.model.chat.messages.contains { message in
                if case .agentText = message.body { return true }
                return false
            }
        }
        #expect(harness.model.defaults.string(forKey: AppModel.localLanguageModelDefaultsKey) == "org/a-gemma")
    }
}
