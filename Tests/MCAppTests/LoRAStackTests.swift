import Foundation
import GRDB
import MCEngine
import MCFamilies
import MCGeneration
import MCLibrary
import Testing

@testable import MCApp

private let gib: UInt64 = 1 << 30

/// Synthetic LoRA layouts whose tensor keys match the bundled families' fingerprints (families.json).
enum LoRALayout {
    case krea, flux

    var tensorNames: [String] {
        switch self {
        case .krea: (0..<28).map { "blocks.\($0).attn.wq.lora_A.weight" }
        case .flux: (0..<5).map { "double_blocks.\($0).img_attn.qkv.lora_A.weight" }
        }
    }
}

private struct FixtureFailure: Error {
    let message: String
}

/// Writes a header-only safetensors file with the given tensor names. Each tensor takes the shape its bundled fingerprint's
/// dimension hint expects (see `loraShape`), so the registry accepts the file. `tag` lands in `__metadata__`, so files with
/// the same keys still differ in content and hash.
func writeSafetensors(at url: URL, tensors: [String], tag: String, inputWidth: Int? = nil) throws {
    var header: [String: Any] = ["__metadata__": ["tag": tag]]
    var offset = 0
    for name in tensors {
        let shape = loraShape(of: name, inputWidth: inputWidth)
        // F16: two bytes per element.
        let size = shape.reduce(1, *) * 2
        header[name] = ["dtype": "F16", "shape": shape, "data_offsets": [offset, offset + size]]
        offset += size
    }
    let json = try JSONSerialization.data(withJSONObject: header, options: [.sortedKeys])
    var bytes = withUnsafeBytes(of: UInt64(json.count).littleEndian) { Data($0) }
    bytes.append(json)
    bytes.append(Data(count: offset))
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try bytes.write(to: url)
}

/// The lora_A shape a bundled fingerprint expects: rank 4 by input width. Krea's attention takes 6144 (`attn.wq`); FLUX.2
/// klein's image attention takes 3072 (`img_attn.qkv`). Rank 4 keeps a whole Krea LoRA near 1.4 MB.
private func loraShape(of tensor: String, inputWidth: Int?) -> [Int] {
    if let inputWidth { return [4, inputWidth] }
    return tensor.contains(".attn.wq") ? [4, 6144] : [4, 3072]
}

/// Starts the model and reads the installed models. Pass `paused` when the test queues jobs and must see them stay queued:
/// a running queue would hand them to the idle stub engine.
@MainActor
private func readyModel(_ harness: AppHarness, paused: Bool = false) async -> AppModel {
    let model = harness.model
    await model.start()
    await model.refreshModels()
    if paused { await model.pauseQueue() }
    return model
}

/// Records a synthetic LoRA of `layout` under `name` the way an edition's import does (D69): its file under
/// `Models/LoRAs/<family>/` and a `lora` row with no origin, written through the store's database passthrough. Then
/// re-reads the library. The folder scan skips the file, since a row already names it.
@MainActor
func importLoRA(
    _ harness: AppHarness, _ layout: LoRALayout, name: String, triggerWords: [String] = []
) async throws -> LoRARecord {
    let registry = try FamilyRegistry.bundled()
    let staged = harness.root.appending(path: "incoming/\(name).safetensors")
    try writeSafetensors(at: staged, tensors: layout.tensorNames, tag: name)
    guard case .family(let family, let variant) = registry.classifyLoRA(tensors: try SafetensorsHeader.read(from: staged).shapes)
    else { throw FixtureFailure(message: "\(name) fits no family") }
    let relativePath = "LoRAs/\(family)/\(name).safetensors"
    let url = harness.root.appending(path: "Models/\(relativePath)")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.moveItem(at: staged, to: url)
    let record = LoRARecord(
        id: UUID().uuidString, name: name, family: family, sha256: try Sha256File.hex(of: url), relativePath: relativePath,
        sizeBytes: Int64(try Data(contentsOf: url).count), triggerWords: triggerWords, notes: nil, createdAt: Date(),
        variant: variant)
    try await harness.store.writeDatabase { db in try record.insert(db) }
    await harness.model.refreshLoRALibrary()
    return try #require(try await harness.store.loraRecord(id: record.id))
}

