import Foundation
import MCLibrary

/// The gallery's sections and runs (W3, D64): day sections newest first, and inside a day the images of one job —
/// two or more, consecutive — grouped under the prompt with a count, while singles flow headerless. Chat mode's
/// pending tiles merge into their job's group and lead Today. Pure, so the coordinator and the tests agree.
struct GalleryStructure: Equatable, Sendable {
    /// One laid-out thing: an image or a placeholder, at its own aspect ratio.
    struct Item: Equatable, Sendable {
        var id: UUID
        var aspect: CGFloat
        var isPending: Bool
    }

    /// A group's heading: the job's prompt on one line and the batch count in secondary.
    struct GroupHeader: Equatable, Sendable {
        var jobID: UUID
        var prompt: String
        var count: Int
    }

    struct Run: Equatable, Sendable {
        var header: GroupHeader?
        var items: [Item]
    }

    struct DaySection: Equatable, Sendable {
        /// Start of day in the calendar the structure was derived with; the diffable section key.
        var day: Date
        var title: String
        var runs: [Run]
    }

    var sections: [DaySection]

    /// Derives the structure from the newest-first image list and the Chat-mode pending tiles.
    /// `batchInfo` carries each pending job's prompt and batch count, keyed by job.
    static func derive(
        images: [LibraryImage],
        pending: [PendingTile],
        jobs: [UUID: (prompt: String, batchCount: Int)],
        now: Date,
        calendar: Calendar
    ) -> GalleryStructure {
        // Bucket images newest-first into day sections.
        var dayOrder: [Date] = []
        var byDay: [Date: [LibraryImage]] = [:]
        for image in images {
            let day = calendar.startOfDay(for: image.createdAt)
            if byDay[day] == nil {
                dayOrder.append(day)
                byDay[day] = []
            }
            byDay[day]?.append(image)
        }
        dayOrder.sort(by: >)

        // Pending tiles belong to the Today section even before anything lands, so it always exists when they do.
        let today = calendar.startOfDay(for: now)
        if !pending.isEmpty, byDay[today] == nil {
            dayOrder.insert(today, at: 0)
            byDay[today] = []
        }

        // Group pending tiles by job, keeping the tiles' own order; they lead their group inside Today.
        var pendingByJob: [UUID: [PendingTile]] = [:]
        var pendingJobOrder: [UUID] = []
        for tile in pending {
            if pendingByJob[tile.jobID] == nil {
                pendingJobOrder.append(tile.jobID)
            }
            pendingByJob[tile.jobID, default: []].append(tile)
        }

        let sections: [DaySection] = dayOrder.compactMap { day in
            let dayImages = byDay[day] ?? []
            var runs: [Run] = []
            var consumed = Set<UUID>()

            // Groups with pending tiles lead Today: tiles first, then the job's landed images (D64).
            if day == today {
                for jobID in pendingJobOrder {
                    let tiles = pendingByJob[jobID] ?? []
                    let landed = dayImages.filter { $0.jobID == jobID }
                    let info = jobs[jobID]
                    let count = info?.batchCount ?? tiles.count + landed.count
                    guard count >= 2 || tiles.count + landed.count >= 2 else {
                        continue
                    }
                    var items = tiles.map { tile in
                        Item(id: tile.id, aspect: aspect(width: tile.width, height: tile.height), isPending: true)
                    }
                    items += landed.map { image in
                        consumed.insert(image.id)
                        return Item(id: image.id, aspect: aspect(width: image.width, height: image.height), isPending: false)
                    }
                    let prompt = info?.prompt ?? landed.first?.prompt ?? ""
                    runs.append(Run(header: GroupHeader(jobID: jobID, prompt: prompt, count: count), items: items))
                }
            }

            // The regular walk: consecutive same-job images with two or more form a group; singles flow.
            var flow: [Item] = []
            var index = 0
            let remaining = dayImages.filter { !consumed.contains($0.id) }
            while index < remaining.count {
                let image = remaining[index]
                if let jobID = image.jobID {
                    var runImages = [image]
                    var lookahead = index + 1
                    while lookahead < remaining.count, remaining[lookahead].jobID == jobID {
                        runImages.append(remaining[lookahead])
                        lookahead += 1
                    }
                    if runImages.count >= 2 {
                        flushFlow(&flow, into: &runs)
                        runs.append(
                            Run(
                                header: GroupHeader(jobID: jobID, prompt: image.prompt, count: runImages.count),
                                items: runImages.map {
                                    Item(id: $0.id, aspect: aspect(width: $0.width, height: $0.height), isPending: false)
                                }))
                        index = lookahead
                        continue
                    }
                }
                flow.append(Item(id: image.id, aspect: aspect(width: image.width, height: image.height), isPending: false))
                index += 1
            }
            flushFlow(&flow, into: &runs)

            // A lone pending tile of a batch-of-one job flows headerless at the front of Today.
            if day == today {
                let grouped = Set(
                    pendingJobOrder.filter { jobID in
                        let tiles = pendingByJob[jobID] ?? []
                        let landedCount = dayImages.filter { $0.jobID == jobID }.count
                        let info = jobs[jobID]
                        return (info?.batchCount ?? tiles.count + landedCount) >= 2 || tiles.count + landedCount >= 2
                    })
                let lone = pendingJobOrder.filter { !grouped.contains($0) }.flatMap { pendingByJob[$0] ?? [] }
                if !lone.isEmpty {
                    let items = lone.map { Item(id: $0.id, aspect: aspect(width: $0.width, height: $0.height), isPending: true) }
                    if let first = runs.first, first.header == nil {
                        runs[0] = Run(header: nil, items: items + first.items)
                    } else {
                        runs.insert(Run(header: nil, items: items), at: 0)
                    }
                }
            }

            guard !runs.isEmpty else { return nil }
            return DaySection(day: day, title: dayTitle(day, now: now, calendar: calendar), runs: runs)
        }
        return GalleryStructure(sections: sections)
    }

