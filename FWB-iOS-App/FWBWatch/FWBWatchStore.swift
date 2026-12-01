import Foundation
import SwiftUI
import WatchConnectivity
import WatchKit
import UserNotifications

private struct WatchWorkoutJournal: Codable {
    struct Record: Codable {
        enum Status: String, Codable { case pending, synced, needsReview }
        var workout: FWBWatchLocalWorkout
        var status: Status = .pending
    }

    var drafts: [FWBWatchLocalWorkout] = []
    var completed: [Record] = []
    var activeWorkoutHandoffs: [FWBWatchActiveWorkoutHandoff]?
    var phoneCommands: [FWBWatchCommand]?
}

@MainActor
final class FWBWatchStore: NSObject, ObservableObject {
    static let shared = FWBWatchStore()
    @Published private(set) var context = FWBWatchContext()
    @Published private(set) var timer: FWBWatchRestSnapshot?
    @Published private(set) var remainingSeconds = 0
    @Published private(set) var pending: [FWBWatchCommand] = []
    @Published private var acknowledgedSetIDs: Set<String> = []
    @Published private(set) var message = "Start a workout on your Watch."
    @Published private(set) var localWorkoutMessage: String?
    @Published private var workoutJournal = WatchWorkoutJournal()
    @Published private var syncedLibrary: FWBWatchLibrary?
    @Published private(set) var isReachable = false
    @Published private(set) var alertsEnabled = false
    @Published var hapticsEnabled = true { didSet { defaults.set(hapticsEnabled, forKey: "fwb.watch.haptics") } }
    private let defaults = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()
    private let session: WCSession? = WCSession.isSupported() ? .default : nil
    private var isForeground = false
    private var clockTask: Task<Void, Never>?
    private var notificationTask: Task<Void, Never>?
    private var notificationGeneration = 0
    private var completedAlertIDs: [UUID] = []
    private var scheduledTimerID: UUID?
    private let notificationID = "fwb.watch.rest.complete"
    private var isAudit = false
    private var workoutJournalUnavailable = false
    private var lastWorkoutAttempt: [UUID: Date] = [:]
    private var lastHandoffAttempt: [UUID: Date] = [:]
    private let libraryCacheKey = "fwb.watch.library.v1"
    private let libraryDateCacheKey = "fwb.watch.library.updatedAt.v1"
    private var libraryUpdatedAt = Date.distantPast

    private var workoutJournalURL: URL {
        URL.applicationSupportDirectory.appendingPathComponent("watch-workouts-v1.json")
    }

