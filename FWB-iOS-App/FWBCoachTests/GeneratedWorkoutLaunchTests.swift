import XCTest
@testable import FWBCoach

final class GeneratedWorkoutLaunchTests: XCTestCase {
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
