import Foundation
import Supabase

/// Authentication stays in Supabase's Keychain-backed storage. This boundary
/// makes restoration and auth-event races testable without real credentials.
@MainActor
protocol SessionAuthenticating {
    var currentSession: Session? { get }
    var authStateChanges: AsyncStream<(event: AuthChangeEvent, session: Session?)> { get }
    func validSession() async throws -> Session
    func signIn(email: String, password: String) async throws -> Session
    func resetPassword(email: String) async throws
    func signOut() async throws
}

@MainActor
private struct SupabaseSessionAuthentication: SessionAuthenticating {
    let client: SupabaseClient

    var currentSession: Session? { client.auth.currentSession }
    var authStateChanges: AsyncStream<(event: AuthChangeEvent, session: Session?)> {
        client.auth.authStateChanges
    }

    func validSession() async throws -> Session { try await client.auth.session }
    func signIn(email: String, password: String) async throws -> Session {
        try await client.auth.signIn(email: email, password: password)
    }
    func resetPassword(email: String) async throws {
        try await client.auth.resetPasswordForEmail(email, redirectTo: AppConfiguration.passwordResetURL)
    }
    func signOut() async throws {
        // Signing out of this phone should not sign the client out of the web app.
        // The SDK removes local credentials before it makes the logout request.
        try await client.auth.signOut(scope: .local)
    }
}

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

    private let authentication: any SessionAuthenticating
    private let prepareForSignOut: () async -> Void
    private var didRestore = false
    private var authObservationTask: Task<Void, Never>?
    private var generation = 0
    private var acceptsSessionEvents = true
    private var isSigningIn = false
    private var isRefreshing = false
    private var pendingSessionCleanups = 0

    convenience init(client: SupabaseClient = AppConfiguration.supabase) {
        self.init(authentication: SupabaseSessionAuthentication(client: client), prepareForSignOut: {
            RestTimerNotificationManager.shared.cancel()
            await PushRegistrationCoordinator.shared.deactivateCurrentDeviceToken()
        })
    }

    init(authentication: any SessionAuthenticating, prepareForSignOut: @escaping () async -> Void = {}) {
        self.authentication = authentication
        self.prepareForSignOut = prepareForSignOut
    }

#if DEBUG
    convenience init(previewAccount: SignedInAccount, client: SupabaseClient = AppConfiguration.supabase) {
        self.init(client: client)
        state = .signedIn(previewAccount)
        didRestore = true
    }
