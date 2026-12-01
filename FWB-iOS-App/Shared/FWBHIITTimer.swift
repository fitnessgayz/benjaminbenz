import Foundation

enum FWBHIITWorkoutType: String, CaseIterable, Codable, Identifiable {
    case generalHIIT = "general"
    case running
    case jumpRope = "jump-rope"
    case cycling
    case rowing
    case bodyweightCircuit = "bodyweight-circuit"
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .generalHIIT: "General HIIT"
        case .running: "Running"
        case .jumpRope: "Jump Rope"
        case .cycling: "Cycling"
        case .rowing: "Rowing"
        case .bodyweightCircuit: "Bodyweight Circuit"
        case .other: "Other"
        }
    }

    var workoutTitle: String { self == .generalHIIT ? "HIIT Workout" : "\(title) HIIT" }
    var exerciseName: String { self == .generalHIIT ? "HIIT" : title }
}

struct FWBHIITPlan: Codable, Equatable {
    static let standard = Self()
    static let workRange = 1...600
    static let restRange = 0...600
    static let roundRange = 1...99
    static let maximumMovements = 12

    var workSeconds: Int
    var restSeconds: Int
    var rounds: Int
    var movements: [String]
    var workoutType: FWBHIITWorkoutType

    private enum CodingKeys: String, CodingKey {
        case workSeconds, restSeconds, rounds, movements, workoutType
    }

    init(workSeconds: Int = 40, restSeconds: Int = 20, rounds: Int = 6, movements: [String] = [],
         workoutType: FWBHIITWorkoutType = .generalHIIT) {
        self.workSeconds = workSeconds
        self.restSeconds = restSeconds
        self.rounds = rounds
        self.movements = movements.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        self.workoutType = workoutType
    }

    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        workSeconds = try saved.decode(Int.self, forKey: .workSeconds)
        restSeconds = try saved.decode(Int.self, forKey: .restSeconds)
        rounds = try saved.decode(Int.self, forKey: .rounds)
        movements = try saved.decode([String].self, forKey: .movements)
        // Timers and Watch receipts created before the picker have no type.
        let type = try? saved.decode(String.self, forKey: .workoutType)
        workoutType = type.flatMap(FWBHIITWorkoutType.init(rawValue:)) ?? .generalHIIT
    }

    var isValid: Bool { totalSeconds > 0 }

    var totalSeconds: Int {
        guard Self.workRange.contains(workSeconds), Self.restRange.contains(restSeconds),
              Self.roundRange.contains(rounds), movements.count <= Self.maximumMovements,
              movements.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 100 }) else {
            return 0
        }
        let total = roundWorkSeconds * rounds + restSeconds * (rounds - 1)
        return total <= 86_400 ? total : 0
    }

    fileprivate var movementCount: Int { max(1, movements.count) }
    fileprivate var roundWorkSeconds: Int { workSeconds * movementCount }
    fileprivate var cycleSeconds: Int { roundWorkSeconds + restSeconds }

    fileprivate func completedRounds(at elapsed: Int) -> Int {
        // Once the work portion is done, that round counts even during its rest.
        min(rounds, (elapsed + restSeconds) / cycleSeconds)
    }
}

struct FWBHIITProgress: Equatable {
    enum Phase: String { case work, rest, finished }

    let phase: Phase
    let elapsedSeconds: Int
    let remainingSeconds: Int
    let completedRounds: Int
    let round: Int
    let movement: String?
    let nextLabel: String?
    let nextPhase: Phase?
    let isPaused: Bool
    let intervalIndex: Int
}

struct FWBHIITSummary: Codable, Equatable, Identifiable {
    let id: UUID
    let plan: FWBHIITPlan
    let startedAt: Date
    let endedAt: Date
    let elapsedSeconds: Int
    let completedRounds: Int

    var isValid: Bool {
        guard plan.isValid, (1...plan.totalSeconds).contains(elapsedSeconds),
              startedAt.timeIntervalSinceReferenceDate.isFinite, endedAt.timeIntervalSinceReferenceDate.isFinite,
              endedAt.timeIntervalSince(startedAt) + 1 >= Double(elapsedSeconds) else { return false }
        return completedRounds == plan.completedRounds(at: elapsedSeconds)
    }
}

/// A ticking UI only asks for progress. One time anchor controls all phase transitions,
/// including transitions that occur while a device is asleep or the view is closed.
struct FWBHIITSession: Codable, Equatable, Identifiable {
    let id: UUID
    let plan: FWBHIITPlan
    let startedAt: Date
    private(set) var endedAt: Date?
    private var runningSince: Date?
    private var accumulatedSeconds: TimeInterval = 0

    init(plan: FWBHIITPlan, startedAt: Date = Date()) {
        id = UUID()
        self.plan = plan
        self.startedAt = startedAt
        runningSince = startedAt
    }

