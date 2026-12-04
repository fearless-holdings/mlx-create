import Foundation
import MCEngine
import MCGeneration
import Testing

@testable import MCLibrary

/// Below 24 GiB: memory tier 1, one model resident.
private let belowTwentyFourGiB = MemoryTier(physicalMemoryBytes: 16 << 30)
/// At or above 24 GiB and below 48 GiB: memory tier 2, two models resident.
private let twentyFourGiBOrMore = MemoryTier(physicalMemoryBytes: 36 << 30)

private let idleGeneration: @Sendable (Int, EngineStubProtocol.Recorded) -> EngineStubProtocol.Reply = { _, _ in
    .init(status: 404, body: Data(), tail: nil)
}

/// Upstream's context-overflow refusal, verbatim but for the numbers.
private let overflowMessage = "Prompt exceeds maximum context length: 1108 tokens requested, 870 available"
private let overflowReply = EngineStubProtocol.Reply(
    status: 400,
    body: try! JSONSerialization.data(withJSONObject: [
        "error": ["message": overflowMessage, "type": "invalid_request_error"]
    ]),
    tail: nil)
private let successfulChatReply = EngineStubProtocol.Reply(
    status: 200,
    body: Data(
        (#"data: {"choices":[{"delta":{"content":"ok"}}]}"# + "\n\n"
            + #"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"# + "\n\ndata: [DONE]\n\n").utf8),
    tail: nil)

private func chatClient(for endpoint: EngineEndpoint) -> EngineClient {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [EngineStubProtocol.self]
    return EngineClient(endpoint: { endpoint }, configuration: configuration)
}

private func runChat(client: EngineClient) async throws -> String {
    var text = ""
    let request = ChatRequest(model: enhancerModel, messages: [ChatMessage(role: .user, content: "plan")])
    for try await delta in client.streamChat(request) { text += delta }
    return text
}

private func overflowThenSuccessCalls(loaded: Set<String>, memoryTier: MemoryTier) async throws -> [String] {
    let harness = try await Harness.make(
        loaded: loaded, known: [kreaModel, enhancerModel], memoryTier: memoryTier,
        chat: { number, _ in number == 1 ? overflowReply : successfulChatReply },
        script: idleGeneration)
    let client = chatClient(for: harness.endpoint)
    let text = try await harness.executor.withEnhancerLease(
        enhancerModelID: enhancerModel, rewarmsDisplaced: false, retriesLoadAfterMemoryRefusal: true
    ) {
        try await runChat(client: client)
    }
    #expect(text == "ok")
    return harness.engineCalls()
}

private func doubleOverflowCalls(loaded: Set<String>, memoryTier: MemoryTier) async throws -> [String] {
    let harness = try await Harness.make(
        loaded: loaded, known: [kreaModel, enhancerModel], memoryTier: memoryTier,
        chat: { _, _ in overflowReply }, script: idleGeneration)
    let client = chatClient(for: harness.endpoint)
    var thrown: Error?
    do {
        _ = try await harness.executor.withEnhancerLease(
            enhancerModelID: enhancerModel, rewarmsDisplaced: false, retriesLoadAfterMemoryRefusal: true
        ) {
            try await runChat(client: client)
        }
    } catch {
        thrown = error
    }
    #expect(thrown as? EngineError == .chatContextOverflow(engineMessage: overflowMessage))
    #expect(harness.requests(to: "v1/chat/completions").count == 2)
    return harness.engineCalls()
}

/// The lease reloads the LLM once when the context the engine pinned at load is too small (KTD6).
@Suite struct EnhancerContextOverflowTests {
    @Test func aboveTwentyFourGiBAnOverflowReloadsTheResidentLLMAndRetriesOnce() async throws {
        let calls = try await overflowThenSuccessCalls(
            loaded: [kreaModel, enhancerModel], memoryTier: twentyFourGiBOrMore)
        #expect(
            calls == [
                "chat \(enhancerModel)", "unload \(enhancerModel)", "unload \(kreaModel)",
                "load \(enhancerModel)", "chat \(enhancerModel)",
            ])
    }

    @Test func belowTwentyFourGiBAnOverflowReloadsTheLLMAndRetriesOnce() async throws {
        let calls = try await overflowThenSuccessCalls(loaded: [kreaModel], memoryTier: belowTwentyFourGiB)
        #expect(
            calls == [
                "unload \(kreaModel)", "load \(enhancerModel)", "chat \(enhancerModel)",
                "unload \(enhancerModel)", "load \(enhancerModel)", "chat \(enhancerModel)",
                "unload \(enhancerModel)",
            ])
    }

    @Test func aboveTwentyFourGiBASecondOverflowPropagatesAfterExactlyTwoChatCalls() async throws {
        let calls = try await doubleOverflowCalls(
            loaded: [kreaModel, enhancerModel], memoryTier: twentyFourGiBOrMore)
        #expect(
            calls == [
                "chat \(enhancerModel)", "unload \(enhancerModel)", "unload \(kreaModel)",
                "load \(enhancerModel)", "chat \(enhancerModel)",
            ])
    }

    @Test func belowTwentyFourGiBASecondOverflowPropagatesAfterExactlyTwoChatCalls() async throws {
        let calls = try await doubleOverflowCalls(loaded: [kreaModel], memoryTier: belowTwentyFourGiB)
        #expect(
            calls == [
                "unload \(kreaModel)", "load \(enhancerModel)", "chat \(enhancerModel)",
                "unload \(enhancerModel)", "load \(enhancerModel)", "chat \(enhancerModel)",
                "unload \(enhancerModel)",
            ])
    }
}