#endif

    deinit {
        authObservationTask?.cancel()
    }

    func restoreSession() async {
        guard !didRestore else { return }
        didRestore = true
        observeAuthentication()

        // Restore the account shell from the SDK's secure storage immediately.
        // An expired access token is refreshed for requests; a temporary loss of
        // connectivity must not turn a remembered session into a signed-out UI.
        guard let storedSession = authentication.currentSession else {
            state = .signedOut
            return
        }
        apply(session: storedSession)
        await refreshSession()
    }

    func refreshSession() async {
        guard case .signedIn = state, !isRefreshing, acceptsSessionEvents else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let requestGeneration = generation

        do {
            // Supabase refreshes only when needed and already runs auto-refresh.
            // Avoid rotating refresh tokens every time the app becomes active.
            let session = try await authentication.validSession()
            guard requestGeneration == generation, !Task.isCancelled else { return }
            apply(session: session)
        } catch {
            guard requestGeneration == generation, !Task.isCancelled else { return }
            if Self.requiresSignIn(error) {
                invalidateSession()
                try? await clearStoredSession()
            }
            // Other failures leave the local account available. Network requests
            // still require valid server authentication and can be retried later.
        }
    }

    func signIn(email: String, password: String) async {
        guard !isSubmitting else { return }
        guard !isRefreshing, pendingSessionCleanups == 0 else {
            message = "Finishing your previous session. Please try again in a moment."
            return
        }
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedEmail.isEmpty, !password.isEmpty else {
            message = "Enter your email and password."
            return
        }

        observeAuthentication()
        generation += 1
        let requestGeneration = generation
        acceptsSessionEvents = false
        isSigningIn = true
        isSubmitting = true
        message = nil
        defer {
            isSigningIn = false
            isSubmitting = false
        }

        do {
            let session = try await authentication.signIn(email: normalizedEmail, password: password)
            guard requestGeneration == generation, !Task.isCancelled else { return }
            acceptsSessionEvents = true
            apply(session: session)
        } catch {
            guard requestGeneration == generation, !Task.isCancelled else { return }
            message = "That email or password did not work. Please try again."
        }
    }

    func sendPasswordReset(email: String) async {
        guard !isSubmitting else { return }
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedEmail.isEmpty else {
            message = "Enter your email first, then request a reset link."
            return
        }

        isSubmitting = true
        message = nil
        defer { isSubmitting = false }

        do {
            try await authentication.resetPassword(email: normalizedEmail)
            message = "If that account exists, a password reset link was sent."
        } catch {
            message = "The reset link could not be sent. Please try again."
        }
    }

    func signOut() async {
        guard !isSubmitting else { return }
        isSubmitting = true
        message = nil
        generation += 1
        acceptsSessionEvents = false
        state = .signedOut
        defer { isSubmitting = false }

        await prepareForSignOut()
        do {
            try await clearStoredSession()
        } catch {
            message = "You were signed out on this device."
        }
    }

    private func observeAuthentication() {
        guard authObservationTask == nil else { return }
        let events = authentication.authStateChanges
        authObservationTask = Task { [weak self] in
            for await change in events {
                guard !Task.isCancelled else { break }
                await self?.handleAuthChange(change.event)
            }
        }
    }

    private func handleAuthChange(_ event: AuthChangeEvent) async {
        switch event {
        case .initialSession:
            // restoreSession reads currentSession directly. A delayed initial
            // event must not overwrite a more recent sign-in or sign-out.
            return
        case .signedOut, .userDeleted:
            // Auth events are buffered. Ignore an old sign-out if a newer
            // authenticated session has already replaced it in secure storage.
            guard authentication.currentSession == nil || event == .userDeleted else { return }
            if acceptsSessionEvents {
                invalidateSession()
            }
            if event == .userDeleted, authentication.currentSession != nil {
                try? await clearStoredSession()
            }
        case .signedIn, .tokenRefreshed, .userUpdated, .passwordRecovery, .mfaChallengeVerified:
            guard !isSigningIn else { return }
            guard acceptsSessionEvents else {
                // An SDK refresh can finish after explicit sign-out. Remove its
                // late credentials so a relaunch cannot resurrect that session.
                if authentication.currentSession != nil {
                    try? await clearStoredSession()
                }
                return
            }
            // Use the latest stored session, not the possibly stale event value.
            if let session = authentication.currentSession {
                if case .signedIn(let account) = state, account.id != session.user.id {
                    // A refresh for an old account must never switch the open UI
                    // to another client's data after an account change.
                    invalidateSession()
                    try? await clearStoredSession()
                    return
                }
                apply(session: session)
            }
        }
    }

    private func clearStoredSession() async throws {
        pendingSessionCleanups += 1
        defer { pendingSessionCleanups -= 1 }
        try await authentication.signOut()
    }

    private func invalidateSession() {
        generation += 1
        acceptsSessionEvents = false
        state = .signedOut
        message = "Please sign in again to continue."
    }

    private static func requiresSignIn(_ error: Error) -> Bool {
        guard let authError = error as? AuthError else { return false }
        return [
            ErrorCode.sessionNotFound, .sessionExpired, .refreshTokenNotFound,
            .refreshTokenAlreadyUsed, .userNotFound, .userBanned
        ].contains(authError.errorCode)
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

        state = .signedIn(SignedInAccount(id: session.user.id, email: email))
        message = nil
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

enum WorkoutHistoryDeletionTarget: Equatable, Encodable {
    case session(UUID)
    case rows([UUID])

    init?(_ session: WorkoutHistorySession) {
        guard !session.records.isEmpty,
              session.records.allSatisfy({ $0.hasSessionIdentity && $0.entryDate == session.entryDate && $0.workoutTitle == session.workoutTitle }) else { return nil }
        if let id = session.sessionID {
            guard session.records.allSatisfy({ $0.sessionID == id }) else { return nil }
            self = .session(id)
        } else {
            let ids = session.records.compactMap(\.rowID)
            guard ids.count == session.records.count, Set(ids).count == ids.count else { return nil }
            self = .rows(ids.sorted { $0.uuidString < $1.uuidString })
        }
    }

    func includes(_ record: WorkoutHistoryRecord) -> Bool {
        switch self {
        case .session(let id): return record.sessionID == id
        case .rows(let ids): return record.rowID.map { ids.contains($0) } ?? false
        }
    }

    enum CodingKeys: String, CodingKey { case sessionID = "p_session_id", logIDs = "p_log_ids" }
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .session(let id): try container.encode(id, forKey: .sessionID)
        case .rows(let ids): try container.encode(ids, forKey: .logIDs)
        }
    }
}

