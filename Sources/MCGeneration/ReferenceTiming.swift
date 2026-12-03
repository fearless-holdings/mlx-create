import Foundation

/// A reviewed render time for one model at one size and step count, which the calibration baseline scales (KTD8, D48).
/// Plain data: an edition supplies it per model (D69); the core has none.
public struct ReferenceTiming: Sendable, Codable, Equatable {
    public let width: Int
    public let height: Int
    public let steps: Int
    public let seconds: Double

    public init(width: Int, height: Int, steps: Int, seconds: Double) {
        self.width = width
        self.height = height
        self.steps = steps
        self.seconds = seconds
    }
}
