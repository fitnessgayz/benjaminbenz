import XCTest
import UIKit
@testable import FWBCoach

final class WorkoutCalculatorsTests: XCTestCase {
    func testSimpleCalculatorAddsPlateWeightsExactlyAsEntered() {
        var calculator = SimpleWorkoutCalculator()

        calculator.digit(4)
        calculator.digit(5)
        calculator.add()
        calculator.digit(2)
        calculator.digit(5)
        calculator.add()
        calculator.digit(5)
        calculator.equals()

        XCTAssertEqual(calculator.expression, "45 + 25 + 5")
        XCTAssertEqual(calculator.display, "75")
    }

    func testSimpleCalculatorKeepsDecimalsExactAndEditsCurrentEntry() {
        var calculator = SimpleWorkoutCalculator()

        calculator.decimal()
        calculator.digit(1)
        calculator.digit(9)
        calculator.backspace()
        calculator.add()
        calculator.add()
        calculator.decimal()
        calculator.decimal()
        calculator.digit(2)
        calculator.equals()

        XCTAssertEqual(calculator.expression, "0.1 + 0.2")
        XCTAssertEqual(calculator.display, "0.3")
    }

    func testSimpleCalculatorCanContinueFromAResultOrStartFresh() {
        var calculator = SimpleWorkoutCalculator()

        calculator.digit(5)
        calculator.add()
        calculator.equals()
        calculator.equals()
        XCTAssertEqual(calculator.display, "5")

        calculator.add()
        calculator.digit(2)
        calculator.equals()
        XCTAssertEqual(calculator.expression, "5 + 2")
        XCTAssertEqual(calculator.display, "7")

        calculator.digit(3)
        XCTAssertEqual(calculator.display, "3")
        XCTAssertEqual(calculator.expression, "")
    }

    func testInlineCardioSavesDistanceAndCaloriesUsingTheExistingTimedRecord() throws {
        let entry = try XCTUnwrap(WorkoutInlineCardioEntry(activity: "Treadmill walk", minutes: "12", seconds: "30"))
        let draft = try XCTUnwrap(entry.draft(distance: "1,25", calories: "110"))
        XCTAssertEqual(draft.exerciseCode, "CARDIO")
        XCTAssertEqual(draft.exerciseName, "Treadmill walk")
        XCTAssertEqual(draft.setType, .timed)
        XCTAssertEqual(draft.durationValue, 750)
        XCTAssertEqual(draft.repsValue, 1.25)
        XCTAssertEqual(CardioLogCodec.parseNotes(draft.notes).calories, "110")
        XCTAssertNil(WorkoutParityModel.validationMessage(for: draft))
    }

    func testInlineCardioCanSkipBothDetailsAndRejectInvalidInput() throws {
        let entry = try XCTUnwrap(WorkoutInlineCardioEntry(activity: "Bike", minutes: "", seconds: "45"))
        let skipped = try XCTUnwrap(entry.draft(distance: "", calories: ""))
        XCTAssertEqual(skipped.durationValue, 45)
        XCTAssertTrue(skipped.reps.isEmpty)
        XCTAssertTrue(skipped.notes.isEmpty)
        XCTAssertNil(WorkoutParityModel.validationMessage(for: skipped))
        XCTAssertNil(entry.draft(distance: "-1", calories: ""))
        XCTAssertNil(entry.draft(distance: "", calories: "text"))
        XCTAssertNil(WorkoutInlineCardioEntry(activity: "Bike", minutes: "0", seconds: "0"))
        XCTAssertNil(WorkoutInlineCardioEntry(activity: "Bike", minutes: "1", seconds: "60"))
    }

    func testInlineCardioOffersIndoorAndOutdoorRunAndPreservesCustomNames() throws {
        for name in ["Indoor run", "Outdoor run"] {
            XCTAssertTrue(WorkoutInlineCardioEntry.activities.contains(name))
            let entry = try XCTUnwrap(WorkoutInlineCardioEntry(activity: name, minutes: "1", seconds: ""))
            XCTAssertEqual(entry.exercise.name, name)
        }
        XCTAssertFalse(WorkoutInlineCardioEntry.activities.contains("Run"))
        XCTAssertEqual(WorkoutInlineCardioEntry(activity: "Run", minutes: "1", seconds: "")?.exercise.name, "Run")
        XCTAssertNil(WorkoutInlineCardioEntry(activity: "Other", minutes: "1", seconds: "", customName: " \n"))
        let custom = try XCTUnwrap(
            WorkoutInlineCardioEntry(activity: "Other", minutes: "1", seconds: "", customName: " HIIT ")
        )
        XCTAssertEqual(custom.exercise.name, "HIIT")
        XCTAssertTrue(custom.supportsDistance)
    }

    func testInlineHIITCompletesWithoutAFinalRestAndLogsIntervalDetails() throws {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let plan = FWBHIITPlan(workSeconds: 40, restSeconds: 20, rounds: 8)
        let session = FWBHIITSession(plan: plan, startedAt: start)
        XCTAssertEqual(session.progress(at: start).phase, .work)
        XCTAssertEqual(session.progress(at: start.addingTimeInterval(40)).phase, .rest)
        XCTAssertEqual(session.progress(at: start.addingTimeInterval(459)).round, 8)
        XCTAssertEqual(session.progress(at: start.addingTimeInterval(459)).phase, .work)

        let summary = try XCTUnwrap(session.summary(at: start.addingTimeInterval(460)))
        let entry = try XCTUnwrap(WorkoutInlineCardioEntry(completedHIIT: summary))
        let draft = try XCTUnwrap(entry.draft(distance: "2.0", calories: "140"))
        XCTAssertFalse(entry.supportsDistance)
        XCTAssertEqual(draft.exerciseName, "HIIT")
        XCTAssertEqual(draft.setType, .timed)
        XCTAssertEqual(draft.durationValue, 460)
        XCTAssertTrue(draft.reps.isEmpty)
        XCTAssertNil(WorkoutParityModel.validationMessage(for: draft))
        let details = CardioLogCodec.parseDetails(draft.notes)
        XCTAssertEqual(details.mode, "intervals")
        XCTAssertEqual(details.workSeconds, "40")
        XCTAssertEqual(details.restSeconds, "20")
        XCTAssertEqual(details.rounds, "8")
        XCTAssertEqual(details.calories, "140")
        XCTAssertNotNil(entry.draft(distance: "", calories: ""))
    }

    func testInlineHIITWithZeroRestCuesSeparateSetsAndSkipsIncompleteSessions() throws {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let plan = FWBHIITPlan(workSeconds: 3, restSeconds: 0, rounds: 2)
        var session = FWBHIITSession(plan: plan, startedAt: start)
        let first = session.progress(at: start)
        let second = session.progress(at: start.addingTimeInterval(3))
        XCTAssertEqual(second.phase, .work)
        XCTAssertEqual(second.round, 2)
        XCTAssertNotEqual(first.intervalIndex, second.intervalIndex)
        XCTAssertNotNil(session.summary(at: start.addingTimeInterval(6)).flatMap(WorkoutInlineCardioEntry.init(completedHIIT:)))

        session.end(at: start.addingTimeInterval(3))
        let partial = try XCTUnwrap(session.summary(at: start.addingTimeInterval(6)))
        XCTAssertNil(WorkoutInlineCardioEntry(completedHIIT: partial))
    }

    func testOneRepMaxUsesEpleyFormula() throws {
        let estimate = try XCTUnwrap(OneRepMaxCalculator.estimate(weight: 225, reps: 5))

        XCTAssertEqual(estimate, 262.5, accuracy: 0.001)
        XCTAssertEqual(OneRepMaxCalculator.roundedToNearestFive(estimate), 265)
    }

    func testOneRepMaxPreservesTrueSingleAndRejectsInvalidInputs() {
        XCTAssertEqual(OneRepMaxCalculator.estimate(weight: 315, reps: 1), 315)
        XCTAssertNil(OneRepMaxCalculator.estimate(weight: 0, reps: 5))
        XCTAssertNil(OneRepMaxCalculator.estimate(weight: 225, reps: 0))
    }

    func testOneRepMaxTrainingLoadsRoundToNearestFive() {
        XCTAssertEqual(OneRepMaxCalculator.trainingWeight(oneRepMax: 265, percentage: 70), 185)
        XCTAssertEqual(OneRepMaxCalculator.trainingWeight(oneRepMax: 265, percentage: 90), 240)
    }

    func testEightToTwelveRepProgramStartsAtLighterEndOfRecommendedRange() throws {
        let recommendation = try XCTUnwrap(
            OneRepMaxCalculator.recommendation(oneRepMax: 265, repRange: 8...12)
        )

        XCTAssertEqual(recommendation.percentageRange.lowerBound, 0.70, accuracy: 0.001)
        XCTAssertEqual(recommendation.percentageRange.upperBound, 0.80, accuracy: 0.001)
        XCTAssertEqual(recommendation.startingWeight, 185)
        XCTAssertEqual(recommendation.workingWeightRange.lowerBound, 185)
        XCTAssertEqual(recommendation.workingWeightRange.upperBound, 210)
    }

    func testRepBasedRecommendationRejectsUnsupportedRanges() {
        XCTAssertNil(OneRepMaxCalculator.recommendation(oneRepMax: 0, repRange: 8...12))
        XCTAssertNil(OneRepMaxCalculator.recommendation(oneRepMax: 200, repRange: 31...35))
    }

