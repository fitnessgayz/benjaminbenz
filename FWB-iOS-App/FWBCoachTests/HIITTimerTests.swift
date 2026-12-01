import XCTest
@testable import FWBCoach

final class HIITTimerTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    func testWorkoutTypesAndLegacySessionDefault() throws {
        XCTAssertEqual(FWBHIITWorkoutType.allCases.map(\.title),
                       ["General HIIT", "Running", "Jump Rope", "Cycling", "Rowing", "Bodyweight Circuit", "Other"])
        XCTAssertEqual(FWBHIITPlan.standard.workoutType, .generalHIIT)

        let timer = FWBHIITSession(plan: .init(movements: ["Row"], workoutType: .rowing), startedAt: start)
        let encoded = try JSONEncoder().encode(timer)
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var plan = try XCTUnwrap(payload["plan"] as? [String: Any])
        plan.removeValue(forKey: "workoutType")
        payload["plan"] = plan
        let legacy = try JSONDecoder().decode(FWBHIITSession.self, from: JSONSerialization.data(withJSONObject: payload))
        XCTAssertEqual(legacy.id, timer.id)
        XCTAssertEqual(legacy.plan.workoutType, .generalHIIT)
        XCTAssertEqual(legacy.plan.movements, ["Row"])
        XCTAssertEqual(legacy.plan.totalSeconds, timer.plan.totalSeconds)
        let summary = try XCTUnwrap(legacy.summary(at: start + 340))
        XCTAssertEqual(summary.plan.workoutType.workoutTitle, "HIIT Workout")
        XCTAssertEqual(HIITWorkoutLog.exercise(for: summary).name, "HIIT")
    }

    func testStandardPlanSkipsFinalRest() throws {
        let timer = FWBHIITSession(plan: .standard, startedAt: start)
        XCTAssertEqual(timer.plan.totalSeconds, 340)
        XCTAssertEqual(timer.progress(at: start).remainingSeconds, 40)
        XCTAssertEqual(timer.progress(at: start + 40).phase, .rest)
        XCTAssertEqual(timer.progress(at: start + 40).completedRounds, 1)
        XCTAssertEqual(timer.progress(at: start + 60).round, 2)
        let last = timer.progress(at: start + 339.5)
        XCTAssertEqual(last.phase, .work)
        XCTAssertEqual(last.round, 6)
        XCTAssertEqual(last.remainingSeconds, 1)
        let summary = try XCTUnwrap(timer.summary(at: start + 5_000))
        XCTAssertEqual(summary.completedRounds, 6)
        XCTAssertEqual(summary.elapsedSeconds, 340)
        XCTAssertEqual(summary.endedAt, start + 340)
    }

    func testMovementsRunInOrderAndZeroRestStillAdvancesRound() {
        let plan = FWBHIITPlan(workSeconds: 3, restSeconds: 0, rounds: 2, movements: ["Row", "Bike"])
        let timer = FWBHIITSession(plan: plan, startedAt: start)
        XCTAssertEqual(plan.totalSeconds, 12)
        XCTAssertEqual(timer.progress(at: start + 2.5).nextLabel, "Bike")
        XCTAssertEqual(timer.progress(at: start + 2.5).nextPhase, .work)
        XCTAssertEqual(timer.progress(at: start + 3).movement, "Bike")
        XCTAssertEqual(timer.progress(at: start + 5).nextPhase, .work)
        let next = timer.progress(at: start + 6)
        XCTAssertEqual(next.phase, .work)
        XCTAssertEqual(next.round, 2)
        XCTAssertEqual(next.movement, "Row")
        XCTAssertEqual(next.completedRounds, 1)
    }

    func testCountdownTicksAlignWithWorkAndRestTransitions() throws {
        let timer = FWBHIITSession(plan: .init(workSeconds: 8, restSeconds: 5, rounds: 2), startedAt: start)
        for (seconds, transition) in [(8, FWBHIITProgress.Phase.rest), (13, .work)] {
            var date = start + Double(seconds) - 3.5
            for count in [3, 2, 1] {
                date = try XCTUnwrap(timer.nextSecond(after: date))
                let progress = timer.progress(at: date)
                XCTAssertEqual(progress.remainingSeconds, count)
                XCTAssertEqual(progress.nextPhase, transition)
            }
            date = try XCTUnwrap(timer.nextSecond(after: date))
            XCTAssertEqual(date, start + Double(seconds))
            XCTAssertEqual(timer.progress(at: date).phase, transition)
        }
        XCTAssertEqual(timer.progress(at: start + 20).nextPhase, .finished)
        XCTAssertNil(timer.nextSecond(after: start + 21))
    }

    func testPausedClockRecoversWithoutCountingPausedTime() throws {
        var timer = FWBHIITSession(plan: .init(workSeconds: 4, restSeconds: 2, rounds: 2), startedAt: start)
        timer.pause(at: start + 2.5)
        timer = try JSONDecoder().decode(FWBHIITSession.self, from: JSONEncoder().encode(timer))
        let paused = timer.progress(at: start + 120)
        XCTAssertTrue(paused.isPaused)
        XCTAssertEqual(paused.remainingSeconds, 2)
        XCTAssertNil(timer.nextSecond(after: start + 120))
        timer.resume(at: start + 120)
        XCTAssertEqual(timer.nextSecond(after: start + 120), start + 120.5)
        XCTAssertEqual(timer.progress(at: start + 121.5).phase, .rest)
        timer.end(at: start + 400)
        let summary = try XCTUnwrap(timer.summary(at: start + 400))
        XCTAssertEqual(summary.endedAt, start + 127.5)
        XCTAssertEqual(summary.elapsedSeconds, 10)
        XCTAssertEqual(summary.completedRounds, 2)
    }

    func testEarlyEndKeepsActualTimeAndCompletedRounds() throws {
        var timer = FWBHIITSession(plan: .standard, startedAt: start)
        timer.end(at: start + 65)
        timer.end(at: start + 90)
        let summary = try XCTUnwrap(timer.summary(at: start + 500))
        XCTAssertEqual(summary.elapsedSeconds, 65)
        XCTAssertEqual(summary.completedRounds, 1)
        XCTAssertEqual(summary.endedAt, start + 65)
        XCTAssertFalse(FWBHIITPlan(workSeconds: Int.max).isValid)
        XCTAssertFalse(FWBHIITPlan(workSeconds: 600, rounds: 99,
                                  movements: ["A", "B"]).isValid)
    }

    @MainActor
    func testSelectedWorkoutTypeSurvivesWatchRelayAndNamesTheCardioLog() throws {
        let timer = FWBHIITSession(plan: .init(workSeconds: 5, restSeconds: 2, rounds: 2,
                                                movements: ["Jump Rope"], workoutType: .jumpRope), startedAt: start)
        let summary = try XCTUnwrap(timer.summary(at: start + 12))
        let owner = SignedInAccount(id: UUID(), email: "hiit@example.invalid")
        var watch = FWBWatchLocalWorkout.start(accountID: owner.id.uuidString.lowercased(), gym: "", format: .straight, at: start)
        watch.id = summary.id
        watch.finishedAt = summary.endedAt
        watch.hiit = summary

        let encoded = try XCTUnwrap(FWBWatchWire.encode(watch))
        let received = try XCTUnwrap(FWBWatchWire.decode(FWBWatchLocalWorkout.self, from: encoded))
        XCTAssertEqual(received.hiit?.plan.workoutType, .jumpRope)
        let log = try XCTUnwrap(AppleCompanionCoordinator.finishedWorkoutSnapshot(received, account: owner, now: start + 20))
        XCTAssertNil(log.saveValidationMessage)
        XCTAssertEqual(log.workoutTitle, "Jump Rope HIIT")
        XCTAssertEqual(log.stableSessionID, timer.id)
        XCTAssertEqual(log.workoutDurationSeconds, 12)
        let set = try XCTUnwrap(log.sets.first)
        XCTAssertEqual(set.exerciseCode, "CARDIO")
        XCTAssertEqual(set.exerciseName, "Jump Rope")
        XCTAssertEqual(set.setType, .timed)
        XCTAssertEqual(set.stableID, HIITWorkoutLog.draft(for: summary).id)
        XCTAssertEqual(CardioLogCodec.parseDetails(set.notes).stations, "Jump Rope")
    }

    @MainActor
    func testWatchSummaryImportsAsAnAccountScopedCardioLog() throws {
        let timer = FWBHIITSession(plan: .init(workSeconds: 5, restSeconds: 2, rounds: 2), startedAt: start)
        let summary = try XCTUnwrap(timer.summary(at: start + 12))
        let owner = SignedInAccount(id: UUID(), email: "hiit@example.invalid")
        var watch = FWBWatchLocalWorkout.start(accountID: owner.id.uuidString.lowercased(), gym: "", format: .straight, at: start)
        watch.id = summary.id
        watch.finishedAt = summary.endedAt
        watch.hiit = summary

        let snapshot = try XCTUnwrap(AppleCompanionCoordinator.finishedWorkoutSnapshot(watch, account: owner, now: start + 20))
        XCTAssertNil(snapshot.saveValidationMessage)
        XCTAssertEqual(snapshot.stableSessionID, timer.id)
        XCTAssertEqual(snapshot.workoutDurationSeconds, 12)
        XCTAssertEqual(snapshot.sets.count, 1)
        let set = try XCTUnwrap(snapshot.sets.first)
        XCTAssertEqual(set.exerciseCode, "CARDIO")
        XCTAssertEqual(set.setType, .timed)
        XCTAssertEqual(set.duration, "12")
        XCTAssertEqual(CardioLogCodec.parseDetails(set.notes).rounds, "2")
        XCTAssertEqual(set.stableID, HIITWorkoutLog.draft(for: summary).id)

        let differentAccount = SignedInAccount(id: UUID(), email: "other@example.invalid")
        XCTAssertNil(AppleCompanionCoordinator.finishedWorkoutSnapshot(watch, account: differentAccount, now: start + 20))
        watch.id = UUID()
        XCTAssertNil(AppleCompanionCoordinator.finishedWorkoutSnapshot(watch, account: owner, now: start + 20))
    }
}
