import Combine
import SwiftUI
import UIKit
import Supabase

enum ClientRootTab: String, CaseIterable, Codable, Hashable, Identifiable {
    case today = "home"
    case workouts
    case spotter
    case logs
    case progress
    case community
    case profile
    case stats
    case nutrition
    case questionnaire
    case sessions
    case notifications

    // Keep existing audit launch arguments and callers working.
    static var macros: Self { .nutrition }
    static var account: Self { .notifications }

    static let dockTabs: [Self] = [.today, .workouts, .profile, .spotter]

    var id: String { rawValue }
    var dockTitle: String { self == .profile ? Self.community.title : title }
    var dockIcon: some View { (self == .profile ? Self.community : self).dockGlyph }

    var title: String {
        switch self {
        case .today: return "Home"
        case .workouts: return "Routine"
        case .spotter: return "Spotter"
        case .logs: return "Logs"
        case .progress: return "Progress"
        case .community: return "Social"
        case .profile: return "Profile"
        case .stats: return "Stats"
        case .nutrition: return "Food"
        case .questionnaire: return "PAR-Q"
        case .sessions: return "Sessions"
        case .notifications: return "Settings"
        }
    }

    private var iconAsset: String {
        switch self {
        case .today: return "ClassicDockHome"
        case .workouts: return "ClassicDockWorkout"
        case .spotter: return "SpotterDockGRUNTR"
        case .logs: return "NavLogs"
        case .progress: return "NavProgress"
        case .community: return "ClassicDockSocial"
        case .profile: return "ClassicDockProfile"
        case .stats: return "NavStats"
        case .nutrition: return "NavFood"
        case .questionnaire: return "NavQuestionnaire"
        case .sessions: return "NavSessions"
        case .notifications: return "NavSettings"
        }
    }

    var dockGlyph: some View {
        Image(iconAsset).renderingMode(.template).resizable().scaledToFit()
    }
}

struct ClientDockLayout: Codable, Equatable {
    private(set) var visible: [ClientRootTab]
    private(set) var hidden: [ClientRootTab]

    static let `default` = ClientDockLayout(visible: ClientRootTab.dockTabs, hidden: [])
    static let previousDefaultOrder: [ClientRootTab] = [.today, .workouts, .spotter, .community, .profile]

    init(visible: [ClientRootTab], hidden: [ClientRootTab]) {
        let allowed = Set(ClientRootTab.dockTabs)
        var seen = Set<ClientRootTab>()
        self.visible = visible.filter { allowed.contains($0) && seen.insert($0).inserted }
        self.hidden = hidden.filter { $0 != .profile && allowed.contains($0) && seen.insert($0).inserted }
        for tab in ClientRootTab.dockTabs where !seen.contains(tab) {
            self.visible.append(tab)
        }
    }

    mutating func hide(_ tab: ClientRootTab) {
        guard tab != .profile, let index = visible.firstIndex(of: tab) else { return }
        visible.remove(at: index)
        hidden.append(tab)
    }

    mutating func show(_ tab: ClientRootTab) {
        guard let index = hidden.firstIndex(of: tab) else { return }
        hidden.remove(at: index)
        let destination = tab == .spotter ? visible.endIndex : visible.firstIndex(of: .profile) ?? visible.endIndex
        visible.insert(tab, at: destination)
    }

    mutating func moveVisible(from offsets: IndexSet, to destination: Int) {
        visible.move(fromOffsets: offsets, toOffset: destination)
    }
}

struct ClientSectionBar<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let label: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        layout(content)
            .padding(4)
            .background(Color.fwbCard, in: .rect(cornerRadius: 14))
            .frame(maxWidth: 520)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(Color.fwbCanvas)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
    }
}

