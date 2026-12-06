import XCTest
@testable import FWBCoach

final class WorkoutShareContentTests: XCTestCase {
    func testOnlyChosenWorkoutDetailsReachTheCard() {
        let source = savedSummary(gymName: "  Club   Studio ")

        let gym = source.selectingWorkoutContent(.gymOnly)
        XCTAssertEqual(gym.headline, "Club Studio")
        XCTAssertTrue(gym.stats.isEmpty)
        XCTAssertTrue(gym.exercises.isEmpty)
        XCTAssertTrue(gym.message.isEmpty)
        XCTAssertNil(gym.workoutDate)
        XCTAssertNil(gym.workoutFormat)

        let stats = source.selectingWorkoutContent(.statsOnly)
        XCTAssertEqual(stats.headline, "Workout Stats")
        XCTAssertEqual(stats.stats.map(\.title), ["DURATION", "SETS", "VOLUME"])
        XCTAssertTrue(stats.exercises.isEmpty)
        XCTAssertNil(stats.gymName)
        XCTAssertNil(stats.workoutDate)
        XCTAssertNil(stats.workoutFormat)

        let workout = source.selectingWorkoutContent(.workoutOnly)
        XCTAssertEqual(workout.headline, "Leg Day")
        XCTAssertEqual(workout.exercises.map(\.name), ["Squat"])
        XCTAssertTrue(workout.stats.isEmpty)
        XCTAssertFalse(workout.showsExerciseSets)
        XCTAssertNil(workout.gymName)
        XCTAssertEqual(workout.workoutDate, WorkoutHistoryFormat.date("2026-11-20"))

        let everything = source.selectingWorkoutContent(.everything)
        XCTAssertEqual(everything.gymName, "Club Studio")
        XCTAssertEqual(everything.exercises.map(\.name), ["Squat"])
        XCTAssertEqual(everything.stats.count, 3)
        XCTAssertEqual(everything.workoutDate, WorkoutHistoryFormat.date("2026-11-20"))
    }

    func testWorkoutWithoutRecordedGymDoesNotOfferGymOnly() {
        let source = savedSummary(gymName: " ")

        XCTAssertEqual(source.workoutContentOptions, [.statsOnly, .workoutOnly, .everything])
        XCTAssertNil(source.selectingWorkoutContent(.everything).gymName)
    }

    @MainActor
    func testCompletionUsesLoggedGymAndExercises() {
        let squat = Exercise(code: "A1", name: "Squat")
        let workout = WorkoutPraiseEvaluator.strength(clientEmail: "share-preview@example.invalid",
            workoutTitle: "Leg Day", entryDate: "2026-11-20", startedAt: Date().addingTimeInterval(-1800),
            drafts: [WorkoutSetDraft(exercise: squat, setNumber: 1, weight: "95", reps: "8", isCompleted: true)],
            history: [], weeklyGoal: 3, recordAwards: false, gymName: "Club Studio", shareFormat: .superset)
        let source = ProgressShareSummary.workout(workout)

        XCTAssertEqual(source.selectingWorkoutContent(.gymOnly).headline, "Club Studio")
        XCTAssertEqual(source.selectingWorkoutContent(.workoutOnly).exercises.map(\.name), ["Squat"])
        XCTAssertEqual(source.selectingWorkoutContent(.workoutOnly).workoutFormat, .superset)
        XCTAssertEqual(source.selectingWorkoutContent(.workoutOnly).workoutDate, WorkoutHistoryFormat.date("2026-11-20"))
        XCTAssertEqual(source.selectingWorkoutContent(.statsOnly).stats.map(\.title), ["TIME", "SETS", "VOLUME"])
        XCTAssertNil(source.selectingWorkoutContent(.statsOnly).workoutFormat)
        XCTAssertEqual(source.selectingWorkoutContent(.everything).workoutFormat, .superset)
    }

    private func savedSummary(gymName: String?) -> ProgressShareSummary {
        let record = WorkoutHistoryRecord(entryDate: "2026-11-20", workoutTitle: "Leg Day",
            exerciseCode: "A1", exerciseName: "Squat", gymName: gymName, setNumber: 1,
            weightUsed: 95, reps: 8, notes: nil, workoutDurationSeconds: 1800)
        let session = WorkoutHistorySession(entryDate: record.entryDate, workoutTitle: record.workoutTitle, records: [record])
        return .savedWorkout(session, exercises: ProgressShareExercise.rows(from: session.exercises))
    }
}

final class WorkoutAnalysisTests: XCTestCase {
    func testSnapshotSeparatesWorkingSetsTimedAndCardio() {
        let press = Exercise(code: "A1", name: "Dumbbell Bench Press")
        let row = Exercise(code: "B1", name: "Dumbbell Row")
        let plank = Exercise(code: "C1", name: "Plank")
        let bike = Exercise(code: "CARDIO", name: "Bike")
        let analysis = WorkoutAnalysis.fromSavedDrafts(workoutTitle: "Full Body", entryDate: "2026-11-20",
            sessionID: UUID(), drafts: [
                WorkoutSetDraft(exercise: press, setNumber: 1, weight: "50", reps: "8", isCompleted: true),
                WorkoutSetDraft(exercise: press, setNumber: 2, weight: "500", reps: "8"),
                WorkoutSetDraft(exercise: press, setNumber: 1001, weight: "20", reps: "8", isCompleted: true),
                WorkoutSetDraft(exercise: row, setNumber: 1, weight: "25", reps: "4", isCompleted: true),
                WorkoutSetDraft(exercise: plank, setNumber: 1, duration: "45", isCompleted: true, setType: .timed),
                WorkoutSetDraft(exercise: bike, setNumber: 1, duration: "120", isCompleted: true, setType: .timed)
            ], durationSeconds: 1_200)

        let metrics = Dictionary(uniqueKeysWithValues: analysis.metrics.map { ($0.title, $0.value) })
        XCTAssertEqual(metrics, ["Exercises": "4", "Duration": "20 min", "Working sets": "2", "Reps": "12", "Volume": "500 lb",
                                 "Timed work": "45 sec", "Cardio time": "2 min"])
        XCTAssertEqual(analysis.entryDate, "2026-11-20")
        XCTAssertEqual(analysis.exercises.count, 4)
        XCTAssertEqual(analysis.exercises.first?.metrics.first(where: { $0.title == "Volume" })?.value, "400 lb")
        XCTAssertEqual(analysis.highlights.count, 1)
        XCTAssertTrue(analysis.highlights.first?.contains("400 lb") == true)
    }