    func testPRLoadsUseActualHipThrustBestForWarmUpsAndWorkingSets() throws {
        let name = "Hip Thrust Machine"
        let estimate = try XCTUnwrap(WorkoutPRLoadEstimate(
            exerciseName: name, record: prRecord(exerciseName: name, weight: 410, reps: 6)
        ))

        XCTAssertEqual(estimate.oneRepMax, 492, accuracy: 0.001)
        XCTAssertEqual(WorkoutPRLoadEstimate.warmUpPercentages, [40, 50, 60])
        XCTAssertEqual(WorkoutPRLoadEstimate.workingPercentages, [70, 75, 80, 85, 90])
        XCTAssertEqual(WorkoutPRLoadEstimate.warmUpPercentages.map { estimate.weight(at: $0) }, [195, 245, 295])
        XCTAssertEqual(WorkoutPRLoadEstimate.workingPercentages.map { estimate.weight(at: $0) }, [345, 370, 395, 420, 445])
    }

    func testPRLoadsKeepSmallWeightsAndRoundHeavyWeightsToFivePounds() throws {
        let light = try XCTUnwrap(WorkoutPRLoadEstimate(
            exerciseName: "Bench Press", record: prRecord(weight: 8.76, reps: 1)
        ))
        XCTAssertEqual(light.oneRepMax, 8.76)
        XCTAssertEqual(light.weight(at: 85), 7.45, accuracy: 0.001)

        let mixed = try XCTUnwrap(WorkoutPRLoadEstimate(
            exerciseName: "Bench Press", record: prRecord(weight: 24, reps: 1)
        ))
        XCTAssertEqual(mixed.weight(at: 40), 9.6, accuracy: 0.001)
        XCTAssertEqual(mixed.weight(at: 50), 10)

        let heavy = try XCTUnwrap(WorkoutPRLoadEstimate(
            exerciseName: "Bench Press", record: prRecord(weight: 525, reps: 10)
        ))
        XCTAssertEqual(heavy.oneRepMax, 700, accuracy: 0.001)
        XCTAssertEqual(heavy.weight(at: 90), 630)
    }

    func testPRLoadsRejectInvalidOrUnsupportedSourceMetrics() {
        let records = [
            prRecord(weight: 0),
            prRecord(weight: -5),
            prRecord(weight: .nan),
            prRecord(weight: .infinity),
            prRecord(weight: .greatestFiniteMagnitude, reps: 6),
            prRecord(reps: nil),
            prRecord(reps: 0),
            prRecord(reps: 2.5),
            prRecord(reps: 11),
            prRecord(reps: .infinity),
            prRecord(reps: .nan),
            prRecord(setType: .timed),
            prRecord(setType: .warmUp),
            prRecord(exerciseCode: "CARDIO")
        ]
        for record in records {
            XCTAssertNil(WorkoutPRLoadEstimate(exerciseName: record.exerciseName, record: record))
        }
    }

    func testPRLoadsRejectAssistanceFromEitherExerciseName() {
        XCTAssertNil(WorkoutPRLoadEstimate(
            exerciseName: "Dip", record: prRecord(exerciseName: "Machine Assisted Dip")
        ))
        XCTAssertNil(WorkoutPRLoadEstimate(
            exerciseName: "Assisted Pull-Up", record: prRecord(exerciseName: "Pull-Up")
        ))
    }

    private func prRecord(
        exerciseName: String = "Bench Press",
        weight: Double = 225,
        reps: Double? = 5,
        setType: WorkoutSetType = .working,
        exerciseCode: String = "A1"
    ) -> WorkoutHistoryRecord {
        WorkoutHistoryRecord(
            entryDate: "2026-11-08", workoutTitle: "Strength", exerciseCode: exerciseCode,
            exerciseName: exerciseName, setNumber: 1, weightUsed: weight, reps: reps, notes: nil, setType: setType
        )
    }

    func testPoundPlateBreakdownIsPerSideAndExact() {
        let result = PlateCalculator.calculate(
            targetWeight: 225,
            barWeight: 45,
            inventory: PlateWeightUnit.pounds.defaultInventory
        )

        XCTAssertTrue(result.isExact)
        XCTAssertEqual(result.loadedWeight, 225, accuracy: 0.001)
        XCTAssertEqual(result.platesPerSide, [PlateSelection(weight: 45, countPerSide: 2)])
    }

    func testKilogramPlateBreakdownSupportsFractionalPlates() {
        let inventory = [
            PlateInventoryItem(weight: 20, pairCount: 2),
            PlateInventoryItem(weight: 1.25, pairCount: 1)
        ]
        let result = PlateCalculator.calculate(
            targetWeight: 62.5,
            barWeight: 20,
            inventory: inventory
        )

        XCTAssertTrue(result.isExact)
        XCTAssertEqual(result.loadedWeight, 62.5, accuracy: 0.001)
        XCTAssertEqual(
            result.platesPerSide,
            [PlateSelection(weight: 20, countPerSide: 1), PlateSelection(weight: 1.25, countPerSide: 1)]
        )
    }

    func testImpossibleTargetReturnsNearestInventoryLoad() {
        let result = PlateCalculator.calculate(
            targetWeight: 225,
            barWeight: 45,
            inventory: [PlateInventoryItem(weight: 45, pairCount: 1)]
        )

        XCTAssertFalse(result.isExact)
        XCTAssertEqual(result.loadedWeight, 135, accuracy: 0.001)
        XCTAssertNotNil(result.feedback)
    }

    func testTargetBelowBarReturnsBarAndFeedback() {
        let result = PlateCalculator.calculate(
            targetWeight: 35,
            barWeight: 45,
            inventory: PlateWeightUnit.pounds.defaultInventory
        )

        XCTAssertFalse(result.isExact)
        XCTAssertEqual(result.loadedWeight, 45, accuracy: 0.001)
        XCTAssertTrue(result.platesPerSide.isEmpty)
    }

    func testWarmUpsStartWithBarAndRemainProgressiveAndLoadable() {
        let inventory = PlateWeightUnit.pounds.defaultInventory
        let sets = WarmUpCalculator.generate(
            workingWeight: 225,
            barWeight: 45,
            inventory: inventory
        )

        XCTAssertEqual(sets.first?.weight, 45)
        XCTAssertEqual(sets.first?.isBarOnly, true)
        XCTAssertEqual(sets.map(\.weight), sets.map(\.weight).sorted())
        XCTAssertEqual(Set(sets.map(\.weight)).count, sets.count)
        XCTAssertTrue(sets.allSatisfy { $0.weight < 225 })
        XCTAssertTrue(sets.allSatisfy {
            PlateCalculator.isLoadable($0.weight, barWeight: 45, inventory: inventory)
        })
    }

    func testLowWorkingWeightAvoidsDuplicateBarSets() {
        let sets = WarmUpCalculator.generate(
            workingWeight: 50,
            barWeight: 45,
            inventory: PlateWeightUnit.pounds.defaultInventory
        )

        XCTAssertEqual(sets.count, 1)
        XCTAssertEqual(sets.first?.weight, 45)
    }

    func testBarOnlyWorkingWeightNeedsNoWarmUpSets() {
        XCTAssertTrue(
            WarmUpCalculator.generate(
                workingWeight: 45,
                barWeight: 45,
                inventory: PlateWeightUnit.pounds.defaultInventory
            ).isEmpty
        )
    }

    func testWarmUpDraftUsesReservedTypeWithoutChangingWorkingSetNumbers() {
        let exercise = Exercise(code: "SQ01", name: "Back Squat")
        let warmUp = WorkoutSetDraft(
            exercise: exercise,
            setNumber: WorkoutSetNumber.warmUp(1),
            weight: "45",
            reps: "10"
        )
        let working = WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "135", reps: "5")

