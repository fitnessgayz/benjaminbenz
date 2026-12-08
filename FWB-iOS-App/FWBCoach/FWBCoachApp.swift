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
            rootView.modifier(AppTextSizeModifier())
        }
    }

    private var appColorScheme: ColorScheme? {
        AppAppearancePreference.mode(for: storedAppearanceMode).colorScheme
    }

    @ViewBuilder
    private var rootView: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--gym-checkin-animation-audit") {
            GymCheckInAnimationAuditView()
                .preferredColorScheme(appColorScheme)
        } else if ProcessInfo.processInfo.arguments.contains("--progress-share-audit") {
            ProgressShareAuditView()
                .preferredColorScheme(appColorScheme)
        } else if ProcessInfo.processInfo.arguments.contains("--achievements-audit") {
            ClientAchievementAuditView()
                .preferredColorScheme(appColorScheme)
        } else if ProcessInfo.processInfo.arguments.contains("--daily-checkin-audit") || ProcessInfo.processInfo.arguments.contains("--daily-home-audit") {
            DailyCheckInAuditRootView()
                .preferredColorScheme(appColorScheme)
        } else if ProcessInfo.processInfo.arguments.contains("--workout-options-audit") {
            WorkoutOptionsAuditRootView()
                .preferredColorScheme(appColorScheme)
        } else if ProcessInfo.processInfo.arguments.contains("--workout-generator-audit") {
            WorkoutGeneratorAuditRootView()
                .preferredColorScheme(appColorScheme)
        } else if ProcessInfo.processInfo.arguments.contains("--profile-login-audit") {
            ProfileLoginAuditView()
        } else if ProcessInfo.processInfo.arguments.contains("--profile-photo-audit") {
            ProfilePhotoAuditView()
                .preferredColorScheme(appColorScheme)
        } else if ProcessInfo.processInfo.arguments.contains("--profile-activity-audit") {
            ClientProfileActivityAuditView()
                .preferredColorScheme(appColorScheme)
        } else if ProcessInfo.processInfo.arguments.contains("--workout-parity-audit") {
            WorkoutParityAuditRootView()
                .preferredColorScheme(appColorScheme)
        } else if ProcessInfo.processInfo.arguments.contains("--client-stats-smoke")
            || ProcessInfo.processInfo.arguments.contains("--profile-measurements-smoke")
            || ProcessInfo.processInfo.environment["CLIENT_STATS_SMOKE"] == "1" {
            ClientStatsSmokeHarness(showsProfile: ProcessInfo.processInfo.arguments.contains("--profile-measurements-smoke"))
                .preferredColorScheme(appColorScheme)
        } else {
            CoachAppView(appColorScheme: appColorScheme)
        }
        #else
        CoachAppView(appColorScheme: appColorScheme)
        #endif
    }
}
