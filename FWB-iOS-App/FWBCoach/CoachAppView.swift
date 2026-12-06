import SwiftUI
import UIKit

struct CoachAppView: View {
    var appColorScheme: ColorScheme? = nil

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var sessionStore = SessionStore()
    @State private var hasResolvedInitialRoute = false
    @StateObject private var workoutSyncStore = WorkoutOfflineSyncStore.shared
    @StateObject private var readinessSyncStore = ReadinessSyncStore.shared

    var body: some View {
        Group {
#if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--tutorial-audit") {
                ClientTutorialDismissalAuditView()
                    .preferredColorScheme(appColorScheme)
            } else if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--messaging-audit=") }) {
                MessagingAuditRootView()
                    .preferredColorScheme(appColorScheme)
            } else if ProcessInfo.processInfo.arguments.contains("--apple-features-audit") {
                AppleFeaturesAuditView()
                    .preferredColorScheme(appColorScheme)
            } else if ProcessInfo.processInfo.arguments.contains("--workout-input-audit") {
                WorkoutInputAuditRootView()
                    .preferredColorScheme(appColorScheme)
            } else if ProcessInfo.processInfo.arguments.contains("--workout-group-scroll-audit") {
                WorkoutGroupScrollAuditRootView()
                    .preferredColorScheme(appColorScheme)
            } else if ProcessInfo.processInfo.environment["FWB_NOTIFICATIONS_PREVIEW"] == "1" {
                NotificationFeatureDebugRootView()
                    .preferredColorScheme(appColorScheme)
            } else if ProcessInfo.processInfo.environment["FWB_UI_AUDIT"] == "1"
                || ProcessInfo.processInfo.arguments.contains("--ui-audit") {
                ClientFeatureAuditRootView()
                    .preferredColorScheme(appColorScheme)
            } else {
                authenticatedContent
            }
#else
            authenticatedContent
#endif
        }
        .onOpenURL { url in
            Task {
                if !(await sessionStore.handleIncomingURL(url)) {
                    FWBSystemRouter.shared.receive(url: url)
                }
            }
        }
        .task {
#if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--apple-features-audit")
                || ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--messaging-audit=") }) { return }
#endif
            guard UIApplication.shared.applicationState != .background else { return }
            await WorkoutReminderManager.refreshLegacyPendingCopy()
            await sessionStore.restoreSession()
            await activateAccountServices()
        }
        .onChange(of: sessionStore.state) { previous, state in
            if state != .restoring { hasResolvedInitialRoute = true }
            guard case .signedIn = state else {
                if case .signedOut = state {
                    ClientBackgroundRefresh.cancel()
                    // A cold notification tap may arrive before sign-in restoration.
                    // Keep its opaque destination through the initial login screen.
                    AppleCompanionCoordinator.shared.clearAccount(preservingHealthWorkout: previous == .restoring)
                }
                return
            }
            ClientBackgroundRefresh.schedule()
            Task { await activateAccountServices() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            guard case .signedIn(let account) = sessionStore.state, !account.isCoach else { return }
            Task(priority: .utility) { await workoutSyncStore.retryPending() }
        }
        .onChange(of: scenePhase) { _, phase in
#if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--apple-features-audit")
                || ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--messaging-audit=") }) { return }
#endif
            if phase == .background { ClientBackgroundRefresh.schedule() }
            guard phase == .active else { return }
            Task {
                await sessionStore.restoreSession()
                await sessionStore.refreshSession()
                await activateAccountServices()
                if case .signedIn(let account) = sessionStore.state, !account.isCoach {
                    await AppleHealthImportStore.shared.refresh()
                    WorkoutSystemFeatures.shared.restoreActivities()
                }
                NotificationCenter.default.post(name: .fwbForegroundRefresh, object: nil)
            }
        }
    }

    private func activateAccountServices() async {
        guard case .signedIn(let account) = sessionStore.state else { return }
        if account.isCoach {
            AppleCompanionCoordinator.shared.clearAccount()
            await WorkoutOfflineSyncStore.coachStore(accountID: account.id).retryPending()
        } else {
            Task(priority: .utility) { await workoutSyncStore.retryPending() }
            await readinessSyncStore.activate(clientEmail: account.email)
            try? await WorkoutCloudSync.shared.syncPlans(email: account.email)
            try? await WorkoutCloudSync.shared.syncSchedule(email: account.email)
        }
    }

    @ViewBuilder
    private var authenticatedContent: some View {
        switch sessionStore.state {
        case .restoring:
            if hasResolvedInitialRoute {
                ProgressView("Opening your password reset link…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.fwbCanvas.ignoresSafeArea())
                    .preferredColorScheme(.dark)
            } else {
                LaunchView()
                    .preferredColorScheme(appColorScheme)
            }
        case .signedOut:
            LoginView(sessionStore: sessionStore)
        case .passwordRecovery:
            PasswordChangeView(sessionStore: sessionStore, isRecovery: true)
        case .signedIn(let account):
            if account.isCoach {
                LoginView(sessionStore: sessionStore)
                    .task { await sessionStore.signOut() }
            } else {
                ClientRootView(sessionStore: sessionStore, account: account)
                    .id(account.id)
                    .preferredColorScheme(appColorScheme)
            }
        }
    }
}

