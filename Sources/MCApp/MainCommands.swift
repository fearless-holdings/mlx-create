import MCEngine
import SwiftUI

extension FocusedValues {
    /// The app model of the key main window, so menu commands act on it (docs/design-audit/specs/S05).
    @Entry var appModel: AppModel?
}

/// The menu bar commands (HIG, The menu bar). Every app action with a shortcut is listed here.
public struct MainCommands: Commands {
    @FocusedValue(\.appModel) private var model

    public init() {}

    public var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Collection…") { model?.collectionEditor = .create }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model == nil)
        }
        CommandGroup(before: .toolbar) {
            Picker(
                "Show",
                selection: Binding(
                    get: { model?.windowMode ?? .chat },
                    set: { model?.windowMode = $0 })
            ) {
                Text("Chat").tag(MainWindowMode.chat).keyboardShortcut("1", modifiers: .command)
                Text("Canvas").tag(MainWindowMode.canvas).keyboardShortcut("2", modifiers: .command)
                Text("Gallery").tag(MainWindowMode.gallery).keyboardShortcut("3", modifiers: .command)
            }
            .pickerStyle(.inline)
            .disabled(model == nil)
        }
        CommandMenu("Image") {
            Button("Generate") { run { await $0.generate() } }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!(model?.canGenerate ?? false) || isChat)
            Button("Enhance Prompt") { run { await $0.pressEnhance() } }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(!(model?.canEnhance ?? false) || isChat)
            Button("Cancel Generation") { run { await $0.cancelVisibleWork() } }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(isChat ? !(model?.chat.isWorking ?? false) : !hasCancellableJob)
            Divider()
            Button("Reuse All Settings") { run { await $0.reuseSelectedImageSettings() } }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!(model?.canReuse ?? false))
            Button("Export…") { runOnImages { await $0.exportSelected(only: $1) } }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(!hasImageTarget)
            Button("Show in Finder") { runOnImages { await $0.revealSelected(only: $1) } }
                .disabled(!hasImageTarget)
            Button("Move to Trash") { runOnImages { await $0.deleteSelected(only: $1) } }
                .disabled(!hasImageTarget)
            Divider()
            Button(model?.queueHeader == .paused ? "Resume Queue" : "Pause Queue") {
                run { model in
                    if model.queueHeader == .paused { await model.resumeQueue() } else { await model.pauseQueue() }
                }
            }
            .disabled(!(model?.queueHeader.offersPause ?? false) && !(model?.queueHeader.offersResume ?? false))
            Divider()
            if let window = model?.extensions.models.modelsWindow {
                Button(window.menuTitle) { model?.openModelsWindow() }
            }
            Button("\(model?.loraTerms.titleMany ?? LoRATerms.standard.titleMany)…") { model?.isLoRALibraryPresented = true }
                .disabled(model == nil)
        }
    }

    private var hasCancellableJob: Bool {
        model?.queueJobs.contains { $0.status == .running || $0.status == .queued } ?? false
    }

    /// Chat mode has no prompt editor, settings or LoRA stack, so generation commands do not apply there (R5).
    private var isChat: Bool { model?.windowMode == .chat }

    /// The id the Image-menu commands act on, or nil for the gallery selection. An open Chat preview outranks both —
    /// the preview is what is on screen while the gallery sits behind it — and the canvas image is the fallback when
    /// nothing is selected.
    static func imageTargetID(for model: AppModel) -> UUID? {
        if model.windowMode == .chat, let preview = model.chat.largeImageID { return preview }
        return model.gallerySelection.isEmpty ? model.canvasImage?.id : nil
    }

    /// An image to act on: the gallery selection, a Chat preview, or else the image on the canvas.
    private var hasImageTarget: Bool {
        guard let model else { return false }
        return !model.gallerySelection.isEmpty || Self.imageTargetID(for: model) != nil
    }

    private func run(_ action: @escaping @MainActor (AppModel) async -> Void) {
        guard let model else { return }
        Task { await action(model) }
    }

    /// The action targets `imageTargetID` — the Chat preview while it is open, else the canvas image when nothing is
    /// selected in the gallery — as the canvas action bar does, so it neither disturbs the gallery selection nor
    /// stops the canvas following queued jobs.
    private func runOnImages(_ action: @escaping @MainActor (AppModel, UUID?) async -> Void) {
        guard let model else { return }
        Task { await action(model, Self.imageTargetID(for: model)) }
    }
}
