import SwiftUI
import Supabase
import UIKit
import UserNotifications

struct ClientDashboardView: View {
    @ObservedObject var store: ClientProgramStore
    @ObservedObject var notificationStore: NotificationInboxStore
    let account: SignedInAccount
    @ObservedObject var messagingStore: MessagingInboxStore
    @ObservedObject var dailyReadiness: DailyReadinessStore
    let openDailyCheckIn: (DailyCheckInEntry) -> Void
    let gymCheckIns: GymCheckInStore
    let openGymCheckIn: () -> Void
    @ObservedObject var activeWorkout: ActiveWorkoutSessionStore
    let approvedExercises: [ApprovedExercise]
    let openWorkouts: (HomeWorkoutDestination) -> Void
    let resumeWorkout: (ActiveWorkoutSession) -> Void
    var showsCommunityPreview = true
    var highlightsNotificationButton = false
    var onWeeklyCheckInCompleted: (String) -> Void = { _ in }
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(AppAppearancePreference.modeKey) private var appearanceMode = AppAppearancePreference.defaultMode.rawValue
    @State private var isShowingNotificationInbox = false

    var body: some View {
        dashboard
        .background(Color.fwbBackground.ignoresSafeArea())
        .navigationTitle("Home")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                let nextMode: AppAppearanceMode = colorScheme == .dark ? .light : .dark
                Button {
                    appearanceMode = nextMode.rawValue
                } label: {
                    Image(systemName: nextMode == .light ? "sun.max" : "moon")
                        .imageScale(.large)
                        .foregroundStyle(Color.fwbFocus)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .accessibilityLabel("Switch to \(nextMode.title.lowercased()) mode")
                .accessibilityIdentifier("home.toggleAppearance")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isShowingNotificationInbox = true
                } label: {
                    let badge = NotificationInboxBadge(unreadCount: notificationStore.unreadCount)
                    if highlightsNotificationButton {
                        badge
                            .foregroundStyle(Color.fwbLime)
                            .frame(width: 44, height: 44)
                            .background(Color.fwbSurfaceSoft, in: Circle())
                            .overlay { Circle().strokeBorder(Color.fwbLine) }
                            .contentShape(Circle())
                    } else {
                        badge
                    }
                }
                .accessibilityIdentifier("notifications.inbox")
            }
        }
        .navigationDestination(isPresented: $isShowingNotificationInbox) {
            NotificationInboxView(store: notificationStore, account: account,
                onWeeklyCheckInCompleted: onWeeklyCheckInCompleted)
        }
        .refreshable {
            async let programs: Void = store.reload()
            async let notifications: Void = notificationStore.reload()
            async let messages: Void = messagingStore.refresh()
            _ = await (programs, notifications, messages)
        }
    }

    private var dashboard: some View {
        let program = store.program
        let assignedWorkouts = store.personalTrainingPrograms(for: account.email).flatMap(\.workouts)
        return GeometryReader { viewport in
            let inset = FWBLayout.pagePadding
            let contentWidth = max(0, viewport.size.width - 2 * inset)
            let division = ClientDuoLayout.activeDivision(in: viewport)?.offsetBy(dx: -inset, dy: 0)
            let columns = ClientHomeColumns.fit(
                width: contentWidth,
                division: division,
                allowsColumns: !dynamicTypeSize.isAccessibilitySize
                    && (horizontalSizeClass == .regular || UIDevice.current.userInterfaceIdiom == .pad)
            )

            ScrollView {
                // Size Home from the scroll viewport, independently of the
                // previous column layout and its intrinsic width.
                VStack(alignment: .leading, spacing: 16) {
                    ClientGreeting(program: program)
                    ClientHomeWeekPlanner(
                        account: account,
                        clientEmail: account.email,
                        assignedWorkouts: assignedWorkouts,
                        approvedExercises: approvedExercises,
                        suggestedExercises: ExerciseLibrary.items.map(\.exercise) + (program?.workouts.flatMap(\.exercises) ?? []),
                        previewMode: store.isPreview,
                        activeSession: activeWorkout.session,
                        columns: columns,
                        gymCheckIns: gymCheckIns,
                        openGymCheckIn: openGymCheckIn,
                        openWorkouts: openWorkouts,
                        resumeWorkout: resumeWorkout
                    )
                    if showsCommunityPreview {
                        ClientHomeCommunityPreview(account: account, previewMode: store.isPreview)
                    }
                    programStatus
                }
                .frame(width: contentWidth, alignment: .leading)
                .padding(inset)
            }
            .observesClientTabDockScroll()
        }
        .navigationDestination(for: Workout.self) { workout in
            WorkoutLoggingView(workout: workout, clientEmail: account.email, previewMode: store.isPreview)
                .fwbInlinePageTitle(Text("Workout Log"))
        }
    }

    @ViewBuilder
    private var programStatus: some View {
        switch store.state {
        case .idle, .loading:
            if store.program == nil {
                ProgressView("Loading your training plan")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
        case .loaded:
            if store.program == nil {
                FWBEmptyState(icon: "calendar.badge.clock", title: "Your plan is on the way",
                    message: "Your active training program will appear here after your coach publishes it.")
            }
        case .failed(let message):
            Text(message)
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
            Button("Retry training plan") {
                Task { await store.reload() }
            }
            .buttonStyle(FWBSecondaryButtonStyle())
        }
    }
}

struct ClientHomeColumns: Equatable {
    let leadingWidth: CGFloat
    let gap: CGFloat
    let trailingWidth: CGFloat

    static func fit(width: CGFloat, division: CGRect?, allowsColumns: Bool) -> Self? {
        guard allowsColumns, width.isFinite, width >= 600 else { return nil }
        let spacing: CGFloat = 12
        var leadingWidth = ((width - spacing) * 0.42).rounded(.down)
        var trailingStart = leadingWidth + spacing

        if let division {
            guard division.height > division.width else { return nil }
            leadingWidth = min(leadingWidth, division.minX)
            trailingStart = max(leadingWidth + spacing, division.maxX)
        }

        let trailingWidth = width - trailingStart
        guard leadingWidth >= 210, trailingWidth >= 260 else { return nil }
        return Self(leadingWidth: leadingWidth, gap: trailingStart - leadingWidth, trailingWidth: trailingWidth)
    }
}

enum ClientWorkoutWeekStreak {
    static func count(workoutDays: Set<String>, today: Date, calendar: Calendar) -> Int {
        func key(_ date: Date) -> String {
            ReadinessCheckIn.localDateKey(for: date, calendar: calendar)
        }
        func hasWorkout(in week: Date) -> Bool {
            (0..<7).contains { offset in
                guard let day = calendar.date(byAdding: .day, value: offset, to: week) else { return false }
                return workoutDays.contains(key(day))
            }
        }
        let weekday = (calendar.component(.weekday, from: today) + 5) % 7
        var week = calendar.date(byAdding: .day, value: -weekday, to: calendar.startOfDay(for: today)) ?? today
        // The current week remains in progress until a workout is logged.
        if !hasWorkout(in: week) { week = calendar.date(byAdding: .weekOfYear, value: -1, to: week) ?? week }
        var count = 0
        while hasWorkout(in: week) {
            count += 1
            guard let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: week) else { break }
            week = previous
        }
        return count
    }
}

private struct ClientHomeActivityTotals: Decodable {
    let challengeStreak: Int
    let gymVisits: Int

    enum CodingKeys: String, CodingKey {
        case challengeStreak = "challenge_streak", gymVisits = "gym_visits"
    }
}

enum AtariMascotPose: Equatable {
    case greeting
    case celebrating
    case encouraging
    case resting
    case bellyUp
    case sitting
    case smallDumbbell

    static let allHomePoses: [AtariMascotPose] = [
        .greeting, .celebrating, .encouraging, .resting, .bellyUp, .sitting, .smallDumbbell
    ]

    var assetName: String {
        switch self {
        case .greeting: "AtariGreeting"
        case .celebrating: "AtariCelebrating"
        case .encouraging: "AtariWalking"
        case .resting: "AtariBellyDown"
        case .bellyUp: "AtariBellyUp"
        case .sitting: "AtariSitting"
        case .smallDumbbell: "AtariSmallDumbbell"
        }
    }
}

struct AtariMascotView: View {
    let pose: AtariMascotPose
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        Image(pose.assetName)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: width, height: height)
            .accessibilityHidden(true)
    }
}

enum HomeWorkoutDestination: Equatable {
    case routines, personalTraining(UUID), trainer
    case recommendedAssigned(UUID)
    case recommendedFocus(HomeWorkoutRecommendation.Focus, intensity: WorkoutGenerationIntensity?)

    static func forScheduledPlan(source: CalendarWorkoutPlan.Source, workoutID: UUID,
                                 eligibleAssignedIDs: Set<UUID>) -> Self? {
        switch source {
        case .assigned: return eligibleAssignedIDs.contains(workoutID) ? .personalTraining(workoutID) : nil
        case .generated: return .trainer
        case .history, .custom: return .routines
        }
    }
}

private struct ClientHomeWeekPlanner: View {
    let account: SignedInAccount
    let clientEmail: String
    let assignedWorkouts: [Workout]
    let approvedExercises: [ApprovedExercise]
    let suggestedExercises: [Exercise]
    let previewMode: Bool
    let activeSession: ActiveWorkoutSession?
    let openGymCheckIn: () -> Void
    let openWorkouts: (HomeWorkoutDestination) -> Void
    let resumeWorkout: (ActiveWorkoutSession) -> Void

