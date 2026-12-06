import Combine
import Foundation
import Supabase
import SwiftUI
import UIKit

extension Notification.Name {
    static let fwbGymCheckInDidChange = Notification.Name("fwbGymCheckInDidChange")
    static let fwbWorkoutGymSelectedAtCheckIn = Notification.Name("fwbWorkoutGymSelectedAtCheckIn")
}

struct WorkoutGymCheckInContext {
    var accountID: UUID? = nil
    var todayVisit: GymVisit? = nil
    var recentGymNames: [String] = []
    var loadRecentGymNames: (@MainActor () async -> Void)? = nil

    static func gymName(for visit: GymVisit?, email: String, workoutDate: Date,
                        now: Date = .now, calendar: Calendar = .current) -> String? {
        guard let visit, ContinuitySync.normalize(email: visit.clientEmail) == ContinuitySync.normalize(email: email),
              calendar.isDate(workoutDate, inSameDayAs: now),
              visit.entryDate == ReadinessCheckIn.localDateKey(for: now, calendar: calendar) else { return nil }
        return WorkoutGym.cleaned(visit.gymName)
    }

    static func isInheritedGym(_ gym: String?, defaultGym: String?) -> Bool {
        guard let gym = WorkoutGym.cleaned(gym) else { return true }
        guard let defaultGym = WorkoutGym.cleaned(defaultGym) else { return false }
        return WorkoutGym.matches(gym, selectedGym: defaultGym)
    }
}

struct WorkoutGymCheckInSelection {
    let accountID: UUID
    let loggerID: UUID?
    let activeSessionID: UUID?
    let visit: GymVisit

    func gymName(accountID: UUID?, loggerID: UUID, sessionID: UUID, email: String, workoutDate: Date,
                 now: Date = .now, calendar: Calendar = .current) -> String? {
        let matchesWorkout = activeSessionID.map { $0 == sessionID } ?? (self.loggerID == loggerID)
        guard self.accountID == accountID, matchesWorkout else { return nil }
        return WorkoutGymCheckInContext.gymName(for: visit, email: email, workoutDate: workoutDate,
                                               now: now, calendar: calendar)
    }
}

private struct WorkoutGymCheckInContextKey: EnvironmentKey {
    static let defaultValue = WorkoutGymCheckInContext()
}

extension EnvironmentValues {
    var workoutGymCheckIn: WorkoutGymCheckInContext {
        get { self[WorkoutGymCheckInContextKey.self] }
        set { self[WorkoutGymCheckInContextKey.self] = newValue }
    }
}

extension View {
    func confirmingRepeatWorkoutGym(session: Binding<WorkoutHistorySession?>, clientEmail: String,
                                    onConfirm: @escaping (WorkoutHistoryCopyPlan) -> Void) -> some View {
        modifier(RepeatWorkoutGymConfirmation(session: session, clientEmail: clientEmail, onConfirm: onConfirm))
    }
}

private struct RepeatWorkoutGymConfirmation: ViewModifier {
    @Binding var session: WorkoutHistorySession?
    let clientEmail: String
    let onConfirm: (WorkoutHistoryCopyPlan) -> Void
    @Environment(\.workoutGymCheckIn) private var gymCheckIn
    @State private var confirmedPlan: WorkoutHistoryCopyPlan?

    func body(content: Content) -> some View {
        content.sheet(item: $session, onDismiss: startConfirmedWorkout) { session in
            let previousGym = WorkoutGym.cleaned(WorkoutHistoryCopyPlan.initialGym(for: session, defaultGym: nil).name)
            let checkedInGym = WorkoutGymCheckInContext.gymName(for: gymCheckIn.todayVisit,
                                                               email: clientEmail, workoutDate: .now)
            RepeatWorkoutGymSheet(previousGym: previousGym, checkedInGym: checkedInGym) { gym in
                confirmedPlan = WorkoutHistoryCopyPlan(session: session, confirmedGym: gym)
            }
        }
    }

    private func startConfirmedWorkout() {
        guard let plan = confirmedPlan else { return }
        confirmedPlan = nil
        onConfirm(plan)
    }
}

private struct RepeatWorkoutGymSheet: View {
    let previousGym: String?
    let checkedInGym: String?
    let onConfirm: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var gym: String
    @FocusState private var isEditingGym: Bool