    func testCardioPaceRequiresRecordedDistanceAndDuration() {
        let run = Exercise(code: "CARDIO", name: "Run")
        var draft = WorkoutSetDraft(exercise: run, setNumber: 1, weight: "24", reps: "3",
            notes: CardioLogCodec.buildNotes(calories: "240", notes: ""), isCompleted: true)
        let complete = WorkoutAnalysis.fromSavedDrafts(workoutTitle: "Run", entryDate: "2026-11-20",
            sessionID: UUID(), drafts: [draft])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: complete.metrics.map { ($0.title, $0.value) }),
            ["Duration": "24 min", "Distance": "3 mi", "Calories": "240", "Average pace": "8:00 /mi"])
        XCTAssertTrue(complete.exercises.isEmpty)

        draft.reps = ""
        draft.notes = ""
        let missing = WorkoutAnalysis.fromSavedDrafts(workoutTitle: "Run", entryDate: "2026-11-20",
            sessionID: UUID(), drafts: [draft])
        XCTAssertEqual(missing.metrics.map(\.title), ["Duration"])
    }

    func testPriorWorkingSetUsesCanonicalExerciseDateAndGym() throws {
        let current = loggedPress(day: 20, name: "Incline Barbell Bench Press", gym: "Alex Fitness", weight: 95)
        let matching = loggedPress(day: 18, name: "Incline Bench Press (Barbell)", gym: "alex fitness", weight: 85)
        let differentExercise = loggedPress(day: 19, name: "Incline Dumbbell Bench Press", gym: "Alex Fitness")
        let differentGym = loggedPress(day: 19, gym: "Fitness SF")
        let untagged = loggedPress(day: 19)
        let later = loggedPress(day: 21, gym: "Alex Fitness")
        let result = try XCTUnwrap(WorkoutAnalysis(session: current,
            history: [current, matching, differentExercise, differentGym, untagged, later])
            .exercises.first?.comparison)
        XCTAssertEqual(result.current?.weight, 95)
        XCTAssertEqual(result.previous?.weight, 85)
        XCTAssertEqual(result.previous?.entryDate, "2026-11-18")
        XCTAssertEqual(result.next.targets, [.init(setNumber: 1, weight: 95, reps: 10)])
        let untaggedResult = WorkoutAnalysis(session: untagged, history: [matching]).exercises.first?.comparison
        XCTAssertNil(untaggedResult?.previous)
    }

    func testProgressionNeedsRecordedEffortAndRespectsIncompleteSession() throws {
        let current = loggedPress(day: 20, effort: 3, planned: true)
        let matching = loggedPress(day: 18, name: "Incline Bench Press (Barbell)", effort: 3, planned: true)
        let noEffort = loggedPress(day: 19, planned: true)
        let incomplete = loggedPress(day: 19, effort: 3, planned: true, completed: false)
        let olderUnknownEffort = loggedPress(day: 16, planned: true)
        let now = analysisDate(day: 22)
        func next(using history: [WorkoutHistorySession]) throws -> WorkoutProgressionRecommendation {
            try XCTUnwrap(WorkoutAnalysis(session: current, history: history, historyComplete: true, now: now)
                .exercises.first?.comparison?.next)
        }
        XCTAssertEqual(try next(using: [matching, olderUnknownEffort]).targets,
                       [.init(setNumber: 1, weight: 105, reps: 8)])
        XCTAssertEqual(try next(using: [matching, noEffort]).targets,
                       [.init(setNumber: 1, weight: 100, reps: 10)])
        XCTAssertEqual(try next(using: [matching, incomplete]).targets,
                       [.init(setNumber: 1, weight: 100, reps: 10)])
    }

    func testFirstWorkoutUsesRecordedSetsAsTheNextWorkoutBaseline() throws {
        let current = loggedPress(day: 20, effort: 3, planned: true)
        let analysis = WorkoutAnalysis(session: current, historyComplete: true, now: analysisDate(day: 22))
        let suggestion = try XCTUnwrap(analysis.nextWorkoutPreview?.comparison)

        XCTAssertNil(suggestion.previous)
        XCTAssertEqual(suggestion.nextWorkoutAction, "Repeat your working sets")
        XCTAssertEqual(suggestion.next.targets, [.init(setNumber: 1, weight: 100, reps: 10)])
    }

    func testRepeatedMissedRepTargetsSuggestReviewWithoutInventingTargets() throws {
        let current = loggedPress(day: 20, reps: 6, effort: 1, planned: true)
        let previous = loggedPress(day: 18, reps: 7, effort: 1, planned: true)
        let analysis = WorkoutAnalysis(session: current, history: [previous], historyComplete: true,
                                       now: analysisDate(day: 22))
        let suggestion = try XCTUnwrap(analysis.nextWorkoutPreview?.comparison)

        XCTAssertEqual(suggestion.previous?.reps, 7)
        XCTAssertEqual(suggestion.next.kind, "review")
        XCTAssertEqual(suggestion.nextWorkoutAction, "Review your plan")
        XCTAssertTrue(suggestion.next.targets.isEmpty)
        XCTAssertTrue(suggestion.next.reason.contains("review your rest times or rep targets"))
    }

    func testNextWorkoutPreviewNamesTheSetThatGetsAnAdditionalRep() throws {
        let name = "Incline Barbell Bench Press"
        let sessionID = UUID()
        let date = "2026-11-20"
        var config = pressConfig(for: name)
        config.plannedSets = 2
        let records = [10.0, 8.0].enumerated().map { index, reps in
            WorkoutHistoryRecord(sessionID: sessionID, entryDate: date, workoutTitle: "Workout", exerciseCode: "A1",
                exerciseName: name, setNumber: index + 1, weightUsed: 100, reps: reps, notes: nil,
                completedAt: analysisDate(day: 20), effortScale: .rir, effortValue: 3,
                setType: .working, progressionTarget: config)
        }
        let session = WorkoutHistorySession(entryDate: date, workoutTitle: "Workout", records: records)
        let analysis = WorkoutAnalysis(session: session, historyComplete: true, now: analysisDate(day: 22))
        let suggestion = try XCTUnwrap(analysis.nextWorkoutPreview?.comparison)

        XCTAssertEqual(suggestion.nextWorkoutAction, "Add one rep")
        XCTAssertTrue(suggestion.previewDetail?.contains("Set 2") == true)
        XCTAssertEqual(suggestion.next.targets, [
            .init(setNumber: 1, weight: 100, reps: 10),
            .init(setNumber: 2, weight: 100, reps: 9)
        ])
    }

    func testPostFinishSnapshotKeepsGymEffortAndAssignedProgression() throws {
        let exercise = Exercise(code: "A1", name: "Incline Barbell Bench Press")
        let config = pressConfig(for: exercise.name)
        let draft = WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "100", reps: "10",
                                    effortScale: .rpe, effort: "7", isCompleted: true, progressionTarget: config)
        let otherGym = loggedPress(day: 19, gym: "Other Gym", effort: 3, planned: true)
        let matching = loggedPress(day: 18, gym: "Alex Fitness", effort: 3, planned: true)
        let now = Date()
        let formatter = ISO8601DateFormatter()
        let today = String(formatter.string(from: now).prefix(10))
        let recent = Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now
        func relative(_ model: WorkoutHistorySession, time: Date) -> WorkoutHistorySession {
            let entry = String(formatter.string(from: time).prefix(10))
            let row = WorkoutHistoryRecord(sessionID: model.sessionID, entryDate: entry, workoutTitle: "Workout",
                exerciseCode: exercise.code, exerciseName: exercise.name, gymName: model.gymName, setNumber: 1,
                weightUsed: 100, reps: 10, notes: nil, completedAt: time, effortScale: .rir, effortValue: 3,
                setType: .working, progressionTarget: config)
            return WorkoutHistorySession(entryDate: entry, workoutTitle: "Workout", records: [row])
        }
        let result = try XCTUnwrap(WorkoutAnalysis.fromSavedDrafts(workoutTitle: "Workout", entryDate: today, sessionID: UUID(),
            drafts: [draft], gymName: "Alex Fitness", completedAt: now,
            history: [relative(otherGym, time: recent), relative(matching, time: recent)], historyComplete: true)
            .exercises.first?.comparison)
        XCTAssertEqual(result.previous?.entryDate, String(formatter.string(from: recent).prefix(10)))
        XCTAssertEqual(result.next.targets, [.init(setNumber: 1, weight: 105, reps: 8)])
    }

    private func analysisDate(day: Int) -> Date {
        ISO8601DateFormatter().date(from: String(format: "2026-11-%02dT12:00:00Z", day)) ?? .distantPast
    }

    private func pressConfig(for name: String) -> WorkoutProgressionConfig {
        WorkoutProgressionConfig(enabled: true, exerciseKey: WorkoutProgression.exerciseKey(name),
            repMin: 8, repMax: 10, plannedSets: 1, targetRIR: 2, increment: 5, unit: "lb")
    }

    private func loggedPress(day: Int, name: String = "Incline Barbell Bench Press", gym: String? = nil, weight: Double = 100,
                             reps: Double = 10, effort: Double? = nil, planned: Bool = false, completed: Bool = true) -> WorkoutHistorySession {
        let entry = String(format: "2026-11-%02d", day)
        let row = WorkoutHistoryRecord(sessionID: UUID(), entryDate: entry, workoutTitle: "Workout",
            exerciseCode: "A1", exerciseName: name, gymName: gym, setNumber: 1, weightUsed: weight, reps: reps,
            notes: nil, completedAt: completed ? analysisDate(day: day) : nil, effortScale: effort == nil ? nil : .rir,
            effortValue: effort, setType: .working, progressionTarget: planned ? pressConfig(for: name) : nil)
        return WorkoutHistorySession(entryDate: entry, workoutTitle: "Workout", records: [row])
    }

    func testOnlyCompletedOrLegacySavedHistoryCanBeAnalyzed() {
        func history(sessionID: UUID?, completedAt: Date?, sourceVersion: Int) -> WorkoutHistorySession {
            let record = WorkoutHistoryRecord(sessionID: sessionID, entryDate: "2026-11-20", workoutTitle: "Strength",
                exerciseCode: "A1", exerciseName: "Squat", setNumber: 1, weightUsed: 50, reps: 8, notes: nil,
                sourceVersion: sourceVersion, completedAt: completedAt)
            return WorkoutHistorySession(entryDate: record.entryDate, workoutTitle: record.workoutTitle, records: [record])
        }

        XCTAssertTrue(WorkoutAnalysis.canAnalyze(history(sessionID: UUID(), completedAt: Date(), sourceVersion: 1)))
        XCTAssertTrue(WorkoutAnalysis.canAnalyze(history(sessionID: nil, completedAt: nil, sourceVersion: 0)))
        XCTAssertFalse(WorkoutAnalysis.canAnalyze(history(sessionID: UUID(), completedAt: nil, sourceVersion: 1)))
        XCTAssertFalse(WorkoutAnalysis.canAnalyze(history(sessionID: nil, completedAt: nil, sourceVersion: 1)))
    }

    func testProfileAnalysisIncludesOnlyFinishedQueuedWorkoutsForTheSignedInAccount() throws {
        let press = Exercise(code: "A1", name: "Incline Barbell Bench Press")
        let logged = WorkoutSetDraft(exercise: press, setNumber: 1, weight: "100", reps: "10", isCompleted: true)
        let draft = WorkoutSetDraft(exercise: press, setNumber: 2, weight: "110", reps: "8")
        let completed = analysisDate(day: 22)

        func pending(email: String, finished: Bool) -> OfflineWorkoutSession {
            OfflineWorkoutSession(clientEmail: email, entryDate: "2026-11-22", workoutTitle: "Upper Body",
                                  gymName: "Fitness SF", exercises: [press], drafts: [logged, draft],
                                  updatedAt: completed, isFinished: finished,
                                  workoutDurationSeconds: 1800, loggedSetsOnly: true)
        }

        let own = pending(email: "client@example.com", finished: true)
        let queued = WorkoutAnalysis.queuedHistory(
            [own, pending(email: own.clientEmail, finished: false), pending(email: "other@example.com", finished: true)],
            email: " Client@Example.com "
        )

        XCTAssertEqual(queued.map(\.sessionID), [own.stableSessionID])
        let saved = try XCTUnwrap(queued.first)
        XCTAssertEqual(saved.records.compactMap(\.setID), [logged.id])
        XCTAssertEqual(saved.records.first?.completedAt, completed)
        XCTAssertEqual(saved.workoutDurationSeconds, 1800)
        XCTAssertEqual(saved.gymName, "Fitness SF")
    }

    func testProfileAnalysisKeepsOneCopyAcrossSyncAndExcludesTheActiveWorkout() throws {
        let older = loggedPress(day: 19)
        let active = loggedPress(day: 23)
        let unfinished = loggedPress(day: 21, completed: false)
        let id = try XCTUnwrap(unfinished.sessionID)
        let press = Exercise(code: "A1", name: "Incline Barbell Bench Press")
        let draft = WorkoutSetDraft(exercise: press, setNumber: 1, weight: "100", reps: "10", isCompleted: true)
        let finished = OfflineWorkoutSession(
            clientEmail: "client@example.com", sessionID: id, entryDate: unfinished.entryDate,
            workoutTitle: unfinished.workoutTitle, exercises: [press], drafts: [draft],
            updatedAt: analysisDate(day: 21), isFinished: true
        )
        let queued = WorkoutAnalysis.queuedHistory([finished], email: finished.clientEmail)
        let duringSync = WorkoutAnalysis.savedHistory([older, unfinished, active], queued: queued)
        let available = WorkoutAnalysis.savedAnalyses(in: duringSync, activeSessionID: active.sessionID)
        XCTAssertEqual(available.map(\.sessionID), [id, older.sessionID])
        XCTAssertEqual(available.first?.records.first?.completedAt, finished.updatedAt)

        let synced = WorkoutHistorySession(entryDate: unfinished.entryDate, workoutTitle: unfinished.workoutTitle,
            records: [WorkoutHistoryRecord(sessionID: id, entryDate: unfinished.entryDate, workoutTitle: unfinished.workoutTitle,
                exerciseCode: "A1", exerciseName: press.name, setNumber: 1, weightUsed: 105, reps: 10, notes: nil,
                completedAt: finished.updatedAt)])
        let afterSync = WorkoutAnalysis.savedHistory([older, synced], queued: queued)
        XCTAssertEqual(WorkoutAnalysis.savedAnalyses(in: afterSync, activeSessionID: nil), [synced, older])
    }
}

