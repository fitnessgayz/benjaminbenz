import Charts
import SwiftUI

enum AchievementDisplay {
    static var today: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    static func color(_ tier: String) -> Color {
        switch tier {
        case "silver": Color(red: 0.38, green: 0.49, blue: 0.60)
        case "gold": Color(red: 0.66, green: 0.43, blue: 0.05)
        case "platinum": Color(red: 0.46, green: 0.34, blue: 0.72)
        default: Color(red: 0.67, green: 0.36, blue: 0.19)
        }
    }
}

struct ClientBadgesView: View {
    let clientEmail: String
    @StateObject private var history: WorkoutHistoryStore

    init(clientEmail: String, history: WorkoutHistoryStore? = nil) {
        self.clientEmail = clientEmail
        _history = StateObject(wrappedValue: history ?? WorkoutHistoryStore())
    }

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()
            switch history.state {
            case .idle, .loading:
                FWBLoadingState(
                    title: "Loading your badges",
                    message: "Your milestones grow with every completed workout."
                )
            case .loaded:
                if history.hasCompleteHistory {
                    ScrollView {
                        QuarterlyGoalsPanel(clientEmail: clientEmail, badgesOnly: true).padding(16)
                        ClientAchievementsSection(
                            snapshot: ClientAchievementEngine.evaluate(
                                records: history.sessions.flatMap(\.records),
                                today: AchievementDisplay.today
                            )
                        )
                        .padding(16)
                    }
                    .refreshable { await history.reload(email: clientEmail) }
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "trophy")
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundStyle(Color.fwbLime)
                        Text("Connect to refresh your badges and level.")
                            .font(FWBFont.subheadline)
                            .foregroundStyle(Color.fwbMuted)
                            .multilineTextAlignment(.center)
                        Button("Try again") {
                            Task { await history.reload(email: clientEmail) }
                        }
                        .buttonStyle(FWBSecondaryButtonStyle())
                        .accessibilityIdentifier("achievements.retry")
                    }
                    .padding(24)
                }
            case .failed(let message):
                FWBErrorState(message: message) {
                    Task { await history.reload(email: clientEmail) }
                }
            }
        }
        .navigationTitle("Your badges")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .task { await history.loadIfNeeded(email: clientEmail) }
        .onReceive(NotificationCenter.default.publisher(for: .fwbForegroundRefresh)) { _ in
            Task { await history.reload(email: clientEmail) }
        }
    }
}

struct ClientProfileBadgeSection: View {
    private enum Sheet: Identifiable {
        case all
        case badge(ClientAchievementBadge)

        var id: String {
            switch self {
            case .all: "all"
            case .badge(let badge): "badge-\(badge.id)"
            }
        }
    }

    let clientEmail: String
    @ObservedObject var history: WorkoutHistoryStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var sheet: Sheet?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Badges")
                    .font(FWBFont.title3.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button("View all") { sheet = .all }
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbLime)
                    .frame(minHeight: 44)
                    .accessibilityLabel("View all badges")
                    .accessibilityIdentifier("profile.badges.viewAll")
            }
            if history.hasCompleteHistory {
                earnedGrid
            } else {
                switch history.state {
                case .idle, .loading:
                    ProgressView("Loading badges")
                        .font(FWBFont.subheadline)
                case .loaded, .failed:
                    Text("Connect to refresh your earned badges.")
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbMuted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Color.fwbWarmWhite)
        .fwbCard()
        .accessibilityIdentifier("profile.badges")
        .sheet(item: $sheet) { destination in
            switch destination {
            case .all:
                NavigationStack {
                    ClientBadgesView(clientEmail: clientEmail, history: history)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { sheet = nil }
                            }
                        }
                }
            case .badge(let badge):
                ClientAchievementDetail(badge: badge)
            }
        }
    }

    @ViewBuilder
    private var earnedGrid: some View {
        let earned = ClientAchievementEngine.evaluate(
            records: history.sessions.flatMap(\.records), today: AchievementDisplay.today
        ).badges.filter(\.unlocked).sorted { ($0.earnedOn ?? "") > ($1.earnedOn ?? "") }
        if earned.isEmpty {
            Text("Your earned badges will appear here.")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
        } else {
            let columns = Array(repeating: GridItem(.flexible(), spacing: 8),
                                count: dynamicTypeSize.isAccessibilitySize ? 1 : 3)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(earned.prefix(6)) { badge in
                    Button { sheet = .badge(badge) } label: {
                        VStack(spacing: 3) {
                            ClientAchievementArtwork(badgeID: badge.id, size: 38)
                            Text(badge.title)
                                .font(FWBFont.caption.weight(.semibold))
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("View badge details")
                    .accessibilityIdentifier("profile.badges.\(badge.id)")
                }
            }
        }
    }
}

