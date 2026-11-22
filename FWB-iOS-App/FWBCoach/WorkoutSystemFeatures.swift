import ActivityKit
import Combine
import Foundation
import UIKit
import WidgetKit

extension Notification.Name {
    static let fwbSystemRouteRequested = Notification.Name("fwb.system.route.requested")
}

@MainActor
final class FWBSystemRouter: ObservableObject {
    static let shared = FWBSystemRouter()
    @Published private(set) var pendingRoute: FWBSystemRoute?
    @Published private(set) var pendingHealthWorkout: WorkoutDetectionNotificationPayload?

    func enqueueHealthWorkout(_ payload: WorkoutDetectionNotificationPayload) {
        pendingHealthWorkout = payload
        NotificationCenter.default.post(name: .fwbSystemRouteRequested, object: nil)
    }

    func consumeHealthWorkout(accountID: UUID) -> WorkoutDetectionNotificationPayload? {
        defer { pendingHealthWorkout = nil }
        guard pendingHealthWorkout?.accountID == accountID else { return nil }
        return pendingHealthWorkout
    }

    func enqueue(_ route: FWBSystemRoute) {
        if case .startRestTimer(let seconds) = route, !(1...3_600).contains(seconds) { return }
        pendingRoute = route
        NotificationCenter.default.post(name: .fwbSystemRouteRequested, object: nil)
    }

    @discardableResult
    func receive(url: URL) -> Bool {
        guard let route = FWBSystemRoute.parse(url) else { return false }
        enqueue(route)
        return true
    }

    func consumePendingRoute() -> FWBSystemRoute? {
        defer { pendingRoute = nil }
        return pendingRoute
    }

    func clear(preservingHealthWorkout: Bool = false) {
        pendingRoute = nil
        if !preservingHealthWorkout { pendingHealthWorkout = nil }
    }
}

@MainActor
final class WorkoutSystemFeatures: ObservableObject {
    static let shared = WorkoutSystemFeatures()
    @Published private(set) var liveActivityMessage = ""
    @Published var showExerciseOnLockScreen: Bool {
        didSet {
            UserDefaults.standard.set(showExerciseOnLockScreen, forKey: Self.exerciseVisibleKey)
            if var state = latestTimerState {
                state.exerciseName = showExerciseOnLockScreen ? latestExerciseName : nil
                latestTimerState = state
                enqueueActivityUpdate(state)
            }
        }
    }
    @Published var liveActivitiesEnabled: Bool {
        didSet {
            UserDefaults.standard.set(liveActivitiesEnabled, forKey: Self.liveEnabledKey)
            if let latestTimerState { enqueueActivityUpdate(latestTimerState) }
            else if !liveActivitiesEnabled { endRestTimer() }
            publishWorkoutActivity()
        }
    }
    @Published var workoutActivityEnabled = UserDefaults.standard.bool(forKey: "fwb.workout.liveActivity.enabled") {
        didSet {
            UserDefaults.standard.set(workoutActivityEnabled, forKey: "fwb.workout.liveActivity.enabled")
            publishWorkoutActivity()
            if let latestTimerState { enqueueActivityUpdate(latestTimerState) }
        }
    }
    @Published var showWorkoutActivityDetails = UserDefaults.standard.bool(forKey: "fwb.workout.liveActivity.details") {
        didSet {
            UserDefaults.standard.set(showWorkoutActivityDetails, forKey: "fwb.workout.liveActivity.details")
            publishWorkoutActivity()
        }
    }
    @Published var widgetEnabled: Bool {
        didSet {
            sharedDefaults?.set(widgetEnabled, forKey: FWBSystemConstants.widgetEnabledKey)
            writeWidgetSnapshot()
        }
    }

    private static let liveEnabledKey = "fwb.rest.liveActivities.enabled"
    private static let exerciseVisibleKey = "fwb.rest.liveActivities.exerciseVisible"
    private let sharedDefaults: UserDefaults?
    private var latestWorkout: FWBWidgetWorkoutSnapshot?
    private var latestTimerState: FWBRestActivityAttributes.ContentState?
    private var latestExerciseName: String?
    private var activityTask: Task<Void, Never>?
    private var activityGeneration = 0
    private var workoutActivitySession: UUID?
    private var workoutSetSummary: FWBWorkoutLogActivityAttributes.SetSummary?
    private var workoutRestSession: UUID?
    private var workoutActivityTask: Task<Void, Never>?
    private var workoutActivityRevision = 0