struct ClientSectionButton: View {
    let title: String
    let symbol: String
    let isSelected: Bool
    var unreadCount = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                Label(title, systemImage: symbol)
                    .fixedSize()
                Text(title)
            }
            .font(FWBFont.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(isSelected ? Color.fwbFocus : Color.fwbMuted)
            .background(isSelected ? Color.fwbFocus.opacity(0.17) : Color.clear,
                        in: .rect(cornerRadius: 10))
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                if unreadCount > 0 {
                    UnreadMessageCountBadge(count: unreadCount)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(unreadCount > 0 ? "\(unreadCount) unread" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

@MainActor
final class ClientDockPreferences: ObservableObject {
    @Published private(set) var layout: ClientDockLayout
    private let key: String
    private let defaults: UserDefaults

    init(accountID: UUID, defaults: UserDefaults = .standard) {
        let suffix = accountID.uuidString.lowercased()
        self.key = "fwb.clientDockLayout.v2.\(suffix)"
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode(ClientDockLayout.self, from: data) {
            layout = ClientDockLayout(visible: saved.visible, hidden: saved.hidden)
        } else if let data = defaults.data(forKey: "fwb.clientDockLayout.v1.\(suffix)"),
                  let saved = try? JSONDecoder().decode(ClientDockLayout.self, from: data) {
            if saved.visible == ClientDockLayout.previousDefaultOrder && saved.hidden.isEmpty {
                layout = .default
            } else {
                layout = ClientDockLayout(visible: saved.visible, hidden: saved.hidden)
            }
            if let migrated = try? JSONEncoder().encode(layout) { defaults.set(migrated, forKey: key) }
        } else {
            layout = .default
        }
    }

    func hide(_ tab: ClientRootTab) { update { $0.hide(tab) } }
    func show(_ tab: ClientRootTab) { update { $0.show(tab) } }
    func moveVisible(from offsets: IndexSet, to destination: Int) {
        update { $0.moveVisible(from: offsets, to: destination) }
    }
    func reset() { update { $0 = .default } }

    private func update(_ change: (inout ClientDockLayout) -> Void) {
        var next = layout
        change(&next)
        guard next != layout else { return }
        layout = next
        if let data = try? JSONEncoder().encode(next) {
            defaults.set(data, forKey: key)
        }
    }
}

private struct ClientNavigationTabIDKey: EnvironmentKey {
    static let defaultValue = "home"
}

private struct ClientNavigationTabIsSelectedKey: EnvironmentKey {
    static let defaultValue = true
}

enum ClientWorkoutRoute {
    case resume(ActiveWorkoutSession)
    case copy(WorkoutHistoryCopyPlan, opensExerciseLog: Bool = false)
    case squadTemplate(Workout, owner: UUID)
    case start(Workout)
    case scheduled(CalendarWorkoutEntry, date: Date)
    case recommendedFocus(HomeWorkoutRecommendation.Focus, intensity: WorkoutGenerationIntensity?)
}

private struct ClientWorkoutRouteKey: EnvironmentKey {
    static let defaultValue: ((ClientWorkoutRoute) -> Void)? = nil
}

private struct ClientOpenLogsKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

private struct ClientOpenWorkoutsKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

private struct ClientOpenSpotterNotificationKey: EnvironmentKey {
    static let defaultValue: ((ClientNotification) -> Bool)? = nil
}

private struct ClientMotionDisabledKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ClientTabStackIdentity: Hashable {
    let routeRequest: UUID?
    let rootReset: UUID?
}

private struct ClientTabDockScrollContext {
    let bottomClearance: CGFloat
    let activePage: UUID?
    let isMinimized: Bool
    let setPageVisible: (UUID, Bool) -> Void
    let setMinimized: (UUID, Bool) -> Void
    let setPageHidesDock: (UUID, Bool) -> Void
}

private struct ClientTabDockScrollKey: EnvironmentKey {
    static let defaultValue: ClientTabDockScrollContext? = nil
}

extension EnvironmentValues {
    /// Retained tabs let an in-progress workout keep its state when another tab opens.
    var clientNavigationTabID: String {
        get { self[ClientNavigationTabIDKey.self] }
        set { self[ClientNavigationTabIDKey.self] = newValue }
    }

    var clientNavigationTabIsSelected: Bool {
        get { self[ClientNavigationTabIsSelectedKey.self] }
        set { self[ClientNavigationTabIsSelectedKey.self] = newValue }
    }

    var openClientWorkout: ((ClientWorkoutRoute) -> Void)? {
        get { self[ClientWorkoutRouteKey.self] }
        set { self[ClientWorkoutRouteKey.self] = newValue }
    }

    var openClientLogs: (() -> Void)? {
        get { self[ClientOpenLogsKey.self] }
        set { self[ClientOpenLogsKey.self] = newValue }
    }

    var openClientWorkouts: (() -> Void)? {
        get { self[ClientOpenWorkoutsKey.self] }
        set { self[ClientOpenWorkoutsKey.self] = newValue }
    }

    var openClientSpotterNotification: ((ClientNotification) -> Bool)? {
        get { self[ClientOpenSpotterNotificationKey.self] }
        set { self[ClientOpenSpotterNotificationKey.self] = newValue }
    }

    var clientMotionDisabled: Bool {
        get { self[ClientMotionDisabledKey.self] }
        set { self[ClientMotionDisabledKey.self] = newValue }
    }

    fileprivate var clientTabDockScroll: ClientTabDockScrollContext? {
        get { self[ClientTabDockScrollKey.self] }
        set { self[ClientTabDockScrollKey.self] = newValue }
    }

    var clientTabDockBottomClearance: CGFloat {
        guard let dock = clientTabDockScroll, dock.activePage != nil else { return 0 }
        return dock.bottomClearance
    }
}

struct ClientRootView: View {
    private enum Modal: Identifiable {
        case notifications, fitnessGoals, squadRequests(UUID), daily(DailyCheckInEntry)
        case gym(openWorkouts: Bool), detectedWorkout(UUID)
        var id: String {
            switch self {
            case .notifications: "notifications"
            case .fitnessGoals: "fitness-goals"
            case .squadRequests(let id): "squad-requests-\(id.uuidString)"
            case .daily: "daily"
            case .gym: "gym"
            case .detectedWorkout(let id): "detected-workout-\(id.uuidString)"
            }
        }
    }
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var sessionStore: SessionStore
    let account: SignedInAccount

    @StateObject private var companion = AppleCompanionCoordinator.shared
    @StateObject private var programStore: ClientProgramStore
    @StateObject private var fitnessGoals: ClientFitnessGoalsStore
    @StateObject private var exerciseLibraryStore = ExerciseLibraryStore()
    @StateObject private var mondayCheckIn: MondayCheckInReminderStore
    @StateObject private var notificationStore: NotificationInboxStore
    @StateObject private var messagingStore: MessagingInboxStore
    @StateObject private var profilePhotoStore: ProfilePhotoStore
    @StateObject private var activeWorkout: ActiveWorkoutSessionStore
    @StateObject private var dailyReadiness: DailyReadinessStore
    @StateObject private var gymCheckIn: GymCheckInStore
    @StateObject private var dockPreferences: ClientDockPreferences
    @State private var modal: Modal?
    @State private var pendingNotificationModal: Modal?
    @State private var opensWorkoutsAfterGymCheckIn = false
    @State private var notificationTapRevision = UUID()
    @State private var refreshingCheckIns = false
    private let gymPromptHistory = GymCheckInPromptHistory()
    @State private var selectedTab: ClientRootTab
    @State private var squadSection: ClientRootTab = .profile
    @State private var spotterNotificationRoute: SpotterNotificationRoute?
    @State private var visitedTabs: Set<ClientRootTab>
    @State private var tabsShowingRoot: Set<ClientRootTab> = []
    @State private var tabRootResetRequests: [ClientRootTab: UUID] = [:]
    @State private var isKeyboardVisible = false
    @State private var visibleDockPages: [ClientRootTab: [UUID]] = [:]
    @State private var dockHiddenByPages: [ClientRootTab: Set<UUID>] = [:]
    @State private var isDockMinimized = false
    @State private var workoutExerciseListAvailability: [String: Bool] = [:]
    @State private var workoutGymLoggerIDs: [String: UUID] = [:]
    @State private var workoutProgramOverviewRequest: UUID?
    @State private var workoutChoicesRequest: UUID?
    @State private var homeWorkoutDestination: HomeWorkoutDestination?
    @State private var routedWorkout: ClientWorkoutRoute?

    @MainActor
    init(sessionStore: SessionStore, account: SignedInAccount) {
        self.init(
            sessionStore: sessionStore,
            account: account,
            programStore: ClientProgramStore()
        )
    }

    @MainActor
    init(
        sessionStore: SessionStore,
        account: SignedInAccount,
        programStore: ClientProgramStore,
        initialTab: ClientRootTab = .today,
        messagingStore: MessagingInboxStore? = nil,
        gymCheckInStore: GymCheckInStore? = nil
    ) {
        self.sessionStore = sessionStore
        self.account = account
        _programStore = StateObject(wrappedValue: programStore)
        _fitnessGoals = StateObject(wrappedValue: ClientFitnessGoalsStore(account: account))
        _messagingStore = StateObject(wrappedValue: messagingStore ?? MessagingInboxStore(account: account))
        _activeWorkout = StateObject(wrappedValue: ActiveWorkoutSessionStore(clientEmail: account.email, previewMode: programStore.isPreview))
        _profilePhotoStore = StateObject(wrappedValue: ProfilePhotoStore(accountID: account.id))
        _dailyReadiness = StateObject(wrappedValue: programStore.isPreview
            ? DailyReadinessStore(previewCheckIn: nil, clientEmail: account.email)
            : DailyReadinessStore(clientEmail: account.email))
        _gymCheckIn = StateObject(wrappedValue: gymCheckInStore
            ?? GymCheckInStore(account: account, previewMode: programStore.isPreview))
        let dockPreferences = ClientDockPreferences(accountID: account.id)
        _dockPreferences = StateObject(wrappedValue: dockPreferences)
        let startingTab = ClientRootTab.dockTabs.contains(initialTab) && !dockPreferences.layout.visible.contains(initialTab)
            ? dockPreferences.layout.visible.first ?? .profile : initialTab
        _selectedTab = State(initialValue: startingTab)
        _squadSection = State(initialValue: startingTab == .community ? .community : .profile)
        _visitedTabs = State(initialValue: [startingTab])
        _mondayCheckIn = StateObject(wrappedValue: MondayCheckInReminderStore(account: account))
        _notificationStore = StateObject(
            wrappedValue: NotificationInboxStore(accountID: account.id)
        )
    }

    private var navigationStacks: some View {
        ZStack {
            // Mount on first use, then retain each stack and its unsaved form state.
            // A system TabView would put the extra web destinations behind More.
            ForEach(ClientRootTab.allCases) { tab in
                if visitedTabs.contains(tab) {
                    let stackIdentity = navigationStackIdentity(for: tab)
                    NavigationStack {
                        destination(for: tab)
                            .onAppear { trackTabRoot(tab, in: stackIdentity, isVisible: true) }
                            .onDisappear { trackTabRoot(tab, in: stackIdentity, isVisible: false) }
                            .navigationDestination(for: ActiveWorkoutSession.self) { session in
                                WorkoutLoggingView(
                                    workout: session.workout,
                                    clientEmail: account.email,
                                    previewMode: programStore.isPreview,
                                    initialDate: session.entryDate,
                                    isGeneratedWorkout: session.isGeneratedWorkout,
                                    resumeSession: session
                                ) { EmptyView() }
                                .fwbInlinePageTitle(Text("Log Workout"))
                            }
                            .navigationDestination(isPresented: routedWorkoutBinding(for: tab)) {
                                if let routedWorkout {
                                    switch routedWorkout {
                                    case .resume(let session):
                                        WorkoutLoggingView(
                                            workout: session.workout,
                                            clientEmail: account.email,
                                            previewMode: programStore.isPreview,
                                            initialDate: session.entryDate,
                                            isGeneratedWorkout: session.isGeneratedWorkout,
                                            resumeSession: session
                                        ) { EmptyView() }
                                        .fwbInlinePageTitle(Text("Log Workout"))
                                    case .copy(let plan, let opensExerciseLog):
                                        WorkoutLoggingView(
                                            workout: plan.workout,
                                            clientEmail: account.email,
                                            seedSession: plan.session,
                                            confirmedRepeatGym: plan.confirmedGym,
                                            previewMode: programStore.isPreview,
                                            opensExerciseLog: opensExerciseLog
                                        ) { EmptyView() }
                                        .id(plan.id)
                                        .fwbInlinePageTitle(Text("Log Workout"))
                                    case .start(let workout):
                                        WorkoutLoggingView(
                                            workout: workout,
                                            clientEmail: account.email,
                                            suggestedExercises: loggerSuggestedExercises,
                                            previewMode: programStore.isPreview
                                        ) { EmptyView() }
                                        .id(workout.id)
                                        .fwbInlinePageTitle(Text("Log Workout"))
                                    case .scheduled(let entry, let date):
                                        WorkoutLoggingView(
                                            workout: entry.plan.workout,
                                            clientEmail: account.email,
                                            suggestedExercises: loggerSuggestedExercises,
                                            seedSession: entry.plan.seedSession,
                                            previewMode: programStore.isPreview,
                                            initialDate: date,
                                            isGeneratedWorkout: entry.plan.source == .generated,
                                            generatedWarmUpCount: entry.plan.warmUpCount,
                                            generatedWorkingSetCount: entry.plan.workingSetCount,
                                            scheduledWorkoutID: entry.id
                                        ) { EmptyView() }
                                        .id(entry.id)
                                        .fwbInlinePageTitle(Text("Log Workout"))
                                    case .recommendedFocus(let focus, let intensity):
                                        recommendedWorkoutGenerator(focus, intensity: intensity)
                                    case .squadTemplate(let workout, let owner):
                                        WorkoutLoggingView(
                                            workout: workout,
                                            clientEmail: account.email,
                                            previewMode: programStore.isPreview,
                                            isGeneratedWorkout: true,
                                            squadTemplateOwner: owner,
                                            generatedWarmUpCount: 0,
                                            generatedWorkingSetCount: 1
                                        ) { EmptyView() }
                                        .id(workout.id)
                                        .fwbInlinePageTitle(Text("Log Workout"))
                                    }
                                }
                            }
                    }
                    .id(stackIdentity)
                    .environment(\.clientTabDockScroll, dockScrollContext(for: tab))
                    .environment(\.clientNavigationTabID, tab.rawValue)
                    .environment(\.clientNavigationTabIsSelected, selectedTab == tab)
                    .environment(\.openClientWorkout, openWorkout)
                    .environment(\.openClientLogs, openLogs)
                    .environment(\.openClientWorkouts) {
                        visitedTabs.insert(.workouts)
                        selectedTab = .workouts
                    }
                    .opacity(selectedTab == tab ? 1 : 0)
                    .allowsHitTesting(selectedTab == tab)
                    .accessibilityHidden(selectedTab != tab)
                    .zIndex(selectedTab == tab ? 1 : 0)
                }
            }
        }
        .transaction { transaction in
            guard selectedTab != .spotter else { return }
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
    }

    var body: some View {
        rootContent
            .onChange(of: exerciseLibraryStore.exercises) { _, _ in publishWatchLibrary() }
            .onChange(of: programStore.availablePrograms) { _, _ in publishWatchLibrary() }
            .onReceive(watchLibraryNotifications) { _ in publishWatchLibrary() }
    }

    private var rootContent: some View {
        ClientDockViewport(floats: usesFloatingDock) {
            navigationStacks
        } dock: {
            if showsDock {
                ClientNavigationDock(
                    tabs: dockPreferences.layout.visible,
                    selection: dockSelection,
                    selectedTabCanReturnToRoot: (selectedTab == dockSelection || selectedTab == .community)
                        && !tabsShowingRoot.contains(selectedTab),
                    workoutExerciseListAvailable: workoutExerciseListAvailability[ClientRootTab.workouts.rawValue] == true,
                    unreadMessages: messagingStore.socialUnreadCount,
                    isMinimized: usesFloatingDock && isDockMinimized,
                    expand: { isDockMinimized = false },
                    select: selectDockTab
                )
            }
        }
        .safeAreaInset(edge: .top) {
            if let timer = companion.standaloneTimer, timer.isVisible {
                RestTimerCard(store: timer).padding(.horizontal, 12)
            }
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .background {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Color.clear
                    .task(id: Int(context.date.timeIntervalSince1970 / 60)) {
                        await refreshMondayReminder(at: context.date)
                    }
            }
            .accessibilityHidden(true)
        }
        .environment(\.activeWorkoutSessionStore, activeWorkout)
        .font(FWBFont.body)
        .tint(.fwbLime)
        .task(id: scenePhase) {
            guard scenePhase == .active, !programStore.isPreview else { return }
            await messagingStore.restorePrefetchedMessages()
            await messagingStore.refresh()
            await messagingStore.prefetchClientMessages()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                await messagingStore.refresh()
            }
        }
        .onChange(of: sessionStore.state) { state in
            if state != .signedIn(account) {
                messagingStore.invalidate()
                activeWorkout.cancelActiveReminder()
            }
        }
        .task(id: account.id) {
            AppleCompanionCoordinator.shared.activate(account: account, activeWorkoutStore: activeWorkout)
            handleWorkoutIdleReminderRoute()
            handleSystemRoute()
            handleGeneralNotificationTap()
            RememberedProfileStore.shared.remember(account: account)
            async let photoLoad: Void = profilePhotoStore.load()
            async let checkInLoad: Void = refreshCheckIns()
            async let exerciseLoad: Void = loadWatchExercises()
            await programStore.loadIfNeeded()
            guard !Task.isCancelled, case .signedIn(let currentAccount) = sessionStore.state,
                  currentAccount.id == account.id else { return }
            if !programStore.isPreview, !account.isCoach, programStore.program != nil {
                Task { await loadFitnessGoals() }
            }
            publishWatchLibrary()
            RememberedProfileStore.shared.remember(account: account, displayName: programStore.program?.clientName)
            await photoLoad
            await checkInLoad
            await notificationStore.loadIfNeeded()
            await PushRegistrationCoordinator.shared.activate(account: account)
            await exerciseLoad
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, !programStore.isPreview else { return }
            WatchCompanionBridge.shared.retryQueuedWatchWork()
            Task {
                async let weeklyReminder: Void = refreshMondayReminder(at: .now, verifyAgain: true)
                async let programRefresh: Void = programStore.refreshAfterResume()
                async let inboxRefresh: Void = notificationStore.reload()
                async let photoRefresh: Void = profilePhotoStore.load()
                async let checkInRefresh: Void = refreshCheckIns()
                _ = await (weeklyReminder, programRefresh, inboxRefresh, photoRefresh, checkInRefresh)
                if !account.isCoach, programStore.program != nil { await loadFitnessGoals() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            if !programStore.isPreview { WatchCompanionBridge.shared.retryQueuedWatchWork() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbSystemRouteRequested)) { _ in
            handleSystemRoute()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("fwbRestTimerShouldOpen"))) { _ in
            visitedTabs.insert(.workouts)
            selectedTab = .workouts
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbWorkoutIdleReminderShouldOpen)) { _ in
            handleWorkoutIdleReminderRoute()
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbNotificationInboxShouldOpen)) { _ in
            showNotificationModal(.notifications)
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbSquadNotificationTap)) { _ in
            handleGeneralNotificationTap()
        }
        .sheet(item: $modal, onDismiss: {
            if opensWorkoutsAfterGymCheckIn {
                opensWorkoutsAfterGymCheckIn = false
                openWorkoutsAfterGymCheckIn()
            }
            if let next = pendingNotificationModal {
                pendingNotificationModal = nil
                modal = next
            } else { Task { await refreshCheckIns() } }
        }) { destination in
            switch destination {
            case .detectedWorkout(let id):
                NavigationStack {
                    AppleHealthDetectedWorkoutView(account: account, workoutID: id)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { modal = nil }
                            }
                        }
                }.tint(Color.fwbLime)
            case .notifications:
                NavigationStack {
                    NotificationInboxView(store: notificationStore, messagingStore: messagingStore, account: account,
                        onWeeklyCheckInCompleted: completeMondayReminder)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { modal = nil }
                            }
                        }
                }.tint(Color.fwbLime)
            case .fitnessGoals:
                NavigationStack {
                    ClientFitnessGoalsFlow(store: fitnessGoals)
                }.tint(Color.fwbLime)
            case .squadRequests(let notificationID):
                NavigationStack {
                    ClientCommunityView(account: account, opensSquadRequests: true)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { modal = nil }
                            }
                        }
                        .task { await notificationStore.markRead(notificationID) }
                }.tint(Color.fwbLime)
            case .daily(let entry):
                DailyCheckInFlowView(account: account, readiness: dailyReadiness, programs: programStore, entry: entry, previewMode: programStore.isPreview) {
                    modal = nil
                    workoutChoicesRequest = nil
                    homeWorkoutDestination = nil
                    workoutProgramOverviewRequest = UUID()
                    visitedTabs.insert(.workouts)
                    selectedTab = .workouts
                }
            case .gym(let openWorkouts):
                GymCheckInPromptView(store: gymCheckIn, opensWorkouts: openWorkouts) {
                    opensWorkoutsAfterGymCheckIn = openWorkouts
                    modal = nil
                }
            }
        }
        .onChange(of: selectedTab) { previous, tab in
            if tab == .profile || tab == .community { squadSection = tab }
            if previous == .spotter, tab != .spotter { spotterNotificationRoute = nil }
            isDockMinimized = false
            if tab == .today { Task { await refreshCheckIns() } }
        }
        .onChange(of: activeDockPage) { _, _ in
            isDockMinimized = false
        }
        .onChange(of: dockPreferences.layout.visible) { visible in
            if !visible.contains(dockSelection) {
                selectTab(visible.first ?? .profile)
            }
        }
        .onDisappear {
            PushRegistrationCoordinator.shared.clearActiveAccount(account.id)
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbGymCheckInDidChange), perform: handleConfirmedGymCheckIn)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("fwbWorkoutExerciseListAvailabilityChanged")),
                   perform: updateWorkoutLoggerVisibility)
        .environment(\.workoutGymCheckIn, workoutGymCheckInContext)
        .environment(\.openClientSpotterNotification, openSpotterNotification)
        .environment(\.clientFitnessGoalsStore, fitnessGoals.hasLoaded ? fitnessGoals : nil)
        .environment(\.clientFitnessGoalsPreference, fitnessGoals.goals)
        .environment(\.clientFitnessGoalsMeasurementRevision, fitnessGoals.measurementRevision)
        .environment(\.clientMotionDisabled, true)
    }

    private var workoutGymCheckInContext: WorkoutGymCheckInContext {
        WorkoutGymCheckInContext(accountID: account.id, todayVisit: gymCheckIn.todayVisit,
                                 recentGymNames: gymCheckIn.recentGymNames,
                                 loadRecentGymNames: gymCheckIn.loadRecentNamedVisits)
    }

    private func handleConfirmedGymCheckIn(_ notification: Notification) {
        let sender = notification.object as? GymCheckInStore
        let owner = notification.userInfo?["accountID"] as? UUID
        guard owner == account.id, sessionStore.state == .signedIn(account),
              let visit = notification.userInfo?["visit"] as? GymVisit else { return }
        if sender !== gymCheckIn { gymCheckIn.observeConfirmedVisit(visit) }
        guard WorkoutGym.cleaned(visit.gymName) != nil else { return }

        let activeSessionID = activeWorkout.applyGymCheckIn(visit)
        let loggerID = workoutGymLoggerIDs[selectedTab.rawValue]
        guard activeSessionID != nil || loggerID != nil else { return }
        let selection = WorkoutGymCheckInSelection(accountID: account.id, loggerID: loggerID,
                                                    activeSessionID: activeSessionID, visit: visit)
        NotificationCenter.default.post(name: .fwbWorkoutGymSelectedAtCheckIn, object: nil,
                                        userInfo: ["selection": selection])
    }

    private func updateWorkoutLoggerVisibility(_ notification: Notification) {
        let tab = notification.userInfo?["tab"] as? String ?? selectedTab.rawValue
        let available = notification.userInfo?["available"] as? Bool ?? false
        workoutExerciseListAvailability[tab] = available
        if let loggerID = notification.userInfo?["loggerID"] as? UUID {
            if available { workoutGymLoggerIDs[tab] = loggerID }
            else if workoutGymLoggerIDs[tab] == loggerID { workoutGymLoggerIDs[tab] = nil }
        }
    }

    private var showsDock: Bool {
        !isKeyboardVisible && workoutExerciseListAvailability[selectedTab.rawValue] != true
            && dockHiddenByPages[selectedTab, default: []].isEmpty
    }

    private var activeDockPage: UUID? {
        showsDock ? visibleDockPages[selectedTab]?.last : nil
    }

    private var usesFloatingDock: Bool { activeDockPage != nil }

    private func dockScrollContext(for tab: ClientRootTab) -> ClientTabDockScrollContext {
        ClientTabDockScrollContext(
            bottomClearance: tab == selectedTab && !showsDock ? 0 : ClientDockMetrics.bottomClearance,
            activePage: visibleDockPages[tab]?.last,
            isMinimized: tab == selectedTab && isDockMinimized,
            setPageVisible: { page, visible in
                var pages = visibleDockPages[tab, default: []]
                pages.removeAll { $0 == page }
                if visible { pages.append(page) }
                if pages.isEmpty {
                    visibleDockPages.removeValue(forKey: tab)
                } else {
                    visibleDockPages[tab] = pages
                }
            },
            setMinimized: { page, minimized in
                guard tab == selectedTab, activeDockPage == page else { return }
                isDockMinimized = minimized
            },
            setPageHidesDock: { page, hides in
                if hides {
                    dockHiddenByPages[tab, default: []].insert(page)
                } else {
                    dockHiddenByPages[tab]?.remove(page)
                }
            }
        )
    }

    @ViewBuilder
    private func destination(for tab: ClientRootTab) -> some View {
        switch tab {
        case .today:
            ClientDashboardView(
                store: programStore, notificationStore: notificationStore, account: account,
                messagingStore: messagingStore,
                dailyReadiness: dailyReadiness, openDailyCheckIn: { entry in
                    guard dailyReadiness.state == .loaded, modal == nil else { return }
                    modal = .daily(entry)
                },
                gymCheckIns: gymCheckIn,
                openGymCheckIn: { presentGymCheckIn() },
                activeWorkout: activeWorkout,
                approvedExercises: exerciseLibraryStore.exercises,
                openWorkouts: openHomeNextWorkout,
                resumeWorkout: { session in openWorkout(.resume(session)) },
                showsCommunityPreview: false,
                onWeeklyCheckInCompleted: completeMondayReminder
            )
            .toolbar { settingsToolbarItem(identifier: "home.settings") }
        case .workouts:
            WorkoutLibraryView(store: programStore, clientEmail: account.email,
                initiallySelected: workoutProgramOverviewRequest != nil, homeDestination: homeWorkoutDestination,
                resumeSession: activeWorkout.session,
                exerciseLibraryStore: exerciseLibraryStore, observesTabDock: true)
            .toolbar { settingsToolbarItem(identifier: "routine.settings") }
        case .spotter:
            SpotterView(
                account: account, previewMode: programStore.isPreview,
                notificationUnreadCount: notificationStore.badgeUnreadCount(messages: messagingStore),
                notificationRoute: spotterNotificationRoute,
                gruntrName: programStore.isPreview ? nil : programStore.program?.clientName,
                onOpenNotifications: { showNotificationModal(.notifications) }
            )
                .id(account.id)
        case .logs:
            WorkoutHistoryView(clientEmail: account.email, dailyReadiness: dailyReadiness)
        case .progress:
            ProgressDashboardView(clientEmail: account.email, statsAccount: account)
        case .community:
            ClientCommunityView(account: account, isSocialRoot: true)
                .safeAreaInset(edge: .top, spacing: 0) { squadSections }
                .toolbar { squadToolbar }
        case .profile:
            ClientTrainingProfileView(
                account: account,
                programs: programStore,
                profilePhoto: profilePhotoStore,
                dailyReadiness: dailyReadiness,
                gymCheckIn: gymCheckIn,
                pageTitle: ClientRootTab.community.title
            )
                .safeAreaInset(edge: .top, spacing: 0) { squadSections }
                .toolbar { squadToolbar }
        case .stats:
            ClientStatsView(account: account)
        case .nutrition:
            NutritionTargetsView(store: programStore)
        case .questionnaire:
            ClientQuestionnaireView(account: account)
        case .sessions:
            ClientSessionsView(store: programStore, account: account)
        case .notifications:
            accountSettings
        }
    }

    private func settingsToolbarItem(identifier: String) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            ClientSettingsToolbarLink(identifier: identifier) { accountSettings }
        }
    }

    @ToolbarContentBuilder
    private var squadToolbar: some ToolbarContent {
        settingsToolbarItem(identifier: "profile.settings")
        ToolbarItem(placement: .topBarTrailing) {
            SocialMessagingToolbarLink(store: messagingStore)
        }
    }

    private var squadSections: some View {
        ClientSectionBar(label: "Squad sections") {
            ClientSectionButton(title: "Profile", symbol: "person.crop.circle", isSelected: selectedTab == .profile) {
                selectSquadSection(.profile)
            }
            .accessibilityIdentifier("client.squad.profile")
            ClientSectionButton(title: "Feed", symbol: "person.2", isSelected: selectedTab == .community) {
                selectSquadSection(.community)
            }
            .accessibilityIdentifier("client.squad.feed")
        }
    }

    private func selectSquadSection(_ section: ClientRootTab) {
        guard selectedTab != section else { return }
        if visitedTabs.contains(section), !tabsShowingRoot.contains(section) {
            tabRootResetRequests[section] = UUID()
        }
        selectTab(section)
    }

    private var watchLibraryNotifications: AnyPublisher<Void, Never> {
        let gymChanges = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .map { _ in WatchWorkoutLibrary.gyms(for: account.email) }
            .removeDuplicates()
            .map { _ in () }
        return NotificationCenter.default.publisher(for: WorkoutCloudSync.savedPlansDidChange)
            .map { _ in () }
            .merge(with: gymChanges)
            .receive(on: RunLoop.main)
            .eraseToAnyPublisher()
    }

    private func loadWatchExercises() async {
        guard !programStore.isPreview else { return }
        await exerciseLibraryStore.loadIfNeeded()
    }

    private func publishWatchLibrary() {
        guard !programStore.isPreview, !account.isCoach,
              case .signedIn(let currentAccount) = sessionStore.state, currentAccount.id == account.id,
              programStore.state == .loaded || !programStore.availablePrograms.isEmpty else { return }
        WatchCompanionBridge.shared.publish(library: WatchWorkoutLibrary.snapshot(
            account: account, exercises: exerciseLibraryStore.exercises, programs: programStore.availablePrograms
        ))
    }

    private var dockSelection: ClientRootTab {
        ClientRootTab.dockTabs.contains(selectedTab) ? selectedTab : .profile
    }

    private var accountSettings: some View {
        AccountView(
            account: account,
            sessionStore: sessionStore,
            programStore: programStore,
            notificationStore: notificationStore,
            messagingStore: messagingStore,
            profilePhotoStore: profilePhotoStore,
            dockPreferences: dockPreferences,
            onWeeklyCheckInCompleted: completeMondayReminder
        )
    }

    private func refreshMondayReminder(at date: Date, verifyAgain: Bool = false) async {
        guard scenePhase == .active, !programStore.isPreview,
              sessionStore.state == .signedIn(account) else { return }
        await mondayCheckIn.refresh(at: date, inbox: notificationStore, verifyAgain: verifyAgain)
    }

    private func completeMondayReminder(week: String) {
        mondayCheckIn.recordCompletion(week: week, inbox: notificationStore)
    }

    private func refreshCheckIns() async {
        guard !refreshingCheckIns, modal == nil else { return }
        refreshingCheckIns = true
        defer { refreshingCheckIns = false }
        async let readinessLoad: Void = dailyReadiness.load()
        async let gymLoad: Void = gymCheckIn.refresh()
        await readinessLoad
        await gymLoad
        guard !Task.isCancelled, !programStore.isPreview, selectedTab == .today, modal == nil,
              !workoutExerciseListAvailability.values.contains(true),
              gymCheckIn.hasLoaded,
              case .signedIn(let active) = sessionStore.state, active.id == account.id,
              gymPromptHistory.shouldPresent(account: account, isCheckedInToday: gymCheckIn.isCheckedInToday) else { return }
        presentGymCheckIn(openWorkouts: true)
    }

    private func presentGymCheckIn(openWorkouts: Bool = false) {
        guard modal == nil, sessionStore.state == .signedIn(account), !gymCheckIn.isCheckedInToday else { return }
        if !programStore.isPreview { gymPromptHistory.recordPresentation(account: account) }
        modal = .gym(openWorkouts: openWorkouts)
    }

    private func openWorkoutsAfterGymCheckIn() {
        guard sessionStore.state == .signedIn(account) else { return }
        if activeWorkout.session != nil || workoutExerciseListAvailability[ClientRootTab.workouts.rawValue] == true {
            selectTab(.workouts)
        } else {
            openHomeNextWorkout(.routines)
        }
    }

    private func handleSystemRoute() {
        guard sessionStore.state == .signedIn(account) else { return }
        if let detected = FWBSystemRouter.shared.consumeHealthWorkout(accountID: account.id) {
            pendingNotificationModal = nil
            visitedTabs.insert(.logs)
            selectedTab = .logs
            // Present the imported activity directly while preserving any retained
            // navigation stack or unfinished workout underneath it.
            modal = .detectedWorkout(detected.healthkitID)
            return
        }
        guard let route = FWBSystemRouter.shared.consumePendingRoute() else { return }
        if case .resumeWorkout(let id) = route {
            guard let session = activeWorkout.session, session.id == id else { return }
            if let rawTab = AppleCompanionCoordinator.shared.attachedLoggerTabID(sessionID: id),
               let tab = ClientRootTab(rawValue: rawTab) {
                visitedTabs.insert(tab)
                selectedTab = tab
            } else {
                openWorkout(.resume(session))
            }
            return
        }
        visitedTabs.insert(.workouts)
        selectedTab = .workouts
        if case .startRestTimer(let seconds) = route {
            AppleCompanionCoordinator.shared.startStandaloneRest(seconds: seconds)
        }
    }

    private func loadFitnessGoals() async {
        await fitnessGoals.load()
        if fitnessGoals.needsFirstLogin, modal?.id != Modal.fitnessGoals.id {
            showNotificationModal(.fitnessGoals)
        }
    }

    private func showNotificationModal(_ destination: Modal) {
        guard sessionStore.state == .signedIn(account) else { return }
        if modal == nil { modal = destination } else { pendingNotificationModal = destination }
    }

    private func openSpotterNotification(_ notification: ClientNotification) -> Bool {
        guard sessionStore.state == .signedIn(account), notification.opensSpotter(for: account) else { return false }
        if case .notifications = modal { modal = nil }
        if !tabsShowingRoot.contains(.spotter) { tabRootResetRequests[.spotter] = UUID() }
        spotterNotificationRoute = SpotterNotificationRoute(opensSavedInterests: notification.isSpotterRequest)
        selectTab(.spotter)
        return true
    }

    private func handleGeneralNotificationTap() {
        guard sessionStore.state == .signedIn(account),
              let id = SquadNotificationTapRouter.shared.consume() else { return }
        let revision = UUID()
        notificationTapRevision = revision
        Task {
            let notification = await notificationStore.loadNotificationForTap(id, account: account)
            guard revision == notificationTapRevision else { return }
            if let notification, openSpotterNotification(notification) {
                await notificationStore.markRead(notification.id)
                return
            }
            let opensSquad = notification?.opensSquadRequests(for: account) == true
            showNotificationModal(opensSquad ? .squadRequests(id) : .notifications)
        }
    }

    private func handleWorkoutIdleReminderRoute() {
        guard sessionStore.state == .signedIn(account),
              let pendingID = WorkoutIdleReminderRouter.shared.pendingSessionID else { return }
        _ = WorkoutIdleReminderRouter.shared.consume()
        guard let session = activeWorkout.session, session.id == pendingID else { return }
        openWorkout(.resume(session))
    }

    private func navigationStackIdentity(for tab: ClientRootTab) -> ClientTabStackIdentity {
        ClientTabStackIdentity(
            routeRequest: tab == .workouts ? workoutProgramOverviewRequest ?? workoutChoicesRequest : nil,
            rootReset: tabRootResetRequests[tab]
        )
    }

    private func trackTabRoot(_ tab: ClientRootTab, in identity: ClientTabStackIdentity, isVisible: Bool) {
        // A departing stack must not clear the visibility reported by its replacement.
        guard navigationStackIdentity(for: tab) == identity else { return }
        if isVisible {
            tabsShowingRoot.insert(tab)
        } else {
            tabsShowingRoot.remove(tab)
        }
    }

    private func selectDockTab(_ tab: ClientRootTab) {
        let tab = tab == .profile ? squadSection : tab
        // Switching tabs only reveals the stack that was already there.
        guard selectedTab == tab, workoutExerciseListAvailability[tab.rawValue] != true else {
            selectTab(tab)
            return
        }
        guard !tabsShowingRoot.contains(tab) else { return }

        if tab == .workouts {
            workoutChoicesRequest = nil
            workoutProgramOverviewRequest = nil
            homeWorkoutDestination = nil
            routedWorkout = nil
        }
        isDockMinimized = false
        tabRootResetRequests[tab] = UUID()
    }

    private func selectTab(_ tab: ClientRootTab) {
        if tab == .workouts, selectedTab == .workouts,
           workoutExerciseListAvailability[tab.rawValue] == true {
            NotificationCenter.default.post(
                name: Notification.Name("fwbWorkoutExerciseListRequested"),
                object: nil,
                userInfo: ["tab": tab.rawValue]
            )
            return
        }

        visitedTabs.insert(tab)
        selectedTab = tab
    }

    private func openHomeNextWorkout(_ requested: HomeWorkoutDestination) {
        // Never reset the Workouts stack for a real active session.
        if let session = activeWorkout.session {
            openWorkout(.resume(session))
            return
        }
        switch requested {
        case .quickStart:
            openWorkout(.start(WorkoutLibraryView.customWorkout))
            return
        case .startScheduled(let id):
            let date = Date()
            let today = ReadinessCheckIn.localDateKey(for: date)
            let entries = (try? CalendarWorkoutStorage.load(clientEmail: account.email)) ?? []
            if let entry = entries.first(where: { $0.id == id && $0.date == today && $0.completedAt == nil }),
               entry.plan.source != .assigned || programStore.personalTrainingPrograms(for: account.email)
                .contains(where: { program in program.workouts.contains(where: { $0.id == entry.plan.sourceID }) }) {
                openWorkout(.scheduled(entry, date: date))
            } else {
                openHomeNextWorkout(.routines)
            }
            return
        case .recommendedFocus(let focus, let intensity):
            openWorkout(.recommendedFocus(focus, intensity: intensity))
            return
        case .recommendedAssigned(let workoutID):
            if let program = programStore.personalTrainingPrograms(for: account.email).first(where: {
                $0.workouts.contains { $0.id == workoutID }
            }), let workout = program.workouts.first(where: { $0.id == workoutID && !$0.exercises.isEmpty }),
               programStore.workoutLayoutSaveState != .saving {
                programStore.selectProgram(program.id)
                openWorkout(.start(workout))
            } else {
                openHomeNextWorkout(.routines)
            }
            return
        default:
            break
        }
        let destination: HomeWorkoutDestination
        if case .personalTraining(let workoutID) = requested {
            if let program = programStore.personalTrainingPrograms(for: account.email).first(where: {
                $0.workouts.contains { $0.id == workoutID }
            }) {
                programStore.selectProgram(program.id)
                destination = requested
            } else {
                destination = .routines
            }
        } else {
            destination = requested
        }
        homeWorkoutDestination = destination
        workoutProgramOverviewRequest = nil
        workoutChoicesRequest = UUID()
        routedWorkout = nil
        selectTab(.workouts)
    }

    private var loggerSuggestedExercises: [Exercise] {
        ExerciseLibrary.items.map(\.exercise)
            + (programStore.program?.workouts.flatMap(\.exercises) ?? [])
    }

    @ViewBuilder
    private func recommendedWorkoutGenerator(_ focus: HomeWorkoutRecommendation.Focus,
                                              intensity: WorkoutGenerationIntensity?) -> some View {
        let defaults = fitnessGoals.goals?.generatorPreferences ?? .init()
        let preferences = focus.preferences(from: defaults, suggestedIntensity: intensity)
        #if DEBUG
        if programStore.isPreview {
            WorkoutGeneratorView(previewLibrary: WorkoutGeneratorAuditRootView.library,
                                 initialPreferences: preferences, clientEmail: account.email)
        } else {
            WorkoutGeneratorView(clientEmail: account.email, initialPreferences: preferences)
        }
        #else
        WorkoutGeneratorView(clientEmail: account.email, initialPreferences: preferences)
        #endif
    }

    private func openWorkout(_ route: ClientWorkoutRoute) {
        if case .squadTemplate(_, let owner) = route {
            guard owner == account.id, !account.isCoach, !programStore.isPreview,
                  AppConfiguration.supabase.auth.currentSession?.user.id == owner,
                  activeWorkout.session == nil, activeWorkout.storageError == nil,
                  routedWorkout == nil else { return }
        }
        visitedTabs.insert(.workouts)
        selectedTab = .workouts
        routedWorkout = route
    }

    private func openLogs() {
        selectTab(.logs)
    }

    private func routedWorkoutBinding(for tab: ClientRootTab) -> Binding<Bool> {
        Binding(
            get: { tab == .workouts && routedWorkout != nil },
            set: { if tab == .workouts && !$0 { routedWorkout = nil } }
        )
    }

}

