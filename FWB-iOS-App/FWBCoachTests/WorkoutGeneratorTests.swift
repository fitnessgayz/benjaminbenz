import XCTest
@testable import FWBCoach

final class WorkoutGeneratorTests: XCTestCase {
    private var now: Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 9, day: 25, hour: 12))!
    }

    func testFullBodyAlwaysIncludesPushPullAndLegsWithinRequestedTime() throws {
        for minutes in WorkoutGenerator.durations {
            for intensity in WorkoutGenerationIntensity.allCases {
                for seed in UInt64(0)..<8 {
                    let preferences = WorkoutGenerationPreferences(minutes: minutes, intensity: intensity)
                    let plan = try generate(library(), preferences, seed: seed)
                    let muscles = Set(plan.exercises.map { $0.source.primaryMuscle })
                    XCTAssertFalse(muscles.isDisjoint(with: ["chest", "shoulders"]))
                    XCTAssertFalse(muscles.isDisjoint(with: ["back", "lats"]))
                    XCTAssertFalse(muscles.isDisjoint(with: ["quads", "hamstrings", "glutes"]))
                    XCTAssertLessThanOrEqual(plan.estimatedMinutes, minutes)
                    XCTAssertGreaterThan(plan.estimatedMinutes, 3)
                }
            }
        }
    }

    func testBroadFocusPreservesRequiredMuscleGroups() throws {
        let expected: [(WorkoutGenerationFocus, [[String]])] = [
            (.upperBody, [["chest", "shoulders"], ["back", "lats"]]),
            (.lowerBody, [["quads"], ["hamstrings", "glutes"]]),
            (.chestBack, [["chest"], ["back", "lats"]]),
            (.arms, [["biceps"], ["triceps"]])
        ]
        for (focus, groups) in expected {
            let plan = try generate(library(), WorkoutGenerationPreferences(focus: focus, minutes: 20))
            let muscles = Set(plan.exercises.map { $0.source.primaryMuscle })
            for group in groups { XCTAssertFalse(muscles.isDisjoint(with: group)) }
            XCTAssertTrue(muscles.isSubset(of: Set(focus.muscles)))
        }
    }

    func testSingleMuscleWorkoutsAreCappedAtFourExercises() throws {
        let plan = try generate((1...7).map { entry("Press \($0)") }, WorkoutGenerationPreferences(focus: .chest, minutes: 60))
        XCTAssertEqual(plan.exercises.count, 4)
        XCTAssertTrue(plan.notes.contains { $0.contains("Choose more equipment") })
    }

    func testEquipmentSelectionAllowsBodyweightButNoUnavailableEquipment() throws {
        let plan = try generate([
            entry("Floor Push-Up", equipment: "bodyweight"),
            entry("Dumbbell Floor Press", equipment: "dumbbell"),
            entry("Cable Fly", equipment: "cable"),
            entry("Barbell Floor Press", equipment: "barbell")
        ], WorkoutGenerationPreferences(focus: .chest, equipment: [.dumbbell]))
        XCTAssertEqual(Set(plan.exercises.map { $0.source.equipment }), ["bodyweight", "dumbbell"])
    }

    func testEmptyEquipmentSelectionStillAllowsBodyweight() throws {
        let plan = try generate([entry("Push-Up", equipment: "bodyweight")], WorkoutGenerationPreferences(focus: .chest, equipment: []))
        XCTAssertEqual(plan.exercises.count, 1)
    }

    func testBenchDependentExercisesNeedBenchAndPrimaryEquipment() throws {
        let names = ["Dumbbell Bench Press", "Incline Dumbbell Press", "Decline Dumbbell Press", "Dumbbell Chest Fly"]
        for name in names {
            let exercise = entry(name, equipment: "dumbbell")
            XCTAssertThrowsError(try generate([exercise], WorkoutGenerationPreferences(focus: .chest, equipment: [.dumbbell])))
            XCTAssertThrowsError(try generate([exercise], WorkoutGenerationPreferences(focus: .chest, equipment: [.bench])))
            XCTAssertEqual(try generate([exercise], WorkoutGenerationPreferences(focus: .chest, equipment: [.dumbbell, .bench])).exercises.count, 1)
        }
    }

    func testUnrepresentedStationsAndRacksRequireFullGym() throws {
        let stationExercises = [
            entry("Pull-Up", muscle: "back", equipment: "bodyweight"),
            entry("Hanging Leg Raise", muscle: "core", equipment: "bodyweight"),
            entry("Inverted Row", muscle: "back", equipment: "bodyweight"),
            entry("Dip", muscle: "triceps", equipment: "bodyweight"),
            entry("Barbell Back Squat", muscle: "quads", equipment: "barbell"),
            entry("Back Extension", muscle: "hamstrings", equipment: "bodyweight")
        ]
        for exercise in stationExercises {
            let focus = WorkoutGenerationFocus(rawValue: exercise.primaryMuscle)!
            XCTAssertThrowsError(try generate([exercise], WorkoutGenerationPreferences(focus: focus, equipment: [.bodyweight, .bench, .barbell])))
            XCTAssertEqual(try generate([exercise], WorkoutGenerationPreferences(focus: focus, equipment: [.fullGym])).exercises.count, 1)
        }
    }

    func testBenchDipsAndMachineInclineDoNotRequireExtraStations() throws {
        XCTAssertEqual(try generate([entry("Bench Dip", muscle: "triceps", equipment: "bodyweight")], WorkoutGenerationPreferences(focus: .triceps, equipment: [.bench])).exercises.count, 1)
        XCTAssertEqual(try generate([entry("Incline Chest Press", equipment: "machine")], WorkoutGenerationPreferences(focus: .chest, equipment: [.machine])).exercises.count, 1)
    }

    func testEasyExcludesIntermediateAndEveryIntensityExcludesAdvanced() throws {
        let exercises = [entry("Beginner Press"), entry("Intermediate Press", difficulty: "intermediate"), entry("Advanced Press", difficulty: "advanced")]
        let easy = try generate(exercises, WorkoutGenerationPreferences(focus: .chest, intensity: .easy))
        XCTAssertEqual(easy.exercises.map { $0.source.name }, ["Beginner Press"])
        for intensity in WorkoutGenerationIntensity.allCases {
            let plan = try generate(exercises, WorkoutGenerationPreferences(focus: .chest, intensity: intensity))
            XCTAssertFalse(plan.exercises.contains { $0.source.difficulty == "advanced" })
            XCTAssertTrue(plan.exercises.allSatisfy { $0.sets <= (intensity == .easy ? 2 : intensity == .moderate ? 3 : 4) })
        }
    }

    func testSharedRecoveryEntriesNeverReplaceStrengthExercises() throws {
        let recovery = ["mobility", "stretch", "stretching", "flexibility", "  ReCoVeRy  "]
            .map { entry("Gentle \($0)", movement: $0, reps: "20-30 sec", sets: 2, rest: 20) }
        for intensity in WorkoutGenerationIntensity.allCases {
            let preferences = WorkoutGenerationPreferences(focus: .chest, intensity: intensity)
            XCTAssertThrowsError(try generate(recovery, preferences))
            let plan = try generate(recovery + [entry("Push-Up")], preferences)
            XCTAssertEqual(plan.exercises.map { $0.source.name }, ["Push-Up"])
        }
    }

    func testRecoveryEntriesAreExcludedFromStrengthSwaps() throws {
        let plan = try generate([entry("Push-Up")], WorkoutGenerationPreferences(focus: .chest))
        let stretch = entry("Supine Chest Stretch", movement: "stretching", reps: "20-30 sec", sets: 2, rest: 20)
        let press = entry("Another Press")
        let alternatives = WorkoutGenerator.alternatives(for: plan.exercises[0], in: plan, library: [stretch, press], history: [], now: now)
        XCTAssertEqual(alternatives.map { $0.source.id }, [press.id])
        let replacement = GeneratedWorkoutExercise(source: stretch, sets: 2, reps: "20-30 sec", restSeconds: 45)
        XCTAssertThrowsError(try WorkoutGenerator.replacing(at: 0, with: replacement, in: plan))
    }

    func testInvalidMetadataNeverEntersGeneratedPlan() throws {
        let invalid = [
            entry("Unsupported Muscle", muscle: "unknown"), entry("Unsupported Equipment", equipment: "kettlebell"),
            entry("Missing Movement", movement: " "), entry("No Sets", sets: 0), entry("Too Many Sets", sets: 11),
            entry("Negative Rest", rest: -1), entry("Excess Rest", rest: 601), entry("AMRAP", reps: "AMRAP"),
            entry("Failure", reps: "to failure"), entry("High Reps", reps: "31"), entry("Reverse Range", reps: "12-8"),
            entry("Zero Reps", reps: "0"), entry("Long Hold", reps: "121 sec"), entry("x"), entry("---")
        ]
        for exercise in invalid {
            XCTAssertThrowsError(try generate([exercise], WorkoutGenerationPreferences(focus: .chest)), exercise.name)
        }
        let plan = try generate(invalid + [entry("Valid Press")], WorkoutGenerationPreferences(focus: .chest))
        XCTAssertEqual(plan.exercises.map { $0.source.name }, ["Valid Press"])
    }

    func testDuplicateNamesAndIDsAreExcluded() throws {
        let first = entry("Flat Press")
        let plan = try generate([
            first, entry("flat-press"), entry("Different Name", id: first.id), entry("Another Press")
        ], WorkoutGenerationPreferences(focus: .chest))
        XCTAssertEqual(plan.exercises.count, 2)
        XCTAssertEqual(Set(plan.exercises.map(\.id)).count, 2)
    }

    func testNumericAndUnilateralTargetsSurviveConversionWithRestAndInstructions() throws {
        for reps in ["8-12 each", "8-12 per side", "8-12/side"] {
            let plan = try generate([entry("Single Arm Press", reps: reps, rest: 90)], WorkoutGenerationPreferences(focus: .chest))
            let generated = try XCTUnwrap(plan.exercises.first)
            let exercise = generated.exercise(code: "CW1")
            XCTAssertEqual(generated.reps, reps)
            XCTAssertEqual(exercise.prescription, "8-12 reps/side x 3 sets")
            XCTAssertEqual(exercise.code, "CW1")
            XCTAssertEqual(exercise.rest, "90 sec")
            XCTAssertEqual(exercise.instructions, ["Move with control.", "Keep a comfortable range."])
            XCTAssertFalse(exercise.prescription.contains("kg"))
            XCTAssertFalse(exercise.prescription.contains("lb"))
        }
    }

    func testTimedTargetsAndBothSidesAreIncludedInEstimate() throws {
        let oneSide = try generate([entry("Hold", muscle: "core", reps: "30 s")], WorkoutGenerationPreferences(focus: .core))
        let eachSide = try generate([entry("Side Hold", muscle: "core", reps: "30 s each")], WorkoutGenerationPreferences(focus: .core))
        XCTAssertEqual(oneSide.exercises.first?.prescription, "30 sec x 3 sets")
        XCTAssertEqual(eachSide.exercises.first?.prescription, "30 sec/side x 3 sets")
        XCTAssertEqual(oneSide.estimatedMinutes, 8)
        XCTAssertEqual(eachSide.estimatedMinutes, 9)
        let minutes = try generate([entry("Hold", muscle: "core", reps: "1 min per side")], WorkoutGenerationPreferences(focus: .core))
        XCTAssertEqual(minutes.exercises.first?.prescription, "1 min/side x 3 sets")
        XCTAssertEqual(minutes.estimatedMinutes, 12)
    }

    func testLongUnilateralExerciseCannotCrowdOutRequiredMuscles() throws {
        let plan = try generate([
            entry("Long Push Hold", reps: "120 sec each", sets: 4, rest: 180),
            entry("Row", muscle: "back", reps: "120 sec each", sets: 4, rest: 180),
            entry("Squat", muscle: "quads", reps: "120 sec each", sets: 4, rest: 180)
        ], WorkoutGenerationPreferences(minutes: 20, intensity: .challenging))
        XCTAssertEqual(Set(plan.exercises.map { $0.source.primaryMuscle }), ["chest", "back", "quads"])
        XCTAssertEqual(plan.exercises.map(\.sets), [1, 1, 1])
        XCTAssertLessThanOrEqual(plan.estimatedMinutes, 20)
    }

    func testRecentHistoryVariesSelectionThroughAliasesWithoutCreatingWeightTargets() throws {
        let recent = entry("Familiar Press", aliases: ["Old Press Name"])
        let exercises = [recent] + (1...4).map { entry("Fresh Press \($0)") }
        let history = [record("Old Press Name", date: "2026-09-25")]
        let plan = try WorkoutGenerator.generate(library: exercises, history: history, preferences: WorkoutGenerationPreferences(focus: .chest, minutes: 60), seed: 42, now: now)
        XCTAssertFalse(plan.exercises.contains { $0.id == recent.id })
        XCTAssertTrue(plan.notes.contains { $0.contains("Recent exercise history") })
        XCTAssertTrue(plan.exercises.allSatisfy { !$0.prescription.contains("999") })
    }

    func testFutureOldAndMalformedHistoryDoesNotChangeSelection() throws {
        let exercises = (1...6).map { entry("Press \($0)") }
        let preferences = WorkoutGenerationPreferences(focus: .chest, minutes: 60)
        let baseline = try generate(exercises, preferences)
        let history = ["2026-09-26", "2026-09-10", "2026-02-30", "2026-9-25", "invalid"].map { record("Press 1", date: $0) }
        let actual = try WorkoutGenerator.generate(library: exercises, history: history, preferences: preferences, seed: 42, now: now)
        XCTAssertEqual(actual, baseline)
    }

    func testSameSeedProducesSamePlanAndFourteenDayHistoryIsUsed() throws {
        let exercises = library()
        XCTAssertEqual(try generate(exercises, WorkoutGenerationPreferences()), try generate(exercises, WorkoutGenerationPreferences()))
        let history = [record("Push-Up", date: "2026-09-11")]
        let plan = try WorkoutGenerator.generate(library: exercises, history: history, preferences: WorkoutGenerationPreferences(), seed: 42, now: now)
        XCTAssertTrue(plan.recentHistoryUsed)
    }

    func testEmptyLibraryMissingRequiredGroupAndInvalidDurationFailClearly() {
        XCTAssertThrowsError(try generate([], WorkoutGenerationPreferences()))
        XCTAssertThrowsError(try generate([entry("Push-Up")], WorkoutGenerationPreferences()))
        XCTAssertThrowsError(try generate(library(), WorkoutGenerationPreferences(minutes: 25))) { error in
            XCTAssertEqual(error.localizedDescription, "Choose a 20, 30, 45, or 60 minute workout.")
        }
    }

    func testSparseLibraryReturnsHonestShortageNote() throws {
        let plan = try generate([entry("Push-Up")], WorkoutGenerationPreferences(focus: .chest, minutes: 60))
        XCTAssertEqual(plan.exercises.count, 1)
        XCTAssertLessThan(plan.estimatedMinutes, 60)
        XCTAssertTrue(plan.notes.contains { $0.contains("about \(plan.estimatedMinutes) minutes") })
    }

    func testSwapsPreferEquivalentMovementAndStayWithinEquipmentAndTime() throws {
        let original = entry("Floor Press", equipment: "dumbbell", group: "horizontal_press")
        let plan = try generate([original], WorkoutGenerationPreferences(focus: .chest, equipment: [.dumbbell], minutes: 20))
        let equivalent = entry("Another Floor Press", equipment: "dumbbell", group: "horizontal_press")
        let alternatives = WorkoutGenerator.alternatives(for: plan.exercises[0], in: plan, library: [
            original, equivalent, entry("Push-Up", equipment: "bodyweight", movement: "push"),
            entry("Bench Press", equipment: "dumbbell"), entry("Cable Press", equipment: "cable")
        ], history: [], now: now)
        XCTAssertEqual(alternatives.first?.id, equivalent.id)
        XCTAssertEqual(alternatives.count, 2)
        let replaced = try WorkoutGenerator.replacing(at: 0, with: XCTUnwrap(alternatives.first), in: plan)
        XCTAssertEqual(replaced.exercises.first?.id, equivalent.id)
        XCTAssertLessThanOrEqual(replaced.estimatedMinutes, 20)
    }

    func testSwapRejectsDuplicatesWrongEquipmentMissingGroupAndOvertime() throws {
        let plan = try generate(library(), WorkoutGenerationPreferences(minutes: 20))
        XCTAssertThrowsError(try WorkoutGenerator.replacing(at: 0, with: plan.exercises[1], in: plan))
        XCTAssertThrowsError(try WorkoutGenerator.replacing(at: -1, with: plan.exercises[0], in: plan))
        let chest = try generate([entry("Push-Up", equipment: "bodyweight")], WorkoutGenerationPreferences(focus: .chest, equipment: [.bodyweight]))
        let cable = GeneratedWorkoutExercise(source: entry("Cable Fly", equipment: "cable"), sets: 3, reps: "10", restSeconds: 60)
        XCTAssertThrowsError(try WorkoutGenerator.replacing(at: 0, with: cable, in: chest))
        let balanced = try generate([
            entry("Push-Up"), entry("Row", muscle: "back"), entry("Squat", muscle: "quads")
        ], WorkoutGenerationPreferences(minutes: 20))
        let pullIndex = try XCTUnwrap(balanced.exercises.firstIndex { $0.source.primaryMuscle == "back" })
        let extraPush = GeneratedWorkoutExercise(source: entry("Another Push-Up"), sets: 1, reps: "10", restSeconds: 60)
        XCTAssertThrowsError(try WorkoutGenerator.replacing(at: pullIndex, with: extraPush, in: balanced))
        let core = try generate([entry("Plank", muscle: "core")], WorkoutGenerationPreferences(focus: .core, minutes: 20))
        let long = GeneratedWorkoutExercise(source: entry("Long Hold", muscle: "core", reps: "120 sec/side"), sets: 4, reps: "120 sec/side", restSeconds: 180)
        XCTAssertThrowsError(try WorkoutGenerator.replacing(at: 0, with: long, in: core))
    }

    func testOnlySafeApprovedDemoURLsAreCarriedIntoWorkout() throws {
        let accepted = ["https://www.youtube.com/watch?v=abc", "https://youtu.be/abc", "https://project-id.supabase.co/storage/v1/object/public/exercise-videos/coach/video-1.mp4"]
        let rejected = ["http://youtube.com/watch?v=abc", "javascript:alert(1)", "https://youtube.com.evil.test/video", "https://user:password@youtube.com/watch?v=abc", "https://project.supabase.co/storage/v1/object/public/other/video.mp4", "https://project.supabase.co/storage/v1/object/public/exercise-videos/video.mp4?token=private"]
        for url in accepted + rejected {
            let plan = try generate([entry("Press", demo: url)], WorkoutGenerationPreferences(focus: .chest))
            XCTAssertEqual(plan.exercises[0].exercise(code: "CW1").video, accepted.contains(url) ? url : "")
        }
    }

    private func generate(_ exercises: [ApprovedExercise], _ preferences: WorkoutGenerationPreferences, seed: UInt64 = 42) throws -> GeneratedWorkoutPlan {
        try WorkoutGenerator.generate(library: exercises, history: [], preferences: preferences, seed: seed, now: now)
    }

    private func entry(
        _ name: String, id: UUID = UUID(), aliases: [String] = [], muscle: String = "chest",
        equipment: String = "bodyweight", difficulty: String = "beginner", movement: String = "horizontal_push",
        reps: String = "10", sets: Int = 3, rest: Int = 60, group: String = "", demo: String? = nil
    ) -> ApprovedExercise {
        ApprovedExercise(id: id, name: name, aliases: aliases, primaryMuscle: muscle, secondaryMuscles: [],
                         equipment: equipment, difficulty: difficulty, movementPattern: movement,
                         defaultSets: sets, defaultReps: reps, defaultRestSeconds: rest,
                         substitutionGroup: group, demoURL: demo, instructions: "Move with control.\nKeep a comfortable range.")
    }

    private func library() -> [ApprovedExercise] {
        [
            entry("Push-Up"), entry("Dumbbell Floor Press", equipment: "dumbbell"),
            entry("Cable Row", muscle: "back", equipment: "cable", movement: "horizontal_pull"),
            entry("Lat Pulldown", muscle: "lats", equipment: "machine", movement: "vertical_pull"),
            entry("Squat", muscle: "quads", movement: "squat"),
            entry("Dumbbell Romanian Deadlift", muscle: "hamstrings", equipment: "dumbbell", movement: "hinge"),
            entry("Glute Bridge", muscle: "glutes", movement: "hip_extension"),
            entry("Standing Dumbbell Press", muscle: "shoulders", equipment: "dumbbell", movement: "vertical_push"),
            entry("Dumbbell Curl", muscle: "biceps", equipment: "dumbbell", movement: "elbow_flexion"),
            entry("Cable Pushdown", muscle: "triceps", equipment: "cable", movement: "elbow_extension"),
            entry("Calf Raise", muscle: "calves", movement: "plantar_flexion"),
            entry("Plank", muscle: "core", movement: "anti_extension", reps: "30 sec"),
            entry("Adductor Machine", muscle: "adductors", equipment: "machine", movement: "adduction")
        ]
    }

    private func record(_ name: String, date: String) -> WorkoutHistoryRecord {
        WorkoutHistoryRecord(entryDate: date, workoutTitle: "Previous session", exerciseCode: "A1", exerciseName: name,
                             setNumber: 1, weightUsed: 999, reps: 10, notes: nil)
    }
}
