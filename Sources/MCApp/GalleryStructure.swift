import Foundation
import MCLibrary

/// The gallery's sections and runs (W3, D64): day sections newest first. Chat mode's pending tiles lead Today in run
/// order. In the core every day is one headerless flow, so every image stands alone; an edition may split a day into runs
/// under headers through ``GenerationHooks/galleryGrouping`` (D69). Pure, so the coordinator and the tests agree.
struct GalleryStructure: Equatable, Sendable {
    /// One laid-out thing: an image or a placeholder, at its own aspect ratio.
    struct Item: Equatable, Sendable {
        var id: UUID
        var aspect: CGFloat
        var isPending: Bool
    }

    /// A run's heading: the job's prompt on one line and a count in secondary.
    typealias GroupHeader = GalleryGroupHeader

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

    /// Derives the structure from the newest-first image list and the Chat-mode pending tiles. `jobs` carries each
    /// pending job's prompt and planned image count for `grouping`, which splits a day into runs; nil keeps one flow.
    static func derive(
        images: [LibraryImage],
        pending: [PendingTile],
        jobs: [UUID: GalleryJobInfo],
        now: Date,
        calendar: Calendar,
        grouping: ((GalleryDay) -> [GalleryRunSpec])? = nil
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

        let sections: [DaySection] = dayOrder.compactMap { day in
            // Pending tiles lead Today in their run order, then the day's images newest first. Keeping them in one flow
            // matters as much as the order: a tile's saved image joins that flow in place instead of breaking a row open
            // when it lands.
            var items: [Item] = []
            var entries: [GalleryEntry] = []
            if day == today {
                for tile in pending {
                    items.append(Item(id: tile.id, aspect: aspect(width: tile.width, height: tile.height), isPending: true))
                    entries.append(GalleryEntry(id: tile.id, jobID: tile.jobID, isPending: true, prompt: ""))
                }
            }
            for image in byDay[day] ?? [] {
                items.append(Item(id: image.id, aspect: aspect(width: image.width, height: image.height), isPending: false))
                entries.append(GalleryEntry(id: image.id, jobID: image.jobID, isPending: false, prompt: image.prompt))
            }
            guard !items.isEmpty else { return nil }
            let runs: [Run]
            if let grouping {
                runs = Self.runs(
                    grouping(GalleryDay(entries: entries, isToday: day == today, jobs: jobs)), items: items)
            } else {
                runs = [Run(header: nil, items: items)]
            }
            return DaySection(day: day, title: dayTitle(day, now: now, calendar: calendar), runs: runs)
        }
        return GalleryStructure(sections: sections)
    }

    /// The edition's runs as laid-out runs. Unknown and repeated ids are skipped, empty runs dropped, and items no run
    /// named follow in one headerless run, so nothing in the day is ever lost.
    private static func runs(_ specs: [GalleryRunSpec], items: [Item]) -> [Run] {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var placed = Set<UUID>()
        var runs: [Run] = []
        for spec in specs {
            let runItems = spec.ids.compactMap { id -> Item? in
                guard let item = byID[id], placed.insert(id).inserted else { return nil }
                return item
            }
            if !runItems.isEmpty { runs.append(Run(header: spec.header, items: runItems)) }
        }
        let rest = items.filter { !placed.contains($0.id) }
        if !rest.isEmpty { runs.append(Run(header: nil, items: rest)) }
        return runs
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