    init(previousGym: String?, checkedInGym: String?, onConfirm: @escaping (String) -> Void) {
        self.previousGym = previousGym
        self.checkedInGym = checkedInGym
        self.onConfirm = onConfirm
        _gym = State(initialValue: previousGym ?? checkedInGym ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Where are you training?")
                    .fwbPageTitleHighlight()
                    .font(FWBFont.title2.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .accessibilityAddTraits(.isHeader)
                Text("Confirm the gym for this workout. Your exercise history will follow that selection.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
                gymField
                if let previousGym {
                    gymChoice(previousGym, label: "Previous gym", identifier: "workout.repeatGym.previous")
                }
                if let checkedInGym, !WorkoutGym.matches(previousGym, selectedGym: checkedInGym) {
                    gymChoice(checkedInGym, label: "Today’s check-in", identifier: "workout.repeatGym.checkIn")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 4) {
                Button {
                    onConfirm(WorkoutGym.cleaned(gym) ?? "")
                    dismiss()
                } label: {
                    Label("Start Workout", systemImage: "play.fill")
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .accessibilityIdentifier("workout.repeatGym.start")
                Button("Cancel", role: .cancel) { dismiss() }
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbLime)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("workout.repeatGym.cancel")
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .background(Color.fwbBackground)
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var gymField: some View {
        HStack(spacing: 0) {
            TextField("Gym, Home, or Outdoors", text: $gym)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .focused($isEditingGym)
                .submitLabel(.done)
                .onSubmit { isEditingGym = false }
                .padding(.leading, 12)
                .accessibilityLabel("Workout gym")
                .accessibilityIdentifier("workout.repeatGym.name")
            Button {
                isEditingGym = true
            } label: {
                Image(systemName: "pencil")
                    .foregroundStyle(Color.fwbLime)
                    .frame(width: 44, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit gym")
            .accessibilityIdentifier("workout.repeatGym.edit")
        }
        .font(FWBFont.body)
        .foregroundStyle(Color.fwbWarmWhite)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
    }

    private func gymChoice(_ name: String, label: String, identifier: String) -> some View {
        let selected = WorkoutGym.matches(gym, selectedGym: name)
        return Button {
            gym = name
            isEditingGym = false
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(label)
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                    Text(name)
                        .font(FWBFont.subheadline.weight(.semibold))
                        .foregroundStyle(Color.fwbWarmWhite)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(Color.fwbLime).accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

struct GymVisit: Codable, Equatable {
    let clientEmail: String
    let entryDate: String
    let gymName: String?

    init(clientEmail: String, entryDate: String, gymName: String? = nil) {
        self.clientEmail = clientEmail
        self.entryDate = entryDate
        self.gymName = gymName
    }

    enum CodingKeys: String, CodingKey {
        case clientEmail = "client_email"
        case entryDate = "entry_date"
        case gymName = "gym_name"
    }
}

struct GymCheckInWeek: Equatable {
    let dates: [String]
    var start: String { dates[0] }
    var end: String { dates[6] }

    init(date: Date, calendar: Calendar) {
        let day = calendar.startOfDay(for: date)
        let daysSinceMonday = (calendar.component(.weekday, from: day) + 5) % 7
        let monday = calendar.date(byAdding: .day, value: -daysSinceMonday, to: day) ?? day
        dates = (0..<7).map {
            ReadinessCheckIn.localDateKey(for: calendar.date(byAdding: .day, value: $0, to: monday) ?? monday, calendar: calendar)
        }
    }
}

struct GymCheckInMonth: Equatable {
    let dates: [String]
    let leadingEmptyDays: Int
    let title: String
    var start: String { dates[0] }
    var end: String { dates[dates.count - 1] }
    var cellCount: Int { ((leadingEmptyDays + dates.count + 6) / 7) * 7 }

    init(date: Date, calendar: Calendar) {
        let first = calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
        let days = calendar.range(of: .day, in: .month, for: first) ?? 1..<2
        dates = days.map { day in
            let value = calendar.date(byAdding: .day, value: day - 1, to: first) ?? first
            return ReadinessCheckIn.localDateKey(for: value, calendar: calendar)
        }
        leadingEmptyDays = (calendar.component(.weekday, from: first) + 5) % 7
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        title = formatter.string(from: first)
    }
}

enum GymCheckInError: LocalizedError {
    case accountChanged, notConfirmed

    var errorDescription: String? {
        switch self {
        case .accountChanged: "Your sign-in changed. Sign in again to check in."
        case .notConfirmed: "Your gym check-in could not be confirmed. Please try again."
        }
    }
}

@MainActor
protocol GymCheckInBackend {
    var currentAccount: SignedInAccount? { get }
    func verifyAccount(_ account: SignedInAccount) async throws
    func visits(account: SignedInAccount, from start: String, through end: String) async throws -> [GymVisit]
    func recentNamedVisits(account: SignedInAccount, through end: String) async throws -> [GymVisit]
    func saveVisit(account: SignedInAccount, date: String, gymName: String?) async throws -> GymVisit
}

@MainActor
final class SupabaseGymCheckInBackend: GymCheckInBackend {
    private let client: SupabaseClient

    init(client: SupabaseClient = AppConfiguration.supabase) { self.client = client }

    var currentAccount: SignedInAccount? {
        guard let user = client.auth.currentUser, let email = user.email else { return nil }
        return SignedInAccount(id: user.id, email: email)
    }

    func verifyAccount(_ account: SignedInAccount) async throws {
        try requireCurrentAccount(account)
        let user = try await client.auth.user()
        guard user.id == account.id, normalized(user.email ?? "") == normalized(account.email) else {
            throw GymCheckInError.accountChanged
        }
        try requireCurrentAccount(account)
    }

    func visits(account: SignedInAccount, from start: String, through end: String) async throws -> [GymVisit] {
        try requireCurrentAccount(account)
        // One visit per day: a month plus its boundary week fits within 42 rows.
        let rows: [GymVisit] = try await client.from("client_gym_checkins")
            .select("client_email,entry_date,gym_name")
            .eq("client_email", value: normalized(account.email))
            .gte("entry_date", value: start)
            .lte("entry_date", value: end)
            .order("entry_date", ascending: true)
            .limit(42)
            .execute().value
        try requireCurrentAccount(account)
        return rows
    }

    func recentNamedVisits(account: SignedInAccount, through end: String) async throws -> [GymVisit] {
        try requireCurrentAccount(account)
        let rows: [GymVisit] = try await client.from("client_gym_checkins")
            .select("client_email,entry_date,gym_name")
            .eq("client_email", value: normalized(account.email))
            .lte("entry_date", value: end)
            .not("gym_name", operator: .is, value: "null")
            .order("entry_date", ascending: false)
            .limit(90)
            .execute().value
        try requireCurrentAccount(account)
        return rows
    }

    func profileVisits(account: SignedInAccount, through end: String) async throws -> [GymVisit] {
        try await verifyAccount(account)
        let email = normalized(account.email)
        let pageSize = 200
        var allVisits: [GymVisit] = []
        var before: String?

        while true {
            try Task.checkCancellation()
            try requireCurrentAccount(account)
            let query = client.from("client_gym_checkins")
                .select("client_email,entry_date,gym_name")
                .eq("client_email", value: email)
            // A client can check in once per day, so the oldest day on a
            // page is a stable cursor even if a new check-in is saved.
            let range = before.map { query.lt("entry_date", value: $0) } ?? query.lte("entry_date", value: end)
            let page: [GymVisit] = try await range.order("entry_date", ascending: false)
                .range(from: 0, to: pageSize - 1).execute().value
            try Task.checkCancellation()
            try requireCurrentAccount(account)
            guard page.allSatisfy({ visit in
                normalized(visit.clientEmail) == email && visit.entryDate <= end
                    && (before.map { visit.entryDate < $0 } ?? true)
            }) else { throw GymCheckInError.notConfirmed }
            allVisits.append(contentsOf: page)
            guard page.count == pageSize, let oldest = page.last else { return allVisits }
            before = oldest.entryDate
        }
    }

    func saveVisit(account: SignedInAccount, date: String, gymName: String?) async throws -> GymVisit {
        try requireCurrentAccount(account)
        let visit = GymVisit(clientEmail: normalized(account.email), entryDate: date, gymName: gymName)
        // This table deliberately has no UPDATE grant. The same insert-only,
        // conflict-ignore contract as the web app makes repeated taps/devices safe.
        try await client.from("client_gym_checkins")
            .upsert(visit, onConflict: "client_email,entry_date", returning: .minimal, ignoreDuplicates: true)
            .execute()
        try requireCurrentAccount(account)
        let rows = try await visits(account: account, from: date, through: date)
        guard let confirmed = rows.first(where: { $0.clientEmail == visit.clientEmail && $0.entryDate == visit.entryDate }) else {
            throw GymCheckInError.notConfirmed
        }
        return confirmed
    }

    private func requireCurrentAccount(_ account: SignedInAccount) throws {
        guard !account.isCoach, !normalized(account.email).isEmpty,
              let currentAccount, currentAccount.id == account.id,
              normalized(currentAccount.email) == normalized(account.email) else {
            throw GymCheckInError.accountChanged
        }
    }

    private func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

@MainActor
final class GymCheckInStore: ObservableObject {
    @Published private(set) var checkedDates: Set<String> = []
    @Published private(set) var visitsByDate: [String: GymVisit] = [:]
    @Published private(set) var today: String
    @Published private(set) var week: GymCheckInWeek
    @Published private(set) var month: GymCheckInMonth
    @Published private(set) var hasLoaded = false
    @Published private(set) var isLoading = false
    @Published private(set) var isSaving = false
    @Published private(set) var errorMessage: String?
    @Published private var recentNamedVisits: [GymVisit] = []

    let account: SignedInAccount
    let previewMode: Bool
    private let backend: any GymCheckInBackend
    private let now: () -> Date
    private let calendar: () -> Calendar
    private let notificationCenter: NotificationCenter
    private let preferences: UserDefaults
    private var isLoadingRecentNamedVisits = false
    private var didLoadRecentNamedVisits = false
    private var revision = 0

    var isCheckedInToday: Bool { checkedDates.contains(today) }
    var todayGymName: String? { visitsByDate[today]?.gymName }
    var todayVisit: GymVisit? { isCurrentAccount ? visitsByDate[today] : nil }
    var weeklyCount: Int { checkedDates.intersection(week.dates).count }
    var monthlyCount: Int { checkedDates.intersection(month.dates).count }
    var recentGymNames: [String] {
        guard isCurrentAccount else { return [] }
        let visitNames = (Array(visitsByDate.values) + recentNamedVisits)
            .filter { $0.entryDate <= today }
            .sorted { $0.entryDate > $1.entryDate }
            .compactMap { WorkoutGym.cleaned($0.gymName) }
        return WorkoutGym.history(recent: visitNames, sessionGyms: WorkoutGym.recent(for: account.email, defaults: preferences),
                                  hidden: WorkoutGym.hidden(for: account.email, defaults: preferences))
    }

    init(
        account: SignedInAccount,
        previewMode: Bool = false,
        backend: (any GymCheckInBackend)? = nil,
        now: @escaping () -> Date = Date.init,
        calendar: @escaping () -> Calendar = { .current },
        notificationCenter: NotificationCenter = .default,
        preferences: UserDefaults = .standard
    ) {
        self.account = SignedInAccount(id: account.id, email: account.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), role: account.role)
        self.previewMode = previewMode
        self.backend = backend ?? SupabaseGymCheckInBackend()
        self.now = now
        self.calendar = calendar
        self.notificationCenter = notificationCenter
        self.preferences = preferences
        let date = now()
        self.today = ReadinessCheckIn.localDateKey(for: date, calendar: calendar())
        self.week = GymCheckInWeek(date: date, calendar: calendar())
        self.month = GymCheckInMonth(date: date, calendar: calendar())
    }

    func loadRecentNamedVisits() async {
        guard !previewMode, isCurrentAccount, !didLoadRecentNamedVisits, !isLoadingRecentNamedVisits else { return }
        isLoadingRecentNamedVisits = true
        defer { isLoadingRecentNamedVisits = false }
        do {
            let day = today
            let rows = try await backend.recentNamedVisits(account: account, through: day)
            try Task.checkCancellation()
            try requireAccount()
            guard rows.allSatisfy({ $0.clientEmail == account.email && $0.entryDate <= day }) else { return }
            recentNamedVisits = rows
            didLoadRecentNamedVisits = true
        } catch {
            // The prompt can still use loaded check-ins, recent workout gyms, and a typed name.
        }
    }

    func observeConfirmedVisit(_ visit: GymVisit) {
        guard isCurrentAccount, visit.clientEmail == account.email, visit.entryDate == today else { return }
        checkedDates.insert(visit.entryDate)
        visitsByDate[visit.entryDate] = visit
    }

    func refreshIfDateChanged() async {
        let date = ReadinessCheckIn.localDateKey(for: now(), calendar: calendar())
        if date != today { await refresh() }
    }

    func refresh() async {
        guard !isSaving else { return }
        updateDate()
        guard !previewMode else {
            hasLoaded = true
            return
        }
        revision += 1
        let request = revision
        let requestedWeek = week
        let requestedMonth = month
        let requestedDates = Set(requestedWeek.dates + requestedMonth.dates)
        isLoading = true
        errorMessage = nil
        defer { if revision == request { isLoading = false } }
        do {
            try requireAccount()
            try await backend.verifyAccount(account)
            try requireAccount()
            let visits = try await backend.visits(account: account,
                from: min(requestedWeek.start, requestedMonth.start),
                through: max(requestedWeek.end, requestedMonth.end))
            try Task.checkCancellation()
            guard request == revision else { return }
            try requireAccount()
            guard visits.allSatisfy({ $0.clientEmail == account.email && requestedDates.contains($0.entryDate) }) else {
                throw GymCheckInError.notConfirmed
            }
            if ReadinessCheckIn.localDateKey(for: now(), calendar: calendar()) != today {
                isLoading = false
                await refresh()
                return
            }
            var refreshedVisits = Dictionary(uniqueKeysWithValues: visits.map { ($0.entryDate, $0) })
            // A check-in confirmed by another view can arrive while this read is in flight.
            if refreshedVisits[today] == nil { refreshedVisits[today] = visitsByDate[today] }
            checkedDates = Set(refreshedVisits.keys)
            visitsByDate = refreshedVisits
            hasLoaded = true
        } catch is CancellationError {
            // A disappearing account/view must never publish another account's result.
        } catch {
            guard request == revision else { return }
            if !isCurrentAccount { clearAccountData() }
            errorMessage = error is GymCheckInError ? error.localizedDescription : "Gym check-ins could not be loaded. Please try again."
        }
    }

    @discardableResult
    func checkIn(gymName: String? = nil) async -> Bool {
        await confirmCheckIn(gymName: gymName) != nil
    }

    func confirmCheckIn(gymName: String?) async -> GymVisit? {
        guard !previewMode, !isSaving else { return nil }
        updateDate()
        guard isCurrentAccount else {
            clearAccountData()
            errorMessage = GymCheckInError.accountChanged.localizedDescription
            return nil
        }
        guard !isCheckedInToday else { return visitsByDate[today] }
        revision += 1
        let request = revision
        let date = today
        isLoading = false
        isSaving = true
        errorMessage = nil
        defer { if revision == request { isSaving = false } }
        do {
            try requireAccount()
            try await backend.verifyAccount(account)
            try Task.checkCancellation()
            guard request == revision else { return nil }
            try requireAccount()
            let cleanedGymName = gymName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let selectedGymName = cleanedGymName.flatMap { $0.isEmpty ? nil : String($0.prefix(120)) }
            let confirmed = try await backend.saveVisit(account: account, date: date, gymName: selectedGymName)
            try Task.checkCancellation()
            guard request == revision else { return nil }
            try requireAccount()
            guard confirmed.clientEmail == account.email, confirmed.entryDate == date else {
                throw GymCheckInError.notConfirmed
            }
            checkedDates.insert(date)
            visitsByDate[date] = confirmed
            if let name = WorkoutGym.cleaned(confirmed.gymName) {
                WorkoutGym.remember(name, for: account.email, defaults: preferences)
            }
            notificationCenter.post(name: .fwbGymCheckInDidChange, object: self,
                                    userInfo: ["accountID": account.id, "visit": confirmed])
            // No workout completion, session balance, or readiness mutation occurs here.
            isSaving = false
            await refresh()
            return confirmed
        } catch is CancellationError {
            return nil
        } catch {
            guard request == revision else { return nil }
            if !isCurrentAccount { clearAccountData() }
            errorMessage = error is GymCheckInError ? error.localizedDescription : "Your gym check-in wasn't saved. Please try again."
            return nil
        }
    }

    private var isCurrentAccount: Bool {
        guard !account.isCoach, !account.email.isEmpty, let current = backend.currentAccount else { return false }
        return current.id == account.id && current.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == account.email
    }

    private func requireAccount() throws {
        guard isCurrentAccount else { throw GymCheckInError.accountChanged }
    }

    private func updateDate() {
        let date = now()
        let nextDate = ReadinessCheckIn.localDateKey(for: date, calendar: calendar())
        let nextWeek = GymCheckInWeek(date: date, calendar: calendar())
        let nextMonth = GymCheckInMonth(date: date, calendar: calendar())
        if nextWeek != week || nextMonth != month {
            checkedDates = []
            visitsByDate = [:]
            hasLoaded = false
        }
        today = nextDate
        week = nextWeek
        month = nextMonth
    }

    private func clearAccountData() {
        checkedDates = []
        visitsByDate = [:]
        recentNamedVisits = []
        didLoadRecentNamedVisits = false
        hasLoaded = false
    }
}

struct GymCheckInCard: View {
    let account: SignedInAccount
    var previewMode = false

    var body: some View {
        GymCheckInCardContent(account: account, previewMode: previewMode)
            .id("\(account.id.uuidString)|\(account.email)|\(previewMode)")
    }
}

/// Remember a dismissed gym prompt for this client and local calendar day.
struct GymCheckInPromptHistory {
    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func key(_ account: SignedInAccount) -> String {
        "fwb.gym-checkin.prompt.v1.\(account.id.uuidString.lowercased())"
    }

    func shouldPresent(account: SignedInAccount, isCheckedInToday: Bool,
                       date: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard !account.isCoach, !isCheckedInToday else { return false }
        return defaults.string(forKey: key(account)) != ReadinessCheckIn.localDateKey(for: date, calendar: calendar)
    }

    func recordPresentation(account: SignedInAccount, date: Date = Date(), calendar: Calendar = .current) {
        guard !account.isCoach else { return }
        defaults.set(ReadinessCheckIn.localDateKey(for: date, calendar: calendar), forKey: key(account))
    }
}

struct GymCheckInPromptView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.workoutGymCheckIn) private var workoutGymCheckIn
    @FocusState private var gymNameFocused: Bool
    @ObservedObject var store: GymCheckInStore
    let opensWorkouts: Bool
    let onCheckIn: () -> Void
    @State private var gymName = ""
    @State private var isConfirming = false

    var body: some View {
        ScrollView {
            promptContent
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 24)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { promptActions }
        .background(Color.fwbBackground.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isConfirming)
        .accessibilityIdentifier("gym.prompt")
        .task {
            if let loadHistory = workoutGymCheckIn.loadRecentGymNames { await loadHistory() }
            else { await store.loadRecentNamedVisits() }
        }
    }

    private var promptContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "figure.strengthtraining.traditional")
                .font(FWBFont.title.weight(.semibold))
                .foregroundStyle(.black)
                .frame(width: 56, height: 56)
                .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)
            Text("Gym check-in")
                .font(FWBFont.title2.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
            Text(opensWorkouts ? "Log today’s gym visit and open Workouts." : "Add today’s gym visit to your activity.")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: false, vertical: true)
            if !recentGymNames.isEmpty { recentGyms }
            TextField("Gym name (optional)", text: $gymName)
                .textInputAutocapitalization(.words)
                .focused($gymNameFocused)
                .padding(12)
                .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
                .accessibilityIdentifier("gym.prompt.gymName")
                .disabled(isConfirming)
        }
    }

    private var promptActions: some View {
        VStack(spacing: 4) {
            if let error = store.errorMessage {
                Text(error).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
            }
            Button { Task { await confirm() } } label: {
                Label(
                    isConfirming ? "Saving check-in…" : opensWorkouts ? "Check In & Open Workouts" : "Check In",
                    systemImage: "location.fill"
                )
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(isConfirming || store.isSaving || store.isLoading || store.isCheckedInToday)
            .accessibilityIdentifier("gym.prompt.checkIn")
            Button("Skip") { dismiss() }
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbLime)
                .frame(maxWidth: .infinity, minHeight: 44)
                .disabled(isConfirming)
                .accessibilityIdentifier("gym.prompt.dismiss")
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .background(Color.fwbBackground)
    }

    private var recentGyms: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recent gyms")
                .font(FWBFont.footnote.weight(.semibold))
                .foregroundStyle(Color.fwbMuted)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(recentGymNames, id: \.self) { name in
                        let selected = WorkoutGym.matches(gymName, selectedGym: name)
                        Button {
                            gymName = name
                            gymNameFocused = false
                        } label: {
                            Label(name, systemImage: selected ? "checkmark" : "building.2")
                                .font(FWBFont.subheadline.weight(.semibold))
                                .foregroundStyle(selected ? Color.fwbLime : Color.fwbWarmWhite)
                                .lineLimit(1)
                                .frame(maxWidth: 240)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background(Color.fwbCard, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("gym.prompt.recentGym.\(name)")
                    }
                }
            }
            .scrollIndicators(.hidden)
            .disabled(isConfirming)
        }
    }

    private var recentGymNames: [String] {
        WorkoutGym.history(recent: workoutGymCheckIn.recentGymNames, sessionGyms: store.recentGymNames.map(Optional.some))
    }

    private func confirm() async {
        guard !isConfirming else { return }
        isConfirming = true
        defer { isConfirming = false }
        gymNameFocused = false
        guard await store.checkIn(gymName: gymName) else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onCheckIn()
    }
}

private struct GymCheckInCardContent: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.clientMotionDisabled) private var clientMotionDisabled
    private let previewReduceMotion: Bool
    private var reduceMotion: Bool { systemReduceMotion || previewReduceMotion || clientMotionDisabled }
    @StateObject private var store: GymCheckInStore
    @State private var isCelebrating = false
    @State private var isPulsing = false
    @State private var haloProgress: CGFloat = 0
    @State private var isMonthExpanded = false
    @State private var gymName = ""
    private let dayTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    init(account: SignedInAccount, previewMode: Bool, backend: (any GymCheckInBackend)? = nil, previewReduceMotion: Bool = false) {
        self.previewReduceMotion = previewReduceMotion
        _store = StateObject(wrappedValue: GymCheckInStore(account: account, previewMode: previewMode, backend: backend))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(FWBFont.title2.weight(.semibold))
                    .foregroundStyle(.black)
                    .frame(width: 46, height: 46)
                    .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: 12))
                    .scaleEffect(isPulsing ? 1.12 : 1)
                    .rotationEffect(.degrees(isPulsing ? -5 : 0))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text("GYM CHECK-IN")
                        .font(FWBFont.caption.weight(.bold))
                        .tracking(1)
                        .foregroundStyle(Color.fwbLime)
                    Text(store.isCheckedInToday ? "You showed up today" : "Made it to the gym?")
                        .font(FWBFont.title3.weight(.bold))
                        .foregroundStyle(Color.fwbWarmWhite)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("Track your gym visits, one day at a time.")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
            if store.isCheckedInToday, let savedGym = store.todayGymName {
                Text("Checked in at \(savedGym)")
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbLime)
            }

            HStack {
                Text(isMonthExpanded ? store.month.title : "This Week")
                    .font(FWBFont.subheadline.weight(.semibold))
                Spacer()
                if store.isLoading && !store.hasLoaded {
                    ProgressView().tint(.fwbLime)
                } else {
                    let count = isMonthExpanded ? store.monthlyCount : store.weeklyCount
                    Text(store.hasLoaded ? "\(count) gym \(count == 1 ? "visit" : "visits")" : "—")
                        .font(FWBFont.subheadline.weight(.semibold))
                        .foregroundStyle(Color.fwbLime)
                        .scaleEffect(isPulsing ? 1.08 : 1, anchor: .trailing)
                }
            }
            if isMonthExpanded {
                monthCalendar
            } else {
                weekStrip
            }

            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                    isMonthExpanded.toggle()
                }
            } label: {
                HStack {
                    Image(systemName: "calendar")
                    Text(isMonthExpanded ? "Show This Week" : "View Full Month")
                    Spacer()
                    Image(systemName: isMonthExpanded ? "chevron.up" : "chevron.down")
                }
                .font(FWBFont.footnote.weight(.semibold))
                .foregroundStyle(Color.fwbLime)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isMonthExpanded ? "Month expanded" : "Week view")
            .accessibilityIdentifier("gym.calendar.toggle")

            if !store.isCheckedInToday {
                TextField("Gym name (optional)", text: $gymName)
                    .textInputAutocapitalization(.words)
                    .padding(12)
                    .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
                    .accessibilityIdentifier("gym.checkIn.gymName")
            }

            Button {
                Task {
                    guard await store.checkIn(gymName: gymName) else { return }
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    UIAccessibility.post(notification: .announcement, argument: "Gym check-in complete. You showed up today.")
                    guard !reduceMotion else { return }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.68)) {
                        isCelebrating = true
                    }
                }
            } label: {
                Label(store.isSaving ? "Saving check-in…" : store.isCheckedInToday ? "Checked in today" : "Gym check-in",
                      systemImage: store.isCheckedInToday ? "checkmark.circle.fill" : "location.circle")
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .scaleEffect(isPulsing ? 1.015 : 1)
            .disabled(store.previewMode || store.isSaving || store.isLoading || store.isCheckedInToday)
            .accessibilityIdentifier("gym.checkIn")

            if let error = store.errorMessage {
                Text(error).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
                Button("Retry") { Task { await store.refresh() } }
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbLime)
                    .frame(minHeight: 44)
            } else if store.previewMode {
                Text("Gym check-in is available when signed in as a client.")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
        .overlay {
            if isCelebrating {
                GymCheckInCelebration(haloProgress: haloProgress, reduceMotion: reduceMotion)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.72).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .task { await store.refresh() }
        .task(id: isCelebrating) {
            guard isCelebrating else { return }
            if !reduceMotion {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.55)) { isPulsing = true }
                withAnimation(.easeOut(duration: 0.9)) { haloProgress = 1 }
            }
            do {
                try await Task.sleep(for: .milliseconds(280))
                withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.6)) { isPulsing = false }
                try await Task.sleep(for: .milliseconds(1520))
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { isCelebrating = false }
                haloProgress = 0
            } catch {
                isPulsing = false
                haloProgress = 0
                isCelebrating = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbForegroundRefresh)) { _ in
            Task { await store.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbGymCheckInDidChange)) { notification in
            guard notification.userInfo?["accountID"] as? UUID == store.account.id,
                  notification.object as? GymCheckInStore !== store else { return }
            Task { await store.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            Task { await store.refresh() }
        }
        .onReceive(dayTimer) { _ in Task { await store.refreshIfDateChanged() } }
        .accessibilityIdentifier("gym.dashboardCard")
    }

    private var weekStrip: some View {
        HStack(spacing: 6) {
            ForEach(Array(store.week.dates.enumerated()), id: \.element) { index, date in
                VStack(spacing: 8) {
                    Text(["M", "T", "W", "T", "F", "S", "S"][index])
                        .font(FWBFont.caption.weight(.semibold))
                        .foregroundStyle(Color.fwbMuted)
                    Image(systemName: store.checkedDates.contains(date) ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(store.checkedDates.contains(date) ? Color.fwbLime : Color.fwbLine)
                        .scaleEffect(isPulsing && date == store.today ? 1.18 : 1)
                        .overlay {
                            if isCelebrating && date == store.today && !reduceMotion {
                                Circle()
                                    .stroke(Color.fwbLime, lineWidth: 2)
                                    .scaleEffect(0.8 + haloProgress * 1.1)
                                    .opacity(Double(1 - haloProgress))
                                    .accessibilityHidden(true)
                            }
                        }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(date): \(store.checkedDates.contains(date) ? "gym check-in" : "no gym check-in")")
            }
        }
    }

    private var monthCalendar: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 8) {
            ForEach(Array(["M", "T", "W", "T", "F", "S", "S"].enumerated()), id: \.offset) { _, label in
                Text(label)
                    .font(FWBFont.caption.weight(.semibold))
                    .foregroundStyle(Color.fwbMuted)
                    .accessibilityHidden(true)
            }
            ForEach(0..<store.month.cellCount, id: \.self) { cell in
                let index = cell - store.month.leadingEmptyDays
                if store.month.dates.indices.contains(index) {
                    monthDay(date: store.month.dates[index], number: index + 1)
                } else {
                    Color.clear.frame(height: 40).accessibilityHidden(true)
                }
            }
        }
        .accessibilityIdentifier("gym.calendar.month")
    }

    private func monthDay(date: String, number: Int) -> some View {
        let checked = store.checkedDates.contains(date)
        let isToday = date == store.today
        return VStack(spacing: 1) {
            Text("\(number)")
                .font(FWBFont.footnote.weight(isToday || checked ? .bold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if checked {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
            }
        }
        .foregroundStyle(checked ? Color.fwbBrandPrimaryInk : date > store.today ? Color.fwbMuted : Color.fwbWarmWhite)
        .frame(maxWidth: .infinity, minHeight: 40)
        .background(checked ? Color.fwbAccentFill : Color.clear, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isToday ? Color.fwbLime : Color.fwbLine.opacity(0.45), lineWidth: isToday ? 2 : 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(date)\(isToday ? ", today" : ""): \(checked ? "gym check-in" : date > store.today ? "upcoming" : "no gym check-in")")
    }
}

private struct GymCheckInCelebration: View {
    let haloProgress: CGFloat
    let reduceMotion: Bool

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark")
                .font(.system(size: 34, weight: .black))
                .foregroundStyle(Color.black)
                .frame(width: 74, height: 74)
                .background(Color.fwbAccentFill, in: Circle())
                .overlay { Circle().stroke(Color.black, lineWidth: 3) }
                .overlay {
                    if !reduceMotion {
                        Circle()
                            .stroke(Color.fwbLime, lineWidth: 3)
                            .scaleEffect(1 + haloProgress * 0.6)
                            .opacity(Double(1 - haloProgress))
                            .accessibilityHidden(true)
                    }
                }
                .shadow(color: Color.black.opacity(0.25), radius: 14, y: 7)
            Text("CHECKED IN!")
                .font(FWBFont.headline.weight(.black))
                .foregroundStyle(Color.fwbWarmWhite)
        }
        .padding(24)
        .background(Color.fwbInkDeep.opacity(0.94), in: RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Gym check-in complete")
        .accessibilityIdentifier("gym.celebration")
    }
}

#if DEBUG
/// Exercises the real card and save-success animation with in-memory visits only.
struct GymCheckInAnimationAuditView: View {
    private static let account = SignedInAccount(id: UUID(uuidString: "D1200000-0000-4000-8000-000000000001")!, email: "gym-animation@example.invalid")
    @State private var replayID = UUID()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    GymCheckInCardContent(
                        account: Self.account,
                        previewMode: false,
                        backend: GymCheckInAuditBackend(account: Self.account),
                        previewReduceMotion: ProcessInfo.processInfo.arguments.contains("--reduce-motion-audit")
                    )
                        .id(replayID)
                    Text("Animation Preview · No Account Data Is Saved")
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                    Button("Replay Check-In") { replayID = UUID() }
                        .buttonStyle(FWBSecondaryButtonStyle())
                        .accessibilityIdentifier("gym.animation.replay")
                }.padding(16)
            }
            .navigationTitle("Gym Check-In")
            .background(Color.fwbBackground)
        }
        .preferredColorScheme(.dark)
    }
}