final class FeedbackParityTests: XCTestCase {
    private let exercise = Exercise(code: "A1", name: "Squat", prescription: "3 x 8")

    func testEnergyAndExplicitLoggingModeSurviveOfflineRoundTrip() throws {
        let session = makeSession(difficulty: 4, energyBefore: 2, energyAfter: 5, loggedSetsOnly: true)
        let restored = try JSONDecoder().decode(OfflineWorkoutSession.self, from: JSONEncoder().encode(session))

        XCTAssertEqual(restored, session)
        XCTAssertEqual(restored.energyBefore, 2)
        XCTAssertEqual(restored.energyAfter, 5)
        XCTAssertEqual(restored.loggedSetsOnly, true)
    }

    func testOlderSnapshotsDecodeWithoutEnergyOrExplicitLoggingFields() throws {
        let original = makeSession()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        json.removeValue(forKey: "energyBefore")
        json.removeValue(forKey: "energyAfter")
        json.removeValue(forKey: "loggedSetsOnly")

        let restored = try JSONDecoder().decode(
            OfflineWorkoutSession.self,
            from: JSONSerialization.data(withJSONObject: json)
        )
        XCTAssertNil(restored.energyBefore)
        XCTAssertNil(restored.energyAfter)
        XCTAssertNil(restored.loggedSetsOnly)
        XCTAssertEqual(restored.loggableSets.count, original.loggableSets.count)
    }

