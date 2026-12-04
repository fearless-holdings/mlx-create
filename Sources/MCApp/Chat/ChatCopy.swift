import Foundation

/// The sentences Chat-mode error messages show (KTD17). Each names one way forward; views quote them verbatim.
enum ChatCopy {
    /// The engine is down and nothing can plan or render.
    static let engineDown = "The image engine isn't running. Restart it from the banner at the top, then try again."
    /// The agent model is missing and the edition gives no better diagnosis.
    static let notReady =
        "Chat needs a language model that can see pictures and an image model before it can make pictures. Put them in the Models folder."
    /// The agent is ready but no image model is, and the edition gives no better diagnosis.
    static let noImageModel = "Chat needs an image model before it can make pictures. Put one in the Models folder."
    /// The reply could not be used even after one retry.
    static let couldNotPlan = "I couldn't work out how to make that. Try saying it another way."
    /// The chat call ran out of memory.
    static let noMemoryToThink =
        "There isn't enough free memory to work on this right now. Quit apps you aren't using, then try again."
    /// The agent model's load failed.
    static let agentNotLoaded = "The agent's model couldn't be loaded. Try again."
    /// The agent rejected the request itself.
    static let agentRejected = "The agent couldn't take this request. Try again, or say it another way."
    /// The agent's streamed reply hit its token limit.
    static let agentCutOff = "The agent's reply was cut off. Try again."
    /// The first line of a fresh install's conversation (D60).
    static let greeting = "Hi. Tell me what picture you want and I'll make it."
    /// The app-authored note under a result whose several-picture plan the edition capped (D68).
    static let onePicturePerRequest = "This edition makes one picture per request."
    /// The request Fix it sends after the check found a miss (D59).
    static func fixRequest(_ issue: String) -> String {
        "Fix this: " + issue
    }
}
