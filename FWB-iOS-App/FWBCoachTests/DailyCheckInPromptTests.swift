import XCTest
@testable import FWBCoach

final class GymCheckInPromptTests: XCTestCase {
    private let account = SignedInAccount(id: UUID(), email: "client@example.com")
    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return result
    }
    private var day: Date { ISO8601DateFormatter().date(from: "2026-09-25T18:00:00Z")! }
    private func history() -> GymCheckInPromptHistory {
        GymCheckInPromptHistory(defaults: UserDefaults(suiteName: "gym-prompt-tests.\(UUID())")!)
    }

    func testPromptAppearsOncePerLocalDayEvenWhenDismissed() {
        let history = history()
        XCTAssertTrue(history.shouldPresent(account: account, isCheckedInToday: false, date: day, calendar: calendar))
        history.recordPresentation(account: account, date: day, calendar: calendar)
        XCTAssertFalse(history.shouldPresent(account: account, isCheckedInToday: false,
                                             date: day.addingTimeInterval(3600), calendar: calendar))
        let restored = GymCheckInPromptHistory(defaults: history.defaults)
        XCTAssertFalse(restored.shouldPresent(account: account, isCheckedInToday: false, date: day, calendar: calendar))
        XCTAssertTrue(restored.shouldPresent(account: account, isCheckedInToday: false,
                                            date: day.addingTimeInterval(86400), calendar: calendar))
    }

    func testPromptUsesLocalMidnight() {
        let history = history()
        let before = ISO8601DateFormatter().date(from: "2026-09-26T06:59:00Z")!
        history.recordPresentation(account: account, date: day, calendar: calendar)
        XCTAssertFalse(history.shouldPresent(account: account, isCheckedInToday: false, date: before, calendar: calendar))
        XCTAssertTrue(history.shouldPresent(account: account, isCheckedInToday: false,
                                            date: before.addingTimeInterval(120), calendar: calendar))
    }

    func testExistingGymVisitSuppressesPrompt() {
        XCTAssertFalse(history().shouldPresent(account: account, isCheckedInToday: true, date: day, calendar: calendar))
    }

    func testPromptIsAccountScopedAndNeverShownToCoach() {
        let history = history()
        history.recordPresentation(account: account, date: day, calendar: calendar)
        let other = SignedInAccount(id: UUID(), email: "other@example.com")
        XCTAssertTrue(history.shouldPresent(account: other, isCheckedInToday: false, date: day, calendar: calendar))
        let coach = SignedInAccount(id: UUID(), email: "coach@example.com", role: .coach)
        XCTAssertFalse(history.shouldPresent(account: coach, isCheckedInToday: false, date: day, calendar: calendar))
    }
}