private struct ClientSettingsToolbarLink<Destination: View>: View {
    let identifier: String
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination) {
            Image(systemName: "gearshape")
                .accessibilityLabel("Settings")
        }
        .accessibilityIdentifier(identifier)
    }
}

private struct ClientTrainingProfileView: View {
    @Environment(\.clientFitnessGoalsStore) private var fitnessGoalsStore
    @Environment(\.clientFitnessGoalsPreference) private var fitnessGoalsPreference
    let account: SignedInAccount
    @ObservedObject var programs: ClientProgramStore
    @ObservedObject var profilePhoto: ProfilePhotoStore
    let dailyReadiness: DailyReadinessStore
    @ObservedObject var gymCheckIn: GymCheckInStore

    @Environment(\.clientNavigationTabIsSelected) private var isSelected
    @Environment(\.activeWorkoutSessionStore) private var activeWorkout
    private var duoLayout = ClientDuoLayout()
    @StateObject private var history: WorkoutHistoryStore
    @State private var circlesCount: Int?
    @State private var showsEarnedBadges = false
    @State private var activityRefreshID = UUID()
    @State private var gymVisitRequestID = UUID()
    @State private var profileVisits: [String: GymVisit] = [:]
    private let sample: ClientProfileSample?
    private let pageTitle: String

