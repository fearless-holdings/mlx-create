import AppKit
import Foundation
import MCEngine
import MCEnhancer
import MCFamilies
import MCGeneration
import MCLibrary

/// The LoRA stack, the library and the LoRAs-folder scan (U6, D69). Stored state lives on `AppModel`; these are the rules
/// and actions.
extension AppModel {
    // MARK: Derived state

    /// The words every LoRA message and label uses: the edition's (D69). The core says "LoRA".
    public var loraTerms: LoRATerms {
        extensions.vocabulary.lora
    }

    /// The selected model's family, when the selected model can drive generations.
    var loraFamily: ModelFamily? {
        guard let model = selectedModel, ModelSelection.isSelectable(model) else { return nil }
        return model.family
    }

    /// Families with at least one selectable installed model. A LoRA's family must be in this set for it to be
    /// shown as "doesn't fit" rather than "needs installed".
    private var installedLoRAFamilyIDs: Set<String> {
        Set(models.filter(ModelSelection.isSelectable).compactMap { $0.family?.id })
    }

    private func loraFamilyName(_ familyID: String) -> String {
        registry.families.first { $0.id == familyID }?.displayName ?? familyID
    }

    private func loraFit(for record: LoRARecord, selected: ModelFamily?, installed: Set<String>) -> LoRAFit {
        LoRAStackRules.fit(
            loraFamilyID: record.family, loraFamilyName: loraFamilyName(record.family), loraVariant: record.variant,
            selected: selected, modelVariant: ModelFamily.sizeVariant(forArchitecture: selectedModel?.architecture),
            installedFamilyIDs: installed)
    }

    /// The stack rows in stack order. A slot whose library record is gone has no row until the next refresh prunes it.
    public var loraStack: [LoRAStackRow] {
        let selected = loraFamily
        let installed = installedLoRAFamilyIDs
        return loraSlots.compactMap { slot -> LoRAStackRow? in
            guard let record = loraRecords.first(where: { $0.id == slot.id }) else { return nil }
            // A missing file outranks the fit: no model switch makes it usable (R17).
            let fit: LoRAFit =
                loraMissingFileIDs.contains(record.id)
                ? .fileMissing
                : loraFit(for: record, selected: selected, installed: installed)
            let words = record.triggerWords
            let missingHint =
                slot.isEnabled && !words.isEmpty
                && !words.contains { TriggerWordMatcher.contains($0, in: prompt) }
            return LoRAStackRow(
                id: slot.id, name: record.name, sha256: record.sha256, familyID: record.family,
                familyName: loraFamilyName(record.family), weight: slot.weight, isEnabled: slot.isEnabled,
                wideRange: slot.wideRange, triggerWords: words, fit: fit, missingTriggerHint: missingHint,
                isUsed: slot.isEnabled && fit == .fits && slot.weight != 0)
        }
    }

    /// The LoRA library by name, with each LoRA's fit against the selected model.
    public var loraLibrary: [LoRALibraryItem] {
        let selected = loraFamily
        let installed = installedLoRAFamilyIDs
        let stacked = Set(loraSlots.map(\.id))
        return loraRecords.map { record in
            let fit = loraFit(for: record, selected: selected, installed: installed)
            return LoRALibraryItem(
                id: record.id, name: record.name, familyName: loraFamilyName(record.family), familyID: record.family,
                sizeBytes: record.sizeBytes, triggerWords: record.triggerWords, notes: record.notes,
                fileMissing: loraMissingFileIDs.contains(record.id),
                fitsSelectedModel: fit == .fits,
                inStack: stacked.contains(record.id), relativePath: record.relativePath,
                isScanned: record.origin == LoRARecord.scanOrigin)
        }
    }

    public var loraTotalBytes: Int64 {
        loraRecords.reduce(0) { $0 + $1.sizeBytes }
    }

    /// The LoRA section shows whenever the stack has rows or the library has entries (R9).
    public var loraSectionVisible: Bool {
        !loraSlots.isEmpty || !loraRecords.isEmpty
    }

    /// The add control shows only when the selected model's family accepts LoRAs (R9).
    public var loraAddEnabled: Bool {
        loraFamily?.acceptsLoRAs == true
    }

    /// The soft memory hint: the lowest memory tier (the one that keeps a single model resident, MemoryTier.swift)
    /// with more than four LoRAs in use (R13).
    public var loraMemoryHint: Bool {
        loraMemoryTier.maxResidentModels == 1 && loraStack.filter(\.isUsed).count > 4
    }

