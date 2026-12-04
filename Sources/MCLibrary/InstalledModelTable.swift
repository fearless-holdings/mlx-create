import Foundation
import GRDB

/// The `installed_model` table (KTD9), created by migration `v3-installed-model`, which stays registered in
/// ``LibraryStore/migrator`` because migrations are immutable. The core writes and reads no rows: an edition that installs
/// models records them through ``LibraryStore/writeDatabase(_:)`` (D69).
extension LibraryStore {
    static func createInstalledModelTable(_ db: Database) throws {
        try db.create(table: "installed_model") { t in
            t.primaryKey("model_id", .text).notNull()
            t.column("family", .text).notNull()
            t.column("repo", .text).notNull()
            t.column("revision", .text).notNull()
            t.column("catalog_sequence", .integer).notNull()
            t.column("manifest", .text).notNull()
            t.column("license_id", .text).notNull()
            t.column("license_version", .text).notNull()
            t.column("accepted_at", .datetime).notNull()
            t.column("installed_at", .datetime).notNull()
        }
    }
}
