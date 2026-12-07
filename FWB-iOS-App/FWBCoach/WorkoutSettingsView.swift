import SwiftUI
import UIKit
import UserNotifications

@MainActor
final class WorkoutReminderManager: ObservableObject {
    static let enabledPreferenceKey = "workoutRemindersEnabled"

    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published private(set) var isWorking = false
    @Published var message = ""

    private let center = UNUserNotificationCenter.current()
    private static let identifierPrefix = "fwb.workout-reminder"
    private static let reminderIdentifiers = (1...7).map { "\(identifierPrefix).\($0)" }
    private static let reminderBody = "Your \(FWBBrand.productName) workout is ready when you are."

    static func refreshLegacyPendingCopy() async {
        guard UserDefaults.standard.bool(forKey: enabledPreferenceKey) else { return }
        let center = UNUserNotificationCenter.current()
        for request in await center.pendingNotificationRequests() {
            guard !Task.isCancelled else { return }
            if let updated = rebrandedLegacyReminder(request) {
                // An existing identifier replaces just this request and keeps its trigger.
                try? await center.add(updated)
            }
        }
    }

    static func rebrandedLegacyReminder(_ request: UNNotificationRequest) -> UNNotificationRequest? {
        guard reminderIdentifiers.contains(request.identifier),
              request.content.body == "Your FWB workout is ready when you are.",
              let trigger = request.trigger as? UNCalendarNotificationTrigger,
              trigger.repeats,
              let content = request.content.mutableCopy() as? UNMutableNotificationContent else { return nil }
        content.body = reminderBody
        return UNNotificationRequest(identifier: request.identifier, content: content, trigger: trigger)
    }

    var authorizationLabel: String {
        switch authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return "Notifications are allowed on this iPhone."
        case .denied:
            return "Notifications are off. You can allow them in iPhone Settings."
        case .notDetermined:
            return "You’ll be asked for permission when reminders are turned on."
        @unknown default:
            return "Notification permission has not been confirmed."
        }
    }

    func refreshAuthorizationStatus() async {
        authorizationStatus = await center.notificationSettings().authorizationStatus
    }

    func enable(weekdays: Set<Int>, hour: Int, minute: Int) async -> Bool {
        isWorking = true
        defer { isWorking = false }

        do {
            await refreshAuthorizationStatus()

            if authorizationStatus == .notDetermined {
                _ = try await center.requestAuthorization(options: [.alert, .sound])
                await refreshAuthorizationStatus()
            }

            guard authorizationStatus == .authorized
                    || authorizationStatus == .provisional
                    || authorizationStatus == .ephemeral else {
                message = "Workout reminders need notification permission."
                return false
            }

            try await schedule(weekdays: weekdays, hour: hour, minute: minute)
            message = "Workout reminders saved."
            return true
        } catch is CancellationError {
            center.removePendingNotificationRequests(withIdentifiers: Self.reminderIdentifiers)
            return false
        } catch {
            center.removePendingNotificationRequests(withIdentifiers: Self.reminderIdentifiers)
            message = "Couldn’t save reminders. Please try again."
            return false
        }
    }

    func disable() {
        center.removePendingNotificationRequests(withIdentifiers: Self.reminderIdentifiers)
        message = "Workout reminders are off."
    }

    private func schedule(weekdays: Set<Int>, hour: Int, minute: Int) async throws {
        let validWeekdays = weekdays.filter { (1...7).contains($0) }
        guard !validWeekdays.isEmpty,
              (0...23).contains(hour),
              (0...59).contains(minute) else {
            throw WorkoutReminderError.invalidSchedule
        }

        center.removePendingNotificationRequests(withIdentifiers: Self.reminderIdentifiers)

        do {
            for weekday in validWeekdays.sorted() {
                try Task.checkCancellation()

                let content = UNMutableNotificationContent()
                content.title = "Time to train"
                content.body = Self.reminderBody
                content.sound = .default

                var components = DateComponents()
                components.weekday = weekday
                components.hour = hour
                components.minute = minute

                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
                let request = UNNotificationRequest(
                    identifier: "\(Self.identifierPrefix).\(weekday)",
                    content: content,
                    trigger: trigger
                )
                try await center.add(request)
                try Task.checkCancellation()
            }
        } catch {
            center.removePendingNotificationRequests(withIdentifiers: Self.reminderIdentifiers)
            throw error
        }
    }
}