/// Changes a LoRA row in place, as an edition's rename or trigger-word edit does (D69), then re-reads the library.
@MainActor
func updateLoRA(_ harness: AppHarness, id: String, _ change: @escaping @Sendable (inout LoRARecord) -> Void) async throws {
    try await harness.store.writeDatabase { db in
        guard var record = try LoRARecord.fetchOne(db, key: id) else { return }
        change(&record)
        try record.update(db)
    }
    await harness.model.refreshLoRALibrary()
}

/// Saves an image whose settings name the given LoRAs, as a finished job would.
@MainActor
private func saveLoRAImage(_ harness: AppHarness, prompt: String, loras: [ImageLoRA]) async throws -> LibraryImage {
    try await harness.store.saveImage(
        NewImage(
            collectionID: harness.collectionID, jobID: nil, pngData: PNGFixture.make(width: 512, height: 512),
            settings: ImageSettings(
                prompt: prompt, negativePrompt: nil, modelID: kreaModel, family: "krea-2-turbo",
                requestedWidth: 512, requestedHeight: 512, requestedSteps: 4, guidance: nil, seed: 7,
                width: 512, height: 512, steps: 4, loras: loras)))
}

@MainActor
@Suite struct LoRAStackTests {
    @Test func switchingModelGreysRowsGenerateSkipsThemAndSwitchingBackRestoresThem() async throws {
        let harness = try await AppHarness.make(models: [(kreaModel, "krea2_turbo"), (fluxModel, "flux2-klein")])
        let model = await readyModel(harness, paused: true)
        model.selectedModelID = fluxModel
        let watercolor = try await importLoRA(harness, .flux, name: "Watercolor Wash")
        let ink = try await importLoRA(harness, .flux, name: "Ink Sketch")
        model.addToLoRAStack(id: watercolor.id)
        model.addToLoRAStack(id: ink.id)
        model.setLoRAWeight(id: watercolor.id, 0.8)
        #expect(model.loraStack.map(\.fit) == [.fits, .fits])

        model.selectedModelID = kreaModel
        #expect(
            model.loraStack.map(\.fit) == [.doesNotFit(selectedModelName: "Krea 2 Turbo"), .doesNotFit(selectedModelName: "Krea 2 Turbo")])
        #expect(model.loraStack.allSatisfy { !$0.isUsed })
        model.prompt = "a fox"
        await model.generate()
        let greyed = try await harness.store.jobs(status: .queued)
        #expect(greyed.count == 1)
        #expect(greyed.first?.request.loras == nil)

        let pixel = try await importLoRA(harness, .krea, name: "Pixel Art")
        model.addToLoRAStack(id: pixel.id)
        await model.generate()
        let queued = try await harness.store.jobs(status: .queued)
        let job = try #require(queued.first { $0.id == model.selection })
        #expect(job.request.loras?.map(\.id) == [pixel.id])
        #expect(model.loraStack.map(\.isUsed) == [false, false, true])

