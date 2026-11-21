import Foundation

// Original workout templates for LIFTHARDR's Explore Routines.
struct ExploreRoutineProgram: Identifiable {
    let id: String
    let title: String
    let level: String
    let equipment: String
    let goal: String
    let detail: String
    let featured: Bool
    let routines: [Workout]
}

enum ExploreRoutinePrograms {
    private enum Level: String {
        case beginner = "Beginner", intermediate = "Intermediate", advanced = "Advanced"
    }

    private enum Equipment: String {
        case gym, dumbbells, bodyweight, barbell

        var title: String {
            switch self {
            case .gym: "Gym Equipment"
            case .dumbbells: "Dumbbells"
            case .bodyweight: "Equipment-Free"
            case .barbell: "Barbell"
            }
        }

        var detail: String {
            switch self {
            case .gym: "Gym equipment"
            case .dumbbells: "Dumbbells and a bench"
            case .bodyweight: "Bodyweight movements"
            case .barbell: "Barbell, rack, and bench"
            }
        }
    }

    private enum Family {
        case full, upperLower, pushPullLegs, five, power

        var id: String {
            switch self {
            case .full: "full-body"
            case .upperLower: "upper-lower"
            case .pushPullLegs: "push-pull-legs"
            case .five: "5x5"
            case .power: "power-hypertrophy"
            }
        }

        var title: String {
            switch self {
            case .full: "Full-Body"
            case .upperLower: "Upper/Lower"
            case .pushPullLegs: "Push/Pull/Legs"
            case .five: "5×5"
            case .power: "Power + Hypertrophy"
            }
        }
    }

