import Foundation
import Supabase
import SwiftUI
import UIKit
import UserNotifications

struct ClientNotification: Codable, Identifiable, Equatable {
    let id: UUID
    let userID: UUID
    let kind: String
    let title: String
    let body: String
    let createdAt: String
    var readAt: String?
    let webURL: String?

    init(id: UUID, userID: UUID, kind: String, title: String, body: String, createdAt: String, readAt: String?, webURL: String? = nil) {
        self.id = id; self.userID = userID; self.kind = kind
        self.title = title; self.body = body; self.createdAt = createdAt
        self.readAt = readAt; self.webURL = webURL
    }

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case kind
        case title
        case body
        case createdAt = "created_at"
        case readAt = "read_at"
        case webURL = "web_url"
    }

    var isUnread: Bool { readAt == nil }

    var isDirectMessageReply: Bool {
        category == .coachReply && webURL == "/client-dashboard.html?messages=1"
    }

    var isSquadRequest: Bool {
        kind == "general" && webURL == "/client-dashboard.html?tab=community&squad=1"
    }

    var isSpotterRequest: Bool {
        kind == "general" && webURL == "/client-spotter.html#requests"
    }

    var isSpotterMatch: Bool {
        kind == "general" && webURL == "/client-spotter.html#matches"
    }

    func opensFitnessGoals(for account: SignedInAccount) -> Bool {
        !account.isCoach && userID == account.id && kind == "general"
            && webURL == "/client-dashboard.html?tab=profile&fitness_goals=1"
    }

    func opensFeedback(for account: SignedInAccount) -> Bool {
        !account.isCoach && userID == account.id && kind == "general"
            && webURL == "/client-dashboard.html?tab=profile&feedback=1"
    }

    func weeklyCoachingURL(for account: SignedInAccount) -> URL? {
        guard !account.isCoach, userID == account.id, kind == "general",
              let webURL,
              let expected = webURL.range(of: #"^/weekly-coaching[.]html[?]week=[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression),
              expected == webURL.startIndex..<webURL.endIndex else { return nil }
        return URL(string: "https://gruntr.app" + webURL)
    }

    func opensWorkoutUnwrapped(for account: SignedInAccount) -> Bool {
        !account.isCoach && userID == account.id && category == .coachReply
            && webURL == "/workout-unwrapped.html"
    }

    func opensSquadRequests(for account: SignedInAccount) -> Bool {
        !account.isCoach && userID == account.id && isSquadRequest
    }

    func opensSpotterRequests(for account: SignedInAccount) -> Bool {
        !account.isCoach && userID == account.id && isSpotterRequest
    }

    func opensSpotter(for account: SignedInAccount) -> Bool {
        opensSpotterRequests(for: account) || (!account.isCoach && userID == account.id && isSpotterMatch)
    }

    var category: ClientNotificationCategory {
        if isSquadRequest { return .squadRequest }
        if isSpotterMatch { return .spotterMatch }
        if isSpotterRequest { return .spotterRequest }
        return ClientNotificationCategory(rawValue: kind) ?? .general
    }

    var relativeDateLabel: String {
        guard let date = NotificationDateParser.date(from: createdAt) else { return "Recently" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

struct SpotterNotificationRoute: Equatable {
    let id = UUID()
    let opensSavedInterests: Bool
}

enum ClientNotificationCategory: String, CaseIterable {
    case coachReply = "coach_reply"
    case programUpdate = "program_update"
    case workoutReminder = "workout_reminder"
    case achievement
    case weeklyCheckIn = "weekly_check_in"
    case monthlyReport = "monthly_report"
    case squadRequest = "squad_request"
    case spotterRequest = "spotter_request"
    case spotterMatch = "spotter_match"
    case general

    var label: String {
        switch self {
        case .coachReply: "Coach reply"
        case .programUpdate: "Program update"
        case .workoutReminder: "Workout reminder"
        case .achievement: "Achievement"
        case .weeklyCheckIn: "Weekly check-in"
        case .monthlyReport: "Monthly report"
        case .squadRequest: "Squad request"
        case .spotterRequest: "Spotter request"
        case .spotterMatch: "Spotter match"
        case .general: "\(FWBBrand.productName) update"
        }
    }

    var icon: String {
        switch self {
        case .coachReply: "bubble.left.and.bubble.right.fill"
        case .programUpdate: "list.clipboard.fill"
        case .workoutReminder: "figure.strengthtraining.traditional"
        case .achievement: "trophy.fill"
        case .weeklyCheckIn: "checklist"
        case .monthlyReport: "chart.bar.doc.horizontal"
        case .squadRequest, .spotterRequest: "person.badge.plus"
        case .spotterMatch: "link"
        case .general: "bell.fill"
        }
    }
}

@MainActor
final class SquadNotificationTapRouter {
    static let shared = SquadNotificationTapRouter()
    private var pendingID: UUID?

    nonisolated static func candidateID(_ payload: [AnyHashable: Any]) -> UUID? {
        // APNs carries only an ID and kind. The owning inbox row must supply the action.
        guard payload["kind"] as? String == "general", let id = payload["notification_id"] as? String else { return nil }
        return UUID(uuidString: id)
    }

    func enqueue(_ id: UUID) {
        pendingID = id
        NotificationCenter.default.post(name: .fwbSquadNotificationTap, object: nil)
    }

    func consume() -> UUID? {
        defer { pendingID = nil }
        return pendingID
    }
}

private enum NotificationDateParser {
    static func date(from value: String) -> Date? {
        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractionalFormatter.date(from: value) {
            return date
        }

        return ISO8601DateFormatter().date(from: value)
    }
}

private struct NotificationReadUpdate: Encodable {
    let readAt: String

    enum CodingKeys: String, CodingKey {
        case readAt = "read_at"
    }
}

@MainActor
final class NotificationInboxStore: ObservableObject {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    @Published private(set) var state: LoadState = .idle
    @Published private(set) var notifications: [ClientNotification]
    @Published private(set) var localWeeklyReminder: ClientNotification?
    private var localWeeklyReminderWeek: String?

    private let accountID: UUID
    private let client: SupabaseClient
    private let defaults: UserDefaults
    private var pendingReadIDs: Set<UUID>
    private var lastHydratedAt: Date = .distantPast

    init(
        accountID: UUID,
        client: SupabaseClient = AppConfiguration.supabase,
        defaults: UserDefaults = .standard,
        previewNotifications: [ClientNotification] = []
    ) {
        self.accountID = accountID
        self.client = client
        self.defaults = defaults

        let cached = Self.loadCachedNotifications(accountID: accountID, defaults: defaults)
        notifications = previewNotifications.isEmpty ? cached : previewNotifications
        pendingReadIDs = Self.loadPendingReadIDs(accountID: accountID, defaults: defaults)
        state = previewNotifications.isEmpty ? .idle : .loaded
        lastHydratedAt = cachedAt
    }

    var inboxNotifications: [ClientNotification] {
        guard let reminder = localWeeklyReminder else { return notifications }
        return ([reminder] + notifications).sorted { $0.createdAt > $1.createdAt }
    }

    var unreadCount: Int { inboxNotifications.filter(\.isUnread).count }

    func updates(excludingMessageReplies: Bool) -> [ClientNotification] {
        inboxNotifications.filter { !excludingMessageReplies || !$0.isDirectMessageReply }
    }

    func badgeUnreadCount(messages: MessagingInboxStore) -> Int {
        updates(excludingMessageReplies: messages.hasLoaded).filter(\.isUnread).count + messages.socialUnreadCount
    }

    func setLocalWeeklyReminder(week: String, date: Date) {
        let key = MondayCheckInReminder.key(accountID: accountID, purpose: "notification")
        let readKey = MondayCheckInReminder.key(accountID: accountID, purpose: "read")
        let saved = defaults.stringArray(forKey: key) ?? []
        let id = (saved.first == week ? saved.dropFirst().first.flatMap(UUID.init(uuidString:)) : nil) ?? UUID()
        let monday = WeeklyCheckInDate.weekStart(for: date)
        let deliveryDate = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: monday) ?? date
        let timestamp = ISO8601DateFormatter().string(from: deliveryDate)
        let reminder = ClientNotification(id: id, userID: accountID, kind: ClientNotificationCategory.weeklyCheckIn.rawValue,
            title: "Weekly coach check-in", body: "Take a moment to complete this week’s check-in.",
            createdAt: timestamp, readAt: defaults.string(forKey: readKey) == week ? timestamp : nil)
        if saved.first != week || saved.dropFirst().first != id.uuidString {
            defaults.set([week, id.uuidString], forKey: key)
        }
        localWeeklyReminderWeek = week
        if localWeeklyReminder != reminder { localWeeklyReminder = reminder }
    }

    func clearLocalWeeklyReminder(week: String? = nil) {
        guard week == nil || localWeeklyReminderWeek == week, localWeeklyReminder != nil else { return }
        localWeeklyReminder = nil
        localWeeklyReminderWeek = nil
    }

    func loadIfNeeded() async {
        guard state == .idle else { return }
        await reload()
    }

    func refreshOnOpen(for account: SignedInAccount?) async {
        if account?.id == accountID, client.auth.currentUser?.id == accountID {
            await reload()
        } else {
            await loadIfNeeded()
        }
    }

    func reload() async {
        _ = await refresh(background: false)
    }

    func refreshForBackground() async -> Bool {
        await refresh(background: true)
    }

    private func refresh(background: Bool) async -> Bool {
        let requestedAt = Date()
        hydrateIfNewer()
        if notifications.isEmpty {
            state = .loading
        }

        do {
            var records: [ClientNotification] = try await client
                .from("client_notifications")
                .select("id,user_id,kind,title,body,created_at,read_at,web_url")
                .eq("user_id", value: accountID.uuidString)
                .order("created_at", ascending: false)
                .limit(100)
                .execute()
                .value

            try Task.checkCancellation()
            if background, client.auth.currentUser?.id != accountID { return false }
            guard requestedAt >= cachedAt else {
                hydrateIfNewer()
                state = .loaded
                return true
            }
            pendingReadIDs.formUnion(Self.loadPendingReadIDs(accountID: accountID, defaults: defaults))
            let pendingTimestamp = ISO8601DateFormatter().string(from: Date())
            for index in records.indices where pendingReadIDs.contains(records[index].id) {
                records[index].readAt = pendingTimestamp
            }

            notifications = records
            saveCache(at: requestedAt)
            state = .loaded
            if !background { await retryPendingReadReceipts() }
            return true
        } catch is CancellationError {
            return false
        } catch {
            if notifications.isEmpty {
                state = .failed(
                    "Your notification inbox is not available yet. Pull to refresh after notification setup is activated."
                )
            } else {
                state = .loaded
            }
            return false
        }
    }

    func markRead(_ notificationID: UUID) async {
        hydrateIfNewer()
        if var reminder = localWeeklyReminder, reminder.id == notificationID,
           let week = localWeeklyReminderWeek {
            guard reminder.isUnread else { return }
            reminder.readAt = reminder.createdAt
            defaults.set(week, forKey: MondayCheckInReminder.key(accountID: accountID, purpose: "read"))
            localWeeklyReminder = reminder
            return
        }
        guard let index = notifications.firstIndex(where: { $0.id == notificationID }),
              notifications[index].isUnread else { return }

        let timestamp = ISO8601DateFormatter().string(from: Date())
        notifications[index].readAt = timestamp
        pendingReadIDs.insert(notificationID)
        saveCache()
        savePendingReadIDs()
        await uploadReadReceipt(notificationID: notificationID, timestamp: timestamp)
    }

    func markAllRead() async {
        let unreadIDs = inboxNotifications.filter(\.isUnread).map(\.id)
        for id in unreadIDs {
            await markRead(id)
        }
    }

    // Fetch by ID rather than relying on the newest 100 entries in the inbox.
    func loadNotificationForTap(_ notificationID: UUID, account: SignedInAccount) async -> ClientNotification? {
        guard account.id == accountID, !account.isCoach, client.auth.currentUser?.id == accountID else { return nil }
        if let cached = notifications.first(where: { $0.id == notificationID && $0.userID == accountID }) {
            return cached
        }
        let result: ClientNotification? = try? await client.from("client_notifications")
            .select("id,user_id,kind,title,body,created_at,read_at,web_url")
            .eq("id", value: notificationID.uuidString)
            .eq("user_id", value: accountID.uuidString)
            .maybeSingle().execute().value
        guard !Task.isCancelled, client.auth.currentUser?.id == accountID,
              let result, result.id == notificationID, result.userID == accountID else { return nil }
        if !notifications.contains(where: { $0.id == result.id }) {
            notifications.insert(result, at: 0)
        }
        return result
    }

    private func retryPendingReadReceipts() async {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        for id in pendingReadIDs {
            await uploadReadReceipt(notificationID: id, timestamp: timestamp)
        }
    }

    private func uploadReadReceipt(notificationID: UUID, timestamp: String) async {
        do {
            try await client
                .from("client_notifications")
                .update(NotificationReadUpdate(readAt: timestamp))
                .eq("id", value: notificationID.uuidString)
                .eq("user_id", value: accountID.uuidString)
                .execute()

            pendingReadIDs.remove(notificationID)
            savePendingReadIDs()
        } catch is CancellationError {
            return
        } catch {
            // The local read state is retained and retried on the next refresh.
        }
    }

    private var cacheKey: String { "notificationInbox.\(accountID.uuidString)" }
    private var pendingReadKey: String { "notificationPendingReads.\(accountID.uuidString)" }
    private var fetchedAtKey: String { "notificationInboxFetchedAt.\(accountID.uuidString)" }
    private var cachedAt: Date { defaults.object(forKey: fetchedAtKey) as? Date ?? .distantPast }

    private func hydrateIfNewer() {
        let date = cachedAt
        guard date > lastHydratedAt else { return }
        notifications = Self.loadCachedNotifications(accountID: accountID, defaults: defaults)
        pendingReadIDs = Self.loadPendingReadIDs(accountID: accountID, defaults: defaults)
        lastHydratedAt = date
    }

    private func saveCache(at date: Date = .now) {
        guard let data = try? JSONEncoder().encode(notifications) else { return }
        defaults.set(data, forKey: cacheKey)
        defaults.set(date, forKey: fetchedAtKey)
        lastHydratedAt = date
    }

    private func savePendingReadIDs() {
        defaults.set(pendingReadIDs.map(\.uuidString), forKey: pendingReadKey)
    }

    private static func loadCachedNotifications(accountID: UUID, defaults: UserDefaults) -> [ClientNotification] {
        let key = "notificationInbox.\(accountID.uuidString)"
        guard let data = defaults.data(forKey: key),
              let records = try? JSONDecoder().decode([ClientNotification].self, from: data) else {
            return []
        }
        return records
    }

    private static func loadPendingReadIDs(accountID: UUID, defaults: UserDefaults) -> Set<UUID> {
        let key = "notificationPendingReads.\(accountID.uuidString)"
        let values = defaults.stringArray(forKey: key) ?? []
        return Set(values.compactMap(UUID.init(uuidString:)))
    }
}

struct NotificationPreferences: Codable, Equatable {
    var coachReplies = true
    var programUpdates = true
    var workoutReminders = true
    var achievements = true
    var weeklyCheckIns = true
}

private struct NotificationPreferencesRecord: Codable {
    let userID: UUID
    let coachReplies: Bool
    let programUpdates: Bool
    let workoutReminders: Bool
    let achievements: Bool
    let weeklyCheckIns: Bool
    let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case coachReplies = "coach_replies"
        case programUpdates = "program_updates"
        case workoutReminders = "workout_reminders"
        case achievements
        case weeklyCheckIns = "weekly_check_ins"
        case updatedAt = "updated_at"
    }

    init(userID: UUID, preferences: NotificationPreferences) {
        self.userID = userID
        coachReplies = preferences.coachReplies
        programUpdates = preferences.programUpdates
        workoutReminders = preferences.workoutReminders
        achievements = preferences.achievements
        weeklyCheckIns = preferences.weeklyCheckIns
        updatedAt = ISO8601DateFormatter().string(from: Date())
    }

    var preferences: NotificationPreferences {
        NotificationPreferences(
            coachReplies: coachReplies,
            programUpdates: programUpdates,
            workoutReminders: workoutReminders,
            achievements: achievements,
            weeklyCheckIns: weeklyCheckIns
        )
    }
}

@MainActor
final class NotificationPreferenceStore: ObservableObject {
    @Published private(set) var preferences: NotificationPreferences
    @Published private(set) var isLoading = false
    @Published private(set) var syncMessage = "Preferences are saved on this iPhone."

    private let accountID: UUID
    private let client: SupabaseClient
    private let defaults: UserDefaults
    private var saveTask: Task<Void, Never>?

    init(
        accountID: UUID,
        client: SupabaseClient = AppConfiguration.supabase,
        defaults: UserDefaults = .standard
    ) {
        self.accountID = accountID
        self.client = client
        self.defaults = defaults

        if let data = defaults.data(forKey: Self.cacheKey(accountID: accountID)),
           let saved = try? JSONDecoder().decode(NotificationPreferences.self, from: data) {
            preferences = saved
        } else {
            preferences = NotificationPreferences()
        }
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }

        do {
            let rows: [NotificationPreferencesRecord] = try await client
                .from("client_notification_preferences")
                .select()
                .eq("user_id", value: accountID.uuidString)
                .limit(1)
                .execute()
                .value

            if let row = rows.first {
                preferences = row.preferences
                persistLocally()
                syncMessage = "Preferences are synced with your \(FWBBrand.productName) account."
            } else {
                await sync()
            }
        } catch is CancellationError {
            return
        } catch {
            syncMessage = "Saved on this iPhone. Account sync will begin after notification setup is activated."
        }
    }

    func set(_ keyPath: WritableKeyPath<NotificationPreferences, Bool>, to enabled: Bool) {
        preferences[keyPath: keyPath] = enabled
        persistLocally()
        syncMessage = "Saving…"

        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            await sync()
        }
    }

    private func sync() async {
        do {
            try await client
                .from("client_notification_preferences")
                .upsert(
                    NotificationPreferencesRecord(userID: accountID, preferences: preferences),
                    onConflict: "user_id"
                )
                .execute()
            syncMessage = "Preferences are synced with your \(FWBBrand.productName) account."
        } catch is CancellationError {
            return
        } catch {
            syncMessage = "Saved on this iPhone. Account sync will begin after notification setup is activated."
        }
    }

    private func persistLocally() {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: Self.cacheKey(accountID: accountID))
    }

    private static func cacheKey(accountID: UUID) -> String {
        "notificationPreferences.\(accountID.uuidString)"
    }
}

