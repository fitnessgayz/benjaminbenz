import Foundation
import HealthKit

/// GRUNTR's timer remains authoritative. This optional Apple Watch session
/// records the live workout and the active energy measured by HealthKit.
@MainActor
final class WatchHIITHealthWorkout: NSObject {
    static let shared = WatchHIITHealthWorkout()

    struct SavedWorkout: Equatable {
        let workoutID: UUID
        let activeCalories: Int?
    }

    private struct Recording {
        let id: UUID
        let session: HKWorkoutSession
        let builder: HKLiveWorkoutBuilder
    }

    private struct RecoveryMarker: Codable {
        let id: UUID
        let start: Date
    }

    private let healthStore = HKHealthStore()
    private let defaults = UserDefaults.standard
    private let recoveryKey = "fwb.watch.hiit.healthRecording.v1"
    private let activeEnergy = HKQuantityType(.activeEnergyBurned)
    private let isAudit = ProcessInfo.processInfo.arguments.contains("--watch-audit")
    private var recording: Recording?
    private var opening: (id: UUID, task: Task<Bool, Never>)?
    private var finishing: (id: UUID, task: Task<SavedWorkout?, Never>)?
    private var desiredPause: (id: UUID, paused: Bool)?
    private var stopContinuation: CheckedContinuation<Date?, Never>?
    private var stopTimeout: Task<Void, Never>?

    var isRecording: Bool { opening != nil || recording != nil }

    var workoutWritingAuthorized: Bool {
        !isAudit && HKHealthStore.isHealthDataAvailable() &&
            healthStore.authorizationStatus(for: .workoutType()) == .sharingAuthorized
    }

    func requestAuthorization() async -> Bool {
        guard !isAudit, HKHealthStore.isHealthDataAvailable() else { return false }
        do {
            try await healthStore.requestAuthorization(toShare: [.workoutType()], read: [.workoutType(), activeEnergy])
            return workoutWritingAuthorized
        } catch {
            return false
        }
    }

    @discardableResult
    func start(sessionID: UUID, startedAt: Date) async -> Bool {
        await open(sessionID: sessionID, beganNow: startedAt)
    }

    @discardableResult
    func recover(sessionID: UUID) async -> Bool {
        await open(sessionID: sessionID, beganNow: nil)
    }

    func pause(sessionID: UUID) {
        setPause(true, sessionID: sessionID)
    }

    func resume(sessionID: UUID) {
        setPause(false, sessionID: sessionID)
    }

    func finish(_ summary: FWBHIITSummary) async -> SavedWorkout? {
        guard summary.isValid, workoutWritingAuthorized else {
            discard(sessionID: summary.id)
            return nil
        }
        if let finishing {
            return finishing.id == summary.id ? await finishing.task.value : nil
        }
        let task = Task { await finishRecording(summary) }
        finishing = (summary.id, task)
        let saved = await task.value
        finishing = nil
        return saved
    }

    func discard(sessionID: UUID) {
        guard finishing?.id != sessionID else { return }
        if opening?.id == sessionID { opening?.task.cancel() }
        if let recording, recording.id == sessionID {
            release(recording, discard: true)
        }
    }

    private func open(sessionID: UUID, beganNow: Date?) async -> Bool {
        if let opening { return opening.id == sessionID ? await opening.task.value : false }
        if let recording { return recording.id == sessionID }
        guard workoutWritingAuthorized, finishing == nil || finishing?.id == sessionID,
              !WatchHeartRateStore.shared.isRunning, !WatchHeartRateStore.shared.isWorking else { return false }
        let task = Task { await attachOrBegin(sessionID: sessionID, beganNow: beganNow) }
        opening = (sessionID, task)
        let opened = await task.value
        opening = nil
        if !opened, desiredPause?.id == sessionID { desiredPause = nil }
        return opened
    }