    init(account: SignedInAccount, programs: ClientProgramStore, profilePhoto: ProfilePhotoStore,
         dailyReadiness: DailyReadinessStore, gymCheckIn: GymCheckInStore, history: WorkoutHistoryStore? = nil,
         sample: ClientProfileSample? = nil, pageTitle: String = "Profile") {
        self.account = account
        self.programs = programs
        self.profilePhoto = profilePhoto
        self.dailyReadiness = dailyReadiness
        self.gymCheckIn = gymCheckIn
        self.sample = sample
        self.pageTitle = pageTitle
        _history = StateObject(wrappedValue: history ?? WorkoutHistoryStore())
    }

    var body: some View {
        let sessions = finishedHistory
        let achievements = history.hasCompleteHistory ? ClientAchievementEngine.evaluate(
            records: sessions.flatMap(\.records), today: AchievementDisplay.today
        ) : nil
        let layout = duoLayout.showsColumns
            ? AnyLayout(HStackLayout(alignment: .top, spacing: duoLayout.columnSpacing))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
        duoLayout.measuring(ScrollView {
            layout {
                VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    ProfilePhotoAvatar(data: profilePhoto.imageData, size: 66)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(sample?.name ?? programs.program?.clientName ?? "Your profile")
                            .fwbPageTitleHighlight()
                            .font(FWBFont.title2.weight(.bold))
                            .accessibilityAddTraits(.isHeader)
                        ClientProfileCounts(
                            squad: sample?.squad ?? circlesCount,
                            badges: achievements?.badges.filter(\.unlocked).count,
                            records: achievements?.prCount,
                            gymWorkouts: history.hasCompleteHistory ? Self.gymWorkoutCount(in: sessions) : nil,
                            openBadges: { showsEarnedBadges = true }
                        )
                        if let remaining = currentSessionPackBalance {
                            Label {
                                if remaining == 1 { Text("1 session left in current pack") }
                                else { Text("\(remaining) sessions left in current pack") }
                            } icon: {
                                Image(systemName: "calendar.badge.checkmark")
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.fwbMuted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("profile.personalTrainingSessionsRemaining")
                        }
                    }
                }
                profileFitnessGoals
                if fitnessGoalsStore != nil && !account.isCoach && !programs.isPreview {
                    NavigationLink {
                        ClientFitnessGoalsDestination()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "location").foregroundStyle(Color.fwbHeading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Training Location").font(FWBFont.subheadline.weight(.semibold))
                                Text(fitnessGoalsPreference?.trainingLocation ?? "Add your city")
                                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(FWBFont.footnote.weight(.semibold))
                                .foregroundStyle(Color.fwbMuted)
                        }
                        .frame(minHeight: 44)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 3)
                        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
                VStack(spacing: 8) {
                    if !account.isCoach && (!programs.isPreview || sample != nil) {
                        ClientProfileMeasurementsCard(
                            account: account, store: sample?.measurements,
                            heightInches: fitnessGoalsPreference?.heightInches
                        )
                            .id(account.id)
                    }
                    ClientProfileTrainingSnapshot(history: history)
                }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(width: duoLayout.showsColumns ? duoLayout.leadingColumnWidth : nil)
                VStack(alignment: .leading, spacing: 12) {
                profileShortcuts
                ClientProfileActivityFeed(
                    account: account,
                    sessions: sessions,
                    achievements: achievements,
                    gymVisits: sample?.visits ?? gymVisits,
                    historyState: programs.isPreview ? .loaded : history.state,
                    isPreview: programs.isPreview,
                    refreshID: activityRefreshID,
                    retry: refreshProfile
                )
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding(FWBLayout.pagePadding)
        })
        .observesClientTabDockScroll()
        .background(Color.fwbBackground.ignoresSafeArea())
        .fwbInlinePageTitle(Text(pageTitle))
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .task(id: isSelected) {
            guard isSelected, !programs.isPreview else { return }
            async let workouts: Void = loadProfileHistory()
            async let visits: Void = refreshGymVisits()
            await loadCirclesCount()
            await workouts
            await visits
        }
        .refreshable { await refreshProfile() }
        .onReceive(NotificationCenter.default.publisher(for: .fwbWorkoutHistoryDidChange)
            .merge(with: NotificationCenter.default.publisher(for: .fwbForegroundRefresh))) { _ in
            guard !programs.isPreview else { return }
            Task { await history.reload(email: account.email) }
        }
        .sheet(isPresented: $showsEarnedBadges) {
            NavigationStack {
                ClientProfileEarnedBadgesView(
                    badges: achievements?.badges.filter(\.unlocked),
                    clientEmail: account.email,
                    history: history,
                    isPreview: programs.isPreview
                )
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showsEarnedBadges = false }
                    }
                }
            }
        }
    }

    private var finishedHistory: [WorkoutHistorySession] {
        guard let activeID = activeWorkout?.session?.id else { return history.sessions }
        return history.sessions.filter { $0.sessionID != activeID }
    }

    private static func gymWorkoutCount(in sessions: [WorkoutHistorySession]) -> Int {
        let today = AchievementDisplay.today
        return sessions.filter { session in
            guard session.entryDate <= today else { return false }
            guard let gym = WorkoutGym.cleaned(session.gymName) else { return false }
            return !["Home", "Outdoors", "Home / Outdoors", "Home/Outdoors"].contains {
                WorkoutGym.matches(gym, selectedGym: $0)
            }
        }.count
    }

    private func refreshGymVisits() async {
        let request = UUID()
        gymVisitRequestID = request
        let backend = SupabaseGymCheckInBackend()
        guard let visits = try? await backend.profileVisits(account: account, through: AchievementDisplay.today),
              !Task.isCancelled, gymVisitRequestID == request, backend.currentAccount?.id == account.id else { return }
        profileVisits = Dictionary(visits.map { ($0.entryDate, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var gymVisits: [GymVisit] {
        Array(profileVisits.merging(gymCheckIn.visitsByDate) { _, latest in latest }.values)
    }

    private func loadProfileHistory() async {
        if history.state == .loading {
            // Switching tabs can cancel the prior load before it publishes a terminal state.
            await history.reload(email: account.email)
        } else {
            await history.loadIfNeeded(email: account.email)
        }
    }

    private var currentSessionPackBalance: Int? {
        guard !account.isCoach, !programs.isPreview,
              AppConfiguration.supabase.auth.currentSession?.user.id == account.id else { return nil }
        return programs.currentPersonalTrainingPackBalance(for: account.email)
    }

    private func refreshProfile() async {
        guard !programs.isPreview else { return }
        async let workouts: Void = history.reload(email: account.email)
        async let visits: Void = refreshGymVisits()
        async let currentProgram: Void = programs.reload()
        await loadCirclesCount()
        await workouts
        await visits
        await currentProgram
        activityRefreshID = UUID()
    }

    @ViewBuilder private var profileFitnessGoals: some View {
        if fitnessGoalsStore != nil && !account.isCoach && !programs.isPreview {
            let goal = fitnessGoalsPreference?.goal.flatMap(ClientFitnessGoals.Goal.init(rawValue:))
            NavigationLink {
                ClientFitnessGoalsDestination()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "target")
                        .foregroundStyle(Color.fwbHeading)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fitness Goals")
                            .font(FWBFont.subheadline.weight(.semibold))
                            .foregroundStyle(Color.fwbInk)
                        Text(goal?.title ?? "Set your training goal")
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(FWBFont.footnote.weight(.semibold))
                        .foregroundStyle(Color.fwbMuted)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .padding(.horizontal, 12)
                .padding(.vertical, 3)
                .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the fitness goals editor")
            .accessibilityIdentifier("profile.fitnessGoals")
        }
    }

    private var profileShortcuts: some View {
        VStack(spacing: 0) {
            NavigationLink {
                WorkoutHistoryView(clientEmail: account.email, dailyReadiness: dailyReadiness, showsCloseButton: true,
                                   showsSavedAnalysis: !account.isCoach)
            } label: {
                profileLink("Workout History", detail: "Completed workouts and saved analysis", icon: "clock.arrow.circlepath")
            }
            .accessibilityIdentifier("profile.workoutHistory")
            FWBRule()
            NavigationLink {
                ProgressDashboardView(clientEmail: account.email, statsAccount: account, showsCloseButton: true,
                                      showsWorkoutUnwrapped: !programs.isPreview)
            } label: {
                profileLink("Progress", detail: "Personal records and training trends", icon: "chart.xyaxis.line")
            }
            .accessibilityIdentifier("profile.progress")
            if !account.isCoach, !programs.isPreview, let url = URL(string: "https://gruntr.app/weekly-coaching.html") {
                FWBRule()
                Link(destination: url) {
                    profileLink("Weekly Coaching Note", detail: "Your weekly summary and game plan", icon: "doc.text")
                }
                .accessibilityIdentifier("profile.weeklyCoachingNote")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 3)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 14))
        .buttonStyle(.plain)
    }

    private func profileLink(_ title: String, detail: String, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(Color.fwbHeading)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbInk)
                Text(detail)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(FWBFont.footnote.weight(.semibold))
                .foregroundStyle(Color.fwbMuted)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 5)
        .frame(minHeight: 49)
        .contentShape(Rectangle())
    }

    private func loadCirclesCount() async {
        let client = AppConfiguration.supabase
        guard !account.isCoach, client.auth.currentUser?.id == account.id else { return }
        let id = account.id.uuidString.lowercased()
        let response = try? await client.from("client_community_connections")
            .select("id", head: true, count: .exact)
            .eq("status", value: "accepted")
            .or("user_a.eq.\(id),user_b.eq.\(id)")
            .execute()
        guard !Task.isCancelled, client.auth.currentUser?.id == account.id else { return }
        circlesCount = response?.count
    }
}

