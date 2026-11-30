import Foundation
import WatchConnectivity

/// One owner for WCSession. UI callbacks must save the identified set durably before
/// returning .accepted, and treat an already-saved set ID as a successful no-op.
@MainActor
final class WatchCompanionBridge: NSObject, ObservableObject {
    static let shared = WatchCompanionBridge()
    @Published private(set) var accountID: String?
    private(set) var connectionID: UUID?
    @Published private(set) var workout: FWBWatchWorkoutSnapshot?
    private var activeSessionID: String?
    private var activeWorkoutTitle: String?
    private var supportsActiveWorkoutHandoff: Bool?
    @Published private(set) var rest: FWBWatchRestSnapshot?
    @Published private(set) var isReachable = false
    var onCommand: ((FWBWatchCommand) async -> FWBWatchCommandOutcome)? {
        didSet { Task { await processInbox() } }
    }
    var onFinishedWorkout: ((FWBWatchLocalWorkout) async -> FWBWatchCommandOutcome)?
    var onActiveWorkoutHandoff: ((FWBWatchActiveWorkoutHandoff) -> FWBWatchCommandOutcome)?
    var onRefresh: (() -> Void)?
    var onRestAlertOwnershipChanged: ((UUID?) -> Void)?
    private var watchAlertID: UUID?
    private var library: FWBWatchLibrary?
    private var libraryData: Data?
    private var receipts: [FWBWatchReceipt] = []
    private var inbox: [FWBWatchCommand] = []
    private var isProcessing = false
    private let defaults: UserDefaults
    private let session: WCSession?
    private var restoredAccountID: String?

    init(defaults: UserDefaults = .standard, session: WCSession? = WCSession.isSupported() ? .default : nil) {
        self.defaults = defaults
        self.session = session
        super.init()
        session?.delegate = self
    }

    func activate(accountID: String, activeSessionID: String? = nil, activeWorkoutTitle: String? = nil,
                  supportsActiveWorkoutHandoff: Bool? = nil) {
        if self.accountID != accountID {
            if let previous = self.accountID {
                defaults.removeObject(forKey: storageKey("inbox", previous))
                defaults.removeObject(forKey: storageKey("connection", previous))
                defaults.removeObject(forKey: storageKey("rest", previous))
            }
            self.accountID = accountID
            library = nil
            libraryData = nil
            connectionID = defaults.string(forKey: storageKey("connection", accountID)).flatMap(UUID.init(uuidString:)) ?? UUID()
            defaults.set(connectionID?.uuidString, forKey: storageKey("connection", accountID))
            workout = nil
            let restored = decodeStored(FWBWatchRestSnapshot.self, suffix: "rest", accountID: accountID)
            if let restored, restored.accountID == accountID,
               Date().timeIntervalSince(restored.updatedAt) <= 86_400,
               restored.updatedAt <= Date().addingTimeInterval(300) { rest = restored }
            else { rest = nil }
            setWatchAlertID(nil)
            receipts = decodeStored([FWBWatchReceipt].self, suffix: "receipts", accountID: accountID) ?? []
            inbox = decodeStored([FWBWatchCommand].self, suffix: "inbox", accountID: accountID) ?? []
            restoredAccountID = accountID
        }
        self.activeSessionID = activeSessionID
        self.activeWorkoutTitle = activeWorkoutTitle
        self.supportsActiveWorkoutHandoff = supportsActiveWorkoutHandoff
        session?.activate()
        sendContext()
        Task { await processInbox() }
    }

    func clearAccount() {
        if let accountID {
            defaults.removeObject(forKey: storageKey("inbox", accountID))
            defaults.removeObject(forKey: storageKey("receipts", accountID))
            defaults.removeObject(forKey: storageKey("connection", accountID))
            defaults.removeObject(forKey: storageKey("rest", accountID))
        }
        accountID = nil
        library = nil
        libraryData = nil
        connectionID = nil
        restoredAccountID = nil
        workout = nil
        rest = nil
        inbox = []
        receipts = []
        onCommand = nil
        onFinishedWorkout = nil
        onActiveWorkoutHandoff = nil
        activeSessionID = nil
        activeWorkoutTitle = nil
        supportsActiveWorkoutHandoff = nil
        setWatchAlertID(nil)
        sendContext()
    }

    func publish(workout: FWBWatchWorkoutSnapshot?) {
        guard workout == nil || workout?.accountID == accountID else { return }
        self.workout = workout
        sendContext()
        Task { await processInbox() }
    }

    func publishActiveWorkout(sessionID: String?, title: String?) {
        guard accountID != nil, activeSessionID != sessionID || activeWorkoutTitle != title else { return }
        activeSessionID = sessionID
        activeWorkoutTitle = title
        if workout?.sessionID != sessionID { workout = nil }
        sendContext()
        Task { await processInbox() }
    }

