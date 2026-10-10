import SwiftUI

struct CoachAppView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var sessionStore = SessionStore()
    @StateObject private var workoutSyncStore = WorkoutOfflineSyncStore.shared
    @StateObject private var readinessSyncStore = ReadinessSyncStore.shared

    var body: some View {
        Group {
#if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--tutorial-audit") {
                ClientTutorialDismissalAuditView()
            } else if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--messaging-audit=") }) {
                MessagingAuditRootView()
            } else if ProcessInfo.processInfo.arguments.contains("--apple-features-audit") {
                AppleFeaturesAuditView()
            } else if ProcessInfo.processInfo.arguments.contains("--workout-input-audit") {
                WorkoutInputAuditRootView()
            } else if ProcessInfo.processInfo.environment["FWB_NOTIFICATIONS_PREVIEW"] == "1" {
                NotificationFeatureDebugRootView()
            } else if ProcessInfo.processInfo.environment["FWB_UI_AUDIT"] == "1"
                || ProcessInfo.processInfo.arguments.contains("--ui-audit") {
                ClientFeatureAuditRootView()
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
            await sessionStore.restoreSession()
            await activateAccountServices()
        }
        .onChange(of: sessionStore.state) { previous, state in
            guard case .signedIn = state else {
                if case .signedOut = state {
                    // A cold notification tap may arrive before sign-in restoration.
                    // Keep its opaque destination through the initial login screen.
                    AppleCompanionCoordinator.shared.clearAccount(preservingHealthWorkout: previous == .restoring)
                }
                return
            }
            Task { await activateAccountServices() }
        }
        .onChange(of: scenePhase) { phase in
#if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--apple-features-audit")
                || ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--messaging-audit=") }) { return }
#endif
            guard phase == .active else { return }
            Task {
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
            await workoutSyncStore.retryPending()
            await readinessSyncStore.activate(clientEmail: account.email)
            try? await WorkoutCloudSync.shared.syncPlans(email: account.email)
            try? await WorkoutCloudSync.shared.syncSchedule(email: account.email)
        }
    }

    @ViewBuilder
    private var authenticatedContent: some View {
        switch sessionStore.state {
        case .restoring:
            LaunchView()
        case .signedOut:
            LoginView(sessionStore: sessionStore)
        case .passwordRecovery:
            PasswordChangeView(sessionStore: sessionStore, isRecovery: true)
        case .signedIn(let account):
            if account.isCoach {
                LoginView(sessionStore: sessionStore)
                    .task { await sessionStore.signOut() }
            } else {
                ClientFirstLoginGateView(sessionStore: sessionStore, account: account)
                    .id(account.id)
            }
        }
    }
}

/// The server's completion timestamp is the source of truth across iOS and web.
/// The app tour is mounted only after the intake is complete.
private struct ClientFirstLoginGateView: View {
    @ObservedObject var sessionStore: SessionStore
    let account: SignedInAccount
    @StateObject private var programStore = ClientProgramStore()
    @State private var completedInThisSession = false

    var body: some View {
        Group {
            if completedInThisSession || programStore.program?.firstLoginQuestionnaireCompletedAt != nil {
                ClientRootView(sessionStore: sessionStore, account: account, programStore: programStore)
            } else if let program = programStore.program {
                NavigationStack {
                    WorkoutPlanHelpView(
                        clientEmail: account.email, programStore: programStore,
                        firstLoginMode: true, onFirstLoginComplete: {
                            completedInThisSession = true
                            Task { await programStore.reload() }
                        }
                    )
                    .id(program.id)
                }
            } else {
                VStack(spacing: 18) {
                    ProgressView()
                    Text(programStore.state == .loading || programStore.state == .idle
                         ? "Loading your profile…"
                         : "Your client profile could not be loaded. Check your connection and retry.")
                        .multilineTextAlignment(.center)
                    if case .failed = programStore.state {
                        Button("Retry") { Task { await programStore.reload() } }
                            .buttonStyle(FWBPrimaryButtonStyle())
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.fwbBackground)
            }
        }
        .task(id: account.id) { await programStore.loadIfNeeded() }
    }
}

#if DEBUG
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
                    onFinish: { isPresentingTutorial = false },
                    onDontShowAgain: { isPresentingTutorial = false }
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
            presentsTutorialOnLogin: false
        )
    }
}
#endif

private struct LaunchView: View {
    var body: some View {
        ZStack {
            Color.fwbInkDeep.ignoresSafeArea()

            VStack(spacing: 18) {
                FWBMark(size: 76)
                Text("FWB Training")
                    .font(FWBFont.title2.weight(.black))
                    .tracking(0.8)
                    .foregroundStyle(Color.white)
                Text("Train with intention. Feel your progress.")
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.78))
                    .multilineTextAlignment(.center)
                ProgressView()
                    .tint(.fwbBrandPrimary)
            }
            .padding(32)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("FWB Training. Preparing your training.")
        }
    }
}

#Preview {
    CoachAppView()
}
