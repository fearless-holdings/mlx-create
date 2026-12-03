import Foundation

/// The build-time product edition (D68, D69). Paid value lives behind this seam, never behind a runtime unlock.
public struct Edition: Sendable {
    /// Builds the edition's extensions once the core model exists (D69). The community edition adds none.
    public var makeExtensions: @MainActor @Sendable (AppModel) -> AppExtensions

    public init(makeExtensions: @escaping @MainActor @Sendable (AppModel) -> AppExtensions) {
        self.makeExtensions = makeExtensions
    }

    public static let community = Edition { _ in AppExtensions() }
}