    @StateObject private var history = WorkoutHistoryStore()
    @ObservedObject var gymCheckIns: GymCheckInStore
    @State private var pendingRepeatSession: WorkoutHistorySession?
    @State private var copyPlan: WorkoutHistoryCopyPlan?
    @State private var isShowingCopy = false
    @State private var entries: [CalendarWorkoutEntry] = []
    @State private var today = Calendar.current.startOfDay(for: Date())
    @State private var calendarMessage: String?
    @State private var activityTotals: ClientHomeActivityTotals?
    @State private var achievementSnapshot: AchievementSnapshot?
    @State private var selectedMetric = 0
    @State private var lastRefreshAt: Date?
    @State private var historyChanged = false
    @State private var recommendationCatalog: [String: ApprovedExercise] = [:]
    @StateObject private var homeHealth = AppleHealthHomeStore()
    @AppStorage private var usesHealthRecommendations: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.clientNavigationTabIsSelected) private var isSelected
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let columns: ClientHomeColumns?

    init(account: SignedInAccount, clientEmail: String, assignedWorkouts: [Workout],
         approvedExercises: [ApprovedExercise], suggestedExercises: [Exercise], previewMode: Bool,
         activeSession: ActiveWorkoutSession?, columns: ClientHomeColumns?,
         gymCheckIns: GymCheckInStore, openGymCheckIn: @escaping () -> Void,
         openWorkouts: @escaping (HomeWorkoutDestination) -> Void,
         resumeWorkout: @escaping (ActiveWorkoutSession) -> Void) {
        self.account = account
        self.clientEmail = clientEmail
        self.assignedWorkouts = assignedWorkouts
        self.approvedExercises = approvedExercises
        self.suggestedExercises = suggestedExercises
        self.previewMode = previewMode
        self.activeSession = activeSession
        self.columns = columns
        self.gymCheckIns = gymCheckIns
        self.openGymCheckIn = openGymCheckIn
        self.openWorkouts = openWorkouts
        self.resumeWorkout = resumeWorkout
        _usesHealthRecommendations = AppStorage(
            wrappedValue: false, "homeHealthRecommendations.\(account.id.uuidString.lowercased())"
        )
    }

    private var weekDates: [Date] {
        let calendar = Calendar.current
        let daysSinceMonday = (calendar.component(.weekday, from: today) + 5) % 7
        let monday = calendar.date(byAdding: .day, value: -daysSinceMonday, to: today) ?? today
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    private var loggedWorkouts: [WorkoutHistorySession] {
#if DEBUG
        if previewMode && ProcessInfo.processInfo.arguments.contains("--ui-audit") {
            return WorkoutHistoryAudit.sessions
        }
#endif
        return history.sessions
    }
    private var workoutDays: Set<String> {
        Set(loggedWorkouts.map(\.entryDate))
    }
    private var streak: Int {
        ClientWorkoutWeekStreak.count(workoutDays: workoutDays, today: today, calendar: .current)
    }
    private var lastWorkout: WorkoutHistorySession? {
#if DEBUG
        if previewMode && ProcessInfo.processInfo.arguments.contains("--ui-audit") {
            return WorkoutHistoryAudit.sessions.first
        }
#endif
        return history.sessions
            .filter { $0.records.contains { $0.completedAt != nil } }
            .max { left, right in
                if left.entryDate != right.entryDate { return left.entryDate < right.entryDate }
                return (left.records.compactMap(\.completedAt).max() ?? .distantPast)
                    < (right.records.compactMap(\.completedAt).max() ?? .distantPast)
            }
    }
    private var nextWorkout: (title: String, detail: String, destination: HomeWorkoutDestination)? {
        let assignedIDs = Set(assignedWorkouts.map(\.id))
        let upcoming = entries.filter { $0.date >= key(today) && $0.completedAt == nil }.sorted {
            $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date < $1.date
        }
        for entry in upcoming {
            guard let destination = HomeWorkoutDestination.forScheduledPlan(
                source: entry.plan.source, workoutID: entry.plan.sourceID, eligibleAssignedIDs: assignedIDs
            ) else { continue }
            let currentAssigned = assignedWorkouts.first { $0.id == entry.plan.sourceID }
            let title = currentAssigned?.title ?? entry.plan.displayTitle
            let day = dateFromKey(entry.date)?.formatted(.dateTime.weekday(.wide)) ?? "Ready when you are"
            return (title, day, destination)
        }

        let available = assignedWorkouts.filter { !$0.exercises.isEmpty }
        if let recommendation = HomeWorkoutRecommendation.make(
            history: loggedWorkouts, workouts: available, catalog: recommendationCatalog,
            inferPrimaryMuscle: ExerciseMuscleHighlight.inferredPrimaryMuscle(for:)
        ) {
            if let workout = recommendation.assignedWorkout {
                return (workout.title, "Based on your last strength workout", .recommendedAssigned(workout.id))
            }
            let focus = HomeWorkoutRecommendation.nextFocus(after: recommendation.trainedMuscles)
            let intensity = usesHealthRecommendations ? homeHealth.todaySnapshot?.suggestedIntensity : nil
            return (focus.title, "Based on your last strength workout",
                    .recommendedFocus(focus, intensity: intensity))
        }

        guard let first = available.first else { return nil }
        return (first.title, "Ready when you are", .personalTraining(first.id))
    }

    private func dateFromKey(_ value: String) -> Date? {
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
    private func recencyLabel(_ dateKey: String) -> String {
        let parts = dateKey.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return "Recent" }
        let days = max(0, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: date), to: today).day ?? 0)
        return days == 0 ? "Today" : days == 1 ? "1 day ago" : "\(days) days ago"
    }

    var body: some View {
        let layout = columns.map { AnyLayout(HStackLayout(alignment: .top, spacing: $0.gap)) }
            ?? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        return layout {
            weekOverview
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(width: columns?.leadingWidth, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 16) {
                workoutCard
                if !previewMode && homeHealth.isAvailable {
                    AppleHealthHomeCard(store: homeHealth, isEnabled: $usesHealthRecommendations)
                }
                if let achievementSnapshot {
                    homeWins(achievementSnapshot)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(width: columns?.trailingWidth, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onAppear { reloadCalendar() }
        .task {
            await refresh(force: true)
        }
        .task(id: approvedExercises) {
            let exercises = approvedExercises
            let index = await Task.detached(priority: .utility) {
                ExerciseNameIdentity.catalogEntriesByName(exercises)
            }.value
            guard !Task.isCancelled else { return }
            recommendationCatalog = index
        }
        .task(id: usesHealthRecommendations) {
            if usesHealthRecommendations && !previewMode { await homeHealth.start() }
            else { homeHealth.stop() }
        }
        .onDisappear { homeHealth.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await homeHealth.refresh() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            Task { await homeHealth.refresh() }
        }
        .confirmingRepeatWorkoutGym(session: $pendingRepeatSession, clientEmail: clientEmail, onConfirm: startRepeat)
        .navigationDestination(isPresented: $isShowingCopy) {
            if let copyPlan {
                WorkoutLoggingView(workout: copyPlan.workout, clientEmail: clientEmail,
                                   seedSession: copyPlan.session, confirmedRepeatGym: copyPlan.confirmedGym,
                                   previewMode: previewMode)
                    .id(copyPlan.workout.id)
            }
        }
        .onChange(of: isSelected) { _, selected in
            if selected {
                Task { await refresh() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: CalendarWorkoutStorage.didChange)) { _ in reloadCalendar() }
        .onReceive(NotificationCenter.default.publisher(for: .fwbForegroundRefresh)) { _ in
            historyChanged = true
            if isSelected {
                Task { await refresh(force: true) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbWorkoutHistoryDidChange)) { _ in
            historyChanged = true
            if isSelected { Task { await refresh(force: true) } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbGymCheckInDidChange)) { _ in
            if isSelected {
                Task { await loadActivityTotals() }
            }
        }
    }

    private var weekOverview: some View {
        let dates = weekDates
        let completedDays = workoutDays
        let gymDays = gymCheckIns.checkedDates
        let weekStreak = streak

        return VStack(alignment: .leading, spacing: 8) {
            weekHeading(dates)
            if history.hasCompleteHistory || previewMode || weekStreak > 0 {
                Label("\(weekStreak)-week streak", systemImage: "flame.fill")
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbGoldText)
                    .accessibilityIdentifier("home.weekPlanner.streak")
            }

            weekCalendar(dates, completedDays: completedDays, gymDays: gymDays)
                .accessibilityIdentifier("home.weekPlanner.days")
            if (history.hasCompleteHistory || previewMode), gymCheckIns.hasLoaded,
               !completedDays.contains(key(today)), !gymDays.contains(key(today)) {
                Text("Today · No activity logged")
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
            }
            weekActivity(dates: dates, gymDays: gymDays)

            gymCheckIn
                .frame(maxWidth: .infinity, alignment: .center)
            if let calendarMessage {
                Text(calendarMessage)
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
            }
        }
        .accessibilityIdentifier("home.weekPlanner")
    }

    private func weekHeading(_ dates: [Date]) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Text("Your week")
                .font(FWBFont.title2.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if let first = dates.first, let last = dates.last {
                Text(first..<last, format: .interval.month(.abbreviated).day())
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
            }
        }
    }

    @ViewBuilder
    private func weekCalendar(_ dates: [Date], completedDays: Set<String>, gymDays: Set<String>) -> some View {
        let days = ForEach(dates, id: \.self) { date in
            let dayKey = key(date)
            calendarDay(date, completed: completedDays.contains(dayKey), checkedIn: gymDays.contains(dayKey))
        }
        let grid = LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 4)], spacing: 4) { days }
        if dynamicTypeSize.isAccessibilitySize {
            grid
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 3) { days }
                grid
            }
        }
    }

    private func calendarDay(_ date: Date, completed: Bool, checkedIn: Bool) -> some View {
        let isToday = Calendar.current.isDate(date, inSameDayAs: today)
        return NavigationLink {
            ClientWorkoutCalendarView(
                clientEmail: clientEmail,
                assignedWorkouts: assignedWorkouts,
                suggestedExercises: suggestedExercises,
                previewMode: previewMode,
                selectedDate: date
            )
        } label: {
            VStack(spacing: 4) {
                Text(date.formatted(.dateTime.weekday(.abbreviated)))
                    .font(FWBFont.caption2)
                    .foregroundStyle(Color.fwbMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(date.formatted(.dateTime.day()))
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(isToday ? Color.fwbGoldText : Color.fwbWarmWhite)
                HStack(spacing: 3) {
                    Circle().fill(completed ? Color.fwbGoldText : .clear)
                    Circle().fill(checkedIn ? Color.fwbLime : .clear)
                }
                .frame(width: 13, height: 6)
            }
            .padding(.vertical, 5)
            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 60)
            .background(
                isToday ? Color.fwbBrandPrimary.opacity(0.20) : Color.fwbSurfaceSoft,
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay(alignment: .bottom) {
                if isToday {
                    Capsule().fill(Color.fwbGoldText).frame(width: 18, height: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(date.formatted(date: .complete, time: .omitted)), \(completed ? "workout logged" : "no workout logged"), \(checkedIn ? "gym checked in" : "no gym check-in")")
    }

    private func weekActivity(dates: [Date], gymDays: Set<String>) -> some View {
        let dayKeys = Set(dates.map(key))
        let workouts = loggedWorkouts.filter { dayKeys.contains($0.entryDate) }.count
        let checkIns = gymDays.intersection(dayKeys).count
        let workoutLabel = history.hasCompleteHistory || previewMode
            ? "\(workouts) \(workouts == 1 ? "workout" : "workouts")"
            : "Workout"
        let checkInLabel = gymCheckIns.hasLoaded
            ? "\(checkIns) \(checkIns == 1 ? "check-in" : "check-ins")"
            : "Gym check-in"
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 12))

        return layout {
            activityLabel(workoutLabel, color: .fwbGoldText)
            activityLabel(checkInLabel, color: .fwbLime)
        }
        .font(FWBFont.caption)
        .foregroundStyle(Color.fwbMuted)
        .accessibilityIdentifier("home.weekPlanner.activity")
    }

    private func activityLabel(_ title: String, color: Color) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: "circle.fill")
                .font(.system(size: 7))
                .foregroundStyle(color)
        }
    }

    private var workoutCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(activeSession == nil ? "NEXT WORKOUT" : "WORKOUT IN PROGRESS")
                .font(FWBFont.caption.weight(.bold))
                .tracking(1)
                .foregroundStyle(Color.fwbHeading)
                .accessibilityAddTraits(.isHeader)
            if let activeSession {
                resumeSection(activeSession)
            } else {
                nextWorkoutSection
            }
            if let lastWorkout {
                FWBRule()
                lastWorkoutSection(lastWorkout)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCardSurface()
        .accessibilityIdentifier("home.workoutCard")
    }

    private var nextWorkoutSection: some View {
        let recommendation = nextWorkout
        let (isSuggestedFocus, detailIcon) = switch recommendation?.destination {
        case .recommendedFocus: (true, "sparkles")
        case .recommendedAssigned: (false, "sparkles")
        default: (false, "calendar")
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text(recommendation?.title.fwbWorkoutDisplayTitle.fwbTitleCased ?? "Choose your next workout")
                .font(FWBFont.title2.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let recommendation {
                Label(recommendation.detail, systemImage: detailIcon)
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
            }
            Button {
                openWorkouts(recommendation?.destination ?? .routines)
            } label: {
                Label(isSuggestedFocus ? "Build workout" : "Start workout",
                      systemImage: isSuggestedFocus ? "sparkles" : "play")
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .accessibilityIdentifier("home.startNextWorkout")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("home.nextWorkout")
    }

    private func resumeSection(_ session: ActiveWorkoutSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(session.workout.title.fwbWorkoutDisplayTitle)
                .font(FWBFont.title2.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
                .accessibilityIdentifier("home.activeWorkoutTitle")
            Button {
                resumeWorkout(session)
            } label: {
                Label("Resume Workout", systemImage: "arrow.right")
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .accessibilityIdentifier("home.resumeWorkout")
            .accessibilityHint("Continues your unfinished workout")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func lastWorkoutSection(_ lastWorkout: WorkoutHistorySession) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            NavigationLink {
                WorkoutHistoryDetailView(session: lastWorkout, clientEmail: clientEmail,
                                         onCopy: repeatWorkout, previewMode: previewMode)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LAST WORKOUT")
                        .font(FWBFont.caption.weight(.bold))
                        .tracking(1)
                        .foregroundStyle(Color.fwbHeading)
                    Text(lastWorkout.workoutTitle.fwbWorkoutDisplayTitle.fwbTitleCased)
                        .font(FWBFont.subheadline.weight(.bold))
                        .foregroundStyle(Color.fwbWarmWhite)
                        .lineLimit(2)
                    Text([
                        recencyLabel(lastWorkout.entryDate),
                        lastWorkout.workoutDurationSeconds.flatMap { $0 > 0 ? "\(max(1, Int(($0 / 60).rounded()))) min" : nil },
                        "\(lastWorkout.totalSets) \(lastWorkout.totalSets == 1 ? "set" : "sets")"
                    ].compactMap { $0 }.joined(separator: " · "))
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.lastWorkout")
            Button { repeatWorkout(lastWorkout) } label: {
                Label("Repeat", systemImage: "arrow.counterclockwise")
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .disabled(activeSession != nil)
            .accessibilityIdentifier("home.repeatLastWorkout")
        }
    }

    private func repeatWorkout(_ session: WorkoutHistorySession) {
        if let activeSession {
            resumeWorkout(activeSession)
            return
        }
        pendingRepeatSession = session
    }

    private func startRepeat(_ plan: WorkoutHistoryCopyPlan) {
        if let activeSession {
            resumeWorkout(activeSession)
            return
        }
        copyPlan = plan
        isShowingCopy = true
    }

    private var gymCheckIn: some View {
        Group {
            if gymCheckIns.isCheckedInToday {
                gymCheckInLabel
            } else {
                Button(action: openGymCheckIn) {
                    gymCheckInLabel
                }
                .buttonStyle(.plain)
                .disabled(gymCheckIns.isSaving)
            }
        }
        .accessibilityIdentifier("home.gymCheckIn")
    }

    private var gymCheckInLabel: some View {
        Label(
            gymCheckIns.isCheckedInToday ? "Checked In At The Gym" : "Gym Check In",
            systemImage: gymCheckIns.isCheckedInToday ? "checkmark.circle.fill" : "location.circle"
        )
        .font(FWBFont.subheadline.weight(.semibold))
        .multilineTextAlignment(.center)
        .foregroundStyle(Color.fwbLime)
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(Color.fwbSurfaceSoft, in: Capsule())
        .contentShape(Capsule())
    }

    private func homeWins(_ snapshot: AchievementSnapshot) -> some View {
        let latestPR = snapshot.events.last { $0.kind == .pr }
        let latestBadgeEvent = snapshot.events.last { $0.kind == .badge }
        let latestBadge = snapshot.badges.first { $0.id == latestBadgeEvent?.badgeID }
        let earnedCount = snapshot.badges.filter(\.unlocked).count

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("YOUR WINS")
                    .font(FWBFont.caption.weight(.bold))
                    .tracking(1)
                    .foregroundStyle(Color.fwbHeading)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                NavigationLink {
                    if previewMode {
                        ScrollView {
                            ClientAchievementsSection(snapshot: snapshot)
                                .padding(FWBLayout.pagePadding)
                        }
                        .navigationTitle("Your badges")
                    } else {
                        ClientBadgesView(clientEmail: clientEmail, history: history)
                    }
                } label: {
                    Text("See all")
                        .font(FWBFont.caption.weight(.semibold))
                        .foregroundStyle(Color.fwbLime)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("See all achievements")
                .accessibilityIdentifier("home.allAchievements")
            }

            homeWinRow(
                label: "LATEST PR",
                title: latestPR?.title ?? "Your first personal record is ahead",
                detail: latestPR.map { "\($0.detail) · \(achievementDate($0.date))" }
            ) {
                Image(systemName: "trophy.fill")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbWorkoutAccent)
                    .frame(width: 32, height: 32)
            }
            .accessibilityIdentifier("home.latestPR")

            homeWinRow(
                label: "ACHIEVEMENTS · \(earnedCount) EARNED",
                title: latestBadge?.title ?? "Your first badge is ahead",
                detail: latestBadgeEvent.map { "Earned \(achievementDate($0.date))" }
            ) {
                if let latestBadge {
                    ClientAchievementArtwork(badgeID: latestBadge.id, size: 32)
                } else {
                    Image(systemName: "star.circle.fill")
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbWorkoutAccent)
                        .frame(width: 32, height: 32)
                }
            }
            .accessibilityIdentifier("home.latestAchievement")
        }
        .accessibilityIdentifier("home.wins")
    }

    private func homeWinRow<Icon: View>(label: String, title: String, detail: String?,
                                        @ViewBuilder icon: () -> Icon) -> some View {
        HStack(alignment: .top, spacing: 10) {
            icon()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(FWBFont.caption2.weight(.bold))
                    .foregroundStyle(Color.fwbHeading)
                Text(title)
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbWarmWhite)
                if let detail {
                    Text(detail)
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func achievementDate(_ dateKey: String) -> String {
        dateFromKey(dateKey)?.formatted(.dateTime.month(.abbreviated).day()) ?? dateKey
    }

    private func activityMetric(pose: AtariMascotPose, value: String, label: String, detail: String) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 6))

        return layout {
            AtariMascotView(pose: pose, width: dynamicTypeSize.isAccessibilitySize ? 58 : 62,
                            height: dynamicTypeSize.isAccessibilitySize ? 62 : 66)
            Text(value)
                .font(FWBFont.sized(dynamicTypeSize.isAccessibilitySize ? 25 : 30).weight(.heavy))
                .foregroundStyle(Color.fwbHeading)
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbHeading)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: dynamicTypeSize.isAccessibilitySize ? 176 : 94)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(label). \(detail)")
    }

    private func key(_ date: Date) -> String {
        ReadinessCheckIn.localDateKey(for: date, calendar: .current)
    }

    private func reloadCalendar() {
        today = Calendar.current.startOfDay(for: Date())
        guard !previewMode else { return }
        do {
            entries = try CalendarWorkoutStorage.load(clientEmail: clientEmail)
            calendarMessage = nil
        } catch {
            calendarMessage = "Your planned workouts could not be loaded. Open the planner to try again."
        }
    }

    private func refresh(force: Bool = false) async {
        today = Calendar.current.startOfDay(for: Date())
        if previewMode {
#if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--ui-audit") {
                achievementSnapshot = ClientAchievementEngine.evaluate(
                    records: loggedWorkouts.flatMap(\.records), today: AchievementDisplay.today
                )
            }
#endif
            return
        }
        if !force, !historyChanged, let lastRefreshAt,
           Date().timeIntervalSince(lastRefreshAt) < 60 { return }
        historyChanged = false
        lastRefreshAt = Date()
        async let totals: Void = loadActivityTotals()
        await history.reload(email: clientEmail)
        achievementSnapshot = history.hasCompleteHistory
            ? ClientAchievementEngine.evaluate(records: loggedWorkouts.flatMap(\.records), today: AchievementDisplay.today)
            : nil
        await totals
        calendarMessage = nil
        do { try await WorkoutCloudSync.shared.syncSchedule(email: clientEmail) }
        catch {
            reloadCalendar()
            calendarMessage = "Showing plans saved on this device. Cloud sync will retry later."
            return
        }
        reloadCalendar()
    }

    private func loadActivityTotals() async {
        let client = AppConfiguration.supabase
        guard client.auth.currentUser?.email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            == clientEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return }
        do {
            let rows: [ClientHomeActivityTotals] = try await client.rpc("client_home_activity_totals",
                params: ["p_local_day": key(Date())]).execute().value
            activityTotals = rows.first
        } catch {
            activityTotals = nil
        }
    }
}

private struct ClientGreeting: View {
    let program: ClientProgram?

    var body: some View {
        Text(program.map { "Welcome back, \($0.clientName)." } ?? "Welcome back.")
            .fwbPageTitleHighlight()
            .font(FWBFont.title.weight(.bold))
            .foregroundStyle(Color.fwbWarmWhite)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .accessibilityElement(children: .combine)
    }
}

private struct ProgramOverviewCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let program: ClientProgram

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 7) {
                Text("Program overview")
                    .font(FWBFont.caption.weight(.bold))
                    .foregroundStyle(Color.fwbMuted)
                Text(program.programTitle.fwbTitleCased)
                    .font(FWBFont.title3.weight(.bold))
                if !program.programSummary.isEmpty {
                    Text(program.programSummary)
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbMuted)
                }
            }

            if program.sessionCountTotal > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Training sessions", systemImage: "checkmark.circle")
                            .font(FWBFont.footnote.weight(.semibold))
                            .foregroundStyle(Color.fwbMuted)
                        Spacer()
                        Text("\(program.sessionCountUsed) / \(program.sessionCountTotal)")
                            .font(FWBFont.footnote.bold())
                    }

                    ProgressView(value: program.sessionProgress)
                        .tint(.fwbLime)
                }
            }

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 18) {
                    ProgramMetric(title: "Goal", value: program.fitnessGoal, icon: "target")
                    ProgramMetric(title: "Focus", value: program.focusTarget, icon: "scope")
                }
            } else {
                HStack(alignment: .top, spacing: 18) {
                    ProgramMetric(title: "Goal", value: program.fitnessGoal, icon: "target")
                    ProgramMetric(title: "Focus", value: program.focusTarget, icon: "scope")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
    }
}

private struct ProgramMetric: View {
    let title: String
    let value: String
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: icon)
                .font(FWBFont.footnote.bold())
                .foregroundStyle(Color.fwbLime)
            Text(value.isEmpty ? "Not set" : value)
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbWarmWhite.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CoachNoteSection: View {
    let program: ClientProgram
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                Text(program.coachNoteTitle.isEmpty ? "From Benjamin" : program.coachNoteTitle)
                    .font(FWBFont.headline)
                Text(program.coachNoteBody)
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        } label: {
            Label("Coach Notes", systemImage: "quote.bubble.fill")
                .font(FWBFont.subheadline.weight(.bold))
                .foregroundStyle(Color.fwbWorkoutAccent)
        }
        .tint(Color.fwbWorkoutAccent)
        .accessibilityIdentifier("workout.coachNotes")
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { FWBRule(color: Color.fwbLine.opacity(0.6)).allowsHitTesting(false) }
    }
}

enum PersonalTrainingAccess: Equatable {
    case available, appOnly, unverified

    static func forMembership(accountType: String, membership: String) -> Self {
        let type = accountType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let plan = membership.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if type == "beta_tester" || plan == "app_access_only" { return .appOnly }
        if plan == "personal_training" || plan == "online_training" { return .available }
        return .unverified
    }

    static func overall(_ entries: [Self], isLoaded: Bool) -> Self {
        guard isLoaded else { return .unverified }
        if entries.contains(.available) { return .available }
        if entries.contains(.appOnly) { return .appOnly }
        return .unverified
    }
}

enum PersonalTrainingPackBalance {
    static func remaining(accountType: String, membership: String, total: Int, used: Int, countsKnown: Bool) -> Int? {
        let plan = membership.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard PersonalTrainingAccess.forMembership(accountType: accountType, membership: plan) == .available,
              plan == "personal_training", countsKnown, total > 0, used >= 0 else { return nil }
        return total > used ? total - used : 0
    }
}

extension ClientProgramStore {
    func personalTrainingAccess(for email: String) -> PersonalTrainingAccess {
        PersonalTrainingAccess.overall(
            availablePrograms.filter { $0.clientEmail.caseInsensitiveCompare(email) == .orderedSame }
                .map { .forMembership(accountType: $0.accountType, membership: $0.membershipType) },
            isLoaded: state == .loaded
        )
    }

