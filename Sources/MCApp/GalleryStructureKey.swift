import Foundation
import MCLibrary

/// The input that decides whether the gallery's section structure must be derived again (W3, D64). Progress,
/// selection and inset changes are deliberately absent: they reconfigure visible cells or the inset only.
extension GalleryCollection.Coordinator {
    struct PendingStructureKey: Equatable {
        var id: UUID
        var jobID: UUID
        var width: Int
        var height: Int
    }

    struct JobStructureKey: Equatable {
        var id: UUID
        var prompt: String
        var plannedImages: Int
    }

    struct StructureKey: Equatable {
        var images: [LibraryImage]
        var pending: [PendingStructureKey]
        var jobs: [JobStructureKey]
        var dayEpoch: Int
    }
}
