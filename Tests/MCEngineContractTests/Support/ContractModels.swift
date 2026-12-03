import Foundation
import MCCatalog
import MCEngine
import MCGeneration

/// An image model the engine lists with its verified family.
struct InstalledModelRecord: Sendable {
    let id: String
    let family: ModelFamily
}

/// Family and enhancer presence for R8, resolved through the app's own `InstalledModels`. This owns no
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

    /// Community carries no catalog or curated enhancer, so no enhancer contract prerequisite exists.
    static func enhancerID() throws -> String {
        throw ContractHarnessError.missing("a curated enhancer in the community edition")
    }

    /// The model for `family`, or a thrown prerequisite error naming the family. A missing model makes the run
    /// incomplete, never green (R8).
    static func model(for family: ModelFamily, in models: [InstalledModelRecord]) throws -> InstalledModelRecord {
        guard let model = models.first(where: { $0.family.id == family.id }) else {
            throw ContractHarnessError.missing("a model for family \(family.id) in MLXC_CONTRACT_MODEL_DIR")
        }
        return model
    }
}
