import Foundation
import MCEngine
import MCFamilies
import MCGeneration

/// An image model the engine lists with its verified family.
struct InstalledModelRecord: Sendable {
    let id: String
    let family: ModelFamily
}

/// Family and enhancer presence for the suite, resolved through the app's own `InstalledModels`. This owns no
/// architecture-to-family mapping of its own.
enum ContractModels {
    static func registry() throws -> FamilyRegistry { try FamilyRegistry.bundled() }

    /// Image models after one rescan, with a family. Models no record covers are left out.
    static func installed(client: EngineClient, weights: URL) async throws -> [InstalledModelRecord] {
        let list = try await InstalledModels(registry: registry(), weightsRoot: weights).refresh(using: client)
        return list.compactMap { model in
            guard let family = model.family, model.availability == .available else { return nil }
            return InstalledModelRecord(id: model.id, family: family)
        }
    }

    /// The language model `MLXC_CONTRACT_LLM_ID` names as ORG/NAME under `MLXC_CONTRACT_MODEL_DIR`.
    static func enhancerID() throws -> String {
        guard let id = ContractEnvironment.languageModelID, !id.isEmpty else {
            throw ContractHarnessError.missing("MLXC_CONTRACT_LLM_ID, the ORG/NAME id of the contract language model")
        }
        let parts = id.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw ContractHarnessError.missing("MLXC_CONTRACT_LLM_ID as ORG/NAME, got \(id)")
        }
        let folder = ContractEnvironment.modelDirectory
            .appendingPathComponent(String(parts[0]), isDirectory: true)
            .appendingPathComponent(String(parts[1]), isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ContractHarnessError.missing("the language-model folder \(id) under MLXC_CONTRACT_MODEL_DIR")
        }
        return id
    }

    /// The model for `family`, or a thrown prerequisite error naming the family. A missing model makes the run
    /// incomplete, never green.
    static func model(for family: ModelFamily, in models: [InstalledModelRecord]) throws -> InstalledModelRecord {
        guard let model = models.first(where: { $0.family.id == family.id }) else {
            throw ContractHarnessError.missing("a model for family \(family.id) in MLXC_CONTRACT_MODEL_DIR")
        }
        return model
    }
}
