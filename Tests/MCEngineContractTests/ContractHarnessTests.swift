import Foundation
import MCFamilies
import Testing

/// The result file is what an engine bump rests on, so these prove it exists only for a complete, clean run. They
/// need no engine and no models, so they run in every `swift test`.
struct ContractHarnessTests {
    private func resultURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "ledger-\(UUID().uuidString).json")
    }

    private func cleanup(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: url.appendingPathExtension("progress"))
    }

    @Test func aCompleteCleanRunWritesTheResultOnceWithTheEngineVersion() async throws {
        let url = resultURL()
        defer { cleanup(url) }
        let ledger = ContractLedger(expected: ["a", "b"], engineVersion: "26.10.3", resultURL: url)
        await ledger.pass("a")
        #expect(!FileManager.default.fileExists(atPath: url.path))
        await ledger.pass("b")
        let file = try JSONDecoder().decode(ContractResultFile.self, from: Data(contentsOf: url))
        #expect(file == ContractResultFile(engineVersion: "26.10.3", probesExpected: 2, probesRun: 2, failures: []))
    }

    @Test func aRunMissingAnyDeclaredProbeWritesNothingAndNamesWhatIsMissing() async throws {
        let url = resultURL()
        defer { cleanup(url) }
        let ledger = ContractLedger(expected: ["a", "b"], engineVersion: "26.10.3", resultURL: url)
        await ledger.pass("a")
        #expect(!FileManager.default.fileExists(atPath: url.path))
        let progress = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: url.appendingPathExtension("progress"))) as? [String: Any])
        #expect(progress["missing"] as? [String] == ["b"])
    }

    @Test func aFailedProbeKeepsEveryOtherPassFromProducingAResult() async {
        let url = resultURL()
        defer { cleanup(url) }
        let ledger = ContractLedger(expected: ["a", "b"], engineVersion: "26.10.3", resultURL: url)
        await ledger.fail("a", "status was 500")
        await ledger.pass("a")
        await ledger.pass("b")
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func aProbeIdOutsideTheDeclaredSetIsAFailureNotACount() async {
        let url = resultURL()
        defer { cleanup(url) }
        let ledger = ContractLedger(expected: ["a"], engineVersion: "26.10.3", resultURL: url)
        await ledger.pass("a")
        let written = FileManager.default.fileExists(atPath: url.path)
        let other = ContractLedger(expected: ["a"], engineVersion: "26.10.3", resultURL: resultURL())
        await other.pass("typo")
        await other.pass("a")
        #expect(written)
        #expect(await other.failures.count == 1)
        #expect(!(await other.resultWritten))
    }

    @Test func anInconclusiveRunWritesNothing() async {
        let url = resultURL()
        defer { cleanup(url) }
        let ledger = ContractLedger(expected: ["a"], engineVersion: "26.10.3", resultURL: url)
        await ledger.markInconclusive("a: not enough free memory")
        await ledger.pass("a")
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func aResultFileLeftByAnEarlierRunNeverSatisfiesALaterOne() async throws {
        let url = resultURL()
        defer { cleanup(url) }
        try Data("{}".utf8).write(to: url)
        let ledger = ContractLedger(expected: ["a"], engineVersion: "26.10.3", resultURL: url)
        await ledger.pass("a")
        #expect(!(await ledger.resultWritten))
        #expect(try Data(contentsOf: url) == Data("{}".utf8))
    }

    @Test func withoutAResultPathARunRecordsNothing() async {
        let ledger = ContractLedger(expected: ["a"], engineVersion: "26.10.3", resultURL: nil)
        await ledger.pass("a")
        #expect(!(await ledger.resultWritten))
    }

    /// A declared probe that no test records would make every run incomplete; this finds it at once, without an engine.
    @Test func everyDeclaredProbeIsRecordedByATest() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let sources = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter {
                $0.pathExtension == "swift" && !["ContractLedger.swift", "ContractHarnessTests.swift"].contains($0.lastPathComponent)
            }
            .map { try String(contentsOf: $0, encoding: .utf8) }
            .joined(separator: "\n")
        for probe in ContractProbe.allCases {
            #expect(sources.contains("ContractProbe.\(probe)") || sources.contains(".\(probe)"), "no test records \(probe.rawValue)")
        }
        for probe in FamilyProbe.allCases {
            #expect(sources.contains("FamilyProbe.\(probe)") || sources.contains(".\(probe)"), "no test records \(probe.rawValue)")
        }
    }

    @Test func familyProbesApplyToFamiliesThatAcceptLoRAsOnly() throws {
        let registry = try FamilyRegistry.bundled()
        let ids = declaredProbeIDs(registry: registry)
        for family in registry.families {
            #expect(ids.contains(FamilyProbe.imageStreamShape.id(for: family)))
            #expect(ids.contains(FamilyProbe.loraApplies.id(for: family)) == family.acceptsLoRAs)
        }
    }

    @Test func theWrongFamilyInputSelectionKnowsTheCrossFamilyAliases() {
        let diffusers4B: Set<String> = ["transformer.transformer_blocks.0.attn.to_q.lora_A.weight"]
        let bflBlocksOnly: Set<String> = ["diffusion_model.double_blocks.0.img_attn.qkv.lora_A.weight"]
        let bflWithGlobals: Set<String> = [
            "base_model.model.double_blocks.0.img_attn.qkv.lora_A.weight",
            "base_model.model.final_layer.linear.lora_A.weight",
        ]
        let krea: Set<String> = ["blocks.0.attn.wq.lora_A.weight"]
        let flatDiffusers4B: Set<String> = ["transformer_blocks_0_attn_to_q.lora_A.weight"]

        #expect(ContractLoRAs.names(diffusers4B, aliasInto: "krea-2-turbo"))
        #expect(ContractLoRAs.names(diffusers4B, aliasInto: "flux2-klein"))
        #expect(ContractLoRAs.names(diffusers4B, aliasInto: "qwen-image-2.1-turbo"))
        #expect(ContractLoRAs.names(flatDiffusers4B, aliasInto: "krea-2-turbo"))
        #expect(!ContractLoRAs.names(bflBlocksOnly, aliasInto: "krea-2-turbo"))
        #expect(ContractLoRAs.names(bflWithGlobals, aliasInto: "krea-2-turbo"))
        #expect(!ContractLoRAs.names(krea, aliasInto: "flux2-klein"))
        #expect(!ContractLoRAs.names(krea, aliasInto: "qwen-image-2.1-turbo"))
    }

    @Test func theVersionParserReadsTheBareVersionBeforeUpstreamBuildMode() {
        #expect(engineVersionString(fromVersionOutput: "mlx-serve 26.12.2 (fast)\nmlx 0.33.0\n") == "26.12.2")
        #expect(engineVersionString(fromVersionOutput: "mlx-serve 26.10.3\nmlx 0.32.3\n") == "26.10.3")
        #expect(engineVersionString(fromVersionOutput: "not mlx-serve\n") == nil)
    }
}