        XCTAssertEqual(warmUp.setType, .warmUp)
        XCTAssertTrue(warmUp.isWarmUp)
        XCTAssertEqual(working.setType, .working)
        XCTAssertEqual(working.setNumber, 1)
    }

    func testZeroWeightBodyweightSetCountsAsAnEntry() {
        let exercise = Exercise(code: "BW01", name: "Push-up")
        let draft = WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "0", reps: "")

        XCTAssertTrue(draft.containsEntry)
        XCTAssertEqual(draft.weightValue, 0)
    }

    func testWarmUpsStayOutOfWorkingHistoryMetrics() {
        let records = [
            WorkoutHistoryRecord(
                entryDate: "2026-08-21",
                workoutTitle: "Lower Strength",
                exerciseCode: "SQ01",
                exerciseName: "Back Squat",
                setNumber: WorkoutSetNumber.warmUp(1),
                weightUsed: 45,
                reps: 10,
                notes: nil
            ),
            WorkoutHistoryRecord(
                entryDate: "2026-08-21",
                workoutTitle: "Lower Strength",
                exerciseCode: "SQ01",
                exerciseName: "Back Squat",
                setNumber: 1,
                weightUsed: 135,
                reps: 5,
                notes: nil
            )
        ]
        let session = WorkoutHistorySession(
            entryDate: "2026-08-21",
            workoutTitle: "Lower Strength",
            records: records
        )

        XCTAssertEqual(session.strengthSetCount, 1)
        XCTAssertEqual(session.totalSets, 1)
        XCTAssertEqual(session.totalReps, 5, accuracy: 0.001)
        XCTAssertEqual(session.totalVolume, 675, accuracy: 0.001)
    }

    func testWarmUpTypeSurvivesOfflineWorkoutRoundTrip() throws {
        let exercise = Exercise(code: "DL01", name: "Deadlift")
        let session = OfflineWorkoutSession(
            clientEmail: "client@example.com",
            entryDate: "2026-08-21",
            workoutTitle: "Pull",
            exercises: [exercise],
            drafts: [
                WorkoutSetDraft(
                    exercise: exercise,
                    setNumber: WorkoutSetNumber.warmUp(1),
                    weight: "45",
                    reps: "8"
                ),
                WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "185", reps: "5")
            ],
            isFinished: true,
            difficultyRating: 4
        )

        let data = try JSONEncoder().encode(session)
        let restored = try JSONDecoder().decode(OfflineWorkoutSession.self, from: data)

        XCTAssertEqual(restored.restoredDrafts.count, 2)
        XCTAssertTrue(restored.restoredDrafts[0].isWarmUp)
        XCTAssertEqual(restored.restoredDrafts[1].setNumber, 1)
        XCTAssertEqual(restored.difficultyRating, 4)
    }

    func testDecimalWeightsPersistAcrossStraightSupersetAndCircuitSessions() throws {
        let exercise = Exercise(code: "A1", name: "Hip Thrust")
        let formats: [(name: String, assignment: WorkoutGroupAssignment?)] = [
            ("Straight Sets", nil),
            (
                "Superset",
                WorkoutGroupAssignment(id: "SUPERSET_1", kind: .superset, label: "Superset 1")
            ),
            (
                "Circuit",
                WorkoutGroupAssignment(id: "CIRCUIT_1", kind: .circuit, label: "Circuit 1")
            )
        ]

        for format in formats {
            let draft = WorkoutSetDraft(
                exercise: exercise,
                setNumber: 1,
                weight: "137.5",
                reps: "8"
            )
            let assignments = format.assignment.map { [exercise.id: $0] } ?? [:]
            let session = OfflineWorkoutSession(
                clientEmail: "client@example.com",
                entryDate: "2026-09-03",
                workoutTitle: format.name,
                exercises: [exercise],
                drafts: [draft],
                groupAssignments: assignments
            )

            let data = try JSONEncoder().encode(session)
            let restored = try JSONDecoder().decode(OfflineWorkoutSession.self, from: data)
            let restoredDraft = try XCTUnwrap(restored.restoredDrafts.first)

            XCTAssertEqual(restored.sets.first?.weight, "137.5", format.name)
            XCTAssertEqual(restoredDraft.weight, "137.5", format.name)
            XCTAssertEqual(restoredDraft.weightValue, 137.5, accuracy: 0.001, format.name)
            XCTAssertEqual(restored.restoredGroupAssignments[exercise.id], format.assignment, format.name)
        }
    }

    func testLegacyOfflineWorkoutWithoutDifficultyStillDecodes() throws {
        let exercise = Exercise(code: "SQ01", name: "Back Squat")
        let session = OfflineWorkoutSession(
            clientEmail: "client@example.com",
            entryDate: "2026-08-20",
            workoutTitle: "Lower",
            exercises: [exercise],
            drafts: [WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "135", reps: "5")]
        )
        let data = try JSONEncoder().encode(session)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "difficultyRating")

        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let restored = try JSONDecoder().decode(OfflineWorkoutSession.self, from: legacyData)

        XCTAssertNil(restored.difficultyRating)
        XCTAssertEqual(restored.restoredDrafts.first?.weight, "135")
    }

    func testExerciseSuggestionsConsolidateCaseSpacingAndPunctuationDuplicates() {
        let names = ExerciseSuggestionLibrary.merged([[
            "Push-Up",
            "push up",
            "  PUSH   UP  ",
            "Romanian Deadlift"
        ]])

        XCTAssertEqual(names.count, 2)
        XCTAssertTrue(names.contains("Push-Up"))
        XCTAssertTrue(names.contains("Romanian Deadlift"))
    }

    func testPartialChestQueryExcludesIncidentalSubstrings() {
        let matches = ExerciseSuggestionLibrary.matches(query: "Che", within: [
            "Abs Crunches", "Archer Push-Up", "Cable Chest Fly", "Alternating Dumbbell Chest Press"
        ])
        XCTAssertEqual(Set(matches), Set(["Cable Chest Fly", "Alternating Dumbbell Chest Press"]))
        XCTAssertTrue(ExerciseSuggestionLibrary.matchesWordPrefixes(query: "db che", candidate: "Dumbbell Chest Press"))
        XCTAssertFalse(ExerciseSuggestionLibrary.matchesWordPrefixes(query: "db che", candidate: "Cable Chest Fly"))
    }

    func testPartialQueriesMatchOtherExerciseWordPrefixes() {
        XCTAssertEqual(ExerciseSuggestionLibrary.matches(query: "sho", within: [
            "Seated Dumbbell Shoulder Press", "Abs Crunches"
        ]), ["Seated Dumbbell Shoulder Press"])
        XCTAssertEqual(ExerciseSuggestionLibrary.matches(query: "cru", within: [
            "Abs Crunches", "Cable Chest Fly"
        ]), ["Abs Crunches"])
        XCTAssertEqual(ExerciseSuggestionLibrary.matches(query: "leg cu", within: [
            "Seated Leg Curl", "Leg Extension"
        ]), ["Seated Leg Curl"])
        XCTAssertTrue(ExerciseSuggestionLibrary.matchesWordPrefixes(query: "ham", candidate: "Hammer Curl"))
        XCTAssertFalse(ExerciseSuggestionLibrary.matchesWordPrefixes(query: "hamst", candidate: "Hammer Curl"))
    }

    func testExerciseSuggestionsExpandDBToDumbbell() {
        XCTAssertEqual(
            ExerciseNameIdentity.key(for: "DB Bench Press"),
            ExerciseNameIdentity.key(for: "Dumbbell Bench Press")
        )

        XCTAssertEqual(
            ExerciseSuggestionLibrary.matches(
                query: "DB Bench Press",
                within: ["Dumbbell Bench Press", "Barbell Bench Press"]
            ).first,
            "Dumbbell Bench Press"
        )
    }

    func testExerciseSuggestionsOfferCanonicalChestPressSynonym() {
        XCTAssertEqual(
            ExerciseSuggestionLibrary.matches(
                query: "Dumbbell Chest Press",
                within: ["Dumbbell Bench Press"]
            ).first,
            "Dumbbell Bench Press"
        )
    }

    func testGenericDBShoulderPressOffersSeatedAndStandingChoices() {
        let matches = ExerciseSuggestionLibrary.matches(
            query: "DB Shoulder Press",
            within: [
                "Seated Dumbbell Shoulder Press",
                "Standing Dumbbell Shoulder Press",
                "Machine Shoulder Press"
            ]
        )

        XCTAssertTrue(matches.contains("Seated Dumbbell Shoulder Press"))
        XCTAssertTrue(matches.contains("Standing Dumbbell Shoulder Press"))
        XCTAssertFalse(matches.contains("Machine Shoulder Press"))
    }

    func testExerciseSuggestionsKeepEquipmentAndAngleVariantsSeparate() {
        XCTAssertFalse(
            ExerciseSuggestionLibrary.matches(
                query: "Barbell Bench Press",
                within: ["Dumbbell Bench Press"]
            ).contains("Dumbbell Bench Press")
        )
        XCTAssertFalse(
            ExerciseSuggestionLibrary.matches(
                query: "Decline Dumbbell Press",
                within: ["Incline Dumbbell Press"]
            ).contains("Incline Dumbbell Press")
        )
        XCTAssertFalse(
            ExerciseSuggestionLibrary.matches(
                query: "Hip Thrust Machine",
                within: ["Hip Thrust"]
            ).contains("Hip Thrust")
        )
    }

    func testWorkoutHistoryConsolidatesDuplicateExerciseNamesWithoutLosingSets() {
        let records = [
            WorkoutHistoryRecord(
                entryDate: "2026-08-21",
                workoutTitle: "Upper Body",
                exerciseCode: "A1",
                exerciseName: "Dumbbell Bench Press",
                setNumber: 1,
                weightUsed: 50,
                reps: 10,
                notes: nil
            ),
            WorkoutHistoryRecord(
                entryDate: "2026-08-21",
                workoutTitle: "Upper Body",
                exerciseCode: "B2",
                exerciseName: "dumbbell-bench press",
                setNumber: 2,
                weightUsed: 55,
                reps: 8,
                notes: nil
            )
        ]
        let session = WorkoutHistorySession(
            entryDate: "2026-08-21",
            workoutTitle: "Upper Body",
            records: records
        )

        XCTAssertEqual(session.exercises.count, 1)
        XCTAssertEqual(session.exercises.first?.records.count, 2)
        XCTAssertEqual(session.exercises.first?.name, "Dumbbell Bench Press")
    }

    func testCustomSupersetFormatPairsExercisesInOrder() {
        let exercises = [
            Exercise(code: "CW01", name: "Bench Press"),
            Exercise(code: "CW02", name: "Row"),
            Exercise(code: "CW03", name: "Curl"),
            Exercise(code: "CW04", name: "Triceps Extension"),
            Exercise(code: "CW05", name: "Lateral Raise")
        ]

        let assignments = WorkoutSequencePlanner.customAssignments(
            for: .superset,
            exercises: exercises
        )

        XCTAssertEqual(assignments[exercises[0].id]?.label, "Superset 1")
        XCTAssertEqual(assignments[exercises[1].id]?.id, assignments[exercises[0].id]?.id)
        XCTAssertEqual(assignments[exercises[2].id]?.label, "Superset 2")
        XCTAssertEqual(assignments[exercises[3].id]?.id, assignments[exercises[2].id]?.id)
        XCTAssertEqual(assignments[exercises[4].id]?.label, "Superset 3")
    }

    func testCustomCircuitFormatGroupsEveryExercise() {
        let exercises = [
            Exercise(code: "CW01", name: "Squat"),
            Exercise(code: "CW02", name: "Push-up"),
            Exercise(code: "CW03", name: "Row"),
            Exercise(code: "CW04", name: "Lunge"),
            Exercise(code: "CW05", name: "Plank")
        ]

        let assignments = WorkoutSequencePlanner.customAssignments(
            for: .circuit,
            exercises: exercises
        )

        XCTAssertEqual(Set(assignments.values.map(\.id)), Set(["CUSTOM_CIRCUIT_1"]))
        XCTAssertEqual(assignments.count, exercises.count)
        XCTAssertEqual(WorkoutParityModel.groups(exercises: exercises, assignments: assignments).first?.exercises, exercises)
        XCTAssertEqual(WorkoutSequencePlanner.customFormat(from: assignments), .circuit)
    }

    func testNextCustomCircuitUsesTheNextAvailableNumber() {
        let exercise = Exercise(code: "CW01", name: "Squat")
        let assignments = [
            exercise.id: WorkoutGroupAssignment(
                id: "CUSTOM_CIRCUIT_3",
                kind: .circuit,
                label: "Circuit 3"
            )
        ]

        let next = WorkoutSequencePlanner.nextCustomCircuitAssignment(assignments: assignments)

        XCTAssertEqual(next.id, "CUSTOM_CIRCUIT_4")
        XCTAssertEqual(next.label, "Circuit 4")
    }

    func testSupersetNeedsTwoNamedExercisesBeforeRest() {
        let first = Exercise(code: "ADD01", name: "Bench Press")
        let blank = Exercise(code: "ADD02", name: "")
        let assignment = WorkoutGroupAssignment(id: "CUSTOM_SUPERSET_1", kind: .superset, label: "Superset 1")
        let assignments = [first.id: assignment, blank.id: assignment]

        XCTAssertEqual(WorkoutSequencePlanner.requiredCustomGroupSize(for: .superset), 2)
        XCTAssertFalse(WorkoutSequencePlanner.customGroupIsComplete(
            assignment, exercises: [first, blank], assignments: assignments
        ))
        XCTAssertTrue(WorkoutSequencePlanner.customGroupIsComplete(
            assignment, exercises: [first, Exercise(code: blank.code, name: "Row")], assignments: assignments
        ))
    }

    func testCircuitNeedsThreeNamedExercisesBeforeRest() {
        let named = (1...2).map { Exercise(code: "ADD0\($0)", name: "Exercise \($0)") }
        let blank = Exercise(code: "ADD03", name: "")
        let assignment = WorkoutGroupAssignment(id: "CUSTOM_CIRCUIT_1", kind: .circuit, label: "Circuit 1")
        let exercises = named + [blank]
        let assignments = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, assignment) })

        XCTAssertEqual(WorkoutSequencePlanner.requiredCustomGroupSize(for: .circuit), 3)
        XCTAssertFalse(WorkoutSequencePlanner.customGroupIsComplete(
            assignment, exercises: exercises, assignments: assignments
        ))
        XCTAssertTrue(WorkoutSequencePlanner.customGroupIsComplete(
            assignment, exercises: named + [Exercise(code: blank.code, name: "Exercise 3")], assignments: assignments
        ))
    }
}