struct ClientProfileTrainingSnapshot: View {
    private enum Metric: String, CaseIterable {
        case duration = "Duration"
        case volume = "Volume"
        case reps = "Reps"

        func amount(for workout: WorkoutHistorySession) -> Double {
            let amount: Double
            switch self {
            case .duration:
                amount = workout.workoutDurationSeconds.map { $0 / 60 } ?? workout.totalCardioMinutes
            case .volume:
                amount = workout.totalVolume
            case .reps:
                amount = workout.totalReps
            }
            return amount.isFinite && amount > 0 ? amount : 0
        }

        func display(_ amount: Double) -> String {
            let count = amount.formatted(.number.precision(.fractionLength(0)))
            switch self {
            case .duration:
                let hours = (amount / 60).rounded(.down)
                guard hours >= 1 else { return "\(count) min" }
                let minutes = amount.truncatingRemainder(dividingBy: 60).rounded(.down)
                return "\(hours.formatted()) hr \(minutes.formatted()) min"
            case .volume:
                return "\(count) lb"
            case .reps:
                return "\(count) reps"
            }
        }
    }

    private enum HistoryRange: Int, CaseIterable {
        case month = 1
        case threeMonths = 3
        case sixMonths = 6

        var label: String { self == .month ? "Last month" : "Last \(rawValue) months" }
    }

    private struct Week: Identifiable {
        let start: Date
        let amount: Double
        var id: Date { start }
    }

    @ObservedObject var history: WorkoutHistoryStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var metric: Metric = .duration
    @State private var range: HistoryRange = .threeMonths

    var body: some View {
        let weeks = weeklyTotals()
        VStack(alignment: .leading, spacing: 14) {
            Text("Training Snapshot")
                .font(FWBFont.title3.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            let headerLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
            headerLayout {
                VStack(alignment: .leading, spacing: 2) {
                    Text("This week")
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                    Text(metric.display(weeks.last?.amount ?? 0))
                        .font(FWBFont.title2.weight(.bold))
                        .foregroundStyle(Color.fwbGoldText)
                        .monospacedDigit()
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                rangeMenu
            }
            metricPicker
            if weeks.contains(where: { $0.amount > 0 }) {
                historyChart(weeks)
            } else if history.state == .idle || history.state == .loading {
                ProgressView("Loading training history")
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                Text(history.hasCompleteHistory ? "No \(metric.rawValue.lowercased()) logged in this range." :
                    "Training history is unavailable.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Color.fwbWarmWhite)
        .fwbCard()
        .accessibilityIdentifier("profile.trainingSnapshot")
    }

    private var rangeMenu: some View {
        Menu {
            Picker("History range", selection: $range) {
                ForEach(HistoryRange.allCases, id: \.self) { option in
                    Text(option.label).tag(option)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(range.label)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
            }
            .font(FWBFont.footnote.weight(.semibold))
            .foregroundStyle(Color.fwbLime)
            .frame(minHeight: 44)
        }
        .accessibilityIdentifier("profile.trainingSnapshot.range")
    }

    private var metricPicker: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 6))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            ForEach(Metric.allCases, id: \.self) { option in
                Button(option.rawValue) { metric = option }
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(metric == option ? Color.fwbLime : Color.fwbWarmWhite)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(metric == option ? Color.fwbLime.opacity(0.15) : Color.fwbSurfaceSoft, in: Capsule())
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(metric == option ? .isSelected : [])
                    .accessibilityIdentifier("profile.trainingSnapshot.metric.\(option.rawValue.lowercased())")
            }
        }
    }

    private func historyChart(_ weeks: [Week]) -> some View {
        Chart(weeks) { week in
            BarMark(x: .value("Week", week.start), y: .value(metric.rawValue, week.amount))
                .cornerRadius(3)
                .foregroundStyle(week.start == weeks.last?.start ? Color.fwbWorkoutAccent : Color.fwbLime)
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                    .foregroundStyle(Color.fwbMuted)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Color.fwbLine)
                AxisValueLabel().foregroundStyle(Color.fwbMuted)
            }
        }
        .frame(height: 130)
        .accessibilityLabel("Weekly \(metric.rawValue.lowercased()), \(range.label.lowercased())")
    }

