import Foundation
import MCLibrary
import Testing

@testable import MCApp

/// The gallery's day sections (W3, D64) and the edition grouping seam (D69): derived in a fixed time zone so the tests
/// read the same calendar everywhere. The core shows every image on its own; request groups are an edition's.
@Suite struct GalleryStructureTests {
    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private static let now = Date(timeIntervalSince1970: 1_764_000_000)  // a Thursday

    private func image(_ prompt: String, jobID: UUID?, width: Int = 1024, height: Int = 576, age: TimeInterval) -> LibraryImage {
        LibraryImage(
            id: UUID(), collectionID: UUID(), jobID: jobID, mediaType: "image", filePath: "a.png", thumbPath: "b.heic",
            width: width, height: height,
            settings: ImageSettings(
                prompt: prompt, negativePrompt: nil, modelID: "m", family: nil, requestedWidth: width, requestedHeight: height,
                requestedSteps: nil, guidance: nil, seed: 1, width: width, height: height, steps: nil),
            createdAt: Self.now - age)
    }

    private func derive(
        _ images: [LibraryImage], pending: [PendingTile] = [], jobs: [UUID: GalleryJobInfo] = [:],
        grouping: ((GalleryDay) -> [GalleryRunSpec])? = nil
    ) -> GalleryStructure {
        GalleryStructure.derive(
            images: images, pending: pending, jobs: jobs, now: Self.now, calendar: Self.utc, grouping: grouping)
    }

    @Test func todayYesterdayWeekdayAndDateTitles() {
        #expect(GalleryStructure.dayTitle(Self.now, now: Self.now, calendar: Self.utc) == "Today")
        #expect(GalleryStructure.dayTitle(Self.now - 86_400, now: Self.now, calendar: Self.utc) == "Yesterday")
        #expect(GalleryStructure.dayTitle(Self.now - 3 * 86_400, now: Self.now, calendar: Self.utc) == "Friday")
        #expect(GalleryStructure.dayTitle(Self.now - 10 * 86_400, now: Self.now, calendar: Self.utc).contains("Nov"))
        #expect(GalleryStructure.dayTitle(Self.now - 400 * 86_400, now: Self.now, calendar: Self.utc).contains("2024"))
        // en_US@rg=dezzzz, this Mac's locale: the template reorders rather than pinning "d MMM" — either way the
        // output carries the month name and the day, never a numeric-only or zero-padded mess.
        var regional = Self.utc
        regional.locale = Locale(identifier: "en_US@rg=dezzzz")
        let title = GalleryStructure.dayTitle(Self.now - 10 * 86_400, now: Self.now, calendar: regional)
        #expect(title.contains("Nov"))
        #expect(title.contains("14"))
        var us = Self.utc
        us.locale = Locale(identifier: "en_US")
        #expect(GalleryStructure.dayTitle(Self.now - 10 * 86_400, now: Self.now, calendar: us) == "Nov 14")
    }

    @Test func daySectionsSplitNewestFirst() {
        let first = image("a", jobID: nil, age: 100)
        let older = image("b", jobID: nil, age: 90_000)
        let structure = derive([first, older])
        #expect(structure.sections.count == 2)
        #expect(structure.sections[0].title == "Today")
        #expect(structure.sections[1].title == "Yesterday")
        #expect(structure.sections[0].runs[0].items.first?.id == first.id)
    }

    @Test func consecutiveSameJobImagesStayIndividualInTheCore() {
        let job = UUID()
        let images = (0..<3).map { _ in image("four foxes", jobID: job, age: 100) }
        let structure = derive(images)
        #expect(structure.sections[0].runs.count == 1)
        #expect(structure.sections[0].runs[0].header == nil)
        #expect(structure.sections[0].runs[0].items.map(\.id) == images.map(\.id))
    }

    @Test func singleImagesFlowWithoutAHeader() {
        let job = UUID()
        let images = [image("one", jobID: job, age: 100), image("two", jobID: nil, age: 200)]
        let structure = derive(images)
        #expect(structure.sections[0].runs.count == 1)
        #expect(structure.sections[0].runs[0].header == nil)
        #expect(structure.sections[0].runs[0].items.count == 2)
    }

