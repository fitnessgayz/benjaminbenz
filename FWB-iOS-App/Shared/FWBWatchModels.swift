import Foundation

/// A snapshot of the active workout's remaining sets.
struct FWBWatchWorkoutSnapshot: Codable, Equatable {
    var accountID: String
    var sessionID: String
    var title: String
    var exerciseID: String
    var exerciseName: String
    var setID: String
    var setNumber: Int
    var totalSets: Int
    var suggestedWeight: Double?
    var suggestedReps: Int?
    var weightUnit: String
    var setType: String = "working"
    var suggestedDurationSeconds: Double? = nil
    var round: FWBWatchWorkoutRound? = nil
    var upcomingSets: [FWBWatchWorkoutSnapshot]? = nil
    var updatedAt: Date = Date()

    func nextSet(excluding savedIDs: Set<String>) -> Self? {
        if !savedIDs.contains(setID) { return self }
        return upcomingSets?.first { !savedIDs.contains($0.setID) }
    }
}

struct FWBWatchWorkoutRound: Codable, Equatable {
    var title: String
    var number: Int
    var total: Int
    var exercisePosition: Int
    var exerciseCount: Int
}

struct FWBWatchRestSnapshot: Codable, Equatable {
    enum Phase: String, Codable { case idle, running, paused, complete }
    var id: UUID = UUID()
    var accountID: String?
    var sessionID: String?
    var exerciseName: String
    var durationSeconds: Int
    var deadline: Date?
    var pausedRemainingSeconds: Int
    var phase: Phase
    var updatedAt: Date = Date()

    func remainingSeconds(at now: Date) -> Int {
        switch phase {
        case .running:
            guard let deadline else { return 0 }
            let seconds = ceil(deadline.timeIntervalSince(now))
            guard seconds.isFinite else { return 0 }
            return Int(max(0, min(86_400, seconds)))
        case .paused: return max(0, min(86_400, pausedRemainingSeconds))
        case .idle, .complete: return 0
        }
    }

    mutating func pause(at now: Date) {
        guard phase == .running else { return }
        pausedRemainingSeconds = remainingSeconds(at: now)
        deadline = nil
        phase = pausedRemainingSeconds > 0 ? .paused : .complete
        updatedAt = now
    }

    mutating func resume(at now: Date) {
        guard phase == .paused, pausedRemainingSeconds > 0 else { return }
        deadline = now.addingTimeInterval(TimeInterval(pausedRemainingSeconds))
        phase = .running
        updatedAt = now
    }

    mutating func restart(at now: Date) {
        // A new identity makes each completion alert independently idempotent.
        id = UUID()
        durationSeconds = min(86_400, max(1, durationSeconds))
        deadline = now.addingTimeInterval(TimeInterval(durationSeconds))
        pausedRemainingSeconds = durationSeconds
        phase = .running
        updatedAt = now
    }
}

struct FWBWatchCommand: Codable, Equatable, Identifiable {
    enum Kind: String, Codable {
        case completeSet, finishWorkout, pauseRest, resumeRest, restartRest, stopRest

        var isTimerControl: Bool {
            switch self {
            case .completeSet, .finishWorkout: false
            case .pauseRest, .resumeRest, .restartRest, .stopRest: true
            }
        }
    }
    var id: UUID = UUID()
    var kind: Kind
    var accountID: String
    var sessionID: String
    var exerciseID: String?
    var setID: String?
    var weight: Double?
    var reps: Int?
    var durationSeconds: Double? = nil
    var connectionID: UUID? = nil
    var baseRestID: UUID? = nil
    var rest: FWBWatchRestSnapshot?
    var createdAt: Date = Date()

    static func deliverable(from pending: [Self]) -> [Self] {
        var sessions = Set<String>()
        return pending.filter { $0.kind.isTimerControl || sessions.insert($0.sessionID).inserted }
    }

