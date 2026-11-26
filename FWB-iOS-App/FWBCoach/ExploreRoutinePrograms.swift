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

extension ExploreRoutinePrograms {
    private typealias SportExercise = (name: String, prescription: String, rest: Int, cue: String)
    private typealias SportSession = (focus: String, exercises: [SportExercise])

    private static func timed(
        _ name: String, _ seconds: Int, sets: Int = 2, rest: Int = 15, perSide: Bool = false, cue: String
    ) -> SportExercise {
        let unit = perSide ? "sec/side" : "seconds"
        return (name, "\(seconds) \(unit) x \(sets) \(sets == 1 ? "set" : "sets")", rest, cue)
    }

    private static func reps(
        _ name: String, _ target: String, sets: Int = 2, rest: Int = 20, perSide: Bool = false, cue: String
    ) -> SportExercise {
        let prescription = perSide ? "\(sets) x \(target) reps per side" : "\(target) reps x \(sets) sets"
        return (name, prescription, rest, cue)
    }

    private static func sportProgram(
        _ slug: String, _ title: String, goal: String, strengthEquipment: String,
        warmup: SportSession, mobility: SportSession, strength: SportSession
    ) -> ExploreRoutineProgram {
        let sessions = [("warm-up", "Warm-up", warmup), ("mobility", "Mobility", mobility), ("strength", "Strength", strength)]
        let routines = sessions.map { key, label, session in
            let exercises = session.exercises.enumerated().map { index, exercise in
                Exercise(code: "SP-\(index + 1)", name: exercise.name, prescription: exercise.prescription,
                         rest: "\(exercise.rest)s", instructions: [exercise.cue])
            }
            return Workout(
                id: ContinuitySync.stableUUID(namespace: "fwb-explore-sport-routine-v1", name: "\(slug)-\(key)"),
                title: "\(title) \(label)", focus: session.focus, format: "single", exercises: exercises
            )
        }
        return ExploreRoutineProgram(
            id: "sport-\(slug)", title: title, level: "All levels", equipment: strengthEquipment,
            goal: goal, detail: "Warm-up and mobility use bodyweight. Strength uses \(strengthEquipment.lowercased()).",
            featured: false, routines: routines
        )
    }

