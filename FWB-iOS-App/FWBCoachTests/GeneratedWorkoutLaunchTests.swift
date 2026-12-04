import XCTest
@testable import FWBCoach

final class GeneratedWorkoutLaunchTests: XCTestCase {
    func testProgramPlacesCardioOutsideTheStrengthGroup() throws {
        let plan = try fixturePlan()
        let before = GeneratedWorkoutLaunch(plan: plan, format: .circuit, cardioPlacement: .before)
        let after = GeneratedWorkoutLaunch(plan: plan, format: .circuit, cardioPlacement: .after)
        let cardio = try XCTUnwrap(before.workout.exercises.first)
        XCTAssertEqual(cardio.code, "CARDIO")
        XCTAssertEqual(after.workout.exercises.last?.code, "CARDIO")
        XCTAssertEqual(before.estimatedMinutes, plan.estimatedMinutes + 5)
        XCTAssertEqual(GeneratedWorkoutLoggerPreparation.initialSetType(for: cardio), .timed)
        XCTAssertNil(WorkoutSequencePlanner.inferredAssignments(for: before.workout)[cardio.id])
    }

    func testCopiedMixedWorkoutKeepsCardioWithEmptyTimeAndDistance() throws {
        let cardio = WorkoutHistoryRecord(
            entryDate: "2026-10-08", workoutTitle: "Lift and run", exerciseCode: "CARDIO",
            exerciseName: "Run", setNumber: 1, weightUsed: 5, reps: 0.4, notes: nil,
            setType: .timed, durationSeconds: 300
        )
        let lift = WorkoutHistoryRecord(
            entryDate: "2026-10-08", workoutTitle: "Lift and run", exerciseCode: "A",
            exerciseName: "Bench Press", setNumber: 1, weightUsed: 85, reps: 10, notes: nil
        )
        let session = WorkoutHistorySession(entryDate: "2026-10-08", workoutTitle: "Lift and run", records: [lift, cardio])
        let copy = WorkoutHistoryCopyPlan(session: session)
        let rows = WorkoutHistoryCopyPlan.seedDrafts(session: session, exercises: copy.workout.exercises)
        let row = try XCTUnwrap(rows.first(where: { $0.exerciseCode == "CARDIO" }))
        XCTAssertEqual(row.setType, .timed)
        XCTAssertTrue(row.duration.isEmpty)
        XCTAssertTrue(row.reps.isEmpty)
        XCTAssertFalse(row.isCompleted)
    }

    func testSavedRoutineUsesOrderedExerciseNamesFromLegacyLog() throws {
        func record(_ code: String, _ name: String, order: Int, set: Int = 1,
                    setType: WorkoutSetType? = nil) -> WorkoutHistoryRecord {
            WorkoutHistoryRecord(
                entryDate: "2026-10-08", workoutTitle: "Strength", exerciseCode: code,
                exerciseName: name, exerciseOrder: order, setNumber: set,
                weightUsed: 85, reps: 10, notes: "Keep with the original workout",
                setType: setType, durationSeconds: setType == .timed ? 300 : nil
            )
        }
        let session = WorkoutHistorySession(entryDate: "2026-10-08", workoutTitle: "Strength", records: [
            record("A1", "Barbell Row", order: 3),
            record("B1", "Incline Bench Press (Barbell)", order: 1),
            record("B2", "Incline Bench Press", order: 1, set: 2),
            record("WARMUP", "Session warm-up", order: 0),
            record("CARDIO", "Imported Treadmill Summary", order: 2),
            record("CARDIO", "Jump Rope", order: 4, setType: .timed),
        ])
        XCTAssertNil(session.sessionID)

        let names = session.plannedRoutineExerciseNames(using: ExerciseHistoryIdentity())
        XCTAssertEqual(names, ["Incline Barbell Bench Press", "Barbell Row", "Jump Rope"])
        let routine = try XCTUnwrap(GeneratedWorkoutLaunch(routineTitle: "Strength Routine", exerciseNames: names))
        XCTAssertTrue(routine.isPlannedRoutine)
        XCTAssertEqual(routine.workout.exercises.map(\.name), names)
        XCTAssertEqual(routine.workout.exercises.map(\.prescription), ["1 set", "1 set", "1 set"])
        XCTAssertTrue(routine.workout.exercises.allSatisfy { $0.rest.isEmpty && $0.instructions.isEmpty })
        XCTAssertTrue(session.records.allSatisfy { $0.weightUsed == 85 && $0.reps == 10 })
    }

