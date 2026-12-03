import Testing

@testable import MCGeneration

/// Deterministic generator so the random-policy draws are reproducible.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite("SeedPolicy")
struct SeedPolicyTests {
    @Test func randomDrawsVaryAcrossGenerations() {
        var rng = SplitMix64(state: 7)
        let policy = SeedPolicy.random
        let draws = (0..<32).map { _ in policy.seed(using: &rng) }
        #expect(Set(draws).count > 1)
    }

    @Test func fixedIgnoresTheGenerator() {
        var rng = SplitMix64(state: 1)
        let policy = SeedPolicy.fixed(12345)
        #expect(policy.seed(using: &rng) == 12345)
        #expect(policy.seed(using: &rng) == 12345)
    }

    @Test func encodingRoundTrips() {
        for policy in [SeedPolicy.random, .fixed(0), .fixed(UInt32.max)] {
            #expect(SeedPolicy(encoded: policy.encoded) == policy)
        }
    }

    @Test func invalidTextDecodesToNil() {
        #expect(SeedPolicy(encoded: "") == nil)
        #expect(SeedPolicy(encoded: "bogus") == nil)
        #expect(SeedPolicy(encoded: "fixed:") == nil)
        #expect(SeedPolicy(encoded: "fixed:abc") == nil)
        #expect(SeedPolicy(encoded: "fixed:4294967296") == nil)
    }

    /// D69: the multi-image policy is not a core policy; only its base stays readable for old single-image rows.
    @Test func anIncrementRowIsNotACorePolicyButKeepsItsBase() {
        #expect(SeedPolicy(encoded: "increment:42") == nil)
        #expect(SeedPolicy.legacyIncrementBase("increment:42") == 42)
        #expect(SeedPolicy.legacyIncrementBase("increment:-1") == nil)
        #expect(SeedPolicy.legacyIncrementBase("fixed:42") == nil)
    }
}
