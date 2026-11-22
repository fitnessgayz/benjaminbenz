import Foundation
import Combine

/// Account-scoped handoff between the logger, Watch commands, and system surfaces.
@MainActor
final class AppleCompanionCoordinator: ObservableObject {
    static let shared = AppleCompanionCoordinator()
    @Published private(set) var account: SignedInAccount?
    private weak var activeTimer: RestTimerStore?
    @Published private(set) var standaloneTimer: RestTimerStore?
    private var loggerSessionID: String?
    private var loggerTabID: String?
    private var logSet: ((FWBWatchCommand) async -> FWBWatchCommandOutcome)?
    private var refreshLogger: (() -> Void)?

    func activate(account: SignedInAccount) {
        if let previous = self.account, previous.id != account.id { clearAccount() }
        self.account = account
        AppleHealthImportStore.shared.configure(account: account)
        Task { await AppleHealthImportStore.shared.refresh() }
        let bridge = WatchCompanionBridge.shared
        bridge.activate(accountID: account.id.uuidString.lowercased())
        bridge.onCommand = { [weak self] command in
            guard let self else { return .deferred() }
            return await self.handle(command)
        }
        bridge.onFinishedWorkout = { [weak self] workout in
            guard let self else { return .deferred("Open GRUNTR on your iPhone to finish syncing this workout.") }
            return await self.importFinishedWorkout(workout)
        }
        bridge.onRefresh = { [weak self] in self?.refreshLogger?() }
        bridge.onRestAlertOwnershipChanged = { [weak self] _ in self?.activeTimer?.refreshAppleAlertOwnership() }
        if activeTimer == nil, let rest = bridge.rest,
           rest.phase == .running || rest.phase == .paused {
            let timer = RestTimerStore()
            standaloneTimer = timer
            timer.applyWatchSnapshot(rest)
        }
        WorkoutSystemFeatures.shared.restoreActivities()
    }

    func clearAccount(preservingHealthWorkout: Bool = false) {
        activeTimer?.dismiss()
        activeTimer = nil
        standaloneTimer = nil
        loggerSessionID = nil
        loggerTabID = nil
        logSet = nil
        refreshLogger = nil
        account = nil
        AppleHealthImportStore.shared.configure(account: nil)
        WatchCompanionBridge.shared.clearAccount()
        WorkoutSystemFeatures.shared.clearAccount(preservingHealthWorkout: preservingHealthWorkout)
    }

    func attachedLoggerTabID(sessionID: UUID) -> String? {
        loggerSessionID == sessionID.uuidString.lowercased() ? loggerTabID : nil
    }

    func attachLogger(sessionID: String, tabID: String? = nil, refresh: @escaping () -> Void,
                      logSet: @escaping (FWBWatchCommand) async -> FWBWatchCommandOutcome) {
        loggerSessionID = sessionID
        loggerTabID = tabID
        self.logSet = logSet
        refreshLogger = refresh
    }

    func detachLogger(sessionID: String) {
        guard loggerSessionID == sessionID else { return }
        loggerSessionID = nil
        loggerTabID = nil
        logSet = nil
        refreshLogger = nil
        WatchCompanionBridge.shared.publish(workout: nil)
    }

    func restChanged(_ timer: RestTimerStore) {
        guard let account else { return }
        if timer.phase == .idle, activeTimer !== timer { return }
        if activeTimer !== timer {
            activeTimer?.dismiss()
            if standaloneTimer !== timer { standaloneTimer = nil }
        }
        activeTimer = timer
        objectWillChange.send()
        let snapshot = timer.watchSnapshot(accountID: account.id.uuidString.lowercased(), sessionID: timer.companionSessionID ?? "standalone")
        WatchCompanionBridge.shared.publish(rest: snapshot)
        WorkoutSystemFeatures.shared.updateRestTimer(
            deadline: snapshot.deadline,
            pausedRemaining: snapshot.phase == .paused ? snapshot.pausedRemainingSeconds : nil,
            phase: FWBRestActivityPhase(rawValue: snapshot.phase.rawValue) ?? .idle,
            exerciseName: snapshot.exerciseName,
            workoutSessionID: timer.companionSessionID.flatMap(UUID.init(uuidString:))
        )
    }

    func startStandaloneRest(seconds: Int) {
        guard account != nil else { return }
        if standaloneTimer == nil { standaloneTimer = RestTimerStore() }
        standaloneTimer?.companionSessionID = "standalone"
        standaloneTimer?.start(seconds: min(max(seconds, 1), 86_400), exerciseName: "Rest timer", hapticsEnabled: true)
    }

