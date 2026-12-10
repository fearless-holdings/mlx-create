import Foundation

/// The build-time product edition. Capabilities an edition adds live behind this seam, never behind a runtime unlock.
public struct Edition: Sendable {
    /// Builds the edition's extensions once the core model exists. The community edition adds none.
    public var makeExtensions: @MainActor @Sendable (AppModel) -> AppExtensions

    public init(makeExtensions: @escaping @MainActor @Sendable (AppModel) -> AppExtensions) {
        self.makeExtensions = makeExtensions
    }

    public static let community = Edition { _ in AppExtensions() }
}