    @Test func theAspectComesFromTheImage() {
        let structure = derive([image("wide", jobID: nil, width: 1280, height: 544, age: 100)])
        #expect(abs((structure.sections[0].runs[0].items[0].aspect) - 1280.0 / 544) < 0.01)
    }

    @Test func pendingTilesLeadTodayInTheSameFlowAsTheirJobsImages() {
        let job = UUID()
        let landed = image("foxes", jobID: job, age: 60)
        let tile = PendingTile(
            id: PendingTile.id(jobID: job, index: 1), jobID: job, isRunning: true, step: 2, total: 4, width: 1024, height: 576)
        let structure = derive([landed], pending: [tile], jobs: [job: GalleryJobInfo(prompt: "foxes", plannedImages: 4)])
        #expect(structure.sections[0].runs.count == 1)
        let run = structure.sections[0].runs[0]
        #expect(run.header == nil)
        #expect(run.items.map(\.id) == [tile.id, landed.id])
        #expect(run.items[0].isPending)
    }

    @Test func aLonePendingTileSharesTheUngroupedFlow() {
        let job = UUID()
        let older = image("older single", jobID: nil, age: 60)
        let tile = PendingTile(
            id: PendingTile.id(jobID: job, index: 0), jobID: job, isRunning: true, step: 1, total: 4, width: 1024, height: 576)
        let structure = derive([older], pending: [tile], jobs: [job: GalleryJobInfo(prompt: "alone", plannedImages: 1)])

        #expect(structure.sections[0].runs.count == 1)
        #expect(structure.sections[0].runs[0].header == nil)
        #expect(structure.sections[0].runs[0].items.map(\.id) == [tile.id, older.id])
    }

    @Test func aSinglePendingTileFlowsHeaderless() {
        let job = UUID()
        let tile = PendingTile(
            id: PendingTile.id(jobID: job, index: 0), jobID: job, isRunning: true, step: 1, total: 4, width: 576, height: 1024)
        let structure = derive([], pending: [tile], jobs: [job: GalleryJobInfo(prompt: "alone", plannedImages: 1)])
        #expect(structure.sections[0].runs[0].header == nil)
        #expect(structure.sections[0].runs[0].items.count == 1)
        #expect(structure.sections[0].runs[0].items[0].isPending)
    }

    /// An edition's grouping sees the day's entries in display order and its runs become the day's runs; entries it
    /// leaves out follow in one headerless run, and unknown or repeated ids are ignored.
    @Test func anEditionGroupingSplitsADayIntoRuns() {
        let job = UUID()
        let grouped = (0..<2).map { _ in image("two foxes", jobID: job, age: 100) }
        let single = image("one owl", jobID: nil, age: 200)
        let tileJob = UUID()
        let tile = PendingTile(
            id: PendingTile.id(jobID: tileJob, index: 0), jobID: tileJob, isRunning: true, step: 1, total: 4, width: 1024,
            height: 1024)
        var seen: [GalleryDay] = []
        let structure = derive(
            grouped + [single], pending: [tile], jobs: [tileJob: GalleryJobInfo(prompt: "waiting", plannedImages: 3)]
        ) { day in
            seen.append(day)
            let ids = day.entries.filter { $0.jobID == job }.map(\.id)
            return [
                GalleryRunSpec(header: GalleryGroupHeader(jobID: job, prompt: "two foxes", count: 2), ids: ids + [UUID()]),
                GalleryRunSpec(header: nil, ids: [ids[0]]),
            ]
        }

        #expect(seen.count == 1)
        #expect(seen[0].isToday)
        #expect(seen[0].entries.map(\.id) == [tile.id] + grouped.map(\.id) + [single.id])
        #expect(seen[0].entries[0].isPending)
        #expect(seen[0].jobs[tileJob]?.plannedImages == 3)
        let runs = structure.sections[0].runs
        #expect(runs.count == 2)
        #expect(runs[0].header?.count == 2)
        #expect(runs[0].items.map(\.id) == grouped.map(\.id))
        #expect(runs[1].header == nil)
        #expect(runs[1].items.map(\.id) == [tile.id, single.id])
    }
}