    func testFeedbackPayloadMatchesWebEnergyColumnNames() throws {
        let session = makeSession(difficulty: 3, energyBefore: 1, energyAfter: 5)
        let payload = WorkoutSessionFeedbackPayload(session: session, difficultyRating: 3)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any])

        XCTAssertEqual(json["difficulty_rating"] as? Int, 3)
        XCTAssertEqual(json["energy_before"] as? Int, 1)
        XCTAssertEqual(json["energy_after"] as? Int, 5)
        XCTAssertEqual(json["client_email"] as? String, "client@example.com")
        XCTAssertNotNil(json["session_id"])
        XCTAssertNil(json["energyBefore"])
    }

    func testSkippedOptionalEnergyEncodesExplicitNulls() throws {
        let session = makeSession(difficulty: 3)
        let payload = WorkoutSessionFeedbackPayload(session: session, difficultyRating: 3)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any])

        XCTAssertTrue(json["energy_before"] is NSNull)
        XCTAssertTrue(json["energy_after"] is NSNull)
    }

    func testEnergyBoundsAreValidatedWithoutRequiringOptionalEnergy() {
        XCTAssertNil(makeSession(difficulty: 3).saveValidationMessage)
        XCTAssertNil(makeSession().saveValidationMessage)
        XCTAssertNil(makeSession(difficulty: 3, energyBefore: 1, energyAfter: 5).saveValidationMessage)
        XCTAssertEqual(makeSession(difficulty: 3, energyBefore: 0).saveValidationMessage, "Choose energy ratings from 1 to 5.")
        XCTAssertEqual(makeSession(difficulty: 3, energyAfter: 6).saveValidationMessage, "Choose energy ratings from 1 to 5.")
        XCTAssertEqual(makeSession(energyBefore: 3).saveValidationMessage, "Choose the workout difficulty before saving energy feedback.")
    }

    func testExplicitLoggingFiltersHistoryButPreservesPendingDrafts() {
        let logged = WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "50", reps: "8", isCompleted: true)
        let pending = WorkoutSetDraft(exercise: exercise, setNumber: 2, weight: "60", reps: "", isCompleted: false)
        let blank = WorkoutSetDraft(exercise: exercise, setNumber: 3, isCompleted: false)
        let session = makeSession(drafts: [logged, pending, blank], loggedSetsOnly: true)

        XCTAssertEqual(session.loggableSets.map(\.setNumber), [1])
        XCTAssertEqual(session.restoredDrafts.count, 3)
        XCTAssertEqual(session.restoredDrafts[1].weight, "60")
        XCTAssertFalse(session.restoredDrafts[1].isCompleted)
        XCTAssertNil(session.saveValidationMessage)
    }

    func testPendingInvalidTimedAndEffortInputsDoNotBlockLoggedSets() {
        let logged = WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "50", reps: "8", isCompleted: true)
        let pendingTimed = WorkoutSetDraft(
            exercise: exercise, setNumber: 2, duration: "0", notes: "Still editing",
            isCompleted: false, setType: .timed
        )
        let pendingEffort = WorkoutSetDraft(
            exercise: exercise, setNumber: 3, weight: "60", effortScale: .rpe,
            effort: "100", isCompleted: false
        )
        let session = makeSession(drafts: [logged, pendingTimed, pendingEffort], loggedSetsOnly: true)

        XCTAssertEqual(session.loggableSets.count, 1)
        XCTAssertNil(session.saveValidationMessage)
    }

    func testLoggedInvalidTimedInputStillRequiresCorrection() {
        let invalid = WorkoutSetDraft(
            exercise: exercise, setNumber: 1, duration: "0", notes: "Invalid time",
            isCompleted: true, setType: .timed
        )
        let session = makeSession(drafts: [invalid], loggedSetsOnly: true)

        XCTAssertEqual(session.saveValidationMessage, "Enter a duration for every timed set before saving.")
    }

    func testOnlyPendingInputsCannotBeSavedAsLoggedHistory() {
        let pending = WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "50", reps: "8", isCompleted: false)
        let session = makeSession(drafts: [pending], loggedSetsOnly: true)

        XCTAssertTrue(session.containsEntry)
        XCTAssertTrue(session.loggableSets.isEmpty)
        XCTAssertEqual(session.saveValidationMessage, "Log at least one set or round before saving.")
    }

    func testDefaultModeRetainsCompatibilityForExistingCallers() {
        let pending = WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "50", reps: "8", isCompleted: false)
        let session = makeSession(drafts: [pending])

        XCTAssertEqual(session.loggedSetsOnly, false)
        XCTAssertEqual(session.loggableSets.count, 1)
        XCTAssertNil(session.saveValidationMessage)
    }

    func testCorrectingLoggedSetKeepsStableIdentityAndLoggedState() {
        let setID = UUID()
        let original = WorkoutSetDraft(
            id: setID, exercise: exercise, setNumber: 1,
            weight: "50", reps: "8", isCompleted: true
        )
        let corrected = WorkoutSetDraft(
            id: setID, exercise: exercise, setNumber: 1,
            weight: "55", reps: "9", isCompleted: true
        )

        let originalSession = makeSession(drafts: [original], loggedSetsOnly: true)
        let correctedSession = makeSession(drafts: [corrected], loggedSetsOnly: true)

        XCTAssertEqual(originalSession.loggableSets.map(\.stableID), [setID])
        XCTAssertEqual(correctedSession.loggableSets.map(\.stableID), [setID])
        XCTAssertEqual(correctedSession.loggableSets.map(\.weight), ["55"])
        XCTAssertEqual(correctedSession.loggableSets.map(\.reps), ["9"])
        XCTAssertTrue(correctedSession.loggableSets.allSatisfy(\.isCompleted))
        XCTAssertTrue(correctedSession.remoteDeletionCandidateIDs(from: [setID]).isEmpty)
    }

    func testReopenedRemoteSetIsNotDeletedWhileEditing() {
        let reopened = WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "60", reps: "8", isCompleted: false)
        let logged = WorkoutSetDraft(exercise: exercise, setNumber: 2, weight: "50", reps: "8", isCompleted: true)
        let session = makeSession(drafts: [reopened, logged], loggedSetsOnly: true)

        XCTAssertEqual(session.loggableSets.map(\.stableID), [logged.id])
        XCTAssertTrue(session.remoteDeletionCandidateIDs(from: [reopened.id, logged.id]).isEmpty)
    }

    func testOnlyExplicitlyRemovedRowsAreDeletionCandidatesInLoggedMode() {
        let reopenedAndCleared = WorkoutSetDraft(exercise: exercise, setNumber: 1, isCompleted: false)
        let removedID = UUID()
        let session = makeSession(drafts: [reopenedAndCleared], loggedSetsOnly: true)

        XCTAssertTrue(session.loggableSets.isEmpty)
        XCTAssertEqual(session.remoteDeletionCandidateIDs(from: [reopenedAndCleared.id, removedID]), [removedID])
    }

    @MainActor
    func testPreviewSyncStoresKeepTheirDraftsAndQueuesIsolatedInMemory() async {
        let first = WorkoutOfflineSyncStore.previewStore()
        let second = WorkoutOfflineSyncStore.previewStore()
        let draft = WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "50", reps: "8", isCompleted: true)
        let result = await first.save(
            email: "preview.client@example.com", sessionID: UUID(), workoutTemplateID: nil,
            workoutTitle: "Preview", entryDate: "2026-09-25", exercises: [exercise], drafts: [draft],
            baseRemoteUpdatedAt: nil, isFinished: false, loggedSetsOnly: true
        )

        XCTAssertEqual(result, .queued)
        XCTAssertEqual(first.pendingCount, 1)
        await second.retryPending()
        XCTAssertEqual(second.pendingCount, 0)
        let restored = await first.restoreDraft(email: "preview.client@example.com", workoutTitle: "Preview", entryDate: "2026-09-25")
        let unrelated = await second.restoreDraft(email: "preview.client@example.com", workoutTitle: "Preview", entryDate: "2026-09-25")
        XCTAssertEqual(restored?.restoredDrafts.first?.id, draft.id)
        XCTAssertNil(unrelated)
    }

    @MainActor
    func testDeferredSetSaveReturnsQueuedAfterLocalPersistence() async {
        let store = WorkoutOfflineSyncStore.previewStore()
        let draft = WorkoutSetDraft(exercise: exercise, setNumber: 1,
            weight: "55", reps: "8", isCompleted: true)
        let result = await store.save(
            email: "preview.client@example.com", sessionID: UUID(), workoutTemplateID: nil,
            workoutTitle: "Preview", entryDate: "2026-10-06", exercises: [exercise], drafts: [draft],
            baseRemoteUpdatedAt: nil, isFinished: false,
            loggedSetsOnly: true, deferNetworkSync: true
        )
        XCTAssertEqual(result, .queued)
        XCTAssertEqual(store.pendingCount, 1)
    }

    @MainActor
    func testOfflineFinishReturnsBeforeSyncAndRestoresAsCompleted() async {
        let store = WorkoutOfflineSyncStore.previewStore()
        let sessionID = UUID()
        let draft = WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "55", reps: "8", isCompleted: true)
        var didSync = false
        let result = await store.save(
            email: "preview.client@example.com", sessionID: sessionID, workoutTemplateID: nil,
            workoutTitle: "Preview", entryDate: "2026-10-06", exercises: [exercise], drafts: [draft],
            baseRemoteUpdatedAt: nil, isFinished: true, loggedSetsOnly: true, deferNetworkSync: true,
            onBackgroundSync: { didSync = true }
        )
        XCTAssertEqual(result, .queued)
        XCTAssertFalse(didSync)
        XCTAssertEqual(store.pendingCount, 1)
        let restored = await store.restoreDraft(
            email: "preview.client@example.com", workoutTitle: "Preview", entryDate: "2026-10-06"
        )
        XCTAssertEqual(restored?.stableSessionID, sessionID)
        XCTAssertEqual(restored?.isFinished, true)
    }

    func testLateDraftCannotReopenQueuedFinish() async throws {
        let repository = OfflineWorkoutRepository(inMemory: true)
        let finished = makeSession()
        let lateDraft = makeSession(
            sessionID: finished.stableSessionID, updatedAt: finished.updatedAt.addingTimeInterval(1), isFinished: false
        )
        try await repository.enqueue(finished)
        try await repository.saveDraft(lateDraft)
        try await repository.enqueue(lateDraft)

        let queued = await repository.queuedSessions()
        let recovery = await repository.draft(id: finished.id)
        XCTAssertEqual(queued, [finished])
        XCTAssertEqual(recovery, finished)
    }

    func testStartOverCarriesClearedSetsThroughTheNextOfflineSave() async throws {
        let repository = OfflineWorkoutRepository(inMemory: true)
        let sessionID = UUID()
        let oldSet = WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "55", reps: "8", isCompleted: true)
        let oldProgress = makeSession(drafts: [oldSet], sessionID: sessionID, isFinished: false)
        var cleared = makeSession(drafts: [], sessionID: sessionID,
            updatedAt: oldProgress.updatedAt.addingTimeInterval(1), loggedSetsOnly: true, isFinished: false)
        cleared.clearedSetIDs = [oldSet.id]
        let finished = makeSession(sessionID: sessionID, updatedAt: cleared.updatedAt.addingTimeInterval(1))

        XCTAssertNil(cleared.saveValidationMessage)
        try await repository.enqueue(oldProgress)
        try await repository.enqueue(cleared)
        let recovered = await repository.draft(id: cleared.id)
        XCTAssertTrue(recovered?.restoredDrafts.isEmpty == true)
        try await repository.enqueue(finished)

        let queued = await repository.queuedSessions()
        XCTAssertEqual(queued.count, 1)
        let upload = try XCTUnwrap(queued.first)
        XCTAssertEqual(upload.clearedSetIDs, [oldSet.id])
        XCTAssertEqual(upload.loggableSets, finished.loggableSets)
        try await repository.removeQueuedSession(
            sessionID: sessionID, syncedUpdatedAt: upload.updatedAt, syncedSnapshot: upload, clearDraft: true
        )
        let recoveryAfterSync = await repository.draft(id: finished.id)
        XCTAssertNil(recoveryAfterSync)
    }

    func testTwoSameDaySessionsRemainQueuedAndFinishingOlderPreservesNewDraft() async throws {
        let repository = OfflineWorkoutRepository(inMemory: true)
        let first = makeSession(updatedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let second = makeSession(updatedAt: Date(timeIntervalSince1970: 1_800_000_010))
        XCTAssertEqual(first.id, second.id)
        XCTAssertNotEqual(first.stableSessionID, second.stableSessionID)
        try await repository.enqueue(first)
        try await repository.enqueue(second)

        let queued = await repository.queuedSessions()
        XCTAssertEqual(Set(queued.map(\.stableSessionID)), [first.stableSessionID, second.stableSessionID])
        try await repository.removeQueuedSession(sessionID: first.stableSessionID, clearDraft: true)
        let remaining = await repository.queuedSessions()
        let draft = await repository.draft(id: first.id)
        XCTAssertEqual(remaining.map(\.stableSessionID), [second.stableSessionID])
        XCTAssertEqual(draft?.stableSessionID, second.stableSessionID)
    }

    func testOneStableSessionCoalescesToNewestSnapshot() async throws {
        let repository = OfflineWorkoutRepository(inMemory: true)
        let identity = UUID()
        let older = makeSession(sessionID: identity, updatedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let newer = makeSession(sessionID: identity, updatedAt: Date(timeIntervalSince1970: 1_800_000_010))
        try await repository.enqueue(older)
        try await repository.enqueue(newer)
        try await repository.enqueue(older)

        let queued = await repository.queuedSessions()
        XCTAssertEqual(queued, [newer])
    }

    func testAcknowledgingOlderSnapshotDoesNotRemoveNewerSaveOfSameSession() async throws {
        let repository = OfflineWorkoutRepository(inMemory: true)
        let identity = UUID()
        let older = makeSession(sessionID: identity, updatedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let newer = makeSession(sessionID: identity, updatedAt: Date(timeIntervalSince1970: 1_800_000_010))
        try await repository.enqueue(older)
        try await repository.enqueue(newer)
        try await repository.removeQueuedSession(
            sessionID: identity, syncedUpdatedAt: older.updatedAt, clearDraft: true
        )

        let queued = await repository.queuedSessions()
        let draft = await repository.draft(id: newer.id)
        XCTAssertEqual(queued, [newer])
        XCTAssertEqual(draft, newer)
    }

    func testAcknowledgementCannotRemoveDifferentSnapshotWithSameTimestamp() async throws {
        let repository = OfflineWorkoutRepository(inMemory: true)
        let identity = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_800_000_000)
        let older = makeSession(sessionID: identity, updatedAt: timestamp)
        let changedDraft = WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "70", reps: "8", isCompleted: true)
        let newer = makeSession(drafts: [changedDraft], sessionID: identity, updatedAt: timestamp)
        try await repository.enqueue(older)
        try await repository.enqueue(newer)
        try await repository.removeQueuedSession(
            sessionID: identity, syncedUpdatedAt: timestamp, syncedSnapshot: older, clearDraft: true
        )

        let queued = await repository.queuedSessions()
        XCTAssertEqual(queued, [newer])
    }

    func testNewSessionDraftWithSameTimestampReplacesPreviousSessionDraft() async throws {
        let repository = OfflineWorkoutRepository(inMemory: true)
        let timestamp = Date(timeIntervalSince1970: 1_800_000_000)
        let first = makeSession(updatedAt: timestamp)
        let second = makeSession(updatedAt: timestamp)
        try await repository.saveDraft(first)
        try await repository.saveDraft(second)

        let draft = await repository.draft(id: second.id)
        XCTAssertEqual(draft?.stableSessionID, second.stableSessionID)
    }

    func testLegacyLogicalQueueKeyMigratesAndCanBeAcknowledgedByStableID() async throws {
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("fwb-queue-test-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let first = makeSession(updatedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let second = makeSession(updatedAt: Date(timeIntervalSince1970: 1_800_000_010))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let snapshot = try JSONSerialization.jsonObject(with: encoder.encode(first))
        let legacyContainer: [String: Any] = [
            "schemaVersion": 2,
            "drafts": [first.id: snapshot],
            "queue": [first.id: snapshot]
        ]
        try JSONSerialization.data(withJSONObject: legacyContainer).write(to: fileURL)
        let repository = OfflineWorkoutRepository(fileURL: fileURL)
        let restored = await repository.queuedSessions()
        XCTAssertEqual(restored.map(\.stableSessionID), [first.stableSessionID])

        try await repository.enqueue(second)
        let migrated = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [String: Any])
        let migratedQueue = try XCTUnwrap(migrated["queue"] as? [String: Any])
        XCTAssertEqual(Set(migratedQueue.keys), [first.stableSessionID.uuidString.lowercased(), second.stableSessionID.uuidString.lowercased()])
        XCTAssertEqual(migrated["schemaVersion"] as? Int, 3)

        try await repository.removeQueuedSession(sessionID: first.stableSessionID, clearDraft: true)
        let remaining = await repository.queuedSessions()
        let draft = await repository.draft(id: second.id)
        XCTAssertEqual(remaining.map(\.stableSessionID), [second.stableSessionID])
        XCTAssertEqual(draft?.stableSessionID, second.stableSessionID)
    }

    private func makeSession(
        drafts: [WorkoutSetDraft]? = nil,
        sessionID: UUID = UUID(),
        updatedAt: Date = Date(),
        difficulty: Int? = nil,
        energyBefore: Int? = nil,
        energyAfter: Int? = nil,
        loggedSetsOnly: Bool = false,
        isFinished: Bool = true
    ) -> OfflineWorkoutSession {
        OfflineWorkoutSession(
            clientEmail: "client@example.com",
            sessionID: sessionID,
            entryDate: "2026-09-25",
            workoutTitle: "Strength",
            exercises: [exercise],
            drafts: drafts ?? [WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "50", reps: "8", isCompleted: true)],
            updatedAt: updatedAt,
            isFinished: isFinished,
            difficultyRating: difficulty,
            energyBefore: energyBefore,
            energyAfter: energyAfter,
            loggedSetsOnly: loggedSetsOnly
        )
    }
}

