import Foundation

/// The words user-facing copy uses for LoRAs (D69). The core says "LoRA"; an edition may substitute its own words.
/// Every layer that writes LoRA copy (engine errors, job failures, library errors, the app) takes one, so no message
/// hard-codes the word. The fields are whole phrases, so an edition never has to fix capitals or articles after the fact.
public struct LoRATerms: Sendable, Equatable {
    /// One, mid-sentence: "LoRA".
    public var one: String
    /// Several, mid-sentence: "LoRAs".
    public var many: String
    /// One, at the start of a sentence or in a title: "LoRA".
    public var titleOne: String
    /// Several, at the start of a sentence or in a title: "LoRAs".
    public var titleMany: String
    /// Where the files live, mid-sentence: "the LoRAs folder".
    public var place: String
    /// What brings back a missing file, as the start of a sentence: "Put its file back".
    public var restoreAdvice: String

    public init(one: String, many: String, titleOne: String, titleMany: String, place: String, restoreAdvice: String) {
        self.one = one
        self.many = many
        self.titleOne = titleOne
        self.titleMany = titleMany
        self.place = place
        self.restoreAdvice = restoreAdvice
    }

    /// The core's words.
    public static let standard = LoRATerms(
        one: "LoRA", many: "LoRAs", titleOne: "LoRA", titleMany: "LoRAs", place: "the LoRAs folder",
        restoreAdvice: "Put its file back")
}

/// An error whose user-facing text names LoRAs (D69). `AppModel.message(for:)` words any such error with the edition's
/// terms, so an edition's own errors read the same way as the core's.
public protocol LoRAWordedError: Error {
    /// The plain reason, naming LoRAs with `terms`.
    func message(_ terms: LoRATerms) -> String
}