private struct ClientProfileSample {
    let name: String
    let squad: Int
    let visits: [GymVisit]
    let measurements: ClientStatsStore
}

#if DEBUG
@MainActor
struct ClientProfileActivityAuditView: View {
    private let account = SignedInAccount(id: UUID(), email: "profile-activity-audit@example.invalid")
    @StateObject private var programs = ClientProgramStore(previewProgram: .preview)

    var body: some View {
        let yesterday = dayKey(daysAgo: 1)
        let measurements = [12, 26, 45].enumerated().map { index, age in
            let entry = PendingMeasurementMutation(
                clientEmail: account.email, entryDate: dayKey(daysAgo: age),
                bodyweight: [158.2, 160.2, 157.1][index], bodyfat: 10.6, muscleMass: nil,
                measurements: ["waist": 31.5], goalNote: "", expectedRemoteUpdatedAt: nil
            )
            return ClientMeasurementEntry(id: entry.id, mutation: entry)
        }
        let stats = ClientStatsStore(
            client: SupabaseClient(supabaseURL: URL(string: "https://profile-activity-audit.example.invalid")!, supabaseKey: "preview"),
            measurementLoader: { _ in measurements }, photoLoader: { _ in [] },
            measurementSynchronizer: { ClientMeasurementEntry(id: $0.id, mutation: $0) },
            retriesPendingMeasurements: false
        )
        let visits = [GymVisit(clientEmail: account.email, entryDate: yesterday, gymName: "Alex Fitness")]
        NavigationStack {
            ClientTrainingProfileView(
                account: account, programs: programs, profilePhoto: ProfilePhotoStore(accountID: account.id),
                dailyReadiness: DailyReadinessStore(previewCheckIn: nil, clientEmail: account.email),
                gymCheckIn: GymCheckInStore(account: account, previewMode: true),
                history: WorkoutHistoryStore(previewSessions: sessions),
                sample: ClientProfileSample(name: "Benjamin", squad: 1, visits: visits, measurements: stats)
            )
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ClientSettingsToolbarLink(identifier: "profile.settings") { Text("Settings") }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var sessions: [WorkoutHistorySession] {
        [0, 3, 8, 16, 23].map { age in
            let completed = Calendar.current.date(byAdding: .day, value: -age, to: Date()) ?? Date()
            let day = ReadinessCheckIn.localDateKey(for: completed)
            let id = UUID()
            let title = age == 0 ? "Shoulders, Arms & Core" : "Upper Body Workout"
            let exercises = ["Dumbbell Shoulder Press", "Cable Curl", "Rope Triceps Pushdown", "Dumbbell Lateral Raise", "Cable Crunch"]
            let rows = exercises.enumerated().flatMap { order, name in
                (1...2).map { set in
                    WorkoutHistoryRecord(
                        sessionID: id, entryDate: day, workoutTitle: title, exerciseCode: "A\(order + 1)",
                        exerciseName: name, gymName: "Fitness SF Soma", exerciseOrder: order, setNumber: set,
                        weightUsed: Double(50 - age + order), reps: 12, notes: nil, completedAt: completed,
                        setType: .working, workoutDurationSeconds: 2_820
                    )
                }
            }
            return WorkoutHistorySession(entryDate: day, workoutTitle: title, records: rows)
        }
    }

    private func dayKey(daysAgo: Int) -> String {
        let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
        return ReadinessCheckIn.localDateKey(for: date)
    }
}
#endif

private struct ClientProfileCounts: View {
    let squad: Int?
    let badges: Int?
    let records: Int?
    let gymWorkouts: Int?
    let openBadges: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 11) {
                squadCount
                badgeCount
                prCount
                gymCount
            }
            .fixedSize()
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 12) { squadCount; badgeCount }
                HStack(spacing: 12) { prCount; gymCount }
            }
        }
        .font(FWBFont.footnote.weight(.semibold))
        .monospacedDigit()
    }

    private var squadCount: some View {
        metric("Squad members", count: squad, icon: "person.2", color: .fwbHeading)
            .accessibilityIdentifier("profile.circles.count")
    }

    private var badgeCount: some View {
        Button(action: openBadges) {
            value(badges, icon: "medal", color: .fwbGoldText)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Badges earned")
        .accessibilityValue(badges?.formatted() ?? "Unavailable")
        .accessibilityHint("View earned badges")
        .accessibilityIdentifier("profile.badges.viewEarned")
    }

    private var prCount: some View {
        metric("Personal records", count: records, icon: "trophy", color: colorScheme == .dark
            ? Color(red: 0.78, green: 0.64, blue: 1)
            : Color(red: 0.36, green: 0.22, blue: 0.65))
            .accessibilityIdentifier("profile.records.count")
    }

    private var gymCount: some View {
        metric("Gym workouts logged", count: gymWorkouts, icon: "dumbbell", color: colorScheme == .dark
            ? Color(red: 0.34, green: 0.86, blue: 0.64)
            : .fwbSuccessText)
            .accessibilityIdentifier("profile.gymWorkouts.count")
    }

    private func metric(_ title: String, count: Int?, icon: String, color: Color) -> some View {
        value(count, icon: icon, color: color)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(count?.formatted() ?? "Unavailable")
    }

    private func value(_ count: Int?, icon: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).foregroundStyle(color)
            Text(count?.formatted() ?? "—").foregroundStyle(Color.fwbWarmWhite)
        }
        .lineLimit(1)
    }
}

