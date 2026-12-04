import Foundation
import MCEnhancer
import MCFamilies

/// The one-time note that an Enhance reloads the image model (R14). Shown the first time an Enhance would reload it on
/// this Mac, then remembered in preferences.
enum EnhanceReloadNote {
    static let defaultsKey = "enhanceReloadNoteShown"
    static let text = "Enhance unloads the image model to make room, and the image model reloads when the enhancement finishes."

    static func isDue(willReloadImageModel: Bool, defaults: UserDefaults) -> Bool {
        willReloadImageModel && !defaults.bool(forKey: defaultsKey)
    }

    static func markShown(in defaults: UserDefaults) {
        defaults.set(true, forKey: defaultsKey)
    }
}

/// Why Enhance cannot run on a family, shown as a caption and in the button's hint (U8).
@MainActor
enum EnhanceAvailability {
    /// A probe prompt for the enhancer's own refusal: the enhancer refuses a family with no prompt pack and returns the
    /// reason, and otherwise builds a request, which is discarded here. Nothing is sent.
    private static let probePrompt = "probe"

    /// The reason Enhance cannot run, or nil when it can. A missing selection gives the no-model reason.
    static func blockReason(family: ModelFamily?) -> String? {
        guard let family else { return AppModel.noModelReason }
        if case .unavailable(let reason) = PromptEnhancer.request(
            prompt: probePrompt, family: family, enhancerModelID: probePrompt)
        {
            return reason
        }
        return nil
    }
}