    // MARK: Civitai

    /// The family and size the Civitai Browse tab judges results and files against: the selected model's (KTD6).
    /// Nil when no model is selected or its family accepts no LoRAs, so the tab shows its prompt and sends nothing.
    var civitaiSelection: CivitaiSelection? {
        guard let model = selectedModel, ModelSelection.isSelectable(model), let family = model.family,
            family.acceptsLoRAs
        else { return nil }
        return CivitaiSelection(
            family: family, variant: ModelFamily.sizeVariant(forArchitecture: model.architecture))
    }

    // MARK: Library

    /// Scans the LoRAs folder (D69), reads the LoRA library from the store, notes which files are missing, and prunes
    /// stack rows whose LoRA is gone. A scan that fails leaves the last list of unlisted files and still reads the library.
    public func refreshLoRALibrary() async {
        do {
            loraUnlistedFiles = try await store.scanLoRAFolder(registry: registry).unlisted
        } catch {
            lastError = message(for: error)
        }
        do {
            let records = try await store.loras()
            loraRecords = records
            loraMissingFileIDs = Set(records.filter { !store.loraFileExists($0) }.map(\.id))
            let known = Set(records.map(\.id))
            loraSlots.removeAll { !known.contains($0.id) }
        } catch {
            lastError = message(for: error)
        }
    }

    /// Opens `Models/LoRAs` in Finder, creating it first, so the user can add or remove LoRA files (D69).
    public func showLoRAsFolder() {
        let url = libraryPaths.loraRoot
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    /// Shows the LoRA's file in Finder.
    public func revealLoRA(id: String) {
        guard let record = loraRecords.first(where: { $0.id == id }) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([store.loraAbsoluteURL(of: record)])
    }

    // MARK: Stack

    /// The most stack rows a job may hold: the engine's own cap (R10).
    private var loraCapacity: Int {
        GenerationComposer.engineLoRAMax
    }

    /// Adds a library LoRA to the stack, enabled at `weight` (1.0 unless a shelf item supplies its tested scale). A LoRA
    /// already in the stack is ignored; an add past the family's cap is refused with a notice that states the cap (R10).
    /// Returns whether the LoRA is on the stack afterwards.
    @discardableResult
    public func addToLoRAStack(id: String, weight: Double = 1.0) -> Bool {
        guard loraRecords.contains(where: { $0.id == id }) else { return false }
        return pushLoRASlot(id: id, weight: weight)
    }

    func attachDownloadedLoRA(_ record: LoRARecord) -> Bool {
        guard loraFit(for: record, selected: loraFamily, installed: installedLoRAFamilyIDs) == .fits else { return false }
        return pushLoRASlot(id: record.id, weight: 1.0)
    }

    private func pushLoRASlot(id: String, weight: Double) -> Bool {
        if loraSlots.contains(where: { $0.id == id }) { return true }
        let capacity = loraCapacity
        guard loraSlots.count < capacity else {
            loraNotice = "A job can use up to \(capacity) \(loraTerms.many). Remove one to add another."
            return false
        }
        loraSlots.append(LoRAStackSlot(id: id, requestedWeight: weight))
        loraNotice = nil
        return true
    }

    public func removeFromLoRAStack(id: String) {
        loraSlots.removeAll { $0.id == id }
    }

    public func setLoRAEnabled(id: String, _ enabled: Bool) {
        updateLoRASlot(id: id) { $0.isEnabled = enabled }
    }

    /// Sets the weight, clamped to the row's active range: -2...2, or -20...20 when the row is wide.
    public func setLoRAWeight(id: String, _ weight: Double) {
        updateLoRASlot(id: id) { $0.weight = LoRAStackRules.clamped(weight, wide: $0.wideRange) }
    }

    /// Turning the wide range off clamps the weight back into -2...2.
    public func setLoRAWideRange(id: String, _ wide: Bool) {
        updateLoRASlot(id: id) {
            $0.wideRange = wide
            $0.weight = LoRAStackRules.clamped($0.weight, wide: wide)
        }
    }

    /// Moves a row by `offset` places, stopping at the first and last row.
    public func moveLoRA(id: String, by offset: Int) {
        guard let index = loraSlots.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(index + offset, 0), loraSlots.count - 1)
        guard target != index else { return }
        let slot = loraSlots.remove(at: index)
        loraSlots.insert(slot, at: target)
    }

