import Foundation
import MCGeneration

/// How queue jobs read in the queue strip and queue header (U8 steps 4 and 5).
enum QueuePresentation {
    static let promptSnippetLength = 60

    /// One line of the prompt, cut to `promptSnippetLength` characters with an ellipsis when longer.
    static func snippet(_ prompt: String) -> String {
        let collapsed = prompt.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard collapsed.count > promptSnippetLength else { return collapsed }
        return String(collapsed.prefix(promptSnippetLength)) + "…"
    }

    /// Idle work never overlaps a job, so a running job keeps its header. Otherwise the edition's maintenance status takes
    /// precedence over idle and paused, and the queue's own state returns when it ends (D69).
    static func header(isRunning: Bool, pauseRequested: Bool, maintenanceStatus: String?) -> QueueHeader {
        if let maintenanceStatus, !isRunning { return .maintenance(maintenanceStatus) }
        return header(isRunning: isRunning, pauseRequested: pauseRequested)
    }

    /// Running with a pause requested is "pausing": the current image finishes, then nothing new starts.
    static func header(isRunning: Bool, pauseRequested: Bool) -> QueueHeader {
        switch (isRunning, pauseRequested) {
        case (true, true): .pausing
        case (true, false): .running
        case (false, true): .paused
        case (false, false): .idle
        }
    }

    /// What an idle header says about the cells on the strip.
    enum IdleSummary: Equatable {
        /// No cells.
        case empty
        /// Only failed or cancelled cells remain, so this many are finished and Clear removes them.
        case finished(Int)
        /// Some cell has not finished (queued or paused), so the header counts those instead of reporting zero finished.
        case waiting(Int)
    }

    static func idleSummary(_ jobs: [JobItem]) -> IdleSummary {
        guard !jobs.isEmpty else { return .empty }
        let finished = jobs.filter(\.isDismissible).count
        return finished == jobs.count ? .finished(finished) : .waiting(jobs.count - finished)
    }
}
