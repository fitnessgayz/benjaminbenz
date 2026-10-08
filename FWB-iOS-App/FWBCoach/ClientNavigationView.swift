import SwiftUI
import UIKit

enum ClientRootTab: String, CaseIterable, Hashable, Identifiable {
    case today = "home"
    case workouts
    case logs
    case progress
    case community
    case stats
    case nutrition
    case questionnaire
    case sessions
    case notifications

    // Keep existing audit launch arguments and callers working.
    static var macros: Self { .nutrition }
    static var account: Self { .notifications }

    static let dockTabs: [Self] = [
        .today, .workouts, .logs, .progress, .community, .notifications
    ]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Home"
        case .workouts: return "Workouts"
        case .logs: return "Logs"
        case .progress: return "Progress"
        case .community: return "Community"
        case .stats: return "Stats"
        case .nutrition: return "Food"
        case .questionnaire: return "PAR-Q"
        case .sessions: return "Sessions"
        case .notifications: return "Settings"
        }
    }

    var iconAsset: String {
        switch self {
        case .today: return "NavHome"
        case .workouts: return "NavWorkouts"
        case .logs: return "NavLogs"
        case .progress: return "NavProgress"
        case .community: return "NavCommunity"
        case .stats: return "NavStats"
        case .nutrition: return "NavFood"
        case .questionnaire: return "NavQuestionnaire"
        case .sessions: return "NavSessions"
        case .notifications: return "NavSettings"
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
    @StateObject private var notificationStore: NotificationInboxStore
    @StateObject private var messagingStore: MessagingInboxStore
    @StateObject private var profilePhotoStore: ProfilePhotoStore
    @StateObject private var activeWorkout: ActiveWorkoutSessionStore
    @StateObject private var dailyReadiness: DailyReadinessStore
    @StateObject private var gymCheckIn: GymCheckInStore
    @State private var modal: Modal?
    @State private var pendingNotificationInbox = false
    @State private var refreshingCheckIns = false
    private let gymPromptHistory = GymCheckInPromptHistory()
    @State private var selectedTab: ClientRootTab
    @State private var visitedTabs: Set<ClientRootTab>
    @State private var isNavigationExpanded = true
    @State private var previousTabPress: ClientRootTab?
    @State private var isKeyboardVisible = false
    @State private var workoutExerciseListAvailability: [String: Bool] = [:]
    @State private var workoutProgramOverviewRequest: UUID?
    @State private var routedWorkout: ClientWorkoutRoute?
    @State private var isPresentingTutorial: Bool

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
        presentsTutorialOnLogin: Bool = true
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
        _selectedTab = State(initialValue: initialTab)
        _visitedTabs = State(initialValue: [initialTab])
        _isPresentingTutorial = State(initialValue: presentsTutorialOnLogin && !programStore.isPreview && ClientTutorialPreferences.shouldPresentOnLogin(for: account.id))
        _notificationStore = StateObject(
            wrappedValue: NotificationInboxStore(accountID: account.id)
        )
    }

    var body: some View {
        VStack(spacing: 0) {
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
                                            .navigationTitle("Custom workout")
                                            .navigationBarTitleDisplayMode(.inline)
                                        }
                                    }
                                }
                        }
                        .id(tab == .workouts ? workoutProgramOverviewRequest : nil)
                        .environment(\.clientNavigationTabID, tab.rawValue)
                        .environment(\.clientNavigationTabIsSelected, selectedTab == tab)
                        .environment(\.openClientWorkout, openWorkout)
                        .opacity(selectedTab == tab ? 1 : 0)
                        .allowsHitTesting(selectedTab == tab)
                        .accessibilityHidden(selectedTab != tab)
                        .zIndex(selectedTab == tab ? 1 : 0)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Give every pushed screen a viewport above the dock, including
            // generator forms and workout finishing controls.
            if !isKeyboardVisible {
                ClientNavigationDock(
                    selection: selectedTab,
                    isExpanded: isNavigationExpanded,
                    unreadCount: notificationStore.unreadCount,
                    workoutExerciseListAvailable: workoutExerciseListAvailability[ClientRootTab.workouts.rawValue] == true,
                    select: selectTab,
                    expand: expandNavigation
                )
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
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
            await programStore.loadIfNeeded()
            guard !Task.isCancelled, case .signedIn(let currentAccount) = sessionStore.state,
                  currentAccount.id == account.id else { return }
            RememberedProfileStore.shared.remember(account: account, displayName: programStore.program?.clientName)
            await photoLoad
            await checkInLoad
            await notificationStore.loadIfNeeded()
            await PushRegistrationCoordinator.shared.activate(account: account)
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
            if modal == nil && !isPresentingTutorial { modal = .notifications } else { pendingNotificationInbox = true }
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
                    workoutProgramOverviewRequest = UUID()
                    visitedTabs.insert(.workouts)
                    selectedTab = .workouts
                    previousTabPress = nil
                }
            case .gym:
                GymCheckInPromptView(store: gymCheckIn) { modal = nil }
            }
        }
        .onChange(of: selectedTab) { tab in if tab == .today { Task { await refreshCheckIns() } } }
        .fullScreenCover(isPresented: $isPresentingTutorial, onDismiss: {
            handleWorkoutIdleReminderRoute()
            handleSystemRoute()
            if pendingNotificationInbox && modal == nil {
                pendingNotificationInbox = false
                modal = .notifications
            } else { Task { await refreshCheckIns() } }
        }) {
            ClientTutorialView(
                onFinish: { isPresentingTutorial = false },
                onDontShowAgain: {
                    ClientTutorialPreferences.suppressOnLogin(for: account.id)
                    isPresentingTutorial = false
                }
            )
            .interactiveDismissDisabled()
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
                profilePhotoStore: profilePhotoStore, openProfile: { selectTab(.notifications) },
                dailyReadiness: dailyReadiness, openDailyCheckIn: { entry in
                    guard dailyReadiness.state == .loaded, modal == nil else { return }
                    modal = .daily(entry)
                }
            )
        case .workouts:
            WorkoutLibraryView(store: programStore, messagingStore: messagingStore, clientEmail: account.email,
                initiallySelected: workoutProgramOverviewRequest != nil)
        case .logs:
            WorkoutHistoryView(clientEmail: account.email, dailyReadiness: dailyReadiness)
        case .progress:
            ProgressDashboardView(clientEmail: account.email)
        case .community:
            ClientCommunityView(account: account)
        case .stats:
            ClientStatsView(account: account)
        case .nutrition:
            NutritionTargetsView(store: programStore)
        case .questionnaire:
            ClientQuestionnaireView(account: account)
        case .sessions:
            ClientSessionsView(store: programStore, account: account)
        case .notifications:
            AccountView(
                account: account,
                sessionStore: sessionStore,
                programStore: programStore,
                notificationStore: notificationStore,
                profilePhotoStore: profilePhotoStore
            )
        }
    }

    private func refreshCheckIns() async {
        guard !refreshingCheckIns, modal == nil else { return }
        refreshingCheckIns = true
        defer { refreshingCheckIns = false }
        async let readinessLoad: Void = dailyReadiness.load()
        async let gymLoad: Void = gymCheckIn.refresh()
        await readinessLoad
        await gymLoad
        guard !Task.isCancelled, !isPresentingTutorial, !programStore.isPreview, selectedTab == .today, modal == nil,
              !workoutExerciseListAvailability.values.contains(true),
              gymCheckIn.hasLoaded,
              case .signedIn(let active) = sessionStore.state, active.id == account.id,
              gymPromptHistory.shouldPresent(account: account, isCheckedInToday: gymCheckIn.isCheckedInToday) else { return }
        gymPromptHistory.recordPresentation(account: account)
        modal = .gym
    }

    private func handleSystemRoute() {
        guard !isPresentingTutorial, sessionStore.state == .signedIn(account) else { return }
        if let detected = FWBSystemRouter.shared.consumeHealthWorkout(accountID: account.id) {
            pendingNotificationInbox = false
            visitedTabs.insert(.logs)
            selectedTab = .logs
            previousTabPress = nil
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
        guard sessionStore.state == .signedIn(account), !isPresentingTutorial,
              let pendingID = WorkoutIdleReminderRouter.shared.pendingSessionID else { return }
        _ = WorkoutIdleReminderRouter.shared.consume()
        guard let session = activeWorkout.session, session.id == pendingID else { return }
        openWorkout(.resume(session))
    }

    private func selectTab(_ tab: ClientRootTab) {
        if tab == .workouts, selectedTab == .workouts,
           workoutExerciseListAvailability[tab.rawValue] == true {
            previousTabPress = nil
            NotificationCenter.default.post(
                name: Notification.Name("fwbWorkoutExerciseListRequested"),
                object: nil,
                userInfo: ["tab": tab.rawValue]
            )
            return
        }

        let shouldCollapse = selectedTab == tab && previousTabPress == tab
        visitedTabs.insert(tab)
        selectedTab = tab
        previousTabPress = shouldCollapse ? nil : tab
        if shouldCollapse {
            isNavigationExpanded = false
        }
    }

    private func openWorkout(_ route: ClientWorkoutRoute) {
        visitedTabs.insert(.workouts)
        selectedTab = .workouts
        previousTabPress = nil
        routedWorkout = route
    }

    private func routedWorkoutBinding(for tab: ClientRootTab) -> Binding<Bool> {
        Binding(
            get: { tab == .workouts && routedWorkout != nil },
            set: { if tab == .workouts && !$0 { routedWorkout = nil } }
        )
    }

    private func expandNavigation() {
        previousTabPress = nil
        isNavigationExpanded = true
    }
}