@MainActor
final class WorkoutPraiseAchievementIntegrationTests: XCTestCase {
    private let exercise = Exercise(code: "A1", name: "Squat", prescription: "3 x 8")
    private let title = "Strength"

    func testFirstCompletedSessionAwardsFirstSparkWithoutAnInventedPR() {
        let result = praise(date: "2020-01-01", sessionID: UUID(), drafts: [draft(weight: "50")])

        XCTAssertEqual(result.progress?.workoutCount, 1)
        XCTAssertEqual(result.progress?.prCount, 0)
        XCTAssertEqual(result.achievements.map(\.id), ["badge:workout-1"])
        XCTAssertEqual(result.earnedXP, 200)
        XCTAssertFalse(result.awardsPendingSync)
    }

    func testQueuedOfflineCompletionSuppressesBadgesPRsXPAndLevelUntilSync() {
        let previous = history(date: "2020-01-01", sessionID: UUID(), weight: 50)
        let result = praise(date: "2020-01-02", sessionID: UUID(), drafts: [draft(weight: "60")],
            history: [previous], syncPending: true)

        XCTAssertTrue(result.achievements.isEmpty)
        XCTAssertNil(result.progress)
        XCTAssertEqual(result.earnedXP, 0)
        XCTAssertFalse(result.leveledUp)
        XCTAssertTrue(result.awardsPendingSync)
        XCTAssertTrue(result.message.contains("after it syncs"))
    }

