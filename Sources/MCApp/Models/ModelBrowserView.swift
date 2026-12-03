import SwiftUI

/// The model browser sheet (plan U6 step 3): the catalog's models with their fit, state and actions. Presenting the
/// license sheet for an install happens here, so the license is read before any download starts.
struct ModelBrowserView: View {
    @Bindable var browser: ModelBrowserModel
    @Environment(\.dismiss) private var dismiss
    /// The main window's content size: the sheet targets ``MCSize/sheetWindowFraction`` of it (N2-5).
    let windowSize: CGSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Models")
                    .font(.mcSheetTitle)
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(MCSpacing.section)
            Divider()
            if browser.rows.isEmpty {
                if browser.hasCatalog {
                    ContentUnavailableView(
                        "No models to show",
                        systemImage: "shippingbox",
                        description: Text("The model catalog could not be loaded, and no model folders were found."))
                } else {
                    ContentUnavailableView(
                        "No models to show", systemImage: "shippingbox",
                        description: Text(
                            "Add your own models: put each model's MLX folder in the Models folder. MLX Create lists every model it can run."
                        ))
                    Button("Show Models Folder") { browser.showWeightsFolder() }
                }
            } else {
                List {
                    ForEach(browser.rows.filter { $0.model?.kind != .enhancer && $0.model?.kind != .agent }) { row in
                        InstallRow(row: row, browser: browser)
                    }
                    if !browser.rows(of: .enhancer).isEmpty {
                        Section {
                            ForEach(browser.rows(of: .enhancer)) { row in
                                InstallRow(row: row, browser: browser)
                            }
                        } header: {
                            Text(
                                EnhancerOffer.isOffered(browser.enhancerStatus)
                                    ? "Optional extra: prompt enhancer" : "Prompt enhancer")
                        }
                    }
                    if !browser.rows(of: .agent).isEmpty {
                        Section {
                            ForEach(browser.rows(of: .agent)) { row in
                                InstallRow(row: row, browser: browser)
                            }
                        } header: {
                            Text("Chat agent")
                        }
                    }
                }
            }
        }
        .frame(
            width: max(680, windowSize.width * MCSize.sheetWindowFraction),
            height: max(500, windowSize.height * MCSize.sheetWindowFraction)
        )
        .task {
            await browser.refresh()
        }
        .sheet(isPresented: licensePresented) {
            if let pending = browser.license.pending {
                LicenseSheet(browser: browser, license: browser.license, pending: pending)
            }
        }
    }

    private var licensePresented: Binding<Bool> {
        Binding(
            get: { browser.license.pending != nil },
            set: { presented in
                if !presented { browser.dismissLicense() }
            })
    }
}
