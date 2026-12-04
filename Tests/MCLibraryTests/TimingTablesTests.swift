import Foundation
import GRDB
import Testing

@testable import MCLibrary

/// The `v11-timing` tables stay migrated in every library although the core no longer reads or writes them (D69); an
/// edition reaches them through the store's public `readDatabase`/`writeDatabase` passthrough.
@Suite struct TimingTablesTests {
    @Test func aLibraryCreatedAtV10OpensWithTheTimingTablesAndThePassthroughReachesThem() async throws {
        let root = try LibraryStoreTests.tempRoot()
        let models = root.appending(path: "Models")
        let queue = try DatabaseQueue(path: LibraryPaths(root: root, modelsRoot: models).database.path)
        try LibraryStore.migrator.migrate(queue, upTo: "v10-lora-always-on")

        let store = try LibraryStore(libraryRoot: root, modelsRoot: models)
        try await store.writeDatabase { db in
            try db.execute(
                sql: """
                    INSERT INTO generation_timing (engine_version, model_id, width, height, steps, lora_count, seconds, created_at)
                    VALUES ('26.10.3', 'krea-2-turbo', 512, 512, 4, 0, 4.5, ?)
                    """,
                arguments: [Date(timeIntervalSince1970: 10)])
        }
        let seconds = try await store.readDatabase { db in
            try Double.fetchAll(db, sql: "SELECT seconds FROM generation_timing")
        }
        let baselines = try await store.readDatabase { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM calibration_baseline") ?? -1
        }
        #expect(seconds == [4.5])
        #expect(baselines == 0)
    }
}