    func testIncompleteHistoryCannotGrantFirstWorkoutOrRecordAwards() {
        let result = praise(date: "2020-01-01", sessionID: UUID(), drafts: [draft(weight: "100")],
            historyIsComplete: false)

        XCTAssertTrue(result.achievements.isEmpty)
        XCTAssertNil(result.progress)
        XCTAssertEqual(result.earnedXP, 0)
        XCTAssertFalse(result.leveledUp)
        XCTAssertTrue(result.awardsPendingSync)
        XCTAssertTrue(result.message.contains("Refresh your history"))
    }

    func testSameDaySameTitleDifferentSessionIDsCountAsSeparateWorkoutsAndComparePRs() {
        let firstID = UUID()
        let secondID = UUID()
        let previous = history(date: "2020-01-01", sessionID: firstID, weight: 50)
        let result = praise(date: "2020-01-01", sessionID: secondID, drafts: [draft(weight: "60")], history: [previous])

        XCTAssertEqual(result.progress?.workoutCount, 2)
        XCTAssertEqual(result.progress?.prCount, 1)
        XCTAssertTrue(result.achievements.contains { $0.id == "pr:session:\(secondID.uuidString.lowercased()):squat" })
        XCTAssertTrue(result.achievements.contains { $0.id == "badge:pr-1" })
        XCTAssertFalse(result.achievements.contains { $0.id == "badge:workout-1" })
        XCTAssertEqual(result.earnedXP, 250)
        XCTAssertTrue(result.leveledUp)
    }