#if DEBUG
private struct WorkoutGroupScrollAuditRootView: View {
    private let workout = Workout(
        id: UUID(uuidString: "4D7E2631-9462-424D-9795-25A2E0BD2A56")!,
        title: "Group Scroll Audit",
        focus: "Superset logging",
        format: "superset",
        exercises: [
            Exercise(code: "A1", name: "Dumbbell Press", prescription: "3 x 10"),
            Exercise(code: "A2", name: "Dumbbell Row", prescription: "3 x 10")
        ]
    )

    var body: some View {
        NavigationStack {
            WorkoutLoggingView(workout: workout, clientEmail: "preview.client@example.com", previewMode: true)
                .navigationTitle("Group Scroll Audit")
        }
    }
}

private struct WorkoutInputAuditRootView: View {
    private let workout = Workout(
        id: UUID(uuidString: "4D7E2631-9462-424D-9795-25A2E0BD2A55")!,
        title: "Workout Input Audit",
        focus: "Input regression",
        format: "custom",
        exercises: [
            Exercise(code: "A1", name: "Hip Thrust", prescription: "3 x 8-12")
        ]
    )

    var body: some View {
        NavigationStack {
            WorkoutLoggingView(
                workout: workout,
                clientEmail: "preview.client@example.com"
            )
            .navigationTitle("Input Audit")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
#endif

#if DEBUG
private struct ClientTutorialDismissalAuditView: View {
    @State private var isPresentingTutorial = true

    var body: some View {
        Text("Tutorial dismissed")
            .accessibilityIdentifier("client.tutorial.dismissed")
            .fullScreenCover(isPresented: $isPresentingTutorial) {
                ClientTutorialView(
                    onFinish: { isPresentingTutorial = false }
                )
                .interactiveDismissDisabled()
            }
    }
}

private struct ClientFeatureAuditRootView: View {
    private let account = SignedInAccount(
        id: UUID(uuidString: "A11D17A0-0000-4000-8000-000000000001")!,
        email: "preview.client@example.com"
    )
    @StateObject private var sessionStore: SessionStore
    private let initialTab: ClientRootTab

    init() {
        let account = SignedInAccount(
            id: UUID(uuidString: "A11D17A0-0000-4000-8000-000000000001")!,
            email: "preview.client@example.com"
        )
        _sessionStore = StateObject(wrappedValue: SessionStore(previewAccount: account))
        initialTab = switch ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--audit-tab=") }) {
        case "--audit-tab=workouts": .workouts
        case "--audit-tab=spotter": .spotter
        case "--audit-tab=logs": .logs
        case "--audit-tab=progress": .progress
        case "--audit-tab=community": .community
        case "--audit-tab=stats": .stats
        case "--audit-tab=nutrition": .nutrition
        case "--audit-tab=questionnaire": .questionnaire
        case "--audit-tab=sessions": .sessions
        case "--audit-tab=settings": .notifications
        case "--audit-tab=macros": .macros
        case "--audit-tab=account": .account
        default: .today
        }
    }

    var body: some View {
        ClientRootView(
            sessionStore: sessionStore,
            account: account,
            programStore: ClientProgramStore(previewProgram: .preview),
            initialTab: initialTab,
            gymCheckInStore: ProcessInfo.processInfo.arguments.contains("--audit-gym-check-in")
                ? GymCheckInStore(account: account, backend: GymCheckInAuditBackend(account: account))
                : nil
        )
    }
}
#endif

private struct LaunchView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var slowLoadStartedAt: Date?

    var body: some View {
        ZStack {
            Color.fwbCanvas

            // Match the center and width of the system launch image in Info.plist.
            // The loading label is an overlay, so its appearance never shifts the logo.
            TimelineView(.animation(
                minimumInterval: 1.0 / 30,
                paused: slowLoadStartedAt == nil || reduceMotion || scenePhase != .active
            )) { context in
                Image("LaunchPulseMark")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 96, height: 96)
                    .scaleEffect(logoScale(at: context.date))
            }
            .accessibilityLabel(FWBBrand.productName)
            .accessibilityHidden(slowLoadStartedAt != nil)

            if slowLoadStartedAt != nil {
                Text("Getting your workouts ready…")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .offset(y: 92)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("app.launch.loading")
            }
        }
        .ignoresSafeArea()
        // This delay controls only optional feedback. Auth still routes immediately.
        // SwiftUI cancels the task as soon as this startup view leaves the hierarchy.
        .task {
            do { try await Task.sleep(for: .milliseconds(600)) }
            catch { return }
            guard !Task.isCancelled else { return }
            slowLoadStartedAt = .now
        }
    }

    private func logoScale(at date: Date) -> CGFloat {
        guard let slowLoadStartedAt, !reduceMotion, scenePhase == .active else { return 1 }
        let elapsed = max(0, date.timeIntervalSince(slowLoadStartedAt))
        return 1 + 0.025 * CGFloat(1 - cos(2 * .pi * elapsed / 1.6))
    }
}

#Preview {
    CoachAppView()
}