private enum ClientDockStyle {
    static let surface = Color.fwbSurfaceSoft
    static let border = Color.fwbBorder
    static let inactive = Color.fwbMuted
    static let selected = Color.fwbActionTint
    static let electricBlue = Color.fwbAccentFill
}

enum ClientDockMetrics {
    static let verticalInset: CGFloat = 8
    static let compactSize: CGFloat = 52
    static let maximumWidth: CGFloat = 380
    static let pillPadding: CGFloat = 4
    static let iconSize: CGFloat = 28
    static let lensSize: CGFloat = 40
    static let itemHeight: CGFloat = 54
    static let expandedHeight = itemHeight + 2 * pillPadding
    static let bottomClearance = expandedHeight + 2 * verticalInset
}

extension View {
    func observesClientTabDockScroll(
        isEnabled: Bool = true, hasPinnedBottomControls: Bool = false, localDockMinimized: Binding<Bool>? = nil
    ) -> some View {
        modifier(ClientTabDockScrollObserver(
            isEnabled: isEnabled, hasPinnedBottomControls: hasPinnedBottomControls, localDockMinimized: localDockMinimized
        ))
    }

    func withoutClientTabDock() -> some View {
        environment(\.clientTabDockScroll, nil)
    }

    func hidesClientTabDock() -> some View {
        modifier(ClientTabDockHiddenPage())
    }
}

