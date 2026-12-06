import Charts
import SwiftUI
import UniformTypeIdentifiers
import Supabase

extension View {
    func clientCloseNavigation(_ showsClose: Bool, accessibilityID: String) -> some View {
        modifier(ClientCloseNavigationModifier(showsClose: showsClose, accessibilityID: accessibilityID))
    }
}

private struct ClientCloseNavigationModifier: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    let showsClose: Bool
    let accessibilityID: String

    func body(content: Content) -> some View {
        content
            .toolbar(showsClose ? .visible : .hidden, for: .navigationBar)
            .toolbarBackground(Color.fwbBackground, for: .navigationBar)
            .navigationBarBackButtonHidden(showsClose)
            .toolbar {
                if showsClose {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            dismiss()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "xmark").accessibilityHidden(true)
                                Text("Close")
                            }
                        }
                        .accessibilityIdentifier(accessibilityID)
                    }
                }
            }
    }
}

private func workoutHistoryMetricColumns(for dynamicTypeSize: DynamicTypeSize) -> [GridItem] {
    Array(repeating: GridItem(.flexible(), spacing: 12), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
}

struct WorkoutHistoryView: View {
    private enum Section: String, CaseIterable {
        case workouts = "Workouts", exercises = "Exercises", health = "Health"
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openClientWorkout) private var openClientWorkout
    @Environment(\.activeWorkoutSessionStore) private var activeWorkoutStore
    @Environment(\.clientNavigationTabIsSelected) private var isSelected
    let clientEmail: String
    let showsCloseButton: Bool
    let showsSavedAnalysis: Bool

    @StateObject private var store = WorkoutHistoryStore()
    @StateObject private var exerciseLibraryStore = ExerciseLibraryStore()
    @ObservedObject private var dailyReadiness: DailyReadinessStore
    @StateObject private var weeklyCheckIn: WeeklyCoachCheckInStore
    @ObservedObject private var healthStore: AppleHealthImportStore
    @State private var exerciseSearch = ""
    @State private var workoutSearch = ""
    @State private var selectedSection: Section = .workouts
    @State private var sortExercisesByUse = false
    @State private var selectedDate = Date()
    @State private var visibleLogMonth = Date()
    @State private var hasDateFilter = false
    @State private var isExportingCSV = false
    @State private var isImportingCSV = false
    @State private var isShowingSavedAnalysis = false
    @State private var exportStatus = ""
    @State private var pendingRepeatSession: WorkoutHistorySession?
    @State private var copyPlan: WorkoutHistoryCopyPlan?
    @State private var isShowingCopiedWorkout = false
    @State private var isRepeatBlocked = false
    @State private var deletionCandidate: WorkoutHistorySession?
    @State private var failedDeletion: WorkoutHistorySession?
    @State private var historyChanged = false
    @State private var isConfirmingDeletion = false
#if DEBUG
    @State private var auditDeletedSessionIDs: Set<String> = []
    @State private var auditDeletionNotice: String?
#endif

    @MainActor init(
        clientEmail: String,
        healthStore: AppleHealthImportStore? = nil,
        dailyReadiness: DailyReadinessStore? = nil,
        showsCloseButton: Bool = false,
        showsSavedAnalysis: Bool = false
    ) {
        self.clientEmail = clientEmail
        self.showsCloseButton = showsCloseButton
        self.showsSavedAnalysis = showsSavedAnalysis
        _healthStore = ObservedObject(wrappedValue: healthStore ?? .shared)
        _dailyReadiness = ObservedObject(
            wrappedValue: dailyReadiness ?? DailyReadinessStore(clientEmail: clientEmail)
        )
        _weeklyCheckIn = StateObject(
            wrappedValue: WeeklyCoachCheckInStore(clientEmail: clientEmail)
        )
    }

    private var isAudit: Bool {
#if DEBUG
        ProcessInfo.processInfo.arguments.contains("--apple-health-history-audit")
            || ProcessInfo.processInfo.arguments.contains("--ui-audit")
            || ProcessInfo.processInfo.environment["FWB_UI_AUDIT"] == "1"
#else
        false
#endif
    }

    private var sessions: [WorkoutHistorySession] {
#if DEBUG
        if isAudit { return WorkoutHistoryAudit.sessions.filter { !auditDeletedSessionIDs.contains($0.id) } }
#endif
        return store.sessions
    }

    private var deletionNotice: String? {
#if DEBUG
        if isAudit { return auditDeletionNotice }
#endif
        return store.deletionNotice
    }

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()
            RadialGradient(colors: [Color.fwbAccentFill.opacity(0.12), .clear], center: .top,
                           startRadius: 0, endRadius: 300)
                .ignoresSafeArea()

            historyContent
        }
        .font(FWBFont.body)
        .fwbInlinePageTitle(Text("Workout History"))
        .clientCloseNavigation(showsCloseButton, accessibilityID: "workout.logs.close")
        .task {
            guard !isAudit else { return }
            async let historyLoad: Void = store.loadIfNeeded(email: clientEmail)
            async let libraryLoad: Void = exerciseLibraryStore.loadIfNeeded()
            async let healthLoad: Void = refreshAppleHealth()
            async let dailyLoad: Void = dailyReadiness.load()
            async let weeklyLoad: Void = weeklyCheckIn.load()
            _ = await (historyLoad, libraryLoad, healthLoad, dailyLoad, weeklyLoad)
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbForegroundRefresh)) { _ in
            guard !isAudit else { return }
            Task { await store.reload(email: clientEmail) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbWorkoutHistoryDidChange)) { _ in
            guard !isAudit else { return }
            historyChanged = true
            if isSelected {
                historyChanged = false
                Task { await store.reload(email: clientEmail) }
            }
        }
        .onChange(of: isSelected) { _, selected in
            guard selected, historyChanged, !isAudit else { return }
            historyChanged = false
            Task { await store.reload(email: clientEmail) }
        }
        .fileExporter(
            isPresented: $isExportingCSV,
            document: WorkoutHistoryCSVDocument(sessions: sessions),
            contentType: .commaSeparatedText,
            defaultFilename: "fwb-workout-history"
        ) { result in
            switch result {
            case .success: exportStatus = "Workout history CSV saved."
            case .failure: exportStatus = "The CSV could not be saved. Please try again."
            }
        }
        .sheet(isPresented: $isImportingCSV) {
            WorkoutCSVImportView(clientEmail: clientEmail)
        }
        .navigationDestination(isPresented: $isShowingSavedAnalysis) {
            WorkoutAnalysisHistoryView(history: store, clientEmail: clientEmail, isPreview: isAudit)
        }
        .alert("Delete workout?", isPresented: $isConfirmingDeletion) {
            Button("Delete workout", role: .destructive) {
                if let deletionCandidate { deleteWorkout(deletionCandidate) }
            }
            Button("Cancel", role: .cancel) { deletionCandidate = nil }
        } message: {
            if let deletionCandidate {
                Text("Delete \(deletionCandidate.workoutTitle.fwbWorkoutDisplayTitle.fwbTitleCased) from \(WorkoutHistoryFormat.date(deletionCandidate.entryDate)), including all logged sets? This cannot be undone.")
            }
        }
        .alert("Couldn’t delete workout", isPresented: Binding(
            get: { store.deletionError != nil },
            set: { if !$0 { store.dismissDeletionError() } }
        )) {
            if let failedDeletion {
                Button("Try again") { deleteWorkout(failedDeletion) }
            }
            Button("Cancel", role: .cancel) { store.dismissDeletionError() }
        } message: { Text(store.deletionError ?? "Please try again.") }
        .alert(activeWorkoutStore?.session == nil ? "Workout Unavailable" : "Workout in Progress",
               isPresented: $isRepeatBlocked) {
            if let session = activeWorkoutStore?.session, let openClientWorkout {
                Button("Resume Workout") { openClientWorkout(.resume(session)) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(activeWorkoutStore?.storageError ?? "Finish your current workout before repeating this one.")
        }
        .confirmingRepeatWorkoutGym(session: $pendingRepeatSession, clientEmail: clientEmail, onConfirm: startRepeat)
        .navigationDestination(isPresented: $isShowingCopiedWorkout) {
            if let copyPlan {
                WorkoutLoggingView(
                    workout: copyPlan.workout,
                    clientEmail: clientEmail,
                    seedSession: copyPlan.session,
                    confirmedRepeatGym: copyPlan.confirmedGym,
                    previewMode: isAudit
                )
                .id(copyPlan.workout.id)
                .fwbInlinePageTitle(Text("Log Workout"))
            }
        }
    }

    @ViewBuilder
    private var historyContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                logsHeader
                logsSearch
                logsTabs
                switch selectedSection {
                case .workouts:
                    WorkoutLogCalendar(
                        sessions: sessions,
                        importedWorkouts: importedWorkouts,
                        selectedDate: $selectedDate,
                        visibleMonth: $visibleLogMonth,
                        hasSelection: $hasDateFilter
                    )
                    if hasDateFilter {
                        Button { hasDateFilter = false } label: {
                            Label("Clear filter", systemImage: "xmark.circle.fill")
                                .font(FWBFont.footnote.weight(.semibold))
                                .foregroundStyle(Color.fwbLime)
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                    }
                    FWBRule(color: Color.fwbLine.opacity(0.6))
                    manualHistory
                case .exercises:
                    exerciseHistoryList
                case .health:
                    appleHealthWorkouts
                    completedCheckIns
                }
            }
            .padding(16)
        }
        .observesClientTabDockScroll()
        .refreshable {
            guard !isAudit else { return }
            async let historyLoad: Void = store.reload(email: clientEmail)
            async let healthLoad: Void = refreshAppleHealth(force: true)
            async let dailyLoad: Void = dailyReadiness.load()
            async let weeklyLoad: Void = weeklyCheckIn.load()
            _ = await (historyLoad, healthLoad, dailyLoad, weeklyLoad)
        }
    }

    private var logsHeader: some View {
        HStack(spacing: 10) {
            Text("Workout History")
                .fwbPageTitleHighlight()
                .font(FWBFont.largeTitle.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Text("\(sessions.count) \(sessions.count == 1 ? "session" : "sessions")")
                .font(FWBFont.caption)
                .foregroundStyle(Color.fwbWorkoutAccent)
            Menu {
                if showsSavedAnalysis {
                    Button("Saved Workout Analysis", systemImage: "chart.bar.xaxis") { isShowingSavedAnalysis = true }
                        .accessibilityIdentifier("profile.workoutAnalysis")
                }
                Button("Download CSV", systemImage: "square.and.arrow.down") { isExportingCSV = true }
                    .disabled(sessions.isEmpty)
                Button("Import workout history CSV", systemImage: "square.and.arrow.up") { isImportingCSV = true }
                Text("Bring in workouts from Hevy, Fitbod, or a compatible CSV export.")
            } label: {
                Image(systemName: "ellipsis")
                    .font(FWBFont.headline)
                    .foregroundStyle(Color.fwbWarmWhite)
                    .frame(width: 44, height: 44)
                    .background(Color.fwbSurface, in: Circle())
                    .overlay { Circle().stroke(Color.fwbLine) }
            }
            .accessibilityLabel("More log actions")
        }
    }

    private var logsSearch: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Color.fwbLime)
            TextField("Search workouts or exercises", text: $workoutSearch)
                .foregroundStyle(Color.fwbWarmWhite)
                .tint(Color.fwbLime)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("workoutHistory.workoutSearch")
            if !workoutSearch.isEmpty {
                Button { workoutSearch = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.fwbMuted)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 14)
        .frame(minHeight: 52)
        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).stroke(Color.fwbLine) }
    }

    private var logsTabs: some View {
        HStack(spacing: 4) {
            ForEach(Section.allCases, id: \.self) { section in
                Button { selectedSection = section } label: {
                    Text(section.rawValue)
                        .font(FWBFont.subheadline.weight(.semibold))
                        .foregroundStyle(selectedSection == section ? Color.fwbBrandPrimaryInk : Color.fwbMuted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selectedSection == section ? Color.fwbAccentFill : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selectedSection == section ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityIdentifier("workoutHistory.tabs")
    }

    @ViewBuilder
    private var completedCheckIns: some View {
        let daily = dailyReadiness.today.flatMap {
            $0.localDate == ReadinessCheckIn.localDateKey() ? $0 : nil
        }
        let weekly = weeklyCheckIn.current

        if daily != nil || weekly != nil {
            VStack(alignment: .leading, spacing: 0) {
                FWBRule(color: Color.fwbLine.opacity(0.6))
                    .padding(.bottom, 12)
                Text("CHECK-INS")
                    .font(FWBFont.caption.weight(.bold))
                    .tracking(1)
                    .foregroundStyle(Color.fwbMuted)
                    .padding(.bottom, 10)

                if let daily {
                    NavigationLink {
                        ReadinessCheckInView(store: dailyReadiness)
                    } label: {
                        CompletedCheckInLogRow(
                            title: "Daily check-in",
                            detail: "Completed today · Returns tomorrow",
                            icon: "face.smiling.fill",
                            accessibilityValue: "Mood \(daily.mood.map(String.init) ?? "not rated") out of 5, energy \(daily.energy) out of 5"
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("logs.checkIns.daily")
                }

                if daily != nil, weekly != nil {
                    FWBRule()
                }

                if let weekly {
                    NavigationLink {
                        WeeklyCoachCheckInView(store: weeklyCheckIn)
                    } label: {
                        CompletedCheckInLogRow(
                            title: "Weekly coach check-in",
                            detail: weekly.hasCoachResponse
                                ? "Coach responded · Resets Monday"
                                : "Completed this week · Resets Monday",
                            icon: "bubble.left.and.bubble.right.fill",
                            accessibilityValue: "Submitted for \(weeklyCheckIn.weekRangeLabel)"
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("logs.checkIns.weekly")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("logs.checkIns")
        }
    }

    @ViewBuilder
    private var manualHistory: some View {
        if isAudit {
            workoutTimeline
        } else {
            switch store.state {
            case .idle, .loading:
                VStack(spacing: 9) {
                    ForEach(0..<4, id: \.self) { _ in
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.fwbLine)
                                .frame(width: 40, height: 12)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.fwbLine)
                                .frame(width: 160, height: 12)
                            Spacer()
                        }
                        .frame(minHeight: 60)
                        FWBRule(color: Color.fwbLine.opacity(0.6))
                    }
                }
                .accessibilityLabel("Loading workout history")
            case .loaded:
                workoutTimeline
            case .failed(let message):
                FWBErrorState(message: message) {
                    Task { await store.reload(email: clientEmail) }
                }
            }
        }
    }

    private var timelineEntries: [WorkoutLogTimelineEntry] {
        let saved = filteredSessions.compactMap { session -> WorkoutLogTimelineEntry? in
            guard let date = WorkoutHistoryFormat.dateValue(session.entryDate) else { return nil }
            return WorkoutLogTimelineEntry(session: session, date: date)
        }
        let health = filteredImportedWorkouts.map(WorkoutLogTimelineEntry.init(health:))
        return (saved + health).sorted { $0.date > $1.date }
    }

    @ViewBuilder
    private var workoutTimeline: some View {
        let entries = timelineEntries
        let exerciseIdentity = historyExerciseIdentity
        if let notice = deletionNotice {
            Label(notice, systemImage: "checkmark.circle")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbLime)
        }
        if !exportStatus.isEmpty {
            Text(exportStatus)
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
        }
        if entries.isEmpty {
            FWBEmptyState(icon: "list.bullet.clipboard", title: "No matching workouts",
                          message: "Clear the search or date filter to see your workout history.")
        } else {
            let calendar = Calendar.current
            let grouped = Dictionary(grouping: entries) { entry in
                calendar.dateInterval(of: .month, for: entry.date)?.start ?? entry.date
            }
            ForEach(grouped.keys.sorted(by: >), id: \.self) { month in
                SwiftUI.Section {
                    ForEach(grouped[month] ?? []) { entry in
                        if let session = entry.session {
                            NavigationLink {
                                WorkoutHistoryDetailView(
                                    session: session, clientEmail: clientEmail,
                                    browsingSessions: filteredSessions,
                                    analysisHistoryStore: store,
                                    exerciseIdentity: exerciseIdentity,
                                    onCopy: copySession,
                                    onDelete: deleteWorkout,
                                    previewMode: isAudit
                                )
                            } label: {
                                WorkoutLogTimelineRow(entry: entry, exerciseIdentity: exerciseIdentity)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button { selectedSection = .health } label: {
                                WorkoutLogTimelineRow(entry: entry, exerciseIdentity: exerciseIdentity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text(month.formatted(.dateTime.month(.wide)).uppercased())
                        .font(FWBFont.caption.weight(.bold))
                        .tracking(1.4)
                        .foregroundStyle(Color.fwbMuted)
                        .padding(.top, 4)
                        .accessibilityAddTraits(.isHeader)
                }
            }
        }
    }

    private func copySession(_ session: WorkoutHistorySession) {
        guard activeWorkoutStore?.session == nil, activeWorkoutStore?.storageError == nil else {
            isRepeatBlocked = true
            return
        }
        pendingRepeatSession = session
    }

    private func startRepeat(_ plan: WorkoutHistoryCopyPlan) {
        guard activeWorkoutStore?.session == nil, activeWorkoutStore?.storageError == nil else {
            isRepeatBlocked = true
            return
        }
        if let openClientWorkout { openClientWorkout(.copy(plan)) }
        else { copyPlan = plan; isShowingCopiedWorkout = true }
    }

    @ViewBuilder
    private var exerciseHistoryList: some View {
        let query = ExerciseNameIdentity.key(for: workoutSearch)
        let results = exerciseResults(matching: query.isEmpty ? nil : query, in: sessions)
            .sorted { left, right in
                if sortExercisesByUse, left.occurrences.count != right.occurrences.count {
                    return left.occurrences.count > right.occurrences.count
                }
                return left.latestDate > right.latestDate
            }
        HStack {
            Text("Exercise history")
                .font(FWBFont.headline.weight(.semibold))
                .foregroundStyle(Color.fwbWarmWhite)
            Spacer()
            Picker("Sort exercises", selection: $sortExercisesByUse) {
                Text("Recent").tag(false)
                Text("Most used").tag(true)
            }
            .tint(Color.fwbLime)
        }
        if results.isEmpty {
            WorkoutExerciseSearchEmptyState(query: workoutSearch)
        } else {
            ForEach(results) { result in
                NavigationLink {
                    WorkoutExerciseHistoryDetailView(result: result)
                } label: {
                    WorkoutExerciseSearchResultCard(result: result, showsCode: false)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var savedWorkoutLogs: some View {
        Text(hasDateFilter ? selectedDate.formatted(.dateTime.weekday(.wide).month(.wide).day()) : "Saved training logs")
            .font(FWBFont.headline)
            .padding(.top, 4)
        Button { isImportingCSV = true } label: {
            Label("Import workout history CSV", systemImage: "square.and.arrow.up")
                .font(FWBFont.subheadline.weight(.bold))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(WorkoutHistoryFilterButtonStyle(isPrimary: false))
        .accessibilityIdentifier("workoutHistory.importCSV")
        Text("Bring in workouts from Hevy, Fitbod, or a compatible CSV export.")
            .font(FWBFont.footnote)
            .foregroundStyle(Color.fwbMuted)
        if let notice = deletionNotice {
            Label(notice, systemImage: "checkmark.circle")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbLime)
                .accessibilityAddTraits(.updatesFrequently)
        }
        WorkoutExerciseSearchField(text: $exerciseSearch)

        if sessions.isEmpty {
            FWBEmptyState(
                icon: "list.bullet.clipboard",
                title: "No workouts logged yet",
                message: "Saved workouts will appear here after you record your first set."
            )
        } else if filteredSessions.isEmpty {
            FWBEmptyState(
                icon: "magnifyingglass",
                title: "No matching logs",
                message: hasDateFilter && workoutSearch.isEmpty
                    ? "No workout log saved for this date. Choose a filled date or show all logs."
                    : "No workouts match that date or search. Clear the filters to see your saved logs."
            )
        } else if normalizedExerciseSearch.isEmpty {
            if !recentExerciseResults.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Recent exercise history")
                        .font(FWBFont.headline.weight(.bold))
                        .foregroundStyle(Color.fwbWarmWhite)
                    Text("Tap an exercise to see saved sets, progress, and weights by gym.")
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                    ForEach(recentExerciseResults) { result in
                        NavigationLink {
                            WorkoutExerciseHistoryDetailView(result: result)
                        } label: {
                            WorkoutExerciseSearchResultCard(result: result)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .accessibilityIdentifier("workoutHistory.recentExercises")
            }
            WorkoutHistorySessionDeck(
                sessions: filteredSessions,
                clientEmail: clientEmail,
                deletingSessionID: store.deletingSessionID,
                allowsDeletion: true,
                exerciseIdentity: historyExerciseIdentity,
                copyWorkout: copySession,
                deleteWorkout: { session in
                    deletionCandidate = session
                    isConfirmingDeletion = true
                }
            )
        } else if exerciseSearchResults.isEmpty {
            WorkoutExerciseSearchEmptyState(query: exerciseSearch)
        } else {
            HStack {
                Text("Exercise results")
                    .font(FWBFont.footnote.bold())
                    .foregroundStyle(Color.fwbLime)
                Spacer()
                Text("\(exerciseSearchResults.count)")
                    .font(FWBFont.footnote.bold())
                    .foregroundStyle(Color.fwbMuted)
            }

            ForEach(exerciseSearchResults) { result in
                NavigationLink {
                    WorkoutExerciseHistoryDetailView(result: result)
                } label: {
                    WorkoutExerciseSearchResultCard(result: result)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Local Health data belongs only to the account using this device, never a
    /// different client whose Logs a coach opens.
    private var healthAccount: SignedInAccount? {
        guard !isAudit || ProcessInfo.processInfo.arguments.contains("--apple-health-history-audit"),
              let account = healthStore.account,
              account.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                == clientEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        else { return nil }
        return account
    }

    private var importedWorkouts: [AppleHealthImportedWorkout] {
        guard healthAccount != nil, healthStore.selectedCategories.contains(.workouts) else { return [] }
        return healthStore.snapshot?.workouts ?? []
    }

    private var filteredImportedWorkouts: [AppleHealthImportedWorkout] {
        let search = workoutSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return importedWorkouts.filter { workout in
            let matchesDate = !hasDateFilter || Calendar.current.isDate(workout.startedAt, inSameDayAs: selectedDate)
            return matchesDate && (search.isEmpty
                || workout.activityType.localizedStandardContains(search)
                || workout.sourceName.localizedStandardContains(search))
        }.sorted { $0.startedAt > $1.startedAt }
    }

    @ViewBuilder
    private var appleHealthWorkouts: some View {
        if let account = healthAccount {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Label("Apple Health workouts", systemImage: "heart.fill")
                        .font(FWBFont.headline)
                    Spacer()
                    Text("\(filteredImportedWorkouts.count)")
                        .font(FWBFont.footnote.bold())
                        .foregroundStyle(Color.fwbMuted)
                }
                Text("Completed workouts from the last 30 days. Only available measurements are shown.")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)

                if !healthStore.selectedCategories.contains(.workouts) {
                    Text("Connect Apple Health to see workouts recorded by Apple Watch and other Health apps here.")
                        .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                } else if healthStore.isWorking && importedWorkouts.isEmpty {
                    ProgressView("Checking Apple Health…")
                        .font(FWBFont.footnote).tint(Color.fwbLime)
                } else if importedWorkouts.isEmpty {
                    Text("No readable workouts yet. Record a workout in Apple Watch or a connected app and allow GRUNTR to read workouts in Apple Health.")
                        .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                } else if filteredImportedWorkouts.isEmpty {
                    Text("No Apple Health workouts match this date or workout search.")
                        .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                } else {
                    ForEach(filteredImportedWorkouts) { workout in
                        AppleHealthWorkoutRow(workout: workout)
                        FWBRule(color: Color.fwbLine.opacity(0.6))
                    }
                }

                NavigationLink {
                    AppleHealthImportSettingsView(account: account, store: healthStore)
                } label: {
                    Label("Apple Health settings", systemImage: "gearshape")
                        .font(FWBFont.footnote.bold())
                }
                .foregroundStyle(Color.fwbLime)
                .accessibilityIdentifier("workoutHistory.appleHealthSettings")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("workoutHistory.appleHealthWorkouts")
        }
    }

    private func refreshAppleHealth(force: Bool = false) async {
        guard healthAccount != nil else { return }
        await healthStore.refresh(force: force)
    }

    private func deleteWorkout(_ session: WorkoutHistorySession) {
#if DEBUG
        if isAudit {
            // The UI audit uses only the synthetic records below. Never invoke
            // the store, outbox or backend from this confirmation path.
            auditDeletedSessionIDs.insert(session.id)
            auditDeletionNotice = "Workout deleted from your logs."
            deletionCandidate = nil
            return
        }
#endif
        guard !isAudit else { return }
        failedDeletion = session
        Task {
            if await store.delete(session, email: clientEmail) {
                failedDeletion = nil
                deletionCandidate = nil
            }
        }
    }

    private var historyFilters: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Search workout").font(FWBFont.caption.weight(.bold))
                TextField("Workout A, chest press…", text: $workoutSearch)
                    .font(FWBFont.body)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).stroke(Color.fwbLine, lineWidth: 1) }
                    .accessibilityIdentifier("workoutHistory.workoutSearch")
            }
            HStack(spacing: 12) {
                Button("Show all logs") {
                    hasDateFilter = false
                    workoutSearch = ""
                    exerciseSearch = ""
                }
                .buttonStyle(WorkoutHistoryFilterButtonStyle(isPrimary: false))
                Button("Download CSV") { isExportingCSV = true }
                    .buttonStyle(WorkoutHistoryFilterButtonStyle(isPrimary: true))
                    .disabled(sessions.isEmpty)
            }
            if !exportStatus.isEmpty {
                Text(exportStatus)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .foregroundStyle(Color.fwbMuted)
    }

    private var filteredSessions: [WorkoutHistorySession] {
        let search = workoutSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let exerciseQuery = ExerciseNameIdentity.key(for: search)
        let exerciseIdentity = exerciseQuery.isEmpty ? nil : historyExerciseIdentity
        return sessions.filter { session in
            let matchesDate = !hasDateFilter || WorkoutHistoryFormat.dateValue(session.entryDate).map {
                Calendar.current.isDate($0, inSameDayAs: selectedDate)
            } == true
            guard matchesDate else { return false }
            guard !search.isEmpty else { return true }
            return session.workoutTitle.fwbWorkoutDisplayTitle.localizedStandardContains(search)
                || session.workoutTitle.localizedStandardContains(search)
                || (session.gymName?.localizedStandardContains(search) ?? false)
                || session.records.contains { record in
                    record.exerciseName.localizedStandardContains(search)
                        || record.exerciseCode.localizedStandardContains(search)
                        || (record.notes?.localizedStandardContains(search) ?? false)
                        || (exerciseIdentity.map {
                            matchesExerciseSearch(exerciseQuery, name: record.exerciseName, using: $0)
                        } ?? false)
                }
        }
    }

    private var historyExerciseIdentity: ExerciseHistoryIdentity {
        ExerciseHistoryIdentity(approvedExercises: exerciseLibraryStore.exercises)
    }

    private func matchesExerciseSearch(_ query: String, name: String, using identity: ExerciseHistoryIdentity) -> Bool {
        !query.isEmpty && identity.searchLabels(for: name).contains {
            ExerciseNameIdentity.displayKey(for: $0).contains(query)
                || ExerciseNameIdentity.key(for: $0).contains(query)
        }
    }

    private var normalizedExerciseSearch: String {
        ExerciseNameIdentity.key(for: exerciseSearch)
    }

    private var exerciseSearchResults: [WorkoutExerciseSearchResult] {
        guard !normalizedExerciseSearch.isEmpty else { return [] }
        return exerciseResults(matching: normalizedExerciseSearch)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var recentExerciseResults: [WorkoutExerciseSearchResult] {
        Array(exerciseResults(matching: nil)
            .sorted { $0.latestDate > $1.latestDate }
            .prefix(3))
    }

    private func exerciseResults(matching query: String?, in sourceSessions: [WorkoutHistorySession]? = nil) -> [WorkoutExerciseSearchResult] {
        let exerciseIdentity = historyExerciseIdentity
        let lookup = WorkoutHistoryExerciseLookup(approvedExercises: exerciseLibraryStore.exercises)
        let namedOccurrences = (sourceSessions ?? filteredSessions).flatMap { session in
            session.exercises(using: exerciseIdentity).compactMap { exercise -> (key: String, occurrence: WorkoutExerciseOccurrence)? in
                if let query, !matchesExerciseSearch(query, name: exercise.name, using: exerciseIdentity),
                   !exercise.records.contains(where: {
                       matchesExerciseSearch(query, name: $0.exerciseName, using: exerciseIdentity)
                           || ExerciseNameIdentity.key(for: $0.exerciseCode).contains(query)
                   }) { return nil }
                let key = exerciseIdentity.key(for: exercise.name)
                return (key.isEmpty ? ExerciseNameIdentity.key(for: exercise.code) : key,
                        WorkoutExerciseOccurrence(session: session, exercise: exercise))
            }
        }

        let grouped = Dictionary(grouping: namedOccurrences) { $0.key }

        return grouped.compactMap { _, entries in
            guard let first = entries.first else { return nil }
            return WorkoutExerciseSearchResult(
                name: first.occurrence.exercise.name,
                code: first.occurrence.exercise.code,
                occurrences: entries.map(\.occurrence).sorted { $0.session.entryDate > $1.session.entryDate },
                imageURL: lookup.imageURL(for: first.occurrence.exercise.name),
                muscleAssetName: lookup.muscleAssetName(for: first.occurrence.exercise.name)
            )
        }
    }
}

private struct WorkoutHistoryExerciseLookup {
    private let approvedByKey: [String: ApprovedExercise]

    init(approvedExercises: [ApprovedExercise]) {
        approvedByKey = ExerciseNameIdentity.catalogEntriesByName(approvedExercises)
    }

    func imageURL(for name: String) -> URL? {
        let key = ExerciseNameIdentity.key(for: name)
        guard let raw = approvedByKey[key]?.imageURL,
              let url = URL(string: raw), url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              host.hasSuffix(".supabase.co") || host == "benjaminbenz.com",
              ExerciseMediaURL.isBrandedCard(url) else { return nil }
        return url
    }

    func muscleAssetName(for name: String) -> String? {
        let key = ExerciseNameIdentity.key(for: name)
        return ExerciseMuscleHighlight.assetName(for: name, primaryMuscle: approvedByKey[key]?.primaryMuscle)
    }
}

private struct CompletedCheckInLogRow: View {
    let title: String
    let detail: String
    let icon: String
    let accessibilityValue: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(FWBFont.title3.weight(.semibold))
                .foregroundStyle(Color.fwbLime)
                .frame(width: 42, height: 42)
                .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                Text(detail)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)
            Image(systemName: "checkmark.circle.fill")
                .font(FWBFont.title3)
                .foregroundStyle(Color.fwbLime)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(accessibilityValue)
        .accessibilityHint("View or update this check-in")
    }
}

private struct WorkoutExerciseOccurrence: Identifiable {
    let session: WorkoutHistorySession
    let exercise: WorkoutHistoryExercise

    var id: String { "\(session.id)|\(exercise.id)" }
}

private struct WorkoutExerciseSearchResult: Identifiable {
    let name: String
    let code: String
    let occurrences: [WorkoutExerciseOccurrence]
    let imageURL: URL?
    let muscleAssetName: String?

    init(name: String, code: String, occurrences: [WorkoutExerciseOccurrence],
         imageURL: URL? = nil, muscleAssetName: String? = nil) {
        self.name = name
        self.code = code
        self.occurrences = occurrences
        self.imageURL = imageURL
        self.muscleAssetName = muscleAssetName
    }

    var id: String { name.lowercased() }
    var totalSets: Int { occurrences.reduce(0) { $0 + $1.exercise.workingRecords.count } }
    var totalVolume: Double { occurrences.reduce(0) { $0 + $1.exercise.totalVolume } }
    var latestDate: String { occurrences.first?.session.entryDate ?? "" }
}

private struct WorkoutExerciseSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(FWBFont.subheadline.weight(.bold))
                .foregroundStyle(Color.fwbLime)

            TextField("Search exercises you’ve done", text: $text)
                .foregroundStyle(Color.fwbWarmWhite)
                .tint(Color.fwbLime)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.fwbMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear exercise search")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 50)
        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.fwbLine, lineWidth: 1) }
        .accessibilityIdentifier("workoutHistory.exerciseSearch")
    }
}

private struct WorkoutExerciseSearchEmptyState: View {
    let query: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(FWBFont.title2.bold())
                .foregroundStyle(Color.fwbLime)
            Text("No exercise matches")
                .font(FWBFont.headline.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
            Text("Nothing in your workout history matches “\(query)”.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
    }
}

private struct WorkoutExerciseSearchResultCard: View {
    let result: WorkoutExerciseSearchResult
    var showsCode = true

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Group {
                if let imageURL = result.imageURL {
                    ExerciseBrandedArtwork(
                        urls: [ExerciseMediaURL.thumbnail(for: imageURL), imageURL].compactMap { $0 },
                        isBranded: true
                    )
                } else if let asset = result.muscleAssetName {
                    Image(asset).resizable().scaledToFill()
                } else {
                    Image(systemName: "dumbbell")
                        .font(FWBFont.title3.weight(.bold))
                        .foregroundStyle(Color.fwbBrandPrimaryInk)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.fwbAccentFill)
                }
            }
            .frame(width: 68, height: 68)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                if showsCode && !result.code.isEmpty {
                    Text(result.code.uppercased())
                        .font(FWBFont.footnote.bold())
                        .foregroundStyle(Color.fwbLime)
                }
                Text(result.name.fwbTitleCased)
                    .font(FWBFont.title3.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .multilineTextAlignment(.leading)
                Text(
                    "Last done \(WorkoutHistoryFormat.date(result.latestDate)) · "
                        + "\(result.occurrences.count) workouts · \(result.totalSets) sets"
                )
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(FWBFont.footnote.bold())
                .foregroundStyle(Color.fwbLime)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { FWBRule(color: Color.fwbLine.opacity(0.6)) }
        .accessibilityElement(children: .combine)
    }
}

struct WorkoutExerciseHistoryScreen: View {
    let exerciseName: String
    let sessions: [WorkoutHistorySession]
    var showsProgress = true
    var showsSessions = true
    var heroMedia: ExerciseMedia? = nil
    var exerciseIdentity = ExerciseHistoryIdentity()

    var body: some View {
        let occurrences = sessions.compactMap { session -> WorkoutExerciseOccurrence? in
            guard let exercise = session.exercises(using: exerciseIdentity).first(where: {
                exerciseIdentity.matches($0.name, exerciseName)
            }) else { return nil }
            return WorkoutExerciseOccurrence(session: session, exercise: exercise)
        }
        .sorted { $0.session.entryDate > $1.session.entryDate }

        WorkoutExerciseHistoryDetailView(result: WorkoutExerciseSearchResult(
            name: exerciseIdentity.canonicalName(for: exerciseName),
            code: occurrences.first?.exercise.code ?? "",
            occurrences: occurrences
        ), showsProgress: showsProgress, showsSessions: showsSessions, heroMedia: heroMedia)
        .withoutClientTabDock()
    }
}

private struct WorkoutExerciseHistoryDetailView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let result: WorkoutExerciseSearchResult
    var showsProgress = true
    var showsSessions = true
    var heroMedia: ExerciseMedia? = nil
    @State private var selectedGym = "All gyms"

    private var gymNames: [String] {
        Array(Set(result.occurrences.map { gymLabel(for: $0) }))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var filteredOccurrences: [WorkoutExerciseOccurrence] {
        selectedGym == "All gyms" ? result.occurrences : result.occurrences.filter {
            gymLabel(for: $0) == selectedGym
        }
    }

    private var workingRecords: [WorkoutHistoryRecord] {
        filteredOccurrences.flatMap { $0.exercise.workingRecords }
    }

    private var bestWeight: Double {
        workingRecords.map(\.weightUsed).max() ?? 0
    }

    private var bestEstimatedOneRepMax: Double {
        workingRecords.compactMap { record -> Double? in
            guard record.weightUsed > 0, let reps = record.reps, reps > 0 else { return nil }
            return record.weightUsed * (1 + reps / 30)
        }.max() ?? 0
    }

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if let heroMedia, heroMedia.hasVisual {
                        ExerciseGuideArtwork(media: heroMedia)
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text(showsProgress && !showsSessions ? "Exercise progress" : "Exercise history")
                            .font(FWBFont.footnote.bold())
                            .foregroundStyle(Color.fwbLime)
                        Text(result.name.fwbTitleCased)
                            .font(FWBFont.title.weight(.bold))
                            .foregroundStyle(Color.fwbWarmWhite)
                        if let heroMedia, !heroMedia.primaryMuscle.isEmpty {
                            Text("Primary: \(heroMedia.primaryMuscle)")
                                .font(FWBFont.footnote)
                                .foregroundStyle(Color.fwbMuted)
                        }
                        if let heroMedia, !heroMedia.equipment.isEmpty {
                            Text("Equipment: \(heroMedia.equipment)")
                                .font(FWBFont.footnote)
                                .foregroundStyle(Color.fwbMuted)
                        }
                    }

                    if gymNames.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                gymFilter("All gyms")
                                ForEach(gymNames, id: \.self) { gym in gymFilter(gym) }
                            }
                        }
                        .accessibilityIdentifier("workoutHistory.exerciseGymFilter")
                    }

                    if showsProgress {
                    LazyVGrid(columns: workoutHistoryMetricColumns(for: dynamicTypeSize), spacing: 12) {
                        WorkoutHistoryMetric(title: "Workouts", value: "\(filteredOccurrences.count)")
                        WorkoutHistoryMetric(title: "Working sets", value: "\(workingRecords.count)")
                        WorkoutHistoryMetric(
                            title: "Volume",
                            value: WorkoutHistoryFormat.weight(filteredOccurrences.reduce(0) { $0 + $1.exercise.totalVolume })
                        )
                        WorkoutHistoryMetric(title: "Best weight", value: bestWeight > 0 ? WorkoutHistoryFormat.weight(bestWeight) : "—")
                        WorkoutHistoryMetric(title: "Best est. 1RM", value: bestEstimatedOneRepMax > 0 ? WorkoutHistoryFormat.weight(bestEstimatedOneRepMax) : "—")
                    }
                    .frame(maxWidth: .infinity)
                    FWBRule(color: Color.fwbLine.opacity(0.6))

                    ExerciseProgressChart(points: progressPoints)

                    if selectedGym == "All gyms", gymNames.count > 1 {
                        gymComparison
                    }
                    }

                    if showsSessions {
                    HStack {
                        Text("Session history")
                            .font(FWBFont.title3.weight(.bold))
                            .foregroundStyle(Color.fwbWarmWhite)
                        Spacer()
                        Text("\(filteredOccurrences.count) sessions")
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                    }

                    if filteredOccurrences.isEmpty {
                        FWBEmptyState(icon: "clock.arrow.circlepath", title: "No sessions yet",
                            message: "Saved sets for this exercise will appear here.")
                    }
                    ForEach(Array(filteredOccurrences.enumerated()), id: \.element.id) { index, occurrence in
                        WorkoutExerciseOccurrenceSection(occurrence: occurrence, initiallyExpanded: index == 0)
                    }
                    }
                }
                .padding(16)
            }
            .observesClientTabDockScroll()
        }
        .fwbInlinePageTitle(Text("Exercise History"))
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
    }

    private func gymLabel(for occurrence: WorkoutExerciseOccurrence) -> String {
        occurrence.exercise.gymName ?? occurrence.session.gymName ?? "Gym not recorded"
    }

    private func gymFilter(_ gym: String) -> some View {
        Button {
            selectedGym = gym
        } label: {
            Text(gym)
                .font(FWBFont.footnote.weight(.semibold))
                .foregroundStyle(selectedGym == gym ? Color.black : Color.fwbWarmWhite)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(selectedGym == gym ? Color.fwbAccentFill : Color.fwbSurface,
                    in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selectedGym == gym ? .isSelected : [])
    }

    private var gymComparison: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("By gym")
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 18) {
                    ForEach(gymNames, id: \.self) { gym in
                        let gymSessions = result.occurrences.filter { gymLabel(for: $0) == gym }
                        let gymRecords = gymSessions.flatMap { $0.exercise.workingRecords }
                        VStack(alignment: .leading, spacing: 9) {
                            Label(gym, systemImage: "mappin.and.ellipse")
                                .font(FWBFont.subheadline.weight(.bold))
                                .foregroundStyle(Color.fwbLime)
                            Text("\(gymSessions.count) sessions · \(gymRecords.count) sets")
                                .font(FWBFont.footnote)
                                .foregroundStyle(Color.fwbMuted)
                            Text("Best: \(WorkoutHistoryFormat.weight(gymRecords.map(\.weightUsed).max() ?? 0))")
                                .font(FWBFont.footnote.weight(.semibold))
                            if let latest = gymSessions.first {
                                Text("Last: \(WorkoutHistoryFormat.date(latest.session.entryDate))")
                                    .font(FWBFont.footnote)
                                    .foregroundStyle(Color.fwbMuted)
                            }
                        }
                        .frame(width: 210, alignment: .leading)
                    }
                }
            }
        }
    }

    private var progressPoints: [ExerciseProgressPoint] {
        filteredOccurrences.compactMap { occurrence in
            guard let date = WorkoutHistoryFormat.dateValue(occurrence.session.entryDate) else { return nil }

            let completedRecords = occurrence.exercise.records.filter {
                $0.countsTowardWorkingMetrics && ($0.weightUsed > 0 || ($0.reps ?? 0) > 0)
            }
            guard !completedRecords.isEmpty else { return nil }

            let maxWeight = completedRecords.map(\.weightUsed).max() ?? 0
            let estimatedOneRepMax = completedRecords.map { record in
                guard record.weightUsed > 0, let reps = record.reps, reps > 0 else { return 0 }
                return record.weightUsed * (1 + reps / 30)
            }
            .max() ?? 0

            return ExerciseProgressPoint(
                id: occurrence.id,
                date: date,
                maxWeight: maxWeight,
                estimatedOneRepMax: estimatedOneRepMax,
                volume: occurrence.exercise.totalVolume
            )
        }
        .sorted { $0.date < $1.date }
    }
}

