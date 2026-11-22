import SwiftUI

@main
struct FWBCoachApp: App {
    @UIApplicationDelegateAdaptor(NotificationAppDelegate.self) private var notificationAppDelegate
    @AppStorage(AppAppearancePreference.modeKey) private var storedAppearanceMode = AppAppearancePreference.defaultMode.rawValue

    init() {
        ErrorReporting.start()
    }

    var body: some Scene {
        WindowGroup {
            rootView
                .preferredColorScheme(AppAppearancePreference.mode(for: storedAppearanceMode).colorScheme)
        }
    }

    @ViewBuilder
    private var rootView: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--gym-checkin-animation-audit") {
            GymCheckInAnimationAuditView()
        } else if ProcessInfo.processInfo.arguments.contains("--progress-share-audit") {
            ProgressShareAuditView()
        } else if ProcessInfo.processInfo.arguments.contains("--achievements-audit") {
            ClientAchievementAuditView()
        } else if ProcessInfo.processInfo.arguments.contains("--daily-checkin-audit") || ProcessInfo.processInfo.arguments.contains("--daily-home-audit") {
            DailyCheckInAuditRootView()
        } else if ProcessInfo.processInfo.arguments.contains("--workout-options-audit") {
            WorkoutOptionsAuditRootView()
        } else if ProcessInfo.processInfo.arguments.contains("--workout-generator-audit") {
            WorkoutGeneratorAuditRootView()
        } else if ProcessInfo.processInfo.arguments.contains("--profile-login-audit") {
            ProfileLoginAuditView()
        } else if ProcessInfo.processInfo.arguments.contains("--profile-photo-audit") {
            ProfilePhotoAuditView()
        } else if ProcessInfo.processInfo.arguments.contains("--profile-activity-audit") {
            ClientProfileActivityAuditView()
        } else if ProcessInfo.processInfo.arguments.contains("--workout-parity-audit") {
            WorkoutParityAuditRootView()
        } else if ProcessInfo.processInfo.arguments.contains("--client-stats-smoke")
            || ProcessInfo.processInfo.arguments.contains("--profile-measurements-smoke")
            || ProcessInfo.processInfo.environment["CLIENT_STATS_SMOKE"] == "1" {
            ClientStatsSmokeHarness(showsProfile: ProcessInfo.processInfo.arguments.contains("--profile-measurements-smoke"))
        } else {
            CoachAppView()
        }
        #else
        CoachAppView()
        #endif
    }
}