@MainActor
final class SystemNotificationPermissionStore: ObservableObject {
    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published private(set) var isWorking = false
    @Published private(set) var message = ""

    private let center = UNUserNotificationCenter.current()

    var authorizationTitle: String {
        switch authorizationStatus {
        case .authorized, .provisional, .ephemeral: "Allowed"
        case .denied: "Off in iPhone Settings"
        case .notDetermined: "Not requested"
        @unknown default: "Not confirmed"
        }
    }

    var authorizationDetail: String {
        switch authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            "\(FWBBrand.productName) can show local alerts and is ready to register this device when remote push is activated."
        case .denied:
            "\(FWBBrand.productName) cannot show local or future coaching alerts unless you allow notifications in iPhone Settings."
        case .notDetermined:
            "Choose Allow Notifications when you’re ready. \(FWBBrand.productName) asks only after you tap the button below."
        @unknown default:
            "Your current notification permission could not be confirmed."
        }
    }

    var remoteFoundationDetail: String {
#if targetEnvironment(simulator)
        "The Simulator cannot receive a production APNs device token. Test final device registration on an iPhone after Apple push capability is enabled."
#else
        "This build contains the APNs token handoff. Registration will complete only after Apple push capability and server credentials are activated."
#endif
    }

    func refresh() async {
        authorizationStatus = await center.notificationSettings().authorizationStatus
    }

    func requestAuthorization() async {
        isWorking = true
        message = ""
        defer { isWorking = false }

        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            await refresh()

            if authorizationStatus == .authorized
                || authorizationStatus == .provisional
                || authorizationStatus == .ephemeral {
                PushRegistrationCoordinator.shared.registerForRemoteNotificationsIfAvailable()
                message = "Notification permission is ready on this iPhone."
            } else {
                message = "Notifications remain off."
            }
        } catch is CancellationError {
            return
        } catch {
            message = "Notification permission could not be requested. Please try again."
        }
    }
}

