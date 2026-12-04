import Foundation
import GRDB
import MCEngine
import MCFamilies

/// How the store treats the LoRAs folder (D69). The core scans `Models/LoRAs/` and lists every file that fits; an edition
/// that keeps its own import-only records turns the scan off and hides the rows an earlier scan created.
public struct LoRAFolderOptions: Sendable, Equatable {
    /// Whether ``LibraryStore/scanLoRAFolder(registry:)`` registers the `.safetensors` files it finds and removes its
    /// rows whose file is gone. Off, the scan does nothing.
    public var scansFolder: Bool
    /// Whether rows the scan created (`origin = 'scan'`) are user-facing. Off, every listing and lookup leaves them out,
    /// as it does the D67 hidden rows.
    public var listsScannedLoRAs: Bool

    public init(scansFolder: Bool, listsScannedLoRAs: Bool) {
        self.scansFolder = scansFolder
        self.listsScannedLoRAs = listsScannedLoRAs
    }

    /// The core: scan the folder and list what it finds.
    public static let standard = LoRAFolderOptions(scansFolder: true, listsScannedLoRAs: true)
}

/// A `.safetensors` file under `Models/LoRAs/` the folder scan did not list, and why (D69).
public struct LoRAUnlistedFile: Sendable, Equatable, Identifiable {
    public enum Reason: Sendable, Equatable {
        /// The header could not be read, or it fits no family or several.
        case refused(LoRAImportError)
        /// The library already records the same content. `listedAs` is the user-facing name, or nil when the row that
        /// holds it is not user-facing.
        case duplicate(listedAs: String?)
        /// The file could not be read in full to hash it.
        case unreadable(reason: String)
    }

    /// Relative to the Models root, as `lora.relative_path` is: `LoRAs/…`.
    public var relativePath: String
    public var reason: Reason

    public var id: String { relativePath }

    /// The file's name, for display.
    public var fileName: String {
        String(relativePath.split(separator: "/").last ?? Substring(relativePath))
    }

    public init(relativePath: String, reason: Reason) {
        self.relativePath = relativePath
        self.reason = reason
    }

    /// The plain reason, naming LoRAs with `terms`.
    public func message(_ terms: LoRATerms) -> String {
        switch reason {
        case .refused(let error): error.message(terms)
        case .duplicate(let name?): "The same file as “\(name)”, which is already listed."
        case .duplicate(nil): "The library already holds this file."
        case .unreadable(let reason): "The file could not be read: \(reason)"
        }
    }
}

/// What one folder scan changed (D69).
public struct LoRAScanResult: Sendable, Equatable {
    /// Rows the scan created, by path.
    public var added: [LoRARecord] = []
    /// Ids of scan rows whose file was gone or had changed, now removed.
    public var removedIDs: [String] = []
    /// Files found but not listed, by path. Recomputed on every scan, so it is the current state, not a history.
    public var unlisted: [LoRAUnlistedFile] = []

    public init(added: [LoRARecord] = [], removedIDs: [String] = [], unlisted: [LoRAUnlistedFile] = []) {
        self.added = added
        self.removedIDs = removedIDs
        self.unlisted = unlisted
    }
}

/// A local file's identity and change metadata. The encoded form is opaque outside `MCLibrary`; device, inode, size and
/// the two POSIX change times together distinguish replacement and in-place writes without reading the file again.
struct LoRAFileRevision: Sendable, Equatable {
    let encoded: String

    static func read(at url: URL) -> LoRAFileRevision? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        let fields: [Any] = [
            info.st_dev, info.st_ino, info.st_size,
            info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec,
            info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec,
        ]
        return LoRAFileRevision(encoded: fields.map { String(describing: $0) }.joined(separator: ":"))
    }
}

/// A hash the scan computed, valid while the file keeps its revision.
struct LoRAScanHash: Sendable, Equatable {
    let revision: String
    let sha256: String
}

/// One row as the scan sees it.
private struct LoRAScanRow: Sendable {
    let id: String
    let relativePath: String
    let sha256: String
    let fileRevision: String?
    let isScanned: Bool
}

/// A file the scan found that may become a row.
private struct LoRAScanCandidate: Sendable {
    let relativePath: String
    let name: String
    let sha256: String
    let sizeBytes: Int64
    let family: String
    let variant: String?
    let fileRevision: String
    /// The scan row already naming this path when the file's revision no longer matches it.
    let replacedRow: LoRAScanRow?
}

/// What the off-actor pass over the folder found.
private struct LoRAScanFindings: Sendable {
    var candidates: [LoRAScanCandidate] = []
    var unlisted: [LoRAUnlistedFile] = []
    /// Scan rows to remove: their file is gone, or its revision no longer matches the row.
    var staleRowIDs: [String] = []
    var hashes: [String: LoRAScanHash] = [:]
}

