import Foundation
import MCLibrary
import Testing

@testable import MCApp

/// The LoRAs-folder scan as the app drives it (D69): at start and on every library refresh, under the edition's rules.
@MainActor
@Suite struct LoRAFolderScanAppTests {
    private func drop(_ harness: AppHarness, _ relative: String, layout: LoRALayout, tag: String) throws -> URL {
        let url = harness.root.appending(path: "Models/LoRAs/\(relative)")
        try writeSafetensors(at: url, tensors: layout.tensorNames, tag: tag)
        return url
    }

    @Test func aFileInTheFolderAtLaunchIsListedAndCanBeStacked() async throws {
        let harness = try await AppHarness.make()
        _ = try drop(harness, "Pixel Art.safetensors", layout: .krea, tag: "pixel")
        try writeSafetensors(
            at: harness.root.appending(path: "Models/LoRAs/Odd.safetensors"), tensors: ["unrelated.weight"], tag: "odd")
        let model = harness.model

        await model.start()
        await model.refreshModels()

        #expect(model.loraLibrary.map(\.name) == ["Pixel Art"])
        #expect(model.loraLibrary.first?.isScanned == true)
        #expect(model.loraUnlistedFiles.map(\.fileName) == ["Odd.safetensors"])
        let pixel = try #require(model.loraLibrary.first)
        #expect(model.addToLoRAStack(id: pixel.id))
        #expect(model.loraStack.map(\.fit) == [.fits])
    }

    @Test func aFileAddedLaterAppearsOnTheNextRefresh() async throws {
        let harness = try await AppHarness.make()
        let model = harness.model
        await model.start()
        #expect(model.loraLibrary.isEmpty)

        _ = try drop(harness, "nested/Ink.safetensors", layout: .flux, tag: "ink")
        await model.refreshLoRALibrary()

        #expect(model.loraLibrary.map(\.name) == ["Ink"])
    }

    @Test func anEditionThatTurnsTheScanOffListsOnlyItsImports() async throws {
        let harness = try await AppHarness.make()
        _ = try drop(harness, "Dropped.safetensors", layout: .krea, tag: "dropped")
        let model = harness.model
        model.extensions.loras.folderOptions = LoRAFolderOptions(scansFolder: false, listsScannedLoRAs: false)

        await model.start()
        let imported = try await importLoRA(harness, .krea, name: "Imported")

        #expect(model.loraLibrary.map(\.id) == [imported.id])
        #expect(model.loraUnlistedFiles.isEmpty)
    }
}