    func personalTrainingPrograms(for email: String) -> [ClientProgram] {
        guard personalTrainingAccess(for: email) == .available else { return [] }
        return availablePrograms.filter {
            $0.clientEmail.caseInsensitiveCompare(email) == .orderedSame
            && PersonalTrainingAccess.forMembership(accountType: $0.accountType, membership: $0.membershipType) == .available
        }
    }

    func currentPersonalTrainingPackBalance(for email: String) -> Int? {
        // The store loads active, non-archived own rows newest-first, independent of program selection.
        guard let current = personalTrainingPrograms(for: email).first(where: {
            $0.membershipType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "personal_training"
        }) else { return nil }
        return PersonalTrainingPackBalance.remaining(
            accountType: current.accountType, membership: current.membershipType,
            total: current.sessionCountTotal, used: current.sessionCountUsed, countsKnown: current.sessionPackageCountsKnown
        )
    }

}

struct WorkoutLibraryView: View {
    @Environment(\.clientFitnessGoalsPreference) private var fitnessGoals
    @Environment(\.clientFitnessGoalsStore) private var fitnessGoalsStore
    private enum Section: String, CaseIterable, Identifiable {
        case routines = "Routines"
        case trainer = "GRUNTR Trainer"
        var id: String { rawValue }
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var duoLayout = ClientDuoLayout()
    @Environment(\.openClientWorkout) private var openClientWorkout
    @State private var section: Section
    @State private var isLandscape = false
    @State private var programSelected = false
    @State private var showsTrainerProgram = false
    @State private var opensRequestedTrainerProgram: Bool
    @State private var isChoosingGenerator = false
    @State private var isGeneratingProgram = false
    @State private var newlySavedProgram: GeneratedWorkoutProgram?
    @StateObject private var exerciseLibraryStore: ExerciseLibraryStore
    @ObservedObject var store: ClientProgramStore
    let messagingStore: MessagingInboxStore?
    let clientEmail: String
    let resumeSession: ActiveWorkoutSession?
    private let observesTabDock: Bool

    init(
        store: ClientProgramStore,
        messagingStore: MessagingInboxStore? = nil,
        clientEmail: String,
        initiallySelected: Bool = false,
        homeDestination: HomeWorkoutDestination? = nil,
        resumeSession: ActiveWorkoutSession? = nil,
        exerciseLibraryStore: ExerciseLibraryStore? = nil,
        observesTabDock: Bool = false
    ) {
        self.store = store
        self.messagingStore = messagingStore
        self.clientEmail = clientEmail
        self.resumeSession = resumeSession
        self.observesTabDock = observesTabDock
        _exerciseLibraryStore = StateObject(wrappedValue: exerciseLibraryStore ?? ExerciseLibraryStore())
        let requestsTrainerProgram = switch homeDestination {
        case .personalTraining: true
        case nil: initiallySelected
        case .trainer, .routines, .recommendedAssigned, .recommendedFocus: false
        }
        _section = State(initialValue: homeDestination == .trainer ? .trainer : .routines)
        _opensRequestedTrainerProgram = State(initialValue: requestsTrainerProgram)
    }

    private var trainingAccess: PersonalTrainingAccess { store.personalTrainingAccess(for: clientEmail) }
    private var trainingPrograms: [ClientProgram] { store.personalTrainingPrograms(for: clientEmail) }
    private var stacksLibrarySections: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && !isLandscape
    }

    private var showsBothLibrarySections: Bool {
        stacksLibrarySections || duoLayout.showsColumns
    }

    private var suggestedExercises: [Exercise] {
        ExerciseLibrary.items.map(\.exercise) + (store.program?.workouts.flatMap(\.exercises) ?? [])
    }

    private static let customWorkout = Workout(
        id: UUID(uuidString: "2EAF699D-F7CC-4DA8-A060-E029292B40C2")!,
        title: "Custom Workout",
        focus: "Build your own",
        format: "custom",
        exercises: []
    )

    var body: some View {
        Group {
            switch store.state {
            case .loading where store.program != nil:
                libraryContent
            case .idle, .loading:
                VStack(spacing: 16) {
                    ResumeWorkoutCard()
                    FWBLoadingState(
                        title: "Preparing your workouts",
                        message: "Your plan and saved progress stay connected across \(FWBBrand.productName)."
                    )
                }.padding(16)
            case .loaded:
                libraryContent
            case .failed(let message):
                VStack(spacing: 16) {
                    ResumeWorkoutCard()
                    FWBErrorState(message: message) {
                        Task { await store.reload() }
                    }
                }.padding(16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.fwbBackground.ignoresSafeArea())
        .fwbInlinePageTitle(Text("Workouts"))
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if let messagingStore {
                    WorkoutMessagingToolbarLink(store: messagingStore)
                }
            }
        }
        .refreshable {
            await store.reload()
            await exerciseLibraryStore.reload()
        }
        .task { await exerciseLibraryStore.loadIfNeeded() }
        .onChange(of: clientEmail) { _, _ in
            section = .routines
            programSelected = false
            showsTrainerProgram = false
            opensRequestedTrainerProgram = false
            newlySavedProgram = nil
            isChoosingGenerator = false
            isGeneratingProgram = false
        }
        .onChange(of: trainingAccess, initial: true) { _, access in
            guard opensRequestedTrainerProgram else { return }
            if access == .available {
                openTrainerProgram(showSelectedProgram: true)
            } else if access == .appOnly {
                opensRequestedTrainerProgram = false
            }
        }
        .navigationDestination(isPresented: $showsTrainerProgram) {
            trainerProgramContent
        }
        .navigationDestination(isPresented: $isChoosingGenerator) {
            generateWorkoutChoices(suggestedExercises: suggestedExercises)
        }
        .navigationDestination(isPresented: $isGeneratingProgram) {
            WorkoutProgramGeneratorView(
                clientEmail: clientEmail,
                initialFitnessGoals: fitnessGoals,
                suggestedExercises: suggestedExercises,
                previewMode: store.isPreview,
                onSaved: { program in
                    section = .routines
                    newlySavedProgram = program
                    isGeneratingProgram = false
                    isChoosingGenerator = false
                }
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: WorkoutCloudSync.savedPlansDidChange)) { _ in
            guard let savedID = newlySavedProgram?.id,
                  let programs = try? GeneratedWorkoutProgramStore().load(clientEmail: clientEmail) else { return }
            newlySavedProgram = programs.first { $0.id == savedID }
        }
    }

