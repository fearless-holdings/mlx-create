import Foundation

/// The user-facing words an edition uses for its concepts (D69). The core says "LoRA".
public struct Vocabulary: Sendable, Equatable {
    public var lora: String
    public var loras: String

    public init(lora: String, loras: String) {
        self.lora = lora
        self.loras = loras
    }

    public static let standard = Vocabulary(lora: "LoRA", loras: "LoRAs")
}