    private static func flushFlow(_ flow: inout [Item], into runs: inout [Run]) {
        guard !flow.isEmpty else { return }
        runs.append(Run(header: nil, items: flow))
        flow = []
    }

    private static func aspect(width: Int, height: Int) -> CGFloat {
        guard width > 0, height > 0 else { return 1 }
        return CGFloat(width) / CGFloat(height)
    }

    /// "Today", "Yesterday", the weekday within the last six days, then the abbreviated date — the year only when
    /// it is not the current one (D64). The date patterns are locale templates, so en_US reads "Nov 29" where a
    /// hard-coded "d MMM" would read "29 Nov".
    static func dayTitle(_ day: Date, now: Date, calendar: Calendar) -> String {
        let today = calendar.startOfDay(for: now)
        let start = calendar.startOfDay(for: day)
        let days = calendar.dateComponents([.day], from: start, to: today).day ?? 0
        if days == 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        if days < 7 {
            return DayTitleFormatters.shared.weekday(calendar: calendar).string(from: day)
        }
        let thisYear = calendar.component(.year, from: today) == calendar.component(.year, from: day)
        let formatter =
            thisYear
            ? DayTitleFormatters.shared.dayMonth(calendar: calendar)
            : DayTitleFormatters.shared.dayMonthYear(calendar: calendar)
        return formatter.string(from: day)
    }
}

/// The day header's formatters, built once per calendar instead of per call. Formatting is thread-safe on modern
/// macOS as long as the configuration never mutates, and each formatter is reconfigured only inside the lock.
final class DayTitleFormatters: @unchecked Sendable {
    static let shared = DayTitleFormatters()
    private let lock = NSLock()
    private var formatters: [String: DateFormatter] = [:]

    private func formatter(_ template: String, calendar: Calendar) -> DateFormatter {
        lock.lock()
        defer { lock.unlock() }
        let key = template + "|" + String(describing: calendar.identifier) + "|" + calendar.timeZone.identifier
        if let cached = formatters[key] { return cached }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = calendar.locale ?? .current
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        formatters[key] = formatter
        return formatter
    }

    func weekday(calendar: Calendar) -> DateFormatter {
        formatter("EEEE", calendar: calendar)
    }

    func dayMonth(calendar: Calendar) -> DateFormatter {
        formatter("dMMM", calendar: calendar)
    }

    func dayMonthYear(calendar: Calendar) -> DateFormatter {
        formatter("dMMMyyyy", calendar: calendar)
    }
}
