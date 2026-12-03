import Foundation

/// Everything an edition layers on the core (D69). Every member defaults to "nothing", which is the community edition.
@MainActor
public struct AppExtensions {
    public var models = ModelManagementHooks()
    public var loras = LoRAHooks()
    public var generation = GenerationHooks()
    public var vocabulary = Vocabulary.standard

    public init() {}
}
