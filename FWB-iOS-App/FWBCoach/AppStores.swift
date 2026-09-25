import Foundation
import Supabase

@MainActor
final class SessionStore: ObservableObject {
    enum State: Equatable {
        case restoring
        case signedOut
        case signedIn(SignedInAccount)
    }

    @Published private(set) var state: State = .restoring
    @Published private(set) var isSubmitting = false
    @Published var message: String?

    private let client: SupabaseClient
    private var didRestore = false

    init(client: SupabaseClient = AppConfiguration.supabase) {
        self.client = client
    }

#if DEBUG
    init(previewAccount: SignedInAccount, client: SupabaseClient = AppConfiguration.supabase) {
        self.client = client
        state = .signedIn(previewAccount)
        didRestore = true
    }
#endif

    func restoreSession() async {
        guard !didRestore else { return }
        didRestore = true

        do {
            let session = try await client.auth.session
            apply(session: session)
        } catch {
            state = .signedOut
        }
    }

    func refreshSession() async {
        guard case .signedIn = state else { return }
        do {
            let session = try await client.auth.refreshSession()
            apply(session: session)
        } catch {
            // Keep the current session through transient foreground/network failures.
            // Authenticated requests will still surface an actionable sign-in error.
        }
    }

    func signIn(email: String, password: String) async {
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedEmail.isEmpty, !password.isEmpty else {
            message = "Enter your email and password."
            return
        }

        isSubmitting = true
        message = nil

        do {
            let session = try await client.auth.signIn(email: normalizedEmail, password: password)
            apply(session: session)
        } catch {
            message = "That email or password did not work. Please try again."
        }

        isSubmitting = false
    }

    func sendPasswordReset(email: String) async {
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedEmail.isEmpty else {
            message = "Enter your email first, then request a reset link."
            return
        }

        isSubmitting = true
        message = nil

        do {
            try await client.auth.resetPasswordForEmail(
                normalizedEmail,
                redirectTo: AppConfiguration.passwordResetURL
            )
            message = "If that account exists, a password reset link was sent."
        } catch {
            message = "The reset link could not be sent. Please try again."
        }

        isSubmitting = false
    }

    func signOut() async {
        isSubmitting = true
        message = nil

        RestTimerNotificationManager.shared.cancel()
        await PushRegistrationCoordinator.shared.deactivateCurrentDeviceToken()

        do {
            try await client.auth.signOut()
        } catch {
            message = "You were signed out on this device."
        }

        state = .signedOut
        isSubmitting = false
    }

    private func apply(session: Session) {
        guard let email = session.user.email?.trimmingCharacters(in: .whitespacesAndNewlines),
              !email.isEmpty else {
            state = .signedOut
            message = "This account does not have an email address."
            return
        }

        guard email.caseInsensitiveCompare(AppConfiguration.coachEmail) != .orderedSame else {
            state = .signedOut
            message = "Coach administration is available on the website. Sign in here with a client account."
            return
        }

        state = .signedIn(
            SignedInAccount(
                id: session.user.id,
                email: email
            )
        )
    }
}

@MainActor
final class ClientProgramStore: ObservableObject {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    enum NutritionSaveState: Equatable {
        case idle
        case saving
        case saved
        case queued
        case conflict(String)
        case failed(String)
    }

    enum WorkoutLayoutSaveState: Equatable {
        case idle
        case saving
        case saved
        case conflict(String)
        case failed(String)
    }

    @Published private(set) var state: LoadState = .idle
    @Published private(set) var program: ClientProgram?
    @Published private(set) var availablePrograms: [ClientProgram] = []
    @Published private(set) var nutritionSaveState: NutritionSaveState = .idle
    @Published private(set) var workoutLayoutSaveState: WorkoutLayoutSaveState = .idle

    private let client: SupabaseClient
    private let isPreview: Bool
    private var activeWorkoutLayoutSave: UUID?
    private var programReadGeneration = 0

    init(client: SupabaseClient = AppConfiguration.supabase) {
        self.client = client
        isPreview = false
    }

#if DEBUG
    init(previewProgram: ClientProgram, availablePrograms: [ClientProgram]? = nil, client: SupabaseClient = AppConfiguration.supabase) {
        self.client = client
        isPreview = true
        program = previewProgram
        self.availablePrograms = availablePrograms ?? [previewProgram]
        state = .loaded
    }
#endif