    override init() {
        super.init()
        context = FWBWatchWire.decode(FWBWatchContext.self, from: defaults.data(forKey: "fwb.watch.context"))
            ?? FWBWatchContext(updatedAt: .distantPast)
        timer = FWBWatchWire.decode(FWBWatchRestSnapshot.self, from: defaults.data(forKey: "fwb.watch.timer"))
        pending = FWBWatchWire.decode([FWBWatchCommand].self, from: defaults.data(forKey: "fwb.watch.pending")) ?? []
        acknowledgedSetIDs = Set(defaults.stringArray(forKey: "fwb.watch.acknowledgedSets") ?? [])
        completedAlertIDs = FWBWatchWire.decode([UUID].self, from: defaults.data(forKey: "fwb.watch.completedAlerts")) ?? []
        alertsEnabled = defaults.bool(forKey: "fwb.watch.alerts")
        hapticsEnabled = defaults.object(forKey: "fwb.watch.haptics") as? Bool ?? true
        session?.delegate = self
        center.delegate = self
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--watch-audit") {
            isAudit = true
            let layoutAudit = ProcessInfo.processInfo.arguments.contains("--watch-layout-audit")
            let workout = FWBWatchWorkoutSnapshot(accountID: "audit", sessionID: "audit-session",
                title: layoutAudit ? "Upper body strength and conditioning" : "Upper body", exerciseID: "press",
                exerciseName: layoutAudit ? "Single-arm seated dumbbell shoulder press with a slow eccentric" : "Dumbbell shoulder press",
                setID: "set-2", setNumber: 2, totalSets: 4,
                suggestedWeight: layoutAudit ? 100_000 : 35, suggestedReps: layoutAudit ? 10_000 : 10, weightUnit: "lb")
            context = FWBWatchContext(accountID: "audit", workout: workout)
            timer = nil
            pending = []
            message = "Preview · no account data is changed"
        }
        #endif
        if !isAudit {
            restoreWorkoutJournal()
            pending = workoutJournal.phoneCommands ?? pending
            if let library = FWBWatchWire.decodeLibrary(from: defaults.data(forKey: libraryCacheKey)),
               library.accountID != nil, library.accountID == context.accountID {
                syncedLibrary = library
                libraryUpdatedAt = defaults.object(forKey: libraryDateCacheKey) as? Date ?? .distantPast
            }
            session?.activate()
        }
        tick(allowHaptic: false)
        scheduleAlert()
    }

    var phoneWorkoutSet: FWBWatchWorkoutSnapshot? {
        guard let workout = context.workout else { return nil }
        let queuedIDs = pending.compactMap { command in
            command.kind == .completeSet && command.sessionID == workout.sessionID ? command.setID : nil
        }
        return workout.nextSet(excluding: acknowledgedSetIDs.union(queuedIDs))
    }

    var hasSharedPhoneWorkout: Bool { context.activeSessionID != nil }

    var pendingPhoneFinish: Bool {
        pending.contains { $0.kind == .finishWorkout && $0.sessionID == context.activeSessionID }
    }

    var localWorkout: FWBWatchLocalWorkout? {
        func owner(of draft: FWBWatchLocalWorkout) -> String? {
            workoutJournal.activeWorkoutHandoffs?.first { $0.workout.id == draft.id }?.workout.accountID ?? draft.accountID
        }
        return workoutJournal.drafts.first { owner(of: $0) == context.accountID }
            ?? workoutJournal.drafts.first { owner(of: $0) == nil }
    }

    var isLocalWorkoutHandingOff: Bool {
        guard let id = localWorkout?.id else { return false }
        return workoutJournal.activeWorkoutHandoffs?.contains { $0.workout.id == id } == true
    }

    private var activeLibrary: FWBWatchLibrary? {
        syncedLibrary?.accountID == context.accountID ? syncedLibrary : nil
    }

    var exerciseNames: [String] {
        let preset = exploreRoutines + trainerWorkouts
        let names = (activeLibrary?.exercises ?? FWBWatchLibrary.bundled.exercises)
            + preset.flatMap { $0.exercises.map(\.name) }
        return uniqueNames(names).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var gymNames: [String] {
        uniqueNames((activeLibrary?.gyms ?? []) + recentLocalWorkouts.map(\.gym) + FWBWatchLibrary.bundled.gyms)
    }

    var exploreRoutines: [FWBWatchRoutine] {
        guard let routines = activeLibrary?.routines, !routines.isEmpty else { return FWBWatchLibrary.bundled.routines }
        return routines
    }

    var trainerWorkouts: [FWBWatchRoutine] { activeLibrary?.trainerWorkouts ?? [] }

    var recentLocalWorkouts: [FWBWatchLocalWorkout] {
        Array(visibleRecords.reversed().prefix(30).map(\.workout))
    }

    var unsyncedWorkoutCount: Int {
        visibleRecords.filter { $0.status == .pending && $0.workout.accountID != nil }.count
    }

    var canLinkLocalWorkouts: Bool {
        context.accountID != nil && workoutJournal.completed.contains { $0.workout.accountID == nil }
    }

    private var visibleRecords: [WatchWorkoutJournal.Record] {
        workoutJournal.completed.filter { $0.workout.accountID == nil || $0.workout.accountID == context.accountID }
    }

    private func uniqueNames(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.compactMap { name in
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, seen.insert(clean.lowercased()).inserted else { return nil }
            return clean
        }
    }

    @discardableResult
    func startLocalWorkout(format: FWBWatchWorkoutFormat, gym: String, routine: FWBWatchRoutine? = nil) -> Bool {
        guard localWorkout == nil, !hasSharedPhoneWorkout else {
            localWorkoutMessage = "Finish or discard your current workout first."
            return false
        }
        let gym = String(gym.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        let workout = FWBWatchLocalWorkout.start(accountID: context.accountID, gym: gym, format: format, routine: routine)
        if routine != nil && workout.exercises.isEmpty {
            localWorkoutMessage = "This routine has no exercises available on your Watch."
            return false
        }
        var next = workoutJournal
        next.drafts.append(workout)
        return saveJournal(next)
    }

    func addLocalExercise(name: String, durationSeconds: Double? = nil) {
        updateLocalWorkout("Enter an exercise name or finish this workout to add more.") {
            $0.addExercise(name: name, durationSeconds: durationSeconds)
        }
    }

    func removeLocalExercise(id: UUID) {
        updateLocalWorkout("This exercise is no longer in the workout.") { $0.removeExercise(id: id) }
    }

    func addLocalSet(exerciseID: UUID) {
        updateLocalWorkout("This exercise is unavailable or has reached the set limit.") { $0.addSet(exerciseID: exerciseID) }
    }

    @discardableResult
    func setLocalExerciseSkipped(_ id: UUID, skipped: Bool) -> Bool {
        updateLocalWorkout("This exercise cannot be changed.") { $0.setExerciseSkipped(id: id, skipped: skipped) }
    }

    @discardableResult
    func logLocalSet(exerciseID: UUID, setID: UUID, weight: Double, reps: Int, durationSeconds: Double? = nil) -> Bool {
        updateLocalWorkout("Enter a valid weight and a positive rep count or duration.") {
            $0.logSet(exerciseID: exerciseID, setID: setID, weight: weight, reps: reps, durationSeconds: durationSeconds)
        }
    }

    @discardableResult
    private func updateLocalWorkout(_ error: String, _ update: (inout FWBWatchLocalWorkout) -> Bool) -> Bool {
        guard !isLocalWorkoutHandingOff else { return false }
        guard var workout = localWorkout, update(&workout),
              let index = workoutJournal.drafts.firstIndex(where: { $0.id == workout.id }) else {
            localWorkoutMessage = error
            return false
        }
        var next = workoutJournal
        next.drafts[index] = workout
        return saveJournal(next)
    }

    @discardableResult
    func finishLocalWorkout() -> Bool {
        guard !isLocalWorkoutHandingOff else { return false }
        guard let finished = localWorkout?.finishedWorkout() else {
            localWorkoutMessage = "Log at least one set before finishing."
            return false
        }
        var next = workoutJournal
        next.drafts.removeAll { $0.id == finished.id }
        next.completed.append(.init(workout: finished))
        guard saveJournal(next) else { return false }
        localWorkoutMessage = finished.accountID == nil
            ? "Workout saved on this Watch." : "Workout saved on this Watch. It will sync automatically."
        sendPendingWorkouts()
        return true
    }

    @discardableResult
    func saveHIIT(_ summary: FWBHIITSummary, startedFor accountID: String?) -> Bool {
        guard accountID == nil || accountID == context.accountID else {
            localWorkoutMessage = "Switch back to the account that started this HIIT workout."
            return false
        }
        guard summary.isValid else {
            localWorkoutMessage = "Log time before saving this HIIT workout."
            return false
        }
        if let existing = workoutJournal.completed.first(where: { $0.workout.id == summary.id }) {
            return existing.workout.hiit == summary && (accountID == nil || existing.workout.accountID == accountID)
        }
        let duration = Double(summary.elapsedSeconds)
        let type = summary.plan.workoutType
        let workout = FWBWatchLocalWorkout(
            id: summary.id, accountID: accountID, title: type.workoutTitle, gym: "", format: .straight,
            startedAt: summary.startedAt, entryDate: FWBWatchLocalWorkout.localDate(for: summary.startedAt),
            finishedAt: summary.endedAt, exercises: [
                FWBWatchLogExercise(name: type.exerciseName, groupIndex: 0, sets: [
                    FWBWatchLogSet(weight: 0, reps: 0, isLogged: true, durationSeconds: duration)
                ])
            ], hiit: summary
        )
        var next = workoutJournal
        next.completed.append(.init(workout: workout))
        guard saveJournal(next) else { return false }
        localWorkoutMessage = accountID == nil
            ? "HIIT workout saved on this Watch." : "HIIT workout saved on this Watch. It will sync automatically."
        sendPendingWorkouts()
        return true
    }

    func discardLocalWorkout() {
        guard !isLocalWorkoutHandingOff, let workout = localWorkout else { return }
        var next = workoutJournal
        next.drafts.removeAll { $0.id == workout.id }
        _ = saveJournal(next)
    }

    func continueWorkoutOnPhone() {
        guard var workout = localWorkout, !isLocalWorkoutHandingOff else { return }
        guard let accountID = context.accountID, session?.isCompanionAppInstalled == true else {
            localWorkoutMessage = "Sign in to GRUNTR on your paired iPhone to continue this workout."
            return
        }
        guard context.supportsActiveWorkoutHandoff == true else {
            localWorkoutMessage = "Open the latest GRUNTR on your iPhone to continue this workout."
            return
        }
        guard !hasSharedPhoneWorkout else {
            localWorkoutMessage = "Finish the active workout on your iPhone first."
            return
        }
        workout.accountID = accountID
        var next = workoutJournal
        next.activeWorkoutHandoffs = (next.activeWorkoutHandoffs ?? []) + [.init(workout: workout)]
        guard saveJournal(next) else { return }
        sendPendingHandoffs()
    }

    func linkLocalWorkouts() {
        guard let accountID = context.accountID, canLinkLocalWorkouts else { return }
        var next = workoutJournal
        for index in next.completed.indices where next.completed[index].workout.accountID == nil {
            next.completed[index].workout.accountID = accountID
        }
        guard saveJournal(next) else { return }
        sendPendingWorkouts()
    }

    private func restoreWorkoutJournal() {
        do {
            workoutJournal = try JSONDecoder().decode(WatchWorkoutJournal.self, from: Data(contentsOf: workoutJournalURL))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // The first workout creates the journal.
        } catch {
            workoutJournalUnavailable = true
            localWorkoutMessage = "Saved workouts could not be read. Reopen the app and try again."
        }
    }

    @discardableResult
    private func saveJournal(_ next: WatchWorkoutJournal, showFailure: Bool = true) -> Bool {
        guard !workoutJournalUnavailable else { return false }
        do {
            if !isAudit {
                try FileManager.default.createDirectory(at: workoutJournalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(next).write(to: workoutJournalURL, options: .atomic)
            }
            workoutJournal = next
            if showFailure { localWorkoutMessage = nil }
            return true
        } catch {
            if showFailure { localWorkoutMessage = "Couldn’t save on this Watch. Free up storage and try again." }
            return false
        }
    }

    func setForeground(_ active: Bool) {
        isForeground = active
        clockTask?.cancel()
        tick(allowHaptic: false)
        guard active else { return }
        reconnect()
        clockTask = Task { [weak self] in
            var nextWorkoutRetry = Date().addingTimeInterval(10)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                self?.tick(allowHaptic: true)
                if Date() >= nextWorkoutRetry {
                    nextWorkoutRetry = Date().addingTimeInterval(10)
                    self?.sendPending()
                    self?.sendPendingWorkouts()
                    self?.sendPendingHandoffs()
                }
            }
        }
    }

    func reconnect() {
        guard !isAudit else { return }
        session?.activate()
        sendPending()
        sendPendingWorkouts()
        sendPendingHandoffs()
        if session?.isReachable == true {
            session?.sendMessage([FWBWatchWire.refreshKey: true], replyHandler: nil, errorHandler: { _ in })
        }
    }

    func completeSet(for workout: FWBWatchWorkoutSnapshot, weight: Double, reps: Int, durationSeconds: Double? = nil) {
        guard let current = phoneWorkoutSet,
              workout.accountID == context.accountID,
              workout.accountID == current.accountID,
              workout.sessionID == current.sessionID,
              workout.exerciseID == current.exerciseID,
              workout.setID == current.setID,
              workout.setType == current.setType else {
            message = "The active set changed on iPhone. Review the current set."
            return
        }
        guard !pendingPhoneFinish else { return }
        let command = FWBWatchCommand(kind: .completeSet, accountID: workout.accountID, sessionID: workout.sessionID, exerciseID: workout.exerciseID, setID: workout.setID, weight: weight, reps: reps, durationSeconds: durationSeconds, connectionID: context.connectionID)
        if let reason = command.rejectionReason(accountID: context.accountID, workout: workout, rest: timer) {
            message = reason
            return
        }
        #if DEBUG
        if isAudit { message = "Preview: set ready to sync"; return }
        #endif
        if queue(command) { message = "Set saved on Apple Watch. It will sync with your iPhone." }
    }

    func finishPhoneWorkout(expectedSessionID: String) {
        guard context.activeSessionID == expectedSessionID else {
            message = "The iPhone workout changed. Review the current workout before finishing."
            return
        }
        guard let accountID = context.accountID, let connectionID = context.connectionID,
              !pendingPhoneFinish else { return }
        let command = FWBWatchCommand(kind: .finishWorkout, accountID: accountID, sessionID: expectedSessionID,
                                      connectionID: connectionID)
        if queue(command) { message = "Finish saved on Apple Watch. It will sync with your iPhone." }
    }

    func startStandaloneTimer(seconds: Int) {
        timer = FWBWatchRestSnapshot(accountID: nil, sessionID: nil, exerciseName: "Next set", durationSeconds: seconds, deadline: Date().addingTimeInterval(TimeInterval(seconds)), pausedRemainingSeconds: seconds, phase: .running)
        timerChanged()
    }

    func pauseOrResume() {
        guard var value = timer else { return }
        let kind: FWBWatchCommand.Kind
        if value.phase == .running { value.pause(at: Date()); kind = .pauseRest }
        else if value.phase == .paused { value.resume(at: Date()); kind = .resumeRest }
        else { return }
        timer = value
        timerChanged()
        if value.phase != .complete { queueTimer(kind) }
    }

    func restartTimer() {
        guard var value = timer else { return }
        value.restart(at: Date())
        timer = value
        timerChanged()
        queueTimer(.restartRest)
    }

    func stopTimer() {
        guard var value = timer else { return }
        value.phase = .idle
        value.deadline = nil
        value.updatedAt = Date()
        timer = value
        timerChanged()
        queueTimer(.stopRest)
    }

    func setAlertsEnabled(_ enabled: Bool) async {
        do {
            if enabled {
                let allowed = try await center.requestAuthorization(options: [.alert, .sound])
                alertsEnabled = allowed
                if !allowed { message = "Allow GRUNTR notifications in Watch Settings for background rest alerts." }
            } else { alertsEnabled = false }
        } catch { alertsEnabled = false; message = "Couldn’t enable timer alerts. Try again in Watch Settings." }
        defaults.set(alertsEnabled, forKey: "fwb.watch.alerts")
        scheduleAlert()
    }

    private func queueTimer(_ kind: FWBWatchCommand.Kind) {
        guard let timer, let accountID = timer.accountID, let sessionID = timer.sessionID else { return }
        queue(.init(kind: kind, accountID: accountID, sessionID: sessionID,
                    connectionID: context.connectionID, baseRestID: context.rest?.id ?? timer.id, rest: timer))
    }

    @discardableResult
    private func queue(_ command: FWBWatchCommand) -> Bool {
        guard !isAudit else { return false }
        var commands = pending
        // Keep the newest timer control; set commands remain independently durable.
        if command.kind.isTimerControl {
            commands.removeAll { $0.kind.isTimerControl && $0.sessionID == command.sessionID }
        }
        guard commands.count < 128 else {
            message = "Open GRUNTR on iPhone to finish syncing your workout."
            return false
        }
        commands.append(command)
        guard savePhoneCommands(commands) else {
            message = "Couldn’t save on this Watch. Free up storage and try again."
            return false
        }
        sendPending()
        return true
    }

    @discardableResult
    private func savePhoneCommands(_ commands: [FWBWatchCommand]) -> Bool {
        var next = workoutJournal
        next.phoneCommands = commands
        guard saveJournal(next, showFailure: false) else { return false }
        pending = commands
        defaults.removeObject(forKey: "fwb.watch.pending")
        return true
    }

    private func sendPending() {
        guard let session, session.activationState == .activated, !isAudit else { return }
        let matchingCommands = pending.filter { $0.accountID == context.accountID && $0.connectionID == context.connectionID }
        for command in FWBWatchCommand.deliverable(from: matchingCommands) {
            guard let data = FWBWatchWire.encode(command) else { continue }
            let message = [FWBWatchWire.commandKey: data]
            let alreadyTransferred = session.outstandingUserInfoTransfers.contains {
                FWBWatchWire.decode(FWBWatchCommand.self, from: $0.userInfo[FWBWatchWire.commandKey])?.id == command.id
            }
            if !alreadyTransferred { session.transferUserInfo(message) }
            if session.isReachable {
                session.sendMessage(message, replyHandler: { reply in
                    Task { @MainActor in self.receive(reply) }
                }, errorHandler: { _ in })
            }
        }
    }

    private func sendPendingWorkouts() {
        guard !isAudit, let session, session.activationState == .activated,
              session.isCompanionAppInstalled, let accountID = context.accountID else { return }
        let waiting = workoutJournal.completed.lazy.filter {
            $0.status == .pending && $0.workout.accountID == accountID
        }.prefix(8)
        for record in waiting {
            let workout = record.workout
            guard let data = FWBWatchWire.encode(workout) else { continue }
            let message = [FWBWatchWire.finishedWorkoutKey: data]
            let alreadyTransferred = session.outstandingUserInfoTransfers.contains {
                FWBWatchWire.decode(FWBWatchLocalWorkout.self, from: $0.userInfo[FWBWatchWire.finishedWorkoutKey])?.id == workout.id
            }
            let now = Date()
            guard now.timeIntervalSince(lastWorkoutAttempt[workout.id] ?? .distantPast) >= 10 else { continue }
            lastWorkoutAttempt[workout.id] = now
            if !alreadyTransferred { session.transferUserInfo(message) }
            if session.isReachable {
                session.sendMessage(message, replyHandler: { reply in
                    Task { @MainActor in self.receive(reply) }
                }, errorHandler: { _ in })
            }
        }
    }

    private func sendPendingHandoffs() {
        guard !isAudit, let session, session.activationState == .activated,
              session.isCompanionAppInstalled, let accountID = context.accountID,
              context.supportsActiveWorkoutHandoff == true else { return }
        for handoff in workoutJournal.activeWorkoutHandoffs ?? [] where handoff.workout.accountID == accountID {
            let id = handoff.workout.id
            let now = Date()
            guard now.timeIntervalSince(lastHandoffAttempt[id] ?? .distantPast) >= 10,
                  let data = FWBWatchWire.encode(handoff) else { continue }
            lastHandoffAttempt[id] = now
            let message = [FWBWatchWire.activeWorkoutHandoffKey: data]
            let alreadyTransferred = session.outstandingUserInfoTransfers.contains {
                let offer = FWBWatchWire.decode(
                    FWBWatchActiveWorkoutHandoff.self, from: $0.userInfo[FWBWatchWire.activeWorkoutHandoffKey]
                )
                return offer?.workout.id == id && offer?.requestedAt == handoff.requestedAt
            }
            if !alreadyTransferred { session.transferUserInfo(message) }
            if session.isReachable {
                session.sendMessage(message, replyHandler: { reply in
                    Task { @MainActor in self.receive(reply) }
                }, errorHandler: { _ in })
            }
        }
    }

    private func applyActiveHandoffReceipt(_ receipt: FWBWatchFinishedWorkoutReceipt) {
        guard receipt.outcome.status != .deferred,
              let handoff = workoutJournal.activeWorkoutHandoffs?.first(where: {
                  $0.workout.id == receipt.workoutID && $0.workout.accountID == receipt.accountID
                      && $0.requestedAt == receipt.requestedAt
              }) else { return }
        var next = workoutJournal
        next.activeWorkoutHandoffs?.removeAll {
            $0.workout.id == handoff.workout.id && $0.requestedAt == handoff.requestedAt
        }
        let accepted = receipt.outcome.status == .accepted
        if accepted { next.drafts.removeAll { $0.id == handoff.workout.id } }
        guard saveJournal(next, showFailure: false) else { return }
        lastHandoffAttempt.removeValue(forKey: handoff.workout.id)
        if receipt.accountID == context.accountID {
            localWorkoutMessage = accepted
                ? "Workout moved to iPhone. Open GRUNTR to resume."
                : receipt.outcome.message ?? "The workout stayed on your Watch."
        }
    }

    private func applyFinishedWorkoutReceipt(_ receipt: FWBWatchFinishedWorkoutReceipt) {
        guard receipt.outcome.status != .deferred,
              let index = workoutJournal.completed.firstIndex(where: {
                  $0.workout.id == receipt.workoutID && $0.workout.accountID == receipt.accountID && $0.status == .pending
              }) else { return }
        var next = workoutJournal
        let accepted = receipt.outcome.status == .accepted
        next.completed[index].status = accepted ? .synced : .needsReview
        let accountRecords = next.completed.filter { $0.workout.accountID == receipt.accountID && $0.status == .synced }
        let oldIDs = Set(accountRecords.dropLast(30).map { $0.workout.id })
        next.completed.removeAll { oldIDs.contains($0.workout.id) }
        guard saveJournal(next, showFailure: false) else { return }
        lastWorkoutAttempt.removeValue(forKey: receipt.workoutID)
        if receipt.accountID == context.accountID {
            localWorkoutMessage = accepted ? "Workout sent to iPhone." : "Workout kept on this Watch. It couldn’t sync."
        }
        sendPendingWorkouts()
    }

    private func receiveLibrary(_ data: Any?, context incoming: FWBWatchContext?) {
        guard let incoming, let owner = incoming.accountID,
              incoming.updatedAt >= libraryUpdatedAt,
              (incoming.accountID == context.accountID || incoming.updatedAt >= context.updatedAt),
              let data = data as? Data,
              let library = FWBWatchWire.decodeLibrary(from: data), library.accountID == owner else { return }
        if syncedLibrary != library {
            syncedLibrary = library
            if !isAudit { defaults.set(data, forKey: libraryCacheKey) }
        }
        libraryUpdatedAt = incoming.updatedAt
        if !isAudit { defaults.set(libraryUpdatedAt, forKey: libraryDateCacheKey) }
    }

    private func receive(_ message: [String: Any]) {
        if let receipt = FWBWatchWire.decode(FWBWatchFinishedWorkoutReceipt.self, from: message[FWBWatchWire.activeWorkoutHandoffReceiptKey]) {
            applyActiveHandoffReceipt(receipt)
        }
        if let receipt = FWBWatchWire.decode(FWBWatchFinishedWorkoutReceipt.self, from: message[FWBWatchWire.finishedWorkoutReceiptKey]) {
            applyFinishedWorkoutReceipt(receipt)
        }
        if let receipt = FWBWatchWire.decode(FWBWatchReceipt.self, from: message[FWBWatchWire.receiptKey]) {
            apply(receipt)
        }
        let incoming = FWBWatchWire.decode(FWBWatchContext.self, from: message[FWBWatchWire.contextKey])
        receiveLibrary(message[FWBWatchWire.libraryKey], context: incoming)
        guard let next = incoming, next.updatedAt >= context.updatedAt else { return }
        let accountChanged = next.accountID != context.accountID || next.connectionID != context.connectionID
        let previousSession = context.activeSessionID ?? context.workout?.sessionID
        let nextSession = next.activeSessionID ?? next.workout?.sessionID
        if accountChanged || previousSession != nextSession { acknowledgedSetIDs.removeAll() }
        if accountChanged {
            session?.outstandingUserInfoTransfers.forEach { $0.cancel() }
            if !pending.isEmpty && !savePhoneCommands([]) { pending.removeAll() }
            timer = nil
            completedAlertIDs = []
            WatchHeartRateStore.shared.stop()
        }
        context = next
        if syncedLibrary?.accountID != next.accountID {
            syncedLibrary = nil
            libraryUpdatedAt = .distantPast
            if !isAudit {
                defaults.removeObject(forKey: libraryCacheKey)
                defaults.removeObject(forKey: libraryDateCacheKey)
            }
        }
        for receipt in next.receipts { apply(receipt) }
        if var remote = next.rest {
            if remote.phase == .complete, let local = timer, local.id == remote.id {
                // The phone clears its deadline on completion. Keep the Watch
                // deadline so its already-scheduled background alert can fire.
                remote.deadline = local.deadline
                if local.phase == .running {
                    if local.remainingSeconds(at: Date()) > 0 { remote.phase = .running }
                    else { completeAlert(id: local.id, allowHaptic: isForeground) }
                }
            }
            // A newer local pause/resume must not be overwritten by an old context.
            if timer == nil || remote.updatedAt >= timer!.updatedAt || accountChanged {
                timer = remote
                timerChanged()
            }
        }
        if accountChanged { timerChanged() }
        if next.accountID == nil { self.message = "Set up GRUNTR on iPhone to sync workouts." }
        else if next.activeSessionID == nil && next.workout == nil && pending.isEmpty {
            self.message = "No iPhone workout in progress."
        }
        persist()
        sendPending()
        sendPendingWorkouts()
        sendPendingHandoffs()
    }

    private func apply(_ receipt: FWBWatchReceipt) {
        guard pending.contains(where: { $0.id == receipt.commandID }) else { return }
        if receipt.outcome.status != .deferred {
            let command = pending.first { $0.id == receipt.commandID }
            guard savePhoneCommands(pending.filter { $0.id != receipt.commandID }) else { return }
            if receipt.outcome.status == .accepted && command?.kind == .completeSet {
                if let command, let setID = command.setID,
                   command.sessionID == (context.activeSessionID ?? context.workout?.sessionID) {
                    acknowledgedSetIDs.insert(setID)
                }
                message = "Set saved on iPhone."
            }
            else if receipt.outcome.status == .accepted && command?.kind == .finishWorkout {
                message = "Workout finished on iPhone."
                localWorkoutMessage = message
                if context.activeSessionID == command?.sessionID {
                    context.activeSessionID = nil
                    context.activeWorkoutTitle = nil
                    context.workout = nil
                }
            }
            else if let text = receipt.outcome.message { message = text }
            if receipt.outcome.status == .rejected && command?.kind.isTimerControl == true {
                timer = context.rest
                timerChanged()
            }
        } else if let command = pending.first(where: { $0.id == receipt.commandID }), !command.kind.isTimerControl {
            message = "Saved on Apple Watch. Sync will resume when your iPhone is available."
        } else if let text = receipt.outcome.message { message = text }
        persist()
        if receipt.outcome.status != .deferred { sendPending() }
    }

    private func persist() {
        guard !isAudit else { return }
        defaults.set(FWBWatchWire.encode(context), forKey: "fwb.watch.context")
        defaults.set(FWBWatchWire.encode(timer), forKey: "fwb.watch.timer")
        defaults.set(Array(acknowledgedSetIDs), forKey: "fwb.watch.acknowledgedSets")
        defaults.set(FWBWatchWire.encode(completedAlertIDs), forKey: "fwb.watch.completedAlerts")
    }

    private func timerChanged() {
        tick(allowHaptic: false)
        persist()
        scheduleAlert()
    }

    private func tick(allowHaptic: Bool) {
        remainingSeconds = timer?.remainingSeconds(at: Date()) ?? 0
        guard var value = timer, value.phase == .running, remainingSeconds == 0 else { return }
        value.phase = .complete
        timer = value
        completeAlert(id: value.id, allowHaptic: allowHaptic && isForeground)
        persist()
    }

    private func completeAlert(id: UUID, allowHaptic: Bool) {
        guard !completedAlertIDs.contains(id) else { return }
        completedAlertIDs.append(id)
        completedAlertIDs = Array(completedAlertIDs.suffix(64))
        // In the foreground, use a single wrist tap rather than a notification
        // plus a tap. In the background, the OS owns notification delivery.
        if allowHaptic {
            center.removePendingNotificationRequests(withIdentifiers: [notificationID])
            if hapticsEnabled { WKInterfaceDevice.current().play(.notification) }
        }
        persist()
    }

    private func acknowledgeAlert(_ value: FWBWatchRestSnapshot, scheduled: Bool) {
        guard let accountID = value.accountID, let deadline = value.deadline,
              let session, session.activationState == .activated, !isAudit else { return }
        let message: [String: Any] = ["fwb.watchAlertID": value.id.uuidString,
            "accountID": accountID, "deadline": deadline.timeIntervalSince1970,
            "updatedAt": value.updatedAt.timeIntervalSince1970, "scheduled": scheduled]
        session.transferUserInfo(message)
        if session.isReachable { session.sendMessage(message, replyHandler: nil, errorHandler: { _ in }) }
    }

    private func scheduleAlert() {
        // A completion context from iPhone can precede OS delivery by a fraction
        // of a second. Leave the existing Watch alert to the OS in background.
        if timer?.phase == .complete, timer?.id == scheduledTimerID, !isForeground { return }
        notificationGeneration += 1
        let generation = notificationGeneration
        let preceding = notificationTask
        let requested = timer
        center.removePendingNotificationRequests(withIdentifiers: [notificationID])
        notificationTask = Task { [weak self] in
            await preceding?.value
            guard let self, self.notificationGeneration == generation else { return }
            self.center.removePendingNotificationRequests(withIdentifiers: [self.notificationID])
            guard let value = requested, value.phase == .running, let deadline = value.deadline,
                  deadline > Date(), self.alertsEnabled, !self.isAudit else {
                if let value = requested { self.acknowledgeAlert(value, scheduled: false) }
                return
            }
            let settings = await self.center.notificationSettings()
            guard self.notificationGeneration == generation,
                  settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                self.acknowledgeAlert(value, scheduled: false)
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "Rest complete"
            content.body = "Your next set of \(value.exerciseName) is ready."
            content.sound = .default
            content.userInfo = ["timerID": value.id.uuidString]
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, deadline.timeIntervalSinceNow), repeats: false)
            do {
                try await self.center.add(.init(identifier: self.notificationID, content: content, trigger: trigger))
                guard self.notificationGeneration == generation else {
                    self.center.removePendingNotificationRequests(withIdentifiers: [self.notificationID]); return
                }
                self.scheduledTimerID = value.id
                self.acknowledgeAlert(value, scheduled: true)
            } catch {
                self.message = "Timer running. Its background alert couldn’t be scheduled."
                self.acknowledgeAlert(value, scheduled: false)
            }
        }
    }
}

extension FWBWatchStore: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            self.isReachable = session.isReachable
            self.receive(session.receivedApplicationContext)
            self.sendPending()
            self.sendPendingWorkouts()
            self.sendPendingHandoffs()
            self.scheduleAlert()
        }
    }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.isReachable = session.isReachable; self.reconnect() }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in self.receive(applicationContext) }
    }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in self.receive(message) }
    }
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor in self.receive(userInfo) }
    }
}

extension FWBWatchStore: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        Task { @MainActor in
            if let rawID = notification.request.content.userInfo["timerID"] as? String,
               let id = UUID(uuidString: rawID), id == self.timer?.id {
                self.completeAlert(id: id, allowHaptic: self.isForeground)
                self.tick(allowHaptic: false)
            }
            completionHandler([])
        }
    }
}
