import SwiftUI

/// Shown when the engine lists no image model. The core says how to add one and offers Show Models Folder plus a
/// Check Again that asks the engine to rescan; an edition may replace the content, for example with a recommended
/// download. Refreshes the model list when it appears, so models added since are picked up.
struct EmptyModelsView: View {
    let model: AppModel
    @State private var checking = false

    var body: some View {
        Group {
            if let content = model.extensions.models.noModelsContent {
                content()
            } else {
                VStack(spacing: MCSpacing.group) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: MCSize.emptyStateSymbol))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("Add a model to start")
                        .font(.mcSheetTitle)
                    Text(
                        "Add your own models: put each model's MLX folder in the Models folder. MLX Create lists every model it can run."
                    )
                    .font(.mcBody)
                    .multilineTextAlignment(.center)
                    HStack(spacing: MCSpacing.group) {
                        Button("Show Models Folder") { model.showModelsFolder() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .keyboardShortcut(.defaultAction)
                        Button("Check Again") {
                            checking = true
                            Task {
                                await model.refreshModels()
                                checking = false
                            }
                        }
                        .disabled(checking)
                    }
                }
                .padding(MCSpacing.emptyState)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            await model.refreshModels()
        }
    }
}
