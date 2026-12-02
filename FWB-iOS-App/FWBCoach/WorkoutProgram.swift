import Foundation

enum WorkoutProgramGoal: String, Codable, CaseIterable, Identifiable {
    case strength, muscle, endurance, fitness
    case weightLoss = "weight_loss"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .strength: "Build Strength"
        case .muscle: "Build Muscle"
        case .endurance: "Improve Muscular Endurance"
        case .fitness: "Improve General Fitness"
        case .weightLoss: "Weight Loss"
        }
    }
    func reps(for intensity: WorkoutGenerationIntensity) -> String {
        let goal: ClientFitnessGoals.Goal
        switch self {
        case .strength: goal = .strength
        case .muscle: goal = .muscle
        case .endurance: goal = .endurance
        case .fitness: goal = .general
        case .weightLoss: return "10-15"
        }
        let range = goal.repRange(experience: intensity == .easy ? .new : .regular)
        return "\(range.lowerBound)-\(range.upperBound)"
    }
    var restSeconds: Int {
        switch self {
        case .strength: 120
        case .muscle: 90
        case .endurance, .fitness: 60
        case .weightLoss: 60
        }
    }
}

enum WorkoutProgramFocus: String, Codable, CaseIterable, Identifiable {
    case balanced, upperBody, lowerBody, glutes, core
    var id: String { rawValue }
    var title: String {
        switch self {
        case .balanced: "Balanced Full Body"
        case .upperBody: "Upper Body"
        case .lowerBody: "Lower Body"
        case .glutes: "Glutes & Legs"
        case .core: "Core"
        }
    }
}

enum WorkoutProgramExperience: String, Codable, CaseIterable, Identifiable {
    case beginner, regular, experienced
    var id: String { rawValue }
    var title: String {
        switch self {
        case .beginner: "Just Getting Started"
        case .regular: "I Work Out Regularly"
        case .experienced: "Experienced"
        }
    }
    var intensity: WorkoutGenerationIntensity {
        switch self {
        case .beginner: .easy
        case .regular: .moderate
        case .experienced: .challenging
        }
    }
}

enum WorkoutProgramCardioPlacement: String, CaseIterable, Codable, Identifiable {
    case off, before, after

    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: "No cardio"
        case .before: "Before workout"
        case .after: "After workout"
        }
    }
    var minutes: Int { self == .off ? 0 : 5 }
}

struct WorkoutProgramAnswers: Codable, Equatable {
    var daysPerWeek = 3
    var goal: WorkoutProgramGoal = .muscle
    var focus: WorkoutProgramFocus = .balanced
    var experience: WorkoutProgramExperience = .regular
    var minutes = 45
    var equipment: Set<WorkoutGenerationEquipment> = [.fullGym]
    // Optional fields keep saved plans from older app builds decodable.
    var formatRaw: String? = nil
    var warmUpCount: Int? = nil
    var workingSetCount: Int? = nil
    var trainingStyleRaw: String? = nil
    var cardioPlacementRaw: String? = nil

    var cardioPlacement: WorkoutProgramCardioPlacement {
        get { WorkoutProgramCardioPlacement(rawValue: cardioPlacementRaw ?? "") ?? .off }
        set { cardioPlacementRaw = newValue.rawValue }
    }

    var trainingStyle: WorkoutTrainingStyle {
        get { WorkoutTrainingStyle(rawValue: trainingStyleRaw ?? "") ?? .strength }
        set { trainingStyleRaw = newValue.rawValue }
    }

    var format: CustomWorkoutFormat {
        get { CustomWorkoutFormat(rawValue: formatRaw ?? "") ?? .single }
        set { formatRaw = newValue.rawValue }
    }

    var selectedWarmUpCount: Int {
        get { warmUpCount ?? 1 }
        set { warmUpCount = newValue }
    }

    var selectedWorkingSetCount: Int {
        get { workingSetCount ?? 3 }
        set { workingSetCount = newValue }
    }
    var goalDetails: String? = nil
    var avoidMovements: String? = nil
    var strengthenWeaknesses: String? = nil
    var macroCalories: Int? = nil
    var macroProtein: Int? = nil
    var macroCarbs: Int? = nil
    var macroFat: Int? = nil
}

