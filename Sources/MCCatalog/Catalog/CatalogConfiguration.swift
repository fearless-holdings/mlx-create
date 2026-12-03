import Foundation

/// The signed catalog an edition embeds and trusts (D68). The core ships none; the pro edition supplies one.
public struct CatalogConfiguration: Sendable {
    public var bundled: BundledCatalog
    public var keys: [PinnedCatalogKey]
    public var remoteURL: URL?

    public init(bundled: BundledCatalog, keys: [PinnedCatalogKey], remoteURL: URL? = nil) {
        self.bundled = bundled
        self.keys = keys
        self.remoteURL = remoteURL
    }
}
