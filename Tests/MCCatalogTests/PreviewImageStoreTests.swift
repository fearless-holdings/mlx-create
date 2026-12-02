import CryptoKit
import Foundation
import Testing

@testable import MCCatalog

@Suite struct PreviewImageStoreTests {
    /// A counting transport. Every reply is a 200 with the scripted body unless overridden.
    final class CountingTransport: CatalogTransport, @unchecked Sendable {
        var calls: [URL] = []
        var body: Data
        var status: Int = 200
        var delayNanos: UInt64 = 0

        init(body: Data) {
            self.body = body
        }

        func get(_ url: URL, ifNoneMatch: String?) async throws -> CatalogHTTPResponse {
            calls.append(url)
            if delayNanos > 0 {
                try? await Task.sleep(nanoseconds: delayNanos)
            }
            return CatalogHTTPResponse(status: status, body: body, etag: nil)
        }
    }

    final class NotificationRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var hashes: [String] = []

        func record(_ hash: String) {
            lock.lock()
            hashes.append(hash)
            lock.unlock()
        }

        var recorded: [String] {
            lock.lock()
            defer { lock.unlock() }
            return hashes
        }
    }

    /// A small valid PNG, built once per test run.
    static func pngBytes() throws -> Data {
        // 1×1 transparent PNG.
        let base64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
        return try #require(Data(base64Encoded: base64))
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func store(_ transport: CountingTransport) throws -> (PreviewImageStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("preview-test-\(UUID().uuidString)")
        return (PreviewImageStore(directory: directory, transport: transport), directory)
    }

    private func preview(body: Data, scheme: String = "https") -> PreviewImage {
        PreviewImage(
            url: URL(string: "\(scheme)://previews.invalid/\(Self.sha256Hex(body)).png")!,
            sha256: Self.sha256Hex(body), width: 1, height: 1)
    }

    @Test func fetchCachesVerifiedImage() async throws {
        let body = try Self.pngBytes()
        let transport = CountingTransport(body: body)
        let (store, directory) = try store(transport)
        let file = await store.image(for: preview(body: body))
        #expect(file != nil)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent(Self.sha256Hex(body)).path))
        #expect(transport.calls.count == 1)
    }

    @Test func fetchingANewImagePostsTheCacheNotification() async throws {
        // A different valid PNG from the shared fixture's: the suite runs in parallel, and the notification is global.
        let body = try #require(
            Data(
                base64Encoded:
                    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))
        let transport = CountingTransport(body: body)
        let (store, _) = try store(transport)
        let recorder = NotificationRecorder()
        let expectedSHA = Self.sha256Hex(body)
        let observer = NotificationCenter.default.addObserver(
            forName: PreviewImageStore.didCacheImageNotification, object: nil, queue: nil
        ) { notification in
            if let sha256 = notification.userInfo?["sha256"] as? String, sha256 == expectedSHA {
                recorder.record(sha256)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        #expect(await store.image(for: preview(body: body)) != nil)
        #expect(recorder.recorded == [Self.sha256Hex(body)])
    }

    @Test func cacheHitMakesNoNetworkCall() async throws {
        let body = try Self.pngBytes()
        let transport = CountingTransport(body: body)
        let (store, _) = try store(transport)
        _ = await store.image(for: preview(body: body))
        transport.body = Data()  // any second fetch would fail, so the hit proves itself
        let file = await store.image(for: preview(body: body))
        #expect(file != nil)
        #expect(transport.calls.count == 1)
    }

    @Test func aTruncatedCacheHitIsDiscardedAndRefetched() async throws {
        let body = try Self.pngBytes()
        let transport = CountingTransport(body: body)
        let (store, directory) = try store(transport)
        let file = directory.appendingPathComponent(Self.sha256Hex(body))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try body.prefix(body.count - 2).write(to: file)

        #expect(await store.image(for: preview(body: body)) == file)
        #expect(try Data(contentsOf: file) == body)
        #expect(transport.calls.count == 1)
    }

    @Test func aValidButWrongCacheHitIsDiscardedAndRefetched() async throws {
        let body = try Self.pngBytes()
        let other = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        let transport = CountingTransport(body: body)
        let (store, directory) = try store(transport)
        let file = directory.appendingPathComponent(Self.sha256Hex(body))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try other.write(to: file)

        #expect(await store.image(for: preview(body: body)) == file)
        #expect(try Data(contentsOf: file) == body)
        #expect(transport.calls.count == 1)
    }

    @Test func cacheOnlyLookupNeverFetchesAndFindsAValidHit() async throws {
        let body = try Self.pngBytes()
        let transport = CountingTransport(body: body)
        let (store, directory) = try store(transport)
        let preview = preview(body: body)
        #expect(store.cachedImage(for: preview) == nil)
        #expect(transport.calls.isEmpty)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(Self.sha256Hex(body))
        try body.write(to: file)
        #expect(store.cachedImage(for: preview) == file)
        #expect(transport.calls.isEmpty)
    }

    @Test func shaMismatchIsRejectedAndNotCached() async throws {
        let body = try Self.pngBytes()
        let transport = CountingTransport(body: body)
        let (store, directory) = try store(transport)
        var wrong = preview(body: body)
        wrong = PreviewImage(url: wrong.url, sha256: String(repeating: "0", count: 64), width: 1, height: 1)
        let file = await store.image(for: wrong)
        #expect(file == nil)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent(String(repeating: "0", count: 64)).path))
    }

    @Test func oversizeIsRejected() async throws {
        // A valid PNG prefix inside an over-3 MB body.
        var body = try Self.pngBytes()
        body.append(Data(repeating: 0, count: PreviewImageStore.maxBytes))
        let transport = CountingTransport(body: body)
        let (store, _) = try store(transport)
        #expect(await store.image(for: preview(body: body)) == nil)
    }

    @Test func nonImageIsRejected() async throws {
        let body = Data("not an image at all".utf8)
        let transport = CountingTransport(body: body)
        let (store, _) = try store(transport)
        #expect(await store.image(for: preview(body: body)) == nil)
    }

    @Test func httpURLIsRejectedWithoutNetwork() async throws {
        let body = try Self.pngBytes()
        let transport = CountingTransport(body: body)
        let (store, _) = try store(transport)
        #expect(await store.image(for: preview(body: body, scheme: "http")) == nil)
        #expect(transport.calls.isEmpty)
    }

    @Test func concurrentRequestsMakeOneFetch() async throws {
        let body = try Self.pngBytes()
        let transport = CountingTransport(body: body)
        transport.delayNanos = 50_000_000
        let (store, _) = try store(transport)
        let preview = preview(body: body)
        async let first = store.image(for: preview)
        async let second = store.image(for: preview)
        async let third = store.image(for: preview)
        let results = await [first, second, third]
        #expect(results.allSatisfy { $0 != nil })
        #expect(transport.calls.count == 1)
    }

    @Test func failureIsRememberedAndNotRetried() async throws {
        let body = Data("junk".utf8)
        let transport = CountingTransport(body: body)
        let (store, _) = try store(transport)
        #expect(await store.image(for: preview(body: body)) == nil)
        #expect(await store.image(for: preview(body: body)) == nil)
        #expect(transport.calls.count == 1)
    }
}
