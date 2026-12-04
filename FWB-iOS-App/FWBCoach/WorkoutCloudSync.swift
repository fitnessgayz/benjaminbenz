import Foundation
import Supabase

/// A durable, per-account outbox. Each id retains its latest local mutation.
enum WorkoutCloudJournal {
    struct PlanMutation: Codable, Identifiable, Equatable {
        let id: UUID
        let snapshotJSON: String
        let isDeleted: Bool
        let planKind: String? // nil in outboxes written before weekly program sync
    }

    struct ScheduleMutation: Codable, Identifiable, Equatable {
        let id: UUID
        let plannedDate: String
        let sourceType: String
        let title: String
        let snapshotJSON: String
        let isDeleted: Bool
    }

    static func plans(email: String) throws -> [PlanMutation] {
        try load([PlanMutation].self, kind: "plans", email: email)
    }

    static func schedules(email: String) throws -> [ScheduleMutation] {
        try load([ScheduleMutation].self, kind: "schedule", email: email)
    }

    static func recordPlan(_ launch: GeneratedWorkoutLaunch, deleted: Bool, email: String) throws {
        var pending = try plans(email: email)
        pending.removeAll { $0.id == launch.id }
        pending.append(.init(id: launch.id, snapshotJSON: try json(launch), isDeleted: deleted, planKind: "session"))
        try write(pending, kind: "plans", email: email)
    }

    static func recordProgram(_ program: GeneratedWorkoutProgram, deleted: Bool, email: String) throws {
        var pending = try plans(email: email)
        pending.removeAll { $0.id == program.id }
        pending.append(.init(id: program.id, snapshotJSON: try json(program), isDeleted: deleted, planKind: "program"))
        try write(pending, kind: "plans", email: email)
    }

    static func recordSchedule(_ entry: CalendarWorkoutEntry, deleted: Bool, email: String) throws {
        var pending = try schedules(email: email)
        pending.removeAll { $0.id == entry.id }
        pending.append(.init(
            id: entry.id, plannedDate: entry.date, sourceType: entry.plan.source.rawValue,
            title: entry.plan.displayTitle, snapshotJSON: try json(entry), isDeleted: deleted
        ))
        try write(pending, kind: "schedule", email: email)
    }

    static func recordScheduleChanges(old: [CalendarWorkoutEntry], new: [CalendarWorkoutEntry], email: String) throws {
        let oldByID = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let newByID = Dictionary(uniqueKeysWithValues: new.map { ($0.id, $0) })
        for entry in new where oldByID[entry.id].map({ try? json($0) }) != (try? json(entry)) {
            try recordSchedule(entry, deleted: false, email: email)
        }
        for entry in old where newByID[entry.id] == nil {
            try recordSchedule(entry, deleted: true, email: email)
        }
    }

    static func removePlan(_ mutation: PlanMutation, email: String) throws {
        try write(try plans(email: email).filter { $0 != mutation }, kind: "plans", email: email)
    }

    static func removeSchedule(_ mutation: ScheduleMutation, email: String) throws {
        try write(try schedules(email: email).filter { $0 != mutation }, kind: "schedule", email: email)
    }

    static func removeAccountData(email: String) throws {
        try write([PlanMutation](), kind: "plans", email: email)
        try write([ScheduleMutation](), kind: "schedule", email: email)
    }

    static func json<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let string = String(data: try encoder.encode(value), encoding: .utf8) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        return string
    }

    static func decode<T: Decodable>(_ type: T.Type, json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    private static func load<T: Decodable>(_ type: T.Type, kind: String, email: String) throws -> T {
        let url = try fileURL(kind: kind, email: email)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return try JSONDecoder().decode(type, from: Data("[]".utf8))
        }
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    private static func write<T: Encodable>(_ value: T, kind: String, email: String) throws {
        let url = try fileURL(kind: kind, email: email)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static func fileURL(kind: String, email: String) throws -> URL {
        let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { throw GeneratedWorkoutLaunchStore.StoreError.missingClient }
        let key = ContinuitySync.stableUUID(namespace: "fwb-workout-cloud-\(kind)-v1", name: normalized)
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FWBWorkoutCloudOutbox", isDirectory: true)
            .appendingPathComponent(key.uuidString)
            .appendingPathExtension("json")
    }
}

private struct CloudSavedPlanRow: Codable {
    let id: UUID
    let userID: UUID
    let title: String
    let snapshotJSON: String?
    let isDeleted: Bool
    let planKind: String

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case title
        case snapshotJSON = "snapshot_json"
        case isDeleted = "is_deleted"
        case planKind = "plan_kind"
    }
}

private struct WebFitnessPlanMarker: Decodable {
    let source: String
}

