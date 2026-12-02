import CryptoKit
import Foundation
import ImageIO

/// The local cache for catalog preview pictures (D66). Previews are content-addressed: the cache file is the
/// entry's SHA-256 under `<AppSupport>/Cache/Previews`, so the same picture is never fetched twice and a changed
/// picture is a different file. Fetches go through the catalog transport seam, are capped, hash-verified and
/// decoded through ImageIO before they are written atomically. A failure is remembered for the session and never
/// retried, because a preview is decoration: it either shows or it is absent, and it never surfaces an error.
public actor PreviewImageStore {
    /// Largest accepted preview body. Anything larger is rejected, never cached.
    public static let maxBytes = 3 * 1024 * 1024
    /// Posted after a fetched image enters the cache, with its SHA-256 in `userInfo["sha256"]`. Cache-only
    /// surfaces listen instead of fetching or polling.
    public static let didCacheImageNotification = Notification.Name("MCCatalogPreviewImageStoreDidCacheImage")

    private let directory: URL
    private let transport: any CatalogTransport
    private var inFlight: [String: Task<URL?, Never>] = [:]
    private var failed: Set<String> = []

    public init(directory: URL, transport: any CatalogTransport) {
        self.directory = directory
        self.transport = transport
    }

    /// The local file only when a valid copy is already cached. Never starts a network fetch; Chat's mosaic reads
    /// through this because it is a cache-only surface (D66).
    public nonisolated func cachedImage(for preview: PreviewImage) -> URL? {
        let file = directory.appendingPathComponent(preview.sha256)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        if Self.validCachedImage(at: file, sha256: preview.sha256) {
            return file
        }
        try? FileManager.default.removeItem(at: file)
        return nil
    }

    /// The local file for the preview, fetching it when missing. Nil when the preview cannot be had; the absence
    /// is silent by design.
    public func image(for preview: PreviewImage) async -> URL? {
        let file = directory.appendingPathComponent(preview.sha256)
        if FileManager.default.fileExists(atPath: file.path) {
            if Self.validCachedImage(at: file, sha256: preview.sha256) {
                return file
            }
            try? FileManager.default.removeItem(at: file)
        }
        guard preview.url.scheme == "https", !failed.contains(preview.sha256) else { return nil }
        if let task = inFlight[preview.sha256] {
            return await task.value
        }
        let task = Task<URL?, Never> {
            await self.fetch(preview, to: file)
        }
        inFlight[preview.sha256] = task
        let result = await task.value
        inFlight[preview.sha256] = nil
        if result == nil {
            failed.insert(preview.sha256)
        }
        return result
    }

    private func fetch(_ preview: PreviewImage, to file: URL) async -> URL? {
        let body: Data
        do {
            let response = try await transport.getBounded(preview.url, maxBytes: Self.maxBytes)
            guard response.status == 200 else { return nil }
            body = response.body
        } catch {
            return nil
        }
        guard body.count <= Self.maxBytes, body.count > 0 else { return nil }
        guard SHA256.hash(data: body).map({ String(format: "%02x", $0) }).joined() == preview.sha256 else { return nil }
        guard Self.decodesAsImage(body) else { return nil }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // Written beside the target and moved over it, so a reader never sees a partial file.
            let temp = directory.appendingPathComponent(".\(preview.sha256).partial")
            try body.write(to: temp)
            defer { try? FileManager.default.removeItem(at: temp) }
            if !FileManager.default.fileExists(atPath: file.path) {
                try? FileManager.default.moveItem(at: temp, to: file)
            }
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            NotificationCenter.default.post(
                name: Self.didCacheImageNotification, object: nil, userInfo: ["sha256": preview.sha256])
            return file
        } catch {
            return nil
        }
    }

    /// Reads at most `limit + 1` bytes, so cache validation never slurps an unbounded file.
    private static func boundedContents(of file: URL, limit: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: limit + 1)
    }

    /// A cache hit is trusted only after the same bounded size, digest and decode checks a fresh download passes.
    static func validCachedImage(at file: URL, sha256: String) -> Bool {
        guard let data = boundedContents(of: file, limit: maxBytes),
            !data.isEmpty, data.count <= maxBytes,
            SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256,
            decodesAsImage(data)
        else { return false }
        return true
    }

    /// ImageIO is the decoder the app ships; a body it cannot make an image of is not a preview.
    static func decodesAsImage(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
    }
}
