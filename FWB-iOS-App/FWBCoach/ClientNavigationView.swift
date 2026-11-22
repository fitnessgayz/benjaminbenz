import Combine
import SwiftUI
import UIKit
import Supabase

enum ClientRootTab: String, CaseIterable, Codable, Hashable, Identifiable {
    case today = "home"
    case workouts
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

    static let dockTabs: [Self] = [
        .today, .workouts, .community, .profile
    ]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Home"
        case .workouts: return "Workout"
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

    var iconAsset: String {
        switch self {
        case .today: return "ClassicDockHome"
        case .workouts: return "ClassicDockWorkout"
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
}

struct ClientDockLayout: Codable, Equatable {
    private(set) var visible: [ClientRootTab]
    private(set) var hidden: [ClientRootTab]

    static let `default` = ClientDockLayout(visible: ClientRootTab.dockTabs, hidden: [])

    init(visible: [ClientRootTab], hidden: [ClientRootTab]) {
        let allowed = Set(ClientRootTab.dockTabs)
        var seen = Set<ClientRootTab>()
        self.visible = visible.filter { allowed.contains($0) && seen.insert($0).inserted }
        self.hidden = hidden.filter { $0 != .profile && allowed.contains($0) && seen.insert($0).inserted }
        for tab in ClientRootTab.dockTabs where !seen.contains(tab) {
            self.visible.append(tab)
        }
        if !self.visible.contains(.profile) {
            self.visible.append(.profile)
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
        visible.insert(tab, at: visible.firstIndex(of: .profile) ?? visible.endIndex)
    }

    mutating func moveVisible(from offsets: IndexSet, to destination: Int) {
        visible.move(fromOffsets: offsets, toOffset: destination)
    }
}

@MainActor
final class ClientDockPreferences: ObservableObject {
    @Published private(set) var layout: ClientDockLayout
    private let key: String
    private let defaults: UserDefaults

    init(accountID: UUID, defaults: UserDefaults = .standard) {
        self.key = "fwb.clientDockLayout.v1.\(accountID.uuidString.lowercased())"
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let saved = try? JSONDecoder().decode(ClientDockLayout.self, from: data) {
            layout = ClientDockLayout(visible: saved.visible, hidden: saved.hidden)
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
    case copy(WorkoutHistoryCopyPlan)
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

private struct ClientMotionDisabledKey: EnvironmentKey {
    static let defaultValue = false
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

    var clientMotionDisabled: Bool {
        get { self[ClientMotionDisabledKey.self] }
        set { self[ClientMotionDisabledKey.self] = newValue }
    }
}

struct ClientRootView: View {
    private enum Modal: Identifiable {
        case notifications, daily(DailyCheckInEntry), gym, detectedWorkout(UUID)
        var id: String {
            switch self {
            case .notifications: "notifications"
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
    @StateObject private var exerciseLibraryStore = ExerciseLibraryStore()
    @StateObject private var notificationStore: NotificationInboxStore
    @StateObject private var messagingStore: MessagingInboxStore
    @StateObject private var profilePhotoStore: ProfilePhotoStore
    @StateObject private var activeWorkout: ActiveWorkoutSessionStore
    @StateObject private var dailyReadiness: DailyReadinessStore
    @StateObject private var gymCheckIn: GymCheckInStore
    @StateObject private var dockPreferences: ClientDockPreferences
    @State private var modal: Modal?
    @State private var pendingNotificationInbox = false
    @State private var refreshingCheckIns = false
    private let gymPromptHistory = GymCheckInPromptHistory()
    @State private var selectedTab: ClientRootTab
    @State private var visitedTabs: Set<ClientRootTab>
    @State private var isKeyboardVisible = false
    @State private var workoutExerciseListAvailability: [String: Bool] = [:]
    @State private var workoutProgramOverviewRequest: UUID?
    @State private var workoutChoicesRequest: UUID?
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
        messagingStore: MessagingInboxStore? = nil
    ) {
        self.sessionStore = sessionStore
        self.account = account
        _programStore = StateObject(wrappedValue: programStore)
        _messagingStore = StateObject(wrappedValue: messagingStore ?? MessagingInboxStore(account: account))
        _activeWorkout = StateObject(wrappedValue: ActiveWorkoutSessionStore(clientEmail: account.email, previewMode: programStore.isPreview))
        _profilePhotoStore = StateObject(wrappedValue: ProfilePhotoStore(accountID: account.id))
        _dailyReadiness = StateObject(wrappedValue: programStore.isPreview
            ? DailyReadinessStore(previewCheckIn: nil, clientEmail: account.email)
            : DailyReadinessStore(clientEmail: account.email))
        _gymCheckIn = StateObject(wrappedValue: GymCheckInStore(account: account, previewMode: programStore.isPreview))
        let dockPreferences = ClientDockPreferences(accountID: account.id)
        _dockPreferences = StateObject(wrappedValue: dockPreferences)
        let startingTab = ClientRootTab.dockTabs.contains(initialTab) && !dockPreferences.layout.visible.contains(initialTab)
            ? dockPreferences.layout.visible.first ?? .profile : initialTab
        _selectedTab = State(initialValue: startingTab)
        _visitedTabs = State(initialValue: [startingTab])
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
                    NavigationStack {
                        destination(for: tab)
                            .navigationDestination(for: ActiveWorkoutSession.self) { session in
                                WorkoutLoggingView(
                                    workout: session.workout,
                                    clientEmail: account.email,
                                    previewMode: programStore.isPreview,
                                    initialDate: session.entryDate,
                                    isGeneratedWorkout: session.isGeneratedWorkout,
                                    resumeSession: session
                                ) { EmptyView() }
                                .navigationTitle("Workout Log")
                                .navigationBarTitleDisplayMode(.inline)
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
                                        .navigationTitle("Workout Log")
                                        .navigationBarTitleDisplayMode(.inline)
                                    case .copy(let plan):
                                        WorkoutLoggingView(
                                            workout: plan.workout,
                                            clientEmail: account.email,
                                            seedSession: plan.session,
                                            previewMode: programStore.isPreview
                                        ) { EmptyView() }
                                        .id(plan.id)
                                        .navigationTitle("Log Workout")
                                        .navigationBarTitleDisplayMode(.inline)
                                    }
                                }
                            }
                    }
                    .id(tab == .workouts ? workoutProgramOverviewRequest ?? workoutChoicesRequest : nil)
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
    }

    var body: some View {
        rootContent
            .onChange(of: exerciseLibraryStore.exercises) { _, _ in publishWatchLibrary() }
            .onChange(of: programStore.availablePrograms) { _, _ in publishWatchLibrary() }
            .onReceive(watchLibraryNotifications) { _ in publishWatchLibrary() }
    }

    private var rootContent: some View {
        ClientDockViewport {
            navigationStacks
        } dock: {
            if !isKeyboardVisible && workoutExerciseListAvailability[selectedTab.rawValue] != true {
                ClientNavigationDock(
                    tabs: dockPreferences.layout.visible,
                    selection: dockSelection,
                    workoutExerciseListAvailable: workoutExerciseListAvailability[ClientRootTab.workouts.rawValue] == true,
                    select: selectTab
                )
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
        }
        .safeAreaInset(edge: .top) {
            if let timer = companion.standaloneTimer, timer.isVisible {
                RestTimerBanner(store: timer).padding(.horizontal, 12)
            }
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .environment(\.activeWorkoutSessionStore, activeWorkout)
        .font(FWBFont.body)
        .tint(.fwbLime)
        .task(id: scenePhase) {
            guard scenePhase == .active, !programStore.isPreview else { return }
            await messagingStore.refresh()
        }
        .onChange(of: sessionStore.state) { state in
            if state != .signedIn(account) {
                messagingStore.invalidate()
                activeWorkout.cancelActiveReminder()
            }
        }
        .task(id: account.id) {
            AppleCompanionCoordinator.shared.activate(account: account)
            handleWorkoutIdleReminderRoute()
            handleSystemRoute()
            RememberedProfileStore.shared.remember(account: account)
            async let photoLoad: Void = profilePhotoStore.load()
            async let checkInLoad: Void = refreshCheckIns()
            async let exerciseLoad: Void = loadWatchExercises()
            await programStore.loadIfNeeded()
            guard !Task.isCancelled, case .signedIn(let currentAccount) = sessionStore.state,
                  currentAccount.id == account.id else { return }
            publishWatchLibrary()
            RememberedProfileStore.shared.remember(account: account, displayName: programStore.program?.clientName)
            await photoLoad
            await checkInLoad
            await notificationStore.loadIfNeeded()
            await PushRegistrationCoordinator.shared.activate(account: account)
            await exerciseLoad
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            Task {
                await notificationStore.reload()
                await profilePhotoStore.load()
                await refreshCheckIns()
            }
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
            if modal == nil { modal = .notifications } else { pendingNotificationInbox = true }
        }
        .sheet(item: $modal, onDismiss: {
            if pendingNotificationInbox {
                pendingNotificationInbox = false
                modal = .notifications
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
                    NotificationInboxView(store: notificationStore)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { modal = nil }
                            }
                        }
                }.tint(Color.fwbLime)
            case .daily(let entry):
                DailyCheckInFlowView(account: account, readiness: dailyReadiness, programs: programStore, entry: entry, previewMode: programStore.isPreview) {
                    modal = nil
                    workoutChoicesRequest = nil
                    workoutProgramOverviewRequest = UUID()
                    visitedTabs.insert(.workouts)
                    selectedTab = .workouts
                }
            case .gym:
                GymCheckInPromptView(store: gymCheckIn) { modal = nil }
            }
        }
        .onChange(of: selectedTab) { tab in if tab == .today { Task { await refreshCheckIns() } } }
        .onChange(of: dockPreferences.layout.visible) { visible in
            if !visible.contains(dockSelection) {
                selectTab(visible.first ?? .profile)
            }
        }
        .onDisappear {
            PushRegistrationCoordinator.shared.clearActiveAccount(account.id)
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbForegroundRefresh)) { _ in
            Task { await programStore.reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isKeyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isKeyboardVisible = false
        }
        .onReceive(NotificationCenter.default.publisher(
            for: Notification.Name("fwbWorkoutExerciseListAvailabilityChanged")
        )) { notification in
            let tab = notification.userInfo?["tab"] as? String ?? selectedTab.rawValue
            workoutExerciseListAvailability[tab] = notification.userInfo?["available"] as? Bool ?? false
        }
        .environment(\.clientMotionDisabled, true)
        .transaction { transaction in
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
    }

    @ViewBuilder
    private func destination(for tab: ClientRootTab) -> some View {
        switch tab {
        case .today:
            ClientDashboardView(
                store: programStore, notificationStore: notificationStore, account: account,
                messagingStore: messagingStore,
                profilePhotoStore: profilePhotoStore, openProfile: { selectTab(.profile) },
                dailyReadiness: dailyReadiness, openDailyCheckIn: { entry in
                    guard dailyReadiness.state == .loaded, modal == nil else { return }
                    modal = .daily(entry)
                },
                activeWorkout: activeWorkout,
                openWorkouts: { selectTab(.workouts) },
                resumeWorkout: { session in openWorkout(.resume(session)) },
                showsCommunityPreview: false
            )
        case .workouts:
            WorkoutLibraryView(store: programStore, messagingStore: messagingStore, clientEmail: account.email,
                initiallySelected: workoutProgramOverviewRequest != nil, resumeSession: activeWorkout.session,
                exerciseLibraryStore: exerciseLibraryStore)
        case .logs:
            WorkoutHistoryView(clientEmail: account.email, dailyReadiness: dailyReadiness)
        case .progress:
            ProgressDashboardView(clientEmail: account.email, statsAccount: account)
        case .community:
            ClientCommunityView(account: account, isSocialRoot: true)
        case .profile:
            ClientTrainingProfileView(
                account: account,
                programs: programStore,
                profilePhoto: profilePhotoStore,
                dailyReadiness: dailyReadiness
            ) { accountSettings }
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
            profilePhotoStore: profilePhotoStore,
            dockPreferences: dockPreferences
        )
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
        gymPromptHistory.recordPresentation(account: account)
        modal = .gym
    }

    private func handleSystemRoute() {
        guard sessionStore.state == .signedIn(account) else { return }
        if let detected = FWBSystemRouter.shared.consumeHealthWorkout(accountID: account.id) {
            pendingNotificationInbox = false
            visitedTabs.insert(.logs)
            selectedTab = .logs
            // Present the imported activity directly while preserving any retained
            // navigation stack or unfinished workout underneath it.
            modal = .detectedWorkout(detected.healthkitID)
            return
        }
        guard let route = FWBSystemRouter.shared.consumePendingRoute() else { return }
        visitedTabs.insert(.workouts)
        selectedTab = .workouts
        if case .startRestTimer(let seconds) = route {
            AppleCompanionCoordinator.shared.startStandaloneRest(seconds: seconds)
        }
    }

    private func handleWorkoutIdleReminderRoute() {
        guard sessionStore.state == .signedIn(account),
              let pendingID = WorkoutIdleReminderRouter.shared.pendingSessionID else { return }
        _ = WorkoutIdleReminderRouter.shared.consume()
        guard let session = activeWorkout.session, session.id == pendingID else { return }
        openWorkout(.resume(session))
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

    private func openWorkout(_ route: ClientWorkoutRoute) {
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

private struct ClientTrainingProfileView<Settings: View>: View {
    let account: SignedInAccount
    @ObservedObject var programs: ClientProgramStore
    @ObservedObject var profilePhoto: ProfilePhotoStore
    let dailyReadiness: DailyReadinessStore
    @ViewBuilder let settings: () -> Settings

    @Environment(\.clientNavigationTabIsSelected) private var isSelected
    @StateObject private var history = WorkoutHistoryStore()
    @State private var circlesCount: Int?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    ProfilePhotoAvatar(data: profilePhoto.imageData, size: 66)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(programs.program?.clientName ?? "Your profile")
                            .font(FWBFont.title2.weight(.bold))
                            .accessibilityAddTraits(.isHeader)
                        if let circlesCount {
                            Label("\(circlesCount.formatted()) in your Squad", systemImage: "person.2")
                                .font(FWBFont.footnote.weight(.semibold))
                                .foregroundStyle(Color.fwbHeading)
                                .accessibilityIdentifier("profile.circles.count")
                        }
                    }
                }
                if !account.isCoach && !programs.isPreview {
                    ClientProfileMeasurementsCard(account: account)
                        .id(account.id)
                }
                ClientProfileTrainingSnapshot(history: history)
                ClientProfileBadgeSection(clientEmail: account.email, history: history)
                VStack(spacing: 0) {
                    NavigationLink {
                        WorkoutHistoryView(clientEmail: account.email, dailyReadiness: dailyReadiness, showsCloseButton: true)
                    } label: {
                        profileLink("Workout logs", icon: "list.bullet.rectangle")
                    }
                    FWBRule()
                    NavigationLink {
                        ProgressDashboardView(clientEmail: account.email, statsAccount: account)
                    } label: {
                        profileLink("Progress", icon: "chart.xyaxis.line")
                    }
                    FWBRule()
                    NavigationLink {
                        ClientWorkoutCalendarView(
                            clientEmail: account.email,
                            assignedWorkouts: programs.availablePrograms.flatMap(\.workouts),
                            suggestedExercises: ExerciseLibrary.items.map(\.exercise),
                            previewMode: programs.isPreview
                        )
                    } label: {
                        profileLink("Workout calendar", icon: "calendar")
                    }
                }
                .buttonStyle(.plain)
                .fwbCard()
            }
            .padding(FWBLayout.pagePadding)
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(destination: settings) {
                    Image(systemName: "gearshape")
                        .accessibilityLabel("Settings")
                }
                .accessibilityIdentifier("profile.settings")
            }
        }
        .task(id: isSelected) {
            guard isSelected, !programs.isPreview else { return }
            async let activity: Void = history.loadIfNeeded(email: account.email)
            await loadCirclesCount()
            await activity
        }
    }

    private func profileLink(_ title: String, icon: String) -> some View {
        HStack {
            Label(title, systemImage: icon).font(FWBFont.subheadline.weight(.semibold))
            Spacer()
            Image(systemName: "chevron.right")
                .font(FWBFont.caption.weight(.semibold))
                .foregroundStyle(Color.fwbMuted)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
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

private enum ClientDockStyle {
    static let surface = Color(red: 0.15, green: 0.16, blue: 0.18)
    static let border = Color.white.opacity(0.16)
    static let inactive = Color(red: 0.76, green: 0.78, blue: 0.81)
    static let accentFill = Color.fwbAccentFill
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
                .glassEffect(.clear, in: shape)
                .background(surfaceColor.opacity(tintOpacity), in: shape)
        } else {
            shape.fill(.ultraThinMaterial)
                .overlay { shape.fill(surfaceColor.opacity(tintOpacity)) }
        }
    }
}

private struct ClientDockButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.clientMotionDisabled) private var clientMotionDisabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion && !clientMotionDisabled ? 0.96 : 1)
            .animation(reduceMotion || clientMotionDisabled ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// The glass dock is a sibling of the retained NavigationStacks, not an inset
/// their pushed screens must forward. The stacks are physically above the dock,
/// including destinations with their own bottom controls and scroll views.
struct ClientDockViewport<Content: View, Dock: View>: View {
    @ViewBuilder let content: () -> Content
    @ViewBuilder let dock: () -> Dock

    var body: some View {
        VStack(spacing: 0) {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            dock()
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ClientNavigationDock: View {
    @ScaledMetric(relativeTo: .caption2) private var labelSize: CGFloat = 11
    let tabs: [ClientRootTab]
    let selection: ClientRootTab
    let workoutExerciseListAvailable: Bool
    let select: (ClientRootTab) -> Void

    private var itemHeight: CGFloat { max(54, 36 + labelSize * 1.2 + 7) }

    var body: some View {
        expandedDock
            .frame(maxWidth: 380)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(FWBBrand.productName) sections")
    }

    private var expandedDock: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { tab in
                tabButton(tab)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .modifier(ClientDockGlassBackground(shape: Capsule(), tintOpacity: 0.94))
        .clipShape(Capsule())
        .overlay {
            Capsule().strokeBorder(ClientDockStyle.border)
        }
        .shadow(color: .black.opacity(0.09), radius: 14, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("client.navigation.dock")
    }

    private func tabButton(_ tab: ClientRootTab) -> some View {
        let isSelected = selection == tab
        let showsExerciseCue = tab == .workouts && workoutExerciseListAvailable
        return Button {
            select(tab)
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .top) {
                    Image(tab.iconAsset)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 23, height: 23)
                        .foregroundStyle(isSelected ? Color.black : ClientDockStyle.inactive)
                        .frame(width: 36, height: 36)
                        .background(isSelected ? ClientDockStyle.accentFill : .clear, in: Circle())
                    if showsExerciseCue {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(ClientDockStyle.accentFill)
                            .offset(y: -9)
                    }
                }
                Text(tab.title)
                    .font(.custom("Inter-Regular", fixedSize: labelSize).weight(.bold))
                    .foregroundStyle(isSelected ? ClientDockStyle.accentFill : ClientDockStyle.inactive)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            .frame(maxWidth: .infinity)
            .frame(height: itemHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(ClientDockButtonStyle())
        .accessibilityLabel(tab.title)
        .accessibilityHint(showsExerciseCue && isSelected ? "Show current workout exercises" : "Open \(tab.title)")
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
                            Text(tab.title)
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
                            .accessibilityLabel("Hide \(tab.title) tab")
                            .accessibilityIdentifier("settings.tabs.hide.\(tab.rawValue)")
                        }
                    }
                    .frame(minHeight: 50)
                    .listRowBackground(Color.fwbCard)
                    .accessibilityIdentifier("settings.tabs.shown.\(tab.rawValue)")
                }
                .onMove(perform: preferences.moveVisible)
            }

            Section("HIDDEN TABS") {
                if preferences.layout.hidden.isEmpty {
                    Text("All tabs are shown")
                        .foregroundStyle(Color.fwbMuted)
                        .listRowBackground(Color.fwbCard)
                } else {
                    ForEach(preferences.layout.hidden) { tab in
                        HStack(spacing: 12) {
                            tabIcon(tab)
                            Text(tab.title)
                                .foregroundStyle(Color.fwbWarmWhite)
                            Spacer()
                            Button("Show") { preferences.show(tab) }
                                .buttonStyle(.borderedProminent)
                                .tint(Color.fwbAccentFill)
                                .foregroundStyle(Color.fwbBrandPrimaryInk)
                                .accessibilityIdentifier("settings.tabs.show.\(tab.rawValue)")
                        }
                        .frame(minHeight: 50)
                        .listRowBackground(Color.fwbCard)
                    }
                }
            }

            Section("PREVIEW") {
                ClientNavigationDock(
                    tabs: preferences.layout.visible,
                    selection: .profile,
                    workoutExerciseListAvailable: false,
                    select: { _ in }
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                .listRowBackground(Color.fwbCard)
            }

            Button("Reset to default") { preferences.reset() }
                .font(FWBFont.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("settings.tabs.reset")
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.fwbBackground.ignoresSafeArea())
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Customize bottom tabs")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Color.fwbLime)
    }

    private func tabIcon(_ tab: ClientRootTab) -> some View {
        Image(tab.iconAsset)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .foregroundStyle(Color.fwbLime)
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)
    }
}
