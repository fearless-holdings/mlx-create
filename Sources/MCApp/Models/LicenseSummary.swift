import SwiftUI

/// The license body `LicenseSheet` shows, extracted so a Chat download card can present the same terms (KTD15): name
/// and version, the commercial-use line, the license text and the full-license link. A LoRA card has only license
/// text, so the title and the commercial-use line are optional.
struct LicenseSummary: View {
    /// "Apache-2.0, version 2.0"; nil hides the line (a LoRA item carries no catalog license record).
    let licenseTitle: String?
    /// Nil hides the commercial-use line.
    let commercialUse: Bool?
    /// The license text.
    let summary: String
    /// "Read the full license" when the catalog gives one.
    let url: URL?
    /// The license text's height cap: the sheet's 180 or the card's `MCSize.chatLicenseTextHeight`.
    let summaryMaxHeight: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: MCSpacing.group) {
            if let licenseTitle {
                Text(licenseTitle)
                    .font(.mcRowTitle)
            }
            if let commercialUse {
                Label(
                    commercialUse
                        ? "This license allows commercial use."
                        : "This license does not allow commercial use.",
                    systemImage: commercialUse ? "checkmark.seal" : "xmark.seal"
                )
                .font(.mcSupporting)
            }
            ScrollView {
                Text(summary)
                    .font(.mcSupporting)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: summaryMaxHeight)
            if let url {
                Link("Read the full license", destination: url)
                    .font(.mcSupporting)
            }
        }
    }

}