/// The LoRAs-folder scan (D69): the community edition's only way in. Files are found, never copied or moved.
extension LibraryStore {
    /// Sets how the LoRAs folder is treated. Call it before the first scan or listing.
    public func setLoRAFolderOptions(_ options: LoRAFolderOptions) {
        loraFolderOptions = options
    }

    /// Registers the `.safetensors` files under `Models/LoRAs/` (any depth) that no row names yet, and removes the scan's
    /// own rows whose file is gone (D69). A file is read by header and classified against `registry`; one that fits no
    /// family or several is not listed, and comes back in ``LoRAScanResult/unlisted`` with the reason. Content the
    /// library already records is not listed again: the existing row wins, and a hidden row stays hidden. A new row is
    /// named after its file, without the extension (with ` 2`, ` 3`… on a clash), keeps the file's path verbatim, has
    /// no trigger words, and has `origin = 'scan'`. Hidden files, `.partial` files, links and anything but a regular
    /// `.safetensors` file are skipped. Overlapping calls share one scan. With the scan off this returns an empty result.
    public func scanLoRAFolder(registry: FamilyRegistry) async throws -> LoRAScanResult {
        guard loraFolderOptions.scansFolder else { return LoRAScanResult() }
        if let running = loraScanTask { return try await running.value }
        let task = Task { try await self.runLoRAScan(registry: registry) }
        loraScanTask = task
        defer { loraScanTask = nil }
        return try await task.value
    }

    private func runLoRAScan(registry: FamilyRegistry) async throws -> LoRAScanResult {
        let rows = try await dbQueue.read { (db: Database) throws -> [LoRAScanRow] in
            try Row.fetchAll(db, sql: "SELECT id, relative_path, sha256, file_revision, origin FROM lora").map { row in
                LoRAScanRow(
                    id: row["id"], relativePath: row["relative_path"], sha256: row["sha256"],
                    fileRevision: row["file_revision"], isScanned: (row["origin"] as String?) == LoRARecord.scanOrigin)
            }
        }
        let root = paths.loraRoot
        let cache = loraScanHashes
        // Reading headers and hashing run off the actor, so a large new file never holds up the library.
        let findings = try await Task.detached(priority: .utility) {
            try Self.findLoRAFiles(root: root, rows: rows, registry: registry, cache: cache)
        }.value
        loraScanHashes = findings.hashes
        // Nothing new and nothing gone, the common case on every refresh: no write.
        guard !findings.candidates.isEmpty || !findings.staleRowIDs.isEmpty else {
            return LoRAScanResult(unlisted: findings.unlisted.sorted { $0.relativePath < $1.relativePath })
        }

        let visible = userLoRAFilter
        let result = try await dbQueue.write { (db: Database) throws -> LoRAScanResult in
            var result = LoRAScanResult()
            // A metadata-only change to the same bytes refreshes the row in place, so library state and jobs keep its id.
            var refreshedRowIDs: Set<String> = []
            for candidate in findings.candidates {
                guard let replaced = candidate.replacedRow, replaced.sha256 == candidate.sha256 else { continue }
                try db.execute(
                    sql: "UPDATE lora SET file_revision = ? WHERE id = ? AND origin = ? AND sha256 = ?",
                    arguments: [candidate.fileRevision, replaced.id, LoRARecord.scanOrigin, candidate.sha256])
                if db.changesCount > 0 { refreshedRowIDs.insert(replaced.id) }
            }
            for id in findings.staleRowIDs where !refreshedRowIDs.contains(id) {
                try db.execute(sql: "DELETE FROM lora WHERE id = ? AND origin = ?", arguments: [id, LoRARecord.scanOrigin])
                if db.changesCount > 0 { result.removedIDs.append(id) }
            }
            var taken = try Set(String.fetchAll(db, sql: "SELECT name FROM lora WHERE \(visible)"))
            for candidate in findings.candidates {
                if let replaced = candidate.replacedRow, refreshedRowIDs.contains(replaced.id) { continue }
                // Re-checked inside the write: an import may have committed this path or this content since the read.
                guard try LoRARecord.filter(Column("relative_path") == candidate.relativePath).fetchCount(db) == 0 else {
                    continue
                }
                if let existing = try LoRARecord.filter(Column("sha256") == candidate.sha256).fetchOne(db) {
                    let isVisible =
                        try LoRARecord.filter(key: existing.id).filter(sql: visible).fetchCount(db) > 0
                    result.unlisted.append(
                        LoRAUnlistedFile(
                            relativePath: candidate.relativePath, reason: .duplicate(listedAs: isVisible ? existing.name : nil)))
                    continue
                }
                let record = LoRARecord(
                    id: UUID().uuidString, name: Self.uniqueName(base: candidate.name, taken: taken), family: candidate.family,
                    sha256: candidate.sha256, relativePath: candidate.relativePath, sizeBytes: candidate.sizeBytes,
                    triggerWords: [], notes: nil, createdAt: Date(), variant: candidate.variant, origin: LoRARecord.scanOrigin,
                    fileRevision: candidate.fileRevision)
                try record.insert(db)
                taken.insert(record.name)
                // The stored row: GRDB keeps dates to the millisecond, so the in-memory value can differ.
                result.added.append(try LoRARecord.fetchOne(db, key: record.id) ?? record)
            }
            return result
        }
        var complete = result
        complete.unlisted = (findings.unlisted + result.unlisted).sorted { $0.relativePath < $1.relativePath }
        return complete
    }

