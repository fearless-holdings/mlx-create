import SwiftUI

/// The Chat setup screen: what Chat mode shows in place of the conversation while no
/// agent model is ready. The core explains how to add a local language model and offers Show Models Folder, Open
/// Settings and a Check Again that asks the engine to rescan; an edition may replace the whole screen, for example with
/// a one-click download.
struct ChatSetupView: View {
    let model: AppModel
    @State private var checking = false

    var body: some View {
        if let setup = model.extensions.models.chatSetup {
            setup()
        } else {
            communitySetup
        }
    }

    private var communitySetup: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    VStack(spacing: MCSpacing.section) {
                        header
                        VStack(spacing: MCSpacing.group) {
                            Text(
                                "Chat needs a language model that can see pictures, such as Gemma 4 in MLX format. Put its folder in the Models folder, then choose it in Settings."
                            )
                            .font(.mcBody)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: MCSpacing.group) {
                                Button("Show Models Folder") { model.showModelsFolder() }
                                SettingsLink {
                                    Text("Open Settings…")
                                }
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
                    }
                    .padding(MCSpacing.emptyState)
                    .frame(maxWidth: MCSize.chatSetupMaxWidth)
                    .frame(maxWidth: .infinity)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: geometry.size.height)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chatSetup")
    }

    /// The hero symbol, title and the why paragraph.
    private var header: some View {
        VStack(spacing: MCSpacing.group) {
            Image(systemName: "bubble.left.and.text.bubble.right")
                .font(.system(size: MCSize.chatSetupSymbol))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("Make pictures by describing them")
                .font(.mcSheetTitle)
            Text(
                "Chat uses a language model that runs on this Mac to turn what you write into the right model, prompt and settings. What you write never leaves this Mac."
            )
            .font(.mcBody)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
