import SwiftUI
import UniformTypeIdentifiers

/// The LoRA section of the generation panel (R5-R13): one compact row per stacked LoRA, the Add LoRA… button, and the
/// neutral notices. Shown when the stack or library has entries, or when the selected model takes LoRAs, so that
/// the library stays reachable from an empty stack.
struct LoRASection: View {
    @Bindable var model: AppModel

    var body: some View {
        if model.loraSectionVisible || model.loraAddEnabled {
            // A plain stack, not a grouped Form: the header and rows sit on the composer's leading edge with no
            // extra boxed fill around them (P01).
            VStack(alignment: .leading, spacing: MCSpacing.group) {
                Text(model.loraTerms.titleMany)
                    .font(.mcSupporting)
                    .foregroundStyle(.secondary)
                ForEach(model.loraStack) { row in
                    LoRARowView(model: model, row: row)
                }
                if !model.loraStack.isEmpty && model.loraStack.allSatisfy({ $0.fit != .fits }) {
                    Text("None of these will be used.")
                        .font(.mcSupporting)
                }
                if let status = model.extensions.loras.composerStatus {
                    status()
                }
                if let notice = model.loraNotice {
                    Text(notice)
                        .font(.mcSupporting)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.loraMemoryHint {
                    Text("Many \(model.loraTerms.many) use extra memory on this Mac.")
                        .font(.mcSupporting)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.loraAddEnabled {
                    Button("Add \(model.loraTerms.titleOne)…") {
                        model.isLoRALibraryPresented = true
                    }
                }
            }
        }
    }

}

/// One stacked LoRA: a summary line (enable, name, weight, expand) with the reason it is greyed, and the expanded
/// controls (weight slider, wide-range switch, trigger-word chips, remove). Non-fitting rows stay fully editable.
struct LoRARowView: View {
    let model: AppModel
    let row: LoRAStackRow
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: MCSpacing.compact) {
            summary
            if isExpanded {
                details
            }
        }
        .opacity(row.fit == .fits ? 1 : 0.55)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: MCSpacing.hairline) {
            HStack(spacing: MCSpacing.regular) {
                Toggle(
                    row.name,
                    isOn: Binding(
                        get: { row.isEnabled },
                        set: { model.setLoRAEnabled(id: row.id, $0) }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.small)
                .lineLimit(1)
                .truncationMode(.middle)
                Spacer(minLength: MCSpacing.tight)
                if row.isEnabled {
                    Text(row.weight == 0 ? "not used" : Self.weightText(row.weight))
                        .font(.mcMetadata)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Button {
                    isExpanded.toggle()
                } label: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.mcMetadata)
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            }
            if let reason = row.fit.reason(model.loraTerms) {
                row.fit == .fileMissing ? MCStatusText(.critical, reason) : MCStatusText(.warning, reason)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibleSummary)
        .accessibilityAction(named: row.isEnabled ? "Turn off" : "Turn on") {
            model.setLoRAEnabled(id: row.id, !row.isEnabled)
        }
        .accessibilityAction(named: "Remove from stack") {
            model.removeFromLoRAStack(id: row.id)
        }
        .accessibilityAction(named: isExpanded ? "Hide details" : "Show details") {
            isExpanded.toggle()
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: MCSpacing.regular) {
            LabeledContent("Weight") {
                HStack(spacing: MCSpacing.regular) {
                    Slider(
                        value: Binding(
                            get: { row.weight },
                            set: { model.setLoRAWeight(id: row.id, $0) }
                        ),
                        in: weightRange,
                        step: 0.05
                    )
                    .frame(width: 150)
                    .accessibilityLabel("Weight, \(row.name)")
                    Text(Self.weightText(row.weight))
                        .font(.mcMetadata)
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }
            }
            Toggle(
                "Wide range (-20 to 20)",
                isOn: Binding(
                    get: { row.wideRange },
                    set: { model.setLoRAWideRange(id: row.id, $0) }
                )
            )
            .controlSize(.small)
            if !row.triggerWords.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 70), spacing: MCSpacing.compact, alignment: .leading)],
                    alignment: .leading,
                    spacing: MCSpacing.compact
                ) {
                    ForEach(row.triggerWords, id: \.self) { word in
                        Button(word) {
                            model.insertTriggerWord(word, loraID: row.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Insert into the prompt")
                    }
                }
            }
            if row.missingTriggerHint {
                Text("Trigger word missing from the prompt.")
                    .font(.mcMetadata)
                    .foregroundStyle(.secondary)
            }
            Button("Remove from stack", role: .destructive) {
                model.removeFromLoRAStack(id: row.id)
            }
            .buttonStyle(.link)
            .font(.mcMetadata)
        }
        .padding(.leading, MCSpacing.tight)
    }

    private var weightRange: ClosedRange<Double> {
        row.wideRange ? -20...20 : -2...2
    }

    private var accessibleSummary: String {
        var parts = [row.name, row.isEnabled ? "enabled" : "disabled"]
        if row.isEnabled {
            parts.append(row.weight == 0 ? "not used" : "weight \(Self.weightText(row.weight))")
        }
        if let reason = row.fit.reason(model.loraTerms) {
            parts.append(reason)
        }
        return parts.joined(separator: ", ")
    }

    static func weightText(_ weight: Double) -> String {
        weight.formatted(.number.precision(.fractionLength(0...2)))
    }
}

/// Accepts file drops only when the edition handles them (``LoRAHooks/fileDrop``). The core takes none (D69), so a drag
/// over the composer or the LoRA sheet shows no drop target.
struct LoRAFileDrop: ViewModifier {
    let handler: (@MainActor ([NSItemProvider]) -> Bool)?
    var isTargeted: Binding<Bool>?

    func body(content: Content) -> some View {
        if let handler {
            content.onDrop(of: [.fileURL], isTargeted: isTargeted) { providers in handler(providers) }
        } else {
            content
        }
    }
}