    func loadIfNeeded() async {
        guard state == .idle else { return }
        await reload()
    }

    func selectProgram(_ programID: UUID) {
        guard let selected = availablePrograms.first(where: { $0.id == programID }),
              program?.id != selected.id else { return }
        program = selected
        nutritionSaveState = .idle
        workoutLayoutSaveState = .idle
        guard !isPreview else { return }
        Task {
            if let pending = await ContinuityOutbox.shared.nutritionMutation(programID: selected.id) {
                _ = await synchronizeNutrition(pending)
            }
        }
    }

    func reload() async {
        guard !isPreview, activeWorkoutLayoutSave == nil else { return }
        programReadGeneration += 1
        let generation = programReadGeneration
        state = .loading

        do {
            let session = try await client.auth.session
            guard let accountEmail = session.user.email.map({ ContinuitySync.normalize(email: $0) }),
                  !accountEmail.isEmpty else {
                state = .failed("Your account email is missing. Sign in again and retry.")
                return
            }
            let escapedEmail = accountEmail.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
            let programs: [ClientProgram] = try await client
                .from("client_programs")
                .select()
                .ilike("client_email", pattern: escapedEmail)
                .eq("active", value: true)
                .or("client_archived.is.null,client_archived.eq.false")
                .order("updated_at", ascending: false, nullsFirst: false)
                .order("created_at", ascending: false, nullsFirst: false)
                .order("id", ascending: false)
                .execute()
                .value

            try Task.checkCancellation()
            guard generation == programReadGeneration else { return }
            let selectedID = program?.id
            availablePrograms = programs
            program = programs.first(where: { $0.id == selectedID }) ?? programs.first
            if let programID = program?.id,
               let pending = await ContinuityOutbox.shared.nutritionMutation(programID: programID) {
                _ = await synchronizeNutrition(pending)
            }
            state = .loaded
        } catch is CancellationError {
            return
        } catch {
            guard generation == programReadGeneration else { return }
            ErrorReporting.capture(error, operation: .loadPrograms)
            state = .failed("Your training plan could not be loaded. Check your connection and try again.")
        }
    }

    @discardableResult
    func saveWorkoutExercises(workoutID: UUID, exercises: [Exercise]) async -> Bool {
        await saveWorkoutLayout(workoutID: workoutID, exercises: exercises, restoring: false)
    }

    @discardableResult
    func restoreAssignedWorkoutExercises() async -> Bool {
        await saveWorkoutLayout(workoutID: nil, exercises: nil, restoring: true)
    }

    private func saveWorkoutLayout(workoutID: UUID?, exercises: [Exercise]?, restoring: Bool) async -> Bool {
        guard activeWorkoutLayoutSave == nil else { return false }
        guard let baseline = program else {
            workoutLayoutSaveState = .failed("Select a program before changing exercises.")
            return false
        }
        if isPreview {
            do {
                let update = try ClientWorkoutLayoutUpdate.make(
                    from: baseline, responseData: baseline.workoutLayoutPreviewResponseData(),
                    workoutID: workoutID, exercises: exercises, restoring: restoring
                )
                replaceAvailableProgram(baseline.replacingWorkoutLayout(update.clientWorkoutLayout))
                workoutLayoutSaveState = .saved
                return true
            } catch {
                workoutLayoutSaveState = .failed("These exercise changes could not be applied to the preview.")
                return false
            }
        }
        activeWorkoutLayoutSave = baseline.id
        programReadGeneration += 1
        workoutLayoutSaveState = .saving
        defer {
            activeWorkoutLayoutSave = nil
            if program != nil, state == .loading { state = .loaded }
        }
        do {
            let session = try await client.auth.session
            guard session.user.email.map({ ContinuitySync.normalize(email: $0) }) == ContinuitySync.normalize(email: baseline.clientEmail) else {
                throw ClientWorkoutLayoutError.invalidSource
            }
            let response = try await client.from("client_programs").select()
                .eq("id", value: baseline.id.uuidString).eq("active", value: true)
                .or("client_archived.is.null,client_archived.eq.false").single().execute()
            let current = try JSONDecoder().decode(ClientProgram.self, from: response.data)
            guard baseline.hasSameWorkoutRevision(as: current) else {
                replaceAvailableProgram(current)
                if program?.id == baseline.id {
                    workoutLayoutSaveState = .conflict("Your exercises changed on another device or with your coach. The latest version is loaded; review it before editing again.")
                }
                state = .loaded
                return false
            }
            let update = try ClientWorkoutLayoutUpdate.make(
                from: current, responseData: response.data, workoutID: workoutID, exercises: exercises, restoring: restoring
            )
            guard let revision = current.updatedAt, !revision.isEmpty else { throw ClientWorkoutLayoutError.invalidSource }
            try Task.checkCancellation()
            // set_client_programs_updated_at runs before every update (the existing
            // live schema). This guards coach changes and competing client edits
            // without putting the entire workout JSON in a potentially huge URL.
            let records: [ClientProgram] = try await client.from("client_programs").update(update)
                .eq("id", value: current.id.uuidString)
                .eq("active", value: true)
                .or("client_archived.is.null,client_archived.eq.false")
                .eq("updated_at", value: revision)
                .select().execute().value
            guard let saved = records.first else {
                if program?.id == baseline.id {
                    workoutLayoutSaveState = .conflict("Your program changed while saving. Refresh your programs, then review the latest exercises before trying again.")
                }
                return false
            }
            replaceAvailableProgram(saved)
            state = .loaded
            if program?.id == baseline.id { workoutLayoutSaveState = .saved }
            return true
        } catch is CancellationError {
            if program?.id == baseline.id { workoutLayoutSaveState = .idle }
            return false
        } catch {
            ErrorReporting.capture(error, operation: .saveWorkoutLayout)
            if program?.id == baseline.id {
                workoutLayoutSaveState = .failed("Your exercise changes could not be saved. Check your connection and try again.")
            }
            return false
        }
    }