    func publish(rest: FWBWatchRestSnapshot?) {
        guard rest == nil || rest?.accountID == accountID else { return }
        if self.rest?.id != rest?.id || self.rest?.deadline != rest?.deadline || rest?.phase != .running {
            setWatchAlertID(nil)
        }
        self.rest = rest
        if let accountID { defaults.set(FWBWatchWire.encode(rest), forKey: storageKey("rest", accountID)) }
        sendContext()
        Task { await processInbox() }
    }

    func publish(library: FWBWatchLibrary) {
        guard let accountID, library.accountID == accountID, self.library != library else { return }
        let smallerLibrary = FWBWatchLibrary(
            accountID: accountID,
            exercises: Array(library.exercises.prefix(350)),
            gyms: library.gyms,
            routines: Array(library.routines.prefix(30)),
            trainerWorkouts: Array(library.trainerWorkouts.prefix(40))
        )
        guard let data = FWBWatchWire.encodeLibrary(library) ?? FWBWatchWire.encodeLibrary(smallerLibrary) else { return }
        self.library = library
        libraryData = data
        sendContext(includeLibraryInMessage: true)
    }

    func watchOwnsRestAlert(for id: UUID) -> Bool { watchAlertID == id }

    func retryQueuedWatchWork() {
        guard accountID != nil else { return }
        sendContext()
        Task { await processInbox() }
    }

    private func storageKey(_ suffix: String, _ accountID: String) -> String {
        "fwb.watch.\(accountID).\(suffix).v1"
    }

    private func decodeStored<T: Decodable>(_ type: T.Type, suffix: String, accountID: String) -> T? {
        FWBWatchWire.decode(type, from: defaults.data(forKey: storageKey(suffix, accountID)))
    }

    private func persist() {
        guard let accountID else { return }
        defaults.set(FWBWatchWire.encode(inbox), forKey: storageKey("inbox", accountID))
        defaults.set(FWBWatchWire.encode(receipts), forKey: storageKey("receipts", accountID))
    }

    private func setWatchAlertID(_ id: UUID?) {
        guard watchAlertID != id else { return }
        watchAlertID = id
        onRestAlertOwnershipChanged?(id)
    }

    private func encodedContext() -> Data? {
        let context = FWBWatchContext(
            accountID: accountID, connectionID: connectionID, workout: workout,
            activeSessionID: activeSessionID, activeWorkoutTitle: activeWorkoutTitle,
            supportsActiveWorkoutHandoff: supportsActiveWorkoutHandoff, rest: rest, receipts: receipts
        )
        return FWBWatchWire.encode(context)
    }

    private func sendContext(includeLibraryInMessage: Bool = false) {
        guard let session, session.activationState == .activated, let data = encodedContext() else { return }
        let companionState = [FWBWatchWire.contextKey: data]
        var applicationContext = companionState
        if let libraryData, libraryData.count + data.count <= 62_000 {
            applicationContext[FWBWatchWire.libraryKey] = libraryData
        }
        do {
            try session.updateApplicationContext(applicationContext)
        } catch {
            // A catalog delivery issue must not interrupt the active set or timer.
            try? session.updateApplicationContext(companionState)
        }
        if session.isReachable {
            session.sendMessage(includeLibraryInMessage ? applicationContext : companionState,
                                replyHandler: nil, errorHandler: { _ in })
        }
    }