    private func weeklyTotals() -> [Week] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        let today = calendar.startOfDay(for: Date())
        guard let start = calendar.date(byAdding: .month, value: -range.rawValue, to: today),
              let firstWeek = calendar.dateInterval(of: .weekOfYear, for: start)?.start,
              let lastWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start else { return [] }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.dateFormat = "yyyy-MM-dd"

        var amounts: [Date: Double] = [:]
        for session in history.sessions {
            guard let date = formatter.date(from: session.entryDate), date >= start, date <= today,
                  let week = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { continue }
            amounts[week, default: 0] += metric.amount(for: session)
        }

        var weeks: [Week] = []
        var date = firstWeek
        while date <= lastWeek {
            weeks.append(Week(start: date, amount: amounts[date, default: 0]))
            guard let next = calendar.date(byAdding: .day, value: 7, to: date) else { break }
            date = next
        }
        return weeks
    }
}

struct ClientAchievementArtwork: View {
    let badgeID: String
    var unlocked = true
    var size: CGFloat = 100

    var body: some View {
        Image("achievement-\(badgeID)")
            .renderingMode(.original)
            .resizable()
            .scaledToFit()
            .saturation(unlocked ? 1 : 0.05)
            .opacity(unlocked ? 1 : 0.52)
            .frame(width: size, height: size)
            .overlay(alignment: .bottomTrailing) {
                if !unlocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: size < 80 ? 9 : size > 100 ? 14 : 11, weight: .bold))
                        .foregroundStyle(Color.fwbMuted)
                        .frame(width: size < 80 ? 18 : size > 100 ? 28 : 24,
                               height: size < 80 ? 18 : size > 100 ? 28 : 24)
                        .background(Color.fwbCard, in: Circle())
                        .overlay { Circle().stroke(Color.fwbLine, lineWidth: 1) }
                }
            }
            .accessibilityHidden(true)
    }
}

struct ClientAchievementLevelCard: View {
    let snapshot: AchievementSnapshot
    var compact = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            let headingLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
            headingLayout {
                Text("\(snapshot.level.number)")
                    .font(FWBFont.title.weight(.black))
                    .foregroundStyle(.black)
                    .frame(width: 64, height: 64)
                    .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: 20))
                    .accessibilityLabel("Level \(snapshot.level.number)")
                VStack(alignment: .leading, spacing: 5) {
                    Text(compact ? "YOUR WINS" : "LEVEL \(snapshot.level.number) OF 8")
                        .font(FWBFont.caption.weight(.bold))
                        .foregroundStyle(Color.fwbLime)
                    Text(snapshot.level.name)
                        .font(FWBFont.title3.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(snapshot.xp.formatted()) XP · \(snapshot.badges.filter(\.unlocked).count) badges earned")
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            }
            ProgressView(value: snapshot.level.progress)
                .tint(Color.fwbLime)
                .accessibilityLabel("Progress to next level")
            if let nextXP = snapshot.level.nextXP, let nextName = snapshot.level.nextName {
                Text("\(max(0, nextXP - snapshot.xp).formatted()) XP to \(nextName)")
                    .font(FWBFont.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Top level. Your story keeps growing.")
                    .font(FWBFont.subheadline.weight(.semibold))
            }
            if !compact {
                Text("100 XP per completed workout · 50 XP per new PR · 100 XP per badge")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Color.fwbWarmWhite)
        .fwbCard()
        .accessibilityIdentifier("achievements.level")
    }
}

struct ClientAchievementsSection: View {
    let snapshot: AchievementSnapshot
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var category = "all"
    @State private var selectedBadge: ClientAchievementBadge?

    private var badges: [ClientAchievementBadge] {
        snapshot.badges.filter { category == "all" || $0.category == category }
    }