struct WorkoutHistoryDeletionResult: Decodable {
    let deletedCount: Int
    let sessionID: UUID?
    enum CodingKeys: String, CodingKey { case deletedCount = "deleted_count", sessionID = "session_id" }
}

enum WorkoutHistoryDeletionError: Error {
    case differentAccount, unknownIdentity, unconfirmed
}

@MainActor
protocol WorkoutHistoryDeletionService {
    func delete(_ target: WorkoutHistoryDeletionTarget, email: String) async throws -> WorkoutHistoryDeletionResult
}

@MainActor
final class SupabaseWorkoutHistoryDeletionService: WorkoutHistoryDeletionService {
    private let client: SupabaseClient
    private let accountEmail: (@MainActor () async throws -> String)?
    init(client: SupabaseClient = AppConfiguration.supabase,
         accountEmail: (@MainActor () async throws -> String)? = nil) {
        self.client = client
        self.accountEmail = accountEmail
    }

    func delete(_ target: WorkoutHistoryDeletionTarget, email: String) async throws -> WorkoutHistoryDeletionResult {
        let authenticatedEmail: String
        if let accountEmail { authenticatedEmail = try await accountEmail() }
        else { authenticatedEmail = try await client.auth.session.user.email ?? "" }
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedEmail.isEmpty,
              authenticatedEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedEmail else {
            throw WorkoutHistoryDeletionError.differentAccount
        }
        let result: WorkoutHistoryDeletionResult = try await client
            .rpc("delete_client_workout_session", params: target).execute().value
        guard result.deletedCount >= 0, result.sessionID != nil else { throw WorkoutHistoryDeletionError.unconfirmed }
        if case .session(let id) = target, result.sessionID != id { throw WorkoutHistoryDeletionError.unconfirmed }
        return result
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
    @Published private(set) var deletingSessionID: String?
    @Published private(set) var deletionError: String?
    @Published private(set) var deletionNotice: String?
    private var loadRevision = UUID()
    private var locallyDeletedSessionIDs: Set<UUID> = []

    private let client: SupabaseClient
    private let cache: WorkoutHistoryCache
    private let offlineRepository: OfflineWorkoutRepository
    private let deletionService: WorkoutHistoryDeletionService
    private let refreshPending: @MainActor () async -> Void

    init(client: SupabaseClient = AppConfiguration.supabase,
         deletionService: WorkoutHistoryDeletionService? = nil,
         offlineRepository: OfflineWorkoutRepository = .shared,
         cacheURL: URL? = nil,
         refreshPending: @escaping @MainActor () async -> Void = { await WorkoutOfflineSyncStore.shared.refreshPendingCount() }) {
        self.client = client
        self.deletionService = deletionService ?? SupabaseWorkoutHistoryDeletionService(client: client)
        self.offlineRepository = offlineRepository
        self.refreshPending = refreshPending
        self.cache = cacheURL.map { WorkoutHistoryCache(fileURL: $0) } ?? .shared
    }

    func dismissDeletionError() { deletionError = nil }

    @discardableResult
    func delete(_ session: WorkoutHistorySession, email: String) async -> Bool {
        guard deletingSessionID == nil else { return false }
        guard let target = WorkoutHistoryDeletionTarget(session) else {
            deletionError = "This log needs to be refreshed before it can be deleted. Pull down to refresh, then try again."
            return false
        }
        deletingSessionID = session.id
        deletionError = nil
        deletionNotice = nil
        // A load started before deletion must not replace the list with stale rows.
        loadRevision = UUID()
        defer { deletingSessionID = nil }
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        do {
            let result = try await deletionService.delete(target, email: normalizedEmail)
            if let id = result.sessionID { locallyDeletedSessionIDs.insert(id) }
            sessions.removeAll { saved in
                saved.records.contains(where: target.includes)
                    || (saved.sessionID.map { locallyDeletedSessionIDs.contains($0) } ?? false)
            }
            state = .loaded
            deletionNotice = "Workout deleted from your logs."
            // The server already deleted the log and rejects any stale writes.
            // Clean local recovery after confirmation, so failed requests retain data.
            do {
                if let id = result.sessionID {
                    try await offlineRepository.markDeleted(sessionID: id, email: normalizedEmail)
                }
                let cached = await cache.records(email: normalizedEmail)
                try await cache.store(cached.filter { record in
                    !target.includes(record) && !(record.sessionID.map { locallyDeletedSessionIDs.contains($0) } ?? false)
                }, email: normalizedEmail)
            } catch {
                ErrorReporting.capture(error, operation: .deleteWorkoutHistory)
            }
            await refreshPending()
            NotificationCenter.default.post(name: .fwbForegroundRefresh, object: nil)
            return true
        } catch {
            ErrorReporting.capture(error, operation: .deleteWorkoutHistory)
            deletionError = error is WorkoutHistoryDeletionError
                ? "Your account or this log changed. Refresh your logs and try again."
                : "The workout could not be deleted. Check your connection and try again."
            if state == .loading { state = .loaded }
            return false
        }
    }

    func loadIfNeeded(email: String) async {
        guard state == .idle else { return }
        await reload(email: email)
    }

    func reload(email: String) async {
        guard deletingSessionID == nil else { return }
        let revision = UUID()
        loadRevision = revision
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedEmail.isEmpty else {
            state = .failed("Your account email is missing. Sign in again and retry.")
            return
        }

        state = .loading
        locallyDeletedSessionIDs.formUnion(await offlineRepository.deletedSessionIDs(email: normalizedEmail))
        let cachedRecords = await cache.records(email: normalizedEmail).filter { record in
            !(record.sessionID.map { locallyDeletedSessionIDs.contains($0) } ?? false)
        }
        guard loadRevision == revision else { return }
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

            guard loadRevision == revision else { return }
            allRecords.removeAll { record in record.sessionID.map { locallyDeletedSessionIDs.contains($0) } ?? false }
            sessions = Self.makeSessions(from: allRecords)
            try? await cache.store(allRecords, email: normalizedEmail)
            guard loadRevision == revision else { return }
            state = .loaded
        } catch is CancellationError {
            return
        } catch {
            guard loadRevision == revision else { return }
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
                    "id,session_id,set_id,entry_date,workout_title,exercise_code,exercise_name,exercise_order,set_number,weight_used,reps,notes,source,source_version,updated_at,completed_at,effort_scale,effort_value,set_type,duration_seconds"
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
                        "id,session_id,set_id,entry_date,workout_title,exercise_code,exercise_name,set_number,weight_used,reps,notes,source,source_version,updated_at,completed_at"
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
                    .select("id,entry_date,workout_title,exercise_code,exercise_name,set_number,weight_used,reps,notes")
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