private enum WorkoutReminderError: Error {
    case invalidSchedule
}

enum WorkoutRestTimerPreference {
    // Device-wide preference shared by both Settings entry points and all client workouts.
    static let secondsKey = "workoutDefaultRestSeconds"

    static func effectiveSeconds(override: Int?, currentDefault: Int) -> Int? {
        let seconds = override ?? currentDefault
        return seconds > 0 ? seconds : nil
    }
}

enum WorkoutAutoCollapsePreference {
    static let key = "workoutAutoCollapseCompletedExercises"
    static let defaultEnabled = true
}

enum WorkoutExerciseCompletionPopupPreference {
    static let key = "workoutExerciseCompletionPopupEnabled"
    static let defaultEnabled = false
}

struct WorkoutSettingsView: View {
    private let showsReminders: Bool
    private let showsMusic: Bool
    private let showsAutoCollapse: Bool

    @AppStorage(WorkoutRestTimerPreference.secondsKey) private var workoutDefaultRestSeconds = 0
    @AppStorage("workoutKeepScreenAwake") private var workoutKeepScreenAwake = false
    @AppStorage(WorkoutAutoCollapsePreference.key) private var autoCollapseCompletedExercises = WorkoutAutoCollapsePreference.defaultEnabled
    @AppStorage(WorkoutExerciseCompletionPopupPreference.key) private var exerciseCompletionPopupEnabled = WorkoutExerciseCompletionPopupPreference.defaultEnabled
    @AppStorage("restTimerHapticsEnabled") private var restTimerHapticsEnabled = true
    @AppStorage("workoutPraiseHapticsEnabled") private var workoutPraiseHapticsEnabled = true
    @AppStorage("weeklyWorkoutGoal") private var weeklyWorkoutGoal = 3
    @AppStorage(WorkoutReminderManager.enabledPreferenceKey) private var workoutRemindersEnabled = false
    @AppStorage("workoutReminderWeekdays") private var storedWeekdays = "2,4,6"
    @AppStorage("workoutReminderHour") private var storedHour = 9
    @AppStorage("workoutReminderMinute") private var storedMinute = 0

    @StateObject private var reminderManager = WorkoutReminderManager()
    @StateObject private var restTimerNotifications = RestTimerNotificationManager.shared
    @StateObject private var healthKitStore = HealthKitWorkoutSyncStore.shared
    @State private var selectedWeekdays: Set<Int> = [2, 4, 6]
    @State private var reminderTime = Calendar.current.date(from: DateComponents(hour: 9)) ?? Date()
    @State private var hasLoadedPreferences = false
    @State private var reminderUpdateTask: Task<Void, Never>?
    @State private var showsPlateCalculator = false

    private let restDurations = [30, 60, 90, 120, 180]

    private let days = [
        ReminderDay(symbol: "S", fullName: "Sunday", weekday: 1),
        ReminderDay(symbol: "M", fullName: "Monday", weekday: 2),
        ReminderDay(symbol: "T", fullName: "Tuesday", weekday: 3),
        ReminderDay(symbol: "W", fullName: "Wednesday", weekday: 4),
        ReminderDay(symbol: "T", fullName: "Thursday", weekday: 5),
        ReminderDay(symbol: "F", fullName: "Friday", weekday: 6),
        ReminderDay(symbol: "S", fullName: "Saturday", weekday: 7)
    ]

