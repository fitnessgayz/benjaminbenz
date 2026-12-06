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

    func testConfirmedGymCheckInUpdatesAnActiveWorkoutBeforeItsLoggerReopens() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 25, hour: 12)))
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: today))
        var original = fixture(restTimerOverrides: ["CW01": 60], date: today)
        original.snapshot.gymName = nil
        let store = ActiveWorkoutSessionStore(clientEmail: "client@example.com", previewMode: true, directory: directory)
        store.start(original)
        let originalLogger = UUID()
        store.claim(owner: originalLogger)

        let checkIn = GymVisit(clientEmail: "client@example.com", entryDate: "2026-09-25", gymName: "New Gym")
        let wrongClient = GymVisit(clientEmail: "someone@example.com", entryDate: "2026-09-25", gymName: "Other Gym")
        let noGym = GymVisit(clientEmail: "client@example.com", entryDate: "2026-09-25")
        XCTAssertNil(store.applyGymCheckIn(wrongClient, now: today, calendar: calendar))
        XCTAssertNil(store.applyGymCheckIn(noGym, now: today, calendar: calendar))
        XCTAssertNil(store.applyGymCheckIn(checkIn, now: tomorrow, calendar: calendar))
        XCTAssertEqual(store.session, original)

        XCTAssertEqual(store.applyGymCheckIn(checkIn, now: today, calendar: calendar), original.id)
        let reopened = ActiveWorkoutSessionStore(clientEmail: "client@example.com", previewMode: true,
                                                 directory: directory)
        let updated = try XCTUnwrap(reopened.session)
        XCTAssertEqual(updated.snapshot.gymName, "New Gym")
        XCTAssertEqual(updated.snapshot.gymWasChosen, true)
        XCTAssertEqual(updated.drafts, original.drafts)
        XCTAssertEqual(updated.workout, original.workout)
        XCTAssertEqual(updated.snapshot.restoredRestTimerOverrides, original.snapshot.restoredRestTimerOverrides)
        XCTAssertTrue(store.isCurrentLogger(originalLogger, for: original.id))

        var manual = original
        manual.snapshot.gymName = "Home"
        manual.snapshot.gymWasChosen = true
        store.start(manual)
        XCTAssertNil(store.applyGymCheckIn(checkIn, now: today, calendar: calendar))
        XCTAssertEqual(store.session?.snapshot.gymName, "Home")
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

    func testSessionWarmUpSurvivesDraftRecoveryAndLogsEvenNameOnlyExercisesOnFinish() throws {
        let lift = Exercise(code: "CW01", name: "Lat Pulldown")
        let workingSet = WorkoutSetDraft(exercise: lift, setNumber: 1, weight: "80", reps: "10", isCompleted: true)
        let bike = WorkoutWarmUpExercise(name: "Stationary Bike", minutes: 1, seconds: 30)
        let mobility = WorkoutWarmUpExercise(name: "Open Book", sets: 2, reps: 8)
        let unused = WorkoutWarmUpExercise(name: "Bird Dog")
        let session = OfflineWorkoutSession(
            clientEmail: "client@example.com", entryDate: "2026-11-30", workoutTitle: "Pull Day",
            exercises: [lift], drafts: [workingSet],
            warmUpExercises: [bike, mobility, unused], loggedSetsOnly: true
        )
        var restored = try JSONDecoder().decode(OfflineWorkoutSession.self, from: JSONEncoder().encode(session))
        XCTAssertEqual(restored.warmUpExercises, [bike, mobility, unused])
        XCTAssertEqual(restored.restoredExercisesIncludingLoggedSets, [lift])
        XCTAssertEqual(restored.loggableSets.map(\.stableID), [workingSet.id])

        restored.isFinished = true
        let savedWarmUps = Array(restored.loggableSets.dropFirst())
        XCTAssertEqual(savedWarmUps.map(\.stableID), [bike.id, mobility.id, unused.id])
        XCTAssertEqual(savedWarmUps.map(\.setType), [.warmUp, .warmUp, .warmUp])
        XCTAssertTrue(savedWarmUps.allSatisfy(\.containsEntry))
        XCTAssertEqual(savedWarmUps.map(\.notes), ["1 min 30 sec", "2 sets · 8 reps", ""])
        XCTAssertEqual(savedWarmUps.map(\.reps), ["", "8", ""])
        XCTAssertEqual(savedWarmUps.map { Double($0.duration) }, [90, nil, nil])
        XCTAssertTrue(restored.remoteDeletionCandidateIDs(from: [bike.id, mobility.id]).isEmpty)
    }

    func testRecordedWarmUpCanFinishOfflineAndKeepItsOwnMetrics() throws {
        let warmUp = WorkoutWarmUpExercise(name: "Lat Pulldown", sets: 1, reps: 8, seconds: 20)
        let draft = OfflineWorkoutSession(
            clientEmail: "client@example.com", entryDate: "2026-11-30", workoutTitle: "Pull Day",
            exercises: [], drafts: [], warmUpExercises: [warmUp], isFinished: true, loggedSetsOnly: true
        )
        XCTAssertTrue(draft.containsEntry)
        XCTAssertNil(draft.saveValidationMessage)
        let unrecorded = OfflineWorkoutSession(
            clientEmail: draft.clientEmail, entryDate: draft.entryDate, workoutTitle: draft.workoutTitle,
            exercises: [], drafts: [], warmUpExercises: [WorkoutWarmUpExercise(name: "Open Book")],
            isFinished: true, loggedSetsOnly: true
        )
        XCTAssertNotNil(unrecorded.saveValidationMessage)

        let saved = try XCTUnwrap(WorkoutAnalysis.queuedHistory([draft], email: draft.clientEmail).first)
        XCTAssertEqual(saved.sessionID, draft.stableSessionID)
        XCTAssertEqual(saved.sessionWarmUpExercises.first?.durationSeconds, 20)
        XCTAssertEqual(saved.sessionWarmUpExercises.first?.completedAt, draft.updatedAt)
        XCTAssertEqual(saved.totalVolume, 0)
        XCTAssertEqual(saved.strengthSetCount, 0)
        XCTAssertEqual(WorkoutAnalysis(session: saved).metrics.map(\.title), ["Warm-up exercises"])

        let warmUpLog = try XCTUnwrap(draft.loggableSets.first)
        let warmUpRecord = WorkoutHistoryRecord(
            entryDate: draft.entryDate, workoutTitle: draft.workoutTitle, exerciseCode: warmUpLog.exerciseCode,
            exerciseName: warmUpLog.exerciseName, setNumber: warmUpLog.setNumber, weightUsed: 0,
            reps: 8, notes: warmUpLog.notes, setType: .warmUp, durationSeconds: 20
        )
        let workRecord = WorkoutHistoryRecord(
            entryDate: draft.entryDate, workoutTitle: draft.workoutTitle, exerciseCode: "A1",
            exerciseName: warmUpLog.exerciseName, setNumber: 1, weightUsed: 80, reps: 10, notes: nil, setType: .working
        )
        let history = WorkoutHistorySession(entryDate: draft.entryDate, workoutTitle: draft.workoutTitle,
                                            records: [warmUpRecord, workRecord])
        XCTAssertEqual(history.strengthSetCount, 1)
        XCTAssertEqual(history.totalVolume, 800)
        XCTAssertEqual(history.exercises.first?.records, [workRecord])
        XCTAssertEqual(history.sessionWarmUpExercises, [warmUpRecord])
        XCTAssertNil(try JSONDecoder().decode(OfflineWorkoutSession.self, from: JSONEncoder().encode(fixture().snapshot)).warmUpExercises)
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

    func testWatchHandoffIsDurableAndAReplayCannotReopenFinishedWorkout() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory,
                                               reminderScheduler: ReminderSchedulerSpy())
        let draft = fixture()
        let requestDate = Date()

        XCTAssertEqual(store.adoptWatchWorkout(draft, requestedAt: requestDate), .accepted)
        let restored = ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory,
                                                  reminderScheduler: ReminderSchedulerSpy())
        XCTAssertEqual(restored.session, draft)
        XCTAssertTrue(restored.hasAdoptedWatchWorkout(draft.id))

        restored.clear(sessionID: draft.id, finished: true)
        let afterFinish = ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory,
                                                     reminderScheduler: ReminderSchedulerSpy())
        XCTAssertTrue(afterFinish.hasFinishedWorkout(draft.id))
        XCTAssertEqual(afterFinish.adoptWatchWorkout(draft, requestedAt: requestDate), .accepted)
        XCTAssertNil(afterFinish.session)
    }

    func testRejectedWatchHandoffStaysRejectedAcrossRestartAndAllowsNewAttempt() {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let phone = fixture()
        let watch = fixture()
        let requestDate = Date()
        let store = ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory,
                                               reminderScheduler: ReminderSchedulerSpy())
        store.start(phone)
        XCTAssertEqual(store.adoptWatchWorkout(watch, requestedAt: requestDate), .conflictingWorkout)
        XCTAssertEqual(store.session?.id, phone.id)

        store.clear(sessionID: phone.id)
        let restored = ActiveWorkoutSessionStore(clientEmail: "client@example.com", directory: directory,
                                                  reminderScheduler: ReminderSchedulerSpy())
        XCTAssertEqual(restored.adoptWatchWorkout(watch, requestedAt: requestDate), .conflictingWorkout)
        XCTAssertNil(restored.session)
        XCTAssertEqual(restored.adoptWatchWorkout(watch, requestedAt: requestDate.addingTimeInterval(1)), .accepted)
        XCTAssertEqual(restored.session?.id, watch.id)
    }

    func testWatchHandoffPreservesUnloggedAndTimedRows() throws {
        let now = Date()
        let owner = SignedInAccount(id: UUID(), email: "client@example.com")
        var workout = FWBWatchLocalWorkout.start(accountID: owner.id.uuidString.lowercased(),
                                                 gym: "Downtown Gym", format: .superset, at: now)
        XCTAssertTrue(workout.addExercise(name: "Dumbbell Press"))
        XCTAssertTrue(workout.addExercise(name: "Plank", durationSeconds: 30))
        let press = try XCTUnwrap(workout.exercises.first)
        XCTAssertTrue(workout.logSet(exerciseID: press.id, setID: press.sets[0].id, weight: 25,
                                     reps: 8, durationSeconds: nil))

        let request = FWBWatchActiveWorkoutHandoff(workout: workout, requestedAt: now)
        let session = try XCTUnwrap(AppleCompanionCoordinator.activeWorkoutSnapshot(request, account: owner, now: now))
        XCTAssertEqual(session.id, workout.id)
        XCTAssertEqual(session.startedAt, now)
        XCTAssertEqual(session.snapshot.gymName, "Downtown Gym")
        XCTAssertEqual(session.customWorkoutFormatRaw, "superset")
        XCTAssertEqual(session.drafts.map(\.id), workout.exercises.flatMap(\.sets).map(\.id))
        XCTAssertEqual(session.drafts.map(\.isCompleted), [true, false])
        XCTAssertEqual(session.drafts.map(\.setType), [.working, .timed])
        XCTAssertEqual(session.drafts.last?.duration, "30.0")
        XCTAssertNil(AppleCompanionCoordinator.activeWorkoutSnapshot(request,
            account: SignedInAccount(id: UUID(), email: "other@example.com"), now: now))
    }

    func testWatchCircuitResumesAtTheSameExerciseAndRoundOnIPhone() throws {
        let now = Date()
        let owner = SignedInAccount(id: UUID(), email: "client@example.com")
        var workout = FWBWatchLocalWorkout.start(accountID: owner.id.uuidString.lowercased(),
                                                 gym: "", format: .circuit, at: now)
        for name in ["Press", "Row", "Squat"] {
            XCTAssertTrue(workout.addExercise(name: name))
            XCTAssertTrue(workout.addSet(exerciseID: try XCTUnwrap(workout.exercises.last).id))
        }
        for _ in 0..<4 {
            let next = try XCTUnwrap(workout.nextSet)
            XCTAssertTrue(workout.logSet(exerciseID: next.exercise.id, setID: next.set.id, weight: 25,
                                         reps: 8, durationSeconds: nil))
        }

        let request = FWBWatchActiveWorkoutHandoff(workout: workout, requestedAt: now)
        let session = try XCTUnwrap(AppleCompanionCoordinator.activeWorkoutSnapshot(request, account: owner, now: now))
        let sections = WorkoutSequencePlanner.sections(exercises: session.snapshot.restoredExercisesIncludingLoggedSets,
                                                       assignments: session.snapshot.restoredGroupAssignments)
        let step = try XCTUnwrap(WorkoutSequencePlanner.guidedStep(sections: sections, drafts: session.drafts))
        let nextOnWatch = try XCTUnwrap(workout.nextSet)
        let nextOnPhone = try XCTUnwrap(session.drafts.first { $0.exerciseName == step.exerciseName && $0.setNumber == step.round })

        XCTAssertEqual(session.customWorkoutFormatRaw, "circuit")
        XCTAssertEqual(step.round, 2)
        XCTAssertEqual(step.position, 2)
        XCTAssertEqual(step.exerciseCount, 3)
        XCTAssertEqual(nextOnPhone.id, nextOnWatch.set.id)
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
                         restTimerOverrides: [String: Int] = [:],
                         date: Date = Date(timeIntervalSince1970: 1_790_000_000)) -> ActiveWorkoutSession {
        let exercise = Exercise(code: "CW01", name: "Press", prescription: "3 x 8", rest: "90 sec",
                                instructions: ["Move slowly."], video: "https://example.com/demo.mp4")
        let blank = Exercise(code: "CW02", name: "", prescription: "3 sets")
        let assignments = [exercise.id: WorkoutGroupAssignment(id: "A", kind: .superset, label: "Superset A")]
        let drafts = [
            WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: weight, reps: "8", effortScale: .rir, effort: "2", isCompleted: true),
            WorkoutSetDraft(exercise: exercise, setNumber: 2, weight: "42.5", reps: "6", notes: "Unlogged entry"),
            WorkoutSetDraft(exercise: blank, setNumber: 1)
        ]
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