private struct CloudScheduleRow: Codable {
    let id: UUID
    let ownerUserID: UUID
    let clientEmail: String
    let plannedDate: String
    let sourceType: String
    let title: String
    let snapshotJSON: String
    let isDeleted: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case ownerUserID = "owner_user_id"
        case clientEmail = "client_email"
        case plannedDate = "planned_date"
        case sourceType = "source_type"
        case title
        case snapshotJSON = "snapshot_json"
        case isDeleted = "is_deleted"
    }
}

/// Pulls cloud state, adopts legacy on-device items, and retries queued edits.
/// A remote tombstone always wins over an unmodified legacy local copy.
@MainActor
final class WorkoutCloudSync {
    static let shared = WorkoutCloudSync()
    nonisolated static let savedPlansDidChange = Notification.Name("fwbSavedWorkoutPlansDidChange")

    private let client: SupabaseClient
    private var syncingPlans = false
    private var syncingSchedule = false
    private var requestedPlanSyncEmail: String?
    private var requestedScheduleSyncEmail: String?

    init(client: SupabaseClient = AppConfiguration.supabase) { self.client = client }

    func syncPlans(email: String) async throws {
        guard !syncingPlans else {
            requestedPlanSyncEmail = email
            return
        }
        syncingPlans = true
        defer {
            syncingPlans = false
            if let retryEmail = requestedPlanSyncEmail {
                requestedPlanSyncEmail = nil
                Task { try? await self.syncPlans(email: retryEmail) }
            }
        }
        let account = try await verifiedAccount(email: email)
        let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let local = try GeneratedWorkoutLaunchStore().load(clientEmail: normalized)
        let localPrograms = try GeneratedWorkoutProgramStore().load(clientEmail: normalized)
        let initialRemote = try await fetchPlans(ownerID: account.id)
        let knownIDs = Set(initialRemote.map(\.id))
        let pendingIDs = Set(try WorkoutCloudJournal.plans(email: normalized).map(\.id))
        for launch in local where !knownIDs.contains(launch.id) && !pendingIDs.contains(launch.id) {
            try WorkoutCloudJournal.recordPlan(launch, deleted: false, email: normalized)
        }
        for program in localPrograms where !knownIDs.contains(program.id) && !pendingIDs.contains(program.id) {
            try WorkoutCloudJournal.recordProgram(program, deleted: false, email: normalized)
        }
        for mutation in try WorkoutCloudJournal.plans(email: normalized) {
            try await verifyStillSignedIn(account)
            let kind = mutation.planKind ?? "session"
            let title: String
            if kind == "program" {
                title = try WorkoutCloudJournal.decode(GeneratedWorkoutProgram.self, json: mutation.snapshotJSON).title
            } else {
                title = try WorkoutCloudJournal.decode(GeneratedWorkoutLaunch.self, json: mutation.snapshotJSON).title
            }
            let row = CloudSavedPlanRow(
                id: mutation.id, userID: account.id, title: title,
                snapshotJSON: mutation.snapshotJSON, isDeleted: mutation.isDeleted, planKind: kind
            )
            try await client.from("client_saved_workout_plans")
                .upsert(row, onConflict: "id", returning: .minimal).execute()
            try WorkoutCloudJournal.removePlan(mutation, email: normalized)
        }
        let remote = try await fetchPlans(ownerID: account.id)
        try await verifyStillSignedIn(account)
        guard try WorkoutCloudJournal.plans(email: normalized).isEmpty else {
            requestedPlanSyncEmail = normalized
            return
        }
        let launches = try remote.filter { !$0.isDeleted && $0.planKind == "session" }.compactMap { row -> GeneratedWorkoutLaunch? in
            guard let snapshot = row.snapshotJSON else { return nil }
            return try WorkoutCloudJournal.decode(GeneratedWorkoutLaunch.self, json: snapshot)
        }
        let programs = try remote.filter { !$0.isDeleted && $0.planKind == "program" }.compactMap { row -> GeneratedWorkoutProgram? in
            guard let snapshot = row.snapshotJSON else { throw CocoaError(.fileReadCorruptFile) }
            if let marker = try? WorkoutCloudJournal.decode(WebFitnessPlanMarker.self, json: snapshot),
               marker.source == "fitness-plan" { return nil }
            return try WorkoutCloudJournal.decode(GeneratedWorkoutProgram.self, json: snapshot)
        }
        let legacyIDs = Set(remote.filter { !$0.isDeleted && $0.planKind == "session" && $0.snapshotJSON == nil }.map(\.id))
        let retained = local.filter { legacyIDs.contains($0.id) }
        try GeneratedWorkoutLaunchStore().replaceFromCloud(launches + retained, clientEmail: normalized)
        try GeneratedWorkoutProgramStore().replaceFromCloud(programs, clientEmail: normalized)
        NotificationCenter.default.post(name: Self.savedPlansDidChange, object: nil)
    }

