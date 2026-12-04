import BackgroundTasks
import Foundation
import OSLog
import UIKit

struct RecentClientHistory: Codable {
    let email: String
    let startingDay: String
    let fetchedAt: Date
    let records: [WorkoutHistoryRecord]

    func merging(with records: [WorkoutHistoryRecord], fullHistoryFetchedAt: Date?) -> [WorkoutHistoryRecord] {
        guard fetchedAt > (fullHistoryFetchedAt ?? .distantPast) else { return records }
        return self.records + records.filter { $0.entryDate < startingDay }
    }
}

actor ClientRefreshCache {
    static let shared = ClientRefreshCache()

    private enum Section: String {
        case programs, recentHistory, messages
    }

    private struct StoredPrograms: Codable {
        let data: Data
        let fetchedAt: Date
    }

    private let directory: URL
    private var historyInvalidatedAt: [UUID: Date] = [:]
    private var programsInvalidatedAt: [UUID: Date] = [:]
    private var messagesInvalidatedAt: [UUID: Date] = [:]

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
         .appendingPathComponent("GRUNTRClientRefresh", isDirectory: true)) {
        self.directory = directory
    }

    func programs(for accountID: UUID) -> (programs: [ClientProgram], fetchedAt: Date)? {
        guard let snapshot = storedPrograms(for: accountID),
              let programs = try? JSONDecoder().decode([ClientProgram].self, from: snapshot.data) else { return nil }
        return (programs, snapshot.fetchedAt)
    }

    func savePrograms(_ data: Data, fetchedAt: Date, for accountID: UUID) throws {
        guard fetchedAt > (programsInvalidatedAt[accountID] ?? .distantPast) else { return }
        if let existing = storedPrograms(for: accountID), existing.fetchedAt > fetchedAt { return }
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        let displayKeys = Set(ClientProgram.CodingKeys.allCases.map(\.rawValue))
        let storedData = try JSONSerialization.data(withJSONObject: rows.map { row in
            row.filter { displayKeys.contains($0.key) }
        })
        let snapshot = StoredPrograms(data: storedData, fetchedAt: fetchedAt)
        try save(JSONEncoder().encode(snapshot), to: .programs, for: accountID)
    }

    private func storedPrograms(for accountID: UUID) -> StoredPrograms? {
        guard let data = try? Data(contentsOf: file(.programs, accountID)) else { return nil }
        return try? JSONDecoder().decode(StoredPrograms.self, from: data)
    }

    func recentHistory(for accountID: UUID) -> RecentClientHistory? {
        guard let data = try? Data(contentsOf: file(.recentHistory, accountID)) else { return nil }
        return try? JSONDecoder().decode(RecentClientHistory.self, from: data)
    }

    func saveRecentHistory(_ snapshot: RecentClientHistory, for accountID: UUID) throws {
        guard snapshot.fetchedAt > (historyInvalidatedAt[accountID] ?? .distantPast) else { return }
        if let existing = recentHistory(for: accountID), existing.fetchedAt > snapshot.fetchedAt { return }
        try save(JSONEncoder().encode(snapshot), to: .recentHistory, for: accountID)
    }

    func invalidateRecentHistory(for accountID: UUID) throws {
        historyInvalidatedAt[accountID] = .now
        try remove(.recentHistory, for: accountID)
    }

    func clear(accountID: UUID) throws {
        programsInvalidatedAt[accountID] = .now
        defer { try? remove(.programs, for: accountID) }
        try invalidateRecentHistory(for: accountID)
    }

    func messages(for accountID: UUID) -> ClientMessageSnapshot? {
        guard let data = try? Data(contentsOf: file(.messages, accountID)) else { return nil }
        return try? JSONDecoder().decode(ClientMessageSnapshot.self, from: data)
    }

    func saveMessages(_ snapshot: ClientMessageSnapshot, for accountID: UUID) throws {
        guard snapshot.fetchedAt > (messagesInvalidatedAt[accountID] ?? .distantPast),
              snapshot.fetchedAt > (messages(for: accountID)?.fetchedAt ?? .distantPast) else { return }
        try save(JSONEncoder().encode(snapshot), to: .messages, for: accountID)
    }

    func invalidateMessages(for accountID: UUID) throws {
        messagesInvalidatedAt[accountID] = .now
        try remove(.messages, for: accountID)
    }

    private func remove(_ section: Section, for accountID: UUID) throws {
        do { try FileManager.default.removeItem(at: file(section, accountID)) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { return }
    }

    private func file(_ section: Section, _ accountID: UUID) -> URL {
        directory.appendingPathComponent(accountID.uuidString + "-" + section.rawValue + ".json")
    }

    private func save(_ data: Data, to section: Section, for accountID: UUID) throws {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = file(section, accountID)
        // The phone may be locked when iOS grants refresh time.
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var localURL = url
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? localURL.setResourceValues(resourceValues)
    }
}