    func saveNutritionPlan(programID: UUID, plan: NutritionPlan) async -> Bool {
        guard let targetProgram = availablePrograms.first(where: { $0.id == programID }) else {
            nutritionSaveState = .failed("This program is no longer available. Refresh your programs and try again.")
            return false
        }
        if program?.id == programID { nutritionSaveState = .saving }
        let mutation = PendingNutritionMutation(
            programID: programID,
            plan: plan,
            expectedRemoteUpdatedAt: targetProgram.nutritionPlan?.updatedAt ?? ""
        )

        switch await synchronizeNutrition(mutation) {
        case .saved: return true
        case .conflict: return false
        case .retry: break
        }

        do {
            try await ContinuityOutbox.shared.enqueue(mutation)
            if let savedProgram = availablePrograms.first(where: { $0.id == programID }) {
                replaceAvailableProgram(savedProgram.replacingNutritionPlan(plan))
            }
            if program?.id == programID { nutritionSaveState = .queued }
            return true
        } catch {
            ErrorReporting.capture(error, operation: .saveNutritionLocally)
            if program?.id == programID {
                nutritionSaveState = .failed("Your targets could not be secured on this iPhone. Try saving again.")
            }
            return false
        }
    }

    private enum NutritionSyncResult { case saved, conflict, retry }

    private func synchronizeNutrition(_ mutation: PendingNutritionMutation) async -> NutritionSyncResult {
        do {
            let current: ClientProgram = try await client
                .from("client_programs")
                .select()
                .eq("id", value: mutation.programID.uuidString)
                .single()
                .execute()
                .value

            let remoteDate = ContinuityDateCoding.date(from: current.nutritionPlan?.updatedAt)
            let localDate = ContinuityDateCoding.date(from: mutation.plan.updatedAt) ?? .distantPast
            let expectedDate = ContinuityDateCoding.date(from: mutation.expectedRemoteUpdatedAt)
            if let remoteDate, remoteDate > localDate, remoteDate != expectedDate {
                replaceAvailableProgram(current)
                try? await ContinuityOutbox.shared.removeNutrition(programID: mutation.programID)
                if program?.id == mutation.programID {
                    nutritionSaveState = .conflict("Targets changed on the website after this edit. The newer website targets were kept.")
                }
                return .conflict
            }

            let updatedProgram: ClientProgram
            do {
                updatedProgram = try await client
                    .from("client_programs")
                    .update(ClientNutritionPlanSyncUpdate(nutritionPlan: mutation.plan))
                    .eq("id", value: mutation.programID.uuidString)
                    .select()
                    .single()
                    .execute()
                    .value
            } catch {
                updatedProgram = try await client
                    .from("client_programs")
                    .update(ClientNutritionPlanUpdate(nutritionPlan: mutation.plan))
                    .eq("id", value: mutation.programID.uuidString)
                    .select()
                    .single()
                    .execute()
                    .value
            }

            replaceAvailableProgram(updatedProgram)
            try? await ContinuityOutbox.shared.removeNutrition(programID: mutation.programID)
            if program?.id == mutation.programID { nutritionSaveState = .saved }
            return .saved
        } catch is CancellationError {
            if program?.id == mutation.programID { nutritionSaveState = .idle }
            return .retry
        } catch {
            ErrorReporting.capture(error, operation: .syncNutrition)
            return .retry
        }
    }