final class WorkoutRoundLayoutTests: XCTestCase {
    func testWarmUpNumbersDoNotInflateDisplayedRoundCount() {
        let squat = Exercise(code: "A1", name: "Squat")
        let row = Exercise(code: "A2", name: "Row")
        let drafts = [
            WorkoutSetDraft(exercise: squat, setNumber: WorkoutSetNumber.warmUp(1), weight: "45"),
            WorkoutSetDraft(exercise: squat, setNumber: 1),
            WorkoutSetDraft(exercise: squat, setNumber: 2),
            WorkoutSetDraft(exercise: row, setNumber: 1),
            WorkoutSetDraft(exercise: row, setNumber: 3)
        ]
        XCTAssertEqual(WorkoutRoundLayout.roundCount(exercises: [squat, row], drafts: drafts), 3)
        XCTAssertEqual(WorkoutRoundLayout.roundCount(exercises: [squat], drafts: Array(drafts.prefix(1))), 0)
    }

    func testRemovingLastRoundPreservesShorterAssignedExerciseAndWarmUps() {
        let squat = Exercise(code: "A1", name: "Squat")
        let row = Exercise(code: "A2", name: "Row")
        let unrelated = Exercise(code: "B1", name: "Curl")
        let squatLast = WorkoutSetDraft(exercise: squat, setNumber: 3)
        let rowLast = WorkoutSetDraft(exercise: row, setNumber: 2)
        let warmUp = WorkoutSetDraft(exercise: squat, setNumber: WorkoutSetNumber.warmUp(1))
        let otherLast = WorkoutSetDraft(exercise: unrelated, setNumber: 5)
        let ids = WorkoutRoundLayout.lastRoundSetIDs(exercises: [squat, row], drafts: [squatLast, rowLast, warmUp, otherLast])
        XCTAssertEqual(ids, Set([squatLast.id]))
        XCTAssertFalse(ids.contains(rowLast.id))
        XCTAssertFalse(ids.contains(warmUp.id))
        XCTAssertFalse(ids.contains(otherLast.id))
    }

    func testPartiallyNamedCustomGroupRetainsItsAssignment() {
        let exercise = Exercise(code: "CW01", name: "Squat")
        let assignment = WorkoutGroupAssignment(id: "CUSTOM_SUPERSET_2", kind: .superset, label: "Superset 2")
        let custom = WorkoutRoundLayout.sections(exercises: [exercise], assignments: [exercise.id: assignment], preserveSingleGroups: true)
        let assigned = WorkoutRoundLayout.sections(exercises: [exercise], assignments: [exercise.id: assignment], preserveSingleGroups: false)
        XCTAssertEqual(custom.count, 1)
        XCTAssertEqual(custom.first?.assignment, assignment)
        XCTAssertNil(assigned.first?.assignment)
    }

    func testCircuitFormatGroupsThreeExercisesWithoutLosingRemainder() {
        let exercises = (1...7).map { Exercise(code: "CW\($0)", name: "Exercise \($0)") }
        let assignments = WorkoutRoundLayout.circuitAssignments(exercises: exercises)
        XCTAssertEqual(assignments.count, 7)
        XCTAssertEqual(assignments[exercises[0].id]?.id, assignments[exercises[2].id]?.id)
        XCTAssertNotEqual(assignments[exercises[2].id]?.id, assignments[exercises[3].id]?.id)
        XCTAssertEqual(assignments[exercises[6].id]?.label, "Circuit 3")
    }

    func testCompletionRejectsEmptyInvalidEffortAndMissingTimedDuration() {
        let exercise = Exercise(code: "A1", name: "Squat")
        XCTAssertFalse(WorkoutRoundLayout.canComplete(WorkoutSetDraft(exercise: exercise, setNumber: 1)))
        XCTAssertFalse(WorkoutRoundLayout.canComplete(WorkoutSetDraft(exercise: exercise, setNumber: 1, reps: "5", effortScale: .rir, effort: "99")))
        XCTAssertFalse(WorkoutRoundLayout.canComplete(WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "20", setType: .timed)))
        XCTAssertTrue(WorkoutRoundLayout.canComplete(WorkoutSetDraft(exercise: exercise, setNumber: 1, duration: "30", setType: .timed)))
        XCTAssertTrue(WorkoutRoundLayout.canComplete(WorkoutSetDraft(exercise: exercise, setNumber: 1, reps: "5")))
    }

    func testFirstNamedFourthSupersetStaysBetweenEmptyThirdAndFifthSlots() {
        let exercise = Exercise(code: "CW07", name: "Squat")
        let assignment = WorkoutGroupAssignment(id: "CUSTOM_SUPERSET_4", kind: .superset, label: "Superset 4")
        let sections = WorkoutRoundLayout.sections(exercises: [exercise], assignments: [exercise.id: assignment], preserveSingleGroups: true)
        let slots = WorkoutRoundLayout.groupSlots(sections: sections, format: .superset)
        XCTAssertEqual(slots.map(\.number), [1, 2, 3, 4, 5])
        XCTAssertEqual(slots[3].section?.exercises, [exercise])
        XCTAssertNil(slots[0].section)
        XCTAssertNil(slots[4].section)
        let emptySlots = WorkoutRoundLayout.groupSlots(sections: [], format: .superset)
        XCTAssertEqual(slots.map(\.id), emptySlots.map(\.id))
    }

    func testGroupSlotsKeepAddedSixthGroupAndUngroupedExercise() {
        let assigned = Exercise(code: "CW16", name: "Row")
        let standalone = Exercise(code: "ADD17", name: "Plank")
        let assignment = WorkoutGroupAssignment(id: "CUSTOM_CIRCUIT_6", kind: .circuit, label: "Circuit 6")
        let sections = WorkoutRoundLayout.sections(exercises: [assigned, standalone], assignments: [assigned.id: assignment], preserveSingleGroups: true)
        let slots = WorkoutRoundLayout.groupSlots(sections: sections, format: .circuit)
        XCTAssertEqual(slots.count, 7)
        XCTAssertEqual(slots[5].section?.exercises, [assigned])
        XCTAssertEqual(slots[6].section?.exercises, [standalone])
        XCTAssertEqual(Set(slots.map(\.id)).count, slots.count)
    }

}