    func receive(_ message: [String: Any]) async -> [String: Any] {
        if message[FWBWatchWire.activeWorkoutHandoffKey] != nil {
            guard let handoff = FWBWatchWire.decode(
                FWBWatchActiveWorkoutHandoff.self, from: message[FWBWatchWire.activeWorkoutHandoffKey]
            ), let owner = handoff.workout.accountID else { return [:] }
            let outcome: FWBWatchCommandOutcome
            if accountID == owner, let onActiveWorkoutHandoff {
                outcome = onActiveWorkoutHandoff(handoff)
            } else {
                // The Watch retains the offer while iPhone authentication or the active store loads.
                outcome = .deferred("Open GRUNTR and sign in to the matching account on iPhone.")
            }
            let receipt = FWBWatchFinishedWorkoutReceipt(
                workoutID: handoff.workout.id, accountID: owner, outcome: outcome, requestedAt: handoff.requestedAt
            )
            guard let data = FWBWatchWire.encode(receipt) else { return [:] }
            var reply = [FWBWatchWire.activeWorkoutHandoffReceiptKey: data]
            if outcome.status == .accepted, let context = encodedContext() {
                reply[FWBWatchWire.contextKey] = context
            }
            return reply
        }
        if message[FWBWatchWire.finishedWorkoutKey] != nil {
            guard let workout = FWBWatchWire.decode(FWBWatchLocalWorkout.self, from: message[FWBWatchWire.finishedWorkoutKey]),
                  let owner = workout.accountID else { return [:] }
            let outcome: FWBWatchCommandOutcome
            if accountID == nil {
                outcome = .deferred("Sign in on your iPhone to sync this workout.")
            } else if accountID != owner {
                outcome = .deferred("Sign in to the matching account on your iPhone to sync this workout.")
            } else if let onFinishedWorkout {
                outcome = await onFinishedWorkout(workout)
            } else {
                outcome = .deferred("Open GRUNTR on your iPhone to finish syncing this workout.")
            }
            let receipt = FWBWatchFinishedWorkoutReceipt(workoutID: workout.id, accountID: owner, outcome: outcome)
            guard let data = FWBWatchWire.encode(receipt) else { return [:] }
            return [FWBWatchWire.finishedWorkoutReceiptKey: data]
        }
        if message[FWBWatchWire.refreshKey] != nil {
            onRefresh?()
            sendContext()
            return [:]
        }
        if let alertID = message["fwb.watchAlertID"] as? String,
           message["accountID"] as? String == accountID,
           let id = UUID(uuidString: alertID), id == rest?.id,
           rest?.phase == .running,
           let deadline = message["deadline"] as? Double,
           let updatedAt = message["updatedAt"] as? Double,
           abs((rest?.updatedAt.timeIntervalSince1970 ?? 0) - updatedAt) < 0.1,
           abs((rest?.deadline?.timeIntervalSince1970 ?? 0) - deadline) < 0.1 {
            setWatchAlertID(message["scheduled"] as? Bool == true ? id : nil)
            return [:]
        }
        guard let command = FWBWatchWire.decode(FWBWatchCommand.self, from: message[FWBWatchWire.commandKey]) else { return [:] }
        guard accountID != nil else {
            // WC can wake the app before Auth has restored its account. The Watch
            // retains its durable command until the account has been resolved.
            return receiptMessage(.init(commandID: command.id, outcome: .deferred()))
        }
        if let receipt = receipts.first(where: { $0.commandID == command.id }) {
            return receiptMessage(receipt)
        }
        guard command.accountID == accountID, command.connectionID == connectionID, connectionID != nil else {
            return receiptMessage(.init(commandID: command.id, outcome: .rejected("Sign in to the matching account on iPhone.")))
        }
        if !inbox.contains(where: { $0.id == command.id }) {
            guard inbox.count < 128 else {
                return receiptMessage(.init(commandID: command.id, outcome: .deferred("Open \(FWBBrand.productName) on iPhone to finish syncing.")))
            }
            inbox.append(command)
            persist()
        }
        await processInbox()
        let receipt = receipts.first(where: { $0.commandID == command.id })
            ?? .init(commandID: command.id, outcome: .deferred())
        return receiptMessage(receipt)
    }

    private func receiptMessage(_ receipt: FWBWatchReceipt) -> [String: Any] {
        guard let data = FWBWatchWire.encode(receipt) else { return [:] }
        return [FWBWatchWire.receiptKey: data]
    }

    private func processInbox() async {
        guard !isProcessing, let onCommand, accountID != nil else { return }
        isProcessing = true
        defer { isProcessing = false }
        var visited = Set<UUID>()
        while let command = inbox.first(where: { !visited.contains($0.id) }) {
            visited.insert(command.id)
            let outcome: FWBWatchCommandOutcome
            // The callback may acknowledge a durably saved set after a process
            // died before its receipt was persisted. It still rejects any new
            // mutation unless the exact identified set is the active next set.
            let sameSessionPreviousSet = command.kind == .completeSet
                && command.accountID == accountID
                && (workout == nil || command.sessionID == workout?.sessionID)
                && command.connectionID == connectionID
                && (command.setID != workout?.setID || command.exerciseID != workout?.exerciseID)
                && Date().timeIntervalSince(command.createdAt) <= 86_400
                && command.createdAt <= Date().addingTimeInterval(300)
            if command.connectionID != connectionID {
                outcome = .rejected("The signed-in account changed. Refresh your Watch.")
            } else if sameSessionPreviousSet {
                outcome = await onCommand(command)
            } else if let reason = command.rejectionReason(accountID: accountID, workout: workout, rest: rest) {
                outcome = .rejected(reason)
            } else {
                outcome = await onCommand(command)
            }
            guard command.accountID == accountID, command.connectionID == connectionID else { return }
            if outcome.status != .deferred {
                inbox.removeAll { $0.id == command.id }
                receipts.removeAll { $0.commandID == command.id }
                receipts.append(.init(commandID: command.id, outcome: outcome))
                receipts = Array(receipts.suffix(128))
                persist()
                sendContext()
            }
        }
    }
}

extension WatchCompanionBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            self.isReachable = session.isReachable
            self.sendContext()
            await self.processInbox()
        }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.isReachable = session.isReachable
            if session.isReachable { self.onRefresh?(); self.sendContext() }
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in replyHandler(await self.receive(message)) }
    }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            let reply = await self.receive(message)
            let isWorkoutReceipt = reply[FWBWatchWire.finishedWorkoutReceiptKey] != nil
                || reply[FWBWatchWire.activeWorkoutHandoffReceiptKey] != nil
            if isWorkoutReceipt, session.activationState == .activated { session.transferUserInfo(reply) }
        }
    }
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor in
            let reply = await self.receive(userInfo)
            if !reply.isEmpty, session.activationState == .activated { session.transferUserInfo(reply) }
        }
    }
}
