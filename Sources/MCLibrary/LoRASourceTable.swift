import Foundation
import GRDB

/// The `lora_source` table (KTD5, KTD6), created by `v5-lora-source` and rebuilt by `v9-lora-source-kind`. Both stay
/// registered because migrations are immutable. The core reads and writes no rows: an edition that downloads LoRAs keeps
/// their provenance here through ``LibraryStore/writeDatabase(_:)`` (D69). The table cascades with `lora`.
extension LibraryStore {
    /// Creates the `lora_source` table (migration `v5-lora-source`). Its row is keyed by `lora_id` and cascades with the LoRA.
    static func createLoRASourceTable(_ db: Database) throws {
        try db.create(table: "lora_source") { t in
            t.primaryKey("lora_id", .text).notNull().references("lora", onDelete: .cascade)
            t.column("civitai_model_id", .integer).notNull()
            t.column("civitai_version_id", .integer).notNull()
            t.column("page_url", .text).notNull()
            t.column("license_flags", .text).notNull()
            t.column("accepted_at", .datetime).notNull()
            t.column("preview_relative_path", .text)
            t.column("preview_nsfw_level", .integer)
            t.column("example_prompts", .text).notNull()
        }
    }

    /// Migration `v9-lora-source-kind`: rebuilds `lora_source` so a row can name a Hugging Face origin (R19, KTD6, D47).
    /// SQLite cannot drop the NOT NULL on the Civitai ids with `ALTER TABLE`, so the table is created anew, the existing
    /// Civitai rows are copied with `source_kind = 'civitai'`, and the old table is dropped and replaced. The `lora_id`
    /// cascade delete is kept. `v5-lora-source` is not edited.
    static func migrateLoRASourceKind(_ db: Database) throws {
        try db.create(table: "lora_source_v9") { t in
            t.primaryKey("lora_id", .text).notNull().references("lora", onDelete: .cascade)
            t.column("source_kind", .text).notNull().defaults(to: "civitai")
            t.column("civitai_model_id", .integer)
            t.column("civitai_version_id", .integer)
            t.column("hf_repo", .text)
            t.column("hf_revision", .text)
            t.column("hf_file", .text)
            t.column("page_url", .text).notNull()
            t.column("license_flags", .text).notNull()
            t.column("license_text", .text)
            t.column("accepted_at", .datetime).notNull()
            t.column("preview_relative_path", .text)
            t.column("preview_nsfw_level", .integer)
            t.column("example_prompts", .text).notNull()
        }
        try db.execute(
            sql: """
                INSERT INTO lora_source_v9 (lora_id, source_kind, civitai_model_id, civitai_version_id, page_url,
                    license_flags, accepted_at, preview_relative_path, preview_nsfw_level, example_prompts)
                SELECT lora_id, 'civitai', civitai_model_id, civitai_version_id, page_url, license_flags, accepted_at,
                    preview_relative_path, preview_nsfw_level, example_prompts
                FROM lora_source
                """)
        try db.execute(sql: "DROP TABLE lora_source")
        try db.execute(sql: "ALTER TABLE lora_source_v9 RENAME TO lora_source")
    }

}