    @ViewBuilder
    private var libraryContent: some View {
        ScrollViewReader { scrollProxy in
            duoLayout.measuring(ScrollView {
                // The library switches between quick starts and routine cards. Keep
                // those sections in a stable stack: lazy height estimation can loop
                // during that switch or when this retained screen becomes inactive.
                VStack(alignment: .leading, spacing: 10) {
                    if showsBothLibrarySections {
                        let layout = stacksLibrarySections
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
                            : AnyLayout(HStackLayout(alignment: .top, spacing: duoLayout.columnSpacing))
                        layout {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Routines")
                                    .font(FWBFont.title2.weight(.bold))
                                    .foregroundStyle(Color.fwbHeading)
                                    .accessibilityAddTraits(.isHeader)
                                routineShortcuts(suggestedExercises: suggestedExercises)
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .frame(width: stacksLibrarySections ? nil : duoLayout.leadingColumnWidth)
                            VStack(alignment: .leading, spacing: 10) {
                                Text("GRUNTR Trainer")
                                    .font(FWBFont.title2.weight(.bold))
                                    .foregroundStyle(Color.fwbHeading)
                                    .accessibilityAddTraits(.isHeader)
                                ResumeWorkoutCard(compact: true)
                                trainerOptions(suggestedExercises: suggestedExercises)
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    } else {
                        workoutSectionPicker
                        switch section {
                        case .routines:
                            routineShortcuts(suggestedExercises: suggestedExercises)
                        case .trainer:
                            ResumeWorkoutCard(compact: true)
                            trainerOptions(suggestedExercises: suggestedExercises)
                        }
                    }
                }
                .padding(FWBLayout.pagePadding)
            })
            .onGeometryChange(for: Bool.self) { geometry in
                geometry.size.width > geometry.size.height
            } action: { landscape in
                isLandscape = landscape
            }
            .observesClientTabDockScroll(isEnabled: observesTabDock)
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: newlySavedProgram?.id) { _, id in
                if id != nil { scrollProxy.scrollTo("workout.program.savedLocation", anchor: .top) }
            }
        }
    }

    private var workoutSectionPicker: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            ForEach(Section.allCases) { item in
                Button {
                    opensRequestedTrainerProgram = false
                    section = item
                } label: {
                    Text(item.rawValue)
                        .font(FWBFont.footnote.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(section == item ? Color.fwbBrandPrimaryInk : Color.fwbMuted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(section == item ? Color.fwbAccentFill : .clear, in: RoundedRectangle(cornerRadius: 11))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(section == item ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 15))
    }

    private func openTrainerProgram(showSelectedProgram: Bool) {
        guard trainingAccess == .available else { return }
        if showSelectedProgram { selectFirstTrainingProgramIfNeeded() }
        programSelected = showSelectedProgram
        opensRequestedTrainerProgram = false
        section = .trainer
        showsTrainerProgram = true
    }

    private func selectFirstTrainingProgramIfNeeded() {
        guard let first = trainingPrograms.first,
              !trainingPrograms.contains(where: { $0.id == store.program?.id }) else { return }
        store.selectProgram(first.id)
    }

    private var trainerProgramContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ResumeWorkoutCard(compact: true)
                if trainingAccess == .available {
                    personalTraining(suggestedExercises: suggestedExercises)
                } else {
                    Text("Trainer Program is unavailable.")
                        .foregroundStyle(Color.fwbMuted)
                }
            }
            .padding(FWBLayout.pagePadding)
        }
        .observesClientTabDockScroll(isEnabled: observesTabDock)
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.fwbBackground.ignoresSafeArea())
        .fwbInlinePageTitle(Text("Trainer Program"))
        .toolbar {
            if trainingAccess == .available { WorkoutMusicToolbarItem() }
        }
    }

    @ViewBuilder
    private func personalTraining(suggestedExercises: [Exercise]) -> some View {
        let selected = trainingPrograms.first { $0.id == store.program?.id }
        if programSelected, let selected {
            if trainingPrograms.count > 1 {
                Button {
                    programSelected = false
                } label: {
                    Label("All trainer programs", systemImage: "chevron.left")
                        .font(FWBFont.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.fwbLime)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(selected.programTitle)
                    .font(FWBFont.title2.weight(.bold))
                if !selected.coachNoteTitle.isEmpty || !selected.coachNoteBody.isEmpty {
                    CoachNoteSection(program: selected)
                }
            }
            trainerProgramShortcutLayout {
                ForEach(Array(selected.workouts.enumerated()), id: \.element.id) { index, workout in
                    NavigationLink {
                        WorkoutRoutineDetailView(
                            store: store, originalWorkout: workout, index: index, programID: selected.id,
                            clientEmail: clientEmail, suggestedExercises: suggestedExercises,
                            approvedExercises: exerciseLibraryStore.exercises
                        )
                    } label: {
                        WorkoutShortcutTile(
                            title: workout.title.fwbTitleCased,
                            description: "\(workout.exercises.count) \(workout.exercises.count == 1 ? "exercise" : "exercises")",
                            icon: "dumbbell"
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("workout.routine.\(index + 1)")
                }
            }
            WorkoutLayoutSaveStatus(store: store)
            HStack {
                NavigationLink("Copy previous") { WorkoutHistoryView(clientEmail: clientEmail, showsCloseButton: true) }
                Spacer()
                Button("Restore assigned exercises") {
                    Task { await store.restoreAssignedWorkoutExercises() }
                }
                .disabled(store.workoutLayoutSaveState == .saving)
            }
            .font(FWBFont.footnote.weight(.semibold))
            .foregroundStyle(Color.fwbLime)
            .frame(minHeight: 44)
        } else if trainingPrograms.isEmpty {
            WorkoutTrainingChoiceRow(
                title: "Trainer Program",
                description: "Your trainer will add your workouts here.",
                icon: "calendar",
                showsDisclosure: false
            )
        } else {
            trainerProgramShortcutLayout {
                ForEach(trainingPrograms) { program in
                    Button {
                        store.selectProgram(program.id)
                        programSelected = true
                    } label: {
                        WorkoutShortcutTile(
                            title: program.programTitle,
                            description: "\(program.workouts.count) \(program.workouts.count == 1 ? "workout" : "workouts")",
                            icon: "calendar"
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("workout.selectProgram.\(program.id)")
                }
            }
        }
    }

    private func workoutCalendar(suggestedExercises: [Exercise]) -> some View {
        NavigationLink {
            ClientWorkoutCalendarView(
                clientEmail: clientEmail,
                assignedWorkouts: trainingPrograms.flatMap(\.workouts),
                suggestedExercises: suggestedExercises,
                previewMode: store.isPreview
            )
        } label: {
            WorkoutShortcutTile(
                title: "Workout Calendar",
                description: "Plan sessions from your coach or saved workouts.",
                icon: "calendar.badge.plus"
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("workout.calendar")
    }

    @ViewBuilder
    private func workoutStartAction(suggestedExercises: [Exercise]) -> some View {
        if let resumeSession, let openClientWorkout {
            Button {
                openClientWorkout(.resume(resumeSession))
            } label: {
                WorkoutShortcutTile(title: "Resume Workout", icon: "play.fill", isPrimary: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("workout.resume")
        } else {
            quickWorkoutLink(suggestedExercises: suggestedExercises)
        }
    }

    private func routineShortcuts(suggestedExercises: [Exercise]) -> some View {
        VStack(spacing: 10) {
            if let program = newlySavedProgram {
                NavigationLink {
                    WorkoutProgramDetailView(program: program, clientEmail: clientEmail,
                                             suggestedExercises: suggestedExercises, previewMode: store.isPreview,
                                             initiallySaved: true)
                } label: {
                    WorkoutTrainingChoiceRow(title: "View Plan", description: "Saved to Planned Routines → Saved Plans.",
                                             icon: "checkmark.circle.fill")
                }
                .buttonStyle(.plain)
                .id("workout.program.savedLocation")
                .accessibilityIdentifier("workout.program.savedLocation")
            }
            workoutShortcutLayout {
                workoutStartAction(suggestedExercises: suggestedExercises)
                NavigationLink {
                    PlannedRoutinesView(clientEmail: clientEmail, suggestedExercises: suggestedExercises,
                                        exerciseLibrary: exerciseLibraryStore, previewMode: store.isPreview)
                } label: {
                    WorkoutShortcutTile(title: "Planned Routines", icon: "list.bullet.clipboard")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workout.planYourRoutine")
                NavigationLink {
                    ExploreTrainingRoutinesView(clientEmail: clientEmail, previewMode: store.isPreview,
                                                approvedExercises: exerciseLibraryStore.exercises)
                } label: {
                    WorkoutShortcutTile(title: "Explore Routines", icon: "square.grid.2x2")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workout.exploreRoutines")
                NavigationLink {
                    WorkoutHistoryView(clientEmail: clientEmail, showsCloseButton: true)
                } label: {
                    WorkoutShortcutTile(title: "Previous Workout", icon: "clock.arrow.circlepath")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workout.previousWorkout")
            }
            NavigationLink {
                HIITTimerView(clientEmail: clientEmail, previewMode: store.isPreview)
                    .id(clientEmail)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "timer")
                        .font(FWBFont.body.weight(.semibold))
                        .foregroundStyle(Color.fwbActionSurfaceIcon)
                        .frame(width: 34, height: 34)
                        .background(Color.fwbActionSurface, in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityHidden(true)
                    Text("HIIT Timer")
                        .font(FWBFont.subheadline.weight(.bold))
                        .foregroundStyle(Color.fwbLime)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(FWBFont.footnote.weight(.semibold))
                        .foregroundStyle(Color.fwbMuted)
                        .accessibilityHidden(true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .background(Color.fwbCard.opacity(0.65), in: RoundedRectangle(cornerRadius: 17))
                .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(Color.fwbLine, lineWidth: 1) }
                .contentShape(.rect(cornerRadius: 17))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("workout.hiitTimer")
        }
    }

    private var trainerProgramShortcutLayout: WorkoutShortcutLayout {
        WorkoutShortcutLayout(columns: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
    }

    private var workoutShortcutLayout: WorkoutShortcutLayout {
        var layout = trainerProgramShortcutLayout
        if stacksLibrarySections && !dynamicTypeSize.isAccessibilitySize {
            layout.minimumRowHeight = 120
        }
        return layout
    }

    private func quickWorkoutLink(suggestedExercises: [Exercise]) -> some View {
        NavigationLink {
            WorkoutLoggingView(
                workout: Self.customWorkout,
                clientEmail: clientEmail,
                suggestedExercises: suggestedExercises,
                previewMode: store.isPreview
            )
            .fwbInlinePageTitle(Text("Log Workout"))
        } label: {
            WorkoutShortcutTile(title: "Start Workout", icon: "plus", isPrimary: true)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("workout.quickStart.custom")
    }

    private func trainerOptions(suggestedExercises: [Exercise]) -> some View {
        VStack(spacing: 10) {
            Button {
                isChoosingGenerator = true
            } label: {
                WorkoutShortcutTile(
                    title: "Start with GRUNTR Trainer",
                    description: "Build a weekly plan or create a workout for today.",
                    icon: "sparkles",
                    isPrimary: true
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("workout.quickStart.generateChoices")
            workoutShortcutLayout {
                trainerProgramLink
                workoutCalendar(suggestedExercises: suggestedExercises)
            }
        }
    }

    private var trainerProgramLink: some View {
        let available = trainingAccess == .available
        let description = switch trainingAccess {
        case .available: "Open workouts assigned by your coach."
        case .appOnly: "Requires a coaching membership."
        case .unverified: "Coaching access hasn’t been verified."
        }
        return Button {
            openTrainerProgram(showSelectedProgram: trainingPrograms.count == 1)
        } label: {
            WorkoutShortcutTile(title: "Trainer Program", description: description,
                                icon: available ? "list.clipboard" : "lock")
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .accessibilityIdentifier("workout.trainer.program")
    }

    private func generateWorkoutChoices(suggestedExercises: [Exercise]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Choose What To Generate")
                    .font(FWBFont.title3.weight(.bold))
                    .foregroundStyle(Color.fwbHeading)

                Button {
                    isGeneratingProgram = true
                } label: {
                    WorkoutTrainingChoiceRow(
                        title: "Generate Workout Plan",
                        description: "Build a weekly program around your schedule, goals, focus, and equipment.",
                        icon: "calendar.badge.plus"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workout.quickStart.program")

                NavigationLink {
                    #if DEBUG
                    if store.isPreview {
                        WorkoutGeneratorView(previewLibrary: WorkoutGeneratorAuditRootView.library, clientEmail: clientEmail)
                    } else {
                        WorkoutGeneratorView(clientEmail: clientEmail, suggestedExercises: suggestedExercises,
                                             initialPreferences: fitnessGoals?.generatorPreferences ?? .init())
                    }
                    #else
                    WorkoutGeneratorView(clientEmail: clientEmail, suggestedExercises: suggestedExercises,
                                             initialPreferences: fitnessGoals?.generatorPreferences ?? .init())
                    #endif
                } label: {
                    WorkoutTrainingChoiceRow(
                        title: "Generate Today’s Workout",
                        description: "Create one session for your focus, time, and equipment.",
                        icon: "sparkles"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workout.quickStart.generate")

                if fitnessGoalsStore != nil && !store.isPreview {
                    NavigationLink {
                        ClientFitnessGoalsDestination()
                    } label: {
                        Label("Fitness goals", systemImage: "target")
                            .frame(minHeight: 44)
                    }
                }
            }
            .padding(FWBLayout.pagePadding)
        }
        .observesClientTabDockScroll()
        .background(Color.fwbBackground.ignoresSafeArea())
        .fwbInlinePageTitle(Text("GRUNTR Trainer"))
        .toolbar { WorkoutMusicToolbarItem() }
    }
}

private struct WorkoutShortcutLayout: Layout {
    let columns: Int
    var minimumRowHeight: CGFloat = 0
    private let spacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width: CGFloat
        if let proposedWidth = proposal.width, proposedWidth.isFinite {
            width = proposedWidth
        } else {
            let idealTileWidth = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
            width = idealTileWidth * CGFloat(columns) + spacing * CGFloat(columns - 1)
        }
        let heights = rowHeights(in: subviews, tileWidth: tileWidth(for: width))
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = tileWidth(for: bounds.width)
        let heights = rowHeights(in: subviews, tileWidth: width)
        var top = bounds.minY
        for (row, height) in heights.enumerated() {
            let first = row * columns
            for index in first..<min(first + columns, subviews.count) {
                let left = bounds.minX + CGFloat(index - first) * (width + spacing)
                subviews[index].place(at: CGPoint(x: left, y: top), anchor: .topLeading,
                                      proposal: ProposedViewSize(width: width, height: height))
            }
            top += height + spacing
        }
    }

    private func tileWidth(for availableWidth: CGFloat) -> CGFloat {
        max(0, (availableWidth - spacing * CGFloat(columns - 1)) / CGFloat(columns))
    }

    private func rowHeights(in subviews: Subviews, tileWidth: CGFloat) -> [CGFloat] {
        let proposal = ProposedViewSize(width: tileWidth, height: nil)
        return stride(from: 0, to: subviews.count, by: columns).map { first in
            let height = (first..<min(first + columns, subviews.count))
                .map { subviews[$0].sizeThatFits(proposal).height }.max() ?? 0
            return max(minimumRowHeight, height)
        }
    }
}

private struct WorkoutShortcutTile: View {
    let title: String
    var description: String?
    let icon: String
    var isPrimary = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isPrimary ? Color.fwbBrandPrimaryInk : Color.fwbActionSurfaceIcon)
                .frame(width: 32, height: 32)
                .background(isPrimary ? Color.fwbAccentFill : Color.fwbActionSurface,
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .accessibilityHidden(true)

            VStack(spacing: 3) {
                Text(title)
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                if let description {
                    Text(description)
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 94, maxHeight: .infinity)
        .background(Color.fwbCard.opacity(0.65), in: shape)
        .overlay { shape.strokeBorder(Color.fwbLine, lineWidth: 1) }
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }
}

private struct WorkoutMessagingToolbarLink: View {
    @ObservedObject var store: MessagingInboxStore

    var body: some View {
        NavigationLink {
            MessageConversationView(store: store.conversation())
        } label: {
            WorkoutMessageBadge(unreadCount: store.unreadCount)
        }
        .accessibilityIdentifier("workout.messages")
    }
}

private struct WorkoutMessageBadge: View {
    let unreadCount: Int

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: unreadCount > 0 ? "message.fill" : "message")
                .font(FWBFont.body.weight(.bold))
                .foregroundStyle(Color.fwbLime)
                .frame(width: 38, height: 38)

            if unreadCount > 0 {
                Text(unreadCount > 99 ? "99+" : String(unreadCount))
                    .font(FWBFont.sized(9).weight(.black))
                    .foregroundStyle(Color.fwbBrandPrimaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(minWidth: 17, minHeight: 17)
                    .padding(.horizontal, unreadCount > 9 ? 2 : 0)
                    .background(Color.fwbAccentFill, in: Capsule())
                    .overlay { Capsule().stroke(Color.fwbBackground, lineWidth: 2) }
                    .offset(x: 5, y: -3)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(
            unreadCount == 0
                ? "Messages, no unread messages"
                : "Messages, \(unreadCount) unread"
        )
    }
}

struct WorkoutTrainingChoiceRow: View {
    let title: String
    var description: String? = nil
    let icon: String
    var showsDisclosure = true
    @ScaledMetric(relativeTo: .headline) private var iconSize = 36.0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FWBLayout.cardRadius, style: .continuous)

        choiceContent
            .background(Color.fwbCard.opacity(0.5), in: shape)
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.fwbLine, lineWidth: 1) }
            .contentShape(shape)
            .accessibilityElement(children: .combine)
    }

    private var choiceContent: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: min(iconSize * 0.48, 27), weight: .semibold))
                .foregroundStyle(Color.fwbWorkoutAccent)
                .frame(width: min(iconSize, 54), height: min(iconSize, 54))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbHeading)
                if let description {
                    Text(description)
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)

            if showsDisclosure {
                Image(systemName: "chevron.right")
                    .font(FWBFont.caption.weight(.semibold))
                    .foregroundStyle(Color.fwbLime)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}

private enum ExploreTrainingRoutineCategory: String, CaseIterable {
    case benjamin
    case trainingPrograms = "training-programs"
    case sportsTraining = "sports-training"
    case targeted
    case atHome = "at-home"

    var title: String {
        switch self {
        case .benjamin: "Benjamin’s Routine"
        case .trainingPrograms: "Training Programs"
        case .sportsTraining: "Sports Training"
        case .targeted: "Targeted Routines"
        case .atHome: "At-Home Routines"
        }
    }

    var description: String {
        switch self {
        case .benjamin: "Intermediate and advanced sessions"
        case .trainingPrograms: "Browse by level, goal, and equipment"
        case .sportsTraining: "Warm-up, mobility, and strength by sport"
        case .targeted: "Focus on arms, shoulders, abs, or glutes"
        case .atHome: "Bodyweight and dumbbell workouts"
        }
    }

    var icon: String {
        switch self {
        case .benjamin: "person.fill"
        case .trainingPrograms: "list.bullet.clipboard"
        case .sportsTraining: "sportscourt"
        case .targeted: "target"
        case .atHome: "house"
        }
    }

    var coverSlug: String {
        switch self {
        case .benjamin: "benjamin-full-body"
        case .trainingPrograms: "upper-lower"
        case .sportsTraining: "power-hypertrophy"
        case .targeted: "abs-core"
        case .atHome: "full-body"
        }
    }
}

private struct ExploreTrainingRoutinesView: View {
    let clientEmail: String
    let previewMode: Bool
    let approvedExercises: [ApprovedExercise]

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(ExploreTrainingRoutineCategory.allCases, id: \.self) { category in
                    NavigationLink {
                        ExploreTrainingCategoryView(
                            category: category, clientEmail: clientEmail,
                            previewMode: previewMode, approvedExercises: approvedExercises
                        )
                    } label: {
                        WorkoutTrainingChoiceRow(title: category.title, description: category.description, icon: category.icon)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("explore.category.\(category.rawValue)")
                }
            }
            .padding(FWBLayout.pagePadding)
        }
        .observesClientTabDockScroll()
        .background(Color.fwbBackground.ignoresSafeArea())
        .fwbInlinePageTitle(Text("Explore Routines"))
    }
}

private struct ExploreTrainingCategoryView: View {
    let category: ExploreTrainingRoutineCategory
    let clientEmail: String
    let previewMode: Bool
    let approvedExercises: [ApprovedExercise]

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var level: String?
    @State private var goal: String?
    @State private var equipment: String?

    private var matchingPrograms: [ExploreRoutineProgram] {
        ExploreRoutinePrograms.programs.filter { program in
            (level == nil || program.level == level) && (goal == nil || program.goal == goal)
                && (equipment == nil || program.equipment == equipment)
        }
    }

    private var coverColumns: [GridItem] {
        dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible(), alignment: .top)]
            : [GridItem(.adaptive(minimum: 140, maximum: 248), spacing: 12, alignment: .top)]
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ExploreRoutineCover(slug: category.coverSlug)
                    .clipShape(RoundedRectangle(cornerRadius: FWBLayout.cardRadius))

                switch category {
                case .benjamin:
                    coveredWorkoutSection("Intermediate", routines: ExploreTrainingCatalog.benjaminIntermediate)
                    coveredWorkoutSection("Advanced", routines: ExploreTrainingCatalog.benjaminAdvanced)
                case .trainingPrograms:
                    trainingProgramsSection
                case .sportsTraining:
                    LazyVGrid(columns: coverColumns, alignment: .leading, spacing: 12) {
                        ForEach(ExploreRoutinePrograms.sportPrograms) { program in
                            programLink(program, sportIcon: sportIcon(for: program.id))
                                .accessibilityIdentifier("explore.\(program.id)")
                        }
                    }
                case .targeted:
                    coveredWorkoutGrid(ExploreTrainingCatalog.targeted)
                case .atHome:
                    coveredWorkoutGrid(ExploreTrainingCatalog.atHomeCoveredRoutines)
                }
            }
            .padding(FWBLayout.pagePadding)
        }
        .observesClientTabDockScroll()
        .background(Color.fwbBackground.ignoresSafeArea())
        .fwbInlinePageTitle(Text(category.title))
    }

    @ViewBuilder
    private var trainingProgramsSection: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                filterMenu("Level", options: ["Beginner", "Intermediate", "Advanced"], selection: $level)
                filterMenu("Goal", options: Set(ExploreRoutinePrograms.programs.map(\.goal)).sorted(), selection: $goal)
                filterMenu("Equipment", options: Set(ExploreRoutinePrograms.programs.map(\.equipment)).sorted(), selection: $equipment)
            }
        }
        .scrollIndicators(.hidden)

        let programs = matchingPrograms
        if programs.isEmpty {
            Text("No programs match these filters.").foregroundStyle(Color.fwbMuted)
            Button("Clear filters") {
                level = nil
                goal = nil
                equipment = nil
            }
            .buttonStyle(FWBSecondaryButtonStyle())
        } else {
            LazyVGrid(columns: coverColumns, alignment: .leading, spacing: 12) {
                ForEach(programs) { program in
                    programLink(program)
                }
            }
        }
    }

    private func sportIcon(for id: String) -> String {
        switch id {
        case "sport-pickleball": "figure.pickleball"
        case "sport-tennis": "tennisball.fill"
        case "sport-basketball": "basketball.fill"
        case "sport-volleyball": "volleyball.fill"
        case "sport-swimming": "figure.pool.swim"
        case "sport-running": "figure.run"
        default: "sportscourt"
        }
    }

    private func programLink(_ program: ExploreRoutineProgram, sportIcon: String? = nil) -> some View {
        let slug = programCoverSlug(for: program.id)
        return NavigationLink {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if sportIcon == nil {
                        ExploreRoutineCover(slug: slug)
                            .clipShape(RoundedRectangle(cornerRadius: FWBLayout.cardRadius))
                    }
                    Text(program.detail).foregroundStyle(Color.fwbMuted)
                    ForEach(program.routines) { workout in
                        routineLink(workout, showsFocus: sportIcon != nil)
                    }
                }
                .padding(FWBLayout.pagePadding)
            }
            .observesClientTabDockScroll()
            .background(Color.fwbBackground.ignoresSafeArea())
            .fwbInlinePageTitle(Text(program.title))
        } label: {
            ExploreRoutineCoverTile(
                title: program.title,
                detail: sportIcon == nil ? "\(program.routines.count) routines" : program.goal,
                coverSlug: slug,
                showsCover: sportIcon == nil,
                icon: sportIcon ?? "dumbbell"
            )
        }
        .buttonStyle(.plain)
    }

    private func programCoverSlug(for id: String) -> String? {
        if id.hasSuffix("-5x5") { return "five-by-five" }
        if id.hasPrefix("power-hypertrophy-") { return "power-hypertrophy" }
        return ["full-body", "upper-lower", "push-pull-legs"].first { id.contains("-\($0)-") }
    }

    private func coveredWorkoutSection(_ title: String, routines: [ExploreTrainingCatalog.CoveredWorkout]) -> some View {
        Section {
            coveredWorkoutGrid(routines)
        } header: {
            Text(title).font(FWBFont.headline).accessibilityAddTraits(.isHeader)
        }
    }

    private func coveredWorkoutGrid(_ routines: [ExploreTrainingCatalog.CoveredWorkout]) -> some View {
        LazyVGrid(columns: coverColumns, alignment: .leading, spacing: 12) {
            ForEach(routines) { routine in
                routineLink(routine.workout, coverSlug: routine.coverSlug)
            }
        }
    }

    private func filterMenu(_ title: String, options: [String], selection: Binding<String?>) -> some View {
        Menu {
            Button("Any \(title.lowercased())") { selection.wrappedValue = nil }
            ForEach(options, id: \.self) { option in
                Button {
                    selection.wrappedValue = option
                } label: {
                    if selection.wrappedValue == option { Label(option, systemImage: "checkmark") }
                    else { Text(option) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(selection.wrappedValue ?? title)
                Image(systemName: "chevron.down").font(FWBFont.caption2)
            }
            .font(FWBFont.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .foregroundStyle(selection.wrappedValue == nil ? Color.fwbWarmWhite : Color.fwbLime)
            .background(Color.fwbSurface, in: Capsule())
        }
        .accessibilityLabel("\(title), \(selection.wrappedValue ?? "any")")
        .accessibilityIdentifier("explore.filter.\(title.lowercased())")
    }

    private func routineLink(_ workout: Workout, coverSlug: String? = nil, showsFocus: Bool = false) -> some View {
        NavigationLink {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let coverSlug {
                        ExploreRoutineCover(slug: coverSlug)
                            .clipShape(RoundedRectangle(cornerRadius: FWBLayout.cardRadius))
                    }
                    if showsFocus {
                        Text(workout.focus).font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
                    }
                    ForEach(workout.exercises) { exercise in
                        VStack(alignment: .leading, spacing: showsFocus ? 6 : 14) {
                            WorkoutExercisePreviewCard(exercise: exercise, approvedExercises: approvedExercises, showsCard: false)
                            if showsFocus, let cue = exercise.instructions.first {
                                Text(cue).font(FWBFont.caption).foregroundStyle(Color.fwbMuted)
                            }
                            Divider().overlay(Color.fwbLine.opacity(0.6))
                        }
                    }
                    NavigationLink {
                        WorkoutLoggingView(
                            workout: workout,
                            clientEmail: clientEmail,
                            suggestedExercises: ExerciseLibrary.items.map(\.exercise),
                            previewMode: previewMode,
                            isGeneratedWorkout: workout.format != "mobility",
                            generatedWarmUpCount: 0
                        ) {
                            EmptyView()
                        }
                        .fwbInlinePageTitle(Text("Log Workout"))
                    } label: {
                        Label("Start workout", systemImage: "arrow.right")
                    }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .accessibilityIdentifier("explore.startRoutine")
                }
                .padding(FWBLayout.pagePadding)
            }
            .observesClientTabDockScroll()
            .background(Color.fwbBackground.ignoresSafeArea())
            .fwbInlinePageTitle(Text(workout.title))
        } label: {
            ExploreRoutineCoverTile(
                title: workout.title, detail: workout.focus, coverSlug: coverSlug, showsCover: coverSlug != nil
            )
        }
        .buttonStyle(.plain)
    }
}

private struct ExploreRoutineCoverTile: View {
    let title: String
    let detail: String
    let coverSlug: String?
    var showsCover = true
    var icon = "dumbbell"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsCover {
                ExploreRoutineCover(slug: coverSlug)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            HStack(alignment: .center, spacing: 8) {
                if !showsCover {
                    Image(systemName: icon)
                        .font(FWBFont.headline)
                        .foregroundStyle(Color.fwbLime)
                        .frame(width: 36)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(FWBFont.subheadline.weight(.bold))
                        .foregroundStyle(Color.fwbHeading)
                    Text(detail)
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "arrow.right")
                    .font(FWBFont.caption.weight(.semibold))
                    .foregroundStyle(Color.fwbLime)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            Divider().overlay(Color.fwbLine.opacity(0.6))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct ExploreRoutineCover: View {
    let slug: String?

    private static let muscleImages = [
        "full-body": "full_body",
        "upper-lower": "full_body--core--quads--shoulders",
        "push-pull-legs": "full_body--back--glutes--quads--shoulders",
        "five-by-five": "full_body--forearms--glutes--hamstrings--quads",
        "power-hypertrophy": "full_body--calves--glutes--quads--shoulders",
        "benjamin-full-body": "full_body--chest--core--glutes--quads",
        "benjamin-chest-triceps": "triceps--chest",
        "benjamin-back-biceps": "back--biceps--lats",
        "benjamin-push-day": "chest--shoulders--triceps",
        "benjamin-pull-day": "back--biceps--rear_delts",
        "benjamin-glutes": "glutes",
        "benjamin-lower-body": "quads--glutes--hamstrings",
        "arms-day": "biceps--triceps",
        "shoulders-arms": "shoulders--biceps--triceps",
        "abs-core": "core",
        "abs-butt": "core--glutes"
    ]

    private var artwork: UIImage? {
        guard let slug else { return nil }
        return UIImage(named: "RoutineDrawing-\(slug)")
            ?? Self.muscleImages[slug].flatMap { UIImage(named: "Muscle-\($0)") }
    }

    var body: some View {
        Color.fwbInkDeep
            .aspectRatio(3.0 / 2.0, contentMode: .fit)
            .overlay {
                if let artwork {
                    Image(uiImage: artwork).resizable().scaledToFit()
                } else {
                    Image(systemName: "dumbbell.fill")
                        .font(FWBFont.title2.weight(.semibold))
                        .foregroundStyle(Color.fwbAccentFill)
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }
}

enum ExploreTrainingCatalog {
    private typealias SetTarget = (name: String, sets: Int, reps: String)
    private typealias Session = (id: String, title: String, focus: String, targets: [SetTarget])

    struct CoveredWorkout: Identifiable {
        let workout: Workout
        let coverSlug: String
        var id: UUID { workout.id }
    }

    // Reusable movement sequences inspired by Benjamin’s completed workouts.
    private static let benjaminSessions: [Session] = [
        ("full-body", "Full Body Day", "Legs, chest and back", [
            ("Hip Thrust Machine", 3, "8-12"), ("Linear Hack Squat", 3, "8-12"),
            ("One Dumbbell Bulgarian Split Squat", 3, "8-12"), ("Machine Chest Press", 3, "8-12"), ("Lat Pulldown", 3, "8-12")
        ]),
        ("chest-triceps", "Chest & Triceps", "Presses, flyes and triceps", [
            ("Incline Dumbbell Press", 3, "8-12"), ("Machine Chest Press", 3, "8-12"),
            ("Decline Cable Fly", 2, "12-15"), ("Overhead Dumbbell Triceps Extension", 2, "10-15"), ("Cable Triceps Pushdown", 2, "10-15")
        ]),
        ("back-biceps", "Back & Biceps", "Pulldowns, rows and curls", [
            ("Lat Pulldown", 3, "8-12"), ("Chest-Supported Dumbbell Row", 3, "8-12"),
            ("T-Bar Row", 3, "8-12"), ("Preacher Curl", 2, "10-15"), ("Incline Dumbbell Curl", 2, "10-15")
        ]),
        ("push-day", "Push Day", "Chest, shoulders and triceps", [
            ("Dumbbell Bench Press", 3, "8-12"), ("Seated Dumbbell Shoulder Press", 3, "8-12"),
            ("Cable Lateral Raise", 3, "12-15"), ("Cable Chest Fly", 3, "12-15"), ("Rope Triceps Pressdown", 3, "10-15")
        ]),
        ("pull-day", "Pull Day", "Lats, upper back and rear delts", [
            ("Neutral-Grip Lat Pulldown", 3, "8-12"), ("Seated Cable Row", 3, "8-12"),
            ("Straight-Arm Cable Pulldown", 3, "10-15"), ("Cable Reverse Fly", 3, "12-15"), ("Face Pull", 2, "12-15")
        ]),
        ("glutes", "Glute Focus", "Thrusts, abduction and hip extension", [
            ("Hip Thrust Machine", 4, "8-12"), ("Hip Abduction Machine", 3, "12-15"),
            ("Cable Glute Kickback", 3, "12-15"), ("Back Extension (Glute Focus) Machine", 3, "10-15")
        ]),
        ("lower-body", "Lower Body", "Quads, hamstrings and glutes", [
            ("Leg Extension", 3, "10-15"), ("Belt Squat", 3, "8-12"),
            ("Dumbbell Reverse Lunge", 3, "8-12"), ("Single Leg Dumbbell RDL", 3, "8-12"), ("Seated Leg Curl", 3, "10-15")
        ])
    ]

    private static let targetedSessions: [Session] = [
        ("arms-day", "Arms Day", "Biceps and triceps", [
            ("Barbell Curl", 3, "8-12"), ("Incline Dumbbell Curl", 3, "10-15"),
            ("Cable Triceps Pushdown", 3, "10-15"), ("Overhead Dumbbell Triceps Extension", 3, "10-15")
        ]),
        ("shoulders-arms", "Shoulders & Arms", "Delts, biceps and triceps", [
            ("Seated Dumbbell Shoulder Press", 3, "8-12"), ("Cable Lateral Raise", 3, "12-15"),
            ("Cable Reverse Fly", 2, "12-15"), ("Preacher Curl", 3, "10-15"), ("Rope Triceps Pressdown", 3, "10-15")
        ]),
        ("abs-core", "Abs & Core", "Trunk flexion and rotation", [
            ("Cable Crunch", 3, "10-15"), ("Cable Woodchop", 3, "10-15"),
            ("Lying Leg Raise", 3, "10-15"), ("Reverse Crunch", 2, "12-15")
        ]),
        ("abs-butt", "Abs & Butt", "Glutes and abs", [
            ("Hip Thrust Machine", 3, "8-12"), ("Cable Glute Kickback", 3, "12-15"),
            ("Hip Abduction Machine", 3, "12-15"), ("Cable Crunch", 3, "10-15"), ("Hanging Leg Raise", 2, "10-15")
        ])
    ]

    static let benjaminIntermediate = benjaminSessions.map { coveredWorkout($0, coverSlug: "benjamin-\($0.id)") }
    static let benjaminAdvanced = benjaminSessions.map { coveredWorkout($0, coverSlug: "benjamin-\($0.id)", advanced: true) }
    static let targeted = targetedSessions.map { coveredWorkout($0, coverSlug: $0.id) }

    private static func coveredWorkout(_ session: Session, coverSlug: String, advanced: Bool = false) -> CoveredWorkout {
        let codes = ["A", "B", "C", "D", "E"]
        let exercises = session.targets.enumerated().map { index, target in
            let sets = advanced && index < 2 ? min(target.sets + 1, 4) : target.sets
            let reps = advanced && index == 0 && session.id != "lower-body" ? "6-8" : target.reps
            return Exercise(code: codes[index], name: target.name, prescription: "\(reps) reps x \(sets) sets")
        }
        let template = "\(coverSlug)\(advanced ? "-advanced" : "")"
        let workout = Workout(id: ContinuitySync.stableUUID(namespace: "fwb-explore-routine-v1", name: template),
                              title: session.title, focus: session.focus, format: "single", exercises: exercises)
        return CoveredWorkout(workout: workout, coverSlug: coverSlug)
    }

    static let atHomeCoveredRoutines: [CoveredWorkout] = [
        atHome("foundations", coverSlug: "full-body", title: "Full Body Foundations", detail: "Beginner · Bodyweight", rest: 60, movements: [
            ("Bodyweight Squat", 2, "8-12 reps"), ("Push-Up", 2, "5-8 reps"),
            ("Glute Bridge", 2, "10-12 reps"), ("Dead Bug", 2, "6-8 reps each side")
        ]),
        atHome("lower-core", coverSlug: "abs-butt", title: "Lower Body & Core", detail: "Intermediate · Bodyweight", rest: 60, movements: [
            ("Reverse Lunge", 3, "8-10 reps each side"), ("Single-Leg Glute Bridge", 3, "8-12 reps each side"),
            ("Bodyweight Squat", 3, "12-15 reps"), ("Dead Bug", 3, "8-10 reps each side"),
            ("Side Plank", 2, "20-30 sec/side")
        ]),
        atHome("upper-strength", coverSlug: "benjamin-push-day", title: "Upper Body Strength", detail: "Intermediate · Dumbbells", rest: 75, movements: [
            ("Dumbbell Floor Press", 3, "8-12 reps"), ("One-Arm Dumbbell Row", 3, "8-12 reps each side"),
            ("Standing Dumbbell Shoulder Press", 3, "8-12 reps"), ("Dumbbell Reverse Fly", 2, "10-15 reps"),
            ("Hammer Curl", 2, "10-15 reps")
        ]),
        atHome("full-strength", coverSlug: "upper-lower", title: "Full Body Strength", detail: "Advanced · Dumbbells", rest: 90, movements: [
            ("Goblet Squat", 4, "8-12 reps"), ("Dumbbell Romanian Deadlift", 4, "8-12 reps"),
            ("Dumbbell Floor Press", 4, "6-10 reps"), ("One-Arm Dumbbell Row", 4, "8-12 reps each side"),
            ("Dumbbell Reverse Lunge", 3, "8-10 reps each side"), ("Front Plank", 3, "30-45 sec")
        ])
    ]

    static let atHomeRoutines = atHomeCoveredRoutines.map(\.workout)

    private static func atHome(
        _ slug: String, coverSlug: String, title: String, detail: String, rest: Int,
        movements: [(name: String, sets: Int, target: String)]
    ) -> CoveredWorkout {
        let exercises = movements.enumerated().map { index, movement in
            let libraryExercise = ExerciseLibrary.items.first { $0.exercise.name == movement.name }?.exercise
            return Exercise(
                code: libraryExercise?.code ?? "HOME-\(slug)-\(index + 1)",
                name: movement.name,
                prescription: "\(movement.target) x \(movement.sets) sets",
                rest: "\(rest)s rest",
                instructions: libraryExercise?.instructions ?? [],
                video: libraryExercise?.video ?? ""
            )
        }
        let workout = Workout(
            id: ContinuitySync.stableUUID(namespace: "fwb-explore-at-home-v1", name: slug),
            title: title, focus: detail, format: "single", exercises: exercises
        )
        return CoveredWorkout(workout: workout, coverSlug: coverSlug)
    }

    // Do not put these legacy templates back in Explore, but keep their identities intact.
    static let routines = [
        strengthRoutine("At Home", focus: "Bodyweight strength", names: ["Bodyweight Squat", "Push-Up", "Glute Bridge"]),
        strengthRoutine("Travel", focus: "No-equipment strength", names: ["Reverse Lunge", "Push-Up", "Dead Bug"]),
        strengthRoutine("Dumbbells Only", focus: "Full-body strength", names: ["Goblet Squat", "Dumbbell Bench Press", "One-Arm Dumbbell Row"]),
        strengthRoutine("Gym", focus: "Full-body strength", names: ["Leg Press", "Dumbbell Bench Press", "Lat Pulldown"]),
        routine("Mobility", focus: "Hips and back", format: "mobility", exercises: ExerciseLibrary.mobilityItems.prefix(3).map(\.exercise))
    ]

    private static func strengthRoutine(_ title: String, focus: String, names: [String]) -> Workout {
        let exercises = names.compactMap { name in
            ExerciseLibrary.items.first(where: { $0.exercise.name == name })?.exercise
        }
        return routine(title, focus: focus, exercises: exercises.map {
            Exercise(code: $0.code, name: $0.name, prescription: "8-12 reps x 3 sets",
                     rest: "60s rest", instructions: $0.instructions, video: $0.video)
        })
    }

    private static func routine(_ title: String, focus: String, format: String = "single", exercises: [Exercise]) -> Workout {
        Workout(
            id: ContinuitySync.stableUUID(namespace: "fwb-explore-routine-v1", name: title),
            title: title, focus: focus, format: format, exercises: exercises
        )
    }
}

private struct WorkoutRoutineDetailView: View {
    @ObservedObject var store: ClientProgramStore
    let originalWorkout: Workout
    let index: Int
    let programID: UUID?
    let clientEmail: String
    let suggestedExercises: [Exercise]
    let approvedExercises: [ApprovedExercise]

    private var workout: Workout {
        store.program?.workouts.first { $0.id == originalWorkout.id } ?? originalWorkout
    }

    var body: some View {
        Group {
            if store.personalTrainingPrograms(for: clientEmail).contains(where: { program in
                program.id == programID && store.program?.id == program.id
                    && program.workouts.contains { $0.id == originalWorkout.id }
            }) {
                routineContent
            } else {
                Text("Trainer Program is unavailable.")
                    .foregroundStyle(Color.fwbMuted)
                    .padding()
            }
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .fwbInlinePageTitle(Text("Workout details"))
        .toolbar { WorkoutMusicToolbarItem() }
    }

    private var routineContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Drag exercises to reorder them. Use each exercise’s menu to edit, substitute, or delete.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
                WorkoutRoutineSection(
                    store: store, workout: workout, index: index, clientEmail: clientEmail,
                    suggestedExercises: suggestedExercises, approvedExercises: approvedExercises,
                    initiallyExpanded: true
                )
                WorkoutLayoutSaveStatus(store: store)
            }
            .padding(FWBLayout.pagePadding)
        }
        .observesClientTabDockScroll()
    }
}

private struct WorkoutRoutineSection: View {
    @ObservedObject var store: ClientProgramStore
    @State private var editor: WorkoutPreviewEditRequest?
    @State private var draggedIndex: Int?
    let workout: Workout
    let index: Int
    let clientEmail: String
    let suggestedExercises: [Exercise]
    let approvedExercises: [ApprovedExercise]
    @State private var isExpanded: Bool

    init(store: ClientProgramStore, workout: Workout, index: Int, clientEmail: String,
         suggestedExercises: [Exercise], approvedExercises: [ApprovedExercise], initiallyExpanded: Bool? = nil) {
        self.store = store
        self.workout = workout
        self.index = index
        self.clientEmail = clientEmail
        self.suggestedExercises = suggestedExercises
        self.approvedExercises = approvedExercises
        _isExpanded = State(initialValue: initiallyExpanded ?? (index == 0))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: 12) {
                    Text(String(format: "%02d", index + 1))
                        .font(FWBFont.caption.weight(.bold))
                        .monospacedDigit()
                        .frame(width: 32, height: 32)
                        .background(Color.fwbSurface, in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(workout.title.fwbTitleCased)
                            .font(FWBFont.headline.weight(.bold))
                            .multilineTextAlignment(.leading)
                        Text("\(workout.exercises.count) exercises")
                            .font(FWBFont.caption)
                            .foregroundStyle(Color.fwbMuted)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(FWBFont.caption.weight(.bold))
                        .foregroundStyle(Color.fwbMuted)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(Color.fwbWarmWhite)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint(isExpanded ? "Hide exercise preview" : "Show exercise preview")
            .accessibilityIdentifier("workout.preview.\(index + 1)")

            if isExpanded {
                Divider().overlay(Color.fwbLine)
                HStack {
                    Text("EXERCISES")
                    Spacer()
                    Text("SETS × REPS")
                }
                .font(FWBFont.sized(10, relativeTo: .caption2).weight(.semibold))
                .foregroundStyle(Color.fwbMuted)

                ForEach(Array(workout.exercises.enumerated()), id: \.offset) { exerciseIndex, exercise in
                    HStack(spacing: 5) {
                        Image(systemName: "line.3.horizontal")
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                            .frame(width: 24, height: 44)
                            .contentShape(Rectangle())
                            .onDrag {
                                draggedIndex = exerciseIndex
                                return NSItemProvider(object: "\(workout.id):\(exerciseIndex)" as NSString)
                            }
                            .accessibilityLabel("Reorder \(exercise.name)")
                        ExerciseBrandedPreview(exercise: exercise, approvedExercises: approvedExercises,
                                               showsName: true, usesCompactThumbnail: true)
                        ExercisePreviewPrescriptionBadge(prescription: exercise.prescription, rest: exercise.rest)
                        Menu {
                            Button("Edit exercise") { editor = WorkoutPreviewEditRequest(index: exerciseIndex, exercise: exercise, substitution: false) }
                            Button("Substitute exercise") { editor = WorkoutPreviewEditRequest(index: exerciseIndex, exercise: exercise, substitution: true) }
                            if exerciseIndex > 0 { Button("Move up") { moveExercise(from: exerciseIndex, to: exerciseIndex - 1) } }
                            if exerciseIndex + 1 < workout.exercises.count { Button("Move down") { moveExercise(from: exerciseIndex, to: exerciseIndex + 1) } }
                            Button("Delete exercise", role: .destructive) {
                                var updated = workout.exercises
                                updated.remove(at: exerciseIndex)
                                Task { await store.saveWorkoutExercises(workoutID: workout.id, exercises: updated) }
                            }
                        } label: {
                            Image(systemName: "ellipsis").font(FWBFont.subheadline.weight(.bold)).frame(width: 32, height: 44)
                        }
                        .accessibilityLabel("\(exercise.name) options")
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .overlay(alignment: .bottom) { FWBRule(color: Color.fwbLine.opacity(0.6)).allowsHitTesting(false) }
                    .onDrop(of: ["public.text"], isTargeted: nil) { _ in
                        guard let from = draggedIndex, from != exerciseIndex else { return false }
                        draggedIndex = nil
                        moveExercise(from: from, to: exerciseIndex)
                        return true
                    }
                    .disabled(store.workoutLayoutSaveState == .saving)
                }

                NavigationLink {
                    WorkoutLoggingView(
                        workout: workout,
                        clientEmail: clientEmail,
                        suggestedExercises: suggestedExercises,
                        previewMode: store.isPreview
                    )
                    .fwbInlinePageTitle(Text("Log Workout"))
                } label: {
                    Label("Start Workout", systemImage: "play.fill")
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(workout.exercises.isEmpty || store.workoutLayoutSaveState == .saving)
                .accessibilityIdentifier("workout.program.\(index + 1)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: $editor) { request in
            WorkoutPreviewEditor(store: store, workoutID: workout.id, exercises: workout.exercises,
                                 request: request, suggestions: suggestedExercises)
        }
    }

    private func moveExercise(from: Int, to: Int) {
        guard store.workoutLayoutSaveState != .saving,
              workout.exercises.indices.contains(from), workout.exercises.indices.contains(to) else { return }
        var updated = workout.exercises
        updated.insert(updated.remove(at: from), at: to)
        Task { await store.saveWorkoutExercises(workoutID: workout.id, exercises: updated) }
    }
}



private struct WorkoutSummaryRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let workout: Workout
    let index: Int

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        dayBadge
                        Spacer()
                        disclosureIcon
                    }
                    workoutText
                }
            } else {
                HStack(spacing: 16) {
                    dayBadge
                    workoutText
                    Spacer(minLength: 8)
                    disclosureIcon
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) { Divider().overlay(Color.fwbLine.opacity(0.6)) }
        .accessibilityElement(children: .combine)
    }

    private var dayBadge: some View {
        VStack(spacing: 2) {
            Text("\(index + 1)")
                .font(FWBFont.title2.bold())
            Text("DAY")
                .font(FWBFont.footnote.bold())
                .tracking(0.8)
        }
        .frame(width: 48, height: 58)
        .foregroundStyle(Color.fwbBrandPrimaryInk)
        .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous))
    }

    private var workoutText: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(workout.title.fwbTitleCased)
                .font(FWBFont.headline)
                .foregroundStyle(Color.fwbWarmWhite)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Text(workout.focus.isEmpty ? workout.formatLabel : workout.focus)
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(workout.exercises.count) exercises")
                .font(FWBFont.footnote.weight(.semibold))
                .foregroundStyle(Color.fwbLime)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var disclosureIcon: some View {
        Image(systemName: "chevron.right")
            .font(FWBFont.footnote.bold())
            .foregroundStyle(Color.fwbMuted)
    }
}

struct ExerciseDemoLink: View {
    let exercise: Exercise
    let demoURL: URL?

    init(exercise: Exercise, demoURL: URL? = nil) {
        self.exercise = exercise
        self.demoURL = demoURL ?? exercise.demoURL
    }

    var body: some View {
        if let demoURL {
            ExerciseVideoButton(exerciseName: exercise.name, url: demoURL) {
                Label("Watch Demo", systemImage: "play.rectangle.fill")
                    .font(FWBFont.footnote.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(minHeight: 36)
                    .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous).stroke(Color.fwbLime, lineWidth: 1) }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("exercise.watchDemo.\(exercise.id)")
        }
    }
}

struct AccountView: View {
    @Environment(\.clientFitnessGoalsStore) private var fitnessGoalsStore
    let account: SignedInAccount
    @ObservedObject var sessionStore: SessionStore
    @ObservedObject var programStore: ClientProgramStore
    @ObservedObject var notificationStore: NotificationInboxStore
    @ObservedObject var dockPreferences: ClientDockPreferences
    private let profilePhotoStore: ProfilePhotoStore?
    private let onWeeklyCheckInCompleted: (String) -> Void
    @State private var isShowingFood: Bool

    init(
        account: SignedInAccount,
        sessionStore: SessionStore,
        programStore: ClientProgramStore,
        notificationStore: NotificationInboxStore,
        initiallyShowFood: Bool = false,
        profilePhotoStore: ProfilePhotoStore? = nil,
        dockPreferences: ClientDockPreferences,
        onWeeklyCheckInCompleted: @escaping (String) -> Void = { _ in }
    ) {
        self.account = account
        self.sessionStore = sessionStore
        self.programStore = programStore
        self.notificationStore = notificationStore
        self.dockPreferences = dockPreferences
        self.profilePhotoStore = profilePhotoStore
        self.onWeeklyCheckInCompleted = onWeeklyCheckInCompleted
        _isShowingFood = State(initialValue: initiallyShowFood)
    }

    @State private var isSearchingSettings = false
    @State private var settingsSearch = ""
    @State private var notificationPermissionLabel: String?
    @State private var isImportingWorkoutCSV = false
    @State private var isInvitingFriend = false

    private var membershipLabel: String? {
        guard let program = programStore.program else { return nil }
        if program.accountType == "beta_tester" { return "App access only" }
        return ["personal_training": "Personal training", "online_training": "Online training",
                "app_access_only": "App access only"][program.membershipType] ?? "Not set"
    }

    private func matches(_ text: String) -> Bool {
        settingsSearch.isEmpty || text.localizedCaseInsensitiveContains(settingsSearch)
    }

    private func settingsLink<Destination: View>(
        _ destinationID: ErrorReporting.SettingsDestination,
        title: String,
        icon: String,
        detail: String? = nil,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
                .onAppear { ErrorReporting.finishSettingsNavigation(to: destinationID) }
        } label: {
            SettingsRow(title: title, icon: icon, detail: detail, trailingIcon: "chevron.right")
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture().onEnded {
            ErrorReporting.beginSettingsNavigation(to: destinationID)
        })
    }

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if isSearchingSettings {
                        TextField("Search settings", text: $settingsSearch)
                            .textInputAutocapitalization(.never)
                            .padding(12)
                            .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(Color.fwbWarmWhite)
                            .accessibilityIdentifier("settings.search")
                    }

                    ProfilePhotoAccountCard(account: account, store: profilePhotoStore,
                                            clientName: programStore.program?.clientName,
                                            membershipLabel: membershipLabel)
                        .id(account.id)
                    Divider()
                    if let program = programStore.program, program.accountType != "beta_tester",
                       let requested = program.membershipRequestedType,
                       requested != program.membershipType {
                        Text("Membership change requested · Awaiting Benjamin's confirmation")
                            .font(FWBFont.caption)
                            .foregroundStyle(Color.fwbWorkoutAccent)
                    }
                    if notificationStore.unreadCount > 0,
                       let latest = notificationStore.inboxNotifications.first(where: \.isUnread) {
                        NavigationLink {
                            NotificationInboxView(store: notificationStore, account: account,
                                onWeeklyCheckInCompleted: onWeeklyCheckInCompleted)
                        } label: {
                            SettingsUnreadUpdatesCard(notification: latest, unreadCount: notificationStore.unreadCount)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings.unreadUpdates")
                        Divider()
                    }

                    SettingsGroup(title: "ACCOUNT") {
                        if matches("Notifications") {
                            settingsLink(.notifications, title: "Notifications", icon: "bell", detail: notificationPermissionLabel) {
                                NotificationPreferencesView(account: account)
                            }
                        }
                        if matches("Password Security") {
                            settingsLink(.password, title: "Password & Security", icon: "lock") {
                                PasswordChangeView(sessionStore: sessionStore)
                            }.accessibilityIdentifier("settings.changePassword")
                        }
                        if !account.isCoach, !programStore.isPreview,
                           matches("Delete account") || matches("Account deletion") {
                            settingsLink(.deleteAccount, title: "Delete account", icon: "person.crop.circle.badge.minus") {
                                DeleteAccountView(sessionStore: sessionStore)
                            }
                            .accessibilityIdentifier("settings.deleteAccount")
                        }
                    }
                    SettingsGroup(title: "TRAINING") {
                        if fitnessGoalsStore != nil, !account.isCoach, !programStore.isPreview, matches("Fitness goals questionnaire") {
                            NavigationLink {
                                ClientFitnessGoalsDestination()
                            } label: {
                                SettingsRow(title: "Fitness goals", icon: "target", trailingIcon: "chevron.right")
                            }
                            .buttonStyle(.plain)
                        }
                        if matches("Workout settings") {
                            settingsLink(.workoutSettings, title: "Workout settings", icon: "dumbbell") {
                                WorkoutSettingsView()
                            }
                        }
                        if !account.isCoach, matches("Import Workout CSV Import workout history CSV Upload CSV Hevy Fitbod") {
                            Button {
                                isImportingWorkoutCSV = true
                            } label: {
                                SettingsRow(title: "Import Workout", icon: "square.and.arrow.up", trailingIcon: "chevron.right")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("settings.importWorkoutCSV")
                        }
                        if matches("Sessions") {
                            settingsLink(.sessions, title: "Sessions", icon: "calendar") {
                                ClientSessionsView(store: programStore, account: account)
                            }.accessibilityIdentifier("settings.sessions")
                        }
                        if matches("Nutrition targets calculator calories macros") {
                            settingsLink(.nutrition, title: "Nutrition targets & calculator", icon: "chart.bar") {
                                NutritionTargetsView(store: programStore)
                            }.accessibilityIdentifier("more.food")
                        }
                        if matches("PAR-Q questionnaire") {
                            settingsLink(.questionnaire, title: "PAR-Q questionnaire", icon: "list.bullet.rectangle") {
                                ClientQuestionnaireView(account: account)
                            }.accessibilityIdentifier("settings.questionnaire")
                        }
                    }
                    SettingsGroup(title: "HEALTH & DEVICES") {
                        if matches("Apple Health Watch") {
                            settingsLink(.appleHealth, title: "Apple Health & Watch", icon: "heart.fill") {
                                AppleHealthImportSettingsView(account: account)
                            }
                        }
                        if matches("Apple Watch widgets") {
                            settingsLink(.appleWatch, title: "Apple Watch & widgets", icon: "applewatch") {
                                AppleWorkoutFeaturesView(workouts: programStore.program?.workouts ?? [])
                            }
                        }
                    }
                    SettingsGroup(title: "APP") {
                        if matches("Appearance dark light theme") {
                            settingsLink(.appearance, title: "Appearance & tabs", icon: "circle.lefthalf.filled") {
                                AppearanceSettingsView()
                            }.accessibilityIdentifier("settings.appearance")
                        }
                        if matches("Customize bottom tabs") {
                            settingsLink(.bottomTabs, title: "Customize bottom tabs", icon: "slider.horizontal.3") {
                                ClientDockCustomizationView(preferences: dockPreferences)
                            }.accessibilityIdentifier("settings.customizeBottomTabs")
                        }
                        if matches("Community sharing") {
                            settingsLink(.community, title: "Community & sharing", icon: "person.2.fill") {
                                CommunitySettingsView(account: account)
                            }.accessibilityIdentifier("settings.communitySharing")
                        }
                        if matches("How to Log a Workout workout logs guide tutorial") {
                            settingsLink(.tutorial, title: "How to Log a Workout", icon: "checklist") {
                                HowToLogWorkoutView()
                            }
                            .accessibilityIdentifier("settings.workoutLoggingGuide")
                        }
                        if matches("How to use the app video walkthrough") {
                            settingsLink(.tutorial, title: "How to use the app", icon: "questionmark.circle") {
                                ClientTutorialVideoView()
                            }.accessibilityIdentifier("settings.appTutorial")
                        }
                        if !account.isCoach, !programStore.isPreview, matches("Invite a friend share GRUNTR") {
                            Button { isInvitingFriend = true } label: {
                                SettingsRow(title: "Invite a friend", icon: "person.badge.plus", trailingIcon: "chevron.right")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("settings.inviteFriend")
                        }
                        Link(destination: AppConfiguration.clientWebPortalURL) {
                            SettingsRow(title: "Open web app", icon: "globe")
                        }
                    }
                    SettingsGroup(title: "SUPPORT & PRIVACY") {
                        Link(destination: AppConfiguration.supportURL) {
                            SettingsRow(title: "Help and support", icon: "questionmark.circle")
                        }
                        if matches("Report a bug or suggestion feedback") {
                            settingsLink(.feedback, title: "Report a bug or suggestion", icon: "text.bubble") {
                                ClientFeedbackView()
                            }
                            .accessibilityIdentifier("settings.feedback")
                        }
                        settingsLink(.privacy, title: "Privacy policy", icon: "hand.raised") {
                            PrivacyPolicyView()
                        }
                    }
                    Button(role: .destructive) { Task { await sessionStore.signOut() } } label: {
                        Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    .buttonStyle(FWBDestructiveButtonStyle())
                    .disabled(sessionStore.isSubmitting)
                    FWBBrandPromise()
                }
                .padding(FWBLayout.pagePadding)
            }
            .observesClientTabDockScroll()
        }
        .fwbInlinePageTitle(Text("Settings"))
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isSearchingSettings.toggle()
                    if !isSearchingSettings { settingsSearch = "" }
                } label: {
                    Image(systemName: isSearchingSettings ? "xmark" : "magnifyingglass")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(isSearchingSettings ? "Close settings search" : "Search settings")
                .accessibilityIdentifier("settings.toggleSearch")
            }
        }
        .navigationDestination(isPresented: $isShowingFood) {
            NutritionTargetsView(store: programStore)
        }
        .sheet(isPresented: $isImportingWorkoutCSV) {
            WorkoutCSVImportView(clientEmail: account.email)
        }
        .sheet(isPresented: $isInvitingFriend) {
            InviteFriendView(accountID: account.id)
        }
        .task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            notificationPermissionLabel = switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: "On"
            case .denied: "Off"
            case .notDetermined: "Not set"
            @unknown default: nil
            }
        }
    }
}