private enum ClientDockStyle {
    static let surface = Color.fwbSurfaceRaised
    static let border = Color.fwbBorder
    static let inactive = Color.fwbTextMuted
    static let accentFill = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 16 / 255, green: 36 / 255, blue: 61 / 255, alpha: 1)
            : UIColor(red: 167 / 255, green: 250 / 255, blue: 22 / 255, alpha: 1)
    })
    static let accent = Color.fwbLime
    static let selectedIcon = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 90 / 255, green: 169 / 255, blue: 232 / 255, alpha: 1)
            : UIColor.black
    })
    static let destructive = Color.fwbRed
}

private struct ClientDockGlassBackground<S: Shape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S

    func body(content: Content) -> some View {
        content.background {
            surface.accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var surface: some View {
        if reduceTransparency {
            shape.fill(ClientDockStyle.surface)
        } else if #available(iOS 26, *) {
            shape.fill(.clear)
                .glassEffect(.clear, in: shape)
                .background(ClientDockStyle.surface.opacity(0.5), in: shape)
        } else {
            shape.fill(.ultraThinMaterial)
                .overlay { shape.fill(ClientDockStyle.surface.opacity(0.5)) }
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

private struct ClientNavigationDock: View {
    private enum ScrollDirection: Equatable {
        case left, right

        var symbol: String { self == .left ? "chevron.left" : "chevron.right" }
        var label: String { self == .left ? "Scroll tabs left" : "Scroll tabs right" }
        var anchor: UnitPoint { self == .left ? .leading : .trailing }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption2) private var labelSize: CGFloat = 11
    @State private var contentBounds: CGRect?
    let selection: ClientRootTab
    let isExpanded: Bool
    let unreadCount: Int
    let workoutExerciseListAvailable: Bool
    let select: (ClientRootTab) -> Void
    let expand: () -> Void

    private var itemWidth: CGFloat { max(80, labelSize * 8) }
    private var itemHeight: CGFloat { max(64, 40 + labelSize * 1.2 + 11) }
    private var scrollButtonWidth: CGFloat { 44 }
    private var contentWidth: CGFloat {
        CGFloat(ClientRootTab.dockTabs.count) * itemWidth
            + CGFloat(ClientRootTab.dockTabs.count - 1) * 4 + 16
    }

    var body: some View {
        Group {
            if isExpanded {
                expandedDock
                    .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .bottomLeading)))
            } else {
                collapsedDock
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: 720, alignment: .leading)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("FWB Training sections")
    }

    private var expandedDock: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                let needsScrolling = contentWidth > geometry.size.width
                let viewport = geometry.frame(in: .global).insetBy(dx: needsScrolling ? scrollButtonWidth : 0, dy: 0)
                HStack(spacing: 0) {
                    if needsScrolling {
                        scrollButton(.left, proxy: proxy, viewport: viewport)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(ClientRootTab.dockTabs) { tab in
                                tabButton(tab).id(tab)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background {
                            GeometryReader { contentGeometry in
                                Color.clear.preference(
                                    key: ClientDockContentBoundsPreferenceKey.self,
                                    value: contentGeometry.frame(in: .global)
                                )
                            }
                        }
                    }
                    if needsScrolling {
                        scrollButton(.right, proxy: proxy, viewport: viewport)
                    }
                }
                .onPreferenceChange(ClientDockContentBoundsPreferenceKey.self) { contentBounds = $0 }
                .onAppear { proxy.scrollTo(selection, anchor: .center) }
                .onChange(of: selection) { tab in
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        proxy.scrollTo(tab, anchor: .center)
                    }
                }
                .onChange(of: geometry.size.width) { _ in
                    proxy.scrollTo(selection, anchor: .center)
                }
                .onChange(of: labelSize) { _ in
                    proxy.scrollTo(selection, anchor: .center)
                }
                .modifier(ClientDockGlassBackground(shape: RoundedRectangle(cornerRadius: 30)))
                .clipShape(RoundedRectangle(cornerRadius: 30))
                .overlay {
                    RoundedRectangle(cornerRadius: 30)
                        .stroke(ClientDockStyle.border, lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.09), radius: 14, y: 5)
            }
        }
        .frame(height: itemHeight + 8)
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
                        .padding(isSelected ? 7 : 1)
                        .frame(width: isSelected ? 40 : 27, height: isSelected ? 40 : 27)
                        .foregroundStyle(isSelected ? ClientDockStyle.selectedIcon : ClientDockStyle.inactive)
                        .background(isSelected ? ClientDockStyle.accentFill : .clear, in: Circle())
                        .frame(width: 40, height: 40)
                    if showsExerciseCue {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(ClientDockStyle.accent)
                            .offset(y: -9)
                    }
                }
                Text(tab.title)
                    .font(.custom("Inter-Regular", fixedSize: labelSize).weight(.bold))
                    .foregroundStyle(isSelected ? ClientDockStyle.accent : ClientDockStyle.inactive)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            .frame(width: itemWidth, height: itemHeight)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if isSelected {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(ClientDockStyle.accent)
                        .frame(width: 24, height: 4)
                        .padding(.bottom, 1)
                }
            }
            .overlay(alignment: .topTrailing) {
                if tab == .notifications && unreadCount > 0 {
                    unreadBadge.padding(.top, 3).padding(.trailing, 4)
                }
            }
        }
        .buttonStyle(ClientDockButtonStyle())
        .accessibilityLabel(tab == .stats ? "Stats and measurements" : tab.title)
        .accessibilityValue(tab == .notifications && unreadCount > 0 ? "\(unreadCount) unread notifications" : "")
        .accessibilityHint(showsExerciseCue && isSelected ? "Show current workout exercises" : "Open \(tab.title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("client.navigation.\(tab.rawValue)")
    }

    private func scrollButton(_ direction: ScrollDirection, proxy: ScrollViewProxy, viewport: CGRect) -> some View {
        let canScroll = hasOverflow(direction, in: viewport)
        return Button {
            guard let target = tabToReveal(direction, in: viewport) else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                proxy.scrollTo(target, anchor: direction.anchor)
            }
        } label: {
            Image(systemName: direction.symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(ClientDockStyle.inactive)
                .frame(width: scrollButtonWidth, height: itemHeight + 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canScroll)
        .opacity(canScroll ? 1 : 0.35)
        .accessibilityLabel(direction.label)
        .accessibilityIdentifier(direction == .left ? "client.navigation.scrollLeft" : "client.navigation.scrollRight")
    }

    private func hasOverflow(_ direction: ScrollDirection, in viewport: CGRect) -> Bool {
        guard let contentBounds else { return direction == .right && contentWidth > viewport.width + 4 }
        let firstTabX = contentBounds.minX + 8
        let lastTabRight = firstTabX + CGFloat(ClientRootTab.dockTabs.count - 1) * (itemWidth + 4) + itemWidth
        return direction == .left ? firstTabX < viewport.minX - 2 : lastTabRight > viewport.maxX + 2
    }

    private func tabToReveal(_ direction: ScrollDirection, in viewport: CGRect) -> ClientRootTab? {
        guard let contentBounds else { return nil }
        let firstTabX = contentBounds.minX + 8
        let tabs = ClientRootTab.dockTabs
        let indices = Array(tabs.indices)
        let candidates = direction == .left ? Array(indices.reversed()) : indices
        guard let index = candidates.first(where: { index in
            let tabLeft = firstTabX + CGFloat(index) * (itemWidth + 4)
            return direction == .left
                ? tabLeft < viewport.minX - 2
                : tabLeft + itemWidth > viewport.maxX + 2
        }) else { return nil }
        return tabs[index]
    }

    private var collapsedDock: some View {
        Button(action: expand) {
            Image(selection.iconAsset)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 30, height: 30)
                .foregroundStyle(ClientDockStyle.accent)
                .frame(width: 62, height: 62)
                .modifier(ClientDockGlassBackground(shape: Circle()))
                .overlay { Circle().stroke(ClientDockStyle.accent, lineWidth: 2) }
                .overlay(alignment: .topTrailing) {
                    if unreadCount > 0 { unreadBadge }
                }
                .shadow(color: .black.opacity(0.09), radius: 14, y: 5)
        }
        .buttonStyle(ClientDockButtonStyle())
        .accessibilityLabel("Open navigation, \(selection.title) selected")
        .accessibilityValue(unreadCount > 0 ? "\(unreadCount) unread notifications" : "")
        .accessibilityIdentifier("client.navigation.expand")
    }

    private var unreadBadge: some View {
        Text(unreadCount > 99 ? "99+" : String(unreadCount))
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(ClientDockStyle.destructive, in: Capsule())
            .accessibilityHidden(true)
    }

}

private struct ClientDockContentBoundsPreferenceKey: PreferenceKey {
    static var defaultValue: CGRect?
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        if let next = nextValue() { value = next }
    }
}
