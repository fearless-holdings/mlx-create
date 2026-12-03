import MCGeneration
import SwiftUI

/// Toolbar model chip. Opening it rescans the engine's models, then lists available models as selectable rows
/// and unavailable ones as disabled rows below a separator, each with its reason. An edition may name the models, add
/// lines under them, warn about the selected one and add rows at the end (D69).
struct ModelChip: View {
    @Bindable var model: AppModel
    @State private var isOpen = false

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: MCSpacing.compact) {
                Image(systemName: "cpu")
                Text(chipTitle)
                if selectedWarning != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(MCTone.warning)
                }
            }
        }
        .help(helpText)
        .accessibilityLabel("Model: \(chipTitle)")
        .accessibilityValue(selectedWarning?.label ?? "")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            modelList
                .padding(MCSpacing.regular)
                .frame(minWidth: 260, alignment: .leading)
        }
        .onChange(of: isOpen) { _, open in
            if open { Task { await model.refreshModels() } }
        }
    }

    private var chipTitle: String {
        guard let selected = model.selectedModel else { return "No model" }
        return title(selected)
    }

    private var hooks: ModelManagementHooks { model.extensions.models }

    /// The edition's name for this model when it has one, else the family name.
    private func title(_ installed: InstalledModel) -> String {
        hooks.modelTitle?(installed) ?? Self.title(for: installed)
    }

    private var selectedWarning: ModelWarning? {
        model.selectedModel.flatMap { hooks.modelWarning?($0) }
    }

    /// The edition's warning, when the selected model has one; otherwise what the chip does.
    private var helpText: String {
        selectedWarning?.help ?? "Choose the image model"
    }

    private var availableModels: [InstalledModel] {
        model.models.filter { $0.availability == .available }
    }

    private var unavailableModels: [(model: InstalledModel, reason: String)] {
        model.models.compactMap { installed in
            if case .unavailable(let reason) = installed.availability {
                return (installed, reason)
            }
            return nil
        }
    }

    @ViewBuilder
    private var modelList: some View {
        VStack(alignment: .leading, spacing: MCSpacing.hairline) {
            if availableModels.isEmpty && unavailableModels.isEmpty {
                Text("No image models installed")
                    .foregroundStyle(.secondary)
                    .padding(MCSpacing.compact)
            }
            ForEach(availableModels, id: \.id) { installed in
                Button {
                    isOpen = false
                    Task { await model.selectModel(installed.id) }
                } label: {
                    HStack {
                        Image(systemName: "checkmark")
                            .opacity(installed.id == model.selectedModelID ? 1 : 0)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: MCSpacing.hairline) {
                            Text(title(installed))
                            if let detail = hooks.modelDetail {
                                detail(installed)
                            }
                            if let estimate = model.extensions.generation.modelEstimate?(installed.id) {
                                Text(estimate)
                                    .font(.mcMetadata)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: MCSpacing.group)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, MCSpacing.compact)
                .padding(.vertical, MCSpacing.tight)
                .accessibilityAddTraits(installed.id == model.selectedModelID ? .isSelected : [])
            }
            if !unavailableModels.isEmpty {
                Divider().padding(.vertical, MCSpacing.tight)
                ForEach(unavailableModels, id: \.model.id) { row in
                    HStack {
                        Image(systemName: "xmark.circle")
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: MCSpacing.hairline) {
                            Text(title(row.model))
                            Text(row.reason)
                                .font(.mcMetadata)
                        }
                        Spacer(minLength: MCSpacing.group)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, MCSpacing.compact)
                    .padding(.vertical, MCSpacing.tight)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(title(row.model)), unavailable: \(row.reason)")
                }
            }
            let showsModelsFolder = hooks.modelsWindow == nil
            if hooks.modelChipFooter != nil || hooks.modelsWindow != nil || showsModelsFolder {
                Divider().padding(.vertical, MCSpacing.tight)
            }
            if let footer = hooks.modelChipFooter {
                footer { isOpen = false }
            }
            if let window = hooks.modelsWindow {
                Button(window.chipTitle) {
                    isOpen = false
                    model.openModelsWindow()
                }
                .buttonStyle(.plain)
                .padding(.horizontal, MCSpacing.compact)
                .padding(.vertical, MCSpacing.tight)
            }
            if showsModelsFolder {
                Button("Show Models Folder") {
                    isOpen = false
                    model.showModelsFolder()
                }
                .buttonStyle(.plain)
                .padding(.horizontal, MCSpacing.compact)
                .padding(.vertical, MCSpacing.tight)
            }
        }
    }

    static func title(for installed: InstalledModel) -> String {
        installed.family?.displayName ?? installed.id
    }
}
