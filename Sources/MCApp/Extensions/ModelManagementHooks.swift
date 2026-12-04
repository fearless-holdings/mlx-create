import Foundation
import MCAgent
import MCEngine
import MCFamilies
import MCGeneration
import MCLibrary
import SwiftUI

/// How an edition manages image and language models beyond the Models folder the user maintains (D69). Every member
/// defaults to nothing: the community edition lists the models the engine finds, has no Models window, installs,
/// licenses or download offers, and runs Chat and Enhance on a local language model.
@MainActor
public struct ModelManagementHooks {
    // MARK: Lifecycle

    /// Runs once near the end of `AppModel.start()`, after the queue is recovered and before the engine starts. Work that
    /// must not hold up launch belongs in a task it starts. Core: nil.
    public var started: (@MainActor () async -> Void)?

    /// Runs after every successful `AppModel.refreshModels()` with every entry the engine lists (image and language
    /// models), before the selection, the speed estimates and Chat's readiness are recomputed. Core: nil.
    public var modelsRefreshed: (@MainActor ([ModelEntry]) async -> Void)?

    /// The reviewed reference timing of an installed model, by engine id, which the on-device calibration and the speed
    /// estimates scale (D48). Core: nil, so nothing calibrates and no estimate shows.
    public var referenceTiming: (@MainActor (_ modelID: String) -> ReferenceTiming?)?

    // MARK: Models window

    /// A window for finding and managing models. With one, the Image menu gets its item and the model chip its row,
    /// and both open it as a sheet over the main window. Core: nil, so neither exists.
    public var modelsWindow: ModelsWindowHook?

    // MARK: Model chip

    /// The name the chip and its list show for a model. Nil (or a nil answer) uses the family's display name.
    public var modelTitle: (@MainActor (InstalledModel) -> String?)?

    /// Lines under an available model's name in the chip's list, for example what it is best at. Core: nil.
    public var modelDetail: (@MainActor (InstalledModel) -> AnyView)?

    /// A warning the chip shows for the selected model, for example that it barely fits in memory. Core: nil.
    public var modelWarning: (@MainActor (InstalledModel) -> ModelWarning?)?

    /// Content at the end of the chip's list, before the models window row, for example a download's progress.
    /// It gets the action that closes the list. Core: nil.
    public var modelChipFooter: (@MainActor (_ close: @escaping @MainActor () -> Void) -> AnyView)?

    // MARK: No models

    /// Replaces the content the canvas shows while the engine lists no image model. Core: nil, which shows "Add a model
    /// to start", the Models-folder copy and Show Models Folder.
    public var noModelsContent: (@MainActor () -> AnyView)?

    /// Why Generate is off while the engine lists no image model, for example a download that is still running. Nil
    /// (or a nil answer) says "Add a model to start".
    public var noModelsReason: (@MainActor () -> String?)?

    // MARK: Settings

    /// Tabs the Settings window shows after the core's. Core: none.
    public var settingsTabs: [SettingsTab] = []

    // MARK: Language models

    /// The model Enhance runs on. Nil (or a nil answer) falls back to the local language model the user chose (D68).
    public var enhancerStatus: (@MainActor () -> LLMStatus?)?

    /// The model Chat plans with. Nil (or a nil answer) falls back to the local vision-capable language model (D68).
    /// A non-nil answer also hides the Settings language-model picker, since the edition supplies the model.
    public var agentStatus: (@MainActor () -> LLMStatus?)?

    /// Runs when Enhance is pressed while ``enhancerStatus`` names a model that is not installed, for example to offer
    /// its install. Core: nil, so the press does nothing more.
    public var enhancerMissing: (@MainActor () -> Void)?

    // MARK: Chat

    /// Replaces Chat's setup screen, shown while Chat has no agent model. Core: nil, which explains how to add a local
    /// language model and offers Show Models Folder.
    public var chatSetup: (@MainActor () -> AnyView)?

    /// Content above the empty conversation's starter ideas, for example sample pictures. Core: nil.
    public var chatEmptyHeader: (@MainActor () -> AnyView)?

    /// The text of the error Chat records when it cannot plan yet. Nil (or a nil answer) uses the core's text.
    public var chatNotReadyText: (@MainActor (ChatNotReadyReason) -> String?)?

    /// Image models the agent may choose besides the installed ones, for example models it can offer to download.
    /// They follow the installed options; the core keys them `m<n>` in order, so their `key` is ignored. Core: nil.
    public var agentModelOptions: (@MainActor (AgentOptionsContext) -> [AgentModelOption])?

    /// Replaces the LoRAs the agent may choose. The context's `models` are every model option, offers included. The
    /// core keeps the first 12 and keys them `l<n>`, so their `key` is ignored. Core: nil, which offers the user's LoRAs,
    /// newest first.
    public var agentLoRAOptions: (@MainActor (AgentOptionsContext) -> [AgentLoRAOption])?

    /// What a plan that names options the edition offers becomes (``ResolvedPlan/proposeDownload``): the message body
    /// to record, for example an offer card that holds the request. Nil (or a nil answer) runs the plan's
    /// generation without the offered options when it has one, and records nothing otherwise.
    public var agentProposal: (@MainActor (AgentProposal) async -> ChatMessageBody?)?

    /// The view of a recorded `.download` message, or nil to leave it out of the conversation. Core: nil, so no
    /// such message is shown.
    public var chatOfferMessage: (@MainActor (ChatMessageRecord, ChatDownload) -> AnyView?)?

