import Foundation
import MCEngine
import MCFamilies

/// One row of the generation panel's LoRA stack, derived from the stack state, the library and the selected model (R9-R13).
public struct LoRAStackRow: Identifiable, Equatable, Sendable {
    /// The `lora` table id, so one row per LoRA.
    public var id: String
    public var name: String
    public var sha256: String
    public var familyID: String
    /// The LoRA's family display name, e.g. "FLUX.2 klein".
    public var familyName: String
    public var weight: Double
    public var isEnabled: Bool
    /// Whether this row's slider spans the engine's -20...20 instead of -2...2.
    public var wideRange: Bool
    public var triggerWords: [String]
    public var fit: LoRAFit
    /// An enabled LoRA with trigger words, none of which the prompt contains.
    public var missingTriggerHint: Bool
    /// Enabled, fitting and at a non-zero weight: the row goes into the next job.
    public var isUsed: Bool

    public init(
        id: String, name: String, sha256: String, familyID: String, familyName: String, weight: Double,
        isEnabled: Bool, wideRange: Bool, triggerWords: [String], fit: LoRAFit, missingTriggerHint: Bool, isUsed: Bool
    ) {
        self.id = id
        self.name = name
        self.sha256 = sha256
        self.familyID = familyID
        self.familyName = familyName
        self.weight = weight
        self.isEnabled = isEnabled
        self.wideRange = wideRange
        self.triggerWords = triggerWords
        self.fit = fit
        self.missingTriggerHint = missingTriggerHint
        self.isUsed = isUsed
    }
}

/// Whether a LoRA can be used with the selected model.
public enum LoRAFit: Equatable, Sendable {
    /// The LoRA's family is the selected model's family.
    case fits
    /// The selected model is from another family; `selectedModelName` is its display name.
    case doesNotFit(selectedModelName: String)
    /// The LoRA's family has no installed model, so the user must install one first.
    case needsModelInstalled(familyName: String)
    /// The selected model's family accepts no LoRAs at all.
    case modelTakesNoLoRAs
    /// The LoRA's file is gone from the library folder. No model switch makes it usable, so this outranks the fit (R17).
    case fileMissing

    /// The plain reason a greyed row shows, naming LoRAs with `terms`, or nil when the LoRA fits.
    public func reason(_ terms: LoRATerms) -> String? {
        switch self {
        case .fits: nil
        case .doesNotFit(let name): "doesn't fit \(name)"
        case .needsModelInstalled(let familyName): "needs \(familyName) installed"
        case .modelTakesNoLoRAs: "this model takes no \(terms.many)"
        case .fileMissing: "file missing from \(terms.place): \(terms.midSentenceRestoreAdvice) or remove it"
        }
    }
}

extension LoRATerms {
    /// ``restoreAdvice`` moved into the middle of a sentence. The vocabulary stores sentence-start casing.
    fileprivate var midSentenceRestoreAdvice: String {
        restoreAdvice.prefix(1).lowercased() + String(restoreAdvice.dropFirst())
    }
}

/// One LoRA in the library, as the library sheet lists it.
public struct LoRALibraryItem: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var familyName: String
    public var familyID: String
    public var sizeBytes: Int64
    public var triggerWords: [String]
    public var notes: String?
    /// The file is gone from disk, so the LoRA cannot be used until the file is back.
    public var fileMissing: Bool
    /// The LoRA fits the selected model.
    public var fitsSelectedModel: Bool
    public var inStack: Bool
    /// Where the file is, relative to the Models root: `LoRAs/…`.
    public var relativePath: String
    /// Whether the LoRAs-folder scan created the entry (D69), rather than an import.
    public var isScanned: Bool

    public init(
        id: String, name: String, familyName: String, familyID: String, sizeBytes: Int64, triggerWords: [String],
        notes: String?, fileMissing: Bool, fitsSelectedModel: Bool, inStack: Bool, relativePath: String = "",
        isScanned: Bool = false
    ) {
        self.id = id
        self.name = name
        self.familyName = familyName
        self.familyID = familyID
        self.sizeBytes = sizeBytes
        self.triggerWords = triggerWords
        self.notes = notes
        self.fileMissing = fileMissing
        self.fitsSelectedModel = fitsSelectedModel
        self.inStack = inStack
        self.relativePath = relativePath
        self.isScanned = isScanned
    }
}

/// One LoRA in the stack, in stack order. This is the only stored stack state: rows are derived from it.
struct LoRAStackSlot: Equatable, Sendable {
    let id: String
    var weight: Double
    var isEnabled: Bool
    var wideRange: Bool
}

extension LoRAStackSlot {
    /// An enabled slot at `weight`, on the wide range when the weight needs it, so a restored or shelf weight is never lost.
    init(id: String, requestedWeight weight: Double) {
        let wide = abs(weight) > LoRAStackRules.narrowRange.upperBound
        self.init(id: id, weight: LoRAStackRules.clamped(weight, wide: wide), isEnabled: true, wideRange: wide)
    }
}

/// Pure rules for the LoRA stack: weight ranges and fit (R10-R12). Trigger-word matching lives in `TriggerWordMatcher`.
enum LoRAStackRules {
    static let narrowRange: ClosedRange<Double> = -2...2
    static let wideRange: ClosedRange<Double> = -20...20

    static func range(wide: Bool) -> ClosedRange<Double> {
        wide ? wideRange : narrowRange
    }

    static func clamped(_ weight: Double, wide: Bool) -> Double {
        let bounds = range(wide: wide)
        return min(max(weight, bounds.lowerBound), bounds.upperBound)
    }

    /// The fit of a LoRA against the selected model's family and size variant. `selected` is nil when no selectable
    /// model is chosen, and a family that accepts no LoRAs gives `modelTakesNoLoRAs`. A missing variant never gates.
    static func fit(
        loraFamilyID: String, loraFamilyName: String, loraVariant: String?, selected: ModelFamily?, modelVariant: String?,
        installedFamilyIDs: Set<String>
    ) -> LoRAFit {
        guard let selected else {
            if !installedFamilyIDs.contains(loraFamilyID) {
                return .needsModelInstalled(familyName: loraFamilyName)
            }
            return .doesNotFit(selectedModelName: "the selected model")
        }
        guard selected.acceptsLoRAs else { return .modelTakesNoLoRAs }
        if selected.id == loraFamilyID {
            return variantFits(loraVariant: loraVariant, modelVariant: modelVariant)
                ? .fits : .doesNotFit(selectedModelName: selected.displayName)
        }
        if !installedFamilyIDs.contains(loraFamilyID) {
            return .needsModelInstalled(familyName: loraFamilyName)
        }
        return .doesNotFit(selectedModelName: selected.displayName)
    }

    /// Whether a LoRA of `loraVariant` fits a model of `modelVariant` (KTD6): a size named on both sides that differs
    /// does not fit, and a missing variant never gates. `fit` gates on family; callers that know a variant gate on
    /// this too (an edition's attach of a downloaded LoRA, the agent's model keys).
    static func variantFits(loraVariant: String?, modelVariant: String?) -> Bool {
        loraVariant == nil || modelVariant == nil || loraVariant == modelVariant
    }
}