    /// Validation is repeated on the phone before invoking any application mutation.
    func rejectionReason(accountID currentAccountID: String?, workout: FWBWatchWorkoutSnapshot?, rest currentRest: FWBWatchRestSnapshot?, now: Date = Date()) -> String? {
        guard accountID == currentAccountID else { return "This workout belongs to a different signed-in account." }
        guard createdAt <= now.addingTimeInterval(300), now.timeIntervalSince(createdAt) <= 86_400 else {
            return "This Watch action has expired. Open the workout again on iPhone."
        }
        if kind == .completeSet {
            guard let workout, sessionID == workout.sessionID,
                  exerciseID == workout.exerciseID, setID == workout.setID else {
                return "The active set changed. Refresh the workout on your Watch."
            }
            guard let weight, weight.isFinite, weight >= 0, weight <= 100_000 else { return "Enter a valid weight." }
            if workout.setType == "timed" {
                guard let durationSeconds, durationSeconds.isFinite,
                      durationSeconds > 0, durationSeconds <= 86_400 else { return "Enter a valid set duration." }
            } else {
                guard let reps, reps > 0, reps <= 10_000 else { return "Enter a valid rep count." }
            }
        } else if kind == .finishWorkout {
            guard UUID(uuidString: sessionID) != nil else { return "This workout is no longer open." }
        } else {
            guard let currentRest, currentRest.accountID == accountID,
                  currentRest.sessionID == sessionID else { return "This rest timer is no longer active." }
            guard let rest, rest.accountID == accountID, rest.sessionID == sessionID,
                  rest.updatedAt >= currentRest.updatedAt,
                  rest.updatedAt <= now.addingTimeInterval(300),
                  rest.durationSeconds > 0, rest.durationSeconds <= 86_400,
                  rest.pausedRemainingSeconds >= 0, rest.pausedRemainingSeconds <= 86_400 else {
                return "The rest timer changed on iPhone."
            }
            // A restart creates a new timer ID. Carry its phone-side base through
            // coalesced pause/resume commands, without replacing a newer phone timer.
            if rest.id != currentRest.id && baseRestID != currentRest.id { return "The rest timer changed on iPhone." }
            let expected: FWBWatchRestSnapshot.Phase = kind == .pauseRest ? .paused : (kind == .stopRest ? .idle : .running)
            guard rest.phase == expected else { return "The timer action is invalid." }
            if rest.phase == .running {
                guard let deadline = rest.deadline,
                      deadline.timeIntervalSince(rest.updatedAt) > 0,
                      deadline.timeIntervalSince(rest.updatedAt) <= 86_401 else { return "The timer deadline is invalid." }
            }
        }
        return nil
    }
}

struct FWBWatchCommandOutcome: Codable, Equatable {
    enum Status: String, Codable { case accepted, rejected, deferred }
    var status: Status
    var message: String?
    static let accepted = FWBWatchCommandOutcome(status: .accepted)
    static func rejected(_ message: String) -> Self { Self(status: .rejected, message: message) }
    static func deferred(_ message: String = "Open GRUNTR on iPhone to sync this set.") -> Self { Self(status: .deferred, message: message) }
}

struct FWBWatchReceipt: Codable, Equatable {
    var commandID: UUID
    var outcome: FWBWatchCommandOutcome
}

struct FWBWatchContext: Codable, Equatable {
    var accountID: String?
    var connectionID: UUID? = nil
    var workout: FWBWatchWorkoutSnapshot?
    var activeSessionID: String? = nil
    var activeWorkoutTitle: String? = nil
    var supportsActiveWorkoutHandoff: Bool? = nil
    var rest: FWBWatchRestSnapshot?
    var receipts: [FWBWatchReceipt] = []
    var updatedAt: Date = Date()
}

enum FWBWatchWorkoutFormat: String, Codable, CaseIterable, Identifiable {
    case straight, superset, circuit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .straight: "Straight Sets"
        case .superset: "Superset"
        case .circuit: "Circuit"
        }
    }
}

struct FWBWatchRoutineExercise: Codable, Equatable {
    var name: String
    var sets: Int
    var reps: Int
    var groupIndex: Int
    var durationSeconds: Int? = nil
}

struct FWBWatchRoutine: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var category: String
    var format: FWBWatchWorkoutFormat
    var exercises: [FWBWatchRoutineExercise]
}

struct FWBWatchLibrary: Codable, Equatable {
    var accountID: String?
    var exercises: [String]
    var gyms: [String]
    var routines: [FWBWatchRoutine]
    var trainerWorkouts: [FWBWatchRoutine]
}