struct MemberInviteResponse: Decodable {
    let inviteUrl: URL?
    let error: String?

    var verifiedInviteURL: URL? {
        guard let inviteUrl, let parts = URLComponents(url: inviteUrl, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == "benjaminbenz.com",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.query == nil,
              parts.percentEncodedPath == "/client-access-request.html",
              let fragment = parts.percentEncodedFragment,
              fragment.range(of: #"^invite=[0-9a-f]{64}$"#, options: .regularExpression) != nil else {
            return nil
        }
        return inviteUrl
    }
}

struct InviteFriendView: View {
    let accountID: UUID
    var recipient: CommunityContactAddress? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var inviteURL: URL?
    @State private var creating = false
    @State private var errorMessage: String?
    @State private var showingContacts = false
    @State private var pickedAddress: CommunityContactAddress?
    @State private var contactDraft: ContactInviteDraft?

    private var invitationMessage: String {
        """
        Join me on GRUNTR 💪 It’s a fitness app for everyone. Log your workouts, track your progress, and find a workout partner with Spotter.

        \(FWBBrand.promise)

        Tap my invite link to get started 👇
        """
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Each invite link can be used once and expires in 7 days. Your friend verifies their email to set up their account.")
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbMuted)
                    if let inviteURL {
                        ShareLink(
                            item: inviteURL,
                            message: Text(invitationMessage)
                        ) {
                            Label("Share invite", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .accessibilityIdentifier("settings.shareFriendInvite")
                    } else {
                        Button(creating ? "Creating invite…" : "Create invite link") {
                            Task { await createLink() }
                        }
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .disabled(creating)
                        .accessibilityIdentifier("settings.createFriendInvite")
                    }
                    if let recipient {
                        Button("Prepare invite for selected contact", systemImage: "paperplane") {
                            Task { await prepareInvite(for: recipient) }
                        }
                        .buttonStyle(FWBSecondaryButtonStyle())
                        .disabled(creating)
                    }
                    Button("Invite from Contacts", systemImage: "person.crop.rectangle") {
                        pickedAddress = nil
                        showingContacts = true
                    }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    .disabled(creating)
                    .accessibilityIdentifier("settings.inviteFromContacts")
                    if let errorMessage {
                        Text(errorMessage).font(FWBFont.subheadline).foregroundStyle(Color.fwbRed)
                    }
                }
                .frame(maxWidth: 520, alignment: .leading)
                .padding(FWBLayout.pagePadding)
                .frame(maxWidth: .infinity)
            }
            .background(Color.fwbBackground.ignoresSafeArea())
            .fwbInlinePageTitle(Text("Invite a friend"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .sheet(isPresented: $showingContacts, onDismiss: preparePickedInvite) {
            CommunityContactPicker(allowsPhone: true) { address in
                pickedAddress = address
                showingContacts = false
            }
        }
        .sheet(item: $contactDraft) { draft in
            ContactInviteComposer(draft: draft) { usedLink in
                contactDraft = nil
                if usedLink { inviteURL = nil }
            }
        }
    }

    private func preparePickedInvite() {
        guard let address = pickedAddress else { return }
        pickedAddress = nil
        Task { await prepareInvite(for: address) }
    }

    private func prepareInvite(for address: CommunityContactAddress) async {
        guard !creating, contactDraft == nil else { return }
        guard address.canComposeInvite else {
            errorMessage = "Messages or Mail isn’t set up for this contact. You can create an invite link and share it from another app."
            return
        }
        if inviteURL == nil { await createLink() }
        guard let inviteURL, AppConfiguration.supabase.auth.currentUser?.id == accountID else { return }
        contactDraft = ContactInviteDraft(address: address, body: "\(invitationMessage)\n\n\(inviteURL.absoluteString)")
    }

    private func createLink() async {
        guard !creating else { return }
        creating = true
        errorMessage = nil
        defer { creating = false }
        let fallback = "Couldn’t create an invite. Try again."
        do {
            let client = AppConfiguration.supabase
            let session = try await client.auth.session
            guard session.user.id == accountID else {
                errorMessage = "Sign in to invite a friend."
                return
            }
            let response: MemberInviteResponse = try await client.functions.invoke(
                "request-client-access", options: FunctionInvokeOptions(body: ["action": "issue_member_invite"])
            )
            guard !Task.isCancelled, client.auth.currentUser?.id == accountID else { return }
            if let link = response.verifiedInviteURL { inviteURL = link }
            else { errorMessage = response.error ?? fallback }
        } catch FunctionsError.httpError(_, let data) {
            errorMessage = (try? JSONDecoder().decode(MemberInviteResponse.self, from: data))?.error ?? fallback
        } catch {
            errorMessage = fallback
        }
    }
}

private struct DeleteAccountView: View {
    @ObservedObject var sessionStore: SessionStore
    @State private var isConfirming = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Permanently delete your GRUNTR account and its associated data, including your profile, workouts, and measurements.")
                    .font(FWBFont.body)
                    .foregroundStyle(Color.fwbWarmWhite)

