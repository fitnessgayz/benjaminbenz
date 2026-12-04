import Foundation

/// A saved workout plan remains reachable after relaunch.
struct GeneratedWorkoutLaunch: Codable, Identifiable, Equatable {
    static let maximumRoutineTitleLength = 80
    let id: UUID
    let title: String
    let createdAt: Date
    let estimatedMinutes: Int
    let exercises: [OfflineWorkoutSession.ExerciseSnapshot]
    let formatRaw: String?
    let circuitSize: Int?
    let warmUpCount: Int?
    let workingSetCount: Int?
    private let plannedRoutine: Bool?
    // Optional keeps launch files written before archiving readable.
    var archivedAt: Date? = nil

    var isArchived: Bool { archivedAt != nil }
    var isPlannedRoutine: Bool { plannedRoutine == true }

    init(
        plan: GeneratedWorkoutPlan,
        format: CustomWorkoutFormat = .single,
        circuitSize: Int = 3,
        warmUpCount: Int? = nil,
        workingSetCount: Int? = nil,
        cardioPlacement: WorkoutProgramCardioPlacement = .off,
        createdAt: Date = Date(),
        id: UUID = UUID()
    ) {
        self.id = id
        title = plan.title
        plannedRoutine = nil
        self.createdAt = createdAt
        estimatedMinutes = plan.estimatedMinutes + cardioPlacement.minutes
        formatRaw = format.rawValue
        self.circuitSize = format == .circuit ? min(max(circuitSize, 3), 6) : nil
        let selectedWorkingSetCount = workingSetCount.map { min(max($0, 1), 10) }
        self.warmUpCount = warmUpCount.map { min(max($0, 0), 3) }
        self.workingSetCount = selectedWorkingSetCount
        let selectedExercises = format == .circuit
            ? Array(plan.exercises.prefix(min(max(circuitSize, 3), 6)))
            : plan.exercises
        let strengthExercises = selectedExercises.enumerated().map { index, exercise in
            let assignment: WorkoutGroupAssignment?
            switch format {
            case .single:
                assignment = nil
            case .superset:
                let group = index / 2
                assignment = WorkoutGroupAssignment(
                    id: "GENERATED_SUPERSET_\(group + 1)",
                    kind: .superset,
                    label: "Superset \(group + 1)"
                )
            case .circuit:
                assignment = WorkoutGroupAssignment(id: "GENERATED_CIRCUIT_1", kind: .circuit, label: "Circuit 1")
            }
            return OfflineWorkoutSession.ExerciseSnapshot(
                (selectedWorkingSetCount.map { exercise.withSets($0) } ?? exercise)
                    .exercise(code: Self.exerciseCode(index: index, format: format)), assignment: assignment
            )
        }
        if cardioPlacement == .off {
            exercises = strengthExercises
        } else {
            let cardio = OfflineWorkoutSession.ExerciseSnapshot(
                Exercise(code: "CARDIO", name: "Cardio", prescription: "\(cardioPlacement.minutes) min x 1 set"),
                assignment: nil
            )
            exercises = cardioPlacement == .before ? [cardio] + strengthExercises : strengthExercises + [cardio]
        }
    }

    init?(
        routineTitle: String,
        exerciseNames: [String],
        format: CustomWorkoutFormat = .single,
        createdAt: Date = Date(),
        id: UUID = UUID()
    ) {
        let title = routineTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let names = exerciseNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !title.isEmpty, title.unicodeScalars.count <= Self.maximumRoutineTitleLength,
              names.count >= WorkoutSequencePlanner.requiredCustomGroupSize(for: format) else { return nil }

        self.id = id
        self.title = title
        self.createdAt = createdAt
        estimatedMinutes = 0
        formatRaw = format.rawValue
        circuitSize = format == .circuit ? names.count : nil
        warmUpCount = 0
        workingSetCount = 1
        plannedRoutine = true
        let plannedExercises = names.enumerated().map { index, name in
            Exercise(
                code: Self.exerciseCode(index: index, format: format),
                name: name,
                prescription: "1 set"
            )
        }
        let assignments = WorkoutSequencePlanner.inferredAssignments(for: Workout(
            id: id, title: title, format: format.rawValue, exercises: plannedExercises
        ))
        exercises = plannedExercises.map { exercise in
            OfflineWorkoutSession.ExerciseSnapshot(exercise, assignment: assignments[exercise.id])
        }
    }

    var format: CustomWorkoutFormat {
        CustomWorkoutFormat(rawValue: formatRaw ?? "") ?? .single
    }

    var workout: Workout {
        makeWorkout(id: id)
    }

    func newRoutineWorkout() -> Workout {
        makeWorkout(id: UUID())
    }

    private func makeWorkout(id: UUID) -> Workout {
        Workout(
            id: id,
            title: "Custom workout · \(title) · \(id.uuidString.lowercased())",
            focus: title,
            format: format == .single ? "custom" : format.rawValue,
            exercises: exercises.map(\.exercise)
        )
    }