struct FWBWatchLogSet: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var weight: Double = 0
    var reps: Int = 10
    var isLogged: Bool = false
    var durationSeconds: Double? = nil

    static func validValues(weight: Double, reps: Int, durationSeconds: Double?) -> Bool {
        guard weight.isFinite && (0...100_000).contains(weight) else { return false }
        if let durationSeconds { return durationSeconds.isFinite && (1...86_400).contains(durationSeconds) && reps == 0 }
        return (1...10_000).contains(reps)
    }
}

struct FWBWatchLogExercise: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var groupIndex: Int
    var sets: [FWBWatchLogSet]
    var isSkipped: Bool? = nil
}

struct FWBWatchLocalWorkout: Codable, Equatable, Identifiable {
    static let maximumExercises = 24
    static let maximumSetsPerExercise = 12

    var id: UUID = UUID()
    var accountID: String?
    var title: String
    var gym: String
    var format: FWBWatchWorkoutFormat
    var startedAt: Date
    var entryDate: String
    var finishedAt: Date?
    var exercises: [FWBWatchLogExercise]
    var hiit: FWBHIITSummary? = nil

    static func localDate(for date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func start(
        accountID: String?, gym: String, format: FWBWatchWorkoutFormat, routine: FWBWatchRoutine? = nil,
        at startedAt: Date = Date()
    ) -> Self {
        let exercises = (routine?.exercises ?? []).prefix(maximumExercises).compactMap { exercise -> FWBWatchLogExercise? in
            let name = exercise.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let duration = exercise.durationSeconds.map { Double(min(86_400, max(1, $0))) }
            let sets = (0..<min(maximumSetsPerExercise, max(1, exercise.sets))).map { _ in
                FWBWatchLogSet(reps: duration == nil ? min(10_000, max(1, exercise.reps)) : 0, durationSeconds: duration)
            }
            return FWBWatchLogExercise(
                name: String(name.prefix(160)), groupIndex: min(maximumExercises, max(0, exercise.groupIndex)), sets: sets
            )
        }
        return Self(
            accountID: accountID, title: String((routine?.title ?? "Watch Workout").prefix(160)), gym: gym,
            format: routine?.format ?? format, startedAt: startedAt, entryDate: localDate(for: startedAt),
            exercises: exercises
        )
    }

    var loggedSetCount: Int {
        exercises.reduce(0) { $0 + $1.sets.filter(\.isLogged).count }
    }

    var nextSet: (exercise: FWBWatchLogExercise, set: FWBWatchLogSet)? {
        let availableExercises = exercises.filter { $0.isSkipped != true }
        var seenGroups = Set<Int>()
        for exercise in availableExercises {
            if format == .straight || exercise.groupIndex == 0 {
                if let set = exercise.sets.first(where: { !$0.isLogged }) { return (exercise, set) }
                continue
            }
            guard seenGroups.insert(exercise.groupIndex).inserted else { continue }
            let group = availableExercises.filter { $0.groupIndex == exercise.groupIndex }
            let rounds = group.map { $0.sets.count }.max() ?? 0
            for index in 0..<rounds {
                for member in group where member.sets.indices.contains(index) {
                    if !member.sets[index].isLogged { return (member, member.sets[index]) }
                }
            }
        }
        return nil
    }

    @discardableResult
    mutating func addExercise(name: String, durationSeconds: Double? = nil) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard finishedAt == nil, !name.isEmpty, name.count <= 160, exercises.count < Self.maximumExercises else { return false }
        let duration = durationSeconds.flatMap { $0.isFinite && (1...86_400).contains($0) ? $0 : nil }
        let lastGroup = exercises.map(\.groupIndex).max() ?? 0
        let group: Int
        switch format {
        case .straight: group = 0
        case .superset:
            group = lastGroup > 0 && exercises.filter({ $0.groupIndex == lastGroup }).count == 1 ? lastGroup : lastGroup + 1
        case .circuit: group = max(1, lastGroup)
        }
        exercises.append(.init(name: name, groupIndex: group, sets: [
            .init(reps: duration == nil ? 10 : 0, durationSeconds: duration)
        ]))
        return true
    }

    @discardableResult
    mutating func addSet(exerciseID: UUID) -> Bool {
        guard finishedAt == nil, let index = exercises.firstIndex(where: { $0.id == exerciseID }),
              exercises[index].isSkipped != true,
              exercises[index].sets.count < Self.maximumSetsPerExercise else { return false }
        let previous = exercises[index].sets.last
        exercises[index].sets.append(.init(
            weight: previous?.weight ?? 0, reps: previous?.reps ?? 10, durationSeconds: previous?.durationSeconds
        ))
        return true
    }