                Text("You’ll be signed out once your GRUNTR account is deleted. Account deletion can’t be undone. If you submitted a fitness questionnaire, we’ll check for any separately stored copy and email you after that check.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)

                if let errorMessage {
                    Text(errorMessage)
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbRed)
                        .accessibilityIdentifier("accountDeletion.error")
                }

                Button(role: .destructive) { isConfirming = true } label: {
                    HStack(spacing: 8) {
                        if sessionStore.isDeletingAccount { ProgressView() }
                        Text(sessionStore.isDeletingAccount ? "Deleting your account…" : "Delete account")
                    }
                }
                .buttonStyle(FWBDestructiveButtonStyle())
                .disabled(sessionStore.isSubmitting)
                .accessibilityIdentifier("accountDeletion.continue")
            }
            .padding(FWBLayout.pagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .observesClientTabDockScroll()
        .fwbInlinePageTitle(Text("Delete account"))
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .alert("Permanently delete your account?", isPresented: $isConfirming) {
            Button("Cancel", role: .cancel) {}
            Button("Delete account", role: .destructive) {
                errorMessage = nil
                Task { errorMessage = await sessionStore.deleteAccount() }
            }
        } message: {
            Text("GRUNTR will permanently remove your sign-in and the account records it stores. See the Privacy Policy for how we handle service-provider copies and required retention.")
        }
    }
}

private struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(FWBFont.caption2.weight(.bold))
                .tracking(1)
                .foregroundStyle(Color.fwbMuted)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
        }
    }
}