struct NotificationInboxView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case unread = "Unread"

        var id: String { rawValue }
    }

    @Environment(\.openClientSpotterNotification) private var openSpotterNotification
    @ObservedObject var store: NotificationInboxStore
    @ObservedObject var messagingStore: MessagingInboxStore
    var account: SignedInAccount? = nil
    var onWeeklyCheckInCompleted: (String) -> Void = { _ in }
    @State private var filter: Filter = .all

    private var updates: [ClientNotification] { store.updates(excludingMessageReplies: messagingStore.hasLoaded) }
    private var showsMessages: Bool {
        messagingStore.socialUnreadCount > 0 || (filter == .all && messagingStore.hasLoaded)
    }

    private var visibleNotifications: [ClientNotification] {
        switch filter {
        case .all: updates
        case .unread: updates.filter(\.isUnread)
        }
    }

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()

            content
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Notifications")
                    .fwbPageTitleHighlight()
                    .font(FWBFont.headline.weight(.semibold))
            }
            if updates.contains(where: \.isUnread) {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(messagingStore.socialUnreadCount > 0 ? "Mark Updates Read" : "Mark All Read") {
                        Task { await store.markAllRead() }
                    }
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                    .accessibilityIdentifier("notifications.markAllRead")
                }
            }
        }
        .task {
            await store.refreshOnOpen(for: account)
        }
    }

    @ViewBuilder
    private var content: some View {
        if showsMessages || !updates.isEmpty {
            inboxList
        } else {
            switch store.state {
            case .idle, .loading:
                FWBLoadingState(
                    title: "Loading your updates",
                    message: "Training updates, reminders, and replies will appear here."
                )
            case .failed(let message):
                FWBErrorState(message: message) {
                    Task { await store.reload() }
                }
            case .loaded:
                FWBEmptyState(
                    icon: "bell.slash",
                    title: "You’re all caught up",
                    message: "Training replies, program updates, reminders, and achievements will appear here."
                )
            }
        }
    }

    private var inboxList: some View {
        List {
            Section {
                Picker("Notification filter", selection: $filter) {
                    ForEach(Filter.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .font(FWBFont.subheadline)
                .listRowBackground(Color.fwbBackground)
                .listRowInsets(EdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20))
            }

            if showsMessages {
                Section {
                    NavigationLink {
                        SocialMessagesView(coachMessages: messagingStore)
                    } label: {
                        Label("Messages", systemImage: "message")
                            .font(FWBFont.headline)
                    }
                    .badge(messagingStore.socialUnreadCount)
                    .listRowBackground(Color.fwbBackground)
                    .accessibilityIdentifier("notifications.openMessages")
                }
            }

            if visibleNotifications.isEmpty && !showsMessages {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 36))
                            .foregroundStyle(Color.fwbLime)
                        Text("No unread notifications")
                            .font(FWBFont.headline.weight(.black))
                        Text("New coaching updates will appear here when they arrive.")
                            .font(FWBFont.subheadline)
                            .foregroundStyle(Color.fwbMuted)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 34)
                    .listRowBackground(Color.fwbBackground)
                    .listRowSeparator(.hidden)
                }
            } else if !visibleNotifications.isEmpty {
                Section {
                    ForEach(visibleNotifications) { notification in
                        notificationLink(for: notification)
                            .buttonStyle(.plain)
                            .listRowBackground(Color.fwbBackground)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                if notification.isUnread {
                                    Button {
                                        Task { await store.markRead(notification.id) }
                                    } label: {
                                        Label("Mark Read", systemImage: "envelope.open.fill")
                                    }
                                    .tint(Color.fwbLime)
                                }
                            }
                    }
                } header: {
                    Text("LATEST")
                        .font(FWBFont.footnote.weight(.semibold))
                        .foregroundStyle(Color.fwbMuted)
                }
                .textCase(nil)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .observesClientTabDockScroll()
        .refreshable {
            await store.reload()
        }
    }

    @ViewBuilder
    private func notificationLink(for notification: ClientNotification) -> some View {
        if let account, notification.opensSpotter(for: account), let openSpotterNotification {
            Button {
                guard openSpotterNotification(notification) else { return }
                Task { await store.markRead(notification.id) }
            } label: {
                NotificationRow(notification: notification)
                    .contentShape(Rectangle())
            }
            .accessibilityHint(notification.isSpotterMatch ? "Opens your Spotter matches" : "Opens your saved interests")
            .accessibilityIdentifier(notification.isSpotterMatch ? "notifications.openSpotterMatches" : "notifications.openSpotterRequests")
        } else if let account, notification.opensFitnessGoals(for: account) {
            VStack(alignment: .leading, spacing: 4) {
                NotificationRow(notification: notification)
                HStack(spacing: 16) {
                    NavigationLink {
                        ClientFitnessGoalsDestination()
                            .task { await store.markRead(notification.id) }
                    } label: {
                        Text("Update fitness goals")
                            .font(FWBFont.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("notifications.updateFitnessGoals")
                    if notification.isUnread {
                        Button {
                            Task { await store.markRead(notification.id) }
                        } label: {
                            Text("Skip")
                                .font(FWBFont.subheadline)
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.borderless)
                        .tint(Color.fwbMuted)
                            .accessibilityIdentifier("notifications.skipFitnessGoals")
                    }
                }
            }
        } else {
            NavigationLink {
                if let account, notification.opensWorkoutUnwrapped(for: account) {
                    WorkoutUnwrappedView(account: account)
                        .task { await store.markRead(notification.id) }
                } else if let account, notification.opensSquadRequests(for: account) {
                    ClientCommunityView(account: account, opensSquadRequests: true)
                        .task { await store.markRead(notification.id) }
                } else {
                    NotificationDetailView(
                        notification: notification, store: store, account: account,
                        onWeeklyCheckInCompleted: onWeeklyCheckInCompleted
                    )
                }
            } label: {
                NotificationRow(notification: notification)
            }
        }
    }
}

private struct NotificationRow: View {
    let notification: ClientNotification

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: notification.category.icon)
                .font(FWBFont.headline)
                .foregroundStyle(notification.isUnread ? Color.black : Color.fwbLime)
                .frame(width: 42, height: 42)
                .background(notification.isUnread ? Color.fwbAccentFill : Color.fwbSurface, in: Rectangle())

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(notification.category.label.uppercased())
                        .font(FWBFont.caption2.weight(.black))
                        .tracking(0.8)
                        .foregroundStyle(notification.isUnread ? Color.fwbLime : Color.fwbMuted)

                    Spacer()

                    Text(notification.relativeDateLabel)
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                }

                Text(notification.title)
                    .font(FWBFont.headline.weight(notification.isUnread ? .black : .semibold))
                    .foregroundStyle(Color.fwbWarmWhite)

                Text(notification.body)
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
                    .lineLimit(2)
            }

            if notification.isUnread {
                Circle()
                    .fill(Color.fwbLime)
                    .frame(width: 8, height: 8)
                    .padding(.top, 6)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(notification.isUnread ? "Unread" : "Read"), \(notification.category.label), \(notification.title), \(notification.body), \(notification.relativeDateLabel)"
        )
    }
}