final class WorkoutHistoryCopyPlanTests: XCTestCase {
    func testMostRecentCompletedSkipsDraftsAndSessionsWithNoCopyableExercises() {
        let early = Date(timeIntervalSince1970: 100)
        let late = Date(timeIntervalSince1970: 200)
        let earlierWorkout = WorkoutHistorySession(entryDate: "2026-09-20", workoutTitle: "Upper Body",
                                                   records: [record(completedAt: early)])
        let latestWorkout = WorkoutHistorySession(entryDate: "2026-09-20", workoutTitle: "Lower Body",
                                                  records: [record(completedAt: late)])
        let unfinished = WorkoutHistorySession(entryDate: "2026-09-21", workoutTitle: "In Progress",
                                                records: [record(completedAt: nil)])
        let warmUpOnly = WorkoutHistorySession(entryDate: "2026-09-22", workoutTitle: "Warm-Up",
                                                records: [record(code: "WARMUP", completedAt: late)])

        XCTAssertEqual(WorkoutHistoryCopyPlan.mostRecentCompleted(in: [unfinished, earlierWorkout, warmUpOnly, latestWorkout]),
                       latestWorkout)
        XCTAssertNil(WorkoutHistoryCopyPlan.mostRecentCompleted(in: [unfinished, warmUpOnly]))
    }

    func testRepeatedCopiesHaveFreshWorkoutAndStorageIdentity() {
        let session = sourceSession(records: [record()])
        let first = WorkoutHistoryCopyPlan(session: session)
        let second = WorkoutHistoryCopyPlan(session: session)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNotEqual(first.workout.id, second.workout.id)
        XCTAssertNotEqual(first.workout.title, second.workout.title)
        XCTAssertNotEqual(first.workout.title, session.workoutTitle)
        XCTAssertEqual(first.session, session)
    }

    func testRepeatedWorkoutShowsSavedHistoryAndPRBeforeFullHistoryLoads() throws {
        let priorSet = record(gym: "Downtown Gym")
        let source = sourceSession(records: [priorSet])
        let exercise = try XCTUnwrap(WorkoutHistoryCopyPlan(session: source).workout.exercises.first)
        let initialGym = WorkoutHistoryCopyPlan.initialGym(for: source, defaultGym: "Home")
        let history = WorkoutHistoryCopyPlan.referenceHistory([], including: source)
        let reference = WorkoutEntryReferenceData.make(exercises: [exercise], suggestedExercises: [],
            approvedExercises: [], historyNames: [], history: history, gymName: initialGym.name,
            before: source.entryDate, excluding: UUID())

        XCTAssertEqual(initialGym.name, "Downtown Gym")
        XCTAssertTrue(initialGym.wasChosen)
        XCTAssertNotEqual(exercise.code, priorSet.exerciseCode)
        XCTAssertEqual(reference.historyForDisplay(selectedGym: initialGym.name), [source])
        XCTAssertEqual(reference.previousRecord(for: exercise, setNumber: 1), priorSet)
        XCTAssertEqual(reference.displayedPersonalRecord(for: exercise, setType: .working, selectedGym: initialGym.name), priorSet)
        XCTAssertNil(reference.displayedPersonalRecord(for: exercise, setType: .working, selectedGym: "Home"))
        XCTAssertEqual(WorkoutHistoryCopyPlan.referenceHistory([source], including: source), [source])
    }

    func testRepeatWithoutASavedGymDoesNotApplyAnUnrelatedDefault() {
        let source = sourceSession(records: [record()])
        let repeated = WorkoutHistoryCopyPlan.initialGym(for: source, defaultGym: "Home")
        let fresh = WorkoutHistoryCopyPlan.initialGym(for: nil, defaultGym: "Home")
        XCTAssertEqual(repeated.name, "")
        XCTAssertFalse(repeated.wasChosen)
        XCTAssertEqual(fresh.name, "Home")
        XCTAssertFalse(fresh.wasChosen)
    }

    func testRepeatPreservesUnambiguousGymWithUntaggedLegacySets() {
        let source = sourceSession(records: [
            record(gym: " "),
            record(setNumber: 2, gym: " Downtown  Gym "),
            record(setNumber: 3, gym: "downtown gym")
        ])
        let initialGym = WorkoutHistoryCopyPlan.initialGym(for: source, defaultGym: "Uptown Gym")
        XCTAssertEqual(initialGym.name, "Downtown Gym")
        XCTAssertTrue(initialGym.wasChosen)

        let mixed = sourceSession(records: source.records + [record(setNumber: 4, gym: "Uptown Gym")])
        let mixedGym = WorkoutHistoryCopyPlan.initialGym(for: mixed, defaultGym: "Uptown Gym")
        XCTAssertEqual(mixedGym.name, "")
        XCTAssertFalse(mixedGym.wasChosen)
    }

    func testRepeatGymConfirmationOverridesTheSourceWithoutChangingItsHistory() {
        let source = sourceSession(records: [record(gym: "Downtown Gym")])
        let plan = WorkoutHistoryCopyPlan(session: source, confirmedGym: " Uptown  Gym ")
        let chosenGym = WorkoutHistoryCopyPlan.initialGym(
            for: plan.session, defaultGym: "Home", confirmedGym: plan.confirmedGym
        )
        XCTAssertEqual(chosenGym.name, "Uptown Gym")
        XCTAssertTrue(chosenGym.wasChosen)
        XCTAssertEqual(plan.session.gymName, "Downtown Gym")

        let skipped = WorkoutHistoryCopyPlan.initialGym(for: source, defaultGym: "Home", confirmedGym: "")
        XCTAssertEqual(skipped.name, "")
        XCTAssertTrue(skipped.wasChosen)
    }

    func testSeedPreservesSetTypeWithBlankValuesAndFreshIdentity() throws {
        let sourceID = UUID()
        let source = record(setID: sourceID, setType: .timed, duration: 45)
        let session = sourceSession(records: [source])
        let plan = WorkoutHistoryCopyPlan(session: session)
        let draft = try XCTUnwrap(WorkoutHistoryCopyPlan.seedDrafts(session: session, exercises: plan.workout.exercises).first)
        XCTAssertNotEqual(draft.id, sourceID)
        XCTAssertFalse(draft.isCompleted)
        XCTAssertTrue(draft.weight.isEmpty)
        XCTAssertTrue(draft.reps.isEmpty)
        XCTAssertTrue(draft.duration.isEmpty)
        XCTAssertTrue(draft.notes.isEmpty)
        XCTAssertNil(draft.effortScale)
        XCTAssertTrue(draft.effort.isEmpty)
        XCTAssertEqual(draft.setType, .timed)
        XCTAssertEqual(draft.exerciseCode, plan.workout.exercises.first?.code)
    }

    func testCopyKeepsExerciseWarmUpsAndExcludesSessionCardioAndWarmUp() {
        let session = sourceSession(records: [
            record(),
            record(setNumber: WorkoutSetNumber.warmUp(1), setType: .warmUp),
            record(code: "CARDIO", name: "Treadmill"),
            record(code: "WARMUP", name: "Session warm-up")
        ])
        let plan = WorkoutHistoryCopyPlan(session: session)
        let drafts = WorkoutHistoryCopyPlan.seedDrafts(session: session, exercises: plan.workout.exercises)
        XCTAssertEqual(plan.workout.exercises.count, 1)
        XCTAssertEqual(drafts.count, 2)
        XCTAssertEqual(drafts.filter(\.isWarmUp).count, 1)
        XCTAssertTrue(drafts.allSatisfy { !$0.isCompleted })
        XCTAssertEqual(session.records.count, 4)
    }

    func testConsolidatedSourceExerciseCopiesEverySetWithUniqueLogKeys() {
        let session = sourceSession(records: [
            record(code: "A1", setNumber: 1),
            record(code: "B1", setNumber: 1),
            record(code: "A1", setNumber: WorkoutSetNumber.warmUp(1), setType: .warmUp),
            record(code: "B1", setNumber: WorkoutSetNumber.warmUp(1), setType: .warmUp)
        ])
        let plan = WorkoutHistoryCopyPlan(session: session)
        let drafts = WorkoutHistoryCopyPlan.seedDrafts(session: session, exercises: plan.workout.exercises)
        XCTAssertEqual(drafts.count, 4)
        XCTAssertEqual(Set(drafts.map(\.logKey)).count, 4)
        XCTAssertEqual(drafts.filter { !$0.isWarmUp }.map(\.setNumber), [1, 2])
        XCTAssertEqual(drafts.filter(\.isWarmUp).map(\.setNumber), [1001, 1002])
    }

    func testChangingCopyDateUsesFreshSetIdentityAndKeepsEditedValues() throws {
        let exercise = Exercise(code: "CW01", name: "Squat")
        let saved = WorkoutSetDraft(exercise: exercise, setNumber: 1, weight: "135", reps: "6", notes: "Edited in copy", effortScale: .rir, effort: "1", isCompleted: true)
        let fresh = try XCTUnwrap(WorkoutHistoryCopyPlan.freshDrafts([saved], exercises: [exercise]).first)
        XCTAssertNotEqual(fresh.id, saved.id)
        XCTAssertFalse(fresh.isCompleted)
        XCTAssertEqual(fresh.weight, "135")
        XCTAssertEqual(fresh.reps, "6")
        XCTAssertEqual(fresh.notes, "Edited in copy")
        XCTAssertEqual(fresh.effortScale, .rir)
        XCTAssertEqual(fresh.effort, "1")
        XCTAssertTrue(saved.isCompleted)
    }

