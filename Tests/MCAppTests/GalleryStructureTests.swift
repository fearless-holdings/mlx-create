import Foundation
import MCLibrary
import Testing

@testable import MCApp

/// The gallery's day sections and request groups (W3, D64): derived in a fixed time zone so the tests read the
/// same calendar everywhere.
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
        _ images: [LibraryImage], pending: [PendingTile] = [], jobs: [UUID: (prompt: String, batchCount: Int)] = [:]
    ) -> GalleryStructure {
        GalleryStructure.derive(images: images, pending: pending, jobs: jobs, now: Self.now, calendar: Self.utc)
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

    @Test func consecutiveSameJobImagesFormAGroup() {
        let job = UUID()
        let images = (0..<3).map { _ in image("four foxes", jobID: job, age: 100) }
        let structure = derive(images)
        let run = structure.sections[0].runs[0]
        #expect(run.header?.prompt == "four foxes")
        #expect(run.header?.count == 3)
        #expect(run.items.count == 3)
    }

    @Test func singleImagesFlowWithoutAHeader() {
        let job = UUID()
        let images = [image("one", jobID: job, age: 100), image("two", jobID: nil, age: 200)]
        let structure = derive(images)
        #expect(structure.sections[0].runs.count == 1)
        #expect(structure.sections[0].runs[0].header == nil)
        #expect(structure.sections[0].runs[0].items.count == 2)
    }

    @Test func aBrokenRunOfTwoIsNotAGroup() {
        let job = UUID()
        let images = [image("a", jobID: job, age: 100), image("b", jobID: nil, age: 200), image("c", jobID: job, age: 300)]
        let structure = derive(images)
        #expect(structure.sections[0].runs.allSatisfy { $0.header == nil })
    }

    @Test func theAspectComesFromTheImage() {
        let structure = derive([image("wide", jobID: nil, width: 1280, height: 544, age: 100)])
        #expect(abs((structure.sections[0].runs[0].items[0].aspect) - 1280.0 / 544) < 0.01)
    }

    @Test func pendingTilesJoinTheirJobsGroupAndLeadToday() {
        let job = UUID()
        let landed = image("foxes", jobID: job, age: 60)
        let tile = PendingTile(
            id: PendingTile.id(jobID: job, index: 1), jobID: job, isRunning: true, step: 2, total: 4, width: 1024, height: 576)
        let structure = derive([landed], pending: [tile], jobs: [job: ("foxes", 4)])
        let run = structure.sections[0].runs[0]
        #expect(run.header?.count == 4)
        #expect(run.items.count == 2)
        #expect(run.items[0].isPending)
        #expect(!run.items[1].isPending)
    }

    @Test func aLonePendingTileSharesTheUngroupedFlow() {
        let job = UUID()
        let older = image("older single", jobID: nil, age: 60)
        let tile = PendingTile(
            id: PendingTile.id(jobID: job, index: 0), jobID: job, isRunning: true, step: 1, total: 4, width: 1024, height: 576)
        let structure = derive([older], pending: [tile], jobs: [job: ("alone", 1)])

        #expect(structure.sections[0].runs.count == 1)
        #expect(structure.sections[0].runs[0].header == nil)
        #expect(structure.sections[0].runs[0].items.map(\.id) == [tile.id, older.id])
    }

    @Test func aPendingOnlyGroupLeadsTheSection() {
        let job = UUID()
        let lone = image("old single", jobID: nil, age: 60)
        let tiles = (0..<3).map {
            PendingTile(
                id: PendingTile.id(jobID: job, index: $0), jobID: job, isRunning: $0 == 0, step: nil, total: nil, width: 1024, height: 1024)
        }
        let structure = derive([lone], pending: tiles, jobs: [job: ("batch", 4)])
        let first = structure.sections[0].runs[0]
        #expect(first.header?.prompt == "batch")
        #expect(first.items.allSatisfy { $0.isPending })
    }

    @Test func aBatchOfOnePendingTileFlowsHeaderless() {
        let job = UUID()
        let tile = PendingTile(
            id: PendingTile.id(jobID: job, index: 0), jobID: job, isRunning: true, step: 1, total: 4, width: 576, height: 1024)
        let structure = derive([], pending: [tile], jobs: [job: ("alone", 1)])
        #expect(structure.sections[0].runs[0].header == nil)
        #expect(structure.sections[0].runs[0].items.count == 1)
        #expect(structure.sections[0].runs[0].items[0].isPending)
    }
}
