import Combine
import Foundation
import UserNotifications

enum WorkoutIdleReminderPolicy {
    static let idleInterval: TimeInterval = 10 * 60
    static let rescheduleInterval: TimeInterval = 15
    // A request scheduled up to 15 seconds before the last keystroke must
    // still wait a full ten minutes after that keystroke.
    static let notificationInterval = idleInterval + rescheduleInterval

    static func remaining(after lastActivity: Date, now: Date) -> TimeInterval? {
        let remaining = idleInterval - now.timeIntervalSince(lastActivity)
        return remaining > 0 ? remaining : nil
    }

    static func notificationDelay(after lastActivity: Date, now: Date) -> TimeInterval? {
        let remaining = notificationInterval - now.timeIntervalSince(lastActivity)
        return remaining > 0 ? remaining : nil
    }
}

@MainActor
protocol WorkoutIdleReminderScheduling {
    func schedule(sessionID: UUID, after delay: TimeInterval)
    func cancel(sessionID: UUID)
}

@MainActor
final class WorkoutIdleReminderNotificationScheduler: WorkoutIdleReminderScheduling {
    static let kind = "workout_idle_reminder"
    private let center: UNUserNotificationCenter
    private var revisions: [UUID: Int] = [:]

    init(center: UNUserNotificationCenter = .current()) { self.center = center }

    func schedule(sessionID: UUID, after delay: TimeInterval) {
        let revision = (revisions[sessionID] ?? 0) + 1
        revisions[sessionID] = revision
        let identifier = Self.identifier(for: sessionID)
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        Task { @MainActor in
            let status = await center.notificationSettings().authorizationStatus
            guard revisions[sessionID] == revision,
                  status == .authorized || status == .provisional || status == .ephemeral else { return }
            let content = UNMutableNotificationContent()
            content.title = "Still working out?"
            content.body = "Done with your workout? Hit Finish and Save."
            content.sound = .default
            content.userInfo = ["kind": Self.kind, "session_id": sessionID.uuidString]
            let request = UNNotificationRequest(
                identifier: identifier, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)
            )
            try? await center.add(request)
            if revisions[sessionID] != revision {
                center.removePendingNotificationRequests(withIdentifiers: [identifier])
                center.removeDeliveredNotifications(withIdentifiers: [identifier])
            }
        }
    }

    func cancel(sessionID: UUID) {
        revisions[sessionID] = (revisions[sessionID] ?? 0) + 1
        let identifier = Self.identifier(for: sessionID)
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    static func identifier(for sessionID: UUID) -> String { "workout_idle.\(sessionID.uuidString)" }
}

@MainActor
final class WorkoutIdleReminderRouter {
    static let shared = WorkoutIdleReminderRouter()
    private(set) var pendingSessionID: UUID?

    func enqueue(_ sessionID: UUID) {
        pendingSessionID = sessionID
        NotificationCenter.default.post(name: .fwbWorkoutIdleReminderShouldOpen, object: nil)
    }

    func consume() -> UUID? {
        defer { pendingSessionID = nil }
        return pendingSessionID
    }
}

extension Notification.Name {
    static let fwbWorkoutIdleReminderShouldOpen = Notification.Name("fwbWorkoutIdleReminderShouldOpen")
}

/// The complete in-progress workout, including unlogged entries and its original clock.
struct ActiveWorkoutSession: Codable, Equatable, Hashable, Identifiable {
    var snapshot: OfflineWorkoutSession
    let startedAt: Date
    let entryDate: Date
    let workoutID: UUID
    let workoutFocus: String
    let workoutFormat: String
    let isGeneratedWorkout: Bool
    let customWorkoutFormatRaw: String
    let energyBefore: Int?
    let energyAfter: Int?

    var id: UUID { snapshot.stableSessionID }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var workout: Workout {
        Workout(id: workoutID, title: snapshot.workoutTitle, focus: workoutFocus,
                format: workoutFormat, exercises: snapshot.restoredExercisesIncludingLoggedSets)
    }

    var drafts: [WorkoutSetDraft] { snapshot.restoredDrafts }
    var groupAssignments: [String: WorkoutGroupAssignment] { snapshot.restoredGroupAssignments }
}

/// One active workout per account. Preview sessions use a separate disk namespace.
@MainActor
final class ActiveWorkoutSessionStore: ObservableObject {
    enum WatchHandoffAcceptance: Equatable { case accepted, conflictingWorkout, unavailable }

    private struct WatchHandoffLedger: Codable {
        var accepted: Set<UUID> = []
        var rejectedThrough: [UUID: Date] = [:]
        var finished: Set<UUID> = []