    private func replaceAvailableProgram(_ updated: ClientProgram) {
        if let index = availablePrograms.firstIndex(where: { $0.id == updated.id }) {
            availablePrograms[index] = updated
        }
        // A save that finishes after a program switch must not switch the UI back.
        if program?.id == updated.id { program = updated }
    }
}

@MainActor
final class ExerciseSuggestionStore: ObservableObject {
    @Published private(set) var historyNames: [String] = []

    private let client: SupabaseClient
    private var loadedEmail: String?

    init(client: SupabaseClient = AppConfiguration.supabase) {
        self.client = client
    }

    func load(email: String) async {
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedEmail.isEmpty, loadedEmail != normalizedEmail else { return }

        loadedEmail = normalizedEmail

        do {
            let records: [ExerciseNameRecord] = try await client
                .from("client_workout_logs")
                .select("exercise_code,exercise_name")
                .eq("client_email", value: normalizedEmail)
                .order("exercise_name", ascending: true)
                .limit(1_000)
                .execute()
                .value

            historyNames = ExerciseSuggestionLibrary.merged([
                records.compactMap { record in
                    let code = record.exerciseCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    return ["WARMUP", "CARDIO"].contains(code) ? nil : record.exerciseName
                }
            ])
        } catch is CancellationError {
            return
        } catch {
            historyNames = []
        }
    }
}

@MainActor
final class ExerciseLibraryStore: ObservableObject {
    @Published private(set) var exercises: [ApprovedExercise] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let client: SupabaseClient
    private var didLoad = false

    init(client: SupabaseClient = AppConfiguration.supabase) {
        self.client = client
    }

    var suggestionNames: [String] {
        ExerciseSuggestionLibrary.merged([exercises.map(\.name)])
    }

    func loadIfNeeded() async {
        guard !didLoad else { return }
        didLoad = true
        isLoading = true
        errorMessage = nil

        defer { isLoading = false }

        do {
            exercises = try await client
                .from("exercise_library")
                .select()
                .eq("is_active", value: true)
                .eq("is_approved", value: true)
                .order("sort_order", ascending: true)
                .order("name", ascending: true)
                .execute()
                .value
        } catch is CancellationError {
            didLoad = false
        } catch {
            exercises = []
            didLoad = false
            errorMessage = "The exercise library could not load. Check your connection and try again."
        }
    }

    func reload() async {
        guard !isLoading else { return }
        didLoad = false
        await loadIfNeeded()
    }
}

private actor WorkoutHistoryCache {
    static let shared = WorkoutHistoryCache()

    private struct Container: Codable {
        var schemaVersion = 1
        var recordsByClient: [String: [WorkoutHistoryRecord]] = [:]
    }

    private let fileManager: FileManager
    private let fileURL: URL

    init(fileManager: FileManager = .default, fileURL: URL? = nil) {
        self.fileManager = fileManager
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let applicationSupport = fileManager.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? fileManager.temporaryDirectory
            self.fileURL = applicationSupport
                .appendingPathComponent("FWBTraining", isDirectory: true)
                .appendingPathComponent("workout-history.json", isDirectory: false)
        }
    }

    func records(email: String) -> [WorkoutHistoryRecord] {
        read().recordsByClient[email] ?? []
    }

    func store(_ records: [WorkoutHistoryRecord], email: String) throws {
        var container = read()
        container.recordsByClient[email] = records
        try write(container)
    }

    private func read() -> Container {
        guard let data = try? Data(contentsOf: fileURL),
              let container = try? JSONDecoder().decode(Container.self, from: data) else {
            return Container()
        }
        return container
    }

    private func write(_ container: Container) throws {
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(container).write(to: fileURL, options: [.atomic, .completeFileProtection])
    }
}