private struct NotificationDetailView: View {
    let notification: ClientNotification
    @ObservedObject var store: NotificationInboxStore
    let account: SignedInAccount?
    let onWeeklyCheckInCompleted: (String) -> Void

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 12) {
                        Image(systemName: notification.category.icon)
                            .font(FWBFont.title3)
                            .foregroundStyle(Color.fwbBrandPrimaryInk)
                            .frame(width: 48, height: 48)
                            .background(Color.fwbAccentFill, in: Rectangle())

                        VStack(alignment: .leading, spacing: 3) {
                            Text(notification.category.label.uppercased())
                                .font(FWBFont.footnote.weight(.black))
                                .tracking(1)
                                .foregroundStyle(Color.fwbLime)
                            Text(notification.relativeDateLabel)
                                .font(FWBFont.footnote)
                                .foregroundStyle(Color.fwbMuted)
                        }
                    }

                    FWBRule()

                    Text(notification.title)
                        .font(FWBFont.largeTitle.weight(.black))
                        .foregroundStyle(Color.fwbWarmWhite)

                    Text(notification.body)
                        .font(FWBFont.body)
                        .foregroundStyle(Color.fwbWarmWhite.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true)

                    if notification.category == .weeklyCheckIn,
                       let account, !account.isCoach, notification.userID == account.id {
                        NavigationLink {
                            NotificationWeeklyCheckInView(
                                clientEmail: account.email, onCompleted: onWeeklyCheckInCompleted
                            )
                        } label: {
                            Label("Open weekly check-in", systemImage: "checklist")
                                .font(FWBFont.headline.weight(.bold))
                                .frame(maxWidth: .infinity, minHeight: 48)
                        }
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .accessibilityIdentifier("notifications.openWeeklyCheckIn")
                    } else if let account, notification.opensFeedback(for: account) {
                        NavigationLink {
                            ClientFeedbackView()
                        } label: {
                            Label("Report a bug or suggestion", systemImage: "text.bubble")
                        }
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .accessibilityIdentifier("notifications.openFeedback")
                    } else if let account, let url = notification.weeklyCoachingURL(for: account) {
                        Link(destination: url) {
                            Label("View Weekly Coaching Note", systemImage: "arrow.up.right")
                                .font(FWBFont.headline.weight(.bold))
                                .frame(maxWidth: .infinity, minHeight: 48)
                        }
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .accessibilityIdentifier("notifications.openWeeklyCoachingNote")
                    } else if notification.category == .monthlyReport {
                        NavigationLink {
                            MonthlyTrainingReportView(monthKey: notification.webURL
                                .flatMap { URLComponents(string: $0)?.queryItems?.first(where: { $0.name == "report" })?.value })
                        } label: {
                            Label("View Report", systemImage: "arrow.up.right")
                                .font(FWBFont.headline.weight(.bold))
                                .frame(maxWidth: .infinity, minHeight: 48)
                        }
                        .buttonStyle(FWBPrimaryButtonStyle())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(FWBLayout.pagePadding)
            }
            .observesClientTabDockScroll()
        }
        .navigationTitle("Update")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Update")
                    .fwbPageTitleHighlight()
                    .font(FWBFont.headline.weight(.semibold))
            }
        }
        .task {
            await store.markRead(notification.id)
        }
    }
}

