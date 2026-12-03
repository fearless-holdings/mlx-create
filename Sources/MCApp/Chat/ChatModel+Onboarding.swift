import Foundation
import MCLibrary

/// Chat readiness and the greeting (D60, amended 2026-11-24): Chat plans once the engine lists the agent
/// model. Image models are not required here: an edition may offer models the agent can propose to download (D69);
/// without one a turn with no image model records the not-ready error. A conversation still empty when Chat first
/// becomes ready gets the greeting, once.
extension ChatModel {
    /// The defaults key recording that the greeting was posted: it is a first-launch touch, shown once.
    static let greetingDefaultsKey = "chatGreetingShown"

    /// Chat can plan: the engine lists the agent model. An image model is not required here; a turn without one says
    /// what is missing.
    public var chatReady: Bool {
        app.agent?.engineModelID != nil
    }

    /// Posts the greeting when Chat is ready and the conversation is empty (D60). Runs overlap when model
    /// refreshes and conversation loads do: a run already in flight makes a second one set the flag, and
    /// the first runs once more with its writes already in place, so the greeting lands exactly once.
    func offerGreetingIfNeeded() async {
        if greetingRunning {
            greetingAgain = true
            return
        }
        greetingRunning = true
        repeat {
            greetingAgain = false
            await greetingPass()
        } while greetingAgain
        greetingRunning = false
    }

    /// One greeting pass. Until the first models refresh the install status is unknown, so nothing is
    /// posted then. The greeting is a first-launch touch: once posted it is remembered in defaults and never
    /// repeats, so a cleared or switched-to empty conversation stays empty. A ready conversation that already
    /// holds messages marks the key as well — an upgraded user who was chatting before the greeting existed
    /// does not receive it later in the next empty collection.
    private func greetingPass() async {
        guard app.modelsLoaded, chatReady, !app.defaults.bool(forKey: Self.greetingDefaultsKey) else { return }
        guard messages.isEmpty else {
            app.defaults.set(true, forKey: Self.greetingDefaultsKey)
            return
        }
        if await append(.agentText(ChatCopy.greeting), collectionID: app.currentCollection.id) != nil {
            app.defaults.set(true, forKey: Self.greetingDefaultsKey)
        }
    }

    /// Runs after every successful `refreshModels()` (AE7): the edition brings its messages up to date, the greeting is
    /// posted if Chat just became ready on an empty conversation, and a request the edition held runs as a new turn.
    func readinessDidChange() async {
        await reconcileMessages()
        await offerGreetingIfNeeded()
        await resumeHeldRequests()
    }

    /// Lets the edition bring its recorded messages (offer cards) up to date (D69). Runs on a refresh and on every
    /// conversation load. Nothing in the core.
    func reconcileMessages() async {
        await app.extensions.models.reconcileChatMessages?()
    }

    /// Lets the edition start a request it held back (D69). Runs whenever a turn, a job or a refresh ends. Nothing in
    /// the core.
    func resumeHeldRequests() async {
        await app.extensions.models.resumeHeldChatRequests?()
    }
}