private struct ClientTabDockHiddenPage: ViewModifier {
    @Environment(\.clientTabDockScroll) private var dock
    @State private var page = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { dock?.setPageHidesDock(page, true) }
            .onDisappear { dock?.setPageHidesDock(page, false) }
    }
}

private struct ClientTabDockScrollObserver: ViewModifier {
    @Environment(\.clientTabDockScroll) private var dock
    @Environment(\.clientNavigationTabIsSelected) private var isSelectedTab
    @State private var pageID = UUID()
    @State private var isUserScrolling = false
    @State private var referenceOffset: CGFloat?
    let isEnabled: Bool
    let hasPinnedBottomControls: Bool
    let localDockMinimized: Binding<Bool>?

    func body(content: Content) -> some View {
        let registeredDock = localDockMinimized == nil ? dock : nil
        if isEnabled, localDockMinimized != nil || registeredDock != nil {
            observedScroll(content: content)
                .onAppear { registeredDock?.setPageVisible(pageID, true) }
                .onDisappear { registeredDock?.setPageVisible(pageID, false) }
        } else {
            content
        }
    }

    @ViewBuilder
    private func observedScroll(content: Content) -> some View {
        let clearance = localDockMinimized == nil && !hasPinnedBottomControls && dock?.activePage == pageID
            ? dock?.bottomClearance ?? 0 : 0
        if #available(iOS 18, *) {
            content
                .contentMargins(.bottom, clearance, for: .scrollContent)
                .onScrollPhaseChange { _, phase in
                    // A fling can reverse as it settles at the edge. Only a
                    // change in direction while dragging should toggle the dock.
                    isUserScrolling = phase == .interacting
                    referenceOffset = nil
                }
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    let offset = geometry.contentOffset.y + geometry.contentInsets.top
                    let extent = geometry.contentSize.height - geometry.containerSize.height
                        + geometry.contentInsets.top + geometry.contentInsets.bottom
                    return min(max(0, offset), max(0, extent)).rounded()
                } action: { previous, current in
                    updateDock(from: previous, to: current)
                }
        } else {
            content.contentMargins(.bottom, clearance, for: .scrollContent)
        }
    }

    private func updateDock(from previous: CGFloat, to current: CGFloat) {
        guard isSelectedTab else { return }
        let minimized: Binding<Bool>
        if let localDockMinimized {
            minimized = localDockMinimized
        } else {
            guard let dock, dock.activePage == pageID else { return }
            minimized = Binding(get: { dock.isMinimized }, set: { dock.setMinimized(pageID, $0) })
        }
        if current <= 4, minimized.wrappedValue {
            referenceOffset = current
            minimized.wrappedValue = false
            return
        }
        guard isUserScrolling else { return }

        let reference = referenceOffset ?? previous
        if minimized.wrappedValue {
            let peak = max(reference, current)
            referenceOffset = peak
            if peak - current >= 12 {
                referenceOffset = current
                minimized.wrappedValue = false
            }
        } else {
            let low = min(reference, current)
            referenceOffset = low
            if current >= 28, current - low >= 18 {
                referenceOffset = current
                minimized.wrappedValue = true
            }
        }
    }
}

struct ClientDockGlassBackground<S: Shape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S
    var surfaceColor = ClientDockStyle.surface
    var tintOpacity = 0.5

    func body(content: Content) -> some View {
        content.background {
            surface.accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var surface: some View {
        if reduceTransparency {
            shape.fill(surfaceColor)
        } else if #available(iOS 26, *) {
            shape.fill(.clear)
                .glassEffect(.regular.tint(surfaceColor.opacity(tintOpacity)), in: shape)
        } else {
            shape.fill(.ultraThinMaterial)
                .overlay { shape.fill(surfaceColor.opacity(tintOpacity)) }
        }
    }
}

private struct ClientDockPressedKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var clientDockPressed: Bool {
        get { self[ClientDockPressedKey.self] }
        set { self[ClientDockPressedKey.self] = newValue }
    }
}