@MainActor
final class WorkoutHistoryStore: ObservableObject {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    @Published private(set) var state: LoadState = .idle
    @Published private(set) var sessions: [WorkoutHistorySession] = []

    private let client: SupabaseClient
    private let cache = WorkoutHistoryCache.shared

    init(client: SupabaseClient = AppConfiguration.supabase) {
        self.client = client
    }

    func loadIfNeeded(email: String) async {
        guard state == .idle else { return }
        await reload(email: email)
    }

    func reload(email: String) async {
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedEmail.isEmpty else {
            state = .failed("Your account email is missing. Sign in again and retry.")
            return
        }

        state = .loading
        let cachedRecords = await cache.records(email: normalizedEmail)
        if !cachedRecords.isEmpty {
            sessions = Self.makeSessions(from: cachedRecords)
        }

        do {
            let pageSize = 500
            let maximumRows = 10_000
            var offset = 0
            var allRecords: [WorkoutHistoryRecord] = []
            while offset < maximumRows {
                let page = try await loadHistoryPage(
                    email: normalizedEmail,
                    from: offset,
                    to: offset + pageSize - 1
                )

                guard !Task.isCancelled else { return }
                allRecords.append(contentsOf: page)

                guard page.count == pageSize else { break }
                offset += pageSize
            }

            sessions = Self.makeSessions(from: allRecords)
            try? await cache.store(allRecords, email: normalizedEmail)
            state = .loaded
        } catch is CancellationError {
            return
        } catch {
            ErrorReporting.capture(error, operation: .loadWorkoutHistory)
            state = sessions.isEmpty
                ? .failed("Your workout history could not be loaded. Check your connection and try again.")
                : .loaded
        }
    }

    private func loadHistoryPage(email: String, from: Int, to: Int) async throws -> [WorkoutHistoryRecord] {
        do {
            return try await client
                .from("client_workout_logs")
                .select(
                    "session_id,set_id,entry_date,workout_title,exercise_code,exercise_name,exercise_order,set_number,weight_used,reps,notes,source,source_version,updated_at,completed_at,effort_scale,effort_value,set_type,duration_seconds"
                )
                .eq("client_email", value: email)
                .order("entry_date", ascending: false)
                .order("updated_at", ascending: false)
                .range(from: from, to: to)
                .execute()
                .value
        } catch {
            do {
                return try await client
                    .from("client_workout_logs")
                    .select(
                        "session_id,set_id,entry_date,workout_title,exercise_code,exercise_name,set_number,weight_used,reps,notes,source,source_version,updated_at,completed_at"
                    )
                    .eq("client_email", value: email)
                    .order("entry_date", ascending: false)
                    .order("updated_at", ascending: false)
                    .range(from: from, to: to)
                    .execute()
                    .value
            } catch {
                return try await client
                    .from("client_workout_logs")
                    .select("entry_date,workout_title,exercise_code,exercise_name,set_number,weight_used,reps,notes")
                    .eq("client_email", value: email)
                    .order("entry_date", ascending: false)
                    .order("workout_title", ascending: true)
                    .order("exercise_code", ascending: true)
                    .order("set_number", ascending: true)
                    .range(from: from, to: to)
                    .execute()
                    .value
            }
        }
    }

    private static func makeSessions(from records: [WorkoutHistoryRecord]) -> [WorkoutHistorySession] {
        struct SessionKey: Hashable {
            let sessionID: UUID?
            let entryDate: String
            let workoutTitle: String
        }

        return Dictionary(grouping: records) { record in
            SessionKey(
                sessionID: record.sessionID,
                entryDate: record.entryDate,
                workoutTitle: record.workoutTitle
            )
        }
        .map { key, records in
            var recordsByIdentity: [String: WorkoutHistoryRecord] = [:]
            for record in records {
                let identity: String
                if let setID = record.setID {
                    identity = setID.uuidString.lowercased()
                } else {
                    identity = "legacy|\(record.exerciseCode.lowercased())|\(record.setNumber)"
                }

                if let saved = recordsByIdentity[identity],
                   (saved.updatedAt ?? .distantPast) > (record.updatedAt ?? .distantPast) {
                    continue
                }
                recordsByIdentity[identity] = record
            }
            let deduplicated = Array(recordsByIdentity.values)
            return WorkoutHistorySession(
                entryDate: key.entryDate,
                workoutTitle: key.workoutTitle,
                records: deduplicated
            )
        }
        .sorted { left, right in
            if left.entryDate == right.entryDate {
                return left.workoutTitle.localizedCaseInsensitiveCompare(right.workoutTitle) == .orderedAscending
            }
            return left.entryDate > right.entryDate
        }
    }
}