struct GeneratedWorkoutProgram: Codable, Identifiable, Equatable {
    struct Session: Codable, Identifiable, Equatable {
        let weekday: Int // Monday = 0. Dates remain flexible when logging.
        let launch: GeneratedWorkoutLaunch
        var id: UUID { launch.id }
        var dayTitle: String { Self.weekdays[weekday] }
        static let weekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
    }
    let id: UUID
    let createdAt: Date
    let answers: WorkoutProgramAnswers
    let sessions: [Session]
    var title: String {
        let focus = answers.goal == .weightLoss ? answers.goal.title
            : answers.trainingStyle == .strength ? answers.goal.title : answers.trainingStyle.title
        return "\(answers.daysPerWeek)-Day \(focus) Plan"
    }
    var summary: String { "\(answers.trainingStyle.title) · \(answers.focus.title) · \(answers.minutes) Min Per Session" }
    var guidance: String {
        if answers.goal == .weightLoss {
            return "Use these workouts to build strength and stay consistent. Add comfortable walking or other activity on rest days, and pair the plan with a nutrition approach you can sustain. Increase weights gradually as your form improves."
        }
        return switch answers.trainingStyle {
        case .strength:
            "Repeat this schedule each week and move sessions to fit your life. Rest or take an easy walk on the other days. Start with a comfortable weight; when every set reaches the top of its rep range with controlled form, consider a small increase next time."
        case .hyrox:
            "Alternate runs and stations. Adjust distances and station targets to your experience and available equipment. Record your times so you can compare future sessions."
        case .crossfit:
            "Move through each circuit at a pace you can control. Log each movement and round, then adjust the next session using your results."
        }
    }
}

enum WorkoutProgramGenerator {
    static func generate(
        answers: WorkoutProgramAnswers, library: [ApprovedExercise],
        history: [WorkoutHistoryRecord] = [], seed: UInt64 = UInt64.random(in: UInt64.min...UInt64.max),
        now: Date = Date()
    ) throws -> GeneratedWorkoutProgram {
        guard (1...6).contains(answers.daysPerWeek), WorkoutGenerator.durations.contains(answers.minutes),
              !answers.equipment.isEmpty, (0...3).contains(answers.selectedWarmUpCount),
              (1...10).contains(answers.selectedWorkingSetCount) else { throw GenerationError.invalidAnswers }
        let days = [[0], [0, 3], [0, 2, 4], [0, 1, 3, 4], [0, 1, 2, 4, 5], [0, 1, 2, 3, 4, 5]][answers.daysPerWeek - 1]
        let split = sessionFocuses(answers)
        let sessions = try days.enumerated().map { index, weekday in
            let focus = split[index]
            var preferences = WorkoutGenerationPreferences(
                focus: focus, equipment: answers.equipment, minutes: answers.minutes,
                intensity: answers.experience.intensity, style: answers.trainingStyle, trainingGoal: answers.goal
            )
            preferences.reservedMinutes = answers.cardioPlacement.minutes
            // An emphasis adds required coverage without dropping the balanced
            // push/pull/leg coverage of a full-body session.
            if answers.focus == .glutes, focus != .upperBody {
                preferences.selectedMuscles = focus == .fullBody
                    ? [.chest, .back, .quads, .glutes] : [.quads, .hamstrings, .glutes]
            } else if answers.focus == .core {
                switch focus {
                case .fullBody: preferences.selectedMuscles = [.chest, .back, .quads, .core]
                case .upperBody: preferences.selectedMuscles = [.chest, .back, .core]
                default: preferences.selectedMuscles = [.quads, .hamstrings, .core]
                }
            }
            do {
                let plan = try WorkoutGenerator.generate(
                    library: library, history: history, preferences: preferences,
                    seed: seed &+ UInt64(index), now: now
                )
                let namedPlan = GeneratedWorkoutPlan(
                    title: answers.trainingStyle == .strength ? "Day \(index + 1) · \(preferences.focusTitle.capitalized)"
                        : "Day \(index + 1) · \(answers.trainingStyle.title)",
                    preferences: plan.preferences, estimatedMinutes: plan.estimatedMinutes,
                    exercises: plan.exercises, notes: plan.notes, recentHistoryUsed: plan.recentHistoryUsed
                )
                let format: CustomWorkoutFormat = answers.trainingStyle == .hyrox ? .single
                    : answers.trainingStyle == .crossfit ? .circuit : answers.format
                guard format != .circuit || namedPlan.exercises.count >= 3 else {
                    throw GenerationError.circuitNeedsExercises
                }
                return GeneratedWorkoutProgram.Session(weekday: weekday, launch: GeneratedWorkoutLaunch(
                    plan: namedPlan, format: format,
                    circuitSize: min(6, namedPlan.exercises.count),
                    warmUpCount: answers.trainingStyle == .hyrox ? 0 : answers.selectedWarmUpCount,
                    workingSetCount: answers.trainingStyle == .hyrox ? 1
                        : answers.trainingStyle == .crossfit ? namedPlan.exercises.first?.sets : answers.selectedWorkingSetCount,
                    cardioPlacement: answers.cardioPlacement,
                    createdAt: now
                ))
            } catch {
                throw GenerationError.session(index + 1, error.localizedDescription)
            }
        }
        return GeneratedWorkoutProgram(id: UUID(), createdAt: now, answers: answers, sessions: sessions)
    }