    func syncSchedule(email: String) async throws {
        guard !syncingSchedule else {
            requestedScheduleSyncEmail = email
            return
        }
        syncingSchedule = true
        defer {
            syncingSchedule = false
            if let retryEmail = requestedScheduleSyncEmail {
                requestedScheduleSyncEmail = nil
                Task { try? await self.syncSchedule(email: retryEmail) }
            }
        }
        let account = try await verifiedAccount(email: email)
        let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let local = try CalendarWorkoutStorage.load(clientEmail: normalized)
        let initialRemote = try await fetchSchedule(ownerID: account.id)
        let knownIDs = Set(initialRemote.map(\.id))
        let pendingIDs = Set(try WorkoutCloudJournal.schedules(email: normalized).map(\.id))
        for entry in local where !knownIDs.contains(entry.id) && !pendingIDs.contains(entry.id) {
            try WorkoutCloudJournal.recordSchedule(entry, deleted: false, email: normalized)
        }
        for mutation in try WorkoutCloudJournal.schedules(email: normalized) {
            try await verifyStillSignedIn(account)
            let row = CloudScheduleRow(
                id: mutation.id, ownerUserID: account.id, clientEmail: normalized,
                plannedDate: mutation.plannedDate, sourceType: mutation.sourceType,
                title: mutation.title, snapshotJSON: mutation.snapshotJSON, isDeleted: mutation.isDeleted
            )
            try await client.from("client_workout_schedule")
                .upsert(row, onConflict: "id", returning: .minimal).execute()
            try WorkoutCloudJournal.removeSchedule(mutation, email: normalized)
        }
        let remote = try await fetchSchedule(ownerID: account.id)
        try await verifyStillSignedIn(account)
        guard try WorkoutCloudJournal.schedules(email: normalized).isEmpty else {
            requestedScheduleSyncEmail = normalized
            return
        }
        let entries = try remote.filter { !$0.isDeleted }.map {
            try WorkoutCloudJournal.decode(CalendarWorkoutEntry.self, json: $0.snapshotJSON)
        }
        try CalendarWorkoutStorage.replaceFromCloud(entries, clientEmail: normalized)
    }

    private func verifiedAccount(email: String) async throws -> SignedInAccount {
        let user = try await client.auth.user()
        let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty,
              user.email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalized else {
            throw GeneratedWorkoutLaunchStore.StoreError.missingClient
        }
        return SignedInAccount(id: user.id, email: normalized)
    }

    private func verifyStillSignedIn(_ account: SignedInAccount) async throws {
        try Task.checkCancellation()
        guard let current = client.auth.currentUser,
              current.id == account.id,
              current.email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == account.email else {
            throw GeneratedWorkoutLaunchStore.StoreError.missingClient
        }
    }

    private func fetchPlans(ownerID: UUID) async throws -> [CloudSavedPlanRow] {
        var rows: [CloudSavedPlanRow] = []
        for page in 0..<20 {
            let batch: [CloudSavedPlanRow] = try await client.from("client_saved_workout_plans")
                .select("id,user_id,title,snapshot_json,is_deleted,plan_kind")
                .eq("user_id", value: ownerID.uuidString)
                .order("id", ascending: true)
                .range(from: page * 500, to: page * 500 + 499)
                .execute().value
            rows.append(contentsOf: batch)
            if batch.count < 500 { return rows }
        }
        throw CocoaError(.fileReadTooLarge)
    }

    private func fetchSchedule(ownerID: UUID) async throws -> [CloudScheduleRow] {
        var rows: [CloudScheduleRow] = []
        for page in 0..<20 {
            let batch: [CloudScheduleRow] = try await client.from("client_workout_schedule")
                .select("id,owner_user_id,client_email,planned_date,source_type,title,snapshot_json,is_deleted")
                .eq("owner_user_id", value: ownerID.uuidString)
                .order("id", ascending: true)
                .range(from: page * 500, to: page * 500 + 499)
                .execute().value
            rows.append(contentsOf: batch)
            if batch.count < 500 { return rows }
        }
        throw CocoaError(.fileReadTooLarge)
    }
}

extension WorkoutCloudSync {
    nonisolated static func queuePlan(_ launch: GeneratedWorkoutLaunch, deleted: Bool, email: String) throws {
        try WorkoutCloudJournal.recordPlan(launch, deleted: deleted, email: email)
    }

    nonisolated static func queueProgram(_ program: GeneratedWorkoutProgram, deleted: Bool, email: String) throws {
        try WorkoutCloudJournal.recordProgram(program, deleted: deleted, email: email)
    }

    nonisolated static func queueScheduleChanges(old: [CalendarWorkoutEntry], new: [CalendarWorkoutEntry], email: String) throws {
        try WorkoutCloudJournal.recordScheduleChanges(old: old, new: new, email: email)
    }
}