    func testGeneratedSetChoicesSurviveSavedLaunchAndCalendar() throws {
        let launch = GeneratedWorkoutLaunch(plan: try fixturePlan(), format: .single,
                                            warmUpCount: 0, workingSetCount: 5)
        let restored = try JSONDecoder().decode(GeneratedWorkoutLaunch.self,
                                                from: JSONEncoder().encode(launch))
        XCTAssertEqual(restored.warmUpCount, 0)
        XCTAssertEqual(restored.workingSetCount, 5)
        XCTAssertTrue(restored.workout.exercises.allSatisfy { $0.prescription.contains("x 5 sets") })

        let calendar = try JSONDecoder().decode(CalendarWorkoutPlan.self,
            from: JSONEncoder().encode(CalendarWorkoutPlan(restored)))
        XCTAssertEqual(calendar.warmUpCount, 0)
        XCTAssertEqual(calendar.workingSetCount, 5)
        XCTAssertEqual(calendar.workout.id, launch.id)

        var oldJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(launch)) as? [String: Any])
        oldJSON.removeValue(forKey: "warmUpCount")
        oldJSON.removeValue(forKey: "workingSetCount")
        let legacy = try JSONDecoder().decode(GeneratedWorkoutLaunch.self,
            from: JSONSerialization.data(withJSONObject: oldJSON))
        XCTAssertNil(legacy.warmUpCount)
        XCTAssertNil(legacy.workingSetCount)
        XCTAssertFalse(legacy.isPlannedRoutine)
    }

    func testCalendarCanScheduleCopiedLogAndBlankCustomWorkout() throws {
        let loggedSet = WorkoutHistoryRecord(
            entryDate: "2026-10-08", workoutTitle: "Upper Body", exerciseCode: "B01",
            exerciseName: "Bench Press", setNumber: 1, weightUsed: 135,
            reps: 8, notes: "steady", updatedAt: Date(timeIntervalSince1970: 1_760_000_000)
        )
        let history = WorkoutHistorySession(
            entryDate: "2026-10-08", workoutTitle: "Upper Body", records: [loggedSet]
        )
        let copied = CalendarWorkoutPlan(historySession: history)
        let restored = try JSONDecoder().decode(
            CalendarWorkoutPlan.self, from: JSONEncoder().encode(copied)
        )
        XCTAssertEqual(restored.source, .history)
        XCTAssertEqual(restored.displayTitle, "Upper Body")
        let seedSession = try XCTUnwrap(restored.seedSession)
        XCTAssertEqual(seedSession.records.first?.weightUsed, 135)
        XCTAssertEqual(seedSession.records.first?.reps, 8)
        XCTAssertEqual(seedSession.records.first?.notes, "steady")
        XCTAssertEqual(restored.workout.exercises.map(\.name), ["Bench Press"])
        let draft = try XCTUnwrap(WorkoutHistoryCopyPlan.seedDrafts(
            session: seedSession, exercises: restored.workout.exercises
        ).first)
        XCTAssertTrue(draft.weight.isEmpty)
        XCTAssertTrue(draft.reps.isEmpty)
        XCTAssertTrue(draft.notes.isEmpty)
        XCTAssertFalse(draft.isCompleted)

        let custom = CalendarWorkoutPlan.custom()
        XCTAssertEqual(custom.sourceLabel, "Custom workout")
        XCTAssertEqual(custom.displayTitle, "Custom Workout")
        XCTAssertEqual(custom.workout.title.fwbWorkoutDisplayTitle, "Custom Workout")
        XCTAssertNotEqual(custom.workout.title, CalendarWorkoutPlan.custom().workout.title)
        XCTAssertTrue(custom.workout.exercises.isEmpty)
        XCTAssertNil(custom.seedSession)
    }

    func testCloudPlanOutboxKeepsLatestOfflineMutationAndDeleteTombstone() throws {
        let email = "cloud-plan-\(UUID())@example.com"
        let launch = GeneratedWorkoutLaunch(plan: try fixturePlan())
        try WorkoutCloudJournal.recordPlan(launch, deleted: false, email: email)
        let inFlight = try XCTUnwrap(WorkoutCloudJournal.plans(email: email).first)
        try WorkoutCloudJournal.recordPlan(launch, deleted: true, email: email)
        try WorkoutCloudJournal.removePlan(inFlight, email: email)
        let pending = try WorkoutCloudJournal.plans(email: email)
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending.first?.id, launch.id)
        XCTAssertEqual(pending.first?.isDeleted, true)
        try WorkoutCloudJournal.removePlan(pending[0], email: email)
        XCTAssertTrue(try WorkoutCloudJournal.plans(email: email).isEmpty)
    }

    func testCloudWeeklyProgramOutboxPreservesKindAndLatestDeletion() throws {
        let email = "cloud-weekly-\(UUID())@example.com"
        let launch = GeneratedWorkoutLaunch(plan: try fixturePlan())
        let program = GeneratedWorkoutProgram(
            id: UUID(), createdAt: Date(), answers: .init(),
            sessions: [.init(weekday: 0, launch: launch)]
        )
        try WorkoutCloudJournal.recordProgram(program, deleted: false, email: email)
        let inFlight = try XCTUnwrap(WorkoutCloudJournal.plans(email: email).first)
        XCTAssertEqual(inFlight.planKind, "program")
        XCTAssertEqual(try WorkoutCloudJournal.decode(GeneratedWorkoutProgram.self, json: inFlight.snapshotJSON), program)
        try WorkoutCloudJournal.recordProgram(program, deleted: true, email: email)
        try WorkoutCloudJournal.removePlan(inFlight, email: email)
        let pending = try XCTUnwrap(WorkoutCloudJournal.plans(email: email).first)
        XCTAssertEqual(pending.planKind, "program")
        XCTAssertTrue(pending.isDeleted)
    }

    func testCloudScheduleOutboxTracksMoveAndRemoval() throws {
        let email = "cloud-schedule-\(UUID())@example.com"
        let plan = CalendarWorkoutPlan(Workout(title: "Coach day"), source: .assigned)
        let original = CalendarWorkoutEntry(date: "2026-10-07", plan: plan)
        var moved = original
        moved.date = "2026-10-09"
        try WorkoutCloudJournal.recordScheduleChanges(old: [], new: [original], email: email)
        let inFlight = try XCTUnwrap(WorkoutCloudJournal.schedules(email: email).first)
        try WorkoutCloudJournal.recordScheduleChanges(old: [original], new: [moved], email: email)
        try WorkoutCloudJournal.removeSchedule(inFlight, email: email)
        var pending = try WorkoutCloudJournal.schedules(email: email)
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending.first?.plannedDate, "2026-10-09")
        XCTAssertEqual(pending.first?.isDeleted, false)
        try WorkoutCloudJournal.recordScheduleChanges(old: [moved], new: [], email: email)
        pending = try WorkoutCloudJournal.schedules(email: email)
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending.first?.isDeleted, true)
        try WorkoutCloudJournal.removeSchedule(pending[0], email: email)
        XCTAssertTrue(try WorkoutCloudJournal.schedules(email: email).isEmpty)
    }

    @MainActor
    func testRecoveryLaunchKeepsTimeTargetsAndCanResumeWithoutRecordingActivity() throws {
        for focus: WorkoutGenerationFocus in [.recoveryUpper, .recoveryLower, .recoveryFull] {
            let plan = try WorkoutGenerator.generate(
                library: WorkoutGeneratorAuditRootView.library, history: [],
                preferences: WorkoutGenerationPreferences(focus: focus, equipment: [.bodyweight], minutes: 20), seed: 1
            )
            let launch = GeneratedWorkoutLaunch(plan: plan)
            let restored = try JSONDecoder().decode(GeneratedWorkoutLaunch.self, from: JSONEncoder().encode(launch))
            XCTAssertEqual(restored, launch)
            XCTAssertEqual(restored.workout.title.fwbWorkoutDisplayTitle, focus.title)
            XCTAssertEqual(restored.workout.exercises.count, plan.exercises.count)
            for (exercise, generated) in zip(restored.workout.exercises, plan.exercises) {
                XCTAssertEqual(exercise.prescription, generated.prescription)
                XCTAssertEqual(exercise.rest, generated.rest)
                XCTAssertTrue((1...2).contains(generated.sets))
                if generated.prescription.contains("sec") {
                    XCTAssertEqual(GeneratedWorkoutLoggerPreparation.initialSetType(for: exercise), .timed)
                }
                let draft = WorkoutSetDraft(exercise: exercise, setNumber: 1)
                XCTAssertFalse(draft.containsEntry)
                XCTAssertFalse(draft.isCompleted)
            }
        }
    }

    func testGeneratedTimingSelectsDurationWithoutTreatingRestAsTarget() {
        for prescription in ["30 sec x 3 sets", "20 sec/side x 2 sets", "1 min x 2 sets"] {
            XCTAssertEqual(GeneratedWorkoutLoggerPreparation.initialSetType(for: Exercise(code: "CW01", name: "Hold", prescription: prescription, rest: "60 sec")), .timed)
        }
        XCTAssertEqual(GeneratedWorkoutLoggerPreparation.initialSetType(for: Exercise(code: "CW01", name: "Press", prescription: "8-12 reps x 3 sets", rest: "60 sec")), .working)
    }

    func testRemoteResumeKeepsUnloggedExercisesAndOriginalMetadata() throws {
        let original = GeneratedWorkoutLaunch(plan: try fixturePlan()).workout.exercises[0]
        let unlogged = Exercise(code: "CW02", name: "Squat", prescription: "10 reps x 2 sets", rest: "90 sec")
        let record = try logRecord(code: original.code, name: original.name.uppercased())
        let restored = GeneratedWorkoutLoggerPreparation.restoredExercises(originals: [original, unlogged], records: [record])
        XCTAssertEqual(restored.count, 2)
        XCTAssertEqual(restored.first?.prescription, original.prescription)
        XCTAssertEqual(restored.first?.rest, original.rest)
        XCTAssertEqual(restored.first?.instructions, original.instructions)
        XCTAssertEqual(restored.first?.video, original.video)
        XCTAssertEqual(restored.last, unlogged)
    }

    func testRemoteResumeHonorsRenamesAndManualAdditions() throws {
        let original = GeneratedWorkoutLaunch(plan: try fixturePlan()).workout.exercises[0]
        let restored = GeneratedWorkoutLoggerPreparation.restoredExercises(originals: [original], records: [
            try logRecord(code: original.code, name: "Renamed Exercise"),
            try logRecord(code: "CW03", name: "Manual Addition")
        ])
        XCTAssertEqual(restored.map(\.name), ["Renamed Exercise", "Manual Addition"])
        XCTAssertEqual(restored.first?.prescription, "Custom")
        XCTAssertEqual(restored.first?.video, "")
    }

    func testCompletedResumeDoesNotRestoreRemovedExercises() throws {
        let original = GeneratedWorkoutLaunch(plan: try fixturePlan()).workout.exercises[0]
        let removed = Exercise(code: "CW02", name: "Squat", prescription: "10 reps x 2 sets")
        let restored = GeneratedWorkoutLoggerPreparation.restoredExercises(
            originals: [original, removed], records: [try logRecord(code: original.code, name: original.name)], isCompleted: true
        )
        XCTAssertEqual(restored, [original])
        XCTAssertEqual(GeneratedWorkoutLoggerPreparation.restoredExercises(originals: [original], records: [], isCompleted: true), [])
    }

    func testUploadedDemoRemainsAvailableInLogger() {
        let approved = "https://project.supabase.co/storage/v1/object/public/exercise-videos/demo.mp4"
        XCTAssertEqual(Exercise(code: "CW01", name: "Press", video: approved).demoURL?.absoluteString, approved)
        let unapproved = "https://project.supabase.co/storage/v1/object/public/private-files/demo.mp4"
        XCTAssertNotEqual(Exercise(code: "CW01", name: "Press", video: unapproved).demoURL?.absoluteString, unapproved)
    }

    func testSamePlanCreatesDistinctLogsAndReadableTitles() throws {
        let plan = try fixturePlan()
        let first = GeneratedWorkoutLaunch(plan: plan)
        let second = GeneratedWorkoutLaunch(plan: plan)
        XCTAssertNotEqual(first.workout.title, second.workout.title)
        XCTAssertNotEqual(
            OfflineWorkoutSession.id(clientEmail: "client@example.com", entryDate: "2026-09-25", workoutTitle: first.workout.title),
            OfflineWorkoutSession.id(clientEmail: "client@example.com", entryDate: "2026-09-25", workoutTitle: second.workout.title)
        )
        XCTAssertEqual(first.workout.title.fwbWorkoutDisplayTitle, plan.title)
        XCTAssertEqual(first.workout.format, "custom")
    }

    func testPlannedRoutineRoundTripPreservesOrderAndUsesFreshLogIdentity() throws {
        let routine = try XCTUnwrap(GeneratedWorkoutLaunch(
            routineTitle: "  Strength day  ",
            exerciseNames: [" Squat ", "Cable Row", "Squat"],
            createdAt: Date(timeIntervalSince1970: 100)
        ))
        let restored = try JSONDecoder().decode(GeneratedWorkoutLaunch.self, from: JSONEncoder().encode(routine))
        XCTAssertEqual(restored, routine)
        XCTAssertTrue(restored.isPlannedRoutine)
        XCTAssertEqual(restored.title, "Strength day")
        XCTAssertEqual(restored.format, .single)
        XCTAssertEqual(restored.warmUpCount, 0)
        XCTAssertEqual(restored.workingSetCount, 1)

        let first = restored.newRoutineWorkout()
        let second = restored.newRoutineWorkout()
        XCTAssertEqual(first.exercises.map(\.name), ["Squat", "Cable Row", "Squat"])
        XCTAssertEqual(first.exercises.map(\.code), ["CW01", "CW02", "CW03"])
        XCTAssertEqual(first.exercises.map(\.prescription), ["1 set", "1 set", "1 set"])
        XCTAssertEqual(first.exercises, second.exercises)
        XCTAssertEqual(first.title.fwbWorkoutDisplayTitle, "Strength day")
        XCTAssertEqual(second.title.fwbWorkoutDisplayTitle, "Strength day")
        XCTAssertNotEqual(first.id, restored.id)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNotEqual(
            OfflineWorkoutSession.id(clientEmail: "client@example.com", entryDate: "2026-09-25", workoutTitle: first.title),
            OfflineWorkoutSession.id(clientEmail: "client@example.com", entryDate: "2026-09-25", workoutTitle: second.title)
        )
    }

    func testPlannedRoutineRequiresTitleAndExercise() {
        XCTAssertNil(GeneratedWorkoutLaunch(routineTitle: "  ", exerciseNames: ["Squat"]))
        XCTAssertNil(GeneratedWorkoutLaunch(routineTitle: "Strength day", exerciseNames: ["  "]))
        XCTAssertNil(GeneratedWorkoutLaunch(routineTitle: String(repeating: "a", count: 81), exerciseNames: ["Squat"]))
        XCTAssertNil(GeneratedWorkoutLaunch(routineTitle: "Superset", exerciseNames: ["Squat"], format: .superset))
        XCTAssertNil(GeneratedWorkoutLaunch(routineTitle: "Circuit", exerciseNames: ["Squat", "Row"], format: .circuit))
    }

    func testPlannedRoutineFormatSurvivesSavingAndOpensInLoggerOrder() throws {
        let names = ["Squat", "Cable Row", "Bench Press", "Leg Press", "Calf Raise"]
        for format in [CustomWorkoutFormat.superset, .circuit] {
            let routine = try XCTUnwrap(GeneratedWorkoutLaunch(
                routineTitle: "Strength day", exerciseNames: names, format: format
            ))
            let restored = try JSONDecoder().decode(GeneratedWorkoutLaunch.self, from: JSONEncoder().encode(routine))
            let workout = restored.newRoutineWorkout()
            let assignments = WorkoutSequencePlanner.inferredAssignments(for: workout)
            let sections = WorkoutSequencePlanner.sections(exercises: workout.exercises, assignments: assignments)
            let expectedGroups = format == .circuit ? [names] : [Array(names[0..<2]), Array(names[2..<4]), [names[4]]]

            XCTAssertEqual(restored.format, format)
            XCTAssertEqual(workout.format, format.rawValue)
            XCTAssertEqual(workout.exercises.map(\.name), names)
            XCTAssertEqual(sections.map { $0.exercises.map(\.name) }, expectedGroups)
            XCTAssertEqual(restored.exercises.map(\.groupID), workout.exercises.map { assignments[$0.id]?.id })
            XCTAssertEqual(restored.workingSetCount, 1)
            XCTAssertEqual(restored.warmUpCount, 0)
        }
    }

    func testUpdatingAPlannedRoutinePreservesItsIdentityAndAccountScope() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GeneratedWorkoutLaunchStore(directory: directory)
        let routine = try XCTUnwrap(GeneratedWorkoutLaunch(
            routineTitle: "Strength day", exerciseNames: ["Squat", "Cable Row"]
        ))
        try store.save(routine, clientEmail: " CLIENT@example.com ")
        XCTAssertEqual(try store.load(clientEmail: "client@example.com"), [routine])

        let updated = try XCTUnwrap(GeneratedWorkoutLaunch(
            routineTitle: "Legs first",
            exerciseNames: ["Leg Press", "Cable Row", "Squat"],
            createdAt: routine.createdAt,
            id: routine.id
        ))
        try store.save(updated, clientEmail: "client@example.com")

        let reopened = GeneratedWorkoutLaunchStore(directory: directory)
        XCTAssertEqual(try reopened.load(clientEmail: "client@example.com"), [updated])
        XCTAssertTrue(try reopened.load(clientEmail: "other@example.com").isEmpty)
    }

    func testPlannedRoutineOrderKeepsSavedRanksAndAppendsNewRoutinesInTheirInputOrder() throws {
        let suite = "planned-routine-order-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let routines = try ["First", "Second", "Third", "Fourth"].map { title in
            try XCTUnwrap(GeneratedWorkoutLaunch(routineTitle: title, exerciseNames: ["Squat"]))
        }
        let defaultOrder = PlannedRoutineOrder.load(clientEmail: "client@example.com", defaults: defaults)
        XCTAssertEqual(PlannedRoutineOrder.applying(defaultOrder, to: routines), routines)

        let saved = [routines[3].id, UUID(), routines[1].id, routines[3].id]
        PlannedRoutineOrder.save(saved, clientEmail: " CLIENT@example.com ", defaults: defaults)

        let reopenedDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let reopenedOrder = PlannedRoutineOrder.load(clientEmail: "client@example.com", defaults: reopenedDefaults)
        XCTAssertEqual(reopenedOrder, saved)
        XCTAssertEqual(PlannedRoutineOrder.applying(reopenedOrder, to: routines),
                       [routines[3], routines[1], routines[0], routines[2]])
        XCTAssertTrue(PlannedRoutineOrder.load(clientEmail: "other@example.com", defaults: reopenedDefaults).isEmpty)
    }

    func testRoundTripPreservesDateIdentityAndPrescription() throws {
        let launch = GeneratedWorkoutLaunch(plan: try fixturePlan(), createdAt: Date(timeIntervalSince1970: 1_790_000_000))
        let restored = try JSONDecoder().decode(GeneratedWorkoutLaunch.self, from: JSONEncoder().encode(launch))
        XCTAssertEqual(restored, launch)
        XCTAssertEqual(restored.workout, launch.workout)
        let exercise = try XCTUnwrap(restored.workout.exercises.first)
        XCTAssertEqual(exercise.code, "CW01")
        XCTAssertEqual(exercise.prescription, "8-12 reps x 3 sets")
        XCTAssertEqual(exercise.rest, "75 sec")
        XCTAssertEqual(exercise.instructions, ["Move with control."])
        XCTAssertEqual(exercise.video, "https://www.youtube.com/watch?v=abc123")
        let draft = WorkoutSetDraft(exercise: exercise, setNumber: 1)
        XCTAssertFalse(draft.isCompleted)
        XCTAssertFalse(draft.containsEntry)
    }

    func testStoreRetainsSessionsAndSeparatesClients() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GeneratedWorkoutLaunchStore(directory: directory)
        let plan = try fixturePlan()
        let first = GeneratedWorkoutLaunch(plan: plan, createdAt: Date(timeIntervalSince1970: 100))
        let second = GeneratedWorkoutLaunch(plan: plan, createdAt: Date(timeIntervalSince1970: 200))
        try store.save(first, clientEmail: " CLIENT@example.com ")
        try store.save(second, clientEmail: "client@example.com")
        try store.save(second, clientEmail: "client@example.com")
        XCTAssertEqual(try store.load(clientEmail: "CLIENT@example.com"), [second, first])
        XCTAssertEqual(try store.load(clientEmail: "other@example.com"), [])
        XCTAssertThrowsError(try store.save(first, clientEmail: "  "))
    }

    func testCorruptStoreIsNotOverwrittenWhenSaving() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GeneratedWorkoutLaunchStore(directory: directory)
        let launch = GeneratedWorkoutLaunch(plan: try fixturePlan())
        try store.save(launch, clientEmail: "client@example.com")
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        let corrupt = Data("invalid-json".utf8)
        try corrupt.write(to: file)
        XCTAssertThrowsError(try store.load(clientEmail: "client@example.com"))
        XCTAssertThrowsError(try store.save(launch, clientEmail: "client@example.com"))
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
    }

    func testLegacyLaunchJSONWithoutArchiveFieldStillDecodesAsActive() throws {
        let launch = GeneratedWorkoutLaunch(plan: try fixturePlan(), createdAt: Date(timeIntervalSince1970: 100))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(launch)) as? [String: Any])
        json.removeValue(forKey: "archivedAt")
        let legacy = try JSONSerialization.data(withJSONObject: json)
        let restored = try JSONDecoder().decode(GeneratedWorkoutLaunch.self, from: legacy)
        XCTAssertEqual(restored, launch)
        XCTAssertNil(restored.archivedAt)
        XCTAssertFalse(restored.isArchived)
        XCTAssertEqual(restored.workout, launch.workout)
    }

    func testArchiveRestoreRoundTripPreservesTheSavedWorkoutAndItsIdentity() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GeneratedWorkoutLaunchStore(directory: directory)
        let launch = GeneratedWorkoutLaunch(plan: try fixturePlan(), createdAt: Date(timeIntervalSince1970: 100))
        try store.save(launch, clientEmail: "client@example.com")
        let archived = try XCTUnwrap(store.setArchived(true, id: launch.id, clientEmail: " CLIENT@example.com ").first)
        XCTAssertTrue(archived.isArchived)
        XCTAssertNotNil(archived.archivedAt)
        XCTAssertEqual(archived.id, launch.id)
        XCTAssertEqual(archived.title, launch.title)
        XCTAssertEqual(archived.createdAt, launch.createdAt)
        XCTAssertEqual(archived.estimatedMinutes, launch.estimatedMinutes)
        XCTAssertEqual(archived.exercises, launch.exercises)
        XCTAssertEqual(archived.workout, launch.workout)
        let reopened = GeneratedWorkoutLaunchStore(directory: directory)
        XCTAssertEqual(try reopened.load(clientEmail: "client@example.com"), [archived])
        // A repeated archive preserves the original archive timestamp.
        XCTAssertEqual(try reopened.setArchived(true, id: launch.id, clientEmail: "client@example.com"), [archived])
        XCTAssertEqual(try reopened.setArchived(false, id: launch.id, clientEmail: "client@example.com"), [launch])
        XCTAssertEqual(try store.load(clientEmail: "client@example.com"), [launch])
        XCTAssertFalse(try XCTUnwrap(store.load(clientEmail: "client@example.com").first).isArchived)
    }

    func testArchivingOneLaunchPreservesOtherLaunchesAndTheirOrder() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GeneratedWorkoutLaunchStore(directory: directory)
        let plan = try fixturePlan()
        let older = GeneratedWorkoutLaunch(plan: plan, createdAt: Date(timeIntervalSince1970: 100))
        let newer = GeneratedWorkoutLaunch(plan: plan, createdAt: Date(timeIntervalSince1970: 200))
        try store.save(older, clientEmail: "client@example.com")
        try store.save(newer, clientEmail: "client@example.com")
        let result = try store.setArchived(true, id: older.id, clientEmail: "client@example.com")
        XCTAssertEqual(result.map(\.id), [newer.id, older.id])
        XCTAssertEqual(result.first, newer)
        XCTAssertTrue(result.last?.isArchived == true)
        // Loading remains inclusive; the UI owns its active/archived filter.
        XCTAssertEqual(try store.load(clientEmail: "client@example.com"), result)
        XCTAssertEqual(result.filter { !$0.isArchived }, [newer])
    }

    func testDeleteRemovesOnlyTheExactLaunchAndLeavesOtherAccountUntouched() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GeneratedWorkoutLaunchStore(directory: directory)
        let plan = try fixturePlan()
        let first = GeneratedWorkoutLaunch(plan: plan, createdAt: Date(timeIntervalSince1970: 100))
        let second = GeneratedWorkoutLaunch(plan: plan, createdAt: Date(timeIntervalSince1970: 200))
        try store.save(first, clientEmail: "client@example.com")
        try store.save(second, clientEmail: "client@example.com")
        try store.save(first, clientEmail: "other@example.com")
        try store.setArchived(true, id: first.id, clientEmail: "client@example.com")
        XCTAssertEqual(try store.delete(id: first.id, clientEmail: "CLIENT@example.com"), [second])
        XCTAssertEqual(try store.load(clientEmail: "client@example.com"), [second])
        XCTAssertEqual(try store.load(clientEmail: "other@example.com"), [first])
        XCTAssertEqual(try store.delete(id: first.id, clientEmail: "client@example.com"), [second])
        XCTAssertEqual(try store.delete(id: second.id, clientEmail: "client@example.com"), [])
        XCTAssertEqual(try store.load(clientEmail: "client@example.com"), [])
        XCTAssertEqual(try store.load(clientEmail: "other@example.com"), [first])
    }

    func testMissingIDsAreNoOpsAndMissingAccountIsRejected() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GeneratedWorkoutLaunchStore(directory: directory)
        let id = UUID()
        XCTAssertEqual(try store.setArchived(true, id: id, clientEmail: "client@example.com"), [])
        XCTAssertEqual(try store.delete(id: id, clientEmail: "client@example.com"), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        let launch = GeneratedWorkoutLaunch(plan: try fixturePlan())
        try store.save(launch, clientEmail: "client@example.com")
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        let before = try Data(contentsOf: file)
        XCTAssertEqual(try store.setArchived(true, id: id, clientEmail: "client@example.com"), [launch])
        XCTAssertEqual(try store.setArchived(false, id: id, clientEmail: "client@example.com"), [launch])
        XCTAssertEqual(try store.delete(id: id, clientEmail: "client@example.com"), [launch])
        XCTAssertEqual(try Data(contentsOf: file), before)
        for operation in [
            { try store.setArchived(true, id: launch.id, clientEmail: "  ") },
            { try store.delete(id: launch.id, clientEmail: "  ") }
        ] {
            XCTAssertThrowsError(try operation()) { error in
                guard case GeneratedWorkoutLaunchStore.StoreError.missingClient = error else {
                    return XCTFail("Expected missing-client failure")
                }
            }
        }
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testCorruptArchiveStoreIsNotOverwrittenByArchiveRestoreOrDelete() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GeneratedWorkoutLaunchStore(directory: directory)
        let launch = GeneratedWorkoutLaunch(plan: try fixturePlan())
        try store.save(launch, clientEmail: "client@example.com")
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        let corrupt = Data("invalid-json".utf8)
        try corrupt.write(to: file)
        XCTAssertThrowsError(try store.setArchived(true, id: launch.id, clientEmail: "client@example.com"))
        XCTAssertThrowsError(try store.setArchived(false, id: launch.id, clientEmail: "client@example.com"))
        XCTAssertThrowsError(try store.delete(id: launch.id, clientEmail: "client@example.com"))
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
    }

    func testArchiveAndDeleteWriteFailuresLeaveTheOriginalFileIntact() throws {
        let directory = temporaryDirectory()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let store = GeneratedWorkoutLaunchStore(directory: directory)
        let launch = GeneratedWorkoutLaunch(plan: try fixturePlan())
        try store.save(launch, clientEmail: "client@example.com")
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        let before = try Data(contentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        XCTAssertThrowsError(try store.setArchived(true, id: launch.id, clientEmail: "client@example.com"))
        XCTAssertThrowsError(try store.delete(id: launch.id, clientEmail: "client@example.com"))
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(try store.load(clientEmail: "client@example.com"), [launch])
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("generated-archive-\(UUID().uuidString)")
    }

    private func fixturePlan() throws -> GeneratedWorkoutPlan {
        try WorkoutGenerator.generate(library: [ApprovedExercise(
            id: UUID(), name: "Dumbbell Floor Press", aliases: [], primaryMuscle: "chest", secondaryMuscles: [],
            equipment: "dumbbell", difficulty: "beginner", movementPattern: "horizontal_push",
            defaultSets: 3, defaultReps: "8-12", defaultRestSeconds: 75, substitutionGroup: "chest",
            demoURL: "https://www.youtube.com/watch?v=abc123", instructions: "Move with control."
        )], history: [], preferences: WorkoutGenerationPreferences(focus: .chest), seed: 1)
    }

    private func logRecord(code: String, name: String) throws -> WorkoutLogRecord {
        let data = try JSONSerialization.data(withJSONObject: [
            "exercise_code": code, "exercise_name": name,
            "set_number": 1, "weight_used": 20, "reps": 10
        ])
        return try JSONDecoder().decode(WorkoutLogRecord.self, from: data)
    }
}