private struct NotificationWeeklyCheckInView: View {
    @StateObject private var store: WeeklyCoachCheckInStore
    let onCompleted: (String) -> Void

    init(clientEmail: String, onCompleted: @escaping (String) -> Void) {
        _store = StateObject(wrappedValue: WeeklyCoachCheckInStore(clientEmail: clientEmail))
        self.onCompleted = onCompleted
    }

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()

            switch store.state {
            case .idle, .loading:
                FWBLoadingState(title: "Loading weekly check-in", message: "Getting this week’s check-in.")
            case .failed(let message):
                FWBErrorState(message: message) {
                    Task { await store.load() }
                }
            case .loaded:
                WeeklyCoachCheckInView(store: store, onCompleted: onCompleted)
            }
        }
        .navigationTitle("Weekly Check-In")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .task {
            if store.state == .idle { await store.load() }
        }
    }
}

struct NotificationPreferencesView: View {
    @StateObject private var store: NotificationPreferenceStore
    @StateObject private var permissionStore = SystemNotificationPermissionStore()

    init(account: SignedInAccount) {
        _store = StateObject(wrappedValue: NotificationPreferenceStore(accountID: account.id))
    }

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SectionHeading(kicker: "STAY IN THE LOOP", title: "Notification Preferences")
                    FWBRule()
                    permissionSection
                    FWBRule()
                    categorySection
                    FWBRule()
                    deliveryFoundationSection
                }
                .padding(FWBLayout.pagePadding)
            }
            .observesClientTabDockScroll()
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Notifications")
                    .fwbPageTitleHighlight()
                    .font(FWBFont.headline.weight(.semibold))
            }
        }
        .task {
            await permissionStore.refresh()
            await store.load()
        }
    }

    private var permissionSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: permissionIcon)
                    .font(FWBFont.title3)
                    .foregroundStyle(Color.fwbBrandPrimaryInk)
                    .frame(width: 44, height: 44)
                    .background(Color.fwbAccentFill, in: Rectangle())

                VStack(alignment: .leading, spacing: 3) {
                    Text("IPHONE PERMISSION")
                        .font(FWBFont.footnote.bold())
                        .tracking(1)
                        .foregroundStyle(Color.fwbLime)
                    Text(permissionStore.authorizationTitle)
                        .font(FWBFont.title3.weight(.black))
                }
            }

            Text(permissionStore.authorizationDetail)
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: false, vertical: true)

            if !permissionStore.message.isEmpty {
                Text(permissionStore.message)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbWarmWhite)
            }

            if permissionStore.authorizationStatus == .notDetermined {
                Button {
                    Task { await permissionStore.requestAuthorization() }
                } label: {
                    if permissionStore.isWorking {
                        ProgressView().tint(.black)
                    } else {
                        Text("ALLOW NOTIFICATIONS")
                    }
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(permissionStore.isWorking)
                .accessibilityIdentifier("notifications.requestPermission")
            }

            if permissionStore.authorizationStatus == .denied,
               let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                Link(destination: settingsURL) {
                    Label("OPEN IPHONE SETTINGS", systemImage: "gear")
                }
                .buttonStyle(FWBSecondaryButtonStyle())
            }
        }
    }

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label("WHAT YOU RECEIVE", systemImage: "slider.horizontal.3")
                .font(FWBFont.footnote.bold())
                .tracking(1)
                .foregroundStyle(Color.fwbLime)

            preferenceToggle(
                title: "Coach replies",
                detail: "Feedback on workouts, exercises, and form checks",
                icon: "bubble.left.and.bubble.right.fill",
                keyPath: \.coachReplies
            )
            FWBRule()
            preferenceToggle(
                title: "Program updates",
                detail: "New or changed workouts from your coach",
                icon: "list.clipboard.fill",
                keyPath: \.programUpdates
            )
            FWBRule()
            preferenceToggle(
                title: "Workout reminders",
                detail: "Scheduled training and missed-workout nudges",
                icon: "figure.strengthtraining.traditional",
                keyPath: \.workoutReminders
            )
            FWBRule()
            preferenceToggle(
                title: "Weekly check-ins",
                detail: "Prompts and coach follow-up for your weekly review",
                icon: "checklist",
                keyPath: \.weeklyCheckIns
            )
            FWBRule()
            preferenceToggle(
                title: "Achievements",
                detail: "Personal bests and meaningful training milestones",
                icon: "trophy.fill",
                keyPath: \.achievements
            )

            Text(store.syncMessage)
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("notifications.preferenceSyncStatus")
        }
    }

    private var deliveryFoundationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("REMOTE DELIVERY STATUS", systemImage: "antenna.radiowaves.left.and.right")
                .font(FWBFont.footnote.bold())
                .tracking(1)
                .foregroundStyle(Color.fwbLime)

            Text("Push-ready foundation")
                .font(FWBFont.title3.weight(.black))

            Text(permissionStore.remoteFoundationDetail)
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: false, vertical: true)

            Label(
                "The in-app inbox and local workout reminders do not depend on production remote push.",
                systemImage: "info.circle.fill"
            )
            .font(FWBFont.footnote)
            .foregroundStyle(Color.fwbWarmWhite)
        }
    }

    private var permissionIcon: String {
        switch permissionStore.authorizationStatus {
        case .authorized, .provisional, .ephemeral: "checkmark.bell.fill"
        case .denied: "bell.slash.fill"
        default: "bell.badge.fill"
        }
    }

    private func preferenceToggle(
        title: String,
        detail: String,
        icon: String,
        keyPath: WritableKeyPath<NotificationPreferences, Bool>
    ) -> some View {
        Toggle(
            isOn: Binding(
                get: { store.preferences[keyPath: keyPath] },
                set: { store.set(keyPath, to: $0) }
            )
        ) {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(FWBFont.subheadline.weight(.bold))
                    Text(detail)
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                }
            } icon: {
                Image(systemName: icon)
                    .foregroundStyle(Color.fwbLime)
                    .frame(width: 24)
            }
        }
        .tint(Color.fwbLime)
    }
}