    private func sourceSession(records: [WorkoutHistoryRecord]) -> WorkoutHistorySession {
        WorkoutHistorySession(entryDate: "2026-09-20", workoutTitle: "Custom workout", records: records)
    }

    private func record(setID: UUID = UUID(), code: String = "A1", name: String = "Squat", setNumber: Int = 1,
                        setType: WorkoutSetType = .working, duration: Double? = nil, gym: String? = nil,
                        completedAt: Date? = Date()) -> WorkoutHistoryRecord {
        WorkoutHistoryRecord(
            sessionID: UUID(), setID: setID, entryDate: "2026-09-20", workoutTitle: "Custom workout",
            exerciseCode: code, exerciseName: name, gymName: gym, setNumber: setNumber, weightUsed: 25, reps: 8,
            notes: "Controlled tempo", completedAt: completedAt, effortScale: .rir, effortValue: 2,
            setType: setType, durationSeconds: duration
        )
    }
}

final class ExerciseMediaTests: XCTestCase {
    func testMotionURLAcceptsOnlyApprovedProjectArtwork() {
        let approved = "\(AppConfiguration.supabaseURL.absoluteString)/storage/v1/object/public/exercise-images/approved/2026-11-12/"
        XCTAssertNotNil(ExerciseMediaURL.approvedMotionURL(approved + "motion-webp/hip-thrust-machine-benjamin.webp"))
        XCTAssertNotNil(ExerciseMediaURL.approvedMotionURL(approved + "motion-gif/fixture.gif"))
        XCTAssertNil(ExerciseMediaURL.approvedMotionURL(approved + "webp-768/hip-thrust-machine-benjamin.webp"))
        XCTAssertNil(ExerciseMediaURL.approvedMotionURL(approved + "motion-webp/fixture.webp?redirect=example.com"))
        XCTAssertNil(ExerciseMediaURL.approvedMotionURL(approved.replacingOccurrences(of: AppConfiguration.supabaseURL.host!, with: "other.supabase.co") + "motion-webp/fixture.webp"))
        XCTAssertNil(ExerciseMediaURL.approvedMotionURL("file:///tmp/fixture.webp"))
    }

    func testMotionDecodesTimedWebPAndGIFFrames() throws {
        // Two different 2×2 frames, lasting 100 ms and 300 ms.
        let fixtures = [
            "UklGRsQAAABXRUJQVlA4WAoAAAACAAAAAQAAAQAAQU5JTQYAAAAAAAAAAABBTk1GSgAAAAAAAAAAAAEAAAEAAGQAAAJWUDggMgAAADABAJ0BKgIAAgABQCYloAADcAD+8ut///mwP/bz/wR6Af//0uD//pcH//S4P/SkAAAAQU5NRkYAAAAAAAAAAAABAAABAAAsAQAAVlA4IC4AAAA0AQCdASoCAAIAAAAmJaAAA3AA/vtV4///S4P/+lwf/9Lg/9Lg//rV5Vesq6AA",
            "R0lGODlhAgACAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAAAgACAAAIBgABCAQQEAAh+QQBHgABACwAAAAAAgACAIEAAP8AAAAAAAAAAAAIBgABCAQQEAA7"
        ]
        for fixture in fixtures {
            let data = try XCTUnwrap(Data(base64Encoded: fixture))
            let clip = try XCTUnwrap(ExerciseMotionClip.decode(data: data))
            XCTAssertEqual(clip.frames.count, 2)
            XCTAssertEqual(clip.duration, 0.4, accuracy: 0.002)
            XCTAssertEqual(clip.frameIndex(at: 0.05), 0)
            XCTAssertEqual(clip.frameIndex(at: 0.15), 1)
            XCTAssertEqual(clip.frameIndex(at: 0.45), 0)
        }
        XCTAssertNil(ExerciseMotionClip.decode(data: Data(repeating: 0, count: ExerciseMotionClip.maximumBytes + 1)))
        XCTAssertNil(ExerciseMotionClip.decode(data: Data("bad image".utf8)))
    }

    func testPhotoBoundsKeepBothPosesAndRemovePaddedWhiteMatte() throws {
        let first = CGRect(x: 30, y: 54, width: 208, height: 292)
        let second = CGRect(x: 246, y: 54, width: 214, height: 292)
        let image = try photoBoundsFixture(background: .white, panels: [first, second])

        let crop = try XCTUnwrap(ExercisePhotoPanelBounds.normalizedCropRect(in: image))
        assertPhotoBounds(crop, contains: [first, second])
        XCTAssertEqual(crop.minX, 30 / 800.0, accuracy: 0.002)
        XCTAssertEqual(crop.maxX, 460 / 800.0, accuracy: 0.002)
        XCTAssertEqual(crop.minY, 54 / 400.0, accuracy: 0.002)
        XCTAssertEqual(crop.maxY, 346 / 400.0, accuracy: 0.002)
    }

    func testCompactArtworkKeepsOnlyTheFirstRecognizedPhotoPanel() throws {
        let first = CGRect(x: 30, y: 54, width: 208, height: 292)
        let second = CGRect(x: 246, y: 54, width: 214, height: 292)
        let pair = try photoBoundsFixture(background: .white, panels: [first, second])
        let crop = try XCTUnwrap(ExercisePhotoPanelBounds.normalizedCropRect(in: pair, firstPoseOnly: true))

        XCTAssertEqual(crop.minX, first.minX / 800, accuracy: 0.002)
        XCTAssertGreaterThanOrEqual(crop.maxX, first.maxX / 800)
        XCTAssertLessThanOrEqual(crop.maxX, second.minX / 800)

        let single = try photoBoundsFixture(background: .white, panels: [first.union(second)])
        XCTAssertEqual(ExercisePhotoPanelBounds.normalizedCropRect(in: single, firstPoseOnly: true),
                       ExercisePhotoPanelBounds.normalizedCropRect(in: single))
    }

    func testCompactAnatomyCropsReviewedPairsAndLeavesSinglePosesIntact() throws {
        let startPose = CGRect(x: 70, y: 40, width: 260, height: 320)
        let endPose = CGRect(x: 450, y: 40, width: 260, height: 320)
        let pair = try photoBoundsFixture(background: .white, panels: [startPose, endPose])
        let singleWide = try photoBoundsFixture(background: .white, panels: [startPose.union(endPose)])
        let singleSquare = try photoBoundsFixture(background: .white, panels: [startPose], size: CGSize(width: 400, height: 400))
        let reviewedAsset = try XCTUnwrap(UIImage(named: "ExerciseAnatomy-56-hip-thrust-machine")?.cgImage)
        let firstHalf = CGRect(x: 0, y: 0, width: 0.5, height: 1)

        XCTAssertEqual(ExercisePhotoPanelBounds.illustrationFirstPose(in: pair), firstHalf)
        XCTAssertEqual(ExercisePhotoPanelBounds.illustrationFirstPose(in: reviewedAsset, reviewedPair: true), firstHalf)
        XCTAssertNil(ExercisePhotoPanelBounds.illustrationFirstPose(in: singleWide))
        XCTAssertNil(ExercisePhotoPanelBounds.illustrationFirstPose(in: singleSquare, reviewedPair: true))
    }

    func testCompactThumbnailUsesKnownMuscleAndBundledDefaultForUnknownExercises() {
        XCTAssertEqual(ExerciseMuscleHighlight.thumbnailFallbackAsset(for: "Custom Exercise", primaryMuscle: " glutes "),
                       "Muscle-glutes")
        XCTAssertEqual(ExerciseMuscleHighlight.thumbnailFallbackAsset(for: "Seated Cable Row - Overhand", primaryMuscle: nil),
                       "Muscle-back")
        let generic = ExerciseMuscleHighlight.thumbnailFallbackAsset(for: "Custom Exercise", primaryMuscle: nil)
        XCTAssertEqual(generic, "Muscle-full_body")
        XCTAssertNotNil(UIImage(named: generic))
    }

    @MainActor
    func testUnroutableThumbnailLeavesMuscleArtworkAvailable() async throws {
        let invalidURL = try XCTUnwrap(URL(string: "invalid-workout-artwork://thumbnail"))
        let loader = ExerciseRemoteImageLoader()
        await loader.load(urls: [invalidURL], animated: false)

        XCTAssertNil(loader.image)
        XCTAssertFalse(loader.isLoading)
        let fallback = ExerciseMuscleHighlight.thumbnailFallbackAsset(for: "Cable Row", primaryMuscle: "back")
        XCTAssertEqual(fallback, "Muscle-back")
        XCTAssertNotNil(UIImage(named: fallback))
    }

    func testPhotoBoundsKeepFullHeightPosesWithoutCroppingTheirEnds() throws {
        let first = CGRect(x: 24, y: 0, width: 252, height: 400)
        let second = CGRect(x: 284, y: 0, width: 266, height: 400)
        let image = try photoBoundsFixture(
            background: UIColor(red: 0.98, green: 0.97, blue: 0.92, alpha: 1),
            panels: [first, second]
        )

        let crop = try XCTUnwrap(ExercisePhotoPanelBounds.normalizedCropRect(in: image))
        assertPhotoBounds(crop, contains: [first, second])
        XCTAssertEqual(crop.minY, 0, accuracy: 0.002)
        XCTAssertEqual(crop.maxY, 1, accuracy: 0.002)
        XCTAssertEqual(crop.maxX, 550 / 800.0, accuracy: 0.002)
    }