@MainActor
final class GymCheckInAuditBackend: GymCheckInBackend {
    let currentAccount: SignedInAccount?
    private var rows: [GymVisit]

    init(account: SignedInAccount) {
        currentAccount = account
        let today = ReadinessCheckIn.localDateKey()
        rows = GymCheckInWeek(date: Date(), calendar: .current).dates.filter { $0 < today }.prefix(3).map {
            GymVisit(clientEmail: account.email, entryDate: $0)
        }
    }

    func verifyAccount(_ account: SignedInAccount) async throws {}
    func visits(account: SignedInAccount, from start: String, through end: String) async throws -> [GymVisit] {
        rows.filter { $0.entryDate >= start && $0.entryDate <= end }
    }
    func recentNamedVisits(account: SignedInAccount, through end: String) async throws -> [GymVisit] {
        rows.filter { $0.entryDate <= end && $0.gymName != nil }
    }
    func saveVisit(account: SignedInAccount, date: String, gymName: String?) async throws -> GymVisit {
        try await Task.sleep(for: .milliseconds(350))
        if ProcessInfo.processInfo.arguments.contains("--gym-checkin-failure-audit") {
            throw GymCheckInError.notConfirmed
        }
        let visit = GymVisit(clientEmail: account.email, entryDate: date, gymName: gymName)
        rows.append(visit)
        return visit
    }
}
#endif
