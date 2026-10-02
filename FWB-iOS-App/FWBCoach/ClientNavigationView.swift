import SwiftUI
import UIKit

enum ClientRootTab: String, CaseIterable, Hashable, Identifiable {
    case today = "home"
    case workouts
    case logs
    case progress
    case stats
    case nutrition
    case questionnaire
    case sessions
    case notifications

    // Keep existing audit launch arguments and callers working.
    static var macros: Self { .nutrition }
    static var account: Self { .notifications }

    static let dockTabs: [Self] = [
        .today, .workouts, .logs, .progress, .notifications
    ]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Home"
        case .workouts: return "Workouts"
        case .logs: return "Logs"
        case .progress: return "Progress"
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
}

struct ClientRootView: View {
    private enum Modal: Identifiable {
        case notifications, daily(DailyCheckInEntry), detectedWorkout(UUID)
        var id: String {
            switch self {
            case .notifications: "notifications"
            case .daily: "daily"
            case .detectedWorkout(let id): "detected-workout-\(id.uuidString)"
            }
        }
    }
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var sessionStore: SessionStore
    let account: SignedInAccount

    @StateObject private var companion = AppleCompanionCoordinator.shared
    @StateObject private var programStore: ClientProgramStore
    @StateObject private var notificationStore: NotificationInboxStore
    @StateObject private var messagingStore: MessagingInboxStore
    @StateObject private var profilePhotoStore: ProfilePhotoStore
    @StateObject private var activeWorkout: ActiveWorkoutSessionStore
    @StateObject private var dailyReadiness: DailyReadinessStore
    @State private var modal: Modal?
    @State private var pendingNotificationInbox = false
    @State private var refreshingDailyCheckIn = false
    private let dailyPromptHistory = DailyCheckInPromptHistory()
    @State private var selectedTab: ClientRootTab
    @State private var visitedTabs: Set<ClientRootTab>
    @State private var isNavigationExpanded = true
    @State private var previousTabPress: ClientRootTab?
    @State private var isKeyboardVisible = false
    @State private var workoutExerciseListAvailability: [String: Bool] = [:]
    @State private var workoutProgramOverviewRequest: UUID?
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
        _selectedTab = State(initialValue: initialTab)
        _visitedTabs = State(initialValue: [initialTab])
        _isPresentingTutorial = State(initialValue: presentsTutorialOnLogin && !programStore.isPreview && ClientTutorialPreferences.shouldPresentOnLogin(for: account.id))
        _notificationStore = StateObject(
            wrappedValue: NotificationInboxStore(accountID: account.id)
        )
        _isPresentingTutorial = State(
            initialValue: presentsTutorialOnLogin && ClientTutorialPreferences.shouldPresentOnLogin(for: account.id)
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
                        }
                        .id(tab == .workouts ? workoutProgramOverviewRequest : nil)
                        .environment(\.clientNavigationTabID, tab.rawValue)
                        .environment(\.clientNavigationTabIsSelected, selectedTab == tab)
                        .opacity(selectedTab == tab ? 1 : 0)
                        .allowsHitTesting(selectedTab == tab)
                        .accessibilityHidden(selectedTab != tab)
                        .zIndex(selectedTab == tab ? 1 : 0)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Give every NavigationStack a viewport that ends above the dock.
            // An outer safeAreaInset can otherwise be lost at the stack boundary.
            if !isKeyboardVisible {
                ClientNavigationDock(
                    selection: selectedTab,
                    isExpanded: isNavigationExpanded,
                    unreadCount: notificationStore.unreadCount,
                    workoutExerciseListAvailable: workoutExerciseListAvailability[ClientRootTab.workouts.rawValue] == true,
                    select: selectTab,
                    expand: expandNavigation
                )
                .padding(.horizontal, 6)
                .padding(.top, 6)
                .padding(.bottom, 6)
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
            while !Task.isCancelled {
                await messagingStore.refresh()
                do { try await Task.sleep(nanoseconds: 15_000_000_000) } catch { return }
            }
        }
        .onChange(of: sessionStore.state) { state in
            if state != .signedIn(account) { messagingStore.invalidate() }
        }
        .task(id: account.id) {
            AppleCompanionCoordinator.shared.activate(account: account)
            handleSystemRoute()
            RememberedProfileStore.shared.remember(account: account)
            async let photoLoad: Void = profilePhotoStore.load()
            async let dailyLoad: Void = refreshDailyCheckIn()
            await programStore.loadIfNeeded()
            guard !Task.isCancelled, case .signedIn(let currentAccount) = sessionStore.state,
                  currentAccount.id == account.id else { return }
            RememberedProfileStore.shared.remember(account: account, displayName: programStore.program?.clientName)
            await photoLoad
            await dailyLoad
            await notificationStore.loadIfNeeded()
            await PushRegistrationCoordinator.shared.activate(account: account)
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            Task {
                await notificationStore.reload()
                await profilePhotoStore.load()
                await refreshDailyCheckIn()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbSystemRouteRequested)) { _ in
            handleSystemRoute()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("fwbRestTimerShouldOpen"))) { _ in
            visitedTabs.insert(.workouts)
            selectedTab = .workouts
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbNotificationInboxShouldOpen)) { _ in
            if modal == nil && !isPresentingTutorial { modal = .notifications } else { pendingNotificationInbox = true }
        }
        .sheet(item: $modal, onDismiss: {
            if pendingNotificationInbox {
                pendingNotificationInbox = false
                modal = .notifications
            } else { Task { await refreshDailyCheckIn() } }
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
            }
        }
        .fullScreenCover(isPresented: $isPresentingTutorial) {
            ClientTutorialView(
                onFinish: { isPresentingTutorial = false },
                onDontShowAgain: {
                    ClientTutorialPreferences.suppressOnLogin(for: account.id)
                    isPresentingTutorial = false
                }
            )
            .interactiveDismissDisabled()
        }
        .onChange(of: selectedTab) { tab in if tab == .today { Task { await refreshDailyCheckIn() } } }
        .fullScreenCover(isPresented: $isPresentingTutorial, onDismiss: {
            handleSystemRoute()
            if pendingNotificationInbox && modal == nil {
                pendingNotificationInbox = false
                modal = .notifications
            } else { Task { await refreshDailyCheckIn() } }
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
                    dailyPromptHistory.recordPresentation(account: account)
                    modal = .daily(entry)
                }
            )
        case .workouts:
            WorkoutLibraryView(store: programStore, messagingStore: messagingStore, clientEmail: account.email,
                initiallySelected: workoutProgramOverviewRequest != nil)
        case .logs:
            WorkoutHistoryView(clientEmail: account.email)
        case .progress:
            ProgressDashboardView(clientEmail: account.email)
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

    private func refreshDailyCheckIn() async {
        guard !refreshingDailyCheckIn, modal == nil else { return }
        refreshingDailyCheckIn = true
        defer { refreshingDailyCheckIn = false }
        await dailyReadiness.load()
        guard !Task.isCancelled, !isPresentingTutorial, !programStore.isPreview, selectedTab == .today, modal == nil,
              !workoutExerciseListAvailability.values.contains(true),
              case .loaded = dailyReadiness.state,
              case .signedIn(let active) = sessionStore.state, active.id == account.id,
              dailyPromptHistory.shouldPresent(account: account, checkIn: dailyReadiness.today) else { return }
        dailyPromptHistory.recordPresentation(account: account)
        modal = .daily(.welcome)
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
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                isNavigationExpanded = false
            }
        }
    }

    private func expandNavigation() {
        previousTabPress = nil
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            isNavigationExpanded = true
        }
    }
}

