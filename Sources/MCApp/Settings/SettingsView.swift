import SwiftUI

/// The app's Settings window (HIG, ⌘,). One tab today: Licenses — the terms of every installed catalog model
/// (D20, D60). License details the Chat setup screen does not repeat live here.
public struct SettingsView: View {
    let model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        TabView {
            if !model.usesCatalogAgent {
                LanguageModelSettingsView(model: model)
                    .tabItem { Label("Language", systemImage: "text.bubble") }
            }
            LicensesSettingsView(model: model)
                .tabItem { Label("Licenses", systemImage: "doc.text") }
        }
        .frame(width: 560, height: 480)
    }
}

/// The community edition's bring-your-own language model choice (D68). Hidden when a catalog supplies the agent.
private struct LanguageModelSettingsView: View {
    let model: AppModel

    var body: some View {
        Form {
            Picker(
                "Language model",
                selection: Binding(
                    get: {
                        model.defaults.string(forKey: AppModel.localLanguageModelDefaultsKey) ?? model.localLanguageModel(
                            requiresVision: false)?.id ?? "none"
                    },
                    set: { model.defaults.set($0, forKey: AppModel.localLanguageModelDefaultsKey) })
            ) {
                Text("None").tag("none")
                ForEach(model.localLanguageModels, id: \.id) { entry in
                    Text(entry.id).tag(entry.id)
                }
            }
            Text("Used by Chat and Enhance. Chat needs a model that can see pictures.")
                .font(.mcSupporting)
                .foregroundStyle(.secondary)
        }
        .padding()
    }
}