    private func attachOrBegin(sessionID: UUID, beganNow: Date?) async -> Bool {
        if let session = await recoveredHealthSession() {
            guard !Task.isCancelled, session.type == .primary,
                  session.workoutConfiguration.activityType == .highIntensityIntervalTraining,
                  session.state == .running || session.state == .paused || session.state == .stopped else { return false }
            let builder = session.associatedWorkoutBuilder()
            let existingID = builder.metadata[HKMetadataKeySyncIdentifier] as? String
            guard existingID == syncIdentifier(for: sessionID) ||
                    (existingID == nil && recoveryMatches(sessionID: sessionID, builder: builder)) else { return false }
            let value = attach(sessionID: sessionID, session: session, builder: builder)
            do {
                if existingID == nil { try await builder.addMetadata(metadata(for: sessionID)) }
                return !Task.isCancelled && recording?.session === session
            } catch {
                release(value, discard: true)
                return false
            }
        }

        let now = Date()
        // A resumed GRUNTR timer can recover a matching live workout, but must
        // never start a new Apple workout for an interval that has already passed.
        guard !Task.isCancelled, let beganNow, (0...10).contains(now.timeIntervalSince(beganNow)) else { return false }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .highIntensityIntervalTraining
        configuration.locationType = .unknown
        guard let session = try? HKWorkoutSession(healthStore: healthStore, configuration: configuration) else { return false }
        let builder = session.associatedWorkoutBuilder()
        let value = attach(sessionID: sessionID, session: session, builder: builder)
        if let marker = try? JSONEncoder().encode(RecoveryMarker(id: sessionID, start: now)) {
            defaults.set(marker, forKey: recoveryKey)
        }
        session.startActivity(with: now)
        do {
            try await builder.beginCollection(at: now)
            guard !Task.isCancelled, recording?.session === session else {
                release(value, discard: true)
                return false
            }
            try await builder.addMetadata(metadata(for: sessionID))
            guard !Task.isCancelled, recording?.session === session else {
                release(value, discard: true)
                return false
            }
            return true
        } catch {
            release(value, discard: true)
            return false
        }
    }

