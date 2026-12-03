import SwiftUI

/// Shown when the engine lists no image model (R10). The core says how to add one and offers Show Models Folder; an
/// edition may replace the content, for example with a recommended download (D69). Refreshes the model list when it
/// appears, so models added since are picked up.
struct EmptyModelsView: View {
    let model: AppModel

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
                    Button("Show Models Folder") { model.showModelsFolder() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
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