struct NotificationInboxBadge: View {
    let unreadCount: Int

    private var badgeLabel: String {
        unreadCount > 99 ? "99+" : "\(unreadCount)"
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: unreadCount > 0 ? "bell.fill" : "bell")
                .font(FWBFont.body.weight(.semibold))
                .frame(width: 34, height: 34)

            if unreadCount > 0 {
                Text(badgeLabel)
                    .font(FWBFont.sized(9).weight(.black))
                    .foregroundStyle(Color.fwbBrandPrimaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(minWidth: 17, minHeight: 17)
                    .padding(.horizontal, unreadCount > 9 ? 2 : 0)
                    .background(Color.fwbAccentFill, in: Capsule())
                    .overlay { Capsule().stroke(Color.fwbBackground, lineWidth: 2) }
                    .offset(x: 5, y: -3)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(
            unreadCount == 0
                ? "Notifications, no unread updates"
                : "Notifications, \(unreadCount) unread"
        )
    }
}

struct PrivacyPolicyView: View {
    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("PRIVACY")
                        .font(FWBFont.footnote.bold())
                        .tracking(1.2)
                        .foregroundStyle(Color.fwbLime)

                    Text("\(FWBBrand.productName)\nPRIVACY NOTICE")
                        .font(FWBFont.largeTitle.weight(.black))
                        .minimumScaleFactor(0.75)
                        .fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(Color.fwbWarmWhite)

                    privacyParagraph("\(FWBBrand.productName) is available to authorized Fitness with Benjamin clients. The app uses your email address to authenticate you and connect you to your assigned coaching account.")
                    privacyParagraph("The app processes assigned programs, saved generated plans, planned workout dates and exercise details, exercise and cardio logs, workout history, daily readiness and weekly coach check-ins, progress measurements, DEXA reports, profile and progress photos you choose to upload, and calorie and macro targets to provide its training and progress features. Authentication and coaching records are handled through Fitness with Benjamin’s Supabase project.")
                    privacyParagraph("DEXA reports you upload are stored privately and sent to OpenAI as a service provider to extract proposed measurements. This is optional; you can enter measurements manually instead. Review and confirm the extracted values before saving them to your progress history. Your authenticated account and authorized coach can access your reports.")
                    privacyParagraph("Saved plans, planned workouts, limited preferences, and unfinished workout data may be stored on your device for offline continuity. Saved plans and planned workouts sync with your account; your authorized coach can view scheduled workout details. \(FWBBrand.productName) does not use this data for advertising and does not track you across other companies’ apps or websites.")
                    privacyParagraph("If you choose to connect Apple Health, \(FWBBrand.productName) writes completed workout type, start and end time, duration, and any distance or calories you entered. You can separately allow \(FWBBrand.productName) to read workouts, steps, sleep, heart-rate trends, and body weight. Selected information is shared with your \(FWBBrand.productName) account and coach only when you enable sharing. Health data is never used for advertising or marketing.")

                    FWBBrandPromise()
                        .padding(.top, 8)
                    privacyParagraph("GRUNTR uses Sentry to diagnose crashes, app errors, and slow screens. The app limits what it sends to diagnostic information, such as app version, error category, and sampled timing. It does not attach screenshots, session replays, or workout records.")
                    privacyParagraph("Some exercise demos load YouTube’s privacy-enhanced player. You can also open a demo in YouTube. Google’s privacy practices apply when you use its player or open a YouTube link.")
                    privacyParagraph("Community reports and blocks are private. GRUNTR uses the account identifiers, report reason, and details you supply to review reports, apply your blocks, and moderate Community content. A photo you choose to share in Community is reviewed before other members can see it.")
                    privacyParagraph("Use Delete account in Settings to permanently remove your GRUNTR account and its associated records. A private follow-up records your email while GRUNTR checks for questionnaire copies stored outside the app. Contact support for access, corrections, or an export. Records that must be kept for legal or security reasons are handled under the published privacy policy.")

                    Link(destination: AppConfiguration.supportURL) {
                        Label("Contact Support", systemImage: "envelope.fill")
                    }
                    .buttonStyle(FWBSecondaryButtonStyle())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .observesClientTabDockScroll()
        }
        .fwbInlinePageTitle(Text("Privacy Policy"))
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
    }

    private func privacyParagraph(_ text: String) -> some View {
        Text(text)
            .font(FWBFont.subheadline)
            .foregroundStyle(Color.fwbMuted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SettingsRow: View {
    let title: String
    let icon: String
    var detail: String? = nil
    var trailingIcon = "arrow.up.right"

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .foregroundStyle(Color.fwbLime)
                .frame(width: 24)
            Text(title)
                .foregroundStyle(Color.fwbWarmWhite)
            Spacer()
            if let detail {
                Text(detail)
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
            }
            Image(systemName: trailingIcon)
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
        }
        .frame(minHeight: 53)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { FWBRule(color: Color.fwbLine.opacity(0.6)).allowsHitTesting(false) }
    }
}

private struct SettingsUnreadUpdatesCard: View {
    let notification: ClientNotification
    let unreadCount: Int

    private var countLabel: String {
        unreadCount == 1 ? "1 unread update" : "\(unreadCount) unread updates"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: notification.category.icon)
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbBrandPrimaryInk)
                .frame(width: 46, height: 46)
                .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                Text(countLabel.uppercased())
                    .font(FWBFont.footnote.bold())
                    .tracking(0.8)
                    .foregroundStyle(Color.fwbLime)
                Text(notification.title)
                    .font(FWBFont.headline.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .lineLimit(2)
                Text("Review your updates to clear the Settings badge.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(FWBFont.footnote.bold())
                .foregroundStyle(Color.fwbMuted)
                .padding(.top, 4)
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(countLabel). Latest: \(notification.title). Review updates to clear the Settings badge.")
    }
}

struct SectionHeading: View {
    let kicker: String
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(kicker)
                .font(FWBFont.footnote.bold())
                .foregroundStyle(Color.fwbLime)
            Text(title)
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbHeading)
        }
    }
}

struct FWBEmptyState: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 42))
                .foregroundStyle(Color.fwbLime)
            Text(title)
                .font(FWBFont.title3.weight(.black))
            Text(message)
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title). \(message)")
    }
}

struct FWBErrorState: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 42))
                .foregroundStyle(Color.fwbRed)
            Text("Couldn’t load \(FWBBrand.productName)")
                .font(FWBFont.title3.weight(.black))
            Text(message)
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
                .multilineTextAlignment(.center)
            Button("Try Again", action: retry)
                .buttonStyle(FWBPrimaryButtonStyle())
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

#Preview("Client dashboard") {
    NavigationStack {
        PreviewClientDashboard(program: .preview)
    }
    .preferredColorScheme(.dark)
}

private struct PreviewClientDashboard: View {
    let program: ClientProgram

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                ClientGreeting(program: program)
                ProgramOverviewCard(program: program)
                WorkoutSummaryRow(workout: program.workouts[0], index: 0)
                CoachNoteSection(program: program)
            }
            .padding(20)
        }
        .background(Color.fwbBackground)
    }
}

private struct WorkoutPreviewEditRequest: Identifiable {
    let id = UUID()
    let index: Int
    let exercise: Exercise
    let substitution: Bool
}

private struct WorkoutLayoutSaveStatus: View {
    @ObservedObject var store: ClientProgramStore
    var body: some View {
        Group {
            switch store.workoutLayoutSaveState {
            case .idle: EmptyView()
            case .saving: Label("Saving your exercises…", systemImage: "arrow.triangle.2.circlepath")
            case .saved: Label("Your exercises are saved.", systemImage: "checkmark.circle")
            case .failed(let message), .conflict(let message): Text(message)
            }
        }.font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
    }
}

private struct WorkoutPreviewEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: ClientProgramStore
    let workoutID: UUID
    let exercises: [Exercise]
    let request: WorkoutPreviewEditRequest
    let suggestions: [Exercise]
    @State private var name: String
    @State private var prescription: String
    @State private var rest: String
    @State private var replacement: Exercise?

    init(store: ClientProgramStore, workoutID: UUID, exercises: [Exercise],
         request: WorkoutPreviewEditRequest, suggestions: [Exercise]) {
        self.store = store; self.workoutID = workoutID; self.exercises = exercises
        self.request = request; self.suggestions = suggestions
        _name = State(initialValue: request.substitution ? "" : request.exercise.name)
        _prescription = State(initialValue: request.exercise.prescription)
        _rest = State(initialValue: request.exercise.rest)
    }

    private var matches: [Exercise] {
        var seen = Set<String>()
        return suggestions.filter { exercise in
            let key = exercise.name.lowercased()
            return seen.insert(key).inserted && (name.isEmpty || key.localizedCaseInsensitiveContains(name))
        }.prefix(12).map { $0 }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(request.substitution ? "Choose a replacement exercise. Your sets and reps stay in place." : "Update the exercise details for your plan.")
                        .font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
                    Text("Exercise name").font(FWBFont.caption.weight(.bold))
                    TextField("Search or enter an exercise", text: $name).textFieldStyle(FWBTextFieldStyle())
                    if request.substitution {
                        ForEach(matches, id: \.name) { exercise in
                            Button {
                                name = exercise.name; replacement = exercise
                            } label: {
                                HStack {
                                    Text(exercise.name).frame(maxWidth: .infinity, alignment: .leading)
                                    if replacement?.name == exercise.name { Image(systemName: "checkmark") }
                                }.font(FWBFont.subheadline).padding(12)
                            }.buttonStyle(.plain)
                        }
                    }
                    Text("Sets × reps").font(FWBFont.caption.weight(.bold))
                    TextField("3 × 10", text: $prescription).textFieldStyle(FWBTextFieldStyle())
                    Text("Rest").font(FWBFont.caption.weight(.bold))
                    TextField("60 sec", text: $rest).textFieldStyle(FWBTextFieldStyle())
                    WorkoutLayoutSaveStatus(store: store)
                    Button("Save exercise") {
                        let original = request.exercise
                        let updated = Exercise(code: original.code, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                               prescription: prescription, rest: rest,
                                               instructions: request.substitution ? (replacement?.name == name ? replacement?.instructions ?? [] : []) : original.instructions,
                                               video: request.substitution ? (replacement?.name == name ? replacement?.video ?? "" : "") : original.video,
                                               progression: WorkoutProgressionIntegration.revisedConfig(from: original, name: name, prescription: prescription),
                                               hasInvalidProgression: WorkoutProgression.exerciseKey(original.name) == WorkoutProgression.exerciseKey(name) && original.hasInvalidProgression)
                        var changed = exercises
                        guard changed.indices.contains(request.index) else { return }
                        changed[request.index] = updated
                        Task {
                            if await store.saveWorkoutExercises(workoutID: workoutID, exercises: changed) { dismiss() }
                        }
                    }.buttonStyle(FWBPrimaryButtonStyle())
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.workoutLayoutSaveState == .saving)
                }.padding(16)
            }.background(Color.fwbBackground)
                .font(FWBFont.body)
                .fwbInlinePageTitle(Text(request.substitution ? "Substitute exercise" : "Edit exercise"))
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }.tint(Color.fwbLime)
    }
}


// A planned workout is separate from the gym visit and from the completed log.
// Snapshotting the exercises keeps a planned session usable if the coach edits a program.
struct CalendarWorkoutHistorySet: Codable {
    let entryDate: String
    let workoutTitle: String
    let exerciseCode: String
    let exerciseName: String
    let exerciseOrder: Int?
    let setNumber: Int
    let weightUsed: Double
    let reps: Double?
    let durationSeconds: Double?
    let notes: String?
    let effortScale: WorkoutEffortScale?
    let effortValue: Double?
    let setType: WorkoutSetType?
    let progressionTarget: WorkoutProgressionConfig?

    init(_ record: WorkoutHistoryRecord) {
        entryDate = record.entryDate
        workoutTitle = record.workoutTitle
        exerciseCode = record.exerciseCode
        exerciseName = record.exerciseName
        exerciseOrder = record.exerciseOrder
        setNumber = record.setNumber
        weightUsed = record.weightUsed
        reps = record.reps
        durationSeconds = record.durationSeconds
        notes = record.notes
        effortScale = record.effortScale
        effortValue = record.effortValue
        setType = record.setType
        progressionTarget = record.progressionTarget
    }

    var record: WorkoutHistoryRecord {
        WorkoutHistoryRecord(
            entryDate: entryDate, workoutTitle: workoutTitle,
            exerciseCode: exerciseCode, exerciseName: exerciseName,
            exerciseOrder: exerciseOrder, setNumber: setNumber,
            weightUsed: weightUsed, reps: reps, notes: notes,
            effortScale: effortScale, effortValue: effortValue,
            setType: setType, durationSeconds: durationSeconds,
            progressionTarget: progressionTarget
        )
    }
}

struct CalendarWorkoutPlan: Codable {
    enum Source: String, Codable { case assigned, generated, history, custom }
    let source: Source
    let sourceID: UUID
    let title: String
    let focus: String
    let format: String
    let exercises: [OfflineWorkoutSession.ExerciseSnapshot]
    let historyRecords: [CalendarWorkoutHistorySet]?
    let warmUpCount: Int?
    let workingSetCount: Int?

    init(_ workout: Workout, source: Source, warmUpCount: Int? = nil, workingSetCount: Int? = nil) {
        self.source = source
        sourceID = workout.id
        title = workout.title
        focus = workout.focus
        format = workout.format
        exercises = workout.exercises.map { .init($0, assignment: nil) }
        historyRecords = nil
        self.warmUpCount = warmUpCount
        self.workingSetCount = workingSetCount
    }

    init(_ launch: GeneratedWorkoutLaunch) {
        self.init(launch.workout, source: .generated,
                  warmUpCount: launch.warmUpCount, workingSetCount: launch.workingSetCount)
    }

    init(historySession: WorkoutHistorySession) {
        let copy = WorkoutHistoryCopyPlan(session: historySession)
        source = .history
        sourceID = copy.workout.id
        title = copy.workout.title
        focus = copy.workout.focus
        format = copy.workout.format
        exercises = copy.workout.exercises.map { .init($0, assignment: nil) }
        historyRecords = historySession.records
            .filter { !$0.isCardio && $0.exerciseCode.caseInsensitiveCompare("WARMUP") != .orderedSame }
            .map(CalendarWorkoutHistorySet.init)
        warmUpCount = nil
        workingSetCount = nil
    }

    static func custom() -> CalendarWorkoutPlan {
        let id = UUID()
        return CalendarWorkoutPlan(
            Workout(id: id, title: "Custom Workout · \(id.uuidString.lowercased())",
                    focus: "Build your own", format: "custom", exercises: []),
            source: .custom
        )
    }

    var displayTitle: String {
        if source == .generated { return focus }
        if source == .history { return historyRecords?.first?.workoutTitle.fwbWorkoutDisplayTitle ?? title }
        if source == .custom { return "Custom Workout" }
        return title
    }

    var sourceLabel: String {
        switch source {
        case .assigned: return "Coach assigned"
        case .generated: return "Generated plan"
        case .history: return "From workout log"
        case .custom: return "Custom workout"
        }
    }

    var seedSession: WorkoutHistorySession? {
        guard source == .history, let historyRecords, let first = historyRecords.first else { return nil }
        return WorkoutHistorySession(entryDate: first.entryDate, workoutTitle: first.workoutTitle,
                                     records: historyRecords.map(\.record))
    }

    var workout: Workout {
        Workout(id: sourceID, title: title, focus: focus, format: format, exercises: exercises.map(\.exercise))
    }
}

