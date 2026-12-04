import Foundation
import GRDB
import MCEngine
import MCFamilies

/// Why a LoRA file was refused or could not be imported (R3, KTD5).
public enum LoRAImportError: LoRAWordedError, LocalizedError, Sendable, Equatable {
    /// The header is unreadable, not safetensors, or truncated. The inner error says which.
    case safetensors(SafetensorsError)
    /// No family with a fingerprint matches. Lists the families that accept LoRAs, by display name.
    case unmatched(supportedFamilyNames: [String])
    /// Several families match, so none is chosen.
    case ambiguous(familyIDs: [String])
    /// Copying into the library failed. Nothing was left behind.
    case copyFailed(reason: String)

    public var errorDescription: String? { message(.standard) }

    /// The plain reason, naming LoRAs with `terms` (D69).
    public func message(_ terms: LoRATerms) -> String {
        switch self {
        case .safetensors(let error):
            error.errorDescription ?? error.localizedDescription
        case .unmatched(let names):
            names.isEmpty
                ? "This file doesn't match any installed model family, and no family accepts \(terms.many) yet."
                : "This file doesn't match a supported model. \(terms.titleMany) work with: \(names.joined(separator: ", "))."
        case .ambiguous(let ids):
            "This file matches more than one supported model (\(ids.joined(separator: ", "))), so it can't be used safely."
        case .copyFailed(let reason):
            "The \(terms.one) could not be copied into the library: \(reason)"
        }
    }
}

/// LoRA listing and paths (plan U3, KTD1, D34, D69). Import, rename, notes and delete are an edition's: it hosts them as
/// its own `LibraryStore` extensions over ``LibraryStore/readDatabase(_:)`` and ``LibraryStore/writeDatabase(_:)``.
extension LibraryStore {
    /// `base`, or `base 2`, `base 3`… when `base` is already taken. The scan and an edition's imports name rows this way.
    public static func uniqueName(base: String, taken: Set<String>) -> String {
        guard taken.contains(base) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    // MARK: Listing and paths

    /// The one D67 filter for rows written by current builds. Rows written by older builds with
    /// `always_on_scale` set stay in the database and on disk, but are never user-facing.
    public static let legacyHiddenLoRAFilter = "always_on_scale IS NULL"

    /// The SQL condition every user-facing LoRA query applies: the D67 filter, plus the folder scan's rows when the
    /// edition does not list them (D69, ``LoRAFolderOptions/listsScannedLoRAs``). An edition's own LoRA queries apply it too.
    public var userLoRAFilter: String {
        loraFolderOptions.listsScannedLoRAs
            ? Self.legacyHiddenLoRAFilter
            : "\(Self.legacyHiddenLoRAFilter) AND origin IS NOT '\(LoRARecord.scanOrigin)'"
    }

    /// Every user-visible LoRA row, by name. A row whose file is missing is still listed; check ``loraFileExists(_:)``.
    public func loras() throws -> [LoRARecord] {
        let visible = userLoRAFilter
        return try dbQueue.read { (db: Database) throws -> [LoRARecord] in
            try LoRARecord.filter(sql: visible).order(Column("name"), Column("id")).fetchAll(db)
        }
    }

    /// Whether the record's file is still on disk.
    public nonisolated func loraFileExists(_ record: LoRARecord) -> Bool {
        guard let file = paths.loraURL(relativePath: record.relativePath) else { return false }
        return FileManager.default.fileExists(atPath: file.path)
    }

    /// Whether the record's file is still the content `expectedSHA256` names. A row with a stored revision answers from
    /// that metadata alone while it matches; a changed revision is the only case that hashes the file, so an exact restore
    /// is accepted while a same-size replacement is refused. Rows written before revisions fall back to the byte count.
    public nonisolated func loraFileContentMatches(_ record: LoRARecord, sha256 expectedSHA256: String) async -> Bool {
        guard let file = paths.loraURL(relativePath: record.relativePath) else { return false }
        return await Task.detached(priority: .utility) {
            guard FileManager.default.fileExists(atPath: file.path) else { return false }
            let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value
            guard let encoded = record.fileRevision else { return size == record.sizeBytes }
            guard let before = LoRAFileRevision.read(at: file) else { return false }
            if before.encoded == encoded { return true }
            guard size == record.sizeBytes else { return false }
            guard let actual = try? Sha256File.hex(of: file), actual == expectedSHA256 else { return false }
            return LoRAFileRevision.read(at: file) == before
        }.value
    }

    /// The absolute file URL of a LoRA record. A record whose path is not a LoRA path resolves to the LoRA
    /// folder, so it never names a file outside it.
    public nonisolated func loraAbsoluteURL(of record: LoRARecord) -> URL {
        paths.loraURL(relativePath: record.relativePath) ?? paths.loraRoot
    }

    /// The user-visible `lora` row with this id, or nil when it was deleted or is a legacy hidden row (D67).
    public func loraRecord(id: String) throws -> LoRARecord? {
        let visible = userLoRAFilter
        return try dbQueue.read { (db: Database) throws -> LoRARecord? in
            try LoRARecord.filter(key: id).filter(sql: visible).fetchOne(db)
        }
    }

    /// The user-visible `lora` row with this SHA-256, or nil. Legacy hidden rows never match.
    public func loraRecord(sha256: String) throws -> LoRARecord? {
        let visible = userLoRAFilter
        return try dbQueue.read { (db: Database) throws -> LoRARecord? in
            try LoRARecord.filter(Column("sha256") == sha256).filter(sql: visible).fetchOne(db)
        }
    }

    /// The user-visible `lora` row with this exact path and SHA-256, or nil. A scan row recreated after a missing file
    /// returns can satisfy a job that froze the row's old id.
    public func loraRecord(relativePath: String, sha256: String) throws -> LoRARecord? {
        let visible = userLoRAFilter
        return try dbQueue.read { (db: Database) throws -> LoRARecord? in
            try LoRARecord
                .filter(Column("relative_path") == relativePath && Column("sha256") == sha256)
                .filter(sql: visible)
                .fetchOne(db)
        }
    }

    /// The user-visible `lora` row at this exact path, whatever its content.
    public func loraRecord(relativePath: String) throws -> LoRARecord? {
        let visible = userLoRAFilter
        return try dbQueue.read { (db: Database) throws -> LoRARecord? in
            try LoRARecord.filter(Column("relative_path") == relativePath).filter(sql: visible).fetchOne(db)
        }
    }

    /// Total bytes of every user-visible LoRA row.
    public func loraTotalBytes() throws -> Int64 {
        let visible = userLoRAFilter
        return try dbQueue.read { (db: Database) throws -> Int64 in
            try Int64.fetchOne(db, sql: "SELECT COALESCE(SUM(size_bytes), 0) FROM lora WHERE \(visible)") ?? 0
        }
    }
}
