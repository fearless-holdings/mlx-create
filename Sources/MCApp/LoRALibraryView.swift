import AppKit
import MCEngine
import MCLibrary
import SwiftUI

/// The LoRA library sheet: the picker. The library list holds search, a compatibility filter, the files in
/// the LoRAs folder the scan did not list, and a detail pane with the LoRA's facts and Show in Finder. The core adds
/// LoRAs only through the LoRAs folder; an edition adds tabs, row and detail content, an empty state, a toolbar and file
/// drops through ``LoRAHooks``.
struct LoRALibraryView: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// The main window's content size: the sheet targets ``MCSize/sheetWindowFraction`` of it.
    let windowSize: CGSize
    /// The tab on screen: nil is the library list, else the id of one of the edition's tabs.
    @State private var tab: String?
    @State private var query = ""
    @State private var compatibleOnly = true
    @State private var selectedID: String?
    @State private var message: String?
    @State private var showsUnlisted = false
    @State private var refreshing = false

    init(model: AppModel, windowSize: CGSize = .zero) {
        self.model = model
        self.windowSize = windowSize
        _tab = State(initialValue: Self.initialTab(model))
    }

    /// The tab the sheet opens on: the edition's choice when it names one of its tabs, else the library list.
    private static func initialTab(_ model: AppModel) -> String? {
        let hooks = model.extensions.loras
        guard let id = hooks.initialSheetTab?(), hooks.sheetTabs.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    private var hooks: LoRAHooks { model.extensions.loras }
    private var terms: LoRATerms { model.loraTerms }

    private var context: LoRASheetContext {
        LoRASheetContext(
            showTab: { tab = $0 }, showMessage: { message = $0 }, clearSelection: { selectedID = nil },
            showsLibraryList: tab == nil)
    }

    /// One segment of the tab picker: nil is the library list.
    private struct Segment: Identifiable {
        let id: String?
        let title: String
    }

    /// The segments in order: the edition's tabs with the library list at ``LoRAHooks/listTabPosition``.
    private var segments: [Segment] {
        var all = hooks.sheetTabs.map { Segment(id: $0.id, title: $0.title) }
        let position = min(max(hooks.listTabPosition, 0), all.count)
        all.insert(Segment(id: nil, title: hooks.listTabTitle ?? "Your \(terms.titleMany)"), at: position)
        return all
    }

    /// The edition's drop handler, which also brings the library list forward. Nil in the core, so the sheet takes no drops.
    private var dropHandler: (@MainActor ([NSItemProvider]) -> Bool)? {
        guard let handler = hooks.fileDrop else { return nil }
        return { providers in
            tab = nil
            return handler(providers)
        }
    }

    private var selectedModelName: String? {
        model.selectedModel.map { ModelChip.title(for: $0) }
    }

    private var filterActive: Bool {
        compatibleOnly && model.selectedModel != nil
    }

    private var hiddenByFilter: Bool {
        filterActive && model.loraLibrary.contains { !$0.fitsSelectedModel }
    }

    private var visibleItems: [LoRALibraryItem] {
        model.loraLibrary.filter { item in
            (!filterActive || item.fitsSelectedModel)
                && (query.isEmpty || item.name.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: MCSpacing.group) {
                Text(terms.titleMany)
                    .font(.mcSheetTitle)
                if !hooks.sheetTabs.isEmpty {
                    Picker("Section", selection: $tab) {
                        ForEach(segments) { segment in
                            Text(segment.title).tag(segment.id)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 360)  // the three-segment width the sheet was designed at
                }
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(MCSpacing.section)
            Divider()
            if let current = hooks.sheetTabs.first(where: { $0.id == tab }) {
                current.content(context)
            } else {
                libraryList
            }
        }
        .frame(
            width: max(880, windowSize.width * MCSize.sheetWindowFraction),
            height: max(620, windowSize.height * MCSize.sheetWindowFraction)
        )
        .task {
            await model.refreshLoRALibrary()
        }
        .onChange(of: selectedID) {
            message = nil
        }
        .modifier(LoRAFileDrop(handler: dropHandler))
        .onDisappear {
            hooks.sheetClosed?()
        }
    }

    private var libraryList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let header = hooks.listHeader {
                header(context)
                    .padding(.horizontal, MCSpacing.group)
                    .padding(.vertical, MCSpacing.regular)
            }
            if model.loraLibrary.isEmpty {
                if let emptyState = hooks.emptyState {
                    emptyState(context)
                } else {
                    emptyState
                }
                unlisted
            } else {
                toolbar
                    .padding(MCSpacing.group)
                content
                unlisted
                Divider()
                footer
                    .padding(MCSpacing.group)
            }
        }
    }

    // MARK: Toolbar and content

    private var toolbar: some View {
        HStack(spacing: MCSpacing.regular) {
            TextField("Search \(terms.titleMany)", text: $query)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)
                .accessibilityLabel("Search \(terms.titleMany)")
            Toggle(
                selectedModelName.map { "Compatible with \($0)" } ?? "Compatible only",
                isOn: $compatibleOnly
            )
            .toggleStyle(.checkbox)
            .disabled(model.selectedModel == nil)
            Spacer(minLength: 0)
            refreshButton
            if let toolbar = hooks.listToolbar {
                toolbar(context)
            }
        }
    }

    /// The empty library: how LoRAs get in, and the folder they go in.
    private var emptyState: some View {
        ContentUnavailableView {
            Label("No \(terms.many) yet", systemImage: "square.stack.3d.up")
        } description: {
            Text(
                "Add \(terms.titleMany) by putting their .safetensors files in \(terms.place). MLX Create lists every file that fits a model it can run."
            )
        } actions: {
            Button("Show LoRAs Folder") {
                model.showLoRAsFolder()
            }
            .buttonStyle(.borderedProminent)
            refreshButton
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Rescans the LoRAs folder and rereads the library. Disabled while a refresh is in flight.
    private var refreshButton: some View {
        Button("Refresh") {
            refreshing = true
            Task {
                await model.refreshLoRALibrary()
                refreshing = false
            }
        }
        .disabled(refreshing)
    }

    @ViewBuilder
    private var content: some View {
        if visibleItems.isEmpty {
            VStack(spacing: MCSpacing.regular) {
                if hiddenByFilter && query.isEmpty {
                    Text("Nothing here fits \(selectedModelName ?? "the selected model").")
                        .foregroundStyle(.secondary)
                    Button("Show all") {
                        compatibleOnly = false
                    }
                } else {
                    Text("No \(terms.many) match “\(query)”.")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 0) {
                List(visibleItems, selection: $selectedID) { item in
                    LoRALibraryRow(model: model, item: item)
                        .tag(item.id)
                }
                .frame(width: 300)
                Divider()
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let item = model.loraLibrary.first(where: { $0.id == selectedID }) {
            Group {
                if let detail = hooks.detail {
                    detail(item, context)
                } else {
                    LoRADetailView(model: model, item: item)
                }
            }
            .id(item.id)
        } else {
            Text("Select a \(terms.one) to see its details.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(MCSpacing.group)
        }
    }

    /// The files in the LoRAs folder the scan did not list, each with its reason. A short, collapsed list.
    @ViewBuilder
    private var unlisted: some View {
        let files = model.loraUnlistedFiles
        if !files.isEmpty {
            DisclosureGroup(isExpanded: $showsUnlisted) {
                ScrollView {
                    VStack(alignment: .leading, spacing: MCSpacing.compact) {
                        ForEach(files) { file in
                            VStack(alignment: .leading, spacing: MCSpacing.hairline) {
                                Text(verbatim: file.fileName)
                                    .font(.mcSupporting)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(file.message(terms))
                                    .font(.mcMetadata)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .help(file.relativePath)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)  // a short secondary list; the library list keeps the room
            } label: {
                Text(
                    files.count == 1 ? "1 file in the LoRAs folder isn't listed" : "\(files.count) files in the LoRAs folder aren't listed"
                )
                .font(.mcSupporting)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, MCSpacing.group)
            .padding(.vertical, MCSpacing.regular)
        }
    }

    private var footer: some View {
        HStack(spacing: MCSpacing.regular) {
            Text("Using \(ByteCountFormatter.string(fromByteCount: model.loraTotalBytes, countStyle: .file)) on disk")
                .font(.mcMetadata)
                .foregroundStyle(.secondary)
            Spacer()
            if let message {
                Text(message)
                    .font(.mcMetadata)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if model.extensions.loras.folderOptions.scansFolder {
                Button("Show LoRAs Folder") {
                    model.showLoRAsFolder()
                }
            }
        }
    }
}

/// One library row: name, family, size, an "In stack" badge, the edition's accessory, and Add with its reason when it
/// cannot be added.
private struct LoRALibraryRow: View {
    let model: AppModel
    let item: LoRALibraryItem

    private var addBlockReason: String? {
        // The badge says the LoRA is in the stack; Add is disabled without repeating that as a reason.
        if !model.loraAddEnabled { return "The selected model takes no \(model.loraTerms.many)" }
        if !item.fitsSelectedModel { return "Doesn't fit \(model.selectedModel.map { ModelChip.title(for: $0) } ?? "the selected model")" }
        return nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: MCSpacing.regular) {
            VStack(alignment: .leading, spacing: MCSpacing.hairline) {
                HStack(spacing: MCSpacing.compact) {
                    Text(item.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if item.inStack {
                        MCBadge(text: "In stack")
                    }
                }
                Text("\(item.familyName) · \(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))")
                    .font(.mcMetadata)
                    .foregroundStyle(.secondary)
                if item.fileMissing {
                    Text("File missing")
                        .font(.mcSupporting)
                }
                if let reason = addBlockReason {
                    Text(reason)
                        .font(.mcSupporting)
                }
            }
            Spacer(minLength: MCSpacing.tight)
            if let accessory = model.extensions.loras.rowAccessory {
                accessory(item)
            }
            Button("Add") {
                model.addToLoRAStack(id: item.id)
            }
            .disabled(addBlockReason != nil || item.inStack)
            .controlSize(.small)
            .accessibilityLabel("Add \(item.name) to stack")
        }
        .padding(.vertical, MCSpacing.hairline)
    }
}

/// The core detail pane for one library entry: its facts, its trigger words and Show in Finder. Read-only: in the core
/// a LoRA is its file, so it is renamed, changed or removed in Finder.
private struct LoRADetailView: View {
    let model: AppModel
    let item: LoRALibraryItem

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MCSpacing.group) {
                Text(item.name)
                    .font(.mcRowTitle)
                    .textSelection(.enabled)
                Text("\(item.familyName) · \(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))")
                    .font(.mcSupporting)
                    .foregroundStyle(.secondary)
                if !item.relativePath.isEmpty {
                    Text(verbatim: item.relativePath)
                        .font(.mcMetadata)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if item.fileMissing {
                    Text("The file is missing from \(model.loraTerms.place).")
                        .font(.mcSupporting)
                        .foregroundStyle(.secondary)
                }
                if !item.triggerWords.isEmpty {
                    LabeledContent("Trigger words") {
                        Text(item.triggerWords.joined(separator: ", "))
                            .textSelection(.enabled)
                    }
                    Text("Trigger words are inserted into the prompt only when you click them in the stack.")
                        .font(.mcMetadata)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button("Show in Finder") {
                        model.revealLoRA(id: item.id)
                    }
                    .disabled(item.fileMissing)
                }
            }
            .padding(MCSpacing.group)
        }
    }
}
