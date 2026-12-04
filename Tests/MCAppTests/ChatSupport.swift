import Foundation
import MCEngine
import MCGeneration
import MCLibrary
import Testing

@testable import MCApp

/// Chat-mode test helpers (AE2–AE6): an engine that lists the local agent model, chat replies framed as the engine's
/// OpenAI-style SSE, and small readers over the recorded requests.
let agentChatPath = "v1/chat/completions"

/// An app whose engine lists Krea and the local vision language model Chat uses as its agent (D68). `script` answers
/// image generations, `chat` answers chat calls.
@MainActor
func chatHarness(
    script: @escaping FakeEngine.Script = AppHarness.idleEngine,
    chat: @escaping FakeEngine.ChatScript = { _, _ in .init(status: 404, body: Data(), tail: nil) },
    loaded: Set<String> = [],
    models: [(id: String, architecture: String)] = [(kreaModel, "krea2_turbo"), (agentModel, "gemma4")],
    /// Whether the first-launch greeting was already posted (D60). Harness conversations simulate an install
    /// the user has been using, so it defaults to shown; first-launch tests pass false.
    hasSeenGreeting: Bool = true,
    memoryTier: MemoryTier = .current,
    edition: Edition = .community,
    holdLoads: Set<String> = [],
    holdUnloads: Set<String> = [],
    engineVersion: String? = nil,
    generation: GenerationHooks? = nil,
    /// Runs before `start()`, for example `makeImagesPerJob` (D69).
    configure: (@MainActor (AppHarness) -> Void)? = nil
) async throws -> AppHarness {
    let defaults = UserDefaults(suiteName: UUID().uuidString)!
    if hasSeenGreeting {
        defaults.set(true, forKey: ChatModel.greetingDefaultsKey)
    }
    let harness = try await AppHarness.make(
        models: models, loaded: loaded, defaults: defaults, script: script, chat: chat, memoryTier: memoryTier,
        edition: edition, holdLoads: holdLoads, holdUnloads: holdUnloads, engineVersion: engineVersion,
        generation: generation)
    configure?(harness)
    await harness.model.start()
    // Fills `engineModelIDs` and `models` so Chat reads as ready before the first turn.
    await harness.model.refreshModels()
    return harness
}

/// `text` escaped for embedding inside a chat delta's `content` string.
func chatEscaped(_ text: String) -> String {
    text.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
        .replacingOccurrences(of: "\n", with: "\\n")
}

/// One content delta of the engine's chat stream carrying already-escaped `text`.
func chatDeltaFrame(_ escaped: String) -> String {
    #"data: {"choices":[{"delta":{"content":"\#(escaped)"}}]}"# + "\n\n"
}

/// The frames that end a chat stream.
let chatFinishFrames = #"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"# + "\n\ndata: [DONE]\n\n"

/// A complete reply whose `plan` JSON streams as `pieces` deltas.
func planReply(_ plan: String, pieces: Int = 1) -> EngineStubProtocol.Reply {
    let escaped = Array(chatEscaped(plan))
    let step = max(1, (escaped.count + pieces - 1) / pieces)
    var body = ""
    for start in stride(from: 0, to: escaped.count, by: step) {
        body += chatDeltaFrame(String(escaped[start..<min(start + step, escaped.count)]))
    }
    return .init(status: 200, body: Data((body + chatFinishFrames).utf8), tail: nil)
}

/// A reply whose plan delta is delivered but whose finish frames wait for `EngineStubProtocol.finishHeld`.
func heldPlanReply(_ plan: String) -> EngineStubProtocol.Reply {
    .init(status: 200, body: Data(chatDeltaFrame(chatEscaped(plan)).utf8), tail: Data(chatFinishFrames.utf8))
}

/// A non-200 chat reply carrying an engine error envelope.
func chatErrorReply(_ message: String, status: Int = 400) -> EngineStubProtocol.Reply {
    let object = ["error": ["message": message, "type": "invalid_request_error"]]
    return .init(status: status, body: try! JSONSerialization.data(withJSONObject: object), tail: nil)
}

/// A reply that is not a plan at all.
func plainReply(_ text: String) -> EngineStubProtocol.Reply {
    .init(status: 200, body: Data((chatDeltaFrame(chatEscaped(text)) + chatFinishFrames).utf8), tail: nil)
}

/// An image generation that completes at once.
let chatImageNow: FakeEngine.Script = { _, _ in
    .init(status: 200, body: PNGFixture.sseReply(width: 512, height: 512, steps: 1), tail: nil)
}

/// An image generation that stays running until `EngineStubProtocol.finishHeld`.
let chatImageHeld: FakeEngine.Script = { _, _ in
    .init(status: 200, body: PNGFixture.sseHead(steps: 2), tail: PNGFixture.sseTail(width: 512, height: 512))
}

/// Every chat request the engine received, in order.
func agentChatRequests(_ harness: AppHarness) -> [EngineStubProtocol.Recorded] {
    EngineStubProtocol.requests(harness.endpoint).filter { $0.path == agentChatPath }
}

/// The text parts of the last user message of a recorded chat request body, joined.
func lastUserText(_ body: String) -> String? {
    guard let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
        let messages = object["messages"] as? [[String: Any]],
        let last = messages.last, last["role"] as? String == "user"
    else { return nil }
    if let text = last["content"] as? String { return text }
    return (last["content"] as? [[String: Any]])?
        .filter { $0["type"] as? String == "text" }
        .compactMap { $0["text"] as? String }
        .joined(separator: "\n")
}

/// The jobs of every status in the library, for "nothing was queued" checks.
func jobCount(_ harness: AppHarness) async throws -> Int {
    var count = 0
    for status in JobStatus.allCases {
        count += try await harness.store.jobs(status: status).count
    }
    return count
}