    func updateWorkoutActivity(sessionID: UUID, set: FWBWorkoutLogActivityAttributes.SetSummary?) {
        workoutActivitySession = sessionID
        workoutSetSummary = set
        publishWorkoutActivity()
        if workoutActivityEnabled, let latestTimerState { enqueueActivityUpdate(latestTimerState) }
    }

    func endWorkoutActivity(sessionID: UUID? = nil) {
        if let sessionID, workoutActivitySession != sessionID { return }
        workoutActivitySession = nil
        workoutSetSummary = nil
        publishWorkoutActivity()
    }

    private func publishWorkoutActivity() {
        workoutActivityRevision += 1
        let revision = workoutActivityRevision
        let previous = workoutActivityTask
        workoutActivityTask = Task { @MainActor in
            await previous?.value
            guard revision == self.workoutActivityRevision else { return }
            let activities = Activity<FWBWorkoutLogActivityAttributes>.activities
            guard self.workoutActivityEnabled, ActivityAuthorizationInfo().areActivitiesEnabled,
                  let id = self.workoutActivitySession else {
                for activity in activities { await activity.end(nil, dismissalPolicy: .immediate) }
                return
            }
            let matching = activities.first {
                $0.attributes.sessionID == id && ($0.activityState == .active || $0.activityState == .stale)
            }
            for activity in activities where activity.id != matching?.id {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            let timer = self.liveActivitiesEnabled && self.workoutRestSession == id ? self.latestTimerState : nil
            let state = FWBWorkoutLogActivityAttributes.ContentState(
                set: self.showWorkoutActivityDetails ? self.workoutSetSummary : nil,
                restingUntil: timer?.phase == .running && timer?.hasExpired == false ? timer?.deadline : nil,
                pausedRestSeconds: timer?.phase == .paused ? timer?.pausedRemaining : nil
            )
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(1_800))
            guard revision == self.workoutActivityRevision else { return }
            if let matching {
                if matching.content.state != state || matching.activityState == .stale { await matching.update(content) }
            } else if UIApplication.shared.applicationState == .active {
                if (try? Activity.request(attributes: FWBWorkoutLogActivityAttributes(sessionID: id),
                                          content: content, pushType: nil)) != nil,
                   let latestTimerState = self.latestTimerState {
                    self.enqueueActivityUpdate(latestTimerState)
                }
            }
        }
    }

    init(sharedDefaults: UserDefaults? = UserDefaults(suiteName: FWBSystemConstants.appGroup)) {
        self.sharedDefaults = sharedDefaults
        liveActivitiesEnabled = UserDefaults.standard.object(forKey: Self.liveEnabledKey) as? Bool ?? true
        showExerciseOnLockScreen = UserDefaults.standard.bool(forKey: Self.exerciseVisibleKey)
        widgetEnabled = sharedDefaults?.bool(forKey: FWBSystemConstants.widgetEnabledKey) ?? false
    }

    /// Called on start, pause, resume, adjustment, and completion — never every tick.
    /// Exercise names stay off the Lock Screen unless explicitly enabled.
    func updateRestTimer(deadline: Date?, pausedRemaining: Int?, phase: FWBRestActivityPhase,
                         exerciseName: String, workoutSessionID: UUID? = nil) {
        workoutRestSession = workoutSessionID
        let trimmed = exerciseName.trimmingCharacters(in: .whitespacesAndNewlines)
        latestExerciseName = trimmed.isEmpty ? nil : String(trimmed.prefix(100))
        let state = FWBRestActivityAttributes.ContentState(
            phase: phase, deadline: deadline, pausedRemaining: max(0, pausedRemaining ?? 0), updatedAt: Date(),
            exerciseName: showExerciseOnLockScreen ? latestExerciseName : nil
        )
        latestTimerState = state
        enqueueActivityUpdate(state)
        if workoutActivitySession != nil { publishWorkoutActivity() }
    }

    func endRestTimer() {
        let state = FWBRestActivityAttributes.ContentState(phase: .idle, deadline: nil, pausedRemaining: 0, updatedAt: Date())
        latestTimerState = nil
        enqueueActivityUpdate(state)
    }