struct ClientDockButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .environment(\.clientDockPressed, configuration.isPressed)
    }
}

private struct ClientDockIconLens: ViewModifier {
    @Environment(\.clientDockPressed) private var isPressed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    let isSelected: Bool

    func body(content: Content) -> some View {
        let blue = colorScheme == .dark ? ClientDockStyle.electricBlue : ClientDockStyle.selected
        let showsLens = isSelected || isPressed
        let moves = isPressed && !reduceMotion

        content
            .frame(width: ClientDockMetrics.lensSize, height: ClientDockMetrics.lensSize)
            .background {
                Circle()
                    .fill(blue.opacity(0.16))
                    .overlay {
                        Circle().fill(.linearGradient(
                            colors: [.white.opacity(colorScheme == .dark ? 0.22 : 0.55), .clear],
                            startPoint: .topLeading, endPoint: .center
                        ))
                    }
                    .overlay { Circle().strokeBorder(blue.opacity(0.5)) }
                    .opacity(showsLens ? 1 : 0)
                    .overlay {
                        Circle()
                            .fill(.white.opacity(0.22))
                            .opacity(isPressed ? 1 : 0)
                            .animation(reduceMotion || isPressed ? nil : .easeOut(duration: 0.18), value: isPressed)
                    }
                    .allowsHitTesting(false)
            }
            .scaleEffect(moves ? 0.91 : 1)
            .offset(y: moves ? 1 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: isPressed ? 0.075 : 0.135), value: isPressed)
    }
}

struct ClientDockSurface<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var maximumWidth = ClientDockMetrics.maximumWidth
    var isMinimized = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        let height = isMinimized ? ClientDockMetrics.compactSize : ClientDockMetrics.expandedHeight
        GeometryReader { geometry in
            let width = min(geometry.size.width, isMinimized ? ClientDockMetrics.compactSize : maximumWidth)
            let fold = ClientDuoLayout.fold(in: geometry)
            let center = fold.map { max(width / 2, min(geometry.size.width - width / 2, $0.midX / 2)) }
                ?? geometry.size.width / 2
            content()
                .padding(isMinimized ? 0 : ClientDockMetrics.pillPadding)
                .frame(width: width, height: height)
                .modifier(ClientDockGlassBackground(shape: Capsule(), tintOpacity: 0.38))
                .clipShape(Capsule())
                .overlay { Capsule().strokeBorder(ClientDockStyle.border).allowsHitTesting(false) }
                .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
                .position(x: isMinimized ? width / 2 : center, y: height / 2)
        }
        .frame(height: height)
        .padding(.horizontal, 20)
        .padding(.vertical, ClientDockMetrics.verticalInset)
        .animation(reduceMotion ? nil : .spring(duration: 0.34, bounce: 0.12), value: isMinimized)
    }
}

struct ClientCollapsedDockButton: View {
    @Environment(\.colorScheme) private var colorScheme
    let unreadCount: Int
    let identifier: String
    let expand: () -> Void

    var body: some View {
        Button(action: expand) {
            ClientRootTab.spotter.dockGlyph
                .frame(width: 32, height: 24)
                .foregroundStyle(colorScheme == .dark ? ClientDockStyle.electricBlue : ClientDockStyle.selected)
                .modifier(ClientDockIconLens(isSelected: false))
                .overlay(alignment: .topTrailing) {
                    if unreadCount > 0 { UnreadMessageCountBadge(count: unreadCount) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Circle())
        }
        .buttonStyle(ClientDockButtonStyle())
        .accessibilityLabel("Show tabs")
        .accessibilityValue(unreadCount > 0 ? "\(unreadCount) unread" : "")
        .accessibilityIdentifier(identifier)
    }
}

private struct ClientDockTabIcon<Icon: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.clientDockPressed) private var isPressed
    var isSelected = false
    var unreadCount = 0
    var showsExerciseCue = false
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        let iconInk = if isSelected || isPressed {
            colorScheme == .dark ? ClientDockStyle.electricBlue : ClientDockStyle.selected
        } else {
            ClientDockStyle.inactive
        }
        icon()
            .frame(width: ClientDockMetrics.iconSize, height: ClientDockMetrics.iconSize)
            .foregroundStyle(iconInk)
            .modifier(ClientDockIconLens(isSelected: isSelected))
            .overlay(alignment: .topTrailing) {
                if unreadCount > 0 {
                    UnreadMessageCountBadge(count: unreadCount).offset(x: 5, y: -1)
                }
            }
            .overlay(alignment: .top) {
                if showsExerciseCue {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(ClientDockStyle.selected)
                        .offset(y: -9)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: ClientDockMetrics.itemHeight)
            .contentShape(Rectangle())
    }
}

/// Tab roots reserve clearance inside their scroll content. Deeper screens can
/// keep their own bottom controls above the dock without forwarding an inset.
struct ClientDockViewport<Content: View, Dock: View>: View {
    var floats = false
    @ViewBuilder let content: () -> Content
    @ViewBuilder let dock: () -> Dock

    var body: some View {
        let layout = floats ? AnyLayout(ZStackLayout(alignment: .bottom)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            dock()
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ClientNavigationDock: View {
    let tabs: [ClientRootTab]
    let selection: ClientRootTab
    let selectedTabCanReturnToRoot: Bool
    let workoutExerciseListAvailable: Bool
    var unreadMessages = 0
    var isMinimized = false
    var expand: () -> Void = {}
    let select: (ClientRootTab) -> Void

    var body: some View {
        ClientDockSurface(isMinimized: isMinimized) {
            ZStack {
                if isMinimized {
                    ClientCollapsedDockButton(
                        unreadCount: unreadMessages, identifier: "client.navigation.expand", expand: expand
                    )
                    .transition(.opacity)
                } else {
                    expandedDock.transition(.opacity)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(FWBBrand.productName) sections")
    }

    private var expandedDock: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { tab in
                tabButton(tab)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("client.navigation.dock")
    }

    private func tabButton(_ tab: ClientRootTab) -> some View {
        let isSelected = selection == tab
        let showsExerciseCue = tab == .workouts && workoutExerciseListAvailable
        let hint: String
        if isSelected && showsExerciseCue {
            hint = "Show current workout exercises"
        } else if isSelected && selectedTabCanReturnToRoot {
            hint = "Return to \(tab.dockTitle) start"
        } else {
            hint = "Open \(tab.dockTitle)"
        }
        return Button {
            select(tab)
        } label: {
            ClientDockTabIcon(
                isSelected: isSelected,
                unreadCount: tab == .profile ? unreadMessages : 0,
                showsExerciseCue: showsExerciseCue
            ) {
                tab.dockIcon
            }
        }
        .buttonStyle(ClientDockButtonStyle())
        .accessibilityLabel(tab.dockTitle)
        .accessibilityValue(tab == .profile && unreadMessages > 0 ? "\(unreadMessages) unread" : "")
        .accessibilityHint(hint)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("client.navigation.\(tab.rawValue)")
    }

}

struct ClientDockCustomizationView: View {
    @ObservedObject var preferences: ClientDockPreferences

    var body: some View {
        List {
            Text("Drag to reorder. Tap the eye to hide a tab.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            Section("SHOWN IN BOTTOM BAR") {
                ForEach(preferences.layout.visible) { tab in
                    HStack(spacing: 12) {
                        tabIcon(tab)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tab.dockTitle)
                                .foregroundStyle(Color.fwbWarmWhite)
                            if tab == .profile {
                                Text("Always shown")
                                    .font(FWBFont.footnote)
                                    .foregroundStyle(Color.fwbMuted)
                            }
                        }
                        Spacer()
                        if tab != .profile {
                            Button {
                                preferences.hide(tab)
                            } label: {
                                Image(systemName: "eye")
                                    .font(.system(size: 18, weight: .semibold))
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Hide \(tab.dockTitle) tab")
                            .accessibilityIdentifier("settings.tabs.hide.\(tab.rawValue)")
                        }
                    }
                    .frame(minHeight: 50)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("settings.tabs.shown.\(tab.rawValue)")
                }
                .onMove(perform: preferences.moveVisible)
            }

            Section("HIDDEN TABS") {
                if preferences.layout.hidden.isEmpty {
                    Text("All tabs are shown")
                        .foregroundStyle(Color.fwbMuted)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(preferences.layout.hidden) { tab in
                        HStack(spacing: 12) {
                            tabIcon(tab)
                            Text(tab.title)
                                .foregroundStyle(Color.fwbWarmWhite)
                            Spacer()
                            Button("Show") { preferences.show(tab) }
                                .buttonStyle(FWBPrimaryButtonStyle(expands: false))
                                .accessibilityIdentifier("settings.tabs.show.\(tab.rawValue)")
                        }
                        .frame(minHeight: 50)
                        .listRowBackground(Color.clear)
                    }
                }
            }

            Section("PREVIEW") {
                ClientNavigationDock(
                    tabs: preferences.layout.visible,
                    selection: .profile,
                    selectedTabCanReturnToRoot: false,
                    workoutExerciseListAvailable: false,
                    select: { _ in }
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                .listRowBackground(Color.clear)
            }

            Button("Reset to default") { preferences.reset() }
                .font(FWBFont.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("settings.tabs.reset")
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .observesClientTabDockScroll()
        .background(Color.fwbBackground.ignoresSafeArea())
        .environment(\.editMode, .constant(.active))
        .fwbInlinePageTitle(Text("Customize Bottom Tabs"))
        .tint(Color.fwbLime)
    }

    private func tabIcon(_ tab: ClientRootTab) -> some View {
        tab.dockIcon
            .foregroundStyle(Color.fwbLime)
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)
    }
}