    private typealias Session = (title: String, exercises: [String])
    private static let sessions: [Equipment: [Family: [Session]]] = [
        .gym: [
            .full: [
                ("Full Body A", ["Barbell Back Squat", "Barbell Bench Press", "Seated Cable Row", "Seated Leg Curl", "Pallof Press"]),
                ("Full Body B", ["Romanian Deadlift", "Barbell Overhead Press", "Lat Pulldown", "Reverse Lunge", "Standing Calf Raise"]),
                ("Full Body C", ["Leg Press", "Incline Dumbbell Press", "One-Arm Dumbbell Row", "Hip Thrust", "Dead Bug"]),
                ("Full Body D", ["Barbell Front Squat", "Dumbbell Bench Press", "Pull-Up", "Lying Leg Curl", "Farmer's Carry"]),
                ("Full Body E", ["Barbell Deadlift", "Seated Dumbbell Shoulder Press", "Seated Cable Row", "Leg Extension", "Cable Woodchop"]),
            ],
            .upperLower: [
                ("Upper Body A", ["Barbell Bench Press", "Lat Pulldown", "Seated Cable Row", "Dumbbell Lateral Raise", "Cable Triceps Pushdown"]),
                ("Lower Body A", ["Barbell Back Squat", "Romanian Deadlift", "Leg Extension", "Seated Leg Curl", "Standing Calf Raise"]),
                ("Upper Body B", ["Barbell Overhead Press", "One-Arm Dumbbell Row", "Incline Dumbbell Press", "Face Pull", "Dumbbell Curl"]),
                ("Lower Body B", ["Leg Press", "Hip Thrust", "Reverse Lunge", "Lying Leg Curl", "Pallof Press"]),
                ("Upper Body C", ["Dumbbell Bench Press", "Pull-Up", "Barbell Row", "Pec Deck Chest Fly", "Hammer Curl"]),
                ("Lower Body C", ["Barbell Front Squat", "Barbell Deadlift", "Walking Lunge", "Seated Calf Raise", "Hanging Knee Raise"]),
            ],
            .pushPullLegs: [
                ("Push A", ["Barbell Bench Press", "Seated Dumbbell Shoulder Press", "Incline Dumbbell Press", "Dumbbell Lateral Raise", "Cable Triceps Pushdown"]),
                ("Pull A", ["Lat Pulldown", "Seated Cable Row", "Face Pull", "Dumbbell Curl", "Hammer Curl"]),
                ("Legs A", ["Barbell Back Squat", "Romanian Deadlift", "Leg Extension", "Seated Leg Curl", "Standing Calf Raise"]),
                ("Push B", ["Barbell Overhead Press", "Dumbbell Bench Press", "Pec Deck Chest Fly", "Dumbbell Lateral Raise", "Overhead Dumbbell Triceps Extension"]),
                ("Pull B", ["Pull-Up", "Barbell Row", "One-Arm Dumbbell Row", "Dumbbell Reverse Fly", "Barbell Curl"]),
                ("Legs B", ["Leg Press", "Hip Thrust", "Reverse Lunge", "Lying Leg Curl", "Seated Calf Raise"]),
            ],
        ],
        .dumbbells: [
            .full: [
                ("Full Body A", ["Goblet Squat", "Dumbbell Bench Press", "One-Arm Dumbbell Row", "Dumbbell Romanian Deadlift", "Dead Bug"]),
                ("Full Body B", ["Dumbbell Reverse Lunge", "Standing Dumbbell Shoulder Press", "One-Arm Dumbbell Row", "Floor Bridge", "Farmer's Carry"]),
                ("Full Body C", ["Dumbbell Front Squat", "Incline Dumbbell Press", "Dumbbell Romanian Deadlift", "Dumbbell Reverse Fly", "Side Plank"]),
                ("Full Body D", ["Goblet Squat", "Push-Up", "One-Arm Dumbbell Row", "Dumbbell Reverse Lunge", "Suitcase Carry"]),
            ],
            .upperLower: [
                ("Upper Body A", ["Dumbbell Bench Press", "One-Arm Dumbbell Row", "Standing Dumbbell Shoulder Press", "Dumbbell Lateral Raise", "Hammer Curl"]),
                ("Lower Body A", ["Goblet Squat", "Dumbbell Romanian Deadlift", "Dumbbell Reverse Lunge", "Floor Bridge", "Single-Leg Calf Raise"]),
                ("Upper Body B", ["Incline Dumbbell Press", "One-Arm Dumbbell Row", "Dumbbell Chest Fly", "Dumbbell Reverse Fly", "Dumbbell Curl"]),
                ("Lower Body B", ["Dumbbell Front Squat", "Dumbbell Romanian Deadlift", "Walking Lunge", "Single-Leg Glute Bridge", "Side Plank"]),
                ("Upper Body C", ["Seated Dumbbell Shoulder Press", "Dumbbell Bench Press", "One-Arm Dumbbell Row", "Dumbbell Reverse Fly", "Overhead Dumbbell Triceps Extension"]),
                ("Lower Body C", ["Dumbbell Reverse Lunge", "Dumbbell Front Squat", "Floor Bridge", "Single-Leg Calf Raise", "Suitcase Carry"]),
            ],
            .pushPullLegs: [
                ("Push A", ["Dumbbell Bench Press", "Standing Dumbbell Shoulder Press", "Push-Up", "Dumbbell Lateral Raise", "Overhead Dumbbell Triceps Extension"]),
                ("Pull A", ["One-Arm Dumbbell Row", "Dumbbell Reverse Fly", "Dumbbell Curl", "Hammer Curl", "Farmer's Carry"]),
                ("Legs A", ["Goblet Squat", "Dumbbell Romanian Deadlift", "Dumbbell Reverse Lunge", "Floor Bridge", "Single-Leg Calf Raise"]),
                ("Push B", ["Incline Dumbbell Press", "Seated Dumbbell Shoulder Press", "Dumbbell Chest Fly", "Dumbbell Lateral Raise", "Overhead Dumbbell Triceps Extension"]),
                ("Pull B", ["One-Arm Dumbbell Row", "Dumbbell Reverse Fly", "Hammer Curl", "Dumbbell Curl", "Suitcase Carry"]),
                ("Legs B", ["Dumbbell Front Squat", "Dumbbell Romanian Deadlift", "Walking Lunge", "Single-Leg Glute Bridge", "Single-Leg Calf Raise"]),
            ],
        ],
        .bodyweight: [
            .full: [
                ("Full Body A", ["Prisoner Squat", "Push-Up", "Floor Prone Cobra", "Floor Bridge", "Dead Bug"]),
                ("Full Body B", ["Reverse Lunge", "Push-Up", "Bird Dog", "Single-Leg Glute Bridge", "Side Plank"]),
                ("Full Body C", ["Walking Lunge", "Pike Push-Up", "Floor Prone Cobra", "Single-Leg Calf Raise", "Reverse Crunch"]),
            ],
            .pushPullLegs: [
                ("Push", ["Push-Up", "Pike Push-Up", "Bear Crawl", "Plank"]),
                ("Pull & Core", ["Floor Prone Cobra", "Bird Dog", "Side Plank", "Dead Bug"]),
                ("Legs", ["Prisoner Squat", "Reverse Lunge", "Single-Leg Glute Bridge", "Single-Leg Calf Raise"]),
            ],
        ],
    ]

