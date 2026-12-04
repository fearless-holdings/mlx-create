import Foundation

/// The build-time product edition (D68, D69). Paid value lives behind this seam, never behind a runtime unlock.
public struct Edition: Sendable {
    /// The most images one request may make. 1 in community.
    public var maxBatchCount: Int
    /// Builds the edition's extensions once the core model exists (D69). The community edition adds none.
    public var makeExtensions: @MainActor @Sendable (AppModel) -> AppExtensions

    public init(
        maxBatchCount: Int, makeExtensions: @escaping @MainActor @Sendable (AppModel) -> AppExtensions = { _ in AppExtensions() }
    ) {
        self.maxBatchCount = maxBatchCount
        self.makeExtensions = makeExtensions
    }

    public static let community = Edition(maxBatchCount: 1)
}
