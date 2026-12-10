import SwiftUI

/// The app's Settings window (the HIG's ⌘, shortcut). The core's one tab is the language-model choice, shown while the
/// edition supplies no agent; an edition adds its own tabs after it.
public struct SettingsView: View {
    let model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        TabView {
            if !model.usesEditionAgent {
                LanguageModelSettingsView(model: model)
                    .tabItem { Label("Language", systemImage: "text.bubble") }
            }
            ForEach(model.extensions.models.settingsTabs) { tab in
                tab.content()
                    .tabItem { Label(tab.title, systemImage: tab.systemImage) }
            }
        }
        .frame(width: 560, height: 480)
    }
}

/// The bring-your-own language model choice. Hidden when the edition supplies the agent. With no language model
/// installed it says how to add one instead of showing an empty picker.
private struct LanguageModelSettingsView: View {
    let model: AppModel
    @State private var refreshing = false

    var body: some View {
        Form {
            if model.localLanguageModels.isEmpty {
                Section {
                    Text("No language model found.")
                        .font(.mcBody)
                    Text(
                        "Put a language model's MLX folder, such as Gemma 4, in the Models folder. A model that can see pictures turns Chat on too."
                    )
                    .font(.mcSupporting)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: MCSpacing.regular) {
                        Button("Show Models Folder") { model.showModelsFolder() }
                        refreshButton
                    }
                }
            } else {
                Picker(
                    "Language model",
                    selection: Binding(
                        get: { model.localLanguageModelID ?? model.localLanguageModel(requiresVision: false)?.id ?? "none" },
                        set: { model.localLanguageModelID = $0 })
                ) {
                    Text("None").tag("none")
                    ForEach(model.localLanguageModels, id: \.id) { entry in
                        Text("\(entry.id) — \(entry.capabilities.contains("vision") ? "Chat and Enhance" : "Enhance only")")
                            .tag(entry.id)
                    }
                }
                Text("Used by Chat and Enhance. Chat needs a model that can see pictures.")
                    .font(.mcSupporting)
                    .foregroundStyle(.secondary)
                if let chosen = model.localLanguageModel(requiresVision: false), !chosen.capabilities.contains("vision") {
                    if let vision = model.localLanguageModel(requiresVision: true) {
                        Text("Chat uses \(vision.id), because \(chosen.id) can't see pictures.")
                            .font(.mcSupporting)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Chat needs a model that can see pictures, and this one can't, so Chat stays off.")
                            .font(.mcSupporting)
                            .foregroundStyle(.secondary)
                    }
                }
                refreshButton
            }
        }
        .padding()
    }

    /// Reruns the engine rescan so a model folder added on disk appears. Disabled while a refresh is in flight.
    private var refreshButton: some View {
        Button("Refresh") {
            refreshing = true
            Task {
                await model.refreshModels()
                refreshing = false
            }
        }
        .disabled(refreshing)
    }
}
