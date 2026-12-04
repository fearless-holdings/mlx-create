import SwiftUI

/// The app's Settings window (HIG, ⌘,). The core's one tab is the language-model choice (D68), shown while the
/// edition supplies no agent; an edition adds its own tabs after it (D69).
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

/// The bring-your-own language model choice (D68). Hidden when the edition supplies the agent.
private struct LanguageModelSettingsView: View {
    let model: AppModel

    var body: some View {
        Form {
            Picker(
                "Language model",
                selection: Binding(
                    get: { model.localLanguageModelID ?? model.localLanguageModel(requiresVision: false)?.id ?? "none" },
                    set: { model.localLanguageModelID = $0 })
            ) {
                Text("None").tag("none")
                ForEach(model.localLanguageModels, id: \.id) { entry in
                    Text(verbatim: entry.id).tag(entry.id)
                }
            }
            Text("Used by Chat and Enhance. Chat needs a model that can see pictures.")
                .font(.mcSupporting)
                .foregroundStyle(.secondary)
        }
        .padding()
    }
}