    /// Runs after every models refresh and every conversation load, before held requests resume, for example to
    /// bring offer cards up to date. Core: nil.
    public var reconcileChatMessages: (@MainActor () async -> Void)?

    /// Runs whenever Chat may start a request the edition held back: after a turn, a job or a refresh ends. Start one
    /// with ``ChatModel/replayHeldRequest(_:prepare:)``. Core: nil.
    public var resumeHeldChatRequests: (@MainActor () async -> Void)?

    public init() {}
}

/// The models window an edition adds (D69): its menu and chip titles and its content.
@MainActor
public struct ModelsWindowHook {
    /// The Image menu item's title.
    public var menuTitle: String
    /// The model chip's row title.
    public var chipTitle: String
    /// Runs each time the window opens, for example to refresh its rows.
    public var opened: (@MainActor () async -> Void)?
    /// The sheet's content, given the main window's size.
    public var content: @MainActor (CGSize) -> AnyView

    public init(
        menuTitle: String = "Models…", chipTitle: String = "Browse models…", opened: (@MainActor () async -> Void)? = nil,
        content: @escaping @MainActor (CGSize) -> AnyView
    ) {
        self.menuTitle = menuTitle
        self.chipTitle = chipTitle
        self.opened = opened
        self.content = content
    }
}

/// A warning the model chip shows beside the selected model's name (D69).
public struct ModelWarning: Sendable, Equatable {
    /// The short label, read as the chip's accessibility value.
    public var label: String
    /// The chip's help tag.
    public var help: String

    public init(label: String, help: String) {
        self.label = label
        self.help = help
    }
}

/// One extra tab of the Settings window (D69).
@MainActor
public struct SettingsTab: Identifiable {
    public var id: String
    public var title: String
    /// An SF Symbol name.
    public var systemImage: String
    public var content: @MainActor () -> AnyView

    public init(id: String, title: String, systemImage: String, content: @escaping @MainActor () -> AnyView) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.content = content
    }
}

/// A sheet an edition presents over the main window through ``AppModel/extensionSheet`` (D69).
@MainActor
public struct ExtensionSheet: Identifiable {
    /// Stable id; presenting a sheet with another id replaces the one on screen.
    public var id: String
    /// The sheet's content, given the main window's size.
    public var content: @MainActor (CGSize) -> AnyView

    public init(id: String, content: @escaping @MainActor (CGSize) -> AnyView) {
        self.id = id
        self.content = content
    }
}

/// The install state and engine id of the language model Enhance or Chat runs on (U3, R11, D58, D68).
public struct LLMStatus: Equatable, Sendable {
    /// The model's files are in place.
    public let isInstalled: Bool
    /// Nil unless the model is installed and the engine lists it.
    public let engineModelID: String?

    public init(isInstalled: Bool, engineModelID: String?) {
        self.isInstalled = isInstalled
        self.engineModelID = engineModelID
    }
}

/// Why Chat cannot plan a request (D69).
public enum ChatNotReadyReason: Sendable, Equatable {
    /// No agent model is ready.
    case noAgentModel
    /// The agent is ready but no image model option exists.
    case noImageModel
}

/// What the agent option hooks see of one turn (D69).
@MainActor
public struct AgentOptionsContext {
    /// The conversation before this turn, oldest first.
    public let messages: [ChatMessageRecord]
    /// The model options so far: the installed ones for ``ModelManagementHooks/agentModelOptions``, every one for
    /// ``ModelManagementHooks/agentLoRAOptions``.
    public let models: [AgentModelOption]
    /// The user-visible LoRAs whose file is on disk.
    public let loraRecords: [LoRARecord]
    /// The bundled planning guides.
    public let guides: AgentGuides

    public init(messages: [ChatMessageRecord], models: [AgentModelOption], loraRecords: [LoRARecord], guides: AgentGuides) {
        self.messages = messages
        self.models = models
        self.loraRecords = loraRecords
        self.guides = guides
    }

    /// The keys of the model options a LoRA of `family` and `variant` fits: the family's models whose size variant
    /// matches (KTD6). A missing variant on either side never gates.
    public func modelKeys(family: String, variant: String?) -> [String] {
        models.compactMap { option in
            guard option.family.id == family else { return nil }
            let modelVariant = option.installedModel.flatMap { ModelFamily.sizeVariant(forArchitecture: $0.architecture) }
            return LoRAStackRules.variantFits(loraVariant: variant, modelVariant: modelVariant) ? option.key : nil
        }
    }
}

/// A plan that names options an edition offers (D60, D69), with the request it came from.
public struct AgentProposal: Sendable, Equatable {
    /// What the agent says alongside the proposal.
    public let text: String
    /// The offered LoRAs the plan named.
    public let loras: [AgentLoRAOption]
    /// The offered image models the plan named.
    public let models: [AgentModelOption]
    /// The same generation without the offered LoRAs, or nil when it needs an offered model.
    public let without: ResolvedGeneration?
    /// The user's request, to run again once the offer ends.
    public let request: String
    /// The referent the request was pinned to (D59), if any.
    public let referentImageID: UUID?
    /// The agent-only note the request carried, if any.
    public let agentNote: String?

    public init(
        text: String, loras: [AgentLoRAOption], models: [AgentModelOption], without: ResolvedGeneration?, request: String,
        referentImageID: UUID?, agentNote: String?
    ) {
        self.text = text
        self.loras = loras
        self.models = models
        self.without = without
        self.request = request
        self.referentImageID = referentImageID
        self.agentNote = agentNote
    }
}