private struct ExerciseProgressPoint: Identifiable {
    let id: String
    let date: Date
    let maxWeight: Double
    let estimatedOneRepMax: Double
    let volume: Double
}

private struct ExerciseProgressChart: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    enum Metric: String, CaseIterable, Identifiable {
        case maxWeight = "Max weight"
        case estimatedOneRepMax = "Est. 1RM"
        case volume = "Volume"

        var id: String { rawValue }

        var label: String {
            switch self {
            case .maxWeight: return "Max weight"
            case .estimatedOneRepMax: return "Estimated one-rep max"
            case .volume: return "Workout volume"
            }
        }
    }

    let points: [ExerciseProgressPoint]

    @State private var metric: Metric = .maxWeight

    private var adaptiveControlLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Progress")
                        .font(FWBFont.footnote.bold())
                        .foregroundStyle(Color.fwbLime)
                    Text("Strength trend")
                        .font(FWBFont.title3.weight(.bold))

                }

                Spacer()

                if let personalBest {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("Personal best")
                            .font(FWBFont.footnote.bold())
                            .foregroundStyle(Color.fwbMuted)
                        Text(WorkoutHistoryFormat.weight(personalBest))
                            .font(FWBFont.headline.weight(.bold))
                            .foregroundStyle(Color.fwbWarmWhite)
                    }
                }
            }

            adaptiveControlLayout {
                ForEach(Metric.allCases) { option in
                    Button {
                        metric = option
                    } label: {
                        Text(option.rawValue)
                            .font(FWBFont.footnote.bold())
                            .foregroundStyle(metric == option ? Color.black : Color.fwbWarmWhite)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .frame(minHeight: 44)
                            .background(metric == option ? Color.fwbAccentFill : Color.fwbSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.fwbLine, lineWidth: 1) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.label)
                    .accessibilityValue(metric == option ? "Selected" : "Not selected")
                    .accessibilityAddTraits(metric == option ? .isSelected : [])
                }
            }

            if displayPoints.isEmpty {
                Text(emptyStateMessage)
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                    .multilineTextAlignment(.center)
            } else {
                Chart(displayPoints) { point in
                    AreaMark(
                        x: .value("Date", point.date),
                        y: .value(metric.label, value(for: point))
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.fwbLime.opacity(0.28), Color.fwbLime.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("Date", point.date),
                        y: .value(metric.label, value(for: point))
                    )
                    .foregroundStyle(Color.fwbLime)
                    .lineStyle(StrokeStyle(lineWidth: 3))

                    PointMark(
                        x: .value("Date", point.date),
                        y: .value(metric.label, value(for: point))
                    )
                    .foregroundStyle(Color.fwbLime)
                    .symbolSize(48)
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(Color.fwbLine.opacity(0.4))
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                            .foregroundStyle(Color.fwbMuted)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(Color.fwbLine.opacity(0.4))
                        AxisValueLabel()
                            .foregroundStyle(Color.fwbMuted)
                    }
                }
                .frame(height: 190)
                .accessibilityLabel("\(metric.label) progress chart")
                .accessibilityValue(chartAccessibilityValue)

                Text(displayPoints.count == 1 ? "Add another workout to see your trend line." : "Based on \(displayPoints.count) logged workouts.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
        }
        .padding(.bottom, 10)
        .overlay(alignment: .bottom) { FWBRule(color: Color.fwbLine.opacity(0.6)) }
        .animation(.easeOut(duration: 0.18), value: metric)
    }

    private var personalBest: Double? {
        let values = displayPoints.map(value(for:))
        guard let best = values.max(), best > 0 else { return nil }
        return best
    }

    private var displayPoints: [ExerciseProgressPoint] {
        points.filter { value(for: $0) > 0 }
    }

    private var emptyStateMessage: String {
        if points.isEmpty {
            return "Log weight and reps to start your progress chart."
        }

        switch metric {
        case .maxWeight, .estimatedOneRepMax:
            return "Log weight and reps to track this strength metric."
        case .volume:
            return "Log weight and reps to track workout volume."
        }
    }

    private var chartAccessibilityValue: String {
        guard let best = personalBest else { return "No recorded values" }
        return "\(displayPoints.count) workouts. Personal best \(WorkoutHistoryFormat.weight(best))."
    }

    private func value(for point: ExerciseProgressPoint) -> Double {
        switch metric {
        case .maxWeight: return point.maxWeight
        case .estimatedOneRepMax: return point.estimatedOneRepMax
        case .volume: return point.volume
        }
    }
}