    init(showsReminders: Bool = true, showsMusic: Bool = false, showsAutoCollapse: Bool = true) {
        self.showsReminders = showsReminders
        self.showsMusic = showsMusic
        self.showsAutoCollapse = showsAutoCollapse
    }

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    restTimerSettings
                    Divider()
                    workoutTools
                    Divider()
                    feedbackSettings
                    Divider()
                    appleHealthSettings
                    if showsReminders {
                        Divider()
                        reminderSettings
                    }
                }
                .padding(FWBLayout.pagePadding)
            }
            .observesClientTabDockScroll()
        }
        .fwbInlinePageTitle(Text("Workout Settings"))
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .sheet(isPresented: $showsPlateCalculator) {
            WorkoutCalculatorSheet(
                kind: .plates,
                exerciseName: "barbell",
                suggestedWorkingWeight: 0,
                onInsertWarmUps: { _ in }
            )
        }
        .task {
            healthKitStore.refreshAuthorizationStatus()
            if showsReminders {
                loadPreferences()
                await reminderManager.refreshAuthorizationStatus()
            }
            await restTimerNotifications.refreshAuthorizationStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task {
                if showsReminders { await reminderManager.refreshAuthorizationStatus() }
                await restTimerNotifications.refreshAuthorizationStatus()
            }
        }
        .onChange(of: workoutRemindersEnabled) { enabled in
            guard showsReminders, hasLoadedPreferences else { return }
            reminderUpdateTask?.cancel()

            if enabled {
                reminderUpdateTask = Task {
                    let wasEnabled = await saveReminderSchedule()
                    guard !Task.isCancelled else { return }
                    if !wasEnabled {
                        workoutRemindersEnabled = false
                    }
                }
            } else {
                reminderManager.disable()
            }
        }
    }

    private var restTimerSettings: some View {
        settingsGroup("Rest timer", icon: "timer") {
            HStack {
                Text("Default rest timer")
                    .font(FWBFont.subheadline.weight(.semibold))
                    .accessibilityHidden(true)
                Spacer(minLength: 8)
                Picker("Default rest timer", selection: $workoutDefaultRestSeconds) {
                    Text("Off").tag(0)
                    ForEach(restDurations, id: \.self) { seconds in
                        Text(Duration.seconds(seconds).formatted(.units(
                            allowed: [.minutes, .seconds], width: .abbreviated
                        )))
                        .tag(seconds)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(Color.fwbHeading)
                .accessibilityLabel("Default rest timer")
                .accessibilityIdentifier("workout.settings.defaultRestTimer")
            }
            settingsDetail("Choose a duration to start rest timers automatically. Each exercise’s own setting, including Off, takes priority.")

            FWBRule()

            Toggle(isOn: $restTimerHapticsEnabled) {
                settingLabel("Completion haptic", detail: "Feel a tap when rest ends.")
            }
            .tint(Color.fwbActionTint)

            FWBRule()

            Toggle(isOn: Binding(
                get: { restTimerNotifications.isEnabled },
                set: { enabled in Task { await restTimerNotifications.setEnabled(enabled) } }
            )) {
                settingLabel("Timer alerts", detail: "Get a notification when rest ends.")
            }
            .tint(Color.fwbActionTint)
            .disabled(restTimerNotifications.isWorking)
            .accessibilityIdentifier("rest-timer-alerts-toggle")

            if restTimerNotifications.authorizationStatus == .denied
                || !restTimerNotifications.message.isEmpty {
                notificationStatus(restTimerNotifications.authorizationLabel, message: restTimerNotifications.message)
            }
            if restTimerNotifications.authorizationStatus == .denied {
                openIPhoneSettingsLink
            }
        }
    }

    private var workoutTools: some View {
        settingsGroup("Workout tools", icon: "wrench.and.screwdriver") {
            Toggle(isOn: $exerciseCompletionPopupEnabled) {
                settingLabel("Exercise Complete Pop-Up", detail: "Ask whether to add another set after you log the last working set.")
            }
            .tint(Color.fwbActionTint)
            .accessibilityIdentifier("workout.settings.exerciseCompletionPopup")

            FWBRule()

            if showsAutoCollapse {
                Toggle(isOn: $autoCollapseCompletedExercises) {
                    settingLabel("Auto-collapse completed exercises", detail: "Minimize an exercise after you log its last working set.")
                }
                .tint(Color.fwbActionTint)
                .accessibilityIdentifier("workout.settings.autoCollapseCompletedExercises")

                FWBRule()
            }

            if showsMusic {
                NavigationLink {
                    WorkoutMusicView()
                } label: {
                    workoutToolRow("Workout Music", detail: "Connect Apple Music or open a Spotify playlist.")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workout.settings.music")

                FWBRule()
            }

            Toggle(isOn: $workoutKeepScreenAwake) {
                settingLabel("Keep screen awake", detail: "Keep the display on while logging a workout.")
            }
            .tint(Color.fwbActionTint)
            .accessibilityIdentifier("workout.settings.keepScreenAwake")

            FWBRule()

            Button {
                showsPlateCalculator = true
            } label: {
                workoutToolRow("Plate calculator", detail: "Find the plates to load on each side of the bar.")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("workout.settings.plateCalculator")
        }
    }

    private func workoutToolRow(_ title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            settingLabel(title, detail: detail)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(FWBFont.footnote.weight(.semibold))
                .foregroundStyle(Color.fwbMuted)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var feedbackSettings: some View {
        settingsGroup("Workout feedback", icon: "hands.clap") {
            Toggle(isOn: $workoutPraiseHapticsEnabled) {
                settingLabel("Celebration haptics", detail: "Feel a tap when you complete an exercise or workout.")
            }
            .tint(Color.fwbActionTint)

            FWBRule()

            Stepper(value: $weeklyWorkoutGoal, in: 1...7) {
                HStack(spacing: 8) {
                    settingLabel("Weekly workout goal", detail: "Used for weekly goal feedback.")
                    Spacer()
                    Text(weeklyWorkoutGoal.formatted())
                        .font(FWBFont.headline.weight(.bold).monospacedDigit())
                        .foregroundStyle(Color.fwbHeading)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityValue("\(weeklyWorkoutGoal) workouts")
        }
    }

    private var appleHealthSettings: some View {
        settingsGroup("Apple Health", icon: "heart") {
            settingLabel("Export workouts", detail: "Save strength and cardio workouts to Apple Health, including any distance or calories you enter.")

            Label(
                healthKitStore.authorizationLabel,
                systemImage: healthKitStore.connectionStatus == .connected
                    ? "checkmark.circle.fill"
                    : "info.circle.fill"
            )
            .font(FWBFont.footnote)
            .foregroundStyle(
                healthKitStore.connectionStatus == .connected
                    ? Color.fwbLime
                    : Color.fwbMuted
            )
            .fixedSize(horizontal: false, vertical: true)

            if !healthKitStore.message.isEmpty {
                Text(healthKitStore.message)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbWarmWhite)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if healthKitStore.connectionStatus == .notConnected {
                Button {
                    Task { await healthKitStore.requestAuthorization() }
                } label: {
                    if healthKitStore.isWorking {
                        ProgressView()
                            .tint(.black)
                    } else {
                        Text("Connect Apple Health")
                    }
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(healthKitStore.isWorking)
            }

            if healthKitStore.connectionStatus == .denied {
                openIPhoneSettingsLink
            }
        }
    }

    private var reminderSettings: some View {
        settingsGroup("Reminders", icon: "bell") {
            Toggle(isOn: $workoutRemindersEnabled) {
                settingLabel("Workout reminders", detail: "Get a private reminder on this iPhone.")
            }
            .tint(Color.fwbActionTint)
            .accessibilityLabel("Workout reminders")

            FWBRule()

            Text("Training days")
                .font(FWBFont.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            ViewThatFits(in: .horizontal) {
                reminderDays(columns: 7)
                    .frame(minWidth: 326)
                reminderDays(columns: 4)
            }

            DatePicker("Reminder time", selection: $reminderTime, displayedComponents: .hourAndMinute)
                .font(FWBFont.subheadline.weight(.semibold))
                .tint(Color.fwbLime)

            Button {
                Task {
                    if workoutRemindersEnabled {
                        _ = await saveReminderSchedule()
                    } else {
                        persistReminderPreferences()
                        reminderManager.message = "Reminder schedule saved. Turn reminders on when you’re ready."
                    }
                }
            } label: {
                if reminderManager.isWorking {
                    ProgressView()
                        .tint(.black)
                } else {
                    Text("Save reminder schedule")
                }
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(selectedWeekdays.isEmpty || reminderManager.isWorking)

            if reminderManager.authorizationStatus == .denied || !reminderManager.message.isEmpty {
                notificationStatus(reminderManager.authorizationLabel, message: reminderManager.message)
            }
            if reminderManager.authorizationStatus == .denied {
                openIPhoneSettingsLink
            }
        }
    }

    private func reminderDays(columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: columns), spacing: 6) {
            ForEach(days) { day in
                let selected = selectedWeekdays.contains(day.weekday)
                Button {
                    toggle(day.weekday)
                } label: {
                    Text(day.symbol)
                        .font(FWBFont.subheadline.weight(.bold))
                        .foregroundStyle(selected ? Color.fwbBrandPrimaryInk : Color.fwbWarmWhite)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? Color.fwbAccentFill : Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
                        .overlay {
                            RoundedRectangle(cornerRadius: FWBLayout.controlRadius)
                                .strokeBorder(Color.fwbLine)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.fullName)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func settingsGroup<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: icon)
                .font(FWBFont.footnote.weight(.bold))
                .foregroundStyle(Color.fwbHeading)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func settingLabel(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(FWBFont.subheadline.weight(.semibold))
            settingsDetail(detail)
        }
    }

    private func settingsDetail(_ detail: String) -> some View {
        Text(detail)
            .font(FWBFont.footnote)
            .foregroundStyle(Color.fwbMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func notificationStatus(_ authorizationLabel: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            settingsDetail(authorizationLabel)
            if !message.isEmpty {
                Text(message)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbWarmWhite)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var openIPhoneSettingsLink: some View {
        if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
            Link(destination: settingsURL) {
                Label("Open iPhone Settings", systemImage: "gear")
            }
            .buttonStyle(FWBSecondaryButtonStyle())
        }
    }

    private func loadPreferences() {
        guard !hasLoadedPreferences else { return }

        let parsedDays = Set(storedWeekdays.split(separator: ",").compactMap { Int($0) })
        selectedWeekdays = parsedDays.isEmpty ? [2, 4, 6] : parsedDays
        reminderTime = Calendar.current.date(from: DateComponents(hour: storedHour, minute: storedMinute)) ?? Date()
        hasLoadedPreferences = true
    }

    private func toggle(_ weekday: Int) {
        if selectedWeekdays.contains(weekday) {
            guard selectedWeekdays.count > 1 else { return }
            selectedWeekdays.remove(weekday)
        } else {
            selectedWeekdays.insert(weekday)
        }
    }

    private func persistReminderPreferences() {
        let components = Calendar.current.dateComponents([.hour, .minute], from: reminderTime)
        storedWeekdays = selectedWeekdays.sorted().map(String.init).joined(separator: ",")
        storedHour = components.hour ?? 9
        storedMinute = components.minute ?? 0
    }

    private func saveReminderSchedule() async -> Bool {
        persistReminderPreferences()
        return await reminderManager.enable(
            weekdays: selectedWeekdays,
            hour: storedHour,
            minute: storedMinute
        )
    }
}

private struct ReminderDay: Identifiable {
    let symbol: String
    let fullName: String
    let weekday: Int

    var id: Int { weekday }
}
