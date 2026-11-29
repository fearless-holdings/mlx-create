import Foundation
import Testing

@testable import MCApp

@Suite struct ChatStarterIdeasTests {
    @Test func fiveUniquePromptsFromTheList() {
        let ideas = ChatStarterIdeas.ideas(dayCount: 20_000)
        #expect(ideas.count == 5)
        #expect(Set(ideas).count == 5)
        #expect(ideas.allSatisfy { ChatStarterIdeas.prompts.contains($0) })
    }

    @Test func stableWithinADay() {
        #expect(ChatStarterIdeas.ideas(dayCount: 20_123) == ChatStarterIdeas.ideas(dayCount: 20_123))
    }

    @Test func changesAcrossDays() {
        let sets = (20_000..<20_030).map { ChatStarterIdeas.ideas(dayCount: $0) }
        #expect(Set(sets).count > 1)
    }

    @Test func calendarPickMatchesItsDayCount() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29))!
        let dayCount = calendar.ordinality(of: .day, in: .era, for: date)!
        #expect(ChatStarterIdeas.ideas(for: date, calendar: calendar) == ChatStarterIdeas.ideas(dayCount: dayCount))
    }
}