/// Date/title identify the picker destination, but a reset can create several
/// distinct sessions there. Restore only the most recently updated session so
/// identical exercise codes from older workouts never overwrite its sets.
enum WorkoutSessionRestoration {
    static func recordsForLatestSession(from records: [WorkoutLogRecord]) -> [WorkoutLogRecord] {
        var selected: WorkoutLogRecord?
        for record in records where record.sessionID != nil {
            let updated = record.updatedAt ?? record.completedAt ?? .distantPast
            let selectedUpdated = selected?.updatedAt ?? selected?.completedAt ?? .distantPast
            if selected == nil || updated > selectedUpdated { selected = record }
        }
        guard let sessionID = selected?.sessionID else {
            // Legacy rows without a session identity retain their original path.
            return records
        }
        return records.filter { $0.sessionID == sessionID }
    }
}

@MainActor
final class WorkoutLogStore: ObservableObject {
    enum SaveState: Equatable {
        case idle
        case loading
        case ready
        case saving
        case saved
        case failed(String)
    }

    @Published private(set) var state: SaveState = .idle
    @Published private(set) var remoteSessionID: UUID?
    @Published private(set) var baseRemoteUpdatedAt: Date?
    @Published private(set) var completedAt: Date?

    private let client: SupabaseClient
    private var loadedKeys: Set<WorkoutLogKey> = []
    private var supportsEffortColumns = true

    init(client: SupabaseClient = AppConfiguration.supabase) {
        self.client = client
    }

    func load(
        email: String,
        workoutTitle: String,
        entryDate: String,
        excludedExerciseCodes: Set<String> = []
    ) async -> [WorkoutLogRecord] {
        state = .loading
        remoteSessionID = nil
        baseRemoteUpdatedAt = nil
        completedAt = nil

        do {
            let normalizedEmail = ContinuitySync.normalize(email: email)
            let records: [WorkoutLogRecord]
            do {
                records = try await client
                    .from("client_workout_logs")
                    .select("session_id,set_id,exercise_code,exercise_name,exercise_order,set_number,weight_used,reps,notes,source,source_version,updated_at,completed_at,effort_scale,effort_value,set_type,duration_seconds")
                    .eq("client_email", value: normalizedEmail)
                    .eq("entry_date", value: entryDate)
                    .eq("workout_title", value: workoutTitle)
                    .order("updated_at", ascending: false)
                    .execute()
                    .value
                supportsEffortColumns = true
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                do {
                    records = try await client
                        .from("client_workout_logs")
                        .select("session_id,set_id,exercise_code,exercise_name,set_number,weight_used,reps,notes,source,source_version,updated_at,completed_at")
                        .eq("client_email", value: normalizedEmail)
                        .eq("entry_date", value: entryDate)
                        .eq("workout_title", value: workoutTitle)
                        .order("updated_at", ascending: false)
                        .execute()
                        .value
                    supportsEffortColumns = false
                } catch {
                    records = try await loadRecords(
                        email: normalizedEmail,
                        workoutTitle: workoutTitle,
                        entryDate: entryDate,
                        columns: "exercise_code,exercise_name,set_number,weight_used,reps,notes"
                    )
                    supportsEffortColumns = false
                }
            }
            let sessionRecords = WorkoutSessionRestoration.recordsForLatestSession(from: records)
            remoteSessionID = sessionRecords.compactMap(\.sessionID).first
            baseRemoteUpdatedAt = sessionRecords.compactMap(\.updatedAt).max()
            completedAt = sessionRecords.compactMap(\.completedAt).max()
            let visibleRecords = sessionRecords.filter {
                !excludedExerciseCodes.contains($0.exerciseCode.uppercased())
            }
            loadedKeys = Set(visibleRecords.map(\.key))
            state = .ready
            return visibleRecords
        } catch is CancellationError {
            return []
        } catch {
            ErrorReporting.capture(error, operation: .loadWorkoutSets)
            state = .failed("Existing sets could not be loaded. You can try again before saving.")
            return []
        }
    }