    /// Walks `root` and sorts what it finds into new candidates, unlisted files and stale scan rows. Runs off the actor.
    private static func findLoRAFiles(
        root: URL, rows: [LoRAScanRow], registry: FamilyRegistry, cache: [String: LoRAScanHash]
    ) throws -> LoRAScanFindings {
        var findings = LoRAScanFindings()
        let byPath = Dictionary(rows.map { ($0.relativePath, $0) }, uniquingKeysWith: { first, _ in first })
        var present: Set<String> = []
        let fm = FileManager.default
        // `enumerator(atPath:)` yields paths relative to the root, so the result does not depend on how /var and
        // /private/var resolve.
        if let enumerator = fm.enumerator(atPath: root.path) {
            for case let name as String in enumerator {
                try Task.checkCancellation()
                let leaf = (name as NSString).lastPathComponent
                let url = root.appending(path: name)
                let values = try? url.resourceValues(forKeys: [
                    .isRegularFileKey, .isDirectoryKey, .fileSizeKey,
                ])
                if leaf.hasPrefix(".") {
                    if values?.isDirectory == true { enumerator.skipDescendants() }
                    continue
                }
                guard values?.isRegularFile == true, (leaf as NSString).pathExtension.lowercased() == "safetensors" else { continue }
                let relativePath = "LoRAs/" + name
                guard LibraryPaths.isValidLoRARelativePath(relativePath) else { continue }
                let size = Int64(values?.fileSize ?? 0)
                guard let revision = LoRAFileRevision.read(at: url) else { continue }
                present.insert(relativePath)
                var replacedRow: LoRAScanRow?
                if let row = byPath[relativePath] {
                    guard row.isScanned else { continue }
                    if row.fileRevision == revision.encoded {
                        findings.hashes[relativePath] = LoRAScanHash(revision: revision.encoded, sha256: row.sha256)
                        continue
                    }
                    findings.staleRowIDs.append(row.id)
                    replacedRow = row
                }
                let header: SafetensorsHeader
                do {
                    header = try SafetensorsHeader.read(from: url)
                } catch let error as SafetensorsError {
                    findings.unlisted.append(LoRAUnlistedFile(relativePath: relativePath, reason: .refused(.safetensors(error))))
                    continue
                }
                let family: String
                let variant: String?
                switch registry.classifyLoRA(tensors: header.shapes) {
                case .family(let id, let matched):
                    family = id
                    variant = matched
                case .unmatched(let names):
                    findings.unlisted.append(
                        LoRAUnlistedFile(relativePath: relativePath, reason: .refused(.unmatched(supportedFamilyNames: names))))
                    continue
                case .ambiguous(let ids):
                    findings.unlisted.append(LoRAUnlistedFile(relativePath: relativePath, reason: .refused(.ambiguous(familyIDs: ids))))
                    continue
                }
                let sha: String
                if let known = cache[relativePath], known.revision == revision.encoded {
                    sha = known.sha256
                } else {
                    do {
                        sha = try Sha256File.hex(of: url)
                    } catch {
                        findings.unlisted.append(
                            LoRAUnlistedFile(relativePath: relativePath, reason: .unreadable(reason: error.localizedDescription)))
                        continue
                    }
                }
                guard LoRAFileRevision.read(at: url) == revision else {
                    findings.unlisted.append(
                        LoRAUnlistedFile(relativePath: relativePath, reason: .unreadable(reason: "the file changed while it was read")))
                    continue
                }
                findings.hashes[relativePath] = LoRAScanHash(revision: revision.encoded, sha256: sha)
                findings.candidates.append(
                    LoRAScanCandidate(
                        relativePath: relativePath, name: Self.scanName(fileName: leaf), sha256: sha, sizeBytes: size,
                        family: family, variant: variant, fileRevision: revision.encoded, replacedRow: replacedRow))
            }
        }
        for row in rows where row.isScanned && !present.contains(row.relativePath) {
            findings.staleRowIDs.append(row.id)
        }
        findings.candidates.sort { $0.relativePath < $1.relativePath }
        return findings
    }

    /// The display name of a scanned file: its name without the extension, or the whole name when nothing else is left.
    static func scanName(fileName: String) -> String {
        let base = (fileName as NSString).deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty ? fileName : base
    }
}