    @discardableResult
    mutating func setExerciseSkipped(id: UUID, skipped: Bool) -> Bool {
        guard finishedAt == nil, let index = exercises.firstIndex(where: { $0.id == id }),
              exercises[index].sets.contains(where: { !$0.isLogged }),
              (exercises[index].isSkipped == true) != skipped else { return false }
        exercises[index].isSkipped = skipped ? true : nil
        return true
    }

    @discardableResult
    mutating func removeExercise(id: UUID) -> Bool {
        guard finishedAt == nil, let index = exercises.firstIndex(where: { $0.id == id }) else { return false }
        exercises.remove(at: index)
        var mappedGroups = [0: 0]
        for index in exercises.indices {
            let group = exercises[index].groupIndex
            let replacement = mappedGroups[group] ?? mappedGroups.count
            mappedGroups[group] = replacement
            exercises[index].groupIndex = replacement
        }
        return true
    }

    @discardableResult
    mutating func logSet(exerciseID: UUID, setID: UUID, weight: Double, reps: Int, durationSeconds: Double?) -> Bool {
        guard finishedAt == nil, FWBWatchLogSet.validValues(weight: weight, reps: reps, durationSeconds: durationSeconds),
              let exerciseIndex = exercises.firstIndex(where: { $0.id == exerciseID }),
              exercises[exerciseIndex].isSkipped != true,
              let setIndex = exercises[exerciseIndex].sets.firstIndex(where: { $0.id == setID }) else { return false }
        exercises[exerciseIndex].sets[setIndex] = FWBWatchLogSet(
            id: setID, weight: weight, reps: reps, isLogged: true, durationSeconds: durationSeconds
        )
        return true
    }

    func finishedWorkout(at finishedAt: Date = Date()) -> Self? {
        guard self.finishedAt == nil, finishedAt >= startedAt, loggedSetCount > 0 else { return nil }
        var result = self
        result.finishedAt = finishedAt
        // Keep unlogged row positions so importing logged Set 3 still produces Set 3.
        result.exercises = exercises.filter { $0.sets.contains(where: \.isLogged) }
        return result
    }
}

struct FWBWatchActiveWorkoutHandoff: Codable, Equatable {
    var workout: FWBWatchLocalWorkout
    var requestedAt: Date = Date()
}

struct FWBWatchFinishedWorkoutReceipt: Codable, Equatable {
    var workoutID: UUID
    var accountID: String
    var outcome: FWBWatchCommandOutcome
    var requestedAt: Date? = nil
}

enum FWBWatchWire {
    static let contextKey = "fwb.context.v1"
    static let commandKey = "fwb.command.v1"
    static let receiptKey = "fwb.receipt.v1"
    static let refreshKey = "fwb.refresh.v1"
    static let libraryKey = "fwb.library.v1"
    static let finishedWorkoutKey = "fwb.finishedWorkout.v1"
    static let finishedWorkoutReceiptKey = "fwb.finishedWorkoutReceipt.v1"
    static let activeWorkoutHandoffKey = "fwb.activeWorkoutHandoff.v1"
    static let activeWorkoutHandoffReceiptKey = "fwb.activeWorkoutHandoffReceipt.v1"
    static func encode<T: Encodable>(_ value: T) -> Data? { try? JSONEncoder().encode(value) }
    static func decode<T: Decodable>(_ type: T.Type, from data: Any?) -> T? {
        guard let data = data as? Data, data.count <= 128_000 else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func encodeLibrary(_ library: FWBWatchLibrary) -> Data? {
        guard let json = encode(library), json.count <= 400_000,
              let compressed = try? (json as NSData).compressed(using: .lzfse),
              compressed.count <= 48_000 else { return nil }
        return compressed as Data
    }

    static func decodeLibrary(from value: Any?) -> FWBWatchLibrary? {
        guard let compressed = value as? Data, compressed.count <= 48_000,
              let json = try? (compressed as NSData).decompressed(using: .lzfse),
              json.count <= 400_000 else { return nil }
        return try? JSONDecoder().decode(FWBWatchLibrary.self, from: json as Data)
    }
}
