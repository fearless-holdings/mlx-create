import Foundation
import GRDB

/// The library database for an edition's own store extensions (D69): installed-model records, LoRA imports and their
/// provenance, licence records. Both run on the store's actor in one transaction, like the core's own reads and writes,
/// so an edition's `extension LibraryStore` methods stay serialized with them.
/// The closures are `@Sendable`, so a caller on another actor (the app is on the main actor) can pass one.
///
/// The schema is the core's: every table, including the ones only an edition writes (`installed_model`,
/// `lora_source`), is created by the core's migrations, which an edition never edits. User-facing LoRA queries apply
/// ``userLoRAFilter``.
extension LibraryStore {
    /// Runs `body` in a read transaction and returns its result.
    public func readDatabase<T>(_ body: @Sendable (Database) throws -> T) throws -> T {
        try dbQueue.read(body)
    }

    /// Runs `body` in a write transaction and returns its result. A throw rolls the transaction back.
    public func writeDatabase<T>(_ body: @Sendable (Database) throws -> T) throws -> T {
        try dbQueue.write(body)
    }
}