    private func updateLoRASlot(id: String, _ change: (inout LoRAStackSlot) -> Void) {
        guard let index = loraSlots.firstIndex(where: { $0.id == id }) else { return }
        change(&loraSlots[index])
    }

    /// Appends a trigger word to the prompt after ", " (R11). Does nothing when the word is already in the prompt, or when
    /// the word is not one of the LoRA's trigger words. The prompt is changed only by this click.
    public func insertTriggerWord(_ word: String, loraID: String) {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let record = loraRecords.first(where: { $0.id == loraID }), record.triggerWords.contains(trimmed) else {
            return
        }
        guard !TriggerWordMatcher.contains(trimmed, in: prompt) else { return }
        prompt = TriggerWordMatcher.appending(trimmed, to: prompt)
    }

    // MARK: Generate and reuse

    /// The stack a job would carry now: enabled, fitting, non-zero rows in order (R14). Used by the generate action.
    func frozenLoRAStack() throws -> [LoRAStackEntry] {
        let selected = loraFamily
        let installed = installedLoRAFamilyIDs
        let rows = try loraSlots.compactMap { slot -> LoRADraftRow? in
            guard let record = loraRecords.first(where: { $0.id == slot.id }) else { return nil }
            let entry = LoRAStackEntry(
                id: record.id, name: record.name, sha256: record.sha256, weight: slot.weight,
                relativePath: record.relativePath)
            let fits = loraFit(for: record, selected: selected, installed: installed) == .fits
            // R17: a LoRA the job would use needs its file. Refuse before anything is queued.
            if slot.isEnabled, fits, slot.weight != 0, !store.loraFileExists(record) {
                throw LibraryError.loraUnavailable(name: record.name)
            }
            return LoRADraftRow(entry: entry, isEnabled: slot.isEnabled, fits: fits)
        }
        return try GenerationComposer.freezeLoRAs(rows)
    }

    /// Replaces the stack with the LoRAs an image was made with (R16). Each is matched by SHA-256 against the library,
    /// so a renamed LoRA restores under its current name. One no longer in the library is left out and named in the notice.
    func restoreLoRAStack(from used: [ImageLoRA]) {
        setLoRAStack(used.map { lora in LoRARestoreEntry(name: lora.name, weight: lora.weight, matches: { $0.sha256 == lora.sha256 }) })
    }

    /// Replaces the stack with the LoRAs a dropped image names (D38). A reference matches the library LoRA whose SHA-256
    /// starts with its hash, ignoring case, so an A1111 10-character AutoV2 hash matches and a full hash still matches exactly.
    /// A hash must be at least 8 hex characters and select exactly one library LoRA; anything else is left out and named in the notice.
    func restoreLoRAStack(fromReferences references: [ImageGenerationData.LoRAReference]) {
        setLoRAStack(
            references.map { reference -> LoRARestoreEntry in
                let hash = reference.hash.lowercased()
                let usable = hash.count >= 8 && hash.allSatisfy(\.isHexDigit)
                let candidates = usable ? loraRecords.filter { $0.sha256.lowercased().hasPrefix(hash) } : []
                let unique = candidates.count == 1 ? candidates[0].id : nil
                return LoRARestoreEntry(name: reference.name, weight: reference.weight, matches: { $0.id == unique })
            })
    }

    /// One LoRA to restore and the rule that finds its library record.
    private struct LoRARestoreEntry {
        let name: String
        let weight: Double
        let matches: (LoRARecord) -> Bool
    }

    /// Builds the slots for `entries` in order. Duplicate records are dropped, weights clamp to their range, entries past
    /// the family's cap are left out, and an entry with no library record is named in the notice.
    private func setLoRAStack(_ entries: [LoRARestoreEntry]) {
        var slots: [LoRAStackSlot] = []
        var missing: [String] = []
        for entry in entries {
            guard let record = loraRecords.first(where: entry.matches) else {
                missing.append(entry.name)
                continue
            }
            guard !slots.contains(where: { $0.id == record.id }) else { continue }
            slots.append(LoRAStackSlot(id: record.id, requestedWeight: entry.weight))
        }
        var notes: [String] = []
        let capacity = loraCapacity
        if slots.count > capacity {
            slots.removeLast(slots.count - capacity)
            notes.append("Only \(capacity) \(loraTerms.many) fit this model, so the rest were left out.")
        }
        if !missing.isEmpty {
            notes.append("Not installed: \(missing.joined(separator: ", ")) — left out.")
        }
        loraSlots = slots
        loraNotice = notes.isEmpty ? nil : notes.joined(separator: " ")
    }
}
