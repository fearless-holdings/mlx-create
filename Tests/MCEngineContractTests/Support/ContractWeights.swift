import Foundation

/// A Weights directory that can still be extended: real folders wherever the engine expects them, one symlink per model
/// folder. Nothing here is written into `MLXC_CONTRACT_MODEL_DIR`.
struct MirroredWeights {
    let weights: URL
    let firstModelFolder: URL
}

func mirroredWeights(from source: URL, at weights: URL) throws -> MirroredWeights {
    try FileManager.default.createDirectory(at: weights, withIntermediateDirectories: true)
    guard let first = try mirrorModelFolders(from: source, into: weights) else {
        throw ContractHarnessError.missing("a model folder under \(source.path)")
    }
    return MirroredWeights(weights: weights, firstModelFolder: first)
}

/// Mirrors every directory of `source` into `destination`: a folder holding model files becomes a symlink to its
/// resolved real folder, every other directory is recreated so a model folder can be added beside it. Symlinked model
/// folders — `MLXC_CONTRACT_MODEL_DIR` is usually exactly that — and real ones are both followed. Returns the first
/// model folder mirrored.
func mirrorModelFolders(from source: URL, into destination: URL, depth: Int = 0) throws -> URL? {
    let fm = FileManager.default
    var first: URL?
    for child in try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
        // The layout is `<org>/<name>`: the org level is a real or symlinked directory, the model folder itself is a
        // directory that holds the model files whenever it is a symlink or not.
        let resolved = child.resolvingSymlinksInPath()
        guard isContractDirectory(resolved) else { continue }
        let mirror = destination.appending(path: child.lastPathComponent)
        if isContractModelFolder(resolved) {
            try fm.createSymbolicLink(at: mirror, withDestinationURL: resolved)
            if first == nil { first = mirror }
        } else if depth < 2 {
            try fm.createDirectory(at: mirror, withIntermediateDirectories: true)
            if let nested = try mirrorModelFolders(from: resolved, into: mirror, depth: depth + 1), first == nil {
                first = nested
            }
        }
    }
    return first
}

/// Whether the path is a directory, following symlinks: a symlinked model folder counts, a broken link does not.
func isContractDirectory(_ url: URL) -> Bool {
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return false }
    return isDirectory.boolValue
}

/// A folder the engine loads as a model: a config, index or weight file sits directly inside it. Pass a resolved URL.
func isContractModelFolder(_ folder: URL) -> Bool {
    let fm = FileManager.default
    if fm.fileExists(atPath: folder.appending(path: "config.json").path) { return true }
    if fm.fileExists(atPath: folder.appending(path: "model_index.json").path) { return true }
    let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
    return names.contains { $0.hasSuffix(".safetensors") }
}