struct CalendarWorkoutEntry: Codable, Identifiable {
    let id: UUID
    var date: String
    let plan: CalendarWorkoutPlan
    var completedAt: Date?

    init(date: String, plan: CalendarWorkoutPlan) {
        id = UUID()
        self.date = date
        self.plan = plan
        completedAt = nil
    }
}

enum CalendarWorkoutStorage {
    static let didChange = Notification.Name("fwbCalendarWorkoutDidChange")

    static func load(clientEmail: String) throws -> [CalendarWorkoutEntry] {
        let url = try fileURL(clientEmail: clientEmail)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([CalendarWorkoutEntry].self, from: Data(contentsOf: url))
    }

    static func save(_ entries: [CalendarWorkoutEntry], clientEmail: String) throws {
        let previous = try load(clientEmail: clientEmail)
        try write(entries, clientEmail: clientEmail)
        try WorkoutCloudSync.queueScheduleChanges(old: previous, new: entries, email: clientEmail)
    }

    static func replaceFromCloud(_ entries: [CalendarWorkoutEntry], clientEmail: String) throws {
        try write(entries, clientEmail: clientEmail)
    }

    private static func write(_ entries: [CalendarWorkoutEntry], clientEmail: String) throws {
        let url = try fileURL(clientEmail: clientEmail)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    static func markCompleted(id: UUID, clientEmail: String) throws {
        var entries = try load(clientEmail: clientEmail)
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].completedAt = Date()
        try save(entries, clientEmail: clientEmail)
    }

    static func markMatchingCompleted(workoutID: UUID, date: String, clientEmail: String) throws {
        var entries = try load(clientEmail: clientEmail)
        guard let index = entries.firstIndex(where: {
            $0.date == date && $0.plan.sourceID == workoutID && $0.completedAt == nil
        }) else { return }
        entries[index].completedAt = Date()
        try save(entries, clientEmail: clientEmail)
    }

    private static func fileURL(clientEmail: String) throws -> URL {
        let email = clientEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !email.isEmpty else { throw GeneratedWorkoutLaunchStore.StoreError.missingClient }
        let key = ContinuitySync.stableUUID(namespace: "fwb-planned-workouts-v1", name: email)
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FWBPlannedWorkouts", isDirectory: true)
            .appendingPathComponent(key.uuidString)
            .appendingPathExtension("json")
    }
}

struct ClientWorkoutCalendarView: View {
    let clientEmail: String
    let assignedWorkouts: [Workout]
    let suggestedExercises: [Exercise]
    let previewMode: Bool

    @State private var month = Calendar.current.startOfDay(for: Date())
    @State private var selectedDate = Calendar.current.startOfDay(for: Date())
    @State private var entries: [CalendarWorkoutEntry] = []
    @State private var savedGenerated: [GeneratedWorkoutLaunch] = []
    @State private var savedPrograms: [GeneratedWorkoutProgram] = []
    @State private var scheduleLoadRequest = UUID()
    @State private var savedPlansLoadRequest = UUID()
    @State private var hasLoadedSchedule = false
    @State private var scheduleLoadFailed = false
    @State private var isLoadingSavedPlans = false
    @State private var savedPlansLoadFailed = false
    @StateObject private var historyStore = WorkoutHistoryStore()
    @State private var showingPlanPicker = false
    @State private var movingEntry: CalendarWorkoutEntry?
    @State private var moveDate = Date()
    @State private var errorMessage: String?

    init(clientEmail: String, assignedWorkouts: [Workout], suggestedExercises: [Exercise],
         previewMode: Bool, selectedDate: Date = Date()) {
        self.clientEmail = clientEmail
        self.assignedWorkouts = assignedWorkouts
        self.suggestedExercises = suggestedExercises
        self.previewMode = previewMode
        let day = Calendar.current.startOfDay(for: selectedDate)
        _month = State(initialValue: day)
        _selectedDate = State(initialValue: day)
    }

    private var monthStart: Date {
        Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: month)) ?? month
    }
    private var dayCount: Int {
        Calendar.current.range(of: .day, in: .month, for: monthStart)?.count ?? 30
    }
    private var leadingDays: Int {
        let weekday = Calendar.current.component(.weekday, from: monthStart)
        return (weekday + 5) % 7 // Monday first
    }
    private var selectedKey: String { dateKey(selectedDate) }
    private var selectedEntries: [CalendarWorkoutEntry] {
        entries.filter { $0.date == selectedKey }.sorted { $0.plan.title < $1.plan.title }
    }
    var body: some View {
        let completedCounts = historyStore.sessions.reduce(into: [String: Int]()) { counts, session in
            counts[session.entryDate, default: 0] += 1
        }
        let completedCount = completedCounts[selectedKey, default: 0]
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Button { changeMonth(-1) } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Previous month")
                    Spacer()
                    Text(monthStart.formatted(.dateTime.month(.wide).year()))
                        .font(FWBFont.title3.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { changeMonth(1) } label: {
                        Image(systemName: "chevron.right").frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Next month")
                }
                .foregroundStyle(Color.fwbWarmWhite)
                .accessibilityIdentifier("workout.calendar.month")

                monthGrid(completedCounts: completedCounts)

                Divider().overlay(Color.fwbLine.opacity(0.6))
                Text(selectedDate.formatted(date: .complete, time: .omitted))
                    .font(FWBFont.headline.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                if completedCount > 0 {
                    NavigationLink {
                        WorkoutHistoryView(clientEmail: clientEmail, showsCloseButton: true)
                    } label: {
                        Label("\(completedCount) completed \(completedCount == 1 ? "workout" : "workouts") in Logs", systemImage: "checkmark.circle.fill")
                            .font(FWBFont.subheadline.weight(.semibold))
                            .foregroundStyle(Color.fwbLime)
                    }
                }
                ForEach(selectedEntries) { entry in
                    HStack(spacing: 10) {
                        NavigationLink {
                            WorkoutLoggingView(
                                workout: entry.plan.workout,
                                clientEmail: clientEmail,
                                suggestedExercises: suggestedExercises,
                                seedSession: entry.plan.seedSession,
                                previewMode: previewMode,
                                initialDate: selectedDate,
                                isGeneratedWorkout: entry.plan.source == .generated,
                                generatedWarmUpCount: entry.plan.warmUpCount,
                                generatedWorkingSetCount: entry.plan.workingSetCount,
                                scheduledWorkoutID: entry.id
                            ) { EmptyView() }
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.plan.displayTitle)
                                        .font(FWBFont.subheadline.weight(.bold))
                                    Text(entry.completedAt == nil ? "\(entry.plan.sourceLabel) · Planned" : "Completed")
                                        .font(FWBFont.footnote)
                                        .foregroundStyle(Color.fwbMuted)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: entry.completedAt == nil ? "play.circle.fill" : "checkmark.circle.fill")
                                    .foregroundStyle(Color.fwbLime)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Menu {
                            Button("Move to another day", systemImage: "calendar") {
                                movingEntry = entry
                                moveDate = selectedDate
                            }
                            Button("Remove from calendar", systemImage: "trash", role: .destructive) {
                                updateEntries { $0.removeAll { $0.id == entry.id } }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundStyle(Color.fwbLime)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Options for \(entry.plan.displayTitle)")
                    }
                    Divider().overlay(Color.fwbLine.opacity(0.6))
                }
                Button {
                    isLoadingSavedPlans = !previewMode
                    showingPlanPicker = true
                } label: {
                    Label("Add workout to this day", systemImage: "plus")
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(!previewMode && !hasLoadedSchedule)
                if scheduleLoadFailed {
                    Button("Retry loading planned workouts") { scheduleLoadRequest = UUID() }
                        .buttonStyle(FWBSecondaryButtonStyle())
                } else if !previewMode && !hasLoadedSchedule {
                    ProgressView("Loading planned workouts…")
                }
                if let errorMessage {
                    Text(errorMessage).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
                }
                Text("Planned workouts appear here. Your finished sessions stay in Logs, and gym visits stay in check-in.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
            .padding(FWBLayout.pagePadding)
        }
        .observesClientTabDockScroll()
        .background(Color.fwbBackground.ignoresSafeArea())
        .foregroundStyle(Color.fwbWarmWhite)
        .fwbInlinePageTitle(Text("Workout Calendar"))
        .sheet(isPresented: $showingPlanPicker) {
            NavigationStack {
                List {
                    Section("Create for this day") {
                        Button("Custom workout", systemImage: "plus.circle") {
                            add(.custom())
                        }
                        NavigationLink {
                            WorkoutGeneratorView(clientEmail: clientEmail, suggestedExercises: suggestedExercises, plannedDate: selectedDate) { launch in
                                add(.init(launch))
                            }
                        } label: {
                            Label("Generate day workout", systemImage: "sparkles")
                        }
                    }
                    Section("Coach assigned") {
                        ForEach(assignedWorkouts) { workout in
                            Button(workout.title) { add(.init(workout, source: .assigned)) }
                        }
                        if assignedWorkouts.isEmpty { Text("No coach workouts assigned yet.") }
                    }
                    if isLoadingSavedPlans {
                        ProgressView("Loading saved plans…")
                    } else if savedPlansLoadFailed {
                        Button("Retry loading saved plans") { savedPlansLoadRequest = UUID() }
                    }
                    Section("Saved weekly programs") {
                        ForEach(savedPrograms) { program in
                            Button("Schedule full week · \(program.title)") { addWeek(program) }
                                .fontWeight(.semibold)
                            ForEach(program.sessions) { session in
                                Button("\(program.title) · \(session.dayTitle): \(session.launch.title)") {
                                    add(.init(session.launch))
                                }
                            }
                        }
                        if savedPrograms.isEmpty && !isLoadingSavedPlans && !savedPlansLoadFailed {
                            Text("Your saved weekly programs will appear here.")
                        }
                    }
                    Section("Saved single workouts") {
                        ForEach(savedGenerated) { launch in
                            Button(launch.title) { add(.init(launch)) }
                        }
                        if savedGenerated.isEmpty && !isLoadingSavedPlans && !savedPlansLoadFailed {
                            Text("Generate a workout and tap Save plan to use it here.")
                        }
                    }
                    Section("Existing workout logs") {
                        ForEach(historyStore.sessions.filter { session in
                            session.records.contains { !$0.isCardio && $0.exerciseCode.caseInsensitiveCompare("WARMUP") != .orderedSame }
                        }) { session in
                            Button("\(session.workoutTitle.fwbWorkoutDisplayTitle) · \(session.entryDate)") {
                                add(.init(historySession: session))
                            }
                        }
                        if historyStore.sessions.isEmpty {
                            Text("Your completed workouts will appear here.")
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Color.fwbCanvas.ignoresSafeArea())
                .task(id: savedPlansLoadRequest) { await reloadSavedPlans() }
                .navigationTitle("Choose workout")
                .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showingPlanPicker = false } } }
            }
            .withoutClientTabDock()
        }
        .sheet(item: $movingEntry) { entry in
            NavigationStack {
                Form {
                    DatePicker("New date", selection: $moveDate, displayedComponents: .date)
                    Button("Move workout") {
                        updateEntries { items in
                            guard let index = items.firstIndex(where: { $0.id == entry.id }) else { return }
                            items[index].date = dateKey(moveDate)
                        }
                        selectedDate = moveDate
                        month = moveDate
                        movingEntry = nil
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Color.fwbCanvas.ignoresSafeArea())
                .navigationTitle("Move workout")
                .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { movingEntry = nil } } }
            }
        }
        .task(id: scheduleLoadRequest) { await reloadSchedule() }
        .task {
            guard !previewMode else { return }
            await historyStore.loadIfNeeded(email: clientEmail)
            do { try await WorkoutCloudSync.shared.syncSchedule(email: clientEmail) }
            catch { errorMessage = "Your calendar is saved on this device. Cloud sync will retry when you reopen the app." }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbForegroundRefresh)) { _ in
            if !previewMode { Task { await historyStore.reload(email: clientEmail) } }
        }
        .onReceive(NotificationCenter.default.publisher(for: CalendarWorkoutStorage.didChange)) { _ in
            scheduleLoadRequest = UUID()
        }
        .onReceive(NotificationCenter.default.publisher(for: WorkoutCloudSync.savedPlansDidChange)) { _ in
            if showingPlanPicker { savedPlansLoadRequest = UUID() }
        }
    }

    private func monthGrid(completedCounts: [String: Int]) -> some View {
        let plannedByDay = Dictionary(grouping: entries, by: \.date)
        let weekdays = ["M", "T", "W", "T", "F", "S", "S"]
        let firstDay = monthStart
        let leading = leadingDays
        let days = dayCount
        let selection = selectedKey
        return Grid(horizontalSpacing: 5, verticalSpacing: 6) {
            GridRow {
                ForEach(weekdays.indices, id: \.self) { index in
                    Text(weekdays[index])
                        .font(FWBFont.caption.weight(.bold))
                        .foregroundStyle(Color.fwbMuted)
                }
            }
            ForEach(0..<((leading + days + 6) / 7), id: \.self) { week in
                GridRow {
                    ForEach(0..<7, id: \.self) { column in
                        let day = week * 7 + column - leading + 1
                        if (1...days).contains(day) {
                            let date = Calendar.current.date(byAdding: .day, value: day - 1, to: firstDay) ?? firstDay
                            let key = dateKey(date)
                            dayButton(day, date: date, key: key, planned: plannedByDay[key, default: []],
                                      completedCount: completedCounts[key, default: 0], isSelected: key == selection)
                        } else {
                            Color.clear.frame(height: 46).accessibilityHidden(true)
                        }
                    }
                }
            }
        }
    }

    private func dayButton(_ day: Int, date: Date, key: String, planned: [CalendarWorkoutEntry],
                           completedCount: Int, isSelected: Bool) -> some View {
        return Button {
            selectedDate = date
        } label: {
            VStack(spacing: 2) {
                Text("\(day)").font(FWBFont.subheadline.weight(.semibold))
                if !planned.isEmpty || completedCount > 0 {
                    Image(systemName: completedCount > 0 || planned.allSatisfy({ $0.completedAt != nil }) ? "checkmark.circle.fill" : "circle.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(isSelected ? Color.fwbBrandPrimaryInk : Color.fwbLime)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(isSelected ? Color.fwbBrandPrimaryInk : Color.fwbWarmWhite)
            .background(isSelected ? Color.fwbAccentFill : Color.clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(date.formatted(date: .abbreviated, time: .omitted)), \(planned.count) planned workouts, \(completedCount) completed workouts")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("workout.calendar.day.\(key)")
    }

    private func dateKey(_ date: Date) -> String {
        ReadinessCheckIn.localDateKey(for: date, calendar: .current)
    }

    private func changeMonth(_ offset: Int) {
        month = Calendar.current.date(byAdding: .month, value: offset, to: monthStart) ?? month
        selectedDate = monthStart
    }

    private func add(_ plan: CalendarWorkoutPlan) {
        updateEntries { $0.append(.init(date: selectedKey, plan: plan)) }
        showingPlanPicker = false
    }

    private func addWeek(_ program: GeneratedWorkoutProgram) {
        let calendar = Calendar.current
        let daysSinceMonday = (calendar.component(.weekday, from: selectedDate) + 5) % 7
        guard let monday = calendar.date(byAdding: .day, value: -daysSinceMonday, to: selectedDate) else { return }
        updateEntries { items in
            for session in program.sessions {
                guard let date = calendar.date(byAdding: .day, value: session.weekday, to: monday) else { continue }
                let key = dateKey(date)
                let plan = CalendarWorkoutPlan(session.launch)
                guard !items.contains(where: { $0.date == key && $0.plan.sourceID == plan.sourceID }) else { continue }
                items.append(.init(date: key, plan: plan))
            }
        }
        showingPlanPicker = false
    }

    private func updateEntries(_ mutate: (inout [CalendarWorkoutEntry]) -> Void) {
        var next = entries
        mutate(&next)
        if previewMode { entries = next; return }
        do {
            try CalendarWorkoutStorage.save(next, clientEmail: clientEmail)
            entries = next
            errorMessage = nil
            Task { try? await WorkoutCloudSync.shared.syncSchedule(email: clientEmail) }
        } catch {
            errorMessage = "Your calendar change could not be saved. Please try again."
        }
    }

    private func reloadSchedule() async {
        guard !previewMode else { return }
        let request = scheduleLoadRequest
        let email = clientEmail
        scheduleLoadFailed = false
        do {
            let loaded = try await Task.detached(priority: .userInitiated) {
                try CalendarWorkoutStorage.load(clientEmail: email)
            }.value
            guard !Task.isCancelled, scheduleLoadRequest == request else { return }
            entries = loaded
            hasLoadedSchedule = true
        } catch {
            guard !Task.isCancelled, scheduleLoadRequest == request else { return }
            scheduleLoadFailed = true
        }
    }

    private func reloadSavedPlans() async {
        guard !previewMode else { return }
        let request = savedPlansLoadRequest
        let email = clientEmail
        isLoadingSavedPlans = true
        savedPlansLoadFailed = false
        defer {
            if savedPlansLoadRequest == request && !Task.isCancelled { isLoadingSavedPlans = false }
        }
        do {
            let (workouts, programs) = try await Task.detached(priority: .userInitiated) {
                let workouts = try GeneratedWorkoutLaunchStore().load(clientEmail: email).filter { !$0.isArchived }
                let programs = try GeneratedWorkoutProgramStore().load(clientEmail: email)
                return (workouts, programs)
            }.value
            guard !Task.isCancelled, savedPlansLoadRequest == request else { return }
            savedGenerated = workouts
            savedPrograms = programs
        } catch {
            guard !Task.isCancelled, savedPlansLoadRequest == request else { return }
            savedPlansLoadFailed = true
        }
    }
}