    func testPhotoBoundsUsePanelGeometryWhenTheCornerIsWhiteOrPaleGreen() throws {
        let first = CGRect(x: 8, y: 10, width: 272, height: 338)
        let second = CGRect(x: 290, y: 10, width: 278, height: 338)
        let backgrounds: [UIColor] = [.white, UIColor(red: 0.89, green: 1, blue: 0.86, alpha: 1)]

        for background in backgrounds {
            let image = try photoBoundsFixture(background: background, panels: [first, second], labelsBelowPanels: true)
            let crop = try XCTUnwrap(ExercisePhotoPanelBounds.normalizedCropRect(in: image))
            assertPhotoBounds(crop, contains: [first, second])
            XCTAssertEqual(crop.minY, 10 / 400.0, accuracy: 0.002)
            XCTAssertEqual(crop.maxY, 348 / 400.0, accuracy: 0.002)
            XCTAssertEqual(crop.maxX, 568 / 800.0, accuracy: 0.002)
        }
    }

    func testPhotoBoundsLeaveUnsupportedAndSmallImagesUncropped() throws {
        let blank = try photoBoundsFixture(background: .white, panels: [])
        let narrowArtwork = try photoBoundsFixture(background: .white, panels: [CGRect(x: 250, y: 80, width: 70, height: 240)])
        let small = try photoBoundsFixture(background: .white, panels: [], size: CGSize(width: 20, height: 20))

        XCTAssertNil(ExercisePhotoPanelBounds.normalizedCropRect(in: blank))
        XCTAssertNil(ExercisePhotoPanelBounds.normalizedCropRect(in: narrowArtwork))
        XCTAssertNil(ExercisePhotoPanelBounds.normalizedCropRect(in: small))
    }

    func testPhotoBoundsHandleSixteenByNineAndNewWideCards() throws {
        let layouts: [(CGSize, [CGRect])] = [
            (CGSize(width: 768, height: 432), [
                CGRect(x: 12, y: 14, width: 255, height: 360),
                CGRect(x: 276, y: 14, width: 266, height: 360)
            ]),
            (CGSize(width: 768, height: 334), [
                CGRect(x: 8, y: 8, width: 271, height: 287),
                CGRect(x: 286, y: 8, width: 284, height: 287)
            ])
        ]
        for (size, panels) in layouts {
            let image = try photoBoundsFixture(background: .white, panels: panels,
                                               labelsBelowPanels: true, size: size)
            let crop = try XCTUnwrap(ExercisePhotoPanelBounds.normalizedCropRect(in: image))
            let pixels = CGRect(x: crop.minX * size.width, y: crop.minY * size.height,
                                width: crop.width * size.width, height: crop.height * size.height)
            for panel in panels {
                XCTAssertTrue(pixels.insetBy(dx: -1, dy: -1).contains(panel),
                              "Both exercise poses should remain in the crop")
            }
            XCTAssertLessThan(pixels.maxX, size.width * 0.8, "Instruction panel should be excluded")
            XCTAssertLessThan(pixels.maxY, size.height * 0.9, "Printed pose labels should be excluded")
        }
    }

