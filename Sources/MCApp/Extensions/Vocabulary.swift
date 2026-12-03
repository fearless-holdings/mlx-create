import Foundation
import MCEngine

/// The user-facing words an edition uses for its concepts (D69). The core says "LoRA"/"LoRAs".
///
/// The app reads them through ``AppModel/loraTerms``; the lower layers that write LoRA copy (engine errors, job
/// failures, library errors) take the same ``LoRATerms`` value, which the app hands them at start.
public struct Vocabulary: Sendable, Equatable {
    /// How LoRAs are named in every message, label, title and accessibility label.
    public var lora: LoRATerms

    public init(lora: LoRATerms) {
        self.lora = lora
    }

    public static let standard = Vocabulary(lora: .standard)
}