    private func loadRecords(
        email: String,
        workoutTitle: String,
        entryDate: String,
        columns: String
    ) async throws -> [WorkoutLogRecord] {
        try await client
            .from("client_workout_logs")
            .select(columns)
            .eq("client_email", value: email)
            .eq("entry_date", value: entryDate)
            .eq("workout_title", value: workoutTitle)
            .order("exercise_code", ascending: true)
            .order("set_number", ascending: true)
            .execute()
            .value
    }

    func save(
        email: String,
        workoutTitle: String,
        entryDate: String,
        drafts: [WorkoutSetDraft]
    ) async -> Bool {
        if drafts.contains(where: {
            $0.setType == .timed && $0.containsEntry && $0.durationValue <= 0
        }) {
            state = .failed("Enter a duration for every timed set before saving.")
            return false
        }

        var nextExerciseOrder = 0
        var exerciseOrder: [String: Int] = [:]
        for draft in drafts where exerciseOrder[draft.exerciseCode] == nil {
            exerciseOrder[draft.exerciseCode] = nextExerciseOrder
            nextExerciseOrder += 1
        }

        let payloads = drafts.compactMap { draft -> WorkoutLogPayload? in
            guard draft.containsEntry else { return nil }

            return WorkoutLogPayload(
                sessionID: remoteSessionID ?? UUID(),
                setID: draft.id,
                workoutTemplateID: nil,
                clientEmail: email.lowercased(),
                entryDate: entryDate,
                workoutTitle: workoutTitle,
                exerciseCode: draft.exerciseCode,
                exerciseName: draft.exerciseName,
                exerciseOrder: exerciseOrder[draft.exerciseCode] ?? 0,
                setNumber: draft.setNumber,
                weightUsed: Double(draft.weight) ?? 0,
                reps: draft.setType == .timed ? nil : Double(draft.reps),
                notes: draft.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? nil
                    : draft.notes.trimmingCharacters(in: .whitespacesAndNewlines),
                source: ContinuitySync.source,
                sourceVersion: ContinuitySync.sourceVersion,
                clientUpdatedAt: ContinuityDateCoding.string(from: Date()),
                completedAt: completedAt.map(ContinuityDateCoding.string),
                effortScale: draft.validatedEffortValue == nil ? nil : draft.effortScale,
                effortValue: draft.validatedEffortValue,
                setType: draft.setType,
                durationSeconds: draft.setType == .timed ? Double(draft.duration) : nil
            )
        }

        if let invalidDraft = drafts.first(where: { $0.effortValidationMessage != nil }) {
            state = .failed(invalidDraft.effortValidationMessage ?? "Check the effort rating and try again.")
            return false
        }

        guard !payloads.isEmpty || !loadedKeys.isEmpty else {
            state = .failed("Enter weight, reps, time, a note, or effort for at least one set.")
            return false
        }

        state = .saving

        do {
            if !payloads.isEmpty {
                do {
                    try await client
                        .from("client_workout_logs")
                        .upsert(payloads, onConflict: "session_id,set_id")
                        .execute()
                } catch {
                    try await client
                        .from("client_workout_logs")
                        .upsert(
                            payloads.map(LegacyWorkoutLogPayload.init),
                            onConflict: "client_email,entry_date,workout_title,exercise_code,set_number"
                        )
                        .execute()
                }
            }

            let currentKeys = Set(
                drafts
                    .filter(\.containsEntry)
                    .map(\.logKey)
            )
            let removedKeys = loadedKeys.subtracting(currentKeys)

            for key in removedKeys {
                try await client
                    .from("client_workout_logs")
                    .delete()
                    .eq("client_email", value: email.lowercased())
                    .eq("entry_date", value: entryDate)
                    .eq("workout_title", value: workoutTitle)
                    .eq("exercise_code", value: key.exerciseCode)
                    .eq("set_number", value: key.setNumber)
                    .execute()
            }

            loadedKeys = currentKeys
            state = .saved
            return true
        } catch is CancellationError {
            return false
        } catch {
            ErrorReporting.capture(error, operation: .saveWorkoutSets)
            state = .failed("Your sets could not be saved. Check your connection and try again.")
            return false
        }
    }
}
