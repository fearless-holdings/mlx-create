import Foundation
import GRDB
import MCAgent
import MCFamilies
import Testing

@testable import MCApp
@testable import MCLibrary

/// The model and LoRA choices the agent is shown (KTD6, R19, D69): the installed models, then an edition's offers; the
/// user's LoRAs that fit a model option, newest first, unless an edition replaces the list.
@MainActor @Suite struct ChatContextTests {
    private func loraRecord(
        id: String, name: String, sha256: String, family: String = "krea-2-turbo", variant: String? = nil
    ) -> LoRARecord {
        LoRARecord(
            id: id, name: name, family: family, sha256: sha256,
            relativePath: "LoRAs/\(id).safetensors", sizeBytes: 1, triggerWords: ["\(name)trig"], notes: nil,
            createdAt: Date(), variant: variant)
    }

    private func insert(_ harness: AppHarness, _ records: [LoRARecord]) async throws {
        try await harness.store.dbQueue.write { db in
            for record in records { try record.insert(db) }
        }
        // An installed record's file exists on disk; `refreshLoRALibrary` marks the rest missing.
        for record in records {
            let url = harness.store.loraAbsoluteURL(of: record)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        await harness.model.refreshLoRALibrary()
    }

    @Test func theContextOffersTheUsersFittingLoRAsAndAnEditionsModelOffersAfterTheInstalledModels() async throws {
        let harness = try await chatHarness(
            models: [(kreaModel, "krea2_turbo"), (agentModel, "gemma4"), (fluxModel, "flux2-klein-4b")])
        let krea = try #require(harness.model.models.first { $0.id == kreaModel }?.family)
        // An edition offers one more Krea model it can download (D60, D69); the core keys it after the installed ones.
        harness.model.extensions.models.agentModelOptions = { _ in
            [AgentModelOption(key: "ignored", source: .offered(id: "alpha-4bit", name: "Alpha", sizeBytes: 3072), family: krea, guide: "")]
        }
        try await insert(
            harness,
            [
                loraRecord(id: "user", name: "My LoRA", sha256: String(repeating: "d", count: 64)),
                loraRecord(
                    id: "off-variant", name: "Other variant", sha256: String(repeating: "e", count: 64),
                    family: "flux2-klein", variant: "9b"),
            ])

        let context = await harness.model.chat.buildContext(history: [], newUserText: "a fox")

        // The engine's agent entry has no image family, so it is no model option.
        #expect(context.models.map(\.key) == ["m1", "m2", "m3"])
        guard case .offered(let offeredID, _, _) = context.models[2].source else {
            Issue.record("the edition's model did not become an offered option")
            return
        }
        #expect(offeredID == "alpha-4bit")

        let user = try #require(context.loras.first { $0.about == "My LoRA" })
        // An offered model fits the same as an installed one of its family — its variant is simply unknown.
        #expect(user.key == "l1" && user.usualScale == 1.0 && user.modelKeys == ["m1", "m3"])
        guard case .installed = user.source else {
            Issue.record("the user's LoRA did not keep its installed source")
            return
        }

        // The flux LoRA whose variant is not the installed model's is left out (KTD6).
        #expect(context.loras.allSatisfy { $0.about != "Other variant" })
    }

    @Test func anEditionsLoRAListReplacesTheUsersAndIsKeyedInOrder() async throws {
        let harness = try await chatHarness()
        try await insert(harness, [loraRecord(id: "user", name: "My LoRA", sha256: String(repeating: "d", count: 64))])
        harness.model.extensions.models.agentLoRAOptions = { context in
            context.loraRecords.map { record in
                AgentLoRAOption(
                    key: "", modelKeys: context.modelKeys(family: record.family, variant: record.variant),
                    about: "curated \(record.name)", triggerWords: [], usualScale: 0.8,
                    source: .installed(
                        LoRAStackEntry(
                            id: record.id, name: record.name, sha256: record.sha256, weight: 1,
                            relativePath: record.relativePath)))
            }
        }

        let context = await harness.model.chat.buildContext(history: [], newUserText: "a fox")

        #expect(context.loras.map(\.about) == ["curated My LoRA"])
        #expect(context.loras.map(\.key) == ["l1"])
        #expect(context.loras.first?.usualScale == 0.8)
    }

    @Test func atMostTwelveLoRAsAreOffered() async throws {
        let harness = try await chatHarness()
        let records = (0..<14).map { index in
            loraRecord(id: "u\(index)", name: "LoRA \(index)", sha256: String(format: "%064x", index + 1))
        }
        try await insert(harness, records)

        let context = await harness.model.chat.buildContext(history: [], newUserText: "a fox")

        #expect(context.loras.count == 12)
        #expect(context.loras.map(\.key) == (1...12).map { "l\($0)" })
    }

    @Test func aMissingFileTakesALoRAOffTheList() async throws {
        let harness = try await chatHarness()
        let gone = loraRecord(id: "gone", name: "Gone LoRA", sha256: String(repeating: "d", count: 64))
        let kept = loraRecord(id: "kept", name: "Kept LoRA", sha256: String(repeating: "e", count: 64))
        try await insert(harness, [gone, kept])
        // The file goes away after the install, as when the user deletes it in Finder.
        try FileManager.default.removeItem(at: harness.store.loraAbsoluteURL(of: gone))
        await harness.model.refreshLoRALibrary()

        let context = await harness.model.chat.buildContext(history: [], newUserText: "a fox")

        #expect(context.loras.allSatisfy { $0.about != "Gone LoRA" })
        #expect(context.loras.contains { $0.about == "Kept LoRA" })
    }

    @Test func aFileGoneOrBackSinceTheRefreshIsCheckedAtTurnTime() async throws {
        let harness = try await chatHarness()
        let record = loraRecord(id: "live", name: "Live LoRA", sha256: String(repeating: "d", count: 64))
        try await insert(harness, [record])

        // The file goes away after the refresh, as when the user deletes it in Finder.
        try FileManager.default.removeItem(at: harness.store.loraAbsoluteURL(of: record))
        let deleted = await harness.model.chat.buildContext(history: [], newUserText: "a fox")
        #expect(deleted.loras.allSatisfy { $0.about != "Live LoRA" })

        // Restored in Finder, it is offered again on the next turn without a refresh.
        try Data().write(to: harness.store.loraAbsoluteURL(of: record))
        let restored = await harness.model.chat.buildContext(history: [], newUserText: "a fox")
        #expect(restored.loras.contains { $0.about == "Live LoRA" })
    }
}
