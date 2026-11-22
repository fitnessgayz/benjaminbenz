import Foundation

/// Projects the iPhone training data into the smaller, offline Watch catalog.
enum WatchWorkoutLibrary {
    static func snapshot(account: SignedInAccount, exercises: [ApprovedExercise], programs: [ClientProgram]) -> FWBWatchLibrary {
        let accountID = account.id.uuidString.lowercased()
        let generated = (try? GeneratedWorkoutProgramStore().load(clientEmail: account.email)) ?? []
        let assignedRoutines = programs.flatMap { program in
            program.workouts.compactMap { workout in
                routine(workout, category: program.programTitle,
                        id: "\(program.id.uuidString.lowercased())/\(workout.id.uuidString.lowercased())")
            }
        }
        let generatedRoutines = generated.flatMap { program in
            program.sessions.filter { !$0.launch.isArchived }.compactMap { session in
                let launch = session.launch
                let assignments = Dictionary(launch.exercises.compactMap { item -> (String, WorkoutGroupAssignment)? in
                    guard let id = item.groupID, let kind = item.groupKind, let label = item.groupLabel else { return nil }
                    return (item.exercise.id, WorkoutGroupAssignment(id: id, kind: kind, label: label))
                }, uniquingKeysWith: { first, _ in first })
                return routine(launch.workout, category: program.title, title: launch.title, assignments: assignments,
                               workingSets: launch.workingSetCount)
            }
        }
        let names = ExerciseSuggestionLibrary.merged([
            exercises.map(\.name),
            ExerciseLibrary.items.map(\.exercise.name)
        ])
        return FWBWatchLibrary(
            accountID: accountID,
            exercises: names,
            gyms: gyms(for: account.email),
            routines: exploreRoutines,
            trainerWorkouts: unique(assignedRoutines + generatedRoutines)
        )
    }

    static func gyms(for email: String) -> [String] {
        WorkoutGym.history(
            recent: [WorkoutGym.defaultName(for: email)].compactMap { $0 } + WorkoutGym.recent(for: email),
            sessionGyms: [],
            hidden: WorkoutGym.hidden(for: email)
        )
    }

    private static let exploreRoutines: [FWBWatchRoutine] = {
        let collections = [
            ("Benjamin’s Routine · Intermediate", ExploreTrainingCatalog.benjaminIntermediate.map(\.workout)),
            ("Benjamin’s Routine · Advanced", ExploreTrainingCatalog.benjaminAdvanced.map(\.workout)),
            ("Targeted Routines", ExploreTrainingCatalog.targeted.map(\.workout)),
            ("At-Home Routines", ExploreTrainingCatalog.atHomeRoutines)
        ]
        return unique(collections.flatMap { title, workouts in
            workouts.compactMap { routine($0, category: title) }
        } + ExploreRoutinePrograms.programs.flatMap { program in
            program.routines.compactMap { routine($0, category: program.title) }
        })
    }()

    private static func unique(_ routines: [FWBWatchRoutine]) -> [FWBWatchRoutine] {
        var seen: Set<String> = []
        return routines.filter { seen.insert($0.id).inserted }
    }

    private static func routine(
        _ workout: Workout, category: String, title: String? = nil, id: String? = nil,
        assignments: [String: WorkoutGroupAssignment]? = nil, workingSets: Int? = nil
    ) -> FWBWatchRoutine? {
        let exercises = workout.exercises.filter { !clean($0.name).isEmpty }
        guard !exercises.isEmpty else { return nil }
        // Malformed legacy plans can reuse a code. Keep them usable without
        // sending those codes through the circuit assignment dictionary.
        let validWorkout = Workout(id: workout.id, title: workout.title, focus: workout.focus,
                                   format: workout.format, exercises: exercises)
        let groups = assignments ?? (Set(exercises.map(\.id)).count == exercises.count
            ? WorkoutSequencePlanner.inferredAssignments(for: validWorkout) : [:])
        let sections = WorkoutSequencePlanner.sections(exercises: exercises, assignments: groups)
        let format: FWBWatchWorkoutFormat
        if sections.contains(where: { $0.assignment?.kind == .circuit }) { format = .circuit }
        else if sections.contains(where: { $0.assignment?.kind == .superset }) { format = .superset }
        else { format = .straight }
        var groupIndex = 0
        let entries = sections.flatMap { section in
            if section.isGroup { groupIndex += 1 }
            return section.exercises.map { item in
                let isCardio = item.code.caseInsensitiveCompare("CARDIO") == .orderedSame
                return exercise(item, groupIndex: section.isGroup ? groupIndex : 0,
                                workingSets: isCardio ? nil : workingSets)
            }
        }
        return FWBWatchRoutine(
            id: id ?? workout.id.uuidString.lowercased(),
            title: clean(title ?? workout.title), category: clean(category),
            format: format,
            exercises: entries
        )
    }

    private static func exercise(_ item: Exercise, groupIndex: Int, workingSets: Int?) -> FWBWatchRoutineExercise {
        let target = item.prescription.lowercased().replacingOccurrences(of: "×", with: "x")
        let sets = workingSets
            ?? number(in: target, matching: #"\d+(?=\s*(?:sets?|rounds?)\b)"#)
            ?? number(in: target, matching: #"^\d+(?=\s*x\s*\d)"#)
            ?? 3
        let reps = number(in: target, matching: #"\d+(?=\s*(?:[-–—−]\s*\d+\s*)?reps?\b)"#)
            ?? number(in: target, matching: #"^\d+(?=\s*x\s*\d+\s*sets?\b)"#)
            ?? target.split(separator: "x").last.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            ?? 10
        let seconds = number(in: target, matching: #"\d+(?=\s*(?:[-–—−]\s*\d+\s*)?(?:s|secs?|seconds?)\b)"#)
        let minutes = number(in: target, matching: #"\d+(?=\s*(?:[-–—−]\s*\d+\s*)?(?:min|mins|minutes?)\b)"#)
        let duration = seconds ?? minutes.map { min($0, 1_440) * 60 }
            ?? (GeneratedWorkoutLoggerPreparation.initialSetType(for: item) == .timed ? 30 : nil)
        return FWBWatchRoutineExercise(
            name: clean(item.name).fwbTitleCased,
            sets: min(max(sets, 1), 12), reps: min(max(reps, 1), 10_000),
            groupIndex: groupIndex, durationSeconds: duration.map { min(max($0, 1), 86_400) }
        )
    }

    private static func number(in value: String, matching pattern: String) -> Int? {
        value.range(of: pattern, options: .regularExpression).flatMap { Int(value[$0]) }
    }

    private static func clean(_ value: String) -> String {
        String(value.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(120))
    }
}
