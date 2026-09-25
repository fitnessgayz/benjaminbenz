#if DEBUG
import SwiftUI

/// Renders the production workout chooser from an in-memory program, without signing in.
struct WorkoutOptionsAuditRootView: View {
    private static let program: ClientProgram = {
        let base = ClientProgram.preview
        return ClientProgram(
            id: base.id, clientEmail: base.clientEmail, clientName: base.clientName, initials: base.initials,
            programTitle: "Weekly Superset Strength + Pickleball Mobility", programSummary: base.programSummary,
            sessionCountUsed: base.sessionCountUsed, sessionCountTotal: base.sessionCountTotal,
            fitnessGoal: base.fitnessGoal, focusTarget: base.focusTarget,
            coachNoteTitle: base.coachNoteTitle, coachNoteBody: base.coachNoteBody, nutritionPlan: base.nutritionPlan,
            workouts: (1...7).map { index in
                Workout(title: "Workout \(index)", focus: "Strength", format: "single", exercises: base.workouts[0].exercises)
            }, updatedAt: nil, syncSource: nil, sourceVersion: nil
        )
    }()
    @StateObject private var store = ClientProgramStore(previewProgram: Self.program)

    var body: some View {
        NavigationStack {
            WorkoutLibraryView(store: store, clientEmail: ClientProgram.preview.clientEmail)
        }
        .preferredColorScheme(ProcessInfo.processInfo.arguments.contains("--workout-options-audit-dark") ? .dark : .light)
    }
}

/// Exercises the production generator and logger with local fixture data only.
struct WorkoutGeneratorAuditRootView: View {
    var body: some View {
        NavigationStack {
            WorkoutGeneratorView(previewLibrary: Self.library)
        }
        .preferredColorScheme(.light)
    }

    static let library: [ApprovedExercise] = [
        exercise("Dumbbell Floor Press", muscle: "chest", equipment: "dumbbell", movement: "horizontal_push"),
        exercise("Push-Up", muscle: "chest", equipment: "bodyweight", movement: "horizontal_push"),
        exercise("Dumbbell Row", muscle: "back", equipment: "dumbbell", movement: "horizontal_pull"),
        exercise("Cable Row", muscle: "back", equipment: "cable", movement: "horizontal_pull"),
        exercise("Goblet Squat", muscle: "quads", equipment: "dumbbell", movement: "squat"),
        exercise("Bodyweight Squat", muscle: "quads", equipment: "bodyweight", movement: "squat"),
        exercise("Dumbbell Romanian Deadlift", muscle: "hamstrings", equipment: "dumbbell", movement: "hinge"),
        exercise("Glute Bridge", muscle: "glutes", equipment: "bodyweight", movement: "hinge"),
        exercise("Dumbbell Curl", muscle: "biceps", equipment: "dumbbell", movement: "curl"),
        exercise("Cable Triceps Pushdown", muscle: "triceps", equipment: "cable", movement: "extension"),
        exercise("Plank", muscle: "core", equipment: "bodyweight", movement: "hold", reps: "30 sec"),
        exercise("Side Plank", muscle: "core", equipment: "bodyweight", movement: "hold", reps: "20 sec each")
    ]

    private static func exercise(_ name: String, muscle: String, equipment: String, movement: String, reps: String = "8-12") -> ApprovedExercise {
        ApprovedExercise(
            id: ContinuitySync.stableUUID(namespace: "workout-generator-audit", name: name),
            name: name, aliases: [], primaryMuscle: muscle, secondaryMuscles: [],
            equipment: equipment, difficulty: "beginner", movementPattern: movement,
            defaultSets: 3, defaultReps: reps, defaultRestSeconds: 60,
            substitutionGroup: muscle, demoURL: nil, instructions: "Move with control."
        )
    }
}
#endif