    private static func sessionFocuses(_ answers: WorkoutProgramAnswers) -> [WorkoutGenerationFocus] {
        if answers.daysPerWeek <= 2 { return Array(repeating: .fullBody, count: answers.daysPerWeek) }
        if answers.daysPerWeek == 3 {
            switch answers.focus {
            case .upperBody: return [.upperBody, .fullBody, .fullBody]
            case .lowerBody, .glutes: return [.lowerBody, .fullBody, .fullBody]
            default: return [.fullBody, .fullBody, .fullBody]
            }
        }
        // Alternate regions so consecutive training days do not repeat the
        // same primary focus. An odd fifth day favors the requested region.
        let lowerFirst = answers.focus == .lowerBody || answers.focus == .glutes
        return (0..<answers.daysPerWeek).map { index in
            (index.isMultiple(of: 2) != lowerFirst) ? .upperBody : .lowerBody
        }
    }

    enum GenerationError: LocalizedError {
        case invalidAnswers, circuitNeedsExercises, session(Int, String)
        var errorDescription: String? {
            switch self {
            case .invalidAnswers: "Choose 1–6 workouts per week, a session length, and your available equipment."
            case .circuitNeedsExercises: "Circuit workouts need at least three exercises. Choose a longer session or another format."
            case .session(let day, let message): "Day \(day) couldn’t be created. \(message)"
            }
        }
    }
}

/// Programs live beside the existing saved daily workouts, in an account-scoped
/// file. Saving a program never writes to trainer-assigned programs or logs.
struct GeneratedWorkoutProgramStore {
    private let directory: URL
    private let cloudSyncEnabled: Bool
    init(directory: URL? = nil) {
        cloudSyncEnabled = directory == nil
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FWBGeneratedPrograms", isDirectory: true)
    }
    func load(clientEmail: String) throws -> [GeneratedWorkoutProgram] {
        let url = try fileURL(clientEmail)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        do {
            return try JSONDecoder().decode([GeneratedWorkoutProgram].self, from: Data(contentsOf: url))
                .sorted { $0.createdAt > $1.createdAt }
        } catch { throw StoreError.unavailable }
    }
    func save(_ program: GeneratedWorkoutProgram, clientEmail: String) throws {
        var programs = try load(clientEmail: clientEmail)
        programs.removeAll { $0.id == program.id }
        programs.insert(program, at: 0)
        try write(programs, clientEmail: clientEmail)
        if cloudSyncEnabled {
            try WorkoutCloudSync.queueProgram(program, deleted: false, email: clientEmail)
            NotificationCenter.default.post(name: WorkoutCloudSync.savedPlansDidChange, object: nil)
        }
    }
    func delete(id: UUID, clientEmail: String) throws {
        var programs = try load(clientEmail: clientEmail)
        guard let removed = programs.first(where: { $0.id == id }) else { return }
        programs.removeAll { $0.id == id }
        try write(programs, clientEmail: clientEmail)
        if cloudSyncEnabled {
            try WorkoutCloudSync.queueProgram(removed, deleted: true, email: clientEmail)
            NotificationCenter.default.post(name: WorkoutCloudSync.savedPlansDidChange, object: nil)
        }
    }
    func replaceFromCloud(_ programs: [GeneratedWorkoutProgram], clientEmail: String) throws {
        try write(programs.sorted { $0.createdAt > $1.createdAt }, clientEmail: clientEmail)
    }
    private func write(_ programs: [GeneratedWorkoutProgram], clientEmail: String) throws {
        let url = try fileURL(clientEmail)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(programs).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { throw StoreError.unavailable }
    }
    private func fileURL(_ input: String) throws -> URL {
        let email = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !email.isEmpty else { throw StoreError.missingClient }
        return directory.appendingPathComponent(ContinuitySync.stableUUID(namespace: "fwb-generated-programs-v1", name: email).uuidString)
            .appendingPathExtension("json")
    }
    enum StoreError: LocalizedError {
        case missingClient, unavailable
        var errorDescription: String? {
            switch self {
            case .missingClient: "Sign in to save a workout plan."
            case .unavailable: "Your saved workout plans couldn’t be opened or updated. Try again; existing plans are still on this device."
            }
        }
    }
}
