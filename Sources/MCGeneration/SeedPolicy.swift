import Foundation

/// How a job's image gets its seed (R2, KTD2, D69). Every engine request carries an explicit seed in `0..<2^32`; the
/// engine's own default (42) is never relied on. The core knows two policies; an edition that makes several images per
/// job encodes its own in `job.seed_policy` and decodes it in its ``JobPlan``.
public enum SeedPolicy: Sendable, Equatable {
    /// A new random seed for every generation.
    case random
    /// The same seed for every generation.
    case fixed(UInt32)

    /// Stable text stored in `job.seed_policy`.
    public var encoded: String {
        switch self {
        case .random: "random"
        case .fixed(let seed): "fixed:\(seed)"
        }
    }

    /// Decodes `random` and `fixed:N`. Anything else, `increment:N` included, is nil.
    public init?(encoded: String) {
        if encoded == "random" {
            self = .random
            return
        }
        let parts = encoded.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0] == "fixed", let value = UInt32(parts[1]) else { return nil }
        self = .fixed(value)
    }

    /// The base seed of an `increment:N` row, the multi-image policy the core wrote before D69. Nil for anything else.
    public static func legacyIncrementBase(_ encoded: String) -> UInt32? {
        let parts = encoded.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0] == "increment" else { return nil }
        return UInt32(parts[1])
    }

    /// The seed for the next generation.
    public func seed(using generator: inout some RandomNumberGenerator) -> UInt32 {
        switch self {
        case .random: UInt32.random(in: .min ... .max, using: &generator)
        case .fixed(let seed): seed
        }
    }
}
