import Charts
import Supabase
import SwiftUI

struct MonthlyTrainingReportHighlight: Decodable, Identifiable {
    let name: String
    let type: String
    let value: String
    var id: String { "\(name):\(type)" }
}

struct MonthlyTrainingReport: Decodable, Identifiable {
    let id: UUID
    let reportMonth: String
    let clientName: String
    let workouts: Int
    let workingSets: Int
    let activeWeeks: Int
    let exerciseCount: Int
    let highlights: [MonthlyTrainingReportHighlight]

    enum CodingKeys: String, CodingKey {
        case id, workouts, highlights
        case reportMonth = "report_month"
        case clientName = "client_name"
        case workingSets = "working_sets"
        case activeWeeks = "active_weeks"
        case exerciseCount = "exercise_count"
    }

    var monthKey: String { String(reportMonth.prefix(7)) }
    var monthLabel: String {
        let input = DateFormatter()
        input.dateFormat = "yyyy-MM-dd"
        input.timeZone = TimeZone(secondsFromGMT: 0)
        let output = DateFormatter()
        output.dateFormat = "MMMM yyyy"
        output.timeZone = TimeZone(secondsFromGMT: 0)
        return input.date(from: reportMonth).map(output.string) ?? reportMonth
    }
    var nextMonthLabel: String {
        let input = DateFormatter()
        input.dateFormat = "yyyy-MM-dd"
        input.timeZone = TimeZone(secondsFromGMT: 0)
        let output = DateFormatter()
        output.dateFormat = "MMMM"
        output.timeZone = TimeZone(secondsFromGMT: 0)
        guard let date = input.date(from: reportMonth),
              let next = Calendar(identifier: .gregorian).date(byAdding: .month, value: 1, to: date)
        else { return "Next month" }
        return output.string(from: next)
    }
}

@MainActor
final class MonthlyTrainingReportStore: ObservableObject {
    @Published private(set) var latest: MonthlyTrainingReport?
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    private let client: SupabaseClient

    init(client: SupabaseClient = AppConfiguration.supabase) { self.client = client }

    func reload(monthKey: String? = nil) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            var query = client.from("client_monthly_training_reports")
                .select("id,report_month,client_name,workouts,working_sets,active_weeks,exercise_count,highlights")
            if let monthKey, monthKey.range(of: #"^\d{4}-\d{2}$"#, options: .regularExpression) != nil {
                query = query.eq("report_month", value: "\(monthKey)-01")
            }
            let reports: [MonthlyTrainingReport] = try await query
                .order("report_month", ascending: false)
                .limit(1)
                .execute()
                .value
            latest = reports.first
        } catch is CancellationError {
            return
        } catch {
            errorMessage = "Your monthly report could not load. Pull down to retry."
        }
    }
}

struct ProgressDashboardView: View {
    let clientEmail: String
    var statsAccount: SignedInAccount? = nil
    var showsCloseButton = false
    var showsWorkoutUnwrapped = false

    @StateObject private var store = WorkoutHistoryStore()
    @StateObject private var monthlyReports = MonthlyTrainingReportStore()
    @AppStorage("weeklyWorkoutGoal") private var weeklyWorkoutGoal = 3

    private var auditSessions: [WorkoutHistorySession]? {
#if DEBUG
        ProcessInfo.processInfo.arguments.contains("--ui-audit") ? WorkoutHistoryAudit.sessions : nil
#else
        nil
#endif
    }

    private var unwrappedAccount: SignedInAccount? {
        guard showsWorkoutUnwrapped, let statsAccount, !statsAccount.isCoach else { return nil }
        return statsAccount
    }

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()

            switch store.state {
            case .idle, .loading:
                if let auditSessions {
                    ProgressDashboardContent(sessions: auditSessions, weeklyWorkoutGoal: weeklyWorkoutGoal,
                                             statsAccount: statsAccount, monthlyReport: monthlyReports.latest,
                                             unwrappedAccount: unwrappedAccount)
                } else {
                    FWBLoadingState(
                        title: "Building your progress view",
                        message: "Your completed training and personal bests will appear here."
                    )
                }
            case .loaded:
                ProgressDashboardContent(
                    sessions: auditSessions ?? store.sessions,
                    weeklyWorkoutGoal: weeklyWorkoutGoal,
                    statsAccount: statsAccount,
                    monthlyReport: monthlyReports.latest,
                    unwrappedAccount: unwrappedAccount
                )
            case .failed(let message):
                VStack {
                    FWBErrorState(message: message) {
                        Task { await store.reload(email: clientEmail) }
                    }
                    if let unwrappedAccount {
                        WorkoutUnwrappedProgressLink(account: unwrappedAccount)
                            .padding(.horizontal, FWBLayout.pagePadding)
                    }
                }
            }
        }
        .fwbInlinePageTitle(Text("Progress"))
        .clientCloseNavigation(showsCloseButton, accessibilityID: "progress.close")
        .refreshable {
            await store.reload(email: clientEmail)
            await monthlyReports.reload()
        }
        .task {
            if auditSessions != nil { return }
            await store.loadIfNeeded(email: clientEmail)
            await monthlyReports.reload()
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbForegroundRefresh)) { _ in
            Task {
                await store.reload(email: clientEmail)
                await monthlyReports.reload()
            }
        }
    }
}

private struct ProgressDashboardContent: View {
    let statsAccount: SignedInAccount?
    let sessions: [WorkoutHistorySession]
    let weeklyWorkoutGoal: Int
    let monthlyReport: MonthlyTrainingReport?
    let unwrappedAccount: SignedInAccount?
    @StateObject private var exerciseLibrary = ExerciseLibraryStore()
    @State private var selectedRange: ProgressTimeRange = .threeMonths
    @State private var selectedTab: ProgressDashboardTab = {
#if DEBUG
        ProcessInfo.processInfo.arguments.contains("--audit-progress-lifts") ? .lifts : .overview
#else
        .overview
#endif
    }()
    @State private var isShowingShare = false