    private var nextBadge: ClientAchievementBadge? {
        snapshot.badges.filter { !$0.unlocked }.reduce(nil) { best, badge in
            guard let best else { return badge }
            return badge.progress > best.progress ? badge : best
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("YOUR TROPHY ROOM")
                    .font(FWBFont.caption.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                Text("Small wins. Big momentum.")
                    .font(FWBFont.title2.weight(.bold))
                Text("Every finished session moves you forward. Recovery counts. Rest days belong here, too.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
            }
            ClientAchievementLevelCard(snapshot: snapshot)

            if let next = nextBadge {
                let nextLayout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                nextLayout {
                    ClientAchievementArtwork(badgeID: next.id, unlocked: false, size: 56)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("NEXT UP · \(next.title)")
                            .font(FWBFont.headline.weight(.bold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(next.detail).font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
                        ProgressView(value: next.progress).tint(Color.fwbLime)
                        Text("\(min(next.current, next.target)) of \(next.target)")
                            .font(FWBFont.caption.weight(.semibold))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fwbCard()
                .accessibilityElement(children: .combine)
            }

            let filterLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            filterLayout {
                Text("\(snapshot.badges.filter(\.unlocked).count) / \(snapshot.badges.count) earned")
                    .font(FWBFont.subheadline.weight(.bold))
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                Picker("Badge category", selection: $category) {
                    Text("All badges").tag("all")
                    Text("Workouts").tag("workouts")
                    Text("Personal records").tag("records")
                    Text("Consistency").tag("consistency")
                    Text("Recovery").tag("recovery")
                    Text("Cardio").tag("cardio")
                }
                .labelsHidden()
                .accessibilityIdentifier("achievements.category")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2), spacing: 12) {
                ForEach(badges) { badge in
                    Button { selectedBadge = badge } label: {
                        ClientAchievementBadgeCard(badge: badge)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("achievements.badge.\(badge.id)")
                }
            }
            DisclosureGroup("Explore all 8 levels") {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(zip(["Getting Started", "Finding Your Groove", "Momentum Maker", "Consistency Crew", "Dedicated", "Trailblazer", "All-Star", "FWB Legend"], [0, 300, 750, 1_500, 3_000, 5_000, 8_000, 12_000]).enumerated()), id: \.offset) { index, level in
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(index + 1). \(level.0)").font(FWBFont.subheadline.weight(.semibold))
                            Spacer(minLength: 8)
                            Text("\(level.1.formatted()) XP").font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                        }
                    }
                }.padding(.top, 12)
            }
            .font(FWBFont.headline)
            .tint(Color.fwbLime)
            .fwbCard()
            Text("Badges are based on completed, saved workouts. Correcting or deleting a log updates your badges and XP. A PR beats an earlier weight record or bodyweight rep record for the same exercise; your first result sets the baseline.")
                .font(FWBFont.caption)
                .foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Color.fwbWarmWhite)
        .sheet(item: $selectedBadge) { badge in
            ClientAchievementDetail(badge: badge)
        }
    }
}

private struct ClientAchievementBadgeCard: View {
    let badge: ClientAchievementBadge
    var artworkSize: CGFloat = 100

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 6) {
                ClientAchievementArtwork(badgeID: badge.id, unlocked: badge.unlocked, size: artworkSize)
                Text(badge.tier.uppercased())
                    .font(FWBFont.caption2.weight(.bold))
                    .foregroundStyle(Color.fwbMuted)
            }
            .frame(maxWidth: .infinity)
            Text(badge.title).font(FWBFont.headline.weight(.bold)).fixedSize(horizontal: false, vertical: true)
            Text(badge.detail).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text(badge.unlocked ? "✓ Earned" : "Locked · \(min(badge.current, badge.target)) / \(badge.target)")
                .font(FWBFont.caption.weight(.bold))
                .foregroundStyle(badge.unlocked ? Color.fwbLime : Color.fwbMuted)
            ProgressView(value: badge.progress).tint(badge.unlocked ? AchievementDisplay.color(badge.tier) : Color.fwbLime)
        }
        .frame(maxWidth: .infinity, minHeight: 240, alignment: .leading)
        .foregroundStyle(Color.fwbWarmWhite)
        .fwbCard()
        .accessibilityElement(children: .combine)
        .accessibilityHint("View badge details")
    }
}