    private func handle(_ command: FWBWatchCommand) async -> FWBWatchCommandOutcome {
        guard account?.id.uuidString.lowercased() == command.accountID else { return .rejected("Sign in to the matching account on iPhone.") }
        if command.kind == .completeSet {
            guard loggerSessionID == command.sessionID, let logSet else { return .deferred() }
            return await logSet(command)
        }
        guard let timer = activeTimer, let rest = command.rest else { return .rejected("This timer is no longer active.") }
        timer.applyWatchSnapshot(rest)
        return .accepted
    }

    private func importFinishedWorkout(_ workout: FWBWatchLocalWorkout) async -> FWBWatchCommandOutcome {
        guard let account, !account.isCoach, workout.accountID == account.id.uuidString.lowercased() else {
            return .deferred("Sign in to the matching account on your iPhone to sync this workout.")
        }
        guard let snapshot = Self.finishedWorkoutSnapshot(workout, account: account) else {
            return .rejected("This workout couldn’t be synced. Check your logged sets on Apple Watch.")
        }
        switch await WorkoutOfflineSyncStore.shared.importFinishedWatchWorkout(snapshot) {
        case .queued, .synced: return .accepted
        case .invalid: return .deferred("Open GRUNTR on your iPhone to finish syncing this workout.")
        }
    }

    static func finishedWorkoutSnapshot(_ workout: FWBWatchLocalWorkout, account: SignedInAccount,
                                        now: Date = Date()) -> OfflineWorkoutSession? {
        let title = workout.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let gym = workout.gym.trimmingCharacters(in: .whitespacesAndNewlines)
        let calendarDay = DateFormatter()
        calendarDay.calendar = Calendar(identifier: .gregorian)
        calendarDay.locale = Locale(identifier: "en_US_POSIX")
        calendarDay.timeZone = TimeZone(secondsFromGMT: 0)
        calendarDay.dateFormat = "yyyy-MM-dd"
        calendarDay.isLenient = false
        guard !account.isCoach, workout.accountID == account.id.uuidString.lowercased(),
              !title.isEmpty, title.count <= 160, gym.count <= 160,
              workout.exercises.count <= FWBWatchLocalWorkout.maximumExercises,
              let finishedAt = workout.finishedAt, finishedAt >= workout.startedAt,
              finishedAt <= now.addingTimeInterval(300),
              let entryDay = calendarDay.date(from: workout.entryDate),
              calendarDay.string(from: entryDay) == workout.entryDate,
              abs(workout.startedAt.timeIntervalSince(entryDay)) <= 40 * 3600,
              let duration = Int(exactly: finishedAt.timeIntervalSince(workout.startedAt).rounded(.down)) else { return nil }

        let kind: WorkoutGroupKind? = switch workout.format {
        case .straight: nil
        case .superset: .superset
        case .circuit: .circuit
        }
        var exerciseIDs = Set<UUID>()
        var setIDs = Set<UUID>()
        var exercises: [Exercise] = []
        var sets: [WorkoutSetDraft] = []
        var assignments: [String: WorkoutGroupAssignment] = [:]
        for (exerciseIndex, item) in workout.exercises.enumerated() {
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 160, exerciseIDs.insert(item.id).inserted,
                  item.sets.count <= FWBWatchLocalWorkout.maximumSetsPerExercise,
                  item.groupIndex >= 0 else { return nil }
            let exercise = Exercise(code: "CW\(exerciseIndex + 1)", name: name)
            exercises.append(exercise)
            if let kind, item.groupIndex > 0 {
                assignments[exercise.id] = WorkoutGroupAssignment(
                    id: "WATCH_\(item.groupIndex)", kind: kind, label: "\(kind.title) \(item.groupIndex)"
                )
            }
            for (index, set) in item.sets.enumerated() where set.isLogged {
                guard setIDs.insert(set.id).inserted,
                      FWBWatchLogSet.validValues(weight: set.weight, reps: set.reps,
                                                 durationSeconds: set.durationSeconds) else { return nil }
                sets.append(WorkoutSetDraft(
                    id: set.id, exercise: exercise, setNumber: index + 1, weight: String(set.weight),
                    reps: set.durationSeconds == nil ? String(set.reps) : "",
                    duration: set.durationSeconds.map { String($0) } ?? "", isCompleted: true,
                    setType: set.durationSeconds == nil ? .working : .timed
                ))
            }
        }
        guard !sets.isEmpty else { return nil }
        return OfflineWorkoutSession(
            clientEmail: account.email, sessionID: workout.id, entryDate: workout.entryDate,
            workoutTitle: title, gymName: gym, exercises: exercises, drafts: sets,
            groupAssignments: assignments, updatedAt: finishedAt, isFinished: true,
            workoutDurationSeconds: duration, loggedSetsOnly: true, isWatchImport: true
        )
    }
}
