import Foundation
import GRDB

/// The `v11-timing` tables (KTD5, KTD7), registered in ``LibraryStore/migrator``. The migration is immutable and stays in
/// the core so every library keeps one schema history; since D69 the core reads and writes neither table. An edition that
/// measures speed keeps its own store extension over ``LibraryStore/read(_:)`` and ``LibraryStore/write(_:)``.
extension LibraryStore {
    static func createTimingTables(_ db: Database) throws {
        try db.create(table: "calibration_baseline") { t in
            t.column("engine_version", .text).primaryKey()
            t.column("model_id", .text).notNull()
            t.column("width", .integer).notNull()
            t.column("height", .integer).notNull()
            t.column("steps", .integer).notNull()
            t.column("seconds", .double).notNull()
            t.column("reference_seconds", .double).notNull()
            t.column("measured_at", .datetime).notNull()
        }
        try db.create(table: "generation_timing") { t in
            t.autoIncrementedPrimaryKey("id")
            t.column("engine_version", .text).notNull()
            t.column("model_id", .text).notNull()
            t.column("width", .integer).notNull()
            t.column("height", .integer).notNull()
            t.column("steps", .integer).notNull()
            t.column("lora_count", .integer).notNull()
            t.column("seconds", .double).notNull()
            t.column("created_at", .datetime).notNull()
        }
        try db.create(
            index: "generation_timing_key", on: "generation_timing",
            columns: ["engine_version", "model_id", "width", "height", "steps", "lora_count", "created_at"])
    }
}