    private var exerciseIdentity: ExerciseHistoryIdentity {
        ExerciseHistoryIdentity(approvedExercises: exerciseLibrary.exercises)
    }

    private var snapshot: ProgressSnapshot {
        ProgressSnapshot(sessions: selectedRange.filter(sessions), weeklyGoal: weeklyWorkoutGoal,
                         exerciseIdentity: exerciseIdentity)
    }

    init(sessions: [WorkoutHistorySession], weeklyWorkoutGoal: Int, statsAccount: SignedInAccount?,
         monthlyReport: MonthlyTrainingReport?, unwrappedAccount: SignedInAccount?) {
        self.statsAccount = statsAccount
        self.sessions = sessions
        self.weeklyWorkoutGoal = weeklyWorkoutGoal
        self.monthlyReport = monthlyReport
        self.unwrappedAccount = unwrappedAccount
    }

    private var shareSummary: ProgressShareSummary {
        let snapshot = ProgressSnapshot(sessions: sessions, weeklyGoal: weeklyWorkoutGoal,
                                        exerciseIdentity: exerciseIdentity)
        let weeklyCompleted = sessions.filter { session in
            guard let date = ProgressFormat.dateValue(session.entryDate) else { return false }
            return Calendar.current.isDate(date, equalTo: Date(), toGranularity: .weekOfYear)
        }.count

        var summary = ProgressShareSummary(
            kicker: "MY \(FWBBrand.productName) PROGRESS",
            headline: "PROGRESS\nIN MOTION.",
            message: "Consistency is the win. Keep showing up.",
            stats: [
                ProgressShareStat(title: "WORKOUTS", value: "\(snapshot.workoutCount)"),
                ProgressShareStat(title: "SETS", value: "\(snapshot.totalSets)"),
                ProgressShareStat(title: "PERSONAL BESTS", value: "\(snapshot.personalBestCount)")
            ],
            weeklyCompleted: weeklyCompleted,
            weeklyGoal: max(weeklyWorkoutGoal, 1),
            caption: "Building consistency with \(FWBBrand.productName): \(snapshot.workoutCount) workouts completed and \(snapshot.personalBestCount) personal bests established."
        )
        let achievements = ClientAchievementEngine.evaluate(records: sessions.flatMap(\.records), today: AchievementDisplay.today)
        summary.badges = achievements.badges.filter(\.unlocked)
            .sorted { ($0.earnedOn ?? "") > ($1.earnedOn ?? "") }
            .prefix(2).map(\.title)
        summary.workoutCount = snapshot.workoutCount
        return summary
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Progress")
                        .font(FWBFont.title.weight(.bold))
                        .foregroundStyle(Color.fwbWarmWhite)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { isShowingShare = true } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(FWBFont.headline.weight(.semibold))
                            .foregroundStyle(Color.fwbWarmWhite)
                            .frame(width: 44, height: 44)
                            .background(Color.fwbSurface, in: Circle())
                            .overlay { Circle().strokeBorder(Color.fwbLine) }
                    }
                    .accessibilityLabel("Share your progress")
                }
                .padding(.bottom, 2)

                HStack(spacing: 3) {
                    ForEach(ProgressTimeRange.allCases) { range in
                        Button { selectedRange = range } label: {
                            Text(range.rawValue)
                                .font(FWBFont.footnote.weight(.bold))
                                .foregroundStyle(selectedRange == range ? Color.fwbWarmWhite : Color.fwbMuted)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(selectedRange == range ? Color.fwbSurfaceRaised : .clear,
                                            in: RoundedRectangle(cornerRadius: 11))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selectedRange == range ? .isSelected : [])
                    }
                }
                .padding(3)
                .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 13))
                .accessibilityIdentifier("progress.range")

                HStack(spacing: 3) {
                    ForEach(ProgressDashboardTab.allCases) { tab in
                        Button { selectedTab = tab } label: {
                            Text(tab.rawValue)
                                .font(FWBFont.footnote.weight(.bold))
                                .foregroundStyle(selectedTab == tab ? Color.black : Color.fwbMuted)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(selectedTab == tab ? Color.fwbAccentFill : .clear,
                                            in: RoundedRectangle(cornerRadius: 11))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
                    }
                }
                .padding(3)
                .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 13))
                .accessibilityIdentifier("progress.section")

                switch selectedTab {
                case .overview:
                    let progress = snapshot
                    ProgressOverviewGrid(snapshot: progress)
                    TrainingVolumeCard(points: progress.volumePoints)
                    ProgressLatestBests(records: progress.exerciseRecords, exercises: exerciseLibrary.exercises) { selectedTab = .lifts }
                    if let unwrappedAccount {
                        WorkoutUnwrappedProgressLink(account: unwrappedAccount)
                    }
                case .lifts:
                    ExerciseProgressSection(records: snapshot.exerciseRecords, exercises: exerciseLibrary.exercises)
                case .body:
                    if let statsAccount {
                        ClientStatsPreviewCard(account: statsAccount)
                    } else {
                        Text("Measurements are available when your client profile is connected.")
                            .font(FWBFont.subheadline)
                            .foregroundStyle(Color.fwbMuted)
                    }
                    if let monthlyReport {
                        MonthlyTrainingReportCard(report: monthlyReport)
                    }
                }
            }
            .padding(16)
        }
        .observesClientTabDockScroll()
        .task { await exerciseLibrary.loadIfNeeded() }
        .sheet(isPresented: $isShowingShare) {
            ScrollView { ProgressSharePanel(summary: shareSummary).padding(16) }
                .background(Color.fwbBackground)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

private struct WorkoutUnwrappedProgressLink: View {
    let account: SignedInAccount

    var body: some View {
        NavigationLink {
            WorkoutUnwrappedView(account: account)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "trophy")
                    .foregroundStyle(Color.fwbActionTint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Workout Unwrapped")
                        .font(FWBFont.subheadline.weight(.semibold))
                        .foregroundStyle(Color.fwbInk)
                    Text("Your lifetime training recap")
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbMuted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .modifier(FWBCardModifier())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("profile.workoutUnwrapped")
    }
}

private struct MonthlyTrainingReportCard: View {
    let report: MonthlyTrainingReport
    @State private var isShowingReport = false

    var body: some View {
        Button { isShowingReport = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "arrow.up.right")
                    .font(FWBFont.headline.weight(.bold))
                    .foregroundStyle(Color.black)
                    .frame(width: 44, height: 44)
                    .background(Color.fwbAccentFill, in: Circle())
                VStack(alignment: .leading, spacing: 5) {
                    Text("LATEST MONTHLY REPORT")
                        .font(FWBFont.caption.weight(.bold))
                        .foregroundStyle(Color.fwbLime)
                    Text("\(report.monthLabel) training report")
                        .font(FWBFont.headline.weight(.bold))
                        .foregroundStyle(Color.fwbWarmWhite)
                    Text("\(report.workouts) workouts · \(report.workingSets) working sets · \(report.activeWeeks) active weeks")
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                    Text("View Report →")
                        .font(FWBFont.footnote.weight(.bold))
                        .foregroundStyle(Color.fwbWarmWhite)
                        .padding(.top, 4)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .overlay(alignment: .top) { Divider().overlay(Color.fwbLine.opacity(0.6)) }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("progress.monthlyReport")
        .sheet(isPresented: $isShowingReport) {
            NavigationStack {
                MonthlyTrainingReportDetail(report: report)
            }
            .withoutClientTabDock()
        }
    }
}

struct MonthlyTrainingReportView: View {
    let monthKey: String?
    @StateObject private var store = MonthlyTrainingReportStore()

    var body: some View {
        Group {
            if let report = store.latest {
                MonthlyTrainingReportDetail(report: report)
            } else if store.isLoading {
                FWBLoadingState(title: "Loading your report", message: "Your private monthly training summary will appear here.")
            } else if let error = store.errorMessage {
                FWBErrorState(message: error) { Task { await store.reload(monthKey: monthKey) } }
            } else {
                FWBEmptyState(icon: "doc.text", title: "Report not ready", message: "Your monthly report will appear here once it is generated.")
            }
        }
        .background(Color.fwbBackground)
        .task { await store.reload(monthKey: monthKey) }
    }
}

private struct MonthlyTrainingReportDetail: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let report: MonthlyTrainingReport

    private var focus: [String] {
        [report.workouts < 4
            ? "Schedule at least one workout each week."
            : "Keep training frequency near \(report.workouts) sessions per month.",
         "Add load or reps only when prescribed reps stay controlled.",
         "Log every working set so comparisons stay complete."]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Fitness with Benjamin")
                        .font(FWBFont.footnote.weight(.bold))
                        .foregroundStyle(Color.fwbLime)
                    Text("\(report.monthLabel)\nMonthly Training Report")
                        .font(FWBFont.title.weight(.bold))
                        .foregroundStyle(Color.fwbWarmWhite)
                    Text(report.clientName)
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2), spacing: 10) {
                    reportMetric("Workouts", report.workouts)
                    reportMetric("Working sets", report.workingSets)
                    reportMetric("Exercises", report.exerciseCount)
                    reportMetric("Active weeks", report.activeWeeks)
                }

                FWBRule(color: Color.fwbLine.opacity(0.6))
                VStack(alignment: .leading, spacing: 12) {
                    Text("Exercise Highlights")
                        .font(FWBFont.headline.weight(.bold))
                        .foregroundStyle(Color.fwbWarmWhite)
                    if report.highlights.isEmpty {
                        Text("No comparable exercise sets were logged this month.")
                            .foregroundStyle(Color.fwbMuted)
                    } else {
                        ForEach(report.highlights) { highlight in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(highlight.name).font(FWBFont.subheadline.weight(.bold))
                                Text("\(highlight.type) · \(highlight.value)")
                                    .font(FWBFont.footnote)
                                    .foregroundStyle(Color.fwbMuted)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                FWBRule(color: Color.fwbLine.opacity(0.6))
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(report.nextMonthLabel) Focus")
                        .font(FWBFont.headline.weight(.bold))
                        .foregroundStyle(Color.fwbWarmWhite)
                    ForEach(focus, id: \.self) { item in
                        Label(item, systemImage: "checkmark.circle")
                            .font(FWBFont.subheadline)
                            .foregroundStyle(Color.fwbMuted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text("Based on working sets logged in \(report.monthLabel).")
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
            }
            .padding(16)
        }
        .observesClientTabDockScroll()
        .background(Color.fwbBackground)
        .fwbInlinePageTitle(Text("Monthly Report"))
    }

    private func reportMetric(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(value)")
                .font(FWBFont.title2.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
            Text(title)
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
        }
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private enum ProgressTimeRange: String, CaseIterable, Identifiable {
    case fourWeeks = "4 wk", threeMonths = "3 mo", all = "All"
    var id: String { rawValue }

    func filter(_ sessions: [WorkoutHistorySession]) -> [WorkoutHistorySession] {
        guard self != .all else { return sessions }
        let calendar = Calendar.current
        let cutoff = self == .fourWeeks
            ? calendar.date(byAdding: .day, value: -28, to: Date())
            : calendar.date(byAdding: .month, value: -3, to: Date())
        guard let cutoff else { return sessions }
        return sessions.filter {
            guard let date = ProgressFormat.dateValue($0.entryDate) else { return false }
            return date >= calendar.startOfDay(for: cutoff)
        }
    }
}

private enum ProgressDashboardTab: String, CaseIterable, Identifiable {
    case overview = "Overview", lifts = "Lifts", body = "Body"
    var id: String { rawValue }
}

private struct ProgressHero: View {
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Client dashboard")
                    .font(FWBFont.caption.weight(.semibold))
                    .foregroundStyle(Color.fwbMuted)

                Text("Progress")
                    .font(FWBFont.title.weight(.bold))
                    .tracking(-0.6)
                    .foregroundStyle(Color.fwbHeading)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Your training, personal bests, and progress over time.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ProgressOverviewGrid: View {
    let snapshot: ProgressSnapshot

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ProgressMetricCard(
                label: "Workouts",
                value: "\(snapshot.workoutCount)"
            )
            ProgressMetricCard(
                label: "Sets logged",
                value: "\(snapshot.totalSets)"
            )
            ProgressMetricCard(
                label: "Total volume",
                value: ProgressFormat.compactWeight(snapshot.totalVolume)
            )
            ProgressMetricCard(
                label: "Personal bests",
                value: "\(snapshot.personalBestCount)"
            )
        }
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) { Divider().overlay(Color.fwbLine.opacity(0.6)) }
    }
}

private struct ProgressMetricCard: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(FWBFont.caption2.weight(.medium))
                .foregroundStyle(Color.fwbMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct TrainingVolumeCard: View {
    let points: [ProgressVolumePoint]
    @State private var axisByMonth = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("VOLUME PER WORKOUT (LB)")
                    .font(FWBFont.caption.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(Color.fwbMuted)
                Spacer()
                Menu {
                    Button("Week") { axisByMonth = false }
                    Button("Month") { axisByMonth = true }
                } label: {
                    Text(axisByMonth ? "Month ⌄" : "Week ⌄")
                        .font(FWBFont.caption.weight(.semibold))
                        .foregroundStyle(Color.fwbLime)
                        .frame(minHeight: 44)
                }
                .accessibilityLabel("Chart date labels")
            }

            if points.allSatisfy({ $0.volume <= 0 }) {
                Text("Log weight and reps to start your volume chart.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
                    .frame(maxWidth: .infinity, minHeight: 150, alignment: .center)
            } else {
                Chart(points) { point in
                    AreaMark(
                        x: .value("Date", point.date),
                        y: .value("Volume", point.volume)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.fwbLime.opacity(0.3), Color.fwbLime.opacity(0.015)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("Date", point.date),
                        y: .value("Volume", point.volume)
                    )
                    .foregroundStyle(Color.fwbLime)
                    .lineStyle(StrokeStyle(lineWidth: 3))

                    PointMark(
                        x: .value("Date", point.date),
                        y: .value("Volume", point.volume)
                    )
                    .foregroundStyle(Color.fwbLime)
                    .symbolSize(42)
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(Color.fwbLine.opacity(0.35))
                        AxisValueLabel(format: axisByMonth ? .dateTime.month(.abbreviated) : .dateTime.month(.abbreviated).day())
                            .foregroundStyle(Color.fwbMuted)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine().foregroundStyle(Color.fwbLine.opacity(0.35))
                        AxisValueLabel {
                            if let volume = value.as(Double.self) {
                                Text(ProgressFormat.compactNumber(volume))
                                    .foregroundStyle(Color.fwbMuted)
                            }
                        }
                    }
                }
                .frame(height: 170)
                .accessibilityLabel("Training volume trend")
                .accessibilityValue("\(points.count) logged training days")
            }

            Text(points.count == 1 ? "Finish another workout to create a trend line." : "\(points.count) logged training days · rest days skipped")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
        }
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) { Divider().overlay(Color.fwbLine.opacity(0.6)) }
    }
}

private struct ProgressLatestBests: View {
    let records: [ProgressExerciseRecord]
    let exercises: [ApprovedExercise]
    let showAll: () -> Void

    private func approvedExercise(for name: String) -> ApprovedExercise? {
        let key = ExerciseNameIdentity.key(for: name)
        return exercises.first { exercise in
            ([exercise.name] + exercise.aliases).contains { ExerciseNameIdentity.key(for: $0) == key }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("LATEST PERSONAL BESTS")
                    .font(FWBFont.caption.weight(.bold))
                    .tracking(1)
                    .foregroundStyle(Color.fwbMuted)
                Spacer()
                Button("See all \(records.count) ›", action: showAll)
                    .font(FWBFont.caption.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                    .frame(minHeight: 44)
            }
            if records.isEmpty {
                Text("Log a working set to see your personal bests.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
            } else {
                ForEach(records.sorted { $0.latestDate > $1.latestDate }.prefix(2)) { record in
                    NavigationLink { ProgressExerciseDetailView(record: record) } label: {
                        HStack(spacing: 10) {
                            ProgressExerciseThumbnail(exercise: approvedExercise(for: record.name), name: record.name, size: 44)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(record.name.fwbTitleCased)
                                    .font(FWBFont.subheadline.weight(.bold))
                                    .foregroundStyle(Color.fwbWarmWhite)
                                Text("\(record.workoutCount) workouts · Last done \(ProgressFormat.displayDate(record.latestDate))")
                                    .font(FWBFont.caption)
                                    .foregroundStyle(Color.fwbMuted)
                            }
                            Spacer(minLength: 0)
                            Text(record.bestSetDescription.replacingOccurrences(of: " lb", with: "").replacingOccurrences(of: " reps", with: ""))
                                .font(FWBFont.subheadline.weight(.bold))
                                .foregroundStyle(Color.fwbLime)
                                .lineLimit(1)
                        }
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
                        .contentShape(Rectangle())
                        .overlay(alignment: .bottom) { Divider().overlay(Color.fwbLine.opacity(0.6)) }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct ProgressExerciseThumbnail: View {
    let exercise: ApprovedExercise?
    let name: String
    let size: CGFloat

    private var imageURL: URL? {
        if let approved = exercise?.imageURL.flatMap(URL.init(string:)) { return approved }
#if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("--ui-audit") else { return nil }
        let slug: String?
        switch name.lowercased() {
        case "seated cable row": slug = "seated-cable-row-neutral-grip"
        case "dumbbell chest press": slug = "bosu-dumbbell-chest-press"
        case "romanian deadlift": slug = "barbell-romanian-deadlift"
        default: slug = nil
        }
        return slug.flatMap {
            URL(string: "https://qukdfjeupjhpthfbaonv.supabase.co/storage/v1/object/public/exercise-images/approved/2026-11-04/webp-480/\($0).webp")
        }
#else
        return nil
#endif
    }

    var body: some View {
        Group {
            if let imageURL {
                ExerciseBrandedArtwork(
                    urls: [ExerciseMediaURL.thumbnail(for: imageURL), imageURL].compactMap { $0 },
                    isBranded: ExerciseMediaURL.isBrandedCard(imageURL)
                )
            } else {
                Image(systemName: "dumbbell")
                    .font(FWBFont.headline)
                    .foregroundStyle(Color.fwbLime)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.fwbSurface)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.fwbLine) }
        .accessibilityHidden(true)
    }
}

private struct ExerciseProgressSection: View {
    private let progressRecords: [ProgressExerciseRecord]
    private let exerciseByName: [String: ApprovedExercise]
    @State private var visibleCount = 12
    @State private var muscleFilter = "All"
    @State private var sortByChange = true

    private let filters = ["All", "Legs", "Glutes", "Chest", "Back"]

    private func muscleLabel(for record: ProgressExerciseRecord) -> String {
        let libraryMuscle = exerciseByName[ExerciseNameIdentity.key(for: record.name)]?.primaryMuscle ?? ""
        if !libraryMuscle.isEmpty { return libraryMuscle.fwbTitleCased }
        let name = record.name.lowercased()
        if name.contains("glute") || name.contains("hip thrust") { return "Glutes" }
        if name.contains("chest") || name.contains("pec") { return "Chest" }
        if name.contains("row") || name.contains("lat") || name.contains("pulldown") { return "Back" }
        if name.contains("leg") || name.contains("squat") || name.contains("lunge") || name.contains("deadlift") { return "Legs" }
        return "Exercise"
    }

    private var filteredRecords: [ProgressExerciseRecord] {
        let matching = progressRecords.filter { record in
            guard muscleFilter != "All" else { return true }
            let muscle = muscleLabel(for: record).lowercased()
            return muscle.contains(muscleFilter.lowercased()) ||
                (muscleFilter == "Legs" && ["quad", "hamstring"].contains { muscle.contains($0) })
        }
        return matching.sorted {
            if sortByChange && ($0.workoutCount == 1) != ($1.workoutCount == 1) { return $0.workoutCount > 1 }
            if sortByChange && $0.progressChange != $1.progressChange { return $0.progressChange > $1.progressChange }
            return $0.latestDate > $1.latestDate
        }
    }

    init(records: [ProgressExerciseRecord], exercises: [ApprovedExercise]) {
        progressRecords = records.filter { $0.startingProgressPoint != nil && $0.latestProgressPoint != nil }
        var index: [String: ApprovedExercise] = [:]
        for exercise in exercises {
            for name in [exercise.name] + exercise.aliases {
                let key = ExerciseNameIdentity.key(for: name)
                if index[key] == nil { index[key] = exercise }
            }
        }
        exerciseByName = index
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(filters, id: \.self) { filter in
                        Button { muscleFilter = filter; visibleCount = 12 } label: {
                            Text(filter)
                                .font(FWBFont.footnote.weight(.semibold))
                                .foregroundStyle(muscleFilter == filter ? Color.fwbActionTint : Color.fwbWarmWhite)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 44)
                                .background(muscleFilter == filter ? Color.fwbAccentFill.opacity(0.15) : Color.fwbSurface,
                                            in: Capsule())
                                .overlay { Capsule().strokeBorder(muscleFilter == filter ? Color.fwbAccentFill : .clear) }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(muscleFilter == filter ? .isSelected : [])
                    }
                }
            }

            HStack {
                Text("STARTED VS. NOW · BEST SET")
                    .font(FWBFont.caption2.bold())
                    .tracking(0.7)
                    .foregroundStyle(Color.fwbMuted)
                Spacer()
                Menu {
                    Button("Change") { sortByChange = true }
                    Button("Recent") { sortByChange = false }
                } label: {
                    Text("Sort: \(sortByChange ? "Change" : "Recent") ⌄")
                        .font(FWBFont.caption.bold())
                        .foregroundStyle(Color.fwbLime)
                        .frame(minHeight: 44)
                }
            }

            if progressRecords.isEmpty {
                Text("Log an exercise to see your lift progress here.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(filteredRecords.prefix(visibleCount)) { record in
                    NavigationLink {
                        ProgressExerciseDetailView(record: record)
                    } label: {
                        ExerciseProgressComparisonCard(
                            record: record,
                            muscle: muscleLabel(for: record),
                            exercise: exerciseByName[ExerciseNameIdentity.key(for: record.name)]
                        )
                    }
                    .buttonStyle(.plain)
                }
                if visibleCount < filteredRecords.count {
                    Button("Show more exercises") { visibleCount += 12 }
                        .font(FWBFont.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
            }
        }
    }
}

private struct ExerciseProgressComparisonCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let record: ProgressExerciseRecord
    let muscle: String
    let exercise: ApprovedExercise?

    private var comparisonLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                ProgressExerciseThumbnail(exercise: exercise, name: record.name, size: 54)
                VStack(alignment: .leading, spacing: 3) {
                Text(record.name.fwbTitleCased)
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .lineLimit(2)
                Text("\(muscle) · \(record.workoutCount) \(record.workoutCount == 1 ? "workout" : "workouts")")
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
                }

                Spacer(minLength: 4)

                Text(record.workoutCount == 1 ? "New" : record.progressChange > 0 ? "▲ \(record.progressChangeDescription)" : record.progressChange < 0 ? "▼ \(ProgressFormat.number(abs(record.progressChange))) lb" : "0 lb")
                    .font(FWBFont.caption.weight(.bold))
                    .foregroundStyle(record.progressChange > 0 && record.workoutCount > 1 ? Color.black : Color.fwbMuted)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(record.progressChange > 0 && record.workoutCount > 1 ? Color.fwbAccentFill : Color.fwbSurface, in: Capsule())
            }

            if record.workoutCount == 1 {
                Text("\(record.latestProgressDescription) · \(ProgressFormat.displayDate(record.latestDate)). Log it once more to see progress.")
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
            } else {
                comparisonLayout {
                    ExerciseProgressValue(label: "Started", value: record.startingProgressDescription, date: record.startingProgressPoint.map(\.date))
                    Image(systemName: dynamicTypeSize.isAccessibilitySize ? "arrow.down" : "arrow.right")
                        .font(FWBFont.footnote.weight(.bold))
                        .foregroundStyle(Color.fwbLime)
                        .accessibilityHidden(true)
                    ExerciseProgressValue(label: "Now", value: record.latestProgressDescription, date: record.latestProgressPoint.map(\.date))
                }
                if record.progressChange < 0 {
                    Text("Compare reps before reading this as a drop.")
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 10)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { Divider().overlay(Color.fwbLine.opacity(0.6)) }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows complete exercise progress")
    }
}

private struct ExerciseProgressValue: View {
    let label: String
    let value: String
    let date: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(FWBFont.caption2.bold())
                .foregroundStyle(Color.fwbMuted)
            Text(value)
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            if let date {
                Text(ProgressFormat.displayDate(date))
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PersonalRecordsSection: View {
    let records: [ProgressExerciseRecord]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ProgressSectionHeading(
                kicker: "Exercise progress",
                title: "Personal bests",
                detail: "Open an exercise to see its performance history."
            )

            if records.isEmpty {
                Text("Log weight or reps to establish your first personal best.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(records.prefix(6)) { record in
                    NavigationLink {
                        ProgressExerciseDetailView(record: record)
                    } label: {
                        PersonalRecordCard(record: record)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

private struct PersonalRecordCard: View {
    let record: ProgressExerciseRecord

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "trophy.fill")
                .font(FWBFont.headline.weight(.bold))
                .foregroundStyle(Color.fwbBrandPrimaryInk)
                .frame(width: 44, height: 44)
                .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(record.name.fwbTitleCased)
                    .font(FWBFont.headline.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .lineLimit(2)
                Text(record.bestSetDescription)
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                Text("\(record.workoutCount) workouts · Last done \(ProgressFormat.displayDate(record.latestDate))")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(FWBFont.footnote.bold())
                .foregroundStyle(Color.fwbMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { FWBRule(color: Color.fwbLine.opacity(0.6)) }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows exercise progress")
    }
}

private struct ProgressSectionHeading: View {
    let kicker: String
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(kicker)
                .font(FWBFont.caption.weight(.semibold))
                .foregroundStyle(Color.fwbMuted)
            Text(title)
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbHeading)
            Text(detail)
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
        }
    }
}

private struct ProgressExerciseDetailView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    enum Metric: String, CaseIterable, Identifiable {
        case maxWeight = "Max weight"
        case estimatedOneRepMax = "Est. 1RM"
        case volume = "Volume"

        var id: String { rawValue }
    }

    let record: ProgressExerciseRecord

    @State private var metric: Metric = .maxWeight

    private var adaptiveControlLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
    }

    private var detailColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
    }

    private var displayPoints: [ProgressExercisePoint] {
        record.points.filter { value(for: $0) > 0 }
    }

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Personal performance")
                            .font(FWBFont.footnote.bold())
                            .foregroundStyle(Color.fwbLime)
                        Text(record.name.fwbTitleCased)
                            .font(FWBFont.title.weight(.bold))
                            .foregroundStyle(Color.fwbWarmWhite)
                    }

                    LazyVGrid(
                        columns: detailColumns,
                        spacing: 12
                    ) {
                        ProgressDetailMetric(label: "Best set", value: record.bestSetDescription)
                        ProgressDetailMetric(label: "Workouts", value: "\(record.workoutCount)")
                        ProgressDetailMetric(label: "Volume", value: ProgressFormat.compactWeight(record.totalVolume))
                    }

                    FWBRule(color: Color.fwbLine.opacity(0.6))
                    VStack(alignment: .leading, spacing: 16) {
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
                                .accessibilityAddTraits(metric == option ? .isSelected : [])
                            }
                        }

                        if displayPoints.isEmpty {
                            Text("No values have been logged for this metric yet.")
                                .font(FWBFont.subheadline)
                                .foregroundStyle(Color.fwbMuted)
                                .frame(maxWidth: .infinity, minHeight: 170, alignment: .center)
                        } else {
                            Chart(displayPoints) { point in
                                LineMark(
                                    x: .value("Date", point.date),
                                    y: .value(metric.rawValue, value(for: point))
                                )
                                .foregroundStyle(Color.fwbLime)
                                .lineStyle(StrokeStyle(lineWidth: 3))

                                PointMark(
                                    x: .value("Date", point.date),
                                    y: .value(metric.rawValue, value(for: point))
                                )
                                .foregroundStyle(Color.fwbLime)
                                .symbolSize(52)
                            }
                            .chartXAxis {
                                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                                    AxisGridLine().foregroundStyle(Color.fwbLine.opacity(0.35))
                                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                                        .foregroundStyle(Color.fwbMuted)
                                }
                            }
                            .chartYAxis {
                                AxisMarks(position: .leading) { _ in
                                    AxisGridLine().foregroundStyle(Color.fwbLine.opacity(0.35))
                                    AxisValueLabel().foregroundStyle(Color.fwbMuted)
                                }
                            }
                            .frame(height: 220)
                            .accessibilityLabel("\(metric.rawValue) trend for \(record.name)")
                        }
                    }

                    FWBRule(color: Color.fwbLine.opacity(0.6))
                    ProgressSectionHeading(
                        kicker: "Workout history",
                        title: "Recent performances",
                        detail: "\(record.workoutCount) logged workouts"
                    )

                    ForEach(record.points.sorted { $0.date > $1.date }) { point in
                        ProgressPerformanceRow(point: point)
                    }
                }
                .padding(16)
            }
            .observesClientTabDockScroll()
        }
        .fwbInlinePageTitle(Text("Exercise Progress"))
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .animation(.easeOut(duration: 0.18), value: metric)
    }

    private func value(for point: ProgressExercisePoint) -> Double {
        switch metric {
        case .maxWeight: return point.maxWeight
        case .estimatedOneRepMax: return point.estimatedOneRepMax
        case .volume: return point.volume
        }
    }
}