private struct WorkoutExerciseOccurrenceSection: View {
    let occurrence: WorkoutExerciseOccurrence
    @State private var isExpanded: Bool

    init(occurrence: WorkoutExerciseOccurrence, initiallyExpanded: Bool = false) {
        self.occurrence = occurrence
        _isExpanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { isExpanded.toggle() }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(WorkoutHistoryFormat.date(occurrence.session.entryDate))
                            .font(FWBFont.headline.weight(.bold))
                            .foregroundStyle(Color.fwbWarmWhite)
                        Label(occurrence.exercise.gymName ?? occurrence.session.gymName ?? "Gym not recorded",
                              systemImage: "mappin.and.ellipse")
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                        Text(occurrence.session.workoutTitle.fwbWorkoutDisplayTitle.fwbTitleCased)
                            .font(FWBFont.footnote.weight(.semibold))
                            .foregroundStyle(Color.fwbLime)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(Color.fwbMuted)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(WorkoutHistoryFormat.date(occurrence.session.entryDate)), \(occurrence.exercise.records.count) sets")
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")

            if isExpanded {
                FWBRule()
                if occurrence.exercise.isCardio {
                    ForEach(Array(occurrence.exercise.records.enumerated()), id: \.offset) { _, record in
                        WorkoutHistorySetRow(record: record)
                    }
                } else {
                    HStack(spacing: 8) {
                        Text("SET").frame(width: 38, alignment: .leading)
                        Text("TYPE").frame(width: 72, alignment: .leading)
                        Text("WEIGHT").frame(maxWidth: .infinity, alignment: .trailing)
                        Text("REPS").frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(FWBFont.caption2.bold())
                    .foregroundStyle(Color.fwbMuted)

                    ForEach(Array(occurrence.exercise.records.enumerated()), id: \.offset) { _, record in
                        HStack(spacing: 8) {
                            Text(record.isWarmUp ? "W\(record.warmUpOrdinal ?? 1)" : "\(record.setNumber)")
                                .frame(width: 38, alignment: .leading)
                            Text(record.resolvedSetType.compactTitle)
                                .frame(width: 72, alignment: .leading)
                            Text(WorkoutHistoryFormat.number(record.weightUsed))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            Text(record.reps.map(WorkoutHistoryFormat.number) ?? "—")
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .font(FWBFont.footnote.monospacedDigit())
                        .foregroundStyle(Color.fwbWarmWhite)
                        .padding(.vertical, 5)
                        Divider().overlay(Color.fwbLine)
                    }
                    HStack {
                        Text("Session volume")
                            .foregroundStyle(Color.fwbMuted)
                        Spacer()
                        Text(WorkoutHistoryFormat.weight(occurrence.exercise.totalVolume))
                            .foregroundStyle(Color.fwbWarmWhite)
                    }
                    .font(FWBFont.footnote.weight(.semibold))
                }
                let notes = occurrence.exercise.records.compactMap(\.notes)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !notes.isEmpty {
                    Label(notes.joined(separator: " · "), systemImage: "note.text")
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 10)
        .overlay(alignment: .bottom) { FWBRule(color: Color.fwbLine.opacity(0.6)) }
    }
}

private struct WorkoutLogTimelineEntry: Identifiable {
    enum ID: Hashable {
        // Match the store's grouping when older records share a session
        // UUID but have different dates or titles.
        case saved(sessionID: UUID?, entryDate: String, title: String)
        case health(UUID)
    }

    let id: ID
    let date: Date
    let session: WorkoutHistorySession?
    let health: AppleHealthImportedWorkout?

    init(session: WorkoutHistorySession, date: Date) {
        id = .saved(sessionID: session.sessionID, entryDate: session.entryDate, title: session.workoutTitle)
        self.date = date
        self.session = session
        health = nil
    }

    init(health: AppleHealthImportedWorkout) {
        id = .health(health.id)
        date = health.startedAt
        session = nil
        self.health = health
    }
}

private struct WorkoutLogTimelineRow: View {
    let entry: WorkoutLogTimelineEntry
    let exerciseIdentity: ExerciseHistoryIdentity

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 2) {
                Text(entry.date.formatted(.dateTime.day()))
                    .font(FWBFont.title3.weight(.semibold))
                    .foregroundStyle(entry.session == nil ? Color.fwbWarmWhite : Color.fwbHeading)
                Text(entry.date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                    .font(FWBFont.caption2)
                    .foregroundStyle(Color.fwbMuted)
            }
            .frame(width: 40)
            VStack(alignment: .leading, spacing: 4) {
                if let session = entry.session {
                    Text(session.workoutTitle.fwbWorkoutDisplayTitle.fwbTitleCased
                         + (session.gymName.map { " · \($0)" } ?? ""))
                        .font(FWBFont.subheadline.weight(.semibold))
                        .foregroundStyle(Color.fwbHeading)
                    Text("\(session.exercises(using: exerciseIdentity).count) exercises · \(session.strengthSetCount) sets · \(Int(session.totalVolume.rounded()).formatted()) lb")
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                } else if let health = entry.health {
                    HStack(spacing: 4) {
                        Image(systemName: "heart.fill").foregroundStyle(Color.pink)
                        Text(health.activityType.fwbTitleCased)
                            .foregroundStyle(Color.fwbWarmWhite)
                    }
                    .font(FWBFont.subheadline.weight(.semibold))
                    Text("\(health.sourceName) · \(Int((health.durationSeconds / 60).rounded())) min"
                         + (health.activeCalories.map { " · \(Int($0.rounded())) kcal" } ?? ""))
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(FWBFont.caption.weight(.bold))
                .foregroundStyle(Color.fwbLime)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { FWBRule(color: Color.fwbLine.opacity(0.6)) }
        .accessibilityElement(children: .combine)
    }
}

private struct WorkoutLogCalendar: View {
    let sessions: [WorkoutHistorySession]
    let importedWorkouts: [AppleHealthImportedWorkout]
    @Binding var selectedDate: Date
    @Binding var visibleMonth: Date
    @Binding var hasSelection: Bool
    @State private var showsMonth = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
    private let weekdayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    private var calendar: Calendar {
        var value = Calendar.current
        value.firstWeekday = 2
        return value
    }

    private var monthStart: Date {
        calendar.dateInterval(of: .month, for: visibleMonth)?.start ?? calendar.startOfDay(for: visibleMonth)
    }

    private var dayCount: Int {
        calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 30
    }

    private var leadingSpaces: Int {
        (calendar.component(.weekday, from: monthStart) - calendar.firstWeekday + 7) % 7
    }

    private var sessionCounts: [Date: Int] {
        sessions.reduce(into: [:]) { counts, session in
            guard let date = WorkoutHistoryFormat.dateValue(session.entryDate) else { return }
            counts[calendar.startOfDay(for: date), default: 0] += 1
        }
    }

    private var healthCounts: [Date: Int] {
        importedWorkouts.reduce(into: [:]) { counts, workout in
            counts[calendar.startOfDay(for: workout.startedAt), default: 0] += 1
        }
    }

    private var weekStart: Date {
        let today = Date()
        let reference = calendar.isDate(today, equalTo: monthStart, toGranularity: .month) ? today : monthStart
        return calendar.dateInterval(of: .weekOfYear, for: reference)?.start ?? monthStart
    }

    var body: some View {
        let counts = sessionCounts
        let health = healthCounts
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(monthStart.formatted(.dateTime.month(.wide).year()))
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if showsMonth {
                    monthButton("Previous month", icon: "chevron.left", offset: -1)
                    monthButton("Next month", icon: "chevron.right", offset: 1)
                }
                Button { showsMonth.toggle() } label: {
                    HStack(spacing: 2) {
                        Text(showsMonth ? "Week" : "Month")
                        Image(systemName: showsMonth ? "chevron.up" : "chevron.down")
                    }
                    .font(FWBFont.caption.weight(.semibold))
                    .foregroundStyle(Color.fwbLime)
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showsMonth ? "Show week" : "Show month")
            }

            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(weekdayNames, id: \.self) { weekday in
                    Text(weekday)
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }

                if showsMonth {
                    ForEach(0..<leadingSpaces, id: \.self) { _ in
                        Color.clear.frame(height: 52).accessibilityHidden(true)
                    }
                    ForEach(1...dayCount, id: \.self) { day in
                        if let date = calendar.date(byAdding: .day, value: day - 1, to: monthStart) {
                            dayButton(date, count: counts[calendar.startOfDay(for: date), default: 0],
                                      healthCount: health[calendar.startOfDay(for: date), default: 0])
                        }
                    }
                } else {
                    ForEach(0..<7, id: \.self) { offset in
                        if let date = calendar.date(byAdding: .day, value: offset, to: weekStart) {
                            dayButton(date, count: counts[calendar.startOfDay(for: date), default: 0],
                                      healthCount: health[calendar.startOfDay(for: date), default: 0])
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("workoutHistory.dateFilter")
    }

    private func monthButton(_ label: String, icon: String, offset: Int) -> some View {
        Button {
            guard let nextMonth = calendar.date(byAdding: .month, value: offset, to: monthStart) else { return }
            visibleMonth = nextMonth
        } label: {
            Image(systemName: icon)
                .font(FWBFont.subheadline.weight(.bold))
                .foregroundStyle(Color.fwbLime)
                .frame(width: 38, height: 38)
                .background(Color.fwbCard, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func dayButton(_ date: Date, count: Int, healthCount: Int) -> some View {
        let isSelected = (hasSelection && calendar.isDate(date, inSameDayAs: selectedDate))
            || (!hasSelection && calendar.isDateInToday(date))
        return Button {
            selectedDate = date
            hasSelection = true
        } label: {
            VStack(spacing: 4) {
                Text(date.formatted(.dateTime.day()))
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbWarmWhite)
                HStack(spacing: 3) {
                    if count > 0 { Circle().fill(Color.fwbAccentFill).frame(width: 7, height: 7) }
                    if healthCount > 0 {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(Color.fwbMuted)
                    }
                }
                .frame(height: 9)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(isSelected ? Color.fwbAccentFill.opacity(0.13) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).stroke(isSelected ? Color.fwbAccentFill : Color.clear) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
        .accessibilityValue("\(count) saved workouts, \(healthCount) Apple Health workouts")
        .accessibilityHint("Show logs from this date")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct WorkoutHistoryHeading: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let sessionCount: Int

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 6) {
                Text("Training logs")
                    .font(FWBFont.caption.weight(.bold))
                    .foregroundStyle(Color.fwbMuted)
                Text("Saved logs")
                    .font(FWBFont.largeTitle.weight(.bold))
                    .foregroundStyle(Color.fwbHeading)
            }
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Text(sessionCount == 0 ? "No logs yet" : "\(sessionCount) \(sessionCount == 1 ? "session" : "sessions")")
                .font(FWBFont.caption.weight(.bold))
                .foregroundStyle(Color.fwbMuted)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.fwbSurface, in: Capsule())
        }
        .padding(.bottom, 4)
    }
}

private struct WorkoutHistorySessionDeck: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    let sessions: [WorkoutHistorySession]
    let clientEmail: String
    let deletingSessionID: String?
    let allowsDeletion: Bool
    let exerciseIdentity: ExerciseHistoryIdentity
    let copyWorkout: (WorkoutHistorySession) -> Void
    let deleteWorkout: (WorkoutHistorySession) -> Void

    private var safeIndex: Int { min(index, max(0, sessions.count - 1)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Past workouts")
                        .font(FWBFont.caption.weight(.bold))
                        .foregroundStyle(Color.fwbMuted)
                    Text("Workout \(safeIndex + 1) of \(sessions.count)")
                        .font(FWBFont.subheadline.weight(.bold))
                        .foregroundStyle(Color.fwbWarmWhite)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                Spacer(minLength: 0)
                deckButton("Previous workout", icon: "arrow.left", step: -1)
                deckButton("Next workout", icon: "arrow.right", step: 1)
            }
            if sessions.indices.contains(safeIndex) {
                WorkoutHistorySessionCard(session: sessions[safeIndex], clientEmail: clientEmail, deletingSessionID: deletingSessionID,
                                          allowsDeletion: allowsDeletion, exerciseIdentity: exerciseIdentity,
                                          copyWorkout: copyWorkout, deleteWorkout: deleteWorkout)
                    .id(sessions[safeIndex].id)
                    .accessibilityIdentifier("workoutHistory.sessionCard")
            }
            if sessions.count > 1 {
                Text("Use the arrows to browse your workouts")
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
            }
        }
        .onChange(of: sessions.map(\.id)) { _ in index = 0 }
    }

    private func deckButton(_ label: String, icon: String, step: Int) -> some View {
        Button { move(step) } label: {
            Image(systemName: icon)
                .font(FWBFont.body.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
                .frame(width: 44, height: 44)
                .background(Color.fwbCard, in: Circle())
                .overlay { Circle().stroke(Color.fwbLine, lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .disabled(sessions.count < 2)
        .opacity(sessions.count < 2 ? 0.4 : 1)
        .accessibilityLabel(label)
    }

    private func move(_ step: Int) {
        guard sessions.count > 1 else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            index = (safeIndex + step + sessions.count) % sessions.count
        }
    }
}

private struct WorkoutHistorySessionCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isSharingCard = false
    let session: WorkoutHistorySession
    let clientEmail: String
    let deletingSessionID: String?
    let allowsDeletion: Bool
    let exerciseIdentity: ExerciseHistoryIdentity
    let copyWorkout: (WorkoutHistorySession) -> Void
    let deleteWorkout: (WorkoutHistorySession) -> Void

    private var canCopyWorkout: Bool {
        session.records.contains {
            !$0.isCardio && $0.exerciseCode.caseInsensitiveCompare("WARMUP") != .orderedSame
        }
    }

    private var isComplete: Bool { session.records.contains { $0.completedAt != nil } }
    private var exerciseCount: Int { session.exercises(using: exerciseIdentity).count }
    private var shareText: String {
        "\(session.workoutTitle.fwbWorkoutDisplayTitle.fwbTitleCased)\(session.gymName.map { " · \($0)" } ?? "") · \(WorkoutHistoryFormat.date(session.entryDate))\n"
            + "\(exerciseCount) exercises · \(session.strengthSetCount) working sets · \(WorkoutHistoryFormat.weight(session.totalVolume)) volume\n"
            + FWBBrand.productName
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 10) {
                    statusBadge
                    Spacer(minLength: 8)
                    dateLabel
                }
                VStack(alignment: .leading, spacing: 8) {
                    statusBadge
                    dateLabel
                }
            }
            Text(session.workoutTitle.fwbWorkoutDisplayTitle.fwbTitleCased + (session.gymName.map { " · \($0)" } ?? ""))
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
                .fixedSize(horizontal: false, vertical: true)
            Text(isComplete ? "Workout completed" : "Workout saved")
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbMuted)

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2),
                spacing: 0
            ) {
                if session.isCardioOnly {
                    cardMetric("Duration", "\(WorkoutHistoryFormat.number(session.totalCardioMinutes)) min")
                    cardMetric("Distance", session.totalCardioDistance > 0 ? "\(WorkoutHistoryFormat.number(session.totalCardioDistance)) mi" : "—")
                    cardMetric("Calories", session.totalCardioCalories > 0 ? WorkoutHistoryFormat.number(session.totalCardioCalories) : "—")
                } else {
                    cardMetric("Exercises", "\(exerciseCount)")
                    cardMetric("Volume", WorkoutHistoryFormat.weight(session.totalVolume))
                    cardMetric("Working sets", "\(session.strengthSetCount)")
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    viewExercises
                    Spacer(minLength: 0)
                    if canCopyWorkout { copyWorkoutButton }
                    shareWorkout
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 16) {
                        viewExercises
                        Spacer(minLength: 0)
                        if canCopyWorkout { copyWorkoutButton }
                    }
                    shareWorkout
                }
                VStack(alignment: .leading, spacing: 4) {
                    viewExercises
                    if canCopyWorkout { copyWorkoutButton }
                    shareWorkout
                }
            }
            Divider().overlay(Color.fwbLine)
            Button(role: .destructive) { deleteWorkout(session) } label: {
                HStack(spacing: 8) {
                    if deletingSessionID == session.id { ProgressView().tint(Color.fwbRed) }
                    else { Image(systemName: "trash") }
                    Text(deletingSessionID == session.id ? "Deleting workout…" : "Delete workout")
                }
                .font(FWBFont.subheadline.weight(.semibold))
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.fwbRed)
            .disabled(!allowsDeletion || deletingSessionID != nil || WorkoutHistoryDeletionTarget(session) == nil)
            .accessibilityLabel("Delete \(session.workoutTitle.fwbWorkoutDisplayTitle.fwbTitleCased) from your workout logs")
            .accessibilityHint("Asks for confirmation before deleting this workout and its logged sets.")
            .accessibilityIdentifier("workoutHistory.deleteWorkout")
            if allowsDeletion && WorkoutHistoryDeletionTarget(session) == nil {
                Text("Pull down to refresh this log before deleting it.")
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $isSharingCard) {
            ProgressShareOptions(summary: .savedWorkout(session,
                exercises: ProgressShareExercise.rows(from: session.exercises(using: exerciseIdentity))),
                isSavedWorkout: true)
        }
    }

    private var dateLabel: some View {
        Text(WorkoutHistoryFormat.date(session.entryDate))
            .font(FWBFont.subheadline.weight(.bold))
            .foregroundStyle(Color.fwbMuted)
    }

    private var statusBadge: some View {
        let savedFill = colorScheme == .dark ? Color(red: 236 / 255, green: 238 / 255, blue: 232 / 255) : .fwbSurfaceSoft
        return Text(isComplete ? "Completed" : "Saved")
            .font(FWBFont.caption.weight(.bold))
            .foregroundStyle(isComplete || colorScheme == .dark ? Color.fwbBrandPrimaryInk : Color.fwbInk)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isComplete ? Color.fwbAccentFill : savedFill, in: Capsule())
    }

