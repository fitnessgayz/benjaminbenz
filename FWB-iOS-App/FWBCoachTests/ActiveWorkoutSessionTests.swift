import XCTest
@testable import FWBCoach

@MainActor
final class ActiveWorkoutSessionTests: XCTestCase {
    func testIdleReminderWaitsTenMinutesFromLastActivity() {
        let now = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(WorkoutIdleReminderPolicy.remaining(after: now, now: now), 600)
        XCTAssertEqual(WorkoutIdleReminderPolicy.remaining(after: now, now: now.addingTimeInterval(599)), 1)
        XCTAssertNil(WorkoutIdleReminderPolicy.remaining(after: now, now: now.addingTimeInterval(600)))
        XCTAssertEqual(WorkoutIdleReminderPolicy.notificationDelay(after: now, now: now), 615)
        XCTAssertEqual(WorkoutIdleReminderPolicy.notificationDelay(after: now, now: now.addingTimeInterval(600)), 15)
        XCTAssertEqual(WorkoutIdleReminderPolicy.notificationDelay(after: now, now: now.addingTimeInterval(614)), 1)
        XCTAssertNil(WorkoutIdleReminderPolicy.notificationDelay(after: now, now: now.addingTimeInterval(615)))
    }

    func testReminderResetsOnActivityAndCancelsOnFinish() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = UserDefaults(suiteName: "workout-idle-\(UUID().uuidString)")!
        let scheduler = ReminderSchedulerSpy()
        let store = ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory,
            reminderScheduler: scheduler, reminderDefaults: defaults)
        let active = fixture()
        store.start(active)
        XCTAssertEqual(scheduler.scheduled.last?.sessionID, active.id)
        XCTAssertEqual(scheduler.scheduled.last?.delay, 615)
        store.update(active)
        XCTAssertEqual(scheduler.scheduled.count, 1, "Persistence and backgrounding are not workout activity")
        store.recordActivity(sessionID: active.id)
        XCTAssertEqual(scheduler.scheduled.count, 1, "Typing does not replace the request on each keystroke")
        store.recordActivity(sessionID: active.id, at: Date().addingTimeInterval(16))
        XCTAssertEqual(scheduler.scheduled.count, 2, "The request is refreshed after the throttle interval")
        store.clear(sessionID: active.id)
        XCTAssertEqual(scheduler.cancelled, [active.id])
    }

    func testReminderRestoresRemainingTimeAndSignOutCancelsIt() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = UserDefaults(suiteName: "workout-idle-\(UUID().uuidString)")!
        let firstScheduler = ReminderSchedulerSpy()
        let active = fixture()
        let store = ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory,
            reminderScheduler: firstScheduler, reminderDefaults: defaults)
        store.start(active)
        let activityKey = "workoutIdleReminder.client@example.com.\(active.id.uuidString)"
        defaults.set(Date().addingTimeInterval(-600), forKey: activityKey)
        let restoredScheduler = ReminderSchedulerSpy()
        let restored = ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory,
            reminderScheduler: restoredScheduler, reminderDefaults: defaults)
        XCTAssertEqual(restored.session?.id, active.id)
        XCTAssertEqual(restoredScheduler.scheduled.count, 1)
        XCTAssertEqual(restoredScheduler.scheduled.first?.delay ?? 0, 15, accuracy: 1)
        restored.recordActivity(sessionID: active.id)
        XCTAssertEqual(restoredScheduler.scheduled.count, 2,
            "The first edit after restoring a near-due reminder must push the deadline back")
        XCTAssertEqual(restoredScheduler.scheduled.last?.delay, 615)
        restored.cancelActiveReminder()
        XCTAssertEqual(restoredScheduler.cancelled, [active.id])
        XCTAssertNil(defaults.object(forKey: activityKey))
    }

    func testDiskRoundTripKeepsOriginalSessionDateClockAndCompleteDraft() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = fixture()
        ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory).start(original)
        let store = ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory)
        let restored = try XCTUnwrap(store.session)
        XCTAssertEqual(restored, original)
        XCTAssertEqual(restored.workout.id, original.workoutID)
        XCTAssertEqual(restored.workout.title, original.snapshot.workoutTitle)
        XCTAssertEqual(restored.workout.focus, "Full body")
        XCTAssertEqual(restored.workout.format, "custom")
        XCTAssertEqual(restored.workout.exercises, original.snapshot.restoredExercises)
        XCTAssertEqual(restored.drafts, original.drafts)
        XCTAssertEqual(restored.drafts.map(\.isCompleted), [true, false, false])
        XCTAssertEqual(restored.snapshot.gymName, "Downtown Gym")
        XCTAssertFalse(restored.drafts.last!.containsEntry)
        XCTAssertEqual(restored.groupAssignments["CW01"]?.kind, .superset)
        XCTAssertNil(store.storageError)
    }

    func testLatestRestChoicesSurviveFinishLaterAndReopeningFromDisk() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ActiveWorkoutSessionStore(clientEmail: "client@example.com", previewMode: true, directory: directory)
        let sessionID = UUID()
        let original = fixture(id: sessionID, restTimerOverrides: ["CW01": 60, "CW02": 30])
        store.start(original)
        let owner = UUID()
        store.claim(owner: owner)
        let updated = fixture(id: sessionID, restTimerOverrides: ["CW01": 120, "CW02": 0, "REMOVED": 180])
        store.update(updated, owner: owner)
        store.update(original, owner: UUID())
        let reopened = ActiveWorkoutSessionStore(clientEmail: "client@example.com", previewMode: true, directory: directory)
        let recovered = try XCTUnwrap(reopened.session)
        XCTAssertEqual(recovered.snapshot.restoredRestTimerOverrides, ["CW01": 120, "CW02": 0])
        XCTAssertEqual(recovered.groupAssignments["CW01"]?.kind, .superset)
        XCTAssertEqual(recovered.workout.exercises.first?.rest, "90 sec", "Timer overrides must not rewrite the plan")
        XCTAssertEqual(recovered.drafts.map(\.isCompleted), [true, false, false])
    }

    func testCurrentSettingAppliesToFreshAndResumedExercisesWithoutOverridingTheirChoices() throws {
        let suiteName = "workout-rest-preference-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let snapshot = fixture(restTimerOverrides: ["CW01": 120, "CW02": 0]).snapshot
        let reopened = try JSONDecoder().decode(OfflineWorkoutSession.self, from: JSONEncoder().encode(snapshot))
        let resumed = reopened.restoredRestTimerOverrides
        let key = WorkoutRestTimerPreference.secondsKey
        XCTAssertEqual(key, "workoutDefaultRestSeconds", "Existing settings must keep their stored value")

        func effective(_ override: Int?) -> Int? {
            WorkoutRestTimerPreference.effectiveSeconds(override: override, currentDefault: defaults.integer(forKey: key))
        }

        XCTAssertNil(effective(nil), "No saved default starts Off")
        defaults.set(60, forKey: key)
        XCTAssertEqual(effective(nil), 60, "New workout inherits the saved duration")
        XCTAssertEqual(effective(resumed["UNSET"]), 60, "Resumed exercises without a choice inherit the current setting")
        XCTAssertEqual(effective(resumed["CW01"]), 120)
        XCTAssertNil(effective(resumed["CW02"]), "Explicit Off wins over an enabled default")

        defaults.set(90, forKey: key)
        XCTAssertEqual(effective(resumed["UNSET"]), 90, "A resumed workout never freezes the setting it started with")
        XCTAssertEqual(effective(resumed["CW01"]), 120)
        defaults.set(0, forKey: key)
        XCTAssertNil(effective(nil), "Turning the default Off affects fresh and unset resumed exercises")
        XCTAssertEqual(effective(resumed["CW01"]), 120)
        XCTAssertNil(effective(resumed["CW02"]))

        defaults.set(30, forKey: key)
        var resetToDefault = resumed
        resetToDefault.removeValue(forKey: "CW02")
        XCTAssertEqual(effective(resetToDefault["CW02"]), 30, "Use workout default removes explicit Off")
        XCTAssertEqual(effective(nil), 30, "New workouts do not inherit another workout’s overrides")
    }

    func testOldRecoverySnapshotAndClearedOverridesFallBackToDefaults() throws {
        let original = fixture()
        let data = try JSONEncoder().encode(original.snapshot)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(payload["restTimerOverrides"], "Omit an unset timer map as in legacy files")
        let restored = try JSONDecoder().decode(OfflineWorkoutSession.self, from: data)
        XCTAssertTrue(restored.restoredRestTimerOverrides.isEmpty)
        XCTAssertEqual(restored.restoredExercises.first?.rest, "90 sec")
    }

    func testResumeKeepsLoggedExerciseMissingFromSavedInventory() {
        let original = fixture()
        let snapshot = OfflineWorkoutSession(
            clientEmail: "client@example.com",
            sessionID: original.id,
            workoutTemplateID: original.workoutID,
            entryDate: original.snapshot.entryDate,
            workoutTitle: original.snapshot.workoutTitle,
            exercises: [],
            drafts: original.drafts
        )
        let resumed = ActiveWorkoutSession(
            snapshot: snapshot,
            startedAt: original.startedAt,
            entryDate: original.entryDate,
            workoutID: original.workoutID,
            workoutFocus: original.workoutFocus,
            workoutFormat: original.workoutFormat,
            isGeneratedWorkout: original.isGeneratedWorkout,
            customWorkoutFormatRaw: original.customWorkoutFormatRaw,
            energyBefore: original.energyBefore,
            energyAfter: original.energyAfter
        )

        XCTAssertEqual(resumed.workout.exercises.map(\.name), ["Press"])
        XCTAssertEqual(resumed.drafts.map(\.isCompleted), [true, false, false])
    }

    func testAccountNormalizationIsolationAndOwnershipValidation() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = fixture(email: " CLIENT@example.com ")
        let owner = ActiveWorkoutSessionStore(clientEmail: "Client@Example.com", directory: directory)
        owner.start(original)
        XCTAssertEqual(ActiveWorkoutSessionStore(clientEmail: " client@example.com ", directory: directory).session, original)
        let other = ActiveWorkoutSessionStore(clientEmail: "other@example.com", directory: directory)
        XCTAssertNil(other.session)
        other.start(original)
        XCTAssertNil(other.session)
        let anonymous = ActiveWorkoutSessionStore(clientEmail: "  ", directory: directory)
        anonymous.start(fixture(email: ""))
        XCTAssertNil(anonymous.session)
        XCTAssertNotNil(anonymous.storageError)
    }

    func testOldSessionCannotUpdateOrClearNewWorkout() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory)
        let first = fixture()
        let current = fixture()
        store.start(first)
        store.start(current)
        store.update(first)
        store.clear(sessionID: first.id)
        XCTAssertEqual(store.session, current)
        store.clear(sessionID: current.id)
        XCTAssertNil(store.session)
        XCTAssertNil(ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory).session)
    }

    func testMostRecentLoggerOwnsUpdatesEvenForSameSession() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory)
        let original = fixture()
        let changed = fixture(id: original.id, weight: "75")
        let firstOwner = UUID(), secondOwner = UUID()
        store.start(original)
        store.claim(owner: firstOwner)
        store.claim(owner: secondOwner)
        store.update(changed, owner: firstOwner)
        store.update(changed)
        XCTAssertEqual(store.session, original)
        store.update(changed, owner: secondOwner)
        XCTAssertEqual(store.session, changed)
        store.clear(sessionID: original.id)
        store.update(original, owner: secondOwner)
        XCTAssertNil(store.session)
    }

    func testStartingAnotherWorkoutRevokesPreviousLoggerOwnership() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory)
        let firstOwner = UUID(), secondOwner = UUID()
        store.start(fixture())
        store.claim(owner: firstOwner)
        let current = fixture()
        store.start(current)
        let changed = fixture(id: current.id, weight: "75")
        store.update(changed, owner: firstOwner)
        XCTAssertEqual(store.session, current)
        store.claim(owner: secondOwner)
        store.update(changed, owner: secondOwner)
        XCTAssertEqual(store.session, changed)
    }

    func testPreviewWorkoutNeverReplacesSignedInWorkout() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let live = fixture(), preview = fixture()
        ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory).start(live)
        ActiveWorkoutSessionStore(clientEmail: "client@example.com", previewMode: true, directory: directory).start(preview)
        XCTAssertEqual(ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory).session, live)
        let previewStore = ActiveWorkoutSessionStore(clientEmail: "client@example.com", previewMode: true, directory: directory)
        XCTAssertTrue(previewStore.isPreview)
        XCTAssertEqual(previewStore.session, preview)
        previewStore.clear(sessionID: preview.id)
        XCTAssertEqual(ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory).session, live)
    }

    func testWriteFailureKeepsSessionAvailableInMemory() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("not-a-directory".utf8).write(to: directory)
        let store = ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory)
        let original = fixture()
        store.start(original)
        XCTAssertEqual(store.session, original)
        XCTAssertNotNil(store.storageError)
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    private final class ReminderSchedulerSpy: WorkoutIdleReminderScheduling {
        var scheduled: [(sessionID: UUID, delay: TimeInterval)] = []
        var cancelled: [UUID] = []
        func schedule(sessionID: UUID, after delay: TimeInterval) {
            scheduled.append((sessionID, delay))
        }
        func cancel(sessionID: UUID) { cancelled.append(sessionID) }
    }

    private func fixture(email: String = "client@example.com", id: UUID = UUID(), weight: String = "40",
                         restTimerOverrides: [String: Int] = [:]) -> ActiveWorkoutSession {
        let exercise = Exercise(code: "CW01", name: "Press", prescription: "3 x 8", rest: "90 sec",
                                instructions: ["Move slowly."], video: "https://example.com/demo.mp4")
        let blank = Exercise(code: "CW02", name: "", prescription: "3 sets")
        let assignments = [exercise.id: WorkoutGroupAssignment(id: "A", kind: .superset, label: "Superset A")]
        let drafts = [
            WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: weight, reps: "8", effortScale: .rir, effort: "2", isCompleted: true),
            WorkoutSetDraft(exercise: exercise, setNumber: 2, weight: "42.5", reps: "6", notes: "Unlogged entry"),
            WorkoutSetDraft(exercise: blank, setNumber: 1)
        ]
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let workoutID = UUID()
        let snapshot = OfflineWorkoutSession(clientEmail: email, sessionID: id, workoutTemplateID: workoutID,
            entryDate: "2026-09-25", workoutTitle: "Custom workout · Full body · generated-id",
            gymName: "Downtown Gym", exercises: [exercise, blank], drafts: drafts, groupAssignments: assignments,
            restTimerOverrides: restTimerOverrides, updatedAt: date,
            baseRemoteUpdatedAt: date.addingTimeInterval(-60), energyBefore: 4, energyAfter: 3, loggedSetsOnly: true)
        return ActiveWorkoutSession(snapshot: snapshot, startedAt: date, entryDate: date,
            workoutID: workoutID, workoutFocus: "Full body", workoutFormat: "custom", isGeneratedWorkout: true,
            customWorkoutFormatRaw: "superset", energyBefore: 4, energyAfter: 3)
    }
}