    func testRefinishingAnAlreadyCompletedSessionDoesNotReplayOldAwardsOnAnotherDevice() {
        let sessionID = UUID()
        let first = history(date: "2020-01-01", sessionID: UUID(), weight: 50)
        let alreadySaved = history(date: "2020-01-02", sessionID: sessionID, weight: 60)
        let result = praise(date: "2020-01-02", sessionID: sessionID, drafts: [draft(weight: "60")], history: [first, alreadySaved])

        XCTAssertEqual(result.progress?.workoutCount, 2)
        XCTAssertEqual(result.progress?.prCount, 1)
        XCTAssertTrue(result.achievements.isEmpty, "The old PR and badge already exist in the complete before snapshot.")
        XCTAssertEqual(result.earnedXP, 0)
        XCTAssertFalse(result.leveledUp)
    }

    func testACompletedSessionReplacesItsAutosavedDraftAndEarnsOnlyTheNewSessionEvents() {
        let sessionID = UUID()
        let first = history(date: "2020-01-01", sessionID: UUID(), weight: 50)
        let autosaved = history(date: "2020-01-02", sessionID: sessionID, weight: 60, completed: false)
        let result = praise(date: "2020-01-02", sessionID: sessionID, drafts: [draft(weight: "60")], history: [first, autosaved])

        XCTAssertEqual(result.progress?.workoutCount, 2)
        XCTAssertEqual(result.progress?.prCount, 1)
        XCTAssertEqual(result.earnedXP, 250)
        XCTAssertEqual(result.achievements.count, 2)
    }