#if DEBUG
struct NotificationFeatureDebugRootView: View {
    private let account: SignedInAccount
    @StateObject private var store: NotificationInboxStore
    @StateObject private var messagingStore: MessagingInboxStore

    init() {
        let account = SignedInAccount(
            id: UUID(uuidString: "F0B00000-0000-4000-8000-000000000003")!,
            email: "client@example.com"
        )
        self.account = account
        _messagingStore = StateObject(wrappedValue: MessagingInboxStore(account: account))
        _store = StateObject(
            wrappedValue: NotificationInboxStore(
                accountID: account.id,
                previewNotifications: [
                    ClientNotification(
                        id: UUID(uuidString: "F0B00000-0000-4000-8000-000000000101")!,
                        userID: account.id,
                        kind: "coach_reply",
                        title: "Great work on today’s session",
                        body: "Your tempo looked strong. Keep the same load next week and aim for one more controlled rep.",
                        createdAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-900)),
                        readAt: nil
                    ),
                    ClientNotification(
                        id: UUID(uuidString: "F0B00000-0000-4000-8000-000000000102")!,
                        userID: account.id,
                        kind: "program_update",
                        title: "Your Friday workout was updated",
                        body: "Two accessory movements were adjusted based on your latest check-in.",
                        createdAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-7_200)),
                        readAt: nil
                    ),
                    ClientNotification(
                        id: UUID(uuidString: "F0B00000-0000-4000-8000-000000000103")!,
                        userID: account.id,
                        kind: "achievement",
                        title: "New personal best",
                        body: "You built on your previous result without sacrificing form.",
                        createdAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-86_400)),
                        readAt: ISO8601DateFormatter().string(from: Date())
                    )
                ]
            )
        )
    }

    var body: some View {
        NavigationStack {
            NotificationInboxView(store: store, messagingStore: messagingStore)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        NavigationLink("Preferences") {
                            NotificationPreferencesView(account: account)
                        }
                        .font(FWBFont.subheadline.weight(.bold))
                        .accessibilityIdentifier("notifications.debugPreferences")
                    }
                }
        }
        .tint(Color.fwbLime)
    }
}
#endif

#Preview("Notification inbox") {
    let accountID = UUID()
    let store = NotificationInboxStore(
        accountID: accountID,
        previewNotifications: [
            ClientNotification(
                id: UUID(),
                userID: accountID,
                kind: "coach_reply",
                title: "Great work on today’s session",
                body: "Your tempo looked strong. Keep the same load next week and aim for one more controlled rep.",
                createdAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-900)),
                readAt: nil
            ),
            ClientNotification(
                id: UUID(),
                userID: accountID,
                kind: "program_update",
                title: "Your Friday workout was updated",
                body: "Two accessory movements were adjusted based on your check-in.",
                createdAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-86_400)),
                readAt: ISO8601DateFormatter().string(from: Date())
            )
        ]
    )

    NavigationStack {
        NotificationInboxView(store: store, messagingStore: MessagingInboxStore(
            account: SignedInAccount(id: accountID, email: "client@example.com")
        ))
    }
    .preferredColorScheme(.dark)
}