        var isEmpty: Bool { accepted.isEmpty && rejectedThrough.isEmpty && finished.isEmpty }
    }

    private struct StoredState: Codable {
        let session: ActiveWorkoutSession?
        let watchHandoffs: WatchHandoffLedger
    }

    @Published private(set) var session: ActiveWorkoutSession?
    @Published private(set) var storageError: String?
    let isPreview: Bool

    private let clientEmail: String
    private let fileURL: URL
    private let reminderScheduler: WorkoutIdleReminderScheduling
    private let reminderDefaults: UserDefaults
    private var lastReminderScheduledAt: Date?
    private var currentOwner: UUID?
    private var watchHandoffs = WatchHandoffLedger()

    init(clientEmail: String, previewMode: Bool = false, directory: URL? = nil,
         reminderScheduler: WorkoutIdleReminderScheduling? = nil, reminderDefaults: UserDefaults = .standard) {
        self.clientEmail = Self.normalized(clientEmail)
        isPreview = previewMode
        self.reminderScheduler = reminderScheduler ?? WorkoutIdleReminderNotificationScheduler()
        self.reminderDefaults = reminderDefaults
        let directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FWBActiveWorkouts", isDirectory: true)
        let namespace = previewMode ? "fwb-active-workout-preview-v1" : "fwb-active-workout-v1"
        let key = ContinuitySync.stableUUID(namespace: namespace, name: self.clientEmail)
        fileURL = directory.appendingPathComponent(key.uuidString).appendingPathExtension("json")

        guard !self.clientEmail.isEmpty else {
            storageError = "Sign in before starting a workout."
            return
        }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            let stored = if let current = try? decoder.decode(StoredState.self, from: data) {
                current
            } else {
                StoredState(session: try decoder.decode(ActiveWorkoutSession.self, from: data), watchHandoffs: .init())
            }
            if let restored = stored.session, !owns(restored) {
                storageError = "Your saved workout could not be opened for this account."
                return
            }
            watchHandoffs = stored.watchHandoffs
            if let restored = stored.session, !restored.snapshot.isFinished {
                session = restored
                restoreReminder(for: restored.id)
            }
        } catch {
            storageError = "Your saved workout could not be opened. Try again."
        }
    }

    static func removeAccountData(email: String) throws {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FWBActiveWorkouts", isDirectory: true)
        let key = ContinuitySync.stableUUID(namespace: "fwb-active-workout-v1", name: normalized(email))
        let fileURL = directory.appendingPathComponent(key.uuidString).appendingPathExtension("json")
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }

    func claim(owner: UUID) {
        currentOwner = owner
    }

    func isCurrentLogger(_ owner: UUID, for sessionID: UUID) -> Bool {
        currentOwner == owner && session?.id == sessionID
    }

    /// A confirmed visit can update the active workout even when the logger is closed.
    func applyGymCheckIn(_ visit: GymVisit, now: Date = .now, calendar: Calendar = .current) -> UUID? {
        guard var active = session, !active.snapshot.isFinished, active.snapshot.entryDate == visit.entryDate,
              active.snapshot.gymWasChosen != true,
              WorkoutGymCheckInContext.isInheritedGym(active.snapshot.gymName, defaultGym: WorkoutGym.defaultName(for: clientEmail)),
              let gym = WorkoutGymCheckInContext.gymName(for: visit, email: clientEmail,
                                                        workoutDate: active.entryDate, now: now,
                                                        calendar: calendar) else { return nil }
        active.snapshot.gymName = gym
        active.snapshot.gymWasChosen = true
        updateMatching(active)
        return active.id
    }

    func start(_ session: ActiveWorkoutSession) {
        guard owns(session), !session.snapshot.isFinished else { return }
        if let previous = self.session, previous.id != session.id { cancelReminder(for: previous.id) }
        currentOwner = nil
        self.session = session
        persist()
        recordActivity(sessionID: session.id)
    }

    /// Acknowledge only after the draft and its decision have been written together.
    /// The latest rejection for a workout covers replayed older offers as well.
    func adoptWatchWorkout(_ incoming: ActiveWorkoutSession, requestedAt: Date) -> WatchHandoffAcceptance {
        guard !isPreview, owns(incoming), !incoming.snapshot.isFinished else { return .unavailable }
        if let rejected = watchHandoffs.rejectedThrough[incoming.id], requestedAt <= rejected {
            return .conflictingWorkout
        }
        if watchHandoffs.accepted.contains(incoming.id) { return .accepted }
        guard storageError == nil else { return .unavailable }

        var ledger = watchHandoffs
        if let session, session.id != incoming.id {
            ledger.rejectedThrough[incoming.id] = requestedAt
            do {
                try write(session: session, watchHandoffs: ledger)
                watchHandoffs = ledger
                return .conflictingWorkout
            } catch {
                return .unavailable
            }
        }

        let active = session ?? incoming
        ledger.accepted.insert(active.id)
        do {
            try write(session: active, watchHandoffs: ledger)
            watchHandoffs = ledger
            if session == nil {
                currentOwner = nil
                session = active
                recordActivity(sessionID: active.id)
            }
            return .accepted
        } catch {
            return .unavailable
        }
    }

    func hasAdoptedWatchWorkout(_ id: UUID) -> Bool {
        watchHandoffs.accepted.contains(id)
    }

    func hasFinishedWorkout(_ id: UUID) -> Bool {
        watchHandoffs.finished.contains(id)
    }

    func recordActivity(sessionID: UUID, at date: Date = Date()) {
        guard !isPreview, session?.id == sessionID else { return }
        reminderDefaults.set(date, forKey: reminderKey(for: sessionID))
        guard lastReminderScheduledAt.map({ date.timeIntervalSince($0) >= WorkoutIdleReminderPolicy.rescheduleInterval }) ?? true else {
            return
        }
        lastReminderScheduledAt = date
        reminderScheduler.schedule(sessionID: sessionID, after: WorkoutIdleReminderPolicy.notificationInterval)
    }

    func cancelActiveReminder() {
        if let session { cancelReminder(for: session.id) }
    }

    /// Unowned updates are available before a logger claims the session.
    func update(_ session: ActiveWorkoutSession) {
        guard currentOwner == nil else { return }
        updateMatching(session)
    }

    /// A hidden logger must not overwrite entries from a more recently opened logger.
    func update(_ session: ActiveWorkoutSession, owner: UUID) {
        guard currentOwner == owner else { return }
        updateMatching(session)
    }

    func clear(sessionID: UUID, finished: Bool = false) {
        guard session?.id == sessionID else { return }
        cancelReminder(for: sessionID)
        var ledger = watchHandoffs
        if finished { ledger.finished.insert(sessionID) }
        do {
            try write(session: nil, watchHandoffs: ledger)
            watchHandoffs = ledger
            storageError = nil
        } catch {
            storageError = "Your workout ended, but its resume shortcut could not be removed from this device."
        }
        session = nil
        currentOwner = nil
    }

    private func updateMatching(_ session: ActiveWorkoutSession) {
        guard self.session?.id == session.id, owns(session), !session.snapshot.isFinished else { return }
        self.session = session
        persist()
    }

    private func restoreReminder(for sessionID: UUID) {
        guard !isPreview else { return }
        let key = reminderKey(for: sessionID)
        guard let lastActivity = reminderDefaults.object(forKey: key) as? Date else {
            recordActivity(sessionID: sessionID)
            return
        }
        let now = Date()
        if let remaining = WorkoutIdleReminderPolicy.notificationDelay(after: lastActivity, now: now) {
            // A restored request can be close to firing. The next real edit must
            // refresh it immediately when the previous activity was >15s ago.
            lastReminderScheduledAt = lastActivity
            reminderScheduler.schedule(sessionID: sessionID, after: remaining)
        }
    }

    private func cancelReminder(for sessionID: UUID) {
        reminderDefaults.removeObject(forKey: reminderKey(for: sessionID))
        lastReminderScheduledAt = nil
        reminderScheduler.cancel(sessionID: sessionID)
    }

    private func reminderKey(for sessionID: UUID) -> String {
        "workoutIdleReminder.\(clientEmail).\(sessionID.uuidString)"
    }

    private func owns(_ session: ActiveWorkoutSession) -> Bool {
        !clientEmail.isEmpty && Self.normalized(session.snapshot.clientEmail) == clientEmail
    }

    private func persist() {
        guard let session else { return }
        do {
            try write(session: session, watchHandoffs: watchHandoffs)
            storageError = nil
        } catch {
            storageError = "Your workout is still available here, but it could not be saved for reopening the app."
        }
    }

    private func write(session: ActiveWorkoutSession?, watchHandoffs: WatchHandoffLedger) throws {
        let data: Data
        if watchHandoffs.isEmpty {
            guard let session else {
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    try FileManager.default.removeItem(at: fileURL)
                }
                return
            }
            data = try JSONEncoder().encode(session)
        } else {
            data = try JSONEncoder().encode(StoredState(session: session, watchHandoffs: watchHandoffs))
        }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static func normalized(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