    private static func exerciseCode(index: Int, format: CustomWorkoutFormat) -> String {
        switch format {
        case .single:
            return String(format: "CW%02d", index + 1)
        case .superset:
            let groupIndex = index / 2
            let group = WorkoutSequencePlanner.groupLetter(groupIndex + 1)
            let prefix = groupIndex < 26 ? group : "S\(group)"
            return "\(prefix)\((index % 2) + 1)"
        case .circuit:
            return "C\(index + 1)"
        }
    }
}

enum PlannedRoutineOrder {
    static func load(clientEmail: String, defaults: UserDefaults = .standard) -> [UUID] {
        guard let key = preferenceKey(clientEmail) else { return [] }
        return (defaults.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:))
    }

    static func save(_ ids: [UUID], clientEmail: String, defaults: UserDefaults = .standard) {
        guard let key = preferenceKey(clientEmail) else { return }
        defaults.set(ids.map(\.uuidString), forKey: key)
    }

    static func applying(_ ids: [UUID], to routines: [GeneratedWorkoutLaunch]) -> [GeneratedWorkoutLaunch] {
        guard !ids.isEmpty else { return routines }
        var remaining = Dictionary(routines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ranked = ids.compactMap { remaining.removeValue(forKey: $0) }
        return ranked + routines.filter { remaining[$0.id] != nil }
    }

    private static func preferenceKey(_ clientEmail: String) -> String? {
        let email = clientEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !email.isEmpty else { return nil }
        let account = ContinuitySync.stableUUID(namespace: "fwb-planned-routine-order-v1", name: email)
        return "fwb.planned-routine-order.v1.\(account.uuidString)"
    }
}

struct GeneratedWorkoutLaunchStore {
    private let directory: URL
    private let cloudSyncEnabled: Bool

    init(directory: URL? = nil) {
        cloudSyncEnabled = directory == nil
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FWBGeneratedWorkouts", isDirectory: true)
    }

    func load(clientEmail: String) throws -> [GeneratedWorkoutLaunch] {
        let url = try fileURL(clientEmail: clientEmail)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            return try JSONDecoder().decode([GeneratedWorkoutLaunch].self, from: Data(contentsOf: url))
                .sorted { $0.createdAt > $1.createdAt }
        } catch {
            throw StoreError.unavailable
        }
    }

    func save(_ launch: GeneratedWorkoutLaunch, clientEmail: String) throws {
        var launches = try load(clientEmail: clientEmail)
        launches.removeAll { $0.id == launch.id }
        launches.insert(launch, at: 0)
        try write(launches, clientEmail: clientEmail)
        if cloudSyncEnabled { try WorkoutCloudSync.queuePlan(launch, deleted: false, email: clientEmail) }
    }

    /// Only changes this saved launch. Logged sets and recovery drafts use
    /// separate stores and are deliberately untouched by archive or deletion.
    @discardableResult
    func setArchived(_ archived: Bool, id: UUID, clientEmail: String) throws -> [GeneratedWorkoutLaunch] {
        var launches = try load(clientEmail: clientEmail)
        guard let index = launches.firstIndex(where: { $0.id == id }),
              launches[index].isArchived != archived else { return launches }
        launches[index].archivedAt = archived ? Date() : nil
        try write(launches, clientEmail: clientEmail)
        if cloudSyncEnabled { try WorkoutCloudSync.queuePlan(launches[index], deleted: false, email: clientEmail) }
        return launches
    }

    @discardableResult
    func delete(id: UUID, clientEmail: String) throws -> [GeneratedWorkoutLaunch] {
        var launches = try load(clientEmail: clientEmail)
        guard let removed = launches.first(where: { $0.id == id }) else { return launches }
        launches.removeAll { $0.id == id }
        try write(launches, clientEmail: clientEmail)
        if cloudSyncEnabled { try WorkoutCloudSync.queuePlan(removed, deleted: true, email: clientEmail) }
        return launches
    }

    func replaceFromCloud(_ launches: [GeneratedWorkoutLaunch], clientEmail: String) throws {
        try write(launches.sorted { $0.createdAt > $1.createdAt }, clientEmail: clientEmail)
    }

    private func write(_ launches: [GeneratedWorkoutLaunch], clientEmail: String) throws {
        let url = try fileURL(clientEmail: clientEmail)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(launches).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            throw StoreError.unavailable
        }
    }

    private func fileURL(clientEmail: String) throws -> URL {
        let email = clientEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !email.isEmpty else { throw StoreError.missingClient }
        let key = ContinuitySync.stableUUID(namespace: "fwb-generated-workouts-v1", name: email)
        return directory.appendingPathComponent(key.uuidString).appendingPathExtension("json")
    }

    enum StoreError: LocalizedError {
        case missingClient, unavailable
        var errorDescription: String? {
            switch self {
            case .missingClient: "Sign in to manage your saved generated workouts."
            case .unavailable: "Saved generated workouts could not be opened or updated. Your existing workouts are still on this device. Try again."
            }
        }
    }
}