        model.selectedModelID = fluxModel
        #expect(model.loraStack.map(\.name) == ["Watercolor Wash", "Ink Sketch", "Pixel Art"])
        #expect(model.loraStack.map(\.weight) == [0.8, 1.0, 1.0])
        #expect(model.loraStack.map(\.isUsed) == [true, true, false])
    }

    @Test func aLoRAForTheOtherSizeVariantIsGreyedAndLeftOutOfTheJob() async throws {
        let harness = try await AppHarness.make(models: [(fluxModel, "flux2-klein-4b")])
        let model = await readyModel(harness, paused: true)
        model.selectedModelID = fluxModel
        let file = harness.root.appending(path: "Models/LoRAs/Ink.safetensors")
        try writeSafetensors(at: file, tensors: LoRALayout.flux.tensorNames, tag: "nine-b", inputWidth: 4096)
        await model.refreshLoRALibrary()
        let ink = try #require(model.loraLibrary.first)

        #expect(ink.fitsSelectedModel == false)
        #expect(model.addToLoRAStack(id: ink.id))
        #expect(model.loraStack.map(\.fit) == [.doesNotFit(selectedModelName: "FLUX.2 klein")])
        model.prompt = "a fox"
        await model.generate()
        let job = try #require(try await harness.store.jobs(status: .queued).first)
        #expect(job.request.loras == nil)
    }

    @Test func loraForAFamilyWithNoInstalledModelNeedsThatModelInstalled() async throws {
        let harness = try await AppHarness.make()
        let model = await readyModel(harness)
        let ink = try await importLoRA(harness, .flux, name: "Ink Sketch")
        model.addToLoRAStack(id: ink.id)

        #expect(model.loraStack.first?.fit == .needsModelInstalled(familyName: "FLUX.2 klein"))
        #expect(model.loraAddEnabled)
        #expect(model.loraLibrary.first?.fitsSelectedModel == false)
    }

    @Test func ninthLoRAIsRefusedWithANoticeAndAnAlreadyStackedOneIsIgnored() async throws {
        let harness = try await AppHarness.make()
        let model = await readyModel(harness)
        var records: [LoRARecord] = []
        for number in 1...9 {
            records.append(try await importLoRA(harness, .krea, name: "Style \(number)"))
        }

        model.addToLoRAStack(id: records[0].id)
        model.addToLoRAStack(id: records[0].id)
        #expect(model.loraStack.count == 1)

        for record in records[1..<8] {
            model.addToLoRAStack(id: record.id)
        }
        #expect(model.loraStack.count == 8)
        #expect(model.loraNotice == nil)

        model.addToLoRAStack(id: records[8].id)
        #expect(model.loraStack.count == 8)
        #expect(model.loraNotice != nil)
        #expect(model.loraStack.allSatisfy { $0.weight == 1.0 && $0.isEnabled })
    }

    @Test func reuseAfterTheFileLeavesTheFolderLeavesTheLoRAOutAndNamesIt() async throws {
        let harness = try await AppHarness.make()
        let model = await readyModel(harness)
        let file = harness.root.appending(path: "Models/LoRAs/Pixel Art.safetensors")
        try writeSafetensors(at: file, tensors: LoRALayout.krea.tensorNames, tag: "pixel")
        await model.refreshLoRALibrary()
        let pixel = try #require(model.loraLibrary.first)
        let sha = try #require(try await harness.store.loraRecord(id: pixel.id)).sha256
        let image = try await saveLoRAImage(
            harness, prompt: "a fox in snow",
            loras: [ImageLoRA(name: "Pixel Art", sha256: sha, weight: 0.8)])
        model.addToLoRAStack(id: pixel.id)

        try FileManager.default.removeItem(at: file)
        await model.refreshLoRALibrary()
        #expect(model.loraLibrary.isEmpty)
        #expect(model.loraStack.isEmpty)

        model.prompt = "something else"
        model.reuseSettings(of: image)
        #expect(model.prompt == "a fox in snow")
        #expect(model.loraStack.isEmpty)
        #expect(model.loraNotice?.contains("Pixel Art") == true)
    }

    @Test func reuseAfterRenameRestoresTheLoRAUnderItsCurrentName() async throws {
        let harness = try await AppHarness.make()
        let model = await readyModel(harness)
        let pixel = try await importLoRA(harness, .krea, name: "Pixel Art")
        let image = try await saveLoRAImage(
            harness, prompt: "a fox in snow",
            loras: [ImageLoRA(name: "Pixel Art", sha256: pixel.sha256, weight: 0.6)])

        try await updateLoRA(harness, id: pixel.id) { $0.name = "Grain" }
        await model.refreshLoRALibrary()
        model.reuseSettings(of: image)

        #expect(model.loraStack.map(\.name) == ["Grain"])
        #expect(model.loraStack.map(\.weight) == [0.6])
        #expect(model.loraNotice == nil)
    }

    @Test func triggerWordHintShowsUntilTheChipInsertsTheWordOnce() async throws {
        let harness = try await AppHarness.make()
        let model = await readyModel(harness)
        let lora = try await importLoRA(harness, .krea, name: "Watercolour")
        try await updateLoRA(harness, id: lora.id) { $0.triggerWords = ["wtrclr"] }
        await model.refreshLoRALibrary()
        model.addToLoRAStack(id: lora.id)
        model.prompt = "a lighthouse at dusk"
        #expect(model.loraStack.first?.missingTriggerHint == true)

        model.insertTriggerWord("wtrclr", loraID: lora.id)
        #expect(model.prompt == "a lighthouse at dusk, wtrclr")
        #expect(model.loraStack.first?.missingTriggerHint == false)

        model.insertTriggerWord("wtrclr", loraID: lora.id)
        #expect(model.prompt == "a lighthouse at dusk, wtrclr")
    }

    @Test func triggerWordMatchesWholeWordsAndDisabledRowsShowNoHint() async throws {
        let harness = try await AppHarness.make()
        let model = await readyModel(harness)
        let lora = try await importLoRA(harness, .krea, name: "Watercolour")
        try await updateLoRA(harness, id: lora.id) { $0.triggerWords = ["wtrclr"] }
        await model.refreshLoRALibrary()
        model.addToLoRAStack(id: lora.id)

        model.prompt = "wtrclrs"
        #expect(model.loraStack.first?.missingTriggerHint == true)

        model.prompt = ""
        model.insertTriggerWord("wtrclr", loraID: lora.id)
        #expect(model.prompt == "wtrclr")

        model.setLoRAEnabled(id: lora.id, false)
        model.prompt = "a lighthouse"
        #expect(model.loraStack.first?.missingTriggerHint == false)
    }

    @Test func aMissingFileReasonUsesTheEditionsRestoreAdvice() {
        #expect(LoRAFit.fileMissing.reason(.standard) == "file missing from the LoRAs folder: put it back or remove it")

        let terms = LoRATerms(
            one: "style", many: "styles", titleOne: "Style", titleMany: "Styles", place: "your library",
            restoreAdvice: "Import it again")
        #expect(LoRAFit.fileMissing.reason(terms) == "file missing from your library: import it again or remove it")
    }

    @Test func memoryHintShowsOnlyAtFiveUsedLoRAsOnTheLowestTier() async throws {
        let harness = try await AppHarness.make()
        let model = await readyModel(harness)
        var records: [LoRARecord] = []
        for number in 1...5 {
            records.append(try await importLoRA(harness, .krea, name: "Style \(number)"))
        }
        for record in records {
            model.addToLoRAStack(id: record.id)
        }

        model.loraMemoryTier = MemoryTier(physicalMemoryBytes: 16 * gib)
        #expect(model.loraMemoryHint)
        model.loraMemoryTier = MemoryTier(physicalMemoryBytes: 32 * gib)
        #expect(!model.loraMemoryHint)
        model.loraMemoryTier = MemoryTier(physicalMemoryBytes: 64 * gib)
        #expect(!model.loraMemoryHint)

        model.loraMemoryTier = MemoryTier(physicalMemoryBytes: 16 * gib)
        model.setLoRAEnabled(id: records[4].id, false)
        #expect(!model.loraMemoryHint)
    }

    @Test func aStackedLoRAWhoseFileIsGoneHasTheFileMissingStateAndGenerateRefusesBeforeQueueing() async throws {
        let harness = try await AppHarness.make()
        let model = await readyModel(harness, paused: true)
        let pixel = try await importLoRA(harness, .krea, name: "Pixel Art")
        model.addToLoRAStack(id: pixel.id)
        try FileManager.default.removeItem(at: harness.store.loraAbsoluteURL(of: pixel))
        await model.refreshLoRALibrary()

        #expect(model.loraStack.map(\.fit) == [.fileMissing])
        #expect(model.loraStack.map(\.isUsed) == [false])
        model.prompt = "a fox"
        await model.generate()

        #expect(try await harness.store.jobs(status: .queued).isEmpty)
        #expect(model.lastError?.contains("Pixel Art") == true)
        #expect(model.loraStack.map(\.id) == [pixel.id])
    }

    @Test func weightsClampToTheActiveRangeAndNarrowingClampsBack() async throws {
        let harness = try await AppHarness.make()
        let model = await readyModel(harness)
        let pixel = try await importLoRA(harness, .krea, name: "Pixel Art")
        model.addToLoRAStack(id: pixel.id)

        model.setLoRAWeight(id: pixel.id, 5)
        #expect(model.loraStack.first?.weight == 2)
        model.setLoRAWeight(id: pixel.id, -5)
        #expect(model.loraStack.first?.weight == -2)

        model.setLoRAWideRange(id: pixel.id, true)
        model.setLoRAWeight(id: pixel.id, 15)
        #expect(model.loraStack.first?.weight == 15)
        model.setLoRAWeight(id: pixel.id, -25)
        #expect(model.loraStack.first?.weight == -20)

        model.setLoRAWideRange(id: pixel.id, false)
        #expect(model.loraStack.first?.weight == -2)
        #expect(model.loraStack.first?.wideRange == false)
    }

    @Test func movingARowReordersTheStackAndStopsAtTheEnds() async throws {
        let harness = try await AppHarness.make()
        let model = await readyModel(harness)
        let first = try await importLoRA(harness, .krea, name: "First")
        let second = try await importLoRA(harness, .krea, name: "Second")
        let third = try await importLoRA(harness, .krea, name: "Third")
        for record in [first, second, third] {
            model.addToLoRAStack(id: record.id)
        }

        model.moveLoRA(id: first.id, by: 2)
        #expect(model.loraStack.map(\.name) == ["Second", "Third", "First"])

        model.moveLoRA(id: first.id, by: 5)
        #expect(model.loraStack.map(\.name) == ["Second", "Third", "First"])

        model.moveLoRA(id: second.id, by: -1)
        #expect(model.loraStack.map(\.name) == ["Second", "Third", "First"])
    }

    @Test func reuseWithMoreLoRAsThanTheCapKeepsTheFirstOnesAndSaysSo() async throws {
        let harness = try await AppHarness.make()
        let model = await readyModel(harness)
        var records: [LoRARecord] = []
        for number in 1...9 {
            records.append(try await importLoRA(harness, .krea, name: "Style \(number)"))
        }
        let image = try await saveLoRAImage(
            harness, prompt: "a fox in snow",
            loras: records.map { ImageLoRA(name: $0.name, sha256: $0.sha256, weight: 1) })

        model.reuseSettings(of: image)

        #expect(model.loraStack.map(\.name) == records[0..<8].map(\.name))
        #expect(model.loraNotice?.contains("8") == true)
    }

    @Test func aSlotAddedWithAnExplicitWeightKeepsItAndAManualAddGetsOne() async throws {
        let harness = try await AppHarness.make()
        let model = await readyModel(harness)
        let tested = try await importLoRA(harness, .krea, name: "Tested Scale")
        let manual = try await importLoRA(harness, .krea, name: "Manual")

        model.addToLoRAStack(id: tested.id, weight: 0.6)
        model.addToLoRAStack(id: manual.id)

        #expect(model.loraStack.map(\.weight) == [0.6, 1])
    }
}
