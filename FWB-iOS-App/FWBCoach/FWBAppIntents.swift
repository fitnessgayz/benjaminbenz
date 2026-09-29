import AppIntents
import Foundation

struct FWBOpenWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Open my workout"
    static let description = IntentDescription("Open your assigned and custom workouts in FWB Training.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        FWBSystemRouter.shared.enqueue(.workouts)
        return .result()
    }
}

struct FWBStartRestTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Start rest timer"
    static let description = IntentDescription("Open FWB Training and start a rest timer. Choose between 1 and 3,600 seconds.")
    static let openAppWhenRun = true

    @Parameter(title: "Seconds", default: 90, inclusiveRange: (1, 3_600))
    var seconds: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Start a rest timer for \(\.$seconds) seconds")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard (1...3_600).contains(seconds) else { throw FWBIntentError.invalidDuration }
        FWBSystemRouter.shared.enqueue(.startRestTimer(seconds: seconds))
        return .result()
    }
}

private enum FWBIntentError: Error, CustomLocalizedStringResourceConvertible {
    case invalidDuration
    var localizedStringResource: LocalizedStringResource {
        "Choose a rest duration between 1 and 3,600 seconds."
    }
}

struct FWBAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: FWBOpenWorkoutIntent(),
                    phrases: ["Open my workout in \(.applicationName)", "Open \(.applicationName) workouts"],
                    shortTitle: "Open workout", systemImageName: "dumbbell.fill")
        AppShortcut(intent: FWBStartRestTimerIntent(),
                    phrases: ["Start a rest timer in \(.applicationName)", "Start my \(.applicationName) rest timer"],
                    shortTitle: "Rest timer", systemImageName: "timer")
    }
}
