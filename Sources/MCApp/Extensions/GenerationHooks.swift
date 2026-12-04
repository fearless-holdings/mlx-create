import MCGeneration
import MCLibrary
import SwiftUI

/// What an edition adds to generation beyond one image per job (D69). Every member defaults to absent, which is the core
/// edition: one image per job, Random and Fixed seeds, no idle work, no estimates, no grouped gallery runs.
@MainActor
public struct GenerationHooks {
    /// The executor's plan (images per job, seeds), idle work and render observer. `AppModel.start()` installs it before
    /// the queue first drains.
    public var executor = ExecutorHooks()
    /// Queues a composer or Chat request in place of the core's one-image enqueue. The edition builds the job's request
    /// with ``GenerationComposer/request(for:)`` and writes it with `LibraryStore.enqueueJob`.
    public var queueJob: (@MainActor (QueueJobRequest) async throws -> Job)?
    /// Controls the composer shows above Generate, for example an image-count control.
    public var composerAccessory: (@MainActor () -> AnyView)?
    /// Seed choices offered after Random and Fixed. A choice reads ``AppModel/seedText`` when it uses the seed field.
    public var extraSeedChoices: [SeedChoiceOption] = []
    /// The text before the ⌘↩ hint under Generate, for example a time estimate. Re-read when the composer's inputs or
    /// ``AppModel/estimateRevision`` change.
    public var composerEstimate: (@MainActor () async -> String?)?
    /// The seconds one image of a running job should take. Asked once per run; the pending tile's ring and time left
    /// follow it. Absent: the tile shows step progress only.
    public var runningEstimate: (@MainActor (Job) async -> Double?)?
    /// A short label beside a model in the model chip's list, for example its time per image.
    public var modelEstimate: (@MainActor (_ modelID: String) -> String?)?
    /// What the queue header says while the executor's idle work runs. Absent: nothing changes.
    public var maintenanceStatus: String?
    /// The longer sentence Chat's status line shows while the idle work runs. Absent: Chat shows ``maintenanceStatus``.
    public var maintenanceDetail: String?
    /// Splits one gallery day into runs, each optionally under a header. Absent: every image stands alone in one flow.
    public var galleryGrouping: (@MainActor (GalleryDay) -> [GalleryRunSpec])?
    /// Caps the Chat result strip's thumbnails and supplies the chip after them. Absent: the strip shows every image.
    public var resultStripOverflow: ResultStripOverflow?
    /// The secondary line of a queue strip cell that is not showing a step bar. Absent: nothing.
    public var queueJobDetail: (@MainActor (JobItem) -> String?)?
    /// Called when a Chat job's first image lands and would open large by itself (D63). Return true to keep the large
    /// view closed because the edition handled the landing, for example by scrolling the grid to a group of images.
    public var handlesLanding: (@MainActor (_ jobID: UUID, _ plannedImages: Int) -> Bool)?
    /// The most pictures Chat's agent may queue for one request, within the agent's own ceiling of four. The core makes
    /// one; the agent's reply then carries ``ChatCopy/onePicturePerRequest``.
    public var agentImageLimit = 1

    public init() {}
}

/// One request the composer or Chat is about to queue (D69).
public struct QueueJobRequest {
    public enum Origin: Equatable, Sendable {
        /// The composer's Generate. The edition reads its own composer state (for example an image count) and
        /// ``AppModel/seedChoice``.
        case composer
        /// A Chat turn. `images` is the agent's count after ``GenerationHooks/agentImageLimit``.
        case chat(images: Int)
    }

    public var draft: GenerationDraft
    public var collectionID: UUID
    public var origin: Origin

    public init(draft: GenerationDraft, collectionID: UUID, origin: Origin) {
        self.draft = draft
        self.collectionID = collectionID
        self.origin = origin
    }
}

/// A seed choice an edition adds to the composer's Random and Fixed (D69).
public struct SeedChoiceOption: Identifiable {
    public var id: String
    /// The segment's title.
    public var title: String
    /// The seed field's label; nil hides the field.
    public var fieldLabel: String?
    /// The "More options" summary for the field's trimmed text.
    public var summary: @MainActor (_ seedText: String) -> String

    public init(id: String, title: String, fieldLabel: String?, summary: @escaping @MainActor (String) -> String) {
        self.id = id
        self.title = title
        self.fieldLabel = fieldLabel
        self.summary = summary
    }
}

/// One gallery day handed to ``GenerationHooks/galleryGrouping`` (D69).
public struct GalleryDay: Sendable, Equatable {
    /// In display order. On Today, Chat mode's pending tiles come first in run order, then the saved images newest first.
    public var entries: [GalleryEntry]
    public var isToday: Bool
    /// The prompt and planned image count of each job a pending tile belongs to.
    public var jobs: [UUID: GalleryJobInfo]

    public init(entries: [GalleryEntry], isToday: Bool, jobs: [UUID: GalleryJobInfo]) {
        self.entries = entries
        self.isToday = isToday
        self.jobs = jobs
    }
}

public struct GalleryEntry: Sendable, Equatable {
    public var id: UUID
    public var jobID: UUID?
    public var isPending: Bool
    /// The saved image's prompt; empty for a pending tile (see ``GalleryDay/jobs``).
    public var prompt: String

    public init(id: UUID, jobID: UUID?, isPending: Bool, prompt: String) {
        self.id = id
        self.jobID = jobID
        self.isPending = isPending
        self.prompt = prompt
    }
}

public struct GalleryJobInfo: Sendable, Equatable {
    public var prompt: String
    public var plannedImages: Int

    public init(prompt: String, plannedImages: Int) {
        self.prompt = prompt
        self.plannedImages = plannedImages
    }
}

/// One run of a gallery day: the entry ids it holds, in order, and its header. Entries no run names are appended to a
/// final headerless run, and unknown ids are ignored.
public struct GalleryRunSpec: Sendable, Equatable {
    public var header: GalleryGroupHeader?
    public var ids: [UUID]

    public init(header: GalleryGroupHeader?, ids: [UUID]) {
        self.header = header
        self.ids = ids
    }
}

/// A run's heading: the job's prompt on one line and a count in secondary.
public struct GalleryGroupHeader: Equatable, Sendable {
    public var jobID: UUID
    public var prompt: String
    public var count: Int

    public init(jobID: UUID, prompt: String, count: Int) {
        self.jobID = jobID
        self.prompt = prompt
        self.count = count
    }
}

/// How the Chat result strip ends when a job made more images than it shows (D69).
public struct ResultStripOverflow {
    /// How many thumbnails the strip shows before the chip.
    public var visibleCount: Int
    /// The chip after them. `openFirstHidden` opens the first hidden image large, as a thumbnail click does.
    public var chip: @MainActor (_ hidden: [LibraryImage], _ openFirstHidden: @escaping @MainActor () -> Void) -> AnyView

    public init(
        visibleCount: Int,
        chip: @escaping @MainActor (_ hidden: [LibraryImage], _ openFirstHidden: @escaping @MainActor () -> Void) -> AnyView
    ) {
        self.visibleCount = visibleCount
        self.chip = chip
    }
}
