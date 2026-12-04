import Foundation

extension FWBWatchLibrary {
    /// A few public Explore routines for a Watch that has not synced yet.
    /// Assigned programs and saved gyms are supplied by the signed-in iPhone.
    static let bundled = makeBundled()

    private static func makeBundled() -> Self {
        let routines = [
            starter("home-foundations", "Full Body Foundations", category: "At-Home Routines", [
                move("Bodyweight Squat", sets: 2, reps: 8),
                move("Push-Up", sets: 2, reps: 5),
                move("Glute Bridge", sets: 2, reps: 10),
                move("Dead Bug", sets: 2, reps: 6)
            ]),
            starter("home-lower-core", "Lower Body & Core", category: "At-Home Routines", [
                move("Reverse Lunge", sets: 3, reps: 8),
                move("Single-Leg Glute Bridge", sets: 3, reps: 8),
                move("Bodyweight Squat", sets: 3, reps: 12),
                move("Dead Bug", sets: 3, reps: 8),
                move("Side Plank", sets: 2, durationSeconds: 20)
            ]),
            starter("benjamin-full-body", "Full Body Day", category: "Benjamin’s Routine · Intermediate", [
                move("Hip Thrust Machine", sets: 3, reps: 8),
                move("Linear Hack Squat", sets: 3, reps: 8),
                move("One Dumbbell Bulgarian Split Squat", sets: 3, reps: 8),
                move("Machine Chest Press", sets: 3, reps: 8),
                move("Lat Pulldown", sets: 3, reps: 8)
            ]),
            starter("arms-day", "Arms Day", category: "Targeted Routines", [
                move("Barbell Curl", sets: 3, reps: 8),
                move("Incline Dumbbell Curl", sets: 3, reps: 10),
                move("Cable Triceps Pushdown", sets: 3, reps: 10),
                move("Overhead Dumbbell Triceps Extension", sets: 3, reps: 10)
            ])
        ]
        let otherExercises = [
            "Barbell Back Squat", "Barbell Bench Press", "Barbell Deadlift", "Barbell Row",
            "Bird Dog", "Bulgarian Split Squat", "Cable Chest Fly", "Cable Crunch", "Dumbbell Bench Press",
            "Dumbbell Curl", "Dumbbell Lateral Raise", "Dumbbell Reverse Lunge", "Dumbbell Romanian Deadlift",
            "Farmer’s Carry", "Goblet Squat", "Hammer Curl", "Hip Thrust", "Incline Dumbbell Press",
            "Leg Extension", "Leg Press", "Lying Leg Raise", "One-Arm Dumbbell Row", "Plank", "Pull-Up",
            "Romanian Deadlift", "Seated Cable Row", "Seated Leg Curl", "Standing Calf Raise",
            "Standing Dumbbell Shoulder Press", "Treadmill Walk", "Running"
        ]
        let names = Set(otherExercises + routines.flatMap { $0.exercises.map(\.name) })
        return Self(accountID: nil, exercises: names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending },
                    gyms: ["Home / Outdoors"], routines: routines, trainerWorkouts: [])
    }

    private static func starter(
        _ id: String, _ title: String, category: String, _ exercises: [FWBWatchRoutineExercise]
    ) -> FWBWatchRoutine {
        FWBWatchRoutine(id: id, title: title, category: category, format: .straight, exercises: exercises)
    }

    private static func move(
        _ name: String, sets: Int, reps: Int = 10, durationSeconds: Int? = nil
    ) -> FWBWatchRoutineExercise {
        FWBWatchRoutineExercise(name: name, sets: sets, reps: reps, groupIndex: 0, durationSeconds: durationSeconds)
    }
}