    private func attach(sessionID: UUID, session: HKWorkoutSession, builder: HKLiveWorkoutBuilder) -> Recording {
        let source = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: session.workoutConfiguration)
        for type in source.typesToCollect where type != activeEnergy {
            source.disableCollection(for: type)
        }
        source.enableCollection(for: activeEnergy, predicate: nil)
        builder.dataSource = source
        session.delegate = self
        builder.delegate = self
        let value = Recording(id: sessionID, session: session, builder: builder)
        recording = value
        applyPause(to: value)
        return value
    }

    private func setPause(_ paused: Bool, sessionID: UUID) {
        guard finishing?.id != sessionID, recording?.id == sessionID || opening?.id == sessionID else { return }
        desiredPause = (sessionID, paused)
        if let recording { applyPause(to: recording) }
    }

    private func applyPause(to value: Recording) {
        guard let desiredPause, desiredPause.id == value.id, finishing?.id != value.id else { return }
        if desiredPause.paused, value.session.state == .running { value.session.pause() }
        if !desiredPause.paused, value.session.state == .paused { value.session.resume() }
    }

    private func finishRecording(_ summary: FWBHIITSummary) async -> SavedWorkout? {
        if let opening, opening.id == summary.id { _ = await opening.task.value }
        if let saved = await previouslySavedWorkout(for: summary.id) {
            if let recording, recording.id == summary.id { release(recording, discard: true) }
            return saved
        }
        if recording == nil { _ = await recover(sessionID: summary.id) }
        guard let value = recording, value.id == summary.id else { return nil }
        guard let start = value.builder.startDate, summary.endedAt > start,
              let stoppedAt = await stop(value, at: summary.endedAt), stoppedAt > start,
              recording?.session === value.session else {
            release(value, discard: true)
            return nil
        }
        do {
            if value.builder.endDate == nil {
                try await value.builder.endCollection(at: min(stoppedAt, summary.endedAt))
            }
            if summary.plan.workoutType != .generalHIIT {
                try? await value.builder.addMetadata([
                    "com.benjaminbenz.fwb.workoutTitle": summary.plan.workoutType.workoutTitle
                ])
            }
            let workout = try await value.builder.finishWorkout()
            release(value, discard: false)
            if let workout { return savedResult(for: workout) }
            return await previouslySavedWorkout(for: summary.id)
        } catch {
            release(value, discard: true)
            return await previouslySavedWorkout(for: summary.id)
        }
    }

    private func stop(_ value: Recording, at date: Date) async -> Date? {
        if value.session.state == .stopped { return value.session.endDate ?? date }
        guard value.session.state == .running || value.session.state == .paused else { return nil }
        return await withCheckedContinuation { continuation in
            stopContinuation = continuation
            stopTimeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, let self, self.recording?.session === value.session else { return }
                resolveStop(value.session.state == .stopped ? (value.session.endDate ?? date) : nil)
            }
            value.session.stopActivity(with: date)
        }
    }

    private func resolveStop(_ date: Date?) {
        stopTimeout?.cancel()
        stopTimeout = nil
        stopContinuation?.resume(returning: date)
        stopContinuation = nil
    }

    private func release(_ value: Recording, discard: Bool) {
        guard recording?.session === value.session else { return }
        resolveStop(nil)
        recording = nil
        if desiredPause?.id == value.id { desiredPause = nil }
        value.session.delegate = nil
        value.builder.delegate = nil
        if discard { value.builder.discardWorkout() }
        if value.session.state != .ended { value.session.end() }
        if recoveryMarker?.id == value.id { defaults.removeObject(forKey: recoveryKey) }
    }

    private func recoveredHealthSession() async -> HKWorkoutSession? {
        await withCheckedContinuation { continuation in
            healthStore.recoverActiveWorkoutSession { session, _ in continuation.resume(returning: session) }
        }
    }

    private var recoveryMarker: RecoveryMarker? {
        defaults.data(forKey: recoveryKey).flatMap { try? JSONDecoder().decode(RecoveryMarker.self, from: $0) }
    }

    private func recoveryMatches(sessionID: UUID, builder: HKLiveWorkoutBuilder) -> Bool {
        guard let marker = recoveryMarker, marker.id == sessionID, let start = builder.startDate else { return false }
        return abs(start.timeIntervalSince(marker.start)) < 1
    }

    private func previouslySavedWorkout(for sessionID: UUID) async -> SavedWorkout? {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: .default()),
            HKQuery.predicateForWorkouts(with: .highIntensityIntervalTraining),
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [syncIdentifier(for: sessionID)])
        ])
        let workout: HKWorkout? = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: .workoutType(), predicate: predicate, limit: 1, sortDescriptors: nil) {
                _, samples, _ in continuation.resume(returning: samples?.first as? HKWorkout)
            }
            healthStore.execute(query)
        }
        return workout.map(savedResult)
    }

    private func savedResult(for workout: HKWorkout) -> SavedWorkout {
        let quantity = workout.statistics(for: activeEnergy)?.sumQuantity()?.doubleValue(for: .kilocalorie())
        let calories = quantity.flatMap { $0.isFinite && $0 >= 0 ? Int(exactly: $0.rounded()) : nil }
        return SavedWorkout(workoutID: workout.uuid, activeCalories: calories)
    }

    private func syncIdentifier(for sessionID: UUID) -> String {
        "com.benjaminbenz.fwb.hiit.\(sessionID.uuidString.lowercased())"
    }

    private func metadata(for sessionID: UUID) -> [String: Any] {
        [HKMetadataKeySyncIdentifier: syncIdentifier(for: sessionID), HKMetadataKeySyncVersion: 1, HKMetadataKeyWorkoutBrandName: "GRUNTR"]
    }
}

extension WatchHIITHealthWorkout: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                   from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            guard let value = recording, value.session === workoutSession else { return }
            if toState == .stopped {
                resolveStop(date)
            } else if toState == .ended {
                release(value, discard: true)
            } else {
                applyPause(to: value)
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            if let value = recording, value.session === workoutSession { release(value, discard: true) }
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {}
}