    private static let liftingSessions: [Session] = [
        ("5×5 A", ["Barbell Back Squat", "Barbell Bench Press", "Barbell Row"]),
        ("5×5 B", ["Barbell Front Squat", "Barbell Overhead Press", "Barbell Deadlift"]),
        ("5×5 C", ["Barbell Back Squat", "Incline Barbell Bench Press", "Barbell Row"]),
    ]

    private static let powerSessions: [Session] = [
        ("Upper Power", ["Barbell Bench Press", "Barbell Row", "Barbell Overhead Press", "Lat Pulldown", "Cable Triceps Pushdown"]),
        ("Lower Power", ["Barbell Back Squat", "Barbell Deadlift", "Leg Press", "Seated Leg Curl", "Standing Calf Raise"]),
        ("Upper Muscle", ["Incline Dumbbell Press", "Seated Cable Row", "Lat Pulldown", "Dumbbell Lateral Raise", "Dumbbell Curl", "Cable Triceps Pushdown"]),
        ("Lower Muscle", ["Leg Press", "Romanian Deadlift", "Reverse Lunge", "Leg Extension", "Lying Leg Curl", "Seated Calf Raise"]),
        ("Push & Pull Muscle", ["Dumbbell Bench Press", "Pull-Up", "One-Arm Dumbbell Row", "Pec Deck Chest Fly", "Face Pull"]),
        ("Legs & Glutes Muscle", ["Barbell Front Squat", "Hip Thrust", "Walking Lunge", "Seated Leg Curl", "Standing Calf Raise"]),
    ]

    private static let timedExercises: Set<String> = ["Bear Crawl", "Farmer's Carry", "Plank", "Side Plank", "Suitcase Carry"]
    private static let unilateralExercises: Set<String> = ["Bird Dog", "Cable Woodchop", "Dead Bug", "Dumbbell Reverse Lunge", "One-Arm Dumbbell Row", "Pallof Press", "Reverse Lunge", "Single-Leg Calf Raise", "Single-Leg Glute Bridge", "Walking Lunge"]

    private static func exercise(
        _ name: String, index: Int, level: Level, equipment: Equipment, family: Family, isPowerSession: Bool
    ) -> Exercise {
        let code = "LR-\(index + 1)"
        let isPrimary = index < (family == .power ? 2 : 3)
        if family == .five {
            let sets = name == "Barbell Deadlift" ? 2 : 5
            return Exercise(code: code, name: name, prescription: "5 reps x \(sets) sets", rest: "150s")
        }
        if timedExercises.contains(name) {
            let sets = level == .beginner ? 2 : 3
            let seconds = switch level {
            case .beginner: "20-30"
            case .intermediate: "25-40"
            case .advanced: "30-45"
            }
            return Exercise(code: code, name: name, prescription: "\(seconds) seconds x \(sets) sets", rest: "45s")
        }

        let (sets, reps, rest): (Int, String, String)
        if isPowerSession && isPrimary {
            (sets, reps, rest) = (4, "3-5", "150s")
        } else if family == .power {
            (sets, reps, rest) = isPrimary ? (3, "8-12", "90s") : (3, "10-15", "60s")
        } else if equipment == .bodyweight {
            sets = level == .beginner ? 2 : level == .advanced && isPrimary ? 4 : 3
            (reps, rest) = ["Push-Up", "Pike Push-Up"].contains(name) ? ("6-10", "75s") : ("8-15", "60s")
        } else if level == .beginner {
            (sets, reps, rest) = isPrimary ? (3, "8-10", "90s") : (2, "10-12", "60s")
        } else if level == .advanced {
            (sets, reps, rest) = isPrimary ? (4, "6-10", "120s") : (3, "10-15", "60s")
        } else {
            (sets, reps, rest) = isPrimary ? (3, "8-12", "90s") : (3, "10-15", "60s")
        }
        let sideNote = unilateralExercises.contains(name) ? " · each side" : ""
        return Exercise(code: code, name: name, prescription: "\(reps) reps x \(sets) sets\(sideNote)", rest: rest)
    }

