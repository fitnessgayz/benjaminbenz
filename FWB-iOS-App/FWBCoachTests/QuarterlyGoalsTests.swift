import XCTest
@testable import FWBCoach

final class QuarterlyGoalsTests: XCTestCase {
    private func plan() -> QuarterlyGoals { QuarterlyGoals(clientID: UUID(), quarterStart: "2026-10-01") }
    func testYearBoundaryAndInvalidDates() {
        XCTAssertEqual(QuarterGoalEngine.quarterEnd("2026-10-01"), "2027-01-01")
        XCTAssertEqual(QuarterGoalEngine.quarterStart(for: "2026-02-30"), "")
        XCTAssertEqual(QuarterGoalEngine.quarterStart(for: "2024-02-29"), "2024-01-01")
    }
    func testVisitsDeduplicateWhileSeparateWorkoutsCount() {
        var goal = plan(); goal.workoutsWeek = 2; goal.visitsWeek = 2
        let result = QuarterGoalEngine.evaluate(goal, workouts: ["2026-10-01", "2026-10-01"], visits: ["2026-10-01", "2026-10-01"], measurements: [], today: "2026-10-02")
        XCTAssertTrue(result[0].unlocked); XCTAssertFalse(result[3].unlocked); XCTAssertEqual(result[3].current, 1)
    }
    func testMondayMonthAndQuarterAreDifferentTargets() {
        var goal = plan(); goal.workoutsWeek = 2; goal.workoutsMonth = 3; goal.workoutsQuarter = 4
        let result = QuarterGoalEngine.evaluate(goal, workouts: ["2026-10-04", "2026-10-05", "2026-10-30", "2026-11-02"], visits: [], measurements: [], today: "2026-11-03")
        XCTAssertFalse(result[0].unlocked); XCTAssertEqual(result[1].earnedOn, "2026-10-30"); XCTAssertEqual(result[2].earnedOn, "2026-11-02")
    }
    func testMissingMeasurementsNeverEarnBodyBadges() {
        var goal = plan(); goal.weightTarget = 180; goal.bodyfatTarget = 18
        let result = QuarterGoalEngine.evaluate(goal, workouts: [], visits: [], measurements: [.init(entryDate: "2026-10-01", bodyweight: 0, bodyfat: nil), .init(entryDate: "2026-10-02", bodyweight: .nan, bodyfat: 0)], today: "2026-10-02")
        XCTAssertTrue(result.allSatisfy { !$0.unlocked })
    }
    func testFutureAndOutsideQuarterMeasurementsNeverCount() {
        var goal = plan(); goal.weightTarget = 180
        let result = QuarterGoalEngine.evaluate(goal, workouts: ["2026-09-30", "2026-10-03"], visits: ["2027-01-01"], measurements: [.init(entryDate: "2026-09-30", bodyweight: 175, bodyfat: 15), .init(entryDate: "2026-10-03", bodyweight: 175, bodyfat: 15)], today: "2026-10-02")
        XCTAssertTrue(result.allSatisfy { !$0.unlocked && $0.current == 0 })
    }
    func testEarnedBodyBadgeRetainsFirstSavedMilestone() {
        var goal = plan(); goal.weightTarget = 180; goal.bodyfatTarget = 18
        let result = QuarterGoalEngine.evaluate(goal, workouts: [], visits: [], measurements: [.init(entryDate: "2026-10-02", bodyweight: 190, bodyfat: 20), .init(entryDate: "2026-10-01", bodyweight: 180, bodyfat: 18)], today: "2026-10-02")
        XCTAssertEqual(result[6].earnedOn, "2026-10-01"); XCTAssertEqual(result[7].earnedOn, "2026-10-01")
    }
    func testWeightGainAndOptionalTargets() {
        var goal = plan(); goal.weightTarget = 180; goal.weightDirection = "at_or_above"
        let result = QuarterGoalEngine.evaluate(goal, workouts: [], visits: [], measurements: [.init(entryDate: "2026-10-01", bodyweight: 181, bodyfat: nil)], today: "2026-10-02")
        XCTAssertEqual(result.count, 7); XCTAssertTrue(result[6].unlocked)
        goal.weightTarget = nil
        XCTAssertEqual(QuarterGoalEngine.evaluate(goal, workouts: [], visits: [], measurements: [], today: "2026-10-02").count, 6)
    }
    func testClearingOptionalTargetsEncodesNullForUpsert() throws {
        let data = try JSONEncoder().encode(plan())
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertTrue(json["weight_target"] is NSNull); XCTAssertTrue(json["bodyfat_target"] is NSNull)
    }
    func testImpossibleTargetsFailValidation() {
        var goal = plan(); goal.visitsWeek = 8; XCTAssertFalse(goal.isValid)
        goal.visitsWeek = 3; goal.bodyfatTarget = 100; XCTAssertFalse(goal.isValid)
    }
}