    static let sportPrograms: [ExploreRoutineProgram] = [
        sportProgram("pickleball", "Pickleball", goal: "Quick court movement", strengthEquipment: "Dumbbells and a bench", warmup: (
            "About 8 min · Short steps, lateral movement, and paddle prep",
            [
                timed("Brisk March", 45, cue: "Build the pace gradually with easy arm swings."),
                timed("Arm Circles", 30, cue: "Start with small circles. Reverse direction halfway through."),
                timed("Lateral Shuffle", 30, cue: "Use quick, short side steps and change direction without crossing your feet."),
                reps("Reverse Lunge", "6", perSide: true, cue: "Step back lightly and return to a balanced ready stance."),
                timed("Pickleball Split Step", 25, cue: "Make a small hop and land quietly, then take a short step left or right.")
            ]
        ), mobility: (
            "About 9 min · Ankles, hips, trunk rotation, and wrists",
            [
                reps("Half-Kneeling Ankle Rock", "8", perSide: true, cue: "Rock the front knee over your toes while keeping your heel down."),
                reps("90/90 Hip Switch", "6", perSide: true, cue: "Switch sides slowly and use your hands for support if needed."),
                reps("Side-Lying Open Book", "6", perSide: true, cue: "Keep your knees stacked while turning through your upper back."),
                timed("Wrist Flexor Stretch", 20, perSide: true, cue: "With your palm up, gently lower your fingers with your other hand."),
                timed("Standing Calf Stretch", 25, perSide: true, cue: "Keep the rear heel down and both feet pointing forward.")
            ]
        ), strength: (
            "About 24 min · Lateral leg strength, pulling, and grip",
            [
                reps("Goblet Squat", "8–12", sets: 3, rest: 75, cue: "Hold a dumbbell close to your chest and keep pressure through both feet."),
                reps("Lateral Lunge", "6–8", rest: 60, perSide: true, cue: "Sit your hips back over the stepping leg, then push through that foot to return."),
                reps("One-Arm Dumbbell Row", "8–12", sets: 3, rest: 60, perSide: true, cue: "Use a bench for support and pull your elbow toward your back pocket."),
                reps("Single-Leg Calf Raise", "12–15", rest: 45, perSide: true, cue: "Use a wall for balance. Rise smoothly and lower slowly."),
                timed("Suitcase Carry", 30, rest: 45, perSide: true, cue: "Carry one dumbbell at your side and walk without leaning toward it.")
            ]
        )),
        sportProgram("tennis", "Tennis", goal: "Footwork and rotation", strengthEquipment: "Dumbbells, a bench, and a cable station", warmup: (
            "About 9 min · Court movement and racket-swing prep",
            [
                timed("Easy Jog", 60, cue: "Jog easily at first and gradually build pace."),
                timed("Arm Circles", 30, sets: 1, cue: "Keep the elbows soft and gradually increase the circle size."),
                timed("Lateral Shuffle", 35, cue: "Alternate directions and return to a balanced stance after each short burst."),
                reps("Walking Lunge With Rotation", "6", perSide: true, cue: "Move forward with a controlled stride and gently turn toward your front leg."),
                timed("Tennis Shadow Swings", 35, cue: "Rehearse relaxed forehands and backhands before adding light service motions.")
            ]
        ), mobility: (
            "About 10 min · Hip, upper-back, and overhead range",
            [
                reps("World's Greatest Stretch", "4", rest: 15, perSide: true, cue: "Rotate slowly from a long lunge while keeping your front foot planted."),
                reps("Side-Lying Open Book", "6", rest: 15, perSide: true, cue: "Follow your top hand with your eyes as your chest opens."),
                reps("Wall Slide", "8", cue: "Slide your arms up the wall without arching your lower back."),
                timed("Doorway Pec Stretch", 25, perSide: true, cue: "Step gently forward with your forearm supported on the doorway."),
                timed("Supine Hamstring Stretch", 25, perSide: true, cue: "Support the back of your thigh and straighten your knee into a comfortable stretch.")
            ]
        ), strength: (
            "About 26 min · Split-stance strength and controlled rotation",
            [
                reps("Two Dumbbell Bulgarian Split Squat", "8–10", sets: 3, rest: 75, perSide: true, cue: "Rest the rear foot on a stable low bench and hold a dumbbell in each hand."),
                reps("One-Arm Dumbbell Row", "8–12", sets: 3, rest: 60, perSide: true, cue: "Brace your free hand on your thigh or a stable surface and keep your torso steady."),
                reps("Cable Woodchop", "8–10", rest: 60, perSide: true, cue: "Move the handle diagonally across your body and control the return."),
                reps("Dumbbell Reverse Fly", "10–12", rest: 45, cue: "Hinge at your hips and lift light dumbbells out to the sides without shrugging."),
                timed("Side Plank", 25, rest: 30, perSide: true, cue: "Stack your shoulder over your elbow and keep your hips lifted. Bend the lower knee if needed.")
            ]
        )),
        sportProgram("basketball", "Basketball", goal: "Agility and landing", strengthEquipment: "Dumbbells and a low step", warmup: (
            "About 8 min · Defensive slides and landing prep",
            [
                timed("Easy Jog", 45, cue: "Start at an easy pace and finish each interval in a balanced stance."),
                timed("High Knees", 25, cue: "Start with a march, then raise the cadence while keeping your torso tall."),
                timed("Lateral Shuffle", 30, cue: "Take low defensive slides and keep your feet from crossing."),
                reps("Bodyweight Squat", "8", cue: "Sit between your hips and stand tall without bouncing."),
                reps("Snap-Down Landing Drill", "5", rest: 30, cue: "Rise onto your toes, then drop into a shallow squat and settle quietly without jumping.")
            ]
        ), mobility: (
            "About 9 min · Ankle and hip movement for a lower stance",
            [
                reps("Half-Kneeling Ankle Rock", "10", perSide: true, cue: "Drive your knee forward without lifting the front heel."),
                reps("90/90 Hip Switch", "6", perSide: true, cue: "Rotate at the hips with a tall torso and keep the motion smooth."),
                reps("Adductor Rock-Back", "8", rest: 15, perSide: true, cue: "Kneel with one leg extended sideways and sit your hips back until you feel your inner thigh."),
                timed("Half-Kneeling Hip Flexor Stretch", 25, perSide: true, cue: "Tuck your pelvis gently and shift forward without arching your back."),
                timed("Standing Calf Stretch", 25, perSide: true, cue: "Keep the rear heel grounded and relax into the stretch.")
            ]
        ), strength: (
            "About 25 min · Single-leg control and lower-body strength",
            [
                reps("Goblet Squat", "8–10", sets: 3, rest: 75, cue: "Keep your knees tracking over your toes as you descend and stand."),
                reps("Dumbbell Step Up", "6–8", sets: 3, rest: 75, perSide: true, cue: "Use a low stable step and hold dumbbells at your sides. Drive through the foot on the step."),
                reps("Dumbbell Romanian Deadlift", "8–10", sets: 3, rest: 75, cue: "Push your hips back with soft knees and keep the dumbbells close to your legs."),
                reps("Single-Leg Calf Raise", "12–15", rest: 45, perSide: true, cue: "Pause briefly at the top and lower your heel slowly."),
                reps("Dead Bug", "6–8", rest: 30, perSide: true, cue: "Lower opposite limbs without lifting your lower back from the floor.")
            ]
        )),
        sportProgram("volleyball", "Volleyball", goal: "Jump and overhead prep", strengthEquipment: "Dumbbells and a cable station", warmup: (
            "About 8 min · Block footwork, approach steps, and shoulder prep",
            [
                timed("Jumping Jack", 35, cue: "Start with step jacks and progress to light jumps if comfortable."),
                timed("Arm Circles", 30, cue: "Start small, then build to larger circles. Switch directions halfway."),
                timed("Lateral Shuffle", 35, cue: "Shuffle along an imaginary net and square your shoulders before changing directions."),
                reps("Wall Slide", "8", rest: 15, cue: "Reach smoothly overhead with your ribs down and shoulders relaxed."),
                timed("Volleyball Approach Footwork", 30, rest: 25, cue: "Rehearse your usual approach with an easy arm swing before adding speed.")
            ]
        ), mobility: (
            "About 10 min · Overhead reach, upper back, hips, and ankles",
            [
                reps("Wall Slide", "8", cue: "Raise your arms only as far as you can keep your ribs down."),
                reps("Side-Lying Open Book", "6", perSide: true, cue: "Keep both knees together while rotating your chest."),
                timed("Child's Pose Lat Stretch", 30, cue: "Reach both hands forward and breathe slowly into your back."),
                reps("Half-Kneeling Ankle Rock", "8", perSide: true, cue: "Rock over the front toes without losing heel contact."),
                timed("Half-Kneeling Hip Flexor Stretch", 25, perSide: true, cue: "Gently tuck your pelvis and move into a comfortable stretch.")
            ]
        ), strength: (
            "About 26 min · Jump support, calves, and controlled overhead work",
            [
                reps("Goblet Squat", "8–10", sets: 3, rest: 75, cue: "Squat smoothly, keeping your knees and feet tracking in the same direction."),
                reps("Dumbbell Reverse Lunge", "8–10", sets: 3, rest: 75, perSide: true, cue: "Hold dumbbells at your sides, step back and return under control."),
                reps("Standing Dumbbell Shoulder Press", "8–10", rest: 60, cue: "Use a comfortable grip and press without leaning back."),
                reps("Face Pull", "10–15", rest: 45, cue: "Pull the cable rope toward your face with control, keeping your shoulders relaxed."),
                reps("Single-Leg Calf Raise", "12–15", rest: 45, perSide: true, cue: "Push through your forefoot and lower slowly.")
            ]
        )),
        sportProgram("swimming", "Swimming", goal: "Dryland stroke prep", strengthEquipment: "Dumbbells, a bench, and a cable station", warmup: (
            "About 8 min · Dryland shoulder and core prep before swimming",
            [
                timed("Brisk March", 45, cue: "March on the spot with relaxed arm swings. Build the pace over each interval."),
                timed("Arm Circles", 30, cue: "Start small and let the circles grow gradually. Change direction halfway through."),
                reps("Wall Slide", "8", rest: 15, cue: "Slide your forearms up the wall while keeping your ribs over your hips."),
                reps("Scapular Push-Up", "8", rest: 15, cue: "Start from a plank or on your knees. Keep your elbows straight as your chest lowers slightly, then press the floor away."),
                reps("Plank Shoulder Tap", "6", rest: 20, perSide: true, cue: "Set your feet wide and keep your hips facing the floor as you tap the opposite shoulder.")
            ]
        ), mobility: (
            "About 10 min · Dryland mobility for overhead reach, rotation, and kicking",
            [
                reps("Side-Lying Open Book", "6", rest: 15, perSide: true, cue: "Keep your knees together and let the top arm open as your upper back rotates."),
                timed("Child's Pose Lat Stretch", 30, cue: "Sit your hips back, walk both hands forward, and breathe into your upper back."),
                timed("Doorway Pec Stretch", 25, perSide: true, cue: "Rest one forearm against a doorway and step forward until you feel a gentle stretch across your chest."),
                reps("Adductor Rock-Back", "6", rest: 15, perSide: true, cue: "Extend one leg to the side and rock your hips back with your hands on the floor."),
                reps("Ankle CARs", "6", rest: 15, perSide: true, cue: "Support your thigh and draw slow circles with your ankle. Switch direction after three circles.")
            ]
        ), strength: (
            "About 25 min · Dryland pulling strength, push-off, and trunk control",
            [
                reps("One-Arm Dumbbell Row", "8–12", sets: 3, rest: 60, perSide: true, cue: "Brace your free hand on a bench and pull your elbow toward your hip without rotating your torso."),
                reps("Straight-Arm Lat Pulldown", "10–12", sets: 3, rest: 60, cue: "Start with the cable handle above shoulder height and sweep it toward your thighs with soft elbows."),
                reps("Goblet Squat", "8–12", sets: 3, rest: 75, cue: "Hold one dumbbell at your chest and stand by pushing evenly through both feet."),
                reps("Dumbbell Reverse Fly", "10–12", rest: 45, cue: "Hinge at your hips and use light dumbbells. Stop lifting when your upper arms line up with your torso."),
                reps("Dead Bug", "6–8", rest: 30, perSide: true, cue: "Exhale as opposite limbs reach away. Shorten the reach if your back starts to arch.")
            ]
        )),
        sportProgram("running", "Running", goal: "Stride prep and single-leg strength", strengthEquipment: "Dumbbells and a low step", warmup: (
            "About 8 min · Easy jogging and dynamic drills before a run",
            [
                timed("Easy Jog", 60, cue: "Start at a pace that lets you talk comfortably. Use short, relaxed strides."),
                reps("Front-to-Back Leg Swings", "8", rest: 15, perSide: true, cue: "Use a wall for balance and gently swing one leg forward and back while keeping your trunk tall."),
                reps("Lateral Leg Swings", "8", rest: 15, perSide: true, cue: "Face a support and swing one leg side to side through a comfortable range while keeping your hips square."),
                reps("Walking Lunge", "6", rest: 20, perSide: true, cue: "Take short forward steps and rise smoothly into the next stride."),
                timed("High Knees", 25, cue: "Start with a quick march, then pick up your cadence while keeping your foot strikes light.")
            ]
        ), mobility: (
            "About 10 min · Ankle, calf, and hip mobility",
            [
                reps("Half-Kneeling Ankle Rock", "8", perSide: true, cue: "Guide your front knee toward your middle toes while keeping your front heel down."),
                timed("Half-Kneeling Hip Flexor Stretch", 25, perSide: true, cue: "Gently tuck your pelvis, squeeze the rear glute, and shift forward a little."),
                reps("90/90 Hip Switch", "6", rest: 15, perSide: true, cue: "Slowly guide both knees to the opposite side. Put your hands behind you for support if needed."),
                timed("Standing Calf Stretch", 25, perSide: true, cue: "Lean toward a wall with your back heel down and both feet facing forward."),
                timed("Supine Hamstring Stretch", 25, perSide: true, cue: "Support one thigh with your hands and straighten that knee until the back of your leg stretches gently.")
            ]
        ), strength: (
            "About 25 min · Single-leg strength, calves, and trunk stability",
            [
                reps("Dumbbell Step Up", "8–10", sets: 3, rest: 60, perSide: true, cue: "Place your whole foot on a low, stable step. Drive up through that foot and lower slowly."),
                reps("Dumbbell Single-Leg Romanian Deadlift", "8–10", sets: 3, rest: 60, perSide: true, cue: "Keep your stance knee soft as you hinge. Reach the free leg back while keeping your hips level."),
                reps("Dumbbell Reverse Lunge", "8–10", rest: 60, perSide: true, cue: "Step back with control and drive through your front foot to return to standing."),
                reps("Single-Leg Calf Raise", "12–15", rest: 45, perSide: true, cue: "Use a wall for balance. Raise your heel smoothly and take a little longer to lower."),
                timed("Side Plank", 25, rest: 30, perSide: true, cue: "Set your elbow beneath your shoulder and lift your hips. Bend your lower knee for support if needed.")
            ]
        ))
    ]

    static let sportRoutineIDs = Set(sportPrograms.flatMap(\.routines).map(\.id))
}
