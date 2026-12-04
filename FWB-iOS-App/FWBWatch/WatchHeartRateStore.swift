import Foundation
import HealthKit

/// Live display only. The iPhone remains the sole writer of the completed FWB
/// workout, avoiding duplicate workout records and Activity ring contributions.
@MainActor
final class WatchHeartRateStore: NSObject, ObservableObject {
    static let shared = WatchHeartRateStore()
    @Published private(set) var isRunning = false
    @Published private(set) var isWorking = false
    @Published private(set) var heartRate: Double?
    @Published private(set) var message = "Optional: measure heart rate during your workout."
    private let healthStore = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?

    func start() async {
        guard !isWorking, !isRunning, !WatchHIITHealthWorkout.shared.isRecording,
              HKHealthStore.isHealthDataAvailable() else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let heartRateType = HKQuantityType.quantityType(forIdentifier: .heartRate)!
            try await healthStore.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [heartRateType])
            guard healthStore.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else {
                message = "Allow workout access in Apple Health to measure heart rate."
                return
            }
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .traditionalStrengthTraining
            configuration.locationType = .indoor
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            session.delegate = self
            builder.delegate = self
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: configuration)
            self.session = session
            self.builder = builder
            let startDate = Date()
            session.startActivity(with: startDate)
            try await builder.beginCollection(at: startDate)
            isRunning = true
            message = "Measuring… keep your Watch snug on your wrist."
        } catch {
            session?.end()
            builder?.discardWorkout()
            session = nil
            builder = nil
            message = "Couldn’t start heart rate. Check Health permissions and try again."
        }
    }

    func recoverActiveSession() {
        guard session == nil else { return }
        healthStore.recoverActiveWorkoutSession { [weak self] session, _ in
            Task { @MainActor in
                guard let self, let session, self.session == nil,
                      session.workoutConfiguration.activityType == .traditionalStrengthTraining else { return }
                self.session = session
                self.builder = session.associatedWorkoutBuilder()
                session.delegate = self
                self.builder?.delegate = self
                self.isRunning = session.state == .running || session.state == .paused
                self.message = "Heart-rate session recovered."
            }
        }
    }

    func stop() {
        guard let session, let builder else { return }
        if session.state != .ended { session.end() }
        self.session = nil
        self.builder = nil
        isRunning = false
        heartRate = nil
        message = "Heart-rate tracking stopped. Finish and save your workout in GRUNTR on iPhone."
        builder.endCollection(withEnd: Date()) { _, _ in builder.discardWorkout() }
    }
}

extension WatchHeartRateStore: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
        guard toState == .ended else { return }
        Task { @MainActor in
            guard self.session === workoutSession else { return }
            self.stop()
        }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            guard self.session === workoutSession else { return }
            self.stop()
            self.message = "Heart-rate tracking stopped unexpectedly. You can start it again."
        }
    }
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let type = HKQuantityType.quantityType(forIdentifier: .heartRate)!
        guard collectedTypes.contains(type), let quantity = workoutBuilder.statistics(for: type)?.mostRecentQuantity() else { return }
        let bpm = quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        Task { @MainActor in
            guard self.builder === workoutBuilder else { return }
            self.heartRate = bpm
            self.message = "Live heart rate"
        }
    }
}