    func restoreActivities() {
        publishWorkoutActivity()
        let previous = activityTask
        activityTask = Task { @MainActor in
            await previous?.value
            for activity in Activity<FWBRestActivityAttributes>.activities {
                let state = activity.content.state
                if !self.liveActivitiesEnabled || state.hasExpired || state.phase == .idle || state.phase == .complete
                    || Date().timeIntervalSince(state.updatedAt) >= 28_800 {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
            }
        }
    }

    func updateAssignedWorkout(title: String?, scheduledDate: Date?) {
        latestWorkout = FWBWidgetWorkoutSnapshot(title: title, scheduledDate: scheduledDate, updatedAt: Date())
        writeWidgetSnapshot()
    }

    func clearAccount(preservingHealthWorkout: Bool = false) {
        latestWorkout = nil
        widgetEnabled = false
        showExerciseOnLockScreen = false
        latestExerciseName = nil
        sharedDefaults?.removeObject(forKey: FWBSystemConstants.widgetSnapshotKey)
        FWBSystemRouter.shared.clear(preservingHealthWorkout: preservingHealthWorkout)
        endWorkoutActivity()
        workoutActivityEnabled = false
        showWorkoutActivityDetails = false
        workoutRestSession = nil
        endRestTimer()
        WidgetCenter.shared.reloadTimelines(ofKind: FWBSystemConstants.widgetKind)
    }

    private func writeWidgetSnapshot() {
        if widgetEnabled, let latestWorkout, let data = try? JSONEncoder().encode(latestWorkout) {
            sharedDefaults?.set(data, forKey: FWBSystemConstants.widgetSnapshotKey)
        } else {
            sharedDefaults?.removeObject(forKey: FWBSystemConstants.widgetSnapshotKey)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: FWBSystemConstants.widgetKind)
    }

    /// Serializing lifecycle operations prevents a slow update from resurrecting a dismissed timer.
    private func enqueueActivityUpdate(_ state: FWBRestActivityAttributes.ContentState) {
        activityGeneration += 1
        let generation = activityGeneration
        let previous = activityTask
        activityTask = Task { @MainActor in
            await previous?.value
            guard generation == self.activityGeneration else { return }
            var activities = Activity<FWBRestActivityAttributes>.activities
                .filter { $0.activityState == .active || $0.activityState == .stale }
            let restIsInWorkoutActivity = self.workoutActivityEnabled
                && self.workoutActivitySession != nil && self.workoutRestSession == self.workoutActivitySession
                && Activity<FWBWorkoutLogActivityAttributes>.activities.contains {
                    $0.attributes.sessionID == self.workoutActivitySession && $0.activityState == .active
                }
            if restIsInWorkoutActivity || !self.liveActivitiesEnabled || state.phase == .idle || state.phase == .complete || state.hasExpired {
                let final = FWBRestActivityAttributes.ContentState(phase: .complete, deadline: nil, pausedRemaining: 0, updatedAt: Date())
                for activity in activities {
                    await activity.end(ActivityContent(state: final, staleDate: nil),
                                       dismissalPolicy: state.phase == .complete ? .after(Date().addingTimeInterval(10)) : .immediate)
                }
                return
            }
            guard ActivityAuthorizationInfo().areActivitiesEnabled else {
                self.liveActivityMessage = "Live Activities are disabled in iPhone Settings."
                return
            }
            let staleDate = state.phase == .running ? state.deadline : state.updatedAt.addingTimeInterval(28_800)
            let content = ActivityContent(state: state, staleDate: staleDate)
            if let active = activities.first {
                activities.removeFirst()
                for duplicate in activities { await duplicate.end(nil, dismissalPolicy: .immediate) }
                await active.update(content)
                self.liveActivityMessage = ""
            } else if UIApplication.shared.applicationState == .active {
                do {
                    _ = try Activity.request(attributes: FWBRestActivityAttributes(sessionID: UUID()), content: content, pushType: nil)
                    self.liveActivityMessage = ""
                } catch {
                    self.liveActivityMessage = "Couldn’t show the Lock Screen timer. The timer and rest alert still work in \(FWBBrand.productName)."
                }
            }
        }
    }
}