@MainActor
enum ClientBackgroundRefresh {
    nonisolated private static let identifier = "com.benjaminbenz.fwb.client-refresh"
    private static let logger = Logger(subsystem: "com.benjaminbenz.fwb", category: "client-background-refresh")
    private static var registered = false
    private static var scheduling = false
    private static var activeTask: Task<Void, Never>?

    static func register() {
        guard !registered else { return }
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in run(refresh) }
        }
    }

    static func schedule() {
        guard registered, !scheduling, currentAccount != nil,
              UIApplication.shared.backgroundRefreshStatus == .available else { return }
        scheduling = true
        BGTaskScheduler.shared.getPendingTaskRequests { pending in
            let isScheduled = pending.contains { $0.identifier == identifier }
            Task { @MainActor in
                scheduling = false
                guard !isScheduled, currentAccount != nil else { return }
                let request = BGAppRefreshTaskRequest(identifier: identifier)
                request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
                do { try BGTaskScheduler.shared.submit(request) }
                catch { logger.debug("The system did not accept the client refresh request.") }
            }
        }
    }

    static func cancel() {
        if registered { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier) }
        activeTask?.cancel()
    }

    private static var currentAccount: SignedInAccount? {
        guard AuthSessionPreference.keepSignedIn else { return nil }
        return VerifiedClientSessionStore(defaults: .standard)
            .verifiedClient(for: AppConfiguration.supabase.auth.currentSession)
    }

    private static func run(_ task: BGAppRefreshTask) {
        schedule()
        guard let account = currentAccount else {
            task.setTaskCompleted(success: true)
            return
        }
        guard activeTask == nil else {
            task.setTaskCompleted(success: false)
            return
        }
        let work = Task { @MainActor in
            let result = await refresh(account)
            activeTask = nil
            task.setTaskCompleted(success: result && !Task.isCancelled)
        }
        activeTask = work
        task.expirationHandler = { work.cancel() }
    }

    private static func refresh(_ account: SignedInAccount) async -> Bool {
        do {
            let session = try await AppConfiguration.supabase.auth.session
            guard !Task.isCancelled, session.user.id == account.id, currentAccount == account else { return false }

            async let training = ClientProgramStore().refreshForBackground(account)
            async let history = WorkoutHistoryStore().refreshRecentForBackground(account)
            async let inbox = NotificationInboxStore(accountID: account.id).refreshForBackground()
            async let messages = refreshMessages(account)
            async let calendar: Void = WorkoutCloudSync.shared.syncSchedule(email: account.email)
            async let plans: Void = WorkoutCloudSync.shared.syncPlans(email: account.email)
            async let photo: Void = ProfilePhotoStore(accountID: account.id).load()

            let updates = await (training, history, inbox, messages)
            _ = try? await calendar
            _ = try? await plans
            await photo
            return currentAccount == account && (updates.0 || updates.1 || updates.2 || updates.3)
        } catch {
            return false
        }
    }

    private static func refreshMessages(_ account: SignedInAccount) async -> Bool {
        let inbox = MessagingInboxStore(account: account)
        await inbox.refresh()
        guard !Task.isCancelled, currentAccount == account else { return false }
        return await inbox.prefetchClientMessages()
    }
}