private enum ClientDockStyle {
    static let surface = Color.fwbSurfaceRaised
    static let border = Color.fwbBorder
    static let inactive = Color.fwbTextMuted
    static let accentFill = Color.fwbBrandPrimary
    static let accent = Color.fwbLime
    static let selectedIcon = Color.fwbBrandPrimaryInk
    static let destructive = Color.fwbRed
}

private struct ClientNavigationDock: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption2) private var labelSize: CGFloat = 11
    @State private var contentBounds: CGRect?
    let selection: ClientRootTab
    let isExpanded: Bool
    let unreadCount: Int
    let workoutExerciseListAvailable: Bool
    let select: (ClientRootTab) -> Void
    let expand: () -> Void

    private var itemWidth: CGFloat { max(78, labelSize * 7.1) }
    private var itemHeight: CGFloat { max(76, 40 + labelSize * 1.2 + 21) }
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
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(ClientRootTab.dockTabs) { tab in
                            tabButton(tab).id(tab)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 7)
                    .padding(.bottom, 5)
                    .background {
                        GeometryReader { contentGeometry in
                            Color.clear.preference(
                                key: ClientDockContentBoundsPreferenceKey.self,
                                value: contentGeometry.frame(in: .global)
                            )
                        }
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
                .background(ClientDockStyle.surface)
                .clipShape(RoundedRectangle(cornerRadius: 34))
                .overlay {
                    RoundedRectangle(cornerRadius: 34)
                        .stroke(ClientDockStyle.border, lineWidth: 1)
                }
                .overlay(alignment: .trailing) {
                    if hasTrailingOverflow(in: geometry.frame(in: .global)) {
                        scrollCue
                    }
                }
                .shadow(color: .black.opacity(0.09), radius: 14, y: 5)
            }
        }
        .frame(height: itemHeight + 12)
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
                        .frame(width: itemWidth - 32, height: 4)
                        .padding(.bottom, 1)
                }
            }
            .overlay(alignment: .topTrailing) {
                if tab == .notifications && unreadCount > 0 {
                    unreadBadge.padding(.top, 3).padding(.trailing, 4)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab == .stats ? "Stats and measurements" : tab.title)
        .accessibilityValue(tab == .notifications && unreadCount > 0 ? "\(unreadCount) unread notifications" : "")
        .accessibilityHint(showsExerciseCue && isSelected ? "Show current workout exercises" : "Open \(tab.title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("client.navigation.\(tab.rawValue)")
    }

    private func hasTrailingOverflow(in viewport: CGRect) -> Bool {
        guard let contentBounds else { return contentWidth > viewport.width + 4 }
        return contentBounds.maxX > viewport.maxX + 4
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
                .background(ClientDockStyle.surface, in: Circle())
                .overlay { Circle().stroke(ClientDockStyle.accent, lineWidth: 2) }
                .overlay(alignment: .topTrailing) {
                    if unreadCount > 0 { unreadBadge }
                }
                .shadow(color: .black.opacity(0.09), radius: 14, y: 5)
        }
        .buttonStyle(.plain)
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

    private var scrollCue: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Text("›")
                .font(.system(size: 24, weight: .black))
                .foregroundStyle(ClientDockStyle.inactive)
                .frame(width: 28, height: 46)
                .background(ClientDockStyle.surface, in: Capsule())
                .overlay { Capsule().stroke(ClientDockStyle.border, lineWidth: 1) }
                .shadow(color: .black.opacity(0.06), radius: 5, y: 2)
                .padding(.trailing, 7)
        }
        .frame(width: 72)
        .frame(maxHeight: .infinity)
        .background(LinearGradient(colors: [ClientDockStyle.surface.opacity(0), ClientDockStyle.surface], startPoint: .leading, endPoint: .trailing))
        .clipShape(RoundedRectangle(cornerRadius: 34))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ClientDockContentBoundsPreferenceKey: PreferenceKey {
    static var defaultValue: CGRect?
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        if let next = nextValue() { value = next }
    }
}