    private func photoBoundsFixture(
        background: UIColor,
        panels: [CGRect],
        labelsBelowPanels: Bool = false,
        size: CGSize = CGSize(width: 800, height: 400)
    ) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            background.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for (index, panel) in panels.enumerated() {
                UIColor(red: index == 0 ? 0.28 : 0.43, green: 0.35, blue: 0.32, alpha: 1).setFill()
                context.fill(panel)
                // Contrasting details represent the person and gym within each pose.
                UIColor(red: 0.63, green: 0.42, blue: 0.3, alpha: 1).setFill()
                context.fill(CGRect(x: panel.midX - 18, y: panel.minY + 10, width: 36, height: panel.height - 20))
                if labelsBelowPanels {
                    UIColor(red: 0.83, green: 0.98, blue: 0.56, alpha: 1).setFill()
                    context.fill(CGRect(x: panel.minX, y: panel.maxY, width: panel.width, height: 42))
                }
            }
            // Printed title lives outside the photos and must not join their bounds.
            UIColor.black.setFill()
            for y in [120, 155, 190] {
                context.fill(CGRect(x: 620, y: CGFloat(y), width: 155, height: 10))
            }
        }
        return try XCTUnwrap(image.cgImage)
    }

    private func assertPhotoBounds(_ crop: CGRect, contains panels: [CGRect], file: StaticString = #filePath, line: UInt = #line) {
        let pixelBounds = CGRect(x: crop.minX * 800, y: crop.minY * 400, width: crop.width * 800, height: crop.height * 400)
        for panel in panels {
            XCTAssertTrue(pixelBounds.insetBy(dx: -1, dy: -1).contains(panel), "Both start and end pose panels should remain visible", file: file, line: line)
        }
        XCTAssertLessThan(pixelBounds.maxX, 620, "Printed title should stay outside the crop", file: file, line: line)
    }

    func testPreviewResolvesBrandedArtworkThroughExerciseAliases() {
        let approved = previewEntry(name: "Dumbbell Bench Press", aliases: ["DB Bench Press"], image: "https://example.com/card.webp")
        let exercise = Exercise(code: "CW01", name: " db bench press ", prescription: "5-8 reps x 2 sets", rest: "120 sec")
        let media = ExerciseMedia.preview(for: exercise, approvedExercises: [approved])
        XCTAssertEqual(media.imageURL?.absoluteString, approved.imageURL)
        XCTAssertEqual(media.instructions, approved.instructions)
        XCTAssertEqual(media.primaryMuscle, "chest")
        XCTAssertEqual(exercise.prescription, "5-8 reps x 2 sets")
        XCTAssertEqual(exercise.rest, "120 sec")
    }

    func testPreviewPrefersCanonicalArtworkOverAnotherExercisesAlias() {
        let misleading = previewEntry(name: "Incline Press", aliases: ["Bench Press"], image: "https://example.com/incline.webp")
        let exact = previewEntry(name: "Bench Press", aliases: [], image: "https://example.com/flat.webp")
        let media = ExerciseMedia.preview(for: Exercise(code: "A1", name: "Bench Press"), approvedExercises: [misleading, exact])
        XCTAssertEqual(media.imageURL?.absoluteString, exact.imageURL)
    }

    func testPreviewKeepsWorkoutInstructionsWhenMediaIsUnavailable() {
        let exercise = Exercise(code: "A1", name: "Custom Movement", instructions: ["Brace first.", "Move with control."])
        let media = ExerciseMedia.preview(for: exercise, approvedExercises: [])
        XCTAssertNil(media.imageURL)
        XCTAssertEqual(media.instructions, "Brace first.\nMove with control.")
    }

    private func previewEntry(name: String, aliases: [String], image: String) -> ApprovedExercise {
        ApprovedExercise(
            id: UUID(), name: name, aliases: aliases, primaryMuscle: "chest", secondaryMuscles: [],
            equipment: "dumbbell", difficulty: "beginner", movementPattern: "horizontal_push",
            defaultSets: 3, defaultReps: "8-12", defaultRestSeconds: 60, substitutionGroup: "press",
            demoURL: nil, imageURL: image, instructions: "Press with control."
        )
    }

    func testApprovedExerciseDecodesAliasesAndBrandedMedia() throws {
        let id = UUID()
        let json = """
        {
          "id": "\(id.uuidString)",
          "name": "Dumbbell Bench Press",
          "aliases": ["Flat Dumbbell Press", "DB Bench Press"],
          "primary_muscle": "Chest",
          "secondary_muscles": ["Triceps", "Front Delts"],
          "equipment": "Dumbbells",
          "difficulty": "Intermediate",
          "movement_pattern": "Push",
          "default_sets": 3,
          "default_reps": "8-12",
          "default_rest_seconds": 90,
          "substitution_group": "horizontal-press",
          "demo_url": "https://example.com/demo",
          "image_url": "https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/approved/2026-09-29/webp-768/dumbbell-bench-press.webp",
          "motion_url": "https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/approved/2026-09-29/motion/dumbbell-bench-press.webp",
          "instructions": "Press the dumbbells above the chest."
        }
        """

        let exercise = try JSONDecoder().decode(ApprovedExercise.self, from: Data(json.utf8))

        XCTAssertEqual(exercise.id, id)
        XCTAssertEqual(exercise.aliases, ["Flat Dumbbell Press", "DB Bench Press"])
        XCTAssertTrue(exercise.imageURL?.contains("/webp-768/dumbbell-bench-press.webp") == true)
        XCTAssertTrue(exercise.motionURL?.contains("/motion/dumbbell-bench-press.webp") == true)
        XCTAssertEqual(
            ExerciseNameIdentity.canonicalName(for: "flat dumbbell press", approvedExercises: [exercise]),
            "Dumbbell Bench Press"
        )
        XCTAssertEqual(
            ExerciseNameIdentity.canonicalName(for: "DB bench press", approvedExercises: [exercise]),
            "Dumbbell Bench Press"
        )
    }

    func testApprovedExerciseAllowsMissingOptionalMedia() throws {
        let json = """
        {
          "id": "\(UUID().uuidString)",
          "name": "Bodyweight Squat",
          "aliases": [],
          "primary_muscle": "Quadriceps",
          "secondary_muscles": [],
          "equipment": "Bodyweight",
          "difficulty": "Beginner",
          "movement_pattern": "Squat",
          "default_sets": 3,
          "default_reps": "10-12",
          "default_rest_seconds": 60,
          "substitution_group": "squat",
          "demo_url": null,
          "instructions": "Squat with control."
        }
        """

        let exercise = try JSONDecoder().decode(ApprovedExercise.self, from: Data(json.utf8))

        XCTAssertNil(exercise.imageURL)
        XCTAssertNil(exercise.motionURL)
    }

    func testExerciseThumbnailUsesApproved480WebPVariant() throws {
        let full = try XCTUnwrap(URL(string: "https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/approved/2026-09-29/webp-768/dumbbell-bench-press.webp"))

        let thumbnail = try XCTUnwrap(ExerciseMediaURL.thumbnail(for: full))

        XCTAssertEqual(
            thumbnail.absoluteString,
            "https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/approved/2026-09-29/webp-480/dumbbell-bench-press.webp"
        )
    }

    func testExerciseThumbnailDoesNotRewriteUnapprovedOrNonWebPMedia() throws {
        let unapproved = try XCTUnwrap(URL(string: "https://example.com/webp-768/dumbbell-bench-press.webp"))
        let png = try XCTUnwrap(URL(string: "https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/approved/2026-09-29/png/dumbbell-bench-press.png"))

        XCTAssertEqual(ExerciseMediaURL.thumbnail(for: unapproved), unapproved)
        XCTAssertEqual(ExerciseMediaURL.thumbnail(for: png), png)
    }

    func testApprovedBrandedCardsUseThePhotoPanelCropAcrossSupportedImageFormats() throws {
        let branded = try XCTUnwrap(URL(string: "https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/approved/2026-09-29/webp-768/dumbbell-bench-press.webp"))
        let branded480 = try XCTUnwrap(URL(string: "https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/approved/2026-09-29/webp-480/arnold-press.webp"))
        let legacy = try XCTUnwrap(URL(string: "https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/approved/dumbbell-bench-press.png"))
        let outside = try XCTUnwrap(URL(string: "https://example.com/webp-768/dumbbell-bench-press.webp"))

        XCTAssertTrue(ExerciseMediaURL.isBrandedCard(branded))
        XCTAssertTrue(ExerciseMediaURL.isBrandedCard(branded480))
        XCTAssertEqual(ExerciseMediaURL.thumbnail(for: branded480), branded480)
        XCTAssertTrue(ExerciseMediaURL.isBrandedCard(legacy))
        XCTAssertFalse(ExerciseMediaURL.isBrandedCard(outside))
    }

    func testExerciseMediaUsesThumbnailBeforeFullResolutionFallback() throws {
        let full = try XCTUnwrap(URL(string: "https://example.com/card-768.webp"))
        let thumbnail = try XCTUnwrap(URL(string: "https://example.com/card-480.webp"))
        let media = ExerciseMedia(
            imageURL: full,
            thumbnailURL: thumbnail,
            instructions: "Brace, lower with control, and press to the start position.",
            primaryMuscle: "Chest",
            equipment: "Dumbbells",
            fallbackDemoURL: nil
        )

        XCTAssertTrue(media.hasVisual)
        XCTAssertEqual(media.thumbnailURLs, [thumbnail, full])
        XCTAssertFalse(media.instructions.isEmpty)
        XCTAssertFalse(media.cropsThumbnailToPhotoPanels)
    }

    func testUploadedLibraryVideoOverridesOlderAssignedDemo() {
        let uploaded = "https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-videos/squat/demo.mp4"
        let exercise = Exercise(code: "A1", name: "Squat", video: "https://youtu.be/older-demo")

        XCTAssertEqual(
            ExerciseMediaURL.preferredDemoURL(for: exercise, approvedDemoURL: uploaded)?.absoluteString,
            uploaded
        )
    }

    func testAssignedDemoPrecedesLibraryYouTubeDemo() {
        let assigned = "https://youtu.be/assigned-demo"
        let exercise = Exercise(code: "A1", name: "Squat", video: assigned)

        XCTAssertEqual(
            ExerciseMediaURL.preferredDemoURL(
                for: exercise,
                approvedDemoURL: "https://youtu.be/library-demo"
            )?.absoluteString,
            assigned
        )
    }

    func testLibraryDemoPrecedesSearchFallbackWhenPlanHasNoDemo() {
        let library = "https://youtu.be/library-demo"
        let exercise = Exercise(code: "A1", name: "Squat")

        XCTAssertEqual(
            ExerciseMediaURL.preferredDemoURL(for: exercise, approvedDemoURL: library)?.absoluteString,
            library
        )
    }

    func testExerciseVideoPlaybackUsesNativePlayerForUploadedMP4() throws {
        let url = try XCTUnwrap(URL(string: "\(AppConfiguration.supabaseURL.absoluteString)/storage/v1/object/public/exercise-videos/press/demo.mp4"))
        XCTAssertEqual(ExerciseVideoPlayback.destination(for: url), .native(url))
    }

    func testEverySavedYouTubeVariantOpensAnExternalWatchPage() throws {
        let entries = [
            "https://www.youtube.com/watch?v=abc123XYZ_0",
            "https://youtu.be/abc123XYZ_0",
            "https://www.youtu.be/abc123XYZ_0",
            "https://m.youtube.com/shorts/abc123XYZ_0",
            "https://www.youtube.com/live/abc123XYZ_0",
            "https://www.youtube-nocookie.com/embed/abc123XYZ_0?autoplay=1&loop=1",
            "http://www.youtube.com/v/abc123XYZ_0"
        ]
        let expected = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=abc123XYZ_0"))
        for entry in entries {
            let url = try XCTUnwrap(URL(string: entry))
            XCTAssertEqual(ExerciseVideoPlayback.destination(for: url), .external(expected), entry)
        }
    }

    func testExternalDemoKeepsTimestampAndPlaylistButDropsShareParameter() throws {
        let value = "https://youtu.be/abc123XYZ_0?t=18&list=PL123&index=2&si=share-token"
        let url = try XCTUnwrap(URL(string: value))
        let expected = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=abc123XYZ_0&t=18&list=PL123&index=2"))
        XCTAssertEqual(ExerciseVideoPlayback.destination(for: url), .external(expected))
    }

    func testFirstPartyWebMKeepsUploadedVideoPlayer() throws {
        let url = try XCTUnwrap(URL(string: "\(AppConfiguration.supabaseURL.absoluteString)/storage/v1/object/public/exercise-videos/press/demo.webm"))
        XCTAssertEqual(ExerciseVideoPlayback.destination(for: url), .uploadedWebM(url))
    }

    func testFallbackAndUntrustedPagesNeverUseAnInlinePlayer() throws {
        for value in [
            "https://www.youtube.com/results?search_query=bench%20press",
            "https://www.youtube-nocookie.com/embed/bad",
            "https://example.com/demo?exercise=press",
            "https://www.youtube.com.example.com/embed/abc123XYZ_0",
            "https://example.com/demo.mp4",
            "https://another-project.supabase.co/storage/v1/object/public/exercise-videos/demo.webm",
            "https://another-project.supabase.co/storage/v1/object/public/exercise-videos/demo.mp4",
            "https://\(AppConfiguration.supabaseURL.host!):8443/storage/v1/object/public/exercise-videos/demo.webm",
            "https://project.supabase.co.example.com/storage/v1/object/public/exercise-videos/demo.webm"
        ] {
            let url = try XCTUnwrap(URL(string: value))
            XCTAssertEqual(ExerciseVideoPlayback.destination(for: url), .external(url))
        }
        for value in ["javascript:alert(1)", "file:///tmp/demo.mp4", "https://user@www.youtube.com/watch?v=abc123XYZ_0"] {
            let url = try XCTUnwrap(URL(string: value))
            XCTAssertNil(ExerciseVideoPlayback.destination(for: url))
        }
    }

    func testUploadedWebMDocumentConfinesRedirectsAndRemoteNavigation() throws {
        let host = try XCTUnwrap(AppConfiguration.supabaseURL.host)
        let validURL = try XCTUnwrap(URL(string: "https://\(host):443/storage/v1/object/public/exercise-videos/demo.webm"))
        let offOrigin = try XCTUnwrap(URL(string: "https://another-project.supabase.co/storage/v1/object/public/exercise-videos/demo.webm"))
        let youtube = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=abc123XYZ_0"))
        XCTAssertEqual(ExerciseVideoPlayback.destination(for: validURL), .uploadedWebM(validURL))
        let html = try XCTUnwrap(ExerciseVideoPlayback.uploadedWebMDocument(for: validURL))
        XCTAssertTrue(html.contains("default-src 'none'; media-src https://\(host):443"))
        XCTAssertTrue(html.contains(validURL.absoluteString))
        XCTAssertNil(ExerciseVideoPlayback.uploadedWebMDocument(for: offOrigin))
        XCTAssertNil(ExerciseVideoPlayback.uploadedWebMDocument(for: youtube))
        XCTAssertTrue(ExerciseVideoPlayback.allowsUploadedWebMNavigation(to: URL(string: "about:blank")))
        for remoteNavigation in [validURL, offOrigin, youtube] {
            XCTAssertFalse(ExerciseVideoPlayback.allowsUploadedWebMNavigation(to: remoteNavigation))
        }
    }
}
