import Foundation
import MCCatalog

/// The build-time product edition (D68). Paid value lives behind this seam, never behind a runtime unlock.
public struct Edition: Sendable {
    /// nil: no catalog (community). No one-click installs, recommendations, curated shelf or catalog-driven setup.
    public var catalog: CatalogConfiguration?
    /// The most images one request may make. 1 in community.
    public var maxBatchCount: Int

    public init(catalog: CatalogConfiguration?, maxBatchCount: Int) {
        self.catalog = catalog
        self.maxBatchCount = maxBatchCount
    }

    public static let community = Edition(catalog: nil, maxBatchCount: 1)
}