private struct ClientAchievementDetail: View {
    let badge: ClientAchievementBadge
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ClientAchievementBadgeCard(badge: badge, artworkSize: 128)
                    if let date = badge.earnedOn {
                        Label("Earned \(date)", systemImage: "checkmark.seal.fill")
                            .font(FWBFont.headline).foregroundStyle(Color.fwbLime)
                        ShareLink(item: "I unlocked \(badge.title) on \(FWBBrand.productName)! \(badge.detail)") {
                            Label("Share your win", systemImage: "square.and.arrow.up")
                        }.buttonStyle(FWBPrimaryButtonStyle())
                    } else {
                        Text("Your next win is taking shape. Keep training at your own pace.")
                            .font(FWBFont.body).foregroundStyle(Color.fwbMuted)
                    }
                }.padding(20)
            }
            .background(Color.fwbBackground)
            .navigationTitle("Badge details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.tint(Color.fwbLime)
    }
}

struct ClientBadgeGoalHomeCard: View {
    let clientEmail: String
    var previewMode = false
    @StateObject private var history = WorkoutHistoryStore()

    var body: some View {
        Group {
            if previewMode || history.hasCompleteHistory {
                let snapshot = ClientAchievementEngine.evaluate(
                    records: previewMode ? [] : history.sessions.flatMap(\.records),
                    today: AchievementDisplay.today
                )
                NavigationLink {
                    if previewMode {
                        ScrollView { ClientAchievementsSection(snapshot: snapshot).padding(16) }
                            .background(Color.fwbBackground).navigationTitle("Progress")
                    } else { ProgressDashboardView(clientEmail: clientEmail) }
                } label: {
                    if let badge = featuredBadge(in: snapshot) {
                        HStack(spacing: 14) {
                            ClientAchievementArtwork(
                                badgeID: badge.id,
                                unlocked: badge.unlocked,
                                size: 68
                            )
                            VStack(alignment: .leading, spacing: 5) {
                                Text(badge.unlocked ? "BADGE COMPLETE" : "NEXT BADGE")
                                    .font(FWBFont.caption.weight(.bold))
                                    .foregroundStyle(Color.fwbLime)
                                Text(badge.title)
                                    .font(FWBFont.title3.weight(.bold))
                                    .foregroundStyle(Color.fwbWarmWhite)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(badge.detail)
                                    .font(FWBFont.footnote)
                                    .foregroundStyle(Color.fwbMuted)
                                    .lineLimit(2)
                                ProgressView(value: badge.progress)
                                    .tint(Color.fwbLime)
                                Text("\(min(badge.current, badge.target)) / \(badge.target)")
                                    .font(FWBFont.caption.weight(.semibold))
                                    .foregroundStyle(Color.fwbMuted)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(FWBFont.subheadline.weight(.bold))
                                .foregroundStyle(Color.fwbLime)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fwbCard()
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.badgeGoal")
            } else if history.state == .idle || history.state == .loading {
                HStack(spacing: 12) {
                    ProgressView().tint(Color.fwbLime)
                    Text("Loading your next badge…")
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbMuted)
                }
                .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                .fwbCard()
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Next badge", systemImage: "trophy.fill").font(FWBFont.headline)
                    Text("Connect to refresh your badge goal.").font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
                    Button("Retry") { Task { await history.reload(email: clientEmail) } }.frame(minHeight: 44)
                }.frame(maxWidth: .infinity, alignment: .leading).fwbCard()
            }
        }
        .task(id: clientEmail) { if !previewMode { await history.loadIfNeeded(email: clientEmail) } }
        .onReceive(NotificationCenter.default.publisher(for: .fwbForegroundRefresh)) { _ in
            if !previewMode { Task { await history.reload(email: clientEmail) } }
        }
    }

    private func featuredBadge(in snapshot: AchievementSnapshot) -> ClientAchievementBadge? {
        let locked = snapshot.badges.filter { !$0.unlocked }
        guard !locked.isEmpty else { return snapshot.badges.last }
        let key = ContinuitySync.normalize(email: clientEmail) + AchievementDisplay.today
        let seed = key.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fff_ffff }
        return locked[seed % locked.count]
    }
}