    func progress(at now: Date = Date()) -> FWBHIITProgress {
        let total = plan.totalSeconds
        guard total > 0 else { return finishedProgress(elapsed: 0, completedRounds: 0) }
        let elapsed = elapsed(at: now, total: total)
        let wholeSeconds = Int(elapsed)
        let completedRounds = plan.completedRounds(at: wholeSeconds)
        guard endedAt == nil, elapsed < Double(total) else {
            return finishedProgress(elapsed: wholeSeconds, completedRounds: completedRounds)
        }

        let roundIndex = wholeSeconds / plan.cycleSeconds
        let elapsedInRound = elapsed - Double(roundIndex * plan.cycleSeconds)
        let intervalBase = roundIndex * (plan.movementCount + (plan.restSeconds > 0 ? 1 : 0))
        if elapsedInRound >= Double(plan.roundWorkSeconds) {
            return FWBHIITProgress(phase: .rest, elapsedSeconds: wholeSeconds,
                remainingSeconds: Int(ceil(Double(plan.cycleSeconds) - elapsedInRound)),
                completedRounds: completedRounds, round: roundIndex + 1, movement: nil,
                nextLabel: plan.movements.first ?? "Work", nextPhase: .work, isPaused: runningSince == nil,
                intervalIndex: intervalBase + plan.movementCount)
        }

        let movementIndex = Int(elapsedInRound) / plan.workSeconds
        let movement = plan.movements.isEmpty ? nil : plan.movements[movementIndex]
        let nextLabel: String
        let nextPhase: FWBHIITProgress.Phase
        if movementIndex + 1 < plan.movements.count {
            nextLabel = plan.movements[movementIndex + 1]
            nextPhase = .work
        } else if roundIndex + 1 == plan.rounds {
            nextLabel = "Finish"
            nextPhase = .finished
        } else if plan.restSeconds > 0 {
            nextLabel = "Rest"
            nextPhase = .rest
        } else {
            nextLabel = plan.movements.first ?? "Work"
            nextPhase = .work
        }
        let intervalEnd = (movementIndex + 1) * plan.workSeconds
        return FWBHIITProgress(phase: .work, elapsedSeconds: wholeSeconds,
            remainingSeconds: Int(ceil(Double(intervalEnd) - elapsedInRound)), completedRounds: completedRounds,
            round: roundIndex + 1, movement: movement, nextLabel: nextLabel, nextPhase: nextPhase,
            isPaused: runningSince == nil,
            intervalIndex: intervalBase + movementIndex)
    }

    func nextSecond(after now: Date) -> Date? {
        guard runningSince != nil, endedAt == nil else { return nil }
        let total = plan.totalSeconds
        let elapsed = elapsed(at: now, total: total)
        guard elapsed < Double(total) else { return nil }
        return now.addingTimeInterval(1 - elapsed.truncatingRemainder(dividingBy: 1))
    }

    mutating func pause(at now: Date = Date()) {
        guard runningSince != nil, endedAt == nil else { return }
        let total = plan.totalSeconds
        let elapsed = elapsed(at: now, total: total)
        if elapsed >= Double(total) { end(at: now); return }
        accumulatedSeconds = elapsed
        runningSince = nil
    }

    mutating func resume(at now: Date = Date()) {
        guard endedAt == nil, runningSince == nil, plan.isValid else { return }
        runningSince = max(startedAt, now)
    }

    mutating func end(at now: Date = Date()) {
        guard endedAt == nil else { return }
        let total = plan.totalSeconds
        if let deadline = completionDeadline, deadline <= now {
            endedAt = deadline
        } else {
            endedAt = max(startedAt, now)
        }
        accumulatedSeconds = elapsed(at: now, total: total)
        runningSince = nil
    }

    func summary(at now: Date = Date()) -> FWBHIITSummary? {
        let result = progress(at: now)
        guard result.phase == .finished, result.elapsedSeconds > 0,
              let finished = endedAt ?? completionDeadline else { return nil }
        let summary = FWBHIITSummary(id: id, plan: plan, startedAt: startedAt, endedAt: finished,
                                     elapsedSeconds: result.elapsedSeconds, completedRounds: result.completedRounds)
        return summary.isValid ? summary : nil
    }

    private var completionDeadline: Date? {
        runningSince?.addingTimeInterval(max(0, Double(plan.totalSeconds) - accumulatedSeconds))
    }

    private func elapsed(at now: Date, total: Int) -> TimeInterval {
        let running = runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0
        let elapsed = accumulatedSeconds + running
        return elapsed.isFinite ? max(0, min(Double(total), elapsed)) : 0
    }

    private func finishedProgress(elapsed: Int, completedRounds: Int) -> FWBHIITProgress {
        FWBHIITProgress(phase: .finished, elapsedSeconds: elapsed, remainingSeconds: 0,
                        completedRounds: completedRounds, round: max(1, completedRounds), movement: nil,
                        nextLabel: nil, nextPhase: nil, isPaused: false, intervalIndex: Int.max)
    }
}