    private static func program(
        _ level: Level, _ equipment: Equipment, _ family: Family, _ count: Int, featured: Bool = false
    ) -> ExploreRoutineProgram {
        let id: String, title: String, goal: String, detail: String, schedule: [Session]
        switch family {
        case .five:
            (id, title) = ("\(level.rawValue.lowercased())-\(family.id)", "\(level.rawValue) \(family.title)")
            (goal, detail, schedule) = ("Build Strength", equipment.detail, liftingSessions)
        case .power:
            (id, title) = ("\(family.id)-\(count)-day", "\(count)-Day \(family.title)")
            (goal, detail, schedule) = ("Build Strength", "Heavy early sessions with higher-rep work later in the week", powerSessions)
        default:
            id = "\(level.rawValue.lowercased())-\(family.id)-\(equipment.rawValue)"
            title = "\(level.rawValue) \(family.title) (\(equipment.title))"
            goal = equipment == .bodyweight ? "General Fitness" : "Build Muscle"
            (detail, schedule) = (equipment.detail, sessions[equipment]?[family] ?? [])
        }
        let routines = schedule.prefix(count).enumerated().map { dayIndex, session in
            let routineID = "\(id)-\(dayIndex + 1)"
            let exercises = session.exercises.enumerated().map { index, name in
                exercise(name, index: index, level: level, equipment: equipment, family: family,
                         isPowerSession: family == .power && dayIndex < 2)
            }
            return Workout(
                id: ContinuitySync.stableUUID(namespace: "fwb-explore-program-v1", name: routineID),
                title: session.title, focus: "\(level.rawValue) · \(equipment.title)", format: "single", exercises: exercises
            )
        }
        return ExploreRoutineProgram(id: id, title: title, level: level.rawValue, equipment: equipment.title,
                                     goal: goal, detail: detail, featured: featured, routines: routines)
    }

    static let programs: [ExploreRoutineProgram] = [
        program(.beginner, .gym, .pushPullLegs, 3, featured: true),
        program(.intermediate, .gym, .full, 3, featured: true),
        program(.intermediate, .gym, .pushPullLegs, 3, featured: true),
        program(.beginner, .bodyweight, .full, 3),
        program(.beginner, .dumbbells, .full, 3),
        program(.beginner, .dumbbells, .upperLower, 2),
        program(.beginner, .dumbbells, .pushPullLegs, 3),
        program(.beginner, .gym, .full, 3),
        program(.beginner, .gym, .upperLower, 2),
        program(.beginner, .barbell, .five, 2),
        program(.intermediate, .bodyweight, .full, 3),
        program(.intermediate, .bodyweight, .pushPullLegs, 3),
        program(.intermediate, .dumbbells, .full, 3),
        program(.intermediate, .dumbbells, .upperLower, 4),
        program(.intermediate, .dumbbells, .pushPullLegs, 3),
        program(.intermediate, .gym, .upperLower, 4),
        program(.intermediate, .gym, .power, 4),
        program(.intermediate, .barbell, .five, 3),
        program(.advanced, .bodyweight, .full, 3),
        program(.advanced, .dumbbells, .full, 4),
        program(.advanced, .dumbbells, .upperLower, 6),
        program(.advanced, .dumbbells, .pushPullLegs, 6),
        program(.advanced, .gym, .full, 5),
        program(.advanced, .gym, .pushPullLegs, 6),
        program(.advanced, .gym, .upperLower, 6),
        program(.advanced, .gym, .power, 6),
    ]
}