    func testBackdatedWorkoutComparesAgainstEarlierHistoryRatherThanLaterAllTimeBest() {
        let earlier = history(date: "2020-01-01", sessionID: UUID(), weight: 50)
        let later = history(date: "2020-01-03", sessionID: UUID(), weight: 80)
        let sessionID = UUID()
        let result = praise(date: "2020-01-02", sessionID: sessionID, drafts: [draft(weight: "60")], history: [earlier, later])

        XCTAssertEqual(result.progress?.workoutCount, 3)
        XCTAssertEqual(result.progress?.prCount, 2)
        XCTAssertTrue(result.achievements.contains { $0.id == "pr:session:\(sessionID.uuidString.lowercased()):squat" })
        XCTAssertEqual(result.earnedXP, 150)
    }

    func testPendingSetsAndWarmupsCannotCreateCompletionOrPRs() {
        let pending = WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "500", reps: "8", isCompleted: false)
        let warmup = WorkoutSetDraft(exercise: exercise, setNumber: 1001, weight: "500", reps: "8",
            isCompleted: true, setType: .warmUp)
        let previous = history(date: "2020-01-01", sessionID: UUID(), weight: 50)
        let result = praise(date: "2020-01-02", sessionID: UUID(), drafts: [pending, warmup], history: [previous])

        XCTAssertEqual(result.progress?.workoutCount, 1)
        XCTAssertEqual(result.progress?.prCount, 0)
        XCTAssertTrue(result.achievements.isEmpty)
        XCTAssertEqual(result.earnedXP, 0)
    }

    func testTimedRecoveryCompletionCountsAWorkoutWithoutInventingARepetitionPR() {
        let timed = WorkoutSetDraft(exercise: Exercise(code: "M1", name: "Hip stretch", prescription: "30 sec"),
            setNumber: 1, duration: "30", isCompleted: true, setType: .timed)
        let result = praise(date: "2020-01-01", sessionID: UUID(), drafts: [timed])

        XCTAssertEqual(result.progress?.workoutCount, 1)
        XCTAssertEqual(result.progress?.prCount, 0)
        XCTAssertEqual(result.achievements.map(\.id), ["badge:workout-1", "badge:mobility-1"])
        XCTAssertEqual(result.progress?.mobilityWorkoutCount, 1)
        XCTAssertEqual(result.earnedXP, 300)
    }

    private func draft(weight: String) -> WorkoutSetDraft {
        WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: weight, reps: "8", isCompleted: true)
    }

    private func history(date: String, sessionID: UUID, weight: Double, completed: Bool = true) -> WorkoutHistorySession {
        let timestamp = ISO8601DateFormatter().date(from: "\(date)T12:00:00Z")!
        let record = WorkoutHistoryRecord(sessionID: sessionID, setID: UUID(), entryDate: date,
            workoutTitle: title, exerciseCode: exercise.code, exerciseName: exercise.name,
            setNumber: 1, weightUsed: weight, reps: 8, notes: nil,
            completedAt: completed ? timestamp : nil, setType: .working)
        return WorkoutHistorySession(entryDate: date, workoutTitle: title, records: [record])
    }

    private func praise(date: String, sessionID: UUID, drafts: [WorkoutSetDraft],
        history: [WorkoutHistorySession] = [], historyIsComplete: Bool = true, syncPending: Bool = false) -> WorkoutCelebration {
        WorkoutPraiseEvaluator.strength(clientEmail: "achievement-test-\(UUID())@example.com", workoutTitle: title,
            entryDate: date, startedAt: Date().addingTimeInterval(-1200), drafts: drafts, history: history,
            weeklyGoal: 3, sessionID: sessionID, historyIsComplete: historyIsComplete,
            syncPending: syncPending, recordAwards: false)
    }
}