    private func cardMetric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(FWBFont.headline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Color.fwbWarmWhite)
            Text(title)
                .font(FWBFont.caption.weight(.bold))
                .foregroundStyle(Color.fwbMuted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private var viewExercises: some View {
        NavigationLink {
            WorkoutHistoryDetailView(session: session, clientEmail: clientEmail, exerciseIdentity: exerciseIdentity)
        } label: {
            HStack(spacing: 6) {
                Text("View Exercises").underline(color: Color.fwbLime)
                Image(systemName: "arrow.right")
            }
            .font(FWBFont.subheadline.weight(.bold))
            .foregroundStyle(Color.fwbWarmWhite)
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
    }

    private var shareWorkout: some View {
        Menu {
            Button("Share Workout Card…", systemImage: "photo") { isSharingCard = true }
            ShareLink(item: shareText) { Label("Share Summary…", systemImage: "square.and.arrow.up") }
        } label: {
            Text("Share workout")
                .font(FWBFont.subheadline.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
                .underline(color: Color.fwbLime)
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
    }

    private var copyWorkoutButton: some View {
        Button { copyWorkout(session) } label: {
            Text("Repeat Workout")
                .font(FWBFont.subheadline.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
                .underline(color: Color.fwbLime)
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Repeat \(session.workoutTitle.fwbWorkoutDisplayTitle.fwbTitleCased)")
        .accessibilityHint("Confirm your gym and start a fresh workout with these exercises.")
        .accessibilityIdentifier("workoutHistory.copyWorkout")
    }
}

struct WorkoutHistoryDetailView: View {
    @Environment(\.clientTabDockBottomClearance) private var dockBottomClearance
    @Environment(\.activeWorkoutSessionStore) private var activeWorkoutStore
    @Environment(\.openClientWorkout) private var openClientWorkout
    @Environment(\.dismiss) private var dismiss
    let session: WorkoutHistorySession
    let clientEmail: String?
    let browsingSessions: [WorkoutHistorySession]
    let onCopy: ((WorkoutHistorySession) -> Void)?
    let onDelete: ((WorkoutHistorySession) -> Void)?
    private let exerciseIdentity: ExerciseHistoryIdentity
    private let usesCoachCards: Bool
    private let previewMode: Bool
    private let correctionService: WorkoutHistoryCorrectionService
    private let analysisHistoryStore: WorkoutHistoryStore?
    @StateObject private var fallbackAnalysisHistoryStore = WorkoutHistoryStore()
    @State private var currentSession: WorkoutHistorySession
    @State private var currentIndex: Int
    @State private var selectedSet: WorkoutHistoryEditSelection?
    @State private var isConfirmingDelete = false
    @State private var isRenamingWorkout = false
    @State private var isSavingWorkoutTitle = false
    @State private var workoutTitleDraft = ""
    @State private var workoutTitleError: String?
    @State private var squadShareSelection: SquadWorkoutShareSelection?
    @State private var squadSharingUnavailable = false
    @State private var isRepeatBlocked = false
    @State private var routineDraft: WorkoutHistoryRoutineDraft?
    @State private var recentlySavedRoutine: GeneratedWorkoutLaunch?
    @State private var isShowingPlannedRoutines = false
    @State private var isSharingCard = false

    private var squadShareOwner: UUID? {
        guard let clientEmail, canEditSavedSession,
              let user = AppConfiguration.supabase.auth.currentSession?.user,
              user.email?.caseInsensitiveCompare(clientEmail) == .orderedSame else { return nil }
        return user.id
    }

    private var canEditSavedSession: Bool {
        guard let sessionID = currentSession.sessionID else { return true }
        return activeWorkoutStore?.session?.id != sessionID
    }

    private var canRenameSavedSession: Bool {
        guard let clientEmail, canEditSavedSession, currentSession.sessionID != nil else { return false }
        let signedInEmail = AppConfiguration.supabase.auth.currentSession?.user.email?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return signedInEmail == clientEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var canUseWorkoutActions: Bool {
        onCopy != nil && clientEmail != nil && !usesCoachCards && canEditSavedSession &&
            (previewMode || squadShareOwner != nil)
    }

    private var canAnalyzeWorkout: Bool {
        clientEmail != nil && !usesCoachCards && canEditSavedSession &&
            (previewMode || squadShareOwner != nil) && WorkoutAnalysis.canAnalyze(currentSession)
    }

    private func loadWorkoutAnalysis() async -> WorkoutAnalysis? {
        guard canAnalyzeWorkout, let clientEmail else { return nil }
        let session = currentSession
        #if DEBUG
        if previewMode {
            return WorkoutAnalysis(session: session, exerciseIdentity: exerciseIdentity,
                                   history: WorkoutHistoryAudit.sessions, historyComplete: true)
        }
        #endif
        let store = analysisHistoryStore ?? fallbackAnalysisHistoryStore
        if analysisHistoryStore == nil, !store.hasCompleteHistory {
            await store.reload(email: clientEmail)
        }
        guard canAnalyzeWorkout, currentSession.id == session.id else { return nil }
        return WorkoutAnalysis(session: session, exerciseIdentity: exerciseIdentity, history: store.sessions,
                               historyComplete: store.hasCompleteHistory)
    }

    private var canRepeatWorkout: Bool {
        canUseWorkoutActions && currentSession.records.contains {
            (!$0.isCardio || $0.resolvedSetType == .timed) &&
                $0.exerciseCode.caseInsensitiveCompare("WARMUP") != .orderedSame
        }
    }

    private var routineExerciseNames: [String] {
        canUseWorkoutActions ? currentSession.plannedRoutineExerciseNames(using: exerciseIdentity) : []
    }

    @MainActor init(
        session: WorkoutHistorySession,
        clientEmail: String? = nil,
        browsingSessions: [WorkoutHistorySession] = [],
        analysisHistoryStore: WorkoutHistoryStore? = nil,
        exerciseIdentity: ExerciseHistoryIdentity = ExerciseHistoryIdentity(),
        onCopy: ((WorkoutHistorySession) -> Void)? = nil,
        onDelete: ((WorkoutHistorySession) -> Void)? = nil,
        usesCoachCards: Bool = false,
        previewMode: Bool = false,
        correctionService: WorkoutHistoryCorrectionService? = nil
    ) {
        self.session = session
        self.clientEmail = clientEmail
        self.browsingSessions = browsingSessions
        self.analysisHistoryStore = analysisHistoryStore
        self.exerciseIdentity = exerciseIdentity
        self.onCopy = onCopy
        self.onDelete = onDelete
        self.usesCoachCards = usesCoachCards
        self.previewMode = previewMode
        self.correctionService = correctionService ?? SupabaseWorkoutHistoryCorrectionService()
        _currentSession = State(initialValue: session)
        _currentIndex = State(initialValue: browsingSessions.firstIndex(of: session) ?? 0)
    }

    var body: some View {
        let exercises = currentSession.exercises(using: exerciseIdentity)
        ZStack {
            Color.fwbBackground.ignoresSafeArea()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if browsingSessions.count > 1 {
                        HStack {
                            Text("Workout \(currentIndex + 1) of \(browsingSessions.count)")
                                .font(FWBFont.footnote.weight(.semibold))
                                .foregroundStyle(Color.fwbMuted)
                            Spacer()
                            Button { browse(-1) } label: {
                                Image(systemName: "arrow.left").frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("Previous workout")
                            Button { browse(1) } label: {
                                Image(systemName: "arrow.right").frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("Next workout")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.fwbWarmWhite)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(currentSession.records.contains { $0.completedAt != nil } ? "Completed" : "Saved")
                            .font(FWBFont.caption.weight(.bold))
                            .foregroundStyle(Color.fwbBrandPrimaryInk)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.fwbAccentFill, in: Capsule())
                        Text(WorkoutHistoryFormat.date(currentSession.entryDate))
                            .font(FWBFont.footnote.bold())
                            .foregroundStyle(Color.fwbLime)
                        HStack(alignment: .top, spacing: 8) {
                            Text(currentSession.workoutTitle.fwbWorkoutDisplayTitle.fwbTitleCased)
                                .font(FWBFont.title.weight(.bold))
                                .foregroundStyle(Color.fwbWarmWhite)
                            if canRenameSavedSession {
                                Button {
                                    workoutTitleDraft = currentSession.workoutTitle
                                    isRenamingWorkout = true
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(FWBFont.subheadline.weight(.bold))
                                        .foregroundStyle(Color.fwbLime)
                                        .frame(width: 44, height: 44)
                                }
                                .buttonStyle(.plain)
                                .disabled(isSavingWorkoutTitle)
                                .accessibilityLabel("Edit workout title")
                                .accessibilityIdentifier("workoutHistory.editTitle")
                            }
                        }
                        if let sharedGymName {
                            Label(sharedGymName, systemImage: "mappin.and.ellipse")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.fwbLime)
                        }
                    }

                    historySection { WorkoutHistorySummary(session: currentSession, exerciseCount: exercises.count) }

                    if canAnalyzeWorkout {
                        WorkoutAnalysisButton(identifier: "workoutHistory.analyze", makeAnalysis: loadWorkoutAnalysis)
                    }

                    if clientEmail != nil && !canEditSavedSession {
                        Text("This workout is still active. Correct its sets in Workouts before finishing.")
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                    }

                    if !currentSession.sessionWarmUpExercises.isEmpty {
                        if !usesCoachCards { FWBRule() }
                        historySection {
                            VStack(alignment: .leading, spacing: 9) {
                                Label("Warm-up", systemImage: "flame").font(FWBFont.headline)
                                    .accessibilityAddTraits(.isHeader)
                                ForEach(currentSession.sessionWarmUpExercises, id: \.setNumber) { record in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(record.exerciseName).font(FWBFont.subheadline.weight(.semibold))
                                        if let summary = record.notes, !summary.isEmpty {
                                            Text(summary).font(FWBFont.caption).foregroundStyle(Color.fwbMuted)
                                        }
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .foregroundStyle(Color.fwbWarmWhite)
                        }
                    }

                    ForEach(exercises) { exercise in
                        VStack(alignment: .leading, spacing: 14) {
                            if !usesCoachCards { FWBRule() }
                            historySection {
                                WorkoutHistoryExerciseCard(
                                    exercise: exercise,
                                    showsGym: sharedGymName == nil,
                                    groupsSets: !usesCoachCards,
                                    onEdit: clientEmail == nil || !canEditSavedSession ? nil : { record in
                                        selectedSet = WorkoutHistoryEditSelection(record: record)
                                    }
                                )
                            }
                        }
                    }
                }
                .padding(16)
            }
            .observesClientTabDockScroll(hasPinnedBottomControls: canRepeatWorkout || !routineExerciseNames.isEmpty || squadShareOwner != nil)
        }
        .fwbInlinePageTitle(Text("Workout Log"))
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .toolbar {
            if onDelete != nil || squadShareOwner != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if squadShareOwner != nil {
                            Button("Share Workout Card…", systemImage: "photo") { isSharingCard = true }
                            ShareLink(item: currentSession.savedWorkoutShareSummary(exerciseCount: exercises.count)) {
                                Text("Share summary")
                            }
                        }
                        if onDelete != nil {
                            Button("Delete workout", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("More workout actions")
                }
            }
        }
        .safeAreaInset(edge: .bottom) { workoutActions }
        .alert(activeWorkoutStore?.session == nil ? "Workout Unavailable" : "Workout in Progress",
               isPresented: $isRepeatBlocked) {
            if let session = activeWorkoutStore?.session, let openClientWorkout {
                Button("Resume Workout") { openClientWorkout(.resume(session)) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(activeWorkoutStore?.storageError ?? "Finish your current workout before repeating this one.")
        }
        .sheet(item: $routineDraft, onDismiss: {
            if recentlySavedRoutine != nil { isShowingPlannedRoutines = true }
        }) { draft in
            SaveWorkoutRoutineSheet(draft: draft, onSave: saveRoutine)
        }
        .navigationDestination(isPresented: $isShowingPlannedRoutines) {
            if let clientEmail, let recentlySavedRoutine {
                PlannedRoutinesView(clientEmail: clientEmail, previewMode: previewMode, recentlySavedRoutine: recentlySavedRoutine)
            }
        }
        .confirmationDialog("Delete this workout?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete workout", role: .destructive) {
                onDelete?(currentSession)
                dismiss()
            }
        } message: {
            Text("This removes the workout and its logged sets. This cannot be undone.")
        }
        .alert("Edit Workout Title", isPresented: $isRenamingWorkout) {
            TextField("Workout title", text: $workoutTitleDraft)
            Button("Cancel", role: .cancel) {}
            Button("Save") { renameWorkout() }
        } message: {
            Text("Give this workout a name you can find in Logs.")
        }
        .alert("Couldn’t Change Workout Title", isPresented: Binding(
            get: { workoutTitleError != nil },
            set: { if !$0 { workoutTitleError = nil } }
        )) {
            Button("OK") { workoutTitleError = nil }
        } message: {
            Text(workoutTitleError ?? "Please try again.")
        }
        .sheet(item: $squadShareSelection) { SquadWorkoutShareSheet(selection: $0) }
        .sheet(isPresented: $isSharingCard) {
            ProgressShareOptions(summary: .savedWorkout(currentSession,
                exercises: ProgressShareExercise.rows(from: exercises)), isSavedWorkout: true)
        }
        .alert("Squad sharing unavailable", isPresented: $squadSharingUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Only completed workouts saved to your account can be shared to Squad.")
        }
        .sheet(item: $selectedSet) { selection in
            if let clientEmail {
                WorkoutHistorySetEditor(
                    record: selection.record,
                    clientEmail: clientEmail,
                    correctionService: correctionService
                ) { corrected in
                    currentSession = WorkoutHistorySession(
                        entryDate: currentSession.entryDate,
                        workoutTitle: currentSession.workoutTitle,
                        records: currentSession.records.map { $0.rowID == corrected.rowID ? corrected : $0 }
                    )
                    NotificationCenter.default.post(name: .fwbForegroundRefresh, object: nil)
                }
            }
        }
    }

    @ViewBuilder private var workoutActions: some View {
        if canRepeatWorkout || !routineExerciseNames.isEmpty || squadShareOwner != nil {
            VStack(spacing: 8) {
                if canRepeatWorkout {
                    Button(action: repeatWorkout) {
                        VStack(spacing: 2) {
                            Text("Repeat Workout").font(FWBFont.subheadline.weight(.bold))
                            Text("Confirm your gym to start.").font(FWBFont.footnote)
                        }
                        .multilineTextAlignment(.center)
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .accessibilityIdentifier("workoutHistory.copyWorkout")
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { secondaryWorkoutActions(wrapsText: false) }
                    VStack(spacing: 8) { secondaryWorkoutActions(wrapsText: true) }
                }
            }
            .padding(.horizontal, FWBLayout.pagePadding)
            .padding(.vertical, 8)
            .background(Color.fwbBackground)
            .padding(.bottom, dockBottomClearance)
        }
    }

    @ViewBuilder private func secondaryWorkoutActions(wrapsText: Bool) -> some View {
        if !routineExerciseNames.isEmpty {
            Button {
                recentlySavedRoutine = nil
                routineDraft = WorkoutHistoryRoutineDraft(
                    workoutTitle: currentSession.workoutTitle.fwbWorkoutDisplayTitle,
                    exerciseNames: routineExerciseNames
                )
            } label: {
                Text("Save as Routine")
                    .fixedSize(horizontal: !wrapsText, vertical: false)
            }
            .buttonStyle(FWBSecondaryButtonStyle())
            .accessibilityIdentifier("workoutHistory.saveRoutine")
        }
        if let owner = squadShareOwner {
            Button {
                if let session = currentSession.sessionID, currentSession.records.contains(where: { $0.completedAt != nil }) {
                    squadShareSelection = SquadWorkoutShareSelection(session: session, owner: owner)
                } else {
                    squadSharingUnavailable = true
                }
            } label: {
                Text("Share to Squad")
                    .fixedSize(horizontal: !wrapsText, vertical: false)
            }
            .buttonStyle(FWBSecondaryButtonStyle())
        }
    }

    private func repeatWorkout() {
        guard canRepeatWorkout else { return }
        guard activeWorkoutStore?.session == nil, activeWorkoutStore?.storageError == nil else {
            isRepeatBlocked = true
            return
        }
        onCopy?(currentSession)
    }

    private func saveRoutine(_ routine: GeneratedWorkoutLaunch) throws {
        guard canUseWorkoutActions, let clientEmail else { throw GeneratedWorkoutLaunchStore.StoreError.missingClient }
        if !previewMode {
            try GeneratedWorkoutLaunchStore().save(routine, clientEmail: clientEmail)
            NotificationCenter.default.post(name: WorkoutCloudSync.savedPlansDidChange, object: nil)
            Task { try? await WorkoutCloudSync.shared.syncPlans(email: clientEmail) }
        }
        recentlySavedRoutine = routine
    }

    @ViewBuilder
    private func historySection<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if usesCoachCards { content().fwbCard() }
        else { content() }
    }

    private var sharedGymName: String? {
        guard let gym = currentSession.records.compactMap(\.gymName).first,
              currentSession.records.allSatisfy({ $0.gymName == gym })
        else { return nil }
        return gym
    }

    private func renameWorkout() {
        guard let clientEmail, canRenameSavedSession else { return }
        let cleaned = workoutTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            workoutTitleError = "Enter a workout title."
            return
        }
        guard cleaned != currentSession.workoutTitle else { return }
        isSavingWorkoutTitle = true
        Task {
            do {
                currentSession = try await SupabaseWorkoutTitleService().rename(currentSession, email: clientEmail, to: String(cleaned.prefix(80)))
                NotificationCenter.default.post(name: .fwbWorkoutHistoryDidChange, object: nil)
            } catch {
                workoutTitleError = "The title could not be saved. Check your connection and refresh Logs before trying again."
            }
            isSavingWorkoutTitle = false
        }
    }

    private func browse(_ step: Int) {
        guard browsingSessions.count > 1 else { return }
        currentIndex = (currentIndex + step + browsingSessions.count) % browsingSessions.count
        currentSession = browsingSessions[currentIndex]
        selectedSet = nil
    }
}

private struct WorkoutHistoryRoutineDraft: Identifiable {
    let id = UUID()
    let createdAt = Date()
    let workoutTitle: String
    let exerciseNames: [String]

    var suggestedName: String {
        let title = workoutTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let shortened = String(String.UnicodeScalarView(title.unicodeScalars.prefix(GeneratedWorkoutLaunch.maximumRoutineTitleLength)))
        return shortened.isEmpty ? "Workout Routine" : shortened
    }
}

private struct SaveWorkoutRoutineSheet: View {
    @Environment(\.dismiss) private var dismiss
    let draft: WorkoutHistoryRoutineDraft
    let onSave: (GeneratedWorkoutLaunch) throws -> Void
    @State private var name: String
    @State private var errorMessage: String?

    init(draft: WorkoutHistoryRoutineDraft, onSave: @escaping (GeneratedWorkoutLaunch) throws -> Void) {
        self.draft = draft
        self.onSave = onSave
        _name = State(initialValue: draft.suggestedName)
    }

    private var cleanedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var nameIsTooLong: Bool { cleanedName.unicodeScalars.count > GeneratedWorkoutLaunch.maximumRoutineTitleLength }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Routine name", text: $name)
                        .textInputAutocapitalization(.words)
                        .accessibilityIdentifier("workoutHistory.routineName")
                    if nameIsTooLong {
                        Text("Use \(GeneratedWorkoutLaunch.maximumRoutineTitleLength) characters or fewer.")
                            .foregroundStyle(Color.fwbRed)
                    }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Color.fwbRed)
                    }
                } footer: {
                    Text("Save the exercises in their current order. Find the routine in Workout → My Routines.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fwbBackground)
            .fwbInlinePageTitle(Text("Save as Routine"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(cleanedName.isEmpty || nameIsTooLong)
                        .accessibilityIdentifier("workoutHistory.confirmSaveRoutine")
                }
            }
        }
        .tint(Color.fwbLime)
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard let routine = GeneratedWorkoutLaunch(
            routineTitle: cleanedName, exerciseNames: draft.exerciseNames, createdAt: draft.createdAt, id: draft.id
        ) else { return }
        do {
            try onSave(routine)
            dismiss()
        } catch {
            errorMessage = "This routine couldn’t be saved. Please try again."
        }
    }
}

extension WorkoutHistorySession {
    func plannedRoutineExerciseNames(using exerciseIdentity: ExerciseHistoryIdentity) -> [String] {
        let eligible = records.filter {
            (!$0.isCardio || $0.resolvedSetType == .timed) &&
                !$0.exerciseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                $0.exerciseCode.caseInsensitiveCompare("WARMUP") != .orderedSame
        }
        let source = WorkoutHistorySession(entryDate: entryDate, workoutTitle: workoutTitle, records: eligible)
        return source.exercises(using: exerciseIdentity).map(\.name)
    }

    var savedWorkoutShareSummary: String {
        savedWorkoutShareSummary(exerciseCount: exercises.count)
    }

    fileprivate func savedWorkoutShareSummary(exerciseCount: Int) -> String {
        "\(workoutTitle.fwbWorkoutDisplayTitle.fwbTitleCased) · \(WorkoutHistoryFormat.date(entryDate))\n"
            + "\(exerciseCount) exercises · \(strengthSetCount) sets · \(Int(totalVolume.rounded()).formatted()) lb\n\(FWBBrand.productName)"
    }
}

private struct WorkoutHistoryEditSelection: Identifiable {
    let id = UUID()
    let record: WorkoutHistoryRecord
}

private struct WorkoutHistorySetEditor: View {
    @Environment(\.dismiss) private var dismiss
    let record: WorkoutHistoryRecord
    let clientEmail: String
    let correctionService: WorkoutHistoryCorrectionService
    let onSaved: (WorkoutHistoryRecord) -> Void

    @State private var weightText: String
    @State private var repsText: String
    @State private var notesText: String
    @State private var caloriesText: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(
        record: WorkoutHistoryRecord,
        clientEmail: String,
        correctionService: WorkoutHistoryCorrectionService,
        onSaved: @escaping (WorkoutHistoryRecord) -> Void
    ) {
        self.record = record
        self.clientEmail = clientEmail
        self.correctionService = correctionService
        self.onSaved = onSaved
        _weightText = State(initialValue: WorkoutHistoryFormat.number(record.weightUsed))
        _repsText = State(initialValue: record.reps.map(WorkoutHistoryFormat.number) ?? "")
        _notesText = State(initialValue: record.isCardio ? record.cardioDetails.notes : record.notes ?? "")
        _caloriesText = State(initialValue: record.isCardio ? record.cardioDetails.calories : "")
    }

    private var weightValue: Double? { Double(weightText.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var repsValue: Double? {
        let value = repsText.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : Double(value)
    }
    private var caloriesValue: Double? {
        let value = caloriesText.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : Double(value)
    }
    private var savedNotes: String? {
        let cardio = CardioLogCodec.parseDetails(record.notes)
        let value = record.isCardio
            ? CardioLogCodec.buildNotes(calories: caloriesText, notes: notesText,
                heartRate: cardio.heartRate, effort: cardio.effort, mode: cardio.mode,
                workSeconds: cardio.workSeconds, restSeconds: cardio.restSeconds, rounds: cardio.rounds,
                stations: cardio.stations, amrapCap: cardio.amrapCap,
                amrapRounds: cardio.amrapRounds, amrapReps: cardio.amrapReps,
                hybridSegments: cardio.hybridSegments, hybridSplits: cardio.hybridSplits)
            : notesText.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
    private var isValid: Bool {
        guard let weightValue, weightValue.isFinite, weightValue >= 0, weightValue <= 99_999 else { return false }
        if record.isCardio && record.resolvedSetType == .timed && weightValue == 0 { return false }
        let repsInput = repsText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !repsInput.isEmpty && (repsValue == nil || !repsValue!.isFinite || repsValue! < 0 || repsValue! > 1_000) { return false }
        if !record.isCardio, let repsValue, repsValue.rounded() != repsValue { return false }
        if !record.isCardio && weightValue == 0 && (repsValue ?? 0) == 0 { return false }
        let caloriesInput = caloriesText.trimmingCharacters(in: .whitespacesAndNewlines)
        if record.isCardio && !caloriesInput.isEmpty
            && (caloriesValue == nil || !caloriesValue!.isFinite || caloriesValue! < 0) { return false }
        return true
    }
    private var hasChanges: Bool {
        weightValue != record.weightUsed || repsValue != record.reps || savedNotes != record.notes
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(record.exerciseName.fwbTitleCased)
                        .font(FWBFont.headline)
                    Text(record.isCardio ? "Cardio entry" : record.isWarmUp
                         ? "Warm-up \(record.warmUpOrdinal ?? 1)" : "Set \(record.setNumber)")
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                }
                Section {
                    LabeledContent(record.isCardio ? "Minutes" : "Weight (lb)") {
                        TextField("0", text: $weightText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("workoutHistory.editWeight")
                    }
                    LabeledContent(record.isCardio ? "Distance (mi)" : "Reps") {
                        TextField("0", text: $repsText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("workoutHistory.editReps")
                    }
                    if record.isCardio {
                        LabeledContent("Calories") {
                            TextField("Optional", text: $caloriesText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    TextField("Notes", text: $notesText, axis: .vertical)
                        .lineLimit(2...5)
                } header: {
                    Text("Correct saved values")
                } footer: {
                    Text("Saved corrections update your workout history and personal records in Progress.")
                }
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(Color.fwbRed)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fwbBackground)
            .fwbInlinePageTitle(Text("Edit workout log"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving { ProgressView() }
                        else { Text("Save") }
                    }
                    .disabled(isSaving || !isValid || !hasChanges)
                    .accessibilityIdentifier("workoutHistory.saveCorrection")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @MainActor private func save() async {
        guard !isSaving, isValid, hasChanges, let weightValue else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let corrected = try await correctionService.correct(
                record, email: clientEmail, weightUsed: weightValue, reps: repsValue, notes: savedNotes
            )
            onSaved(corrected)
            dismiss()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? "The correction could not be saved. Check your connection and try again."
        }
    }
}

private struct WorkoutHistorySummary: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let session: WorkoutHistorySession
    let exerciseCount: Int

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), alignment: .leading),
                           count: dynamicTypeSize.isAccessibilitySize ? 1 : dynamicTypeSize >= .xxLarge ? 2 : session.isCardioOnly ? 3 : 4),
            spacing: 8
        ) {
            if session.isCardioOnly {
                WorkoutHistoryMetric(
                    title: "Duration",
                    value: "\(WorkoutHistoryFormat.number(session.totalCardioMinutes)) min"
                )
                WorkoutHistoryMetric(
                    title: "Distance",
                    value: session.totalCardioDistance > 0
                        ? "\(WorkoutHistoryFormat.number(session.totalCardioDistance)) mi"
                        : "—"
                )
                WorkoutHistoryMetric(
                    title: "Calories",
                    value: session.totalCardioCalories > 0
                        ? WorkoutHistoryFormat.number(session.totalCardioCalories)
                        : "—"
                )
            } else {
                WorkoutHistoryMetric(title: "Exercises", value: "\(exerciseCount)")
                WorkoutHistoryMetric(title: "Sets", value: "\(session.totalSets)")
                WorkoutHistoryMetric(title: "Reps", value: WorkoutHistoryFormat.number(session.totalReps))
                WorkoutHistoryMetric(title: "Volume", value: WorkoutHistoryFormat.weight(session.totalVolume))
                if session.totalTimedSeconds > 0 {
                    WorkoutHistoryMetric(
                        title: "Timed",
                        value: "\(WorkoutHistoryFormat.number(session.totalTimedSeconds)) sec"
                    )
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct WorkoutHistoryExerciseCard: View {
    let exercise: WorkoutHistoryExercise
    let showsGym: Bool
    let groupsSets: Bool
    let onEdit: ((WorkoutHistoryRecord) -> Void)?

    private var gyms: Set<String> { Set(exercise.records.compactMap(\.gymName)) }

    var body: some View {
        VStack(alignment: .leading, spacing: groupsSets ? 10 : 6) {
            VStack(alignment: .leading, spacing: 4) {
                Text(exercise.name.isEmpty ? exercise.code.isEmpty ? "Exercise" : exercise.code.uppercased() : exercise.name.fwbTitleCased)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .accessibilityAddTraits(.isHeader)
                if showsGym, gyms.count == 1, let gymName = gyms.first {
                    Label(gymName, systemImage: "mappin.and.ellipse")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.fwbLime)
                        .accessibilityIdentifier("workoutHistory.exerciseGym")
                }
                Text(exerciseSummary)
                    .font(.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }

            if groupsSets {
                VStack(alignment: .leading, spacing: 0) {
                    setRows
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(
                    Color.fwbSurface.opacity(0.7),
                    in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous)
                )
            } else {
                setRows
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var setRows: some View {
        ForEach(Array(exercise.records.enumerated()), id: \.offset) { index, record in
            if !groupsSets || index > 0 {
                FWBRule(color: Color.fwbLine.opacity(groupsSets ? 0.35 : 0.6))
            }
            WorkoutHistoryDetailSetRow(
                record: record,
                gymName: showsGym && gyms.count > 1 ? record.gymName : nil,
                onEdit: record.rowID != nil && record.updatedAt != nil ? onEdit : nil
            )
            .padding(.vertical, groupsSets ? 4 : 0)
        }
    }

    private var exerciseSummary: String {
        guard exercise.isCardio else {
            let timedSeconds = exercise.totalTimedSeconds
            let warmUps = exercise.warmUpRecords.count
            let setCount = exercise.workingRecords.count
            var parts = ["\(setCount) sets"]
            if exercise.totalVolume > 0, timedSeconds > 0 {
                parts.append("\(WorkoutHistoryFormat.weight(exercise.totalVolume)) volume")
                parts.append("\(WorkoutHistoryFormat.number(timedSeconds)) sec")
            } else if timedSeconds > 0 {
                parts.append("\(WorkoutHistoryFormat.number(timedSeconds)) sec timed")
            } else {
                parts.append("\(WorkoutHistoryFormat.weight(exercise.totalVolume)) volume")
            }
            if warmUps > 0 { parts.append("\(warmUps) warm-up\(warmUps == 1 ? "" : "s")") }
            return parts.joined(separator: " · ")
        }
        let minutes = exercise.records.reduce(0) { $0 + $1.weightUsed }
        let distance = exercise.records.reduce(0) { $0 + ($1.reps ?? 0) }
        let durationText = "\(WorkoutHistoryFormat.number(minutes)) min"
        return distance > 0
            ? "\(durationText) · \(WorkoutHistoryFormat.number(distance)) mi"
            : durationText
    }
}

private struct WorkoutHistoryDetailSetRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let record: WorkoutHistoryRecord
    let gymName: String?
    let onEdit: ((WorkoutHistoryRecord) -> Void)?

    var body: some View {
        if record.isCardio {
            // Keep the detailed duration, pace, intervals and notes for cardio.
            VStack(alignment: .leading, spacing: 4) {
                WorkoutHistorySetRow(record: record)
                gymLabel
                if let onEdit {
                    HStack {
                        Spacer(minLength: 0)
                        editButton(onEdit)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 8) {
                    ViewThatFits(in: .horizontal) {
                        if !dynamicTypeSize.isAccessibilitySize {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                setTitle
                                result
                                if record.resolvedSetType != .working {
                                    WorkoutHistorySetTypeBadge(setType: record.resolvedSetType)
                                }
                            }
                            .fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            setTitle
                            result
                            if record.resolvedSetType != .working {
                                WorkoutHistorySetTypeBadge(setType: record.resolvedSetType)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    if let onEdit { editButton(onEdit) }
                }
                .frame(minHeight: onEdit == nil ? 32 : 44)
                gymLabel
                if let notes = record.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                    Text(notes)
                        .font(.footnote)
                        .foregroundStyle(Color.fwbMuted)
                }
            }
        }
    }

    @ViewBuilder private var gymLabel: some View {
        if let gymName {
            Label(gymName, systemImage: "mappin.and.ellipse")
                .font(.footnote)
                .foregroundStyle(Color.fwbLime)
                .accessibilityIdentifier("workoutHistory.exerciseGym")
        }
    }

    private var setName: String {
        record.isWarmUp ? "Warm-up \(record.warmUpOrdinal ?? 1)" : "Set \(record.setNumber)"
    }

    private var setTitle: some View {
        Text(setName).font(.footnote.weight(.semibold)).foregroundStyle(Color.fwbMuted)
    }

    private var result: some View {
        let load = record.weightUsed > 0 ? "\(WorkoutHistoryFormat.number(record.weightUsed)) lb" : nil
        let timed = record.resolvedSetType == .timed
        let value = timed ? record.durationSeconds : record.reps
        let measurement = (value ?? 0) > 0
            ? "\(WorkoutHistoryFormat.number(value ?? 0)) \(timed ? "sec" : "reps")" : nil
        let display = timed
            ? [measurement, load].compactMap { $0 }.joined(separator: " · ")
            : [load, measurement].compactMap { $0 }.joined(separator: " × ")
        return Text(display.isEmpty ? "—" : display)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(Color.fwbWarmWhite)
    }

    private func editButton(_ action: @escaping (WorkoutHistoryRecord) -> Void) -> some View {
        Button { action(record) } label: {
            Image(systemName: "pencil")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbLime)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(record.isCardio ? "Edit entry" : "Edit \(setName)")
        .accessibilityIdentifier("workoutHistory.editSet")
    }
}

private struct WorkoutHistorySetRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let record: WorkoutHistoryRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if record.isCardio {
                let cardio = CardioLogCodec.parseDetails(record.notes)
                LazyVGrid(columns: workoutHistoryMetricColumns(for: dynamicTypeSize), spacing: 12) {
                    WorkoutHistorySetValue(
                        title: "Duration",
                        value: record.weightUsed > 0
                            ? "\(WorkoutHistoryFormat.number(record.weightUsed)) min"
                            : "—"
                    )
                    WorkoutHistorySetValue(
                        title: "Distance",
                        value: (record.reps ?? 0) > 0
                            ? "\(WorkoutHistoryFormat.number(record.reps ?? 0)) mi"
                            : "—"
                    )
                    WorkoutHistorySetValue(
                        title: "Calories",
                        value: record.cardioDetails.calories.isEmpty
                            ? "—"
                            : record.cardioDetails.calories
                    )
                    if !cardio.heartRate.isEmpty {
                        WorkoutHistorySetValue(title: "Avg heart rate", value: "\(cardio.heartRate) bpm")
                    }
                    if !cardio.effort.isEmpty {
                        WorkoutHistorySetValue(title: "Effort", value: "\(cardio.effort)/10")
                    }
                    if let distance = record.reps, distance > 0, record.weightUsed > 0 {
                        let seconds = Int((record.weightUsed * 60 / distance).rounded())
                        WorkoutHistorySetValue(title: "Avg pace",
                            value: "\(seconds / 60):\(String(format: "%02d", seconds % 60)) / mi")
                    }
                }
                if cardio.mode == "intervals" {
                    Text("\(cardio.rounds) rounds · \(cardio.workSeconds)s work · \(cardio.restSeconds)s rest")
                        .font(FWBFont.footnote.weight(.semibold))
                        .foregroundStyle(Color.fwbLime)
                    if !cardio.stations.isEmpty {
                        Text(cardio.stations.components(separatedBy: .newlines).joined(separator: " → "))
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                    }
                } else if cardio.mode == "amrap" {
                    Text("AMRAP · \(cardio.amrapCap) min cap · \(cardio.amrapRounds.isEmpty ? "0" : cardio.amrapRounds) rounds"
                        + (cardio.amrapReps.isEmpty ? "" : " + \(cardio.amrapReps) reps"))
                        .font(FWBFont.footnote.weight(.semibold))
                        .foregroundStyle(Color.fwbLime)
                } else if cardio.mode == "hybrid" {
                    Text(cardio.hybridSegments.components(separatedBy: .newlines).joined(separator: " → "))
                        .font(FWBFont.footnote.weight(.semibold))
                        .foregroundStyle(Color.fwbLime)
                    if !cardio.hybridSplits.isEmpty {
                        Text("Segment finishes: \(cardio.hybridSplits.replacingOccurrences(of: " | ", with: "s · "))s")
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                    }
                }
            } else {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 10) {
                        setNumberBadge
                        strengthValues
                    }
                } else {
                    HStack(spacing: 12) {
                        setNumberBadge
                        strengthValues
                        Spacer(minLength: 0)
                    }
                }

                WorkoutHistorySetTypeBadge(setType: record.resolvedSetType)
                    .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : 48)
            }

            let displayNotes = record.isCardio
                ? record.cardioDetails.notes
                : record.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !displayNotes.isEmpty {
                Text(displayNotes)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .padding(.leading, record.isCardio || dynamicTypeSize.isAccessibilitySize ? 0 : 48)
            }
        }
    }

    private var setNumberBadge: some View {
        HStack(spacing: 8) {
            Text(record.isWarmUp ? "W\(record.warmUpOrdinal ?? 1)" : "\(record.setNumber)")
                .font(FWBFont.subheadline.weight(.bold))
                .foregroundStyle(record.isWarmUp ? Color.fwbLime : Color.black)
                .frame(width: 36, height: 36)
                .background(record.isWarmUp ? Color.fwbSurface : Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    if record.isWarmUp { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.fwbLime, lineWidth: 1) }
                }

            if dynamicTypeSize.isAccessibilitySize {
                Text(record.isWarmUp ? "Warm-up \(record.warmUpOrdinal ?? 1)" : "Set \(record.setNumber)")
                    .font(FWBFont.footnote.weight(.bold))
                    .foregroundStyle(Color.fwbMuted)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(record.isWarmUp ? "Warm-up set \(record.warmUpOrdinal ?? 1)" : "Set \(record.setNumber)")
    }

    @ViewBuilder
    private var strengthValues: some View {
        Group {
            if record.resolvedSetType == .timed {
                WorkoutHistorySetValue(
                    title: "Time",
                    value: (record.durationSeconds ?? 0) > 0
                        ? "\(WorkoutHistoryFormat.number(record.durationSeconds ?? 0)) sec"
                        : "—"
                )
                WorkoutHistorySetValue(
                    title: "Load",
                    value: record.weightUsed > 0 ? "\(WorkoutHistoryFormat.number(record.weightUsed)) lb" : "—"
                )
            } else {
                WorkoutHistorySetValue(
                    title: "Weight",
                    value: record.weightUsed > 0 ? "\(WorkoutHistoryFormat.number(record.weightUsed)) lb" : "—"
                )
                WorkoutHistorySetValue(
                    title: "Reps",
                    value: (record.reps ?? 0) > 0 ? WorkoutHistoryFormat.number(record.reps ?? 0) : "—"
                )
            }
        }
    }
}

private struct WorkoutHistorySetTypeBadge: View {
    let setType: WorkoutSetType

    var body: some View {
        Label(setType.title, systemImage: setType.systemImage)
            .font(FWBFont.caption2.weight(.bold))
            .foregroundStyle(typeColor)
            .accessibilityLabel("\(setType.title) set")
    }

    private var typeColor: Color {
        switch setType {
        case .working: return .fwbMuted
        case .warmUp: return .fwbSetWarmUpText
        case .drop: return .fwbSetDropText
        case .failure: return .fwbRed
        case .timed: return .fwbSetTimedText
        }
    }
}

private struct WorkoutHistorySetValue: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(FWBFont.footnote.bold())
                .foregroundStyle(Color.fwbMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(value)
                .font(FWBFont.subheadline.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(minWidth: 72, alignment: .leading)
    }
}

private struct WorkoutHistoryMetric: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(FWBFont.footnote.bold())
                .foregroundStyle(Color.fwbMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(value)
                .font(FWBFont.headline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Color.fwbWarmWhite)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WorkoutHistoryFilterButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    let isPrimary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(FWBFont.subheadline.weight(.bold))
            .foregroundStyle(isPrimary ? Color.fwbCard : Color.fwbWarmWhite)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isPrimary ? Color.fwbWarmWhite : Color.fwbCard, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(Color.fwbLine, lineWidth: isPrimary ? 0 : 1) }
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
    }
}

struct WorkoutHistoryCSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    let data: Data

    init(sessions: [WorkoutHistorySession]) {
        let header = ["Date", "Workout", "Gym", "Exercise code", "Exercise", "Set", "Set type", "Weight", "Reps", "Duration seconds", "Effort scale", "Effort", "Notes"]
        let rows = sessions.flatMap(\.records).map { record in
            [
                record.entryDate,
                record.workoutTitle.fwbWorkoutDisplayTitle.fwbTitleCased,
                record.gymName ?? "",
                record.exerciseCode,
                record.exerciseName,
                String(record.setNumber),
                record.resolvedSetType.rawValue,
                String(record.weightUsed),
                record.reps.map { String($0) } ?? "",
                record.durationSeconds.map { String($0) } ?? "",
                record.effortScale?.title ?? "",
                record.effortValue.map { String($0) } ?? "",
                record.notes ?? ""
            ]
        }
        let csv = ([header] + rows).map { row in row.map(Self.cell).joined(separator: ",") }.joined(separator: "\r\n")
        data = Data(csv.utf8)
    }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }

    private static func cell(_ value: String) -> String {
        // Notes and exercise titles are text, including when they begin like a formula.
        let needsTextPrefix = value.first.map { "=+-@\t\r".contains($0) } ?? false
        let text = (needsTextPrefix ? "'" : "") + value
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

#if DEBUG
enum WorkoutHistoryAudit {
    static let sessions: [WorkoutHistorySession] = [
        session(date: "2026-11-07", title: "Saturday Strength", gymName: "Fitness SF Soma", exercises: [
            ("A1", "Dumbbell Shoulder Press", 35.0, 8.0),
            ("A2", "Goblet Squat", 60.0, 10.0)
        ]),
        session(date: "2026-09-24", title: "Custom workout · Full body workout · e5b179d1-d9b9-4347-9bf9-7cdbb1e5c7b5", exercises: [
            ("A1", "Goblet Squat", 40.0, 10.0),
            ("A2", "Dumbbell Chest Press", 30.0, 10.0),
            ("B1", "Seated Cable Row", 65.0, 12.0),
            ("B2", "Romanian Deadlift", 45.0, 10.0)
        ]),
        session(date: "2026-09-22", title: "Upper Body", exercises: [
            ("A1", "Dumbbell Chest Press", 25.0, 10.0),
            ("A2", "Seated Cable Row", 60.0, 12.0),
            ("B1", "Dumbbell Shoulder Press", 20.0, 10.0)
        ])
    ]

    private static func session(
        date: String,
        title: String,
        gymName: String? = nil,
        exercises: [(String, String, Double, Double)]
    ) -> WorkoutHistorySession {
        let records = exercises.enumerated().flatMap { exerciseIndex, exercise in
            (1...3).map { set in
                WorkoutHistoryRecord(
                    sessionID: ContinuitySync.stableUUID(namespace: "history-audit", name: "\(date)|\(title)"),
                    entryDate: date,
                    workoutTitle: title,
                    exerciseCode: exercise.0,
                    exerciseName: exercise.1,
                    gymName: gymName,
                    exerciseOrder: exerciseIndex,
                    setNumber: set,
                    weightUsed: exercise.2,
                    reps: exercise.3,
                    notes: nil,
                    completedAt: Date(timeIntervalSince1970: 1_790_000_000),
                    effortScale: .rir,
                    effortValue: 2,
                    setType: .working
                )
            }
        }
        return WorkoutHistorySession(entryDate: date, workoutTitle: title, records: records)
    }
}
#endif

enum WorkoutHistoryFormat {
    private static let databaseDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let displayDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    static func date(_ value: String) -> String {
        guard let date = databaseDate.date(from: value) else { return value }
        return displayDate.string(from: date)
    }

    static func dateValue(_ value: String) -> Date? {
        databaseDate.date(from: value)
    }

    static func number(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    static func weight(_ value: Double) -> String {
        "\(number(value)) lb"
    }
}

struct SquadWorkoutTemplateExercise: Decodable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let order: Int

    private enum CodingKeys: String, CodingKey {
        case id = "exercise_id"
        case name, order
    }

    static func validated(_ exercises: [Self]) -> [Self]? {
        let ordered = exercises.sorted { $0.order < $1.order }
        guard !ordered.isEmpty, ordered.count <= 100,
              Set(ordered.map(\.order)).count == ordered.count,
              Set(ordered.map(\.id)).count == ordered.count,
              ordered.allSatisfy({ $0.order >= 0 && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        else { return nil }
        return ordered
    }
}

struct SquadWorkoutTemplate: Decodable, Identifiable {
    let id: UUID
    let exercises: [SquadWorkoutTemplateExercise]

    private enum CodingKeys: String, CodingKey {
        case id = "share_id"
        case exercises
    }

    var validatedExercises: [SquadWorkoutTemplateExercise]? { SquadWorkoutTemplateExercise.validated(exercises) }

    var workout: Workout? {
        guard let validatedExercises else { return nil }
        return Workout(title: "Squad workout", format: "custom", exercises: validatedExercises.enumerated().map {
            Exercise(code: String(format: "SQ%02d", $0.offset + 1), name: $0.element.name, prescription: "1 set")
        })
    }
}

private struct SquadWorkoutTemplateReview: Decodable {
    let exercises: [SquadWorkoutTemplateExercise]
    let reviewToken: String

    private enum CodingKeys: String, CodingKey {
        case exercises
        case reviewToken = "review_token"
    }
}

private struct SquadWorkoutTemplateRecipient: Decodable, Identifiable {
    let id: UUID
    let displayName: String

    private enum CodingKeys: String, CodingKey {
        case id = "connection_id"
        case displayName = "display_name"
    }
}

@MainActor
struct SquadWorkoutTemplateRepository {
    func available(owner: UUID) async -> Bool {
        do {
            let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: owner)
            let value: Bool = try await transport.rpc("community_squad_workout_sharing_capability").execute().value
            return value && !Task.isCancelled && isOwner(owner)
        } catch { return false }
    }

    fileprivate func preview(session: UUID, owner: UUID) async throws -> SquadWorkoutTemplateReview {
        let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: owner)
        return try await transport.rpc("community_preview_squad_workout_template", params: ["p_session_id": session]).execute().value
    }

    fileprivate func recipients(owner: UUID) async throws -> [SquadWorkoutTemplateRecipient] {
        let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: owner)
        return try await transport.rpc("community_squad_workout_recipients").execute().value
    }

    fileprivate func send(session: UUID, connection: UUID, token: String, owner: UUID) async throws {
        struct Parameters: Encodable {
            let p_connection_id: UUID
            let p_session_id: UUID
            let p_review_token: String
        }
        let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: owner)
        let _: UUID = try await transport.rpc("community_send_squad_workout_template", params:
            Parameters(p_connection_id: connection, p_session_id: session, p_review_token: token)
        ).execute().value
    }

    func inbox(owner: UUID) async throws -> [SquadWorkoutTemplate] {
        let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: owner)
        let result: [SquadWorkoutTemplate] = try await transport.rpc(
            "community_squad_workout_templates", params: ["p_direction": "received"]
        ).execute().value
        try Task.checkCancellation()
        guard isOwner(owner) else { throw CancellationError() }
        return result.filter { $0.validatedExercises != nil }
    }

    func isOwner(_ owner: UUID) -> Bool { AppConfiguration.supabase.auth.currentSession?.user.id == owner }
}

struct SquadWorkoutShareSelection: Identifiable {
    let session: UUID
    let owner: UUID
    var id: UUID { session }
}

struct SquadWorkoutShareSheet: View {
    @Environment(\.dismiss) private var dismiss
    let selection: SquadWorkoutShareSelection
    private let repository = SquadWorkoutTemplateRepository()
    @State private var review: SquadWorkoutTemplateReview?
    @State private var exercises: [SquadWorkoutTemplateExercise] = []
    @State private var recipients: [SquadWorkoutTemplateRecipient] = []
    @State private var recipient: UUID?
    @State private var message: String?
    @State private var sending = false
    @State private var sent = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Only the exercises below and their order will be shared privately. Your weights, reps, notes and gym stay private.")
                }
                if !exercises.isEmpty {
                    Section("Exercise order") {
                        ForEach(exercises) { Text($0.name) }
                    }
                }
                if !sent, !recipients.isEmpty {
                    Section("Choose one Squad member") {
                        ForEach(recipients) { member in
                            Button {
                                recipient = member.id
                            } label: {
                                Label(member.displayName, systemImage: recipient == member.id ? "checkmark.circle.fill" : "circle")
                            }
                            .accessibilityAddTraits(recipient == member.id ? .isSelected : [])
                            .disabled(sending)
                        }
                    }
                }
                if let message {
                    Text(message).accessibilityAddTraits(.updatesFrequently)
                } else if review == nil {
                    ProgressView("Loading private preview")
                }
                if let review, let recipient, !sent, !exercises.isEmpty {
                    Button(sending ? "Sharing…" : "Share template") {
                        Task { await send(review, recipient: recipient) }
                    }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .disabled(sending)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fwbCanvas.ignoresSafeArea())
            .fwbInlinePageTitle(Text("Share to Squad"))
            .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(sent ? "Done" : "Close") { dismiss() }.disabled(sending) } }
            .interactiveDismissDisabled(sending)
            .task { await load() }
        }
    }

    private func load() async {
        do {
            guard await repository.available(owner: selection.owner) else { throw CancellationError() }
            let result = try await repository.preview(session: selection.session, owner: selection.owner)
            let members = try await repository.recipients(owner: selection.owner)
            guard !Task.isCancelled, repository.isOwner(selection.owner),
                  let ordered = SquadWorkoutTemplateExercise.validated(result.exercises), !result.reviewToken.isEmpty
            else { throw CancellationError() }
            review = result
            exercises = ordered
            recipients = members
            if members.isEmpty { message = "No accepted Squad members to share with." }
        } catch {
            if !Task.isCancelled { message = "This workout isn’t available to share to Squad." }
        }
    }

    private func send(_ review: SquadWorkoutTemplateReview, recipient: UUID) async {
        guard !sending, !sent, recipients.contains(where: { $0.id == recipient }),
              repository.isOwner(selection.owner) else { return }
        sending = true
        defer { sending = false }
        do {
            try await repository.send(session: selection.session, connection: recipient, token: review.reviewToken, owner: selection.owner)
            guard repository.isOwner(selection.owner) else { return }
            sent = true
            message = "Template shared."
        } catch {
            self.review = nil
            message = "Couldn’t confirm sharing. Close this preview and try again."
        }
    }
}