private struct ProgressDetailMetric: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 5) {
            Text(label)
                .font(FWBFont.footnote.bold())
                .foregroundStyle(Color.fwbMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(value)
                .font(FWBFont.footnote.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ProgressPerformanceRow: View {
    let point: ProgressExercisePoint

    var body: some View {
        HStack(spacing: 14) {
            VStack(spacing: 2) {
                Text(ProgressFormat.day(point.date))
                    .font(FWBFont.title3.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                Text(ProgressFormat.month(point.date).uppercased())
                    .font(FWBFont.footnote.bold())
                    .foregroundStyle(Color.fwbLime)
            }
            .frame(width: 44, height: 48)
            .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(point.workoutTitle.fwbTitleCased)
                    .font(FWBFont.headline.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                Text(point.bestSetDescription)
                    .font(FWBFont.footnote.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
            }

            Spacer()

            Text(ProgressFormat.compactWeight(point.volume))
                .font(FWBFont.footnote.weight(.bold))
                .foregroundStyle(Color.fwbMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) { FWBRule(color: Color.fwbLine.opacity(0.6)) }
        .accessibilityElement(children: .combine)
    }
}

private struct ProgressSnapshot {
    let workoutCount: Int
    let totalSets: Int
    let totalVolume: Double
    let personalBestCount: Int
    let volumePoints: [ProgressVolumePoint]
    let exerciseRecords: [ProgressExerciseRecord]

    init(sessions: [WorkoutHistorySession], weeklyGoal: Int, exerciseIdentity: ExerciseHistoryIdentity) {
        let sessions = sessions.filter { $0.records.contains { $0.completedAt != nil } }
        workoutCount = ClientAchievementEngine.evaluate(records: sessions.flatMap(\.records), today: AchievementDisplay.today).workoutCount
        totalSets = sessions.reduce(0) { $0 + $1.strengthSetCount }
        totalVolume = sessions.reduce(0) { $0 + $1.totalVolume }

        volumePoints = Self.makeVolumePoints(sessions: sessions)
        exerciseRecords = Self.makeExerciseRecords(sessions: sessions, exerciseIdentity: exerciseIdentity)
        personalBestCount = exerciseRecords.filter { $0.bestWeight > 0 || $0.bestReps > 0 }.count

    }

    private static func makeVolumePoints(sessions: [WorkoutHistorySession]) -> [ProgressVolumePoint] {
        let datedSessions = sessions.compactMap { session -> (Date, WorkoutHistorySession)? in
            guard let date = ProgressFormat.dateValue(session.entryDate) else { return nil }
            return (date, session)
        }
        let grouped = Dictionary(grouping: datedSessions, by: \.0)

        return grouped.map { date, values in
            ProgressVolumePoint(
                date: date,
                volume: values.reduce(0) { $0 + $1.1.totalVolume }
            )
        }
        .sorted { $0.date < $1.date }
    }

    private static func makeExerciseRecords(sessions: [WorkoutHistorySession],
                                            exerciseIdentity: ExerciseHistoryIdentity) -> [ProgressExerciseRecord] {
        struct Occurrence {
            let session: WorkoutHistorySession
            let exercise: WorkoutHistoryExercise
        }

        let occurrences = sessions.flatMap { session in
            session.exercises(using: exerciseIdentity)
                .filter { !$0.isCardio && WorkoutAssistance.kind($0.name) == nil }
                .map { Occurrence(session: session, exercise: $0) }
        }
        let grouped = Dictionary(grouping: occurrences) { occurrence in
            let name = exerciseIdentity.key(for: occurrence.exercise.name)
            return name.isEmpty ? occurrence.exercise.code.lowercased() : name
        }

        return grouped.compactMap { id, occurrences in
            guard let first = occurrences.first else { return nil }
            let points = occurrences.compactMap { occurrence -> ProgressExercisePoint? in
                guard let date = ProgressFormat.dateValue(occurrence.session.entryDate) else { return nil }
                let workingRecords = occurrence.exercise.records.filter(\.countsTowardWorkingMetrics)
                guard !workingRecords.isEmpty else { return nil }
                let bestRecord = workingRecords.max { left, right in
                    let leftScore = left.weightUsed > 0 ? left.weightUsed * (1 + (left.reps ?? 0) / 30) : (left.reps ?? 0)
                    let rightScore = right.weightUsed > 0 ? right.weightUsed * (1 + (right.reps ?? 0) / 30) : (right.reps ?? 0)
                    return leftScore < rightScore
                }
                let maxWeight = workingRecords.map(\.weightUsed).max() ?? 0
                let maxReps = workingRecords.compactMap(\.reps).max() ?? 0
                let estimatedOneRepMax = workingRecords.map { record in
                    guard record.weightUsed > 0, let reps = record.reps, reps > 0 else { return 0 }
                    return record.weightUsed * (1 + reps / 30)
                }
                .max() ?? 0

                return ProgressExercisePoint(
                    id: "\(occurrence.session.id)|\(id)",
                    date: date,
                    workoutTitle: occurrence.session.workoutTitle,
                    maxWeight: maxWeight,
                    bestReps: maxReps,
                    estimatedOneRepMax: estimatedOneRepMax,
                    volume: occurrence.exercise.totalVolume,
                    bestSetDescription: ProgressFormat.setDescription(
                        weight: bestRecord?.weightUsed ?? 0,
                        reps: bestRecord?.reps ?? 0
                    )
                )
            }
            .sorted { $0.date < $1.date }

            guard let latest = points.last else { return nil }
            let bestPoint = points.max {
                let left = $0.estimatedOneRepMax > 0 ? $0.estimatedOneRepMax : $0.bestReps
                let right = $1.estimatedOneRepMax > 0 ? $1.estimatedOneRepMax : $1.bestReps
                return left < right
            }

            return ProgressExerciseRecord(
                id: id,
                name: first.exercise.name.isEmpty ? "Exercise" : first.exercise.name,
                latestDate: latest.date,
                points: points,
                bestWeight: points.map(\.maxWeight).max() ?? 0,
                bestReps: points.map(\.bestReps).max() ?? 0,
                bestSetDescription: bestPoint?.bestSetDescription ?? "No result",
                totalVolume: points.reduce(0) { $0 + $1.volume }
            )
        }
        .filter { $0.bestWeight > 0 || $0.bestReps > 0 }
        .sorted { left, right in
            if left.strengthScore == right.strengthScore {
                return left.latestDate > right.latestDate
            }
            return left.strengthScore > right.strengthScore
        }
    }

}

private struct ProgressVolumePoint: Identifiable {
    let date: Date
    let volume: Double

    var id: Date { date }
}

private struct ProgressExerciseRecord: Identifiable {
    let id: String
    let name: String
    let latestDate: Date
    let points: [ProgressExercisePoint]
    let bestWeight: Double
    let bestReps: Double
    let bestSetDescription: String
    let totalVolume: Double

    var workoutCount: Int { points.count }
    var strengthScore: Double {
        points.map(\.estimatedOneRepMax).max() ?? 0
    }

    private var tracksWeight: Bool {
        points.contains { $0.maxWeight > 0 }
    }

    private var comparablePoints: [ProgressExercisePoint] {
        points.filter { tracksWeight ? $0.maxWeight > 0 : $0.bestReps > 0 }
    }

    var startingProgressPoint: ProgressExercisePoint? { comparablePoints.first }
    var latestProgressPoint: ProgressExercisePoint? { comparablePoints.last }

    var progressChange: Double {
        guard let startingProgressPoint, let latestProgressPoint else { return 0 }
        return progressValue(for: latestProgressPoint) - progressValue(for: startingProgressPoint)
    }

    var startingProgressDescription: String {
        guard let startingProgressPoint else { return "—" }
        return progressDescription(for: startingProgressPoint)
    }

    var latestProgressDescription: String {
        guard let latestProgressPoint else { return "—" }
        return progressDescription(for: latestProgressPoint)
    }

    var progressChangeDescription: String {
        let prefix = progressChange > 0 ? "+" : ""
        let unit = tracksWeight ? " lb" : " reps"
        return "\(prefix)\(ProgressFormat.number(progressChange))\(unit)"
    }

    private func progressValue(for point: ProgressExercisePoint) -> Double {
        tracksWeight ? point.maxWeight : point.bestReps
    }

    private func progressDescription(for point: ProgressExercisePoint) -> String {
        let unit = tracksWeight ? " lb" : " reps"
        return "\(ProgressFormat.number(progressValue(for: point)))\(unit)"
    }
}

private struct ProgressExercisePoint: Identifiable {
    let id: String
    let date: Date
    let workoutTitle: String
    let maxWeight: Double
    let bestReps: Double
    let estimatedOneRepMax: Double
    let volume: Double
    let bestSetDescription: String
}


private enum ProgressFormat {
    private static let databaseDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let displayDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "d"
        return formatter
    }()

    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM"
        return formatter
    }()

    static func dateValue(_ value: String) -> Date? {
        databaseDate.date(from: value)
    }

    static func displayDate(_ date: Date) -> String {
        displayDateFormatter.string(from: date)
    }

    static func day(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    static func month(_ date: Date) -> String {
        monthFormatter.string(from: date)
    }

    static func number(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    static func compactNumber(_ value: Double) -> String {
        if abs(value) >= 1_000_000 {
            return "\(number(value / 1_000_000))M"
        }
        if abs(value) >= 1_000 {
            return "\(number(value / 1_000))K"
        }
        return number(value)
    }

    static func compactWeight(_ value: Double) -> String {
        "\(compactNumber(value)) lb"
    }

    static func setDescription(weight: Double, reps: Double) -> String {
        if weight > 0, reps > 0 {
            return "\(number(weight)) lb × \(number(reps)) reps"
        }
        if weight > 0 {
            return "\(number(weight)) lb"
        }
        if reps > 0 {
            return "\(number(reps)) reps"
        }
        return "Logged set"
    }
}
