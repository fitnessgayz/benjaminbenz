import SwiftUI

struct ClientProfileActivityFeed: View {
    let account: SignedInAccount
    let sessions: [WorkoutHistorySession]
    let achievements: AchievementSnapshot?
    let gymVisits: [GymVisit]
    let historyState: WorkoutHistoryStore.LoadState
    let isPreview: Bool
    let refreshID: UUID
    let retry: () async -> Void

    @Environment(\.clientNavigationTabIsSelected) private var isSelected
    @Environment(\.activeWorkoutSessionStore) private var activeWorkoutStore
    @State private var visibleCount = 12
    @State private var sharedActivity = ClientProfileSharedActivity()
    @State private var sharedRequest = UUID()
    @State private var squadCapabilityOwner: UUID?
    @State private var squadShareSelection: SquadWorkoutShareSelection?

    var body: some View {
        let entries = Activity.entries(sessions: sessions, achievements: achievements, gymVisits: gymVisits)
        LazyVStack(alignment: .leading, spacing: 10) {
            Text("Activity Feed")
                .font(FWBFont.title3.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            if entries.isEmpty {
                switch historyState {
                case .idle, .loading: ProgressView("Loading activity")
                case .failed(let message):
                    Text(message).font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
                    Button("Try Again") { Task { await retry() } }
                        .buttonStyle(FWBSecondaryButtonStyle())
                case .loaded:
                    Text("Your logged workouts, gym check-ins, PRs, and earned badges will appear here.")
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbMuted)
                }
            }
            ForEach(entries.prefix(visibleCount)) { entry in
                switch entry.content {
                case .workout(let session):
                    ProfileWorkoutActivityCard(
                        session: session, shared: session.sessionID.flatMap { sharedActivity.workouts[$0] },
                        account: account, shareSummary: shareSummary(for: session), onShareToSquad: shareAction(for: session)
                    )
                case .checkIn(let visit):
                    VStack(alignment: .leading, spacing: 5) {
                        ProfileActivityRow(title: "Gym Check-In", subtitle: visit.gymName, date: entry.day,
                                           icon: "mappin", color: .profileActivityGreen, kind: "checkIn")
                        if let shared = sharedActivity.gymCheckIns[visit.entryDate] {
                            ProfileSharedPostActions(shared: shared, account: account, headline: shared.thread.headline)
                                .padding(.leading, 44)
                                .accessibilityIdentifier("profile.activity.checkIn.sharedActions")
                        }
                    }
                case .achievement(let event):
                    if event.kind == .pr {
                        ProfileActivityRow(title: event.title, subtitle: event.detail, date: entry.day,
                                           icon: "trophy", color: .profileActivityPurple, kind: "pr")
                    } else {
                        ProfileActivityRow(title: "Badge Earned", subtitle: event.title, date: entry.day,
                                           icon: "medal", color: .fwbGoldText, kind: "badge")
                    }
                }
            }
            if entries.count > visibleCount {
                Button("Show More Activity") { visibleCount += 12 }
                    .buttonStyle(FWBSecondaryButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Color.fwbWarmWhite)
        .accessibilityIdentifier("profile.activity")
        .task(id: isSelected) { await refreshSharedActivity() }
        .sheet(item: $squadShareSelection) { SquadWorkoutShareSheet(selection: $0) }
        .onChange(of: refreshID) { _, _ in
            Task { await refreshSharedActivity() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbWorkoutHistoryDidChange)) { _ in
            Task { await refreshSharedActivity() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbCommunitySettingsChanged)) { _ in
            Task { await refreshSharedActivity() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbForegroundRefresh)) { _ in
            Task { await refreshSharedActivity() }
        }
    }

    private func refreshSharedActivity() async {
        let revision = UUID()
        sharedRequest = revision
        sharedActivity = .init()
        squadCapabilityOwner = nil
        guard isSelected, !isPreview, !account.isCoach else { return }
        async let capability = SquadWorkoutTemplateRepository().available(owner: account.id)
        async let activity = ClientProfileSharedActivity.load(for: account)
        let (canShare, updated) = await (capability, activity)
        guard !Task.isCancelled, sharedRequest == revision,
              SquadWorkoutTemplateRepository().isOwner(account.id) else { return }
        squadCapabilityOwner = canShare ? account.id : nil
        sharedActivity = updated
    }

    private func shareAction(for session: WorkoutHistorySession) -> (() -> Void)? {
        guard shareSelection(for: session) != nil else { return nil }
        return { squadShareSelection = shareSelection(for: session) }
    }

    private func shareSummary(for session: WorkoutHistorySession) -> String? {
        shareAvailability(for: session) == .none ? nil : session.savedWorkoutShareSummary
    }

    private func shareSelection(for session: WorkoutHistorySession) -> SquadWorkoutShareSelection? {
        guard let id = session.sessionID, shareAvailability(for: session) == .summaryAndSquad else { return nil }
        return SquadWorkoutShareSelection(session: id, owner: account.id)
    }

    private func shareAvailability(for session: WorkoutHistorySession) -> ProfileWorkoutShareEligibility {
        guard let id = session.sessionID else { return .none }
        return .options(
            capabilityConfirmed: squadCapabilityOwner == account.id,
            isCurrentOwnProfile: !isPreview && !account.isCoach && isSelected
                && SquadWorkoutTemplateRepository().isOwner(account.id),
            isActiveWorkout: activeWorkoutStore?.session?.id == id,
            hasPersistedCompletion: session.records.contains {
                $0.hasSessionIdentity && $0.sessionID == id && $0.rowID != nil && $0.updatedAt != nil && $0.completedAt != nil
            }
        )
    }

    private struct Activity: Identifiable {
        enum Content {
            case workout(WorkoutHistorySession)
            case checkIn(GymVisit)
            case achievement(ClientAchievementEvent)

            var order: Int {
                switch self {
                case .workout: 0
                case .achievement(let event): event.kind == .pr ? 1 : 2
                case .checkIn: 3
                }
            }
        }

        let id: String
        let day: String
        let time: Date?
        let content: Content

        static func entries(sessions: [WorkoutHistorySession], achievements: AchievementSnapshot?, gymVisits: [GymVisit]) -> [Self] {
            let today = AchievementDisplay.today
            var times: [String: Date] = [:]
            var activities: [Self] = []
            for session in sessions where !session.records.isEmpty && session.entryDate <= today {
                let key = ClientAchievementEngine.sessionKey(sessionID: session.sessionID,
                    entryDate: session.entryDate, workoutTitle: session.workoutTitle)
                let time = session.records.compactMap(\.completedAt).max()
                times[key] = time
                activities.append(.init(id: "workout:\(session.id)|\(session.entryDate)|\(session.workoutTitle)",
                                       day: session.entryDate, time: time, content: .workout(session)))
            }
            activities += gymVisits.map { visit in
                .init(id: "gym:\(visit.entryDate)", day: visit.entryDate, time: nil, content: .checkIn(visit))
            }
            for event in achievements?.events ?? [] {
                activities.append(.init(id: event.id, day: event.date, time: times[event.sessionID],
                                        content: .achievement(event)))
            }
            return activities.sorted { lhs, rhs in
                if lhs.day != rhs.day { return lhs.day > rhs.day }
                if lhs.time != rhs.time { return (lhs.time ?? .distantPast) > (rhs.time ?? .distantPast) }
                if lhs.content.order != rhs.content.order { return lhs.content.order < rhs.content.order }
                return lhs.id < rhs.id
            }
        }
    }
}

enum ProfileWorkoutShareEligibility: Equatable {
    case none, summary, summaryAndSquad

    static func options(capabilityConfirmed: Bool, isCurrentOwnProfile: Bool,
                        isActiveWorkout: Bool, hasPersistedCompletion: Bool) -> Self {
        guard isCurrentOwnProfile, !isActiveWorkout, hasPersistedCompletion else { return .none }
        return capabilityConfirmed ? .summaryAndSquad : .summary
    }
}

private struct ProfileWorkoutActivityCard: View {
    let session: WorkoutHistorySession
    let shared: ClientProfileSharedPost?
    let account: SignedInAccount
    let shareSummary: String?
    let onShareToSquad: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsAllExercises = false

    private var title: String { session.workoutTitle.fwbWorkoutDisplayTitle }

    var body: some View {
        let exercises = session.exercises.map { exercise in
            ExerciseRow(id: exercise.id, name: exercise.name, sets: exercise.records.filter { !$0.isWarmUp }.count)
        }.filter { $0.sets > 0 }

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("Workout", systemImage: "dumbbell")
                    .font(FWBFont.caption.weight(.semibold))
                    .foregroundStyle(Color.profileActivityGreen)
                Spacer(minLength: 0)
                if shared != nil {
                    Text("Shared")
                        .font(FWBFont.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.fwbSurfaceSoft, in: Capsule())
                }
                ProfileActivityDate(day: session.entryDate)
            }

            VStack(alignment: .leading, spacing: 4) {
                NavigationLink {
                    WorkoutHistoryDetailView(session: session)
                } label: {
                    HStack(spacing: 8) {
                        Text(title)
                            .font(FWBFont.headline.weight(.bold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.right")
                            .font(FWBFont.caption.weight(.semibold))
                            .foregroundStyle(Color.fwbHeading)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the workout log")
                .accessibilityIdentifier("profile.activity.workout.detail")
                if let gym = session.gymName {
                    Label(gym, systemImage: "mappin")
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                }
            }

            let metricsLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
            metricsLayout {
                metric("Duration", duration)
                metric("Sets", session.totalSets.formatted())
                if !session.isCardioOnly {
                    metric("Volume", "\(session.totalVolume.formatted(.number.precision(.fractionLength(0...1)))) lb")
                }
            }

            if !exercises.isEmpty {
                FWBRule()
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(exercises.prefix(showsAllExercises ? exercises.count : 2)) { exercise in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(exercise.name)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(exercise.sets == 1 ? "1 set" : "\(exercise.sets.formatted()) sets")
                                .foregroundStyle(Color.fwbMuted)
                        }
                        .font(FWBFont.footnote)
                        .accessibilityElement(children: .combine)
                    }
                    if exercises.count > 2 {
                        Button(showsAllExercises ? "Show Fewer Exercises" : "See \(exercises.count - 2) More Exercises") {
                            showsAllExercises.toggle()
                        }
                        .font(FWBFont.footnote.weight(.semibold))
                        .foregroundStyle(Color.fwbHeading)
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)
                        .accessibilityAddTraits(showsAllExercises ? .isSelected : [])
                        .accessibilityIdentifier("profile.activity.workout.exercises")
                    }
                }
            }

            if shared != nil || shareSummary != nil {
                FWBRule()
                HStack(alignment: .bottom, spacing: 8) {
                    if let shared {
                        ProfileSharedPostActions(shared: shared, account: account, headline: title)
                    }
                    Spacer(minLength: 0)
                    if let shareSummary {
                        Menu {
                            if let onShareToSquad {
                                Button(action: onShareToSquad) {
                                    Label("Share to Squad", systemImage: "person.2")
                                }
                            }
                            ShareLink(item: shareSummary) {
                                Label("Share Summary…", systemImage: "square.and.arrow.up")
                            }
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.headline)
                                .foregroundStyle(Color.fwbLime)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Share workout")
                        .accessibilityHint("Opens sharing options")
                        .accessibilityIdentifier("profile.activity.workout.share")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(FWBFont.caption)
                .foregroundStyle(Color.fwbMuted)
            Text(value)
                .font(FWBFont.subheadline.weight(.semibold))
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var duration: String {
        let minutes = session.workoutDurationSeconds.map { $0 / 60 }
            ?? (session.isCardioOnly ? session.totalCardioMinutes : 0)
        guard minutes.isFinite && minutes > 0 else { return "—" }
        let rounded = max(1, minutes.rounded())
        let hours = (rounded / 60).rounded(.down)
        let remaining = rounded.truncatingRemainder(dividingBy: 60)
        if hours == 0 { return "\(remaining.formatted()) min" }
        return remaining == 0 ? "\(hours.formatted()) hr" : "\(hours.formatted()) hr \(remaining.formatted()) min"
    }

    private struct ExerciseRow: Identifiable {
        let id: String
        let name: String
        let sets: Int
    }
}

private struct ProfileSharedPostActions: View {
    let shared: ClientProfileSharedPost
    let account: SignedInAccount
    let headline: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { actions }
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 6) { actions }
        }
    }

    @ViewBuilder
    private var actions: some View {
        // This is the signed-in user's own post: show props received, not a self-props action.
        Label(shared.propsCount == 1 ? "1 prop" : "\(shared.propsCount.formatted()) props", systemImage: "hand.thumbsup")
            .font(FWBFont.footnote.weight(.semibold))
            .foregroundStyle(Color.fwbMuted)
        if shared.allowsComments {
            CommunityWallCommentsButton(
                thread: .init(id: shared.thread.id, authorName: shared.thread.authorName, headline: headline),
                accountID: account.id, canPost: true, joinAccount: account
            )
        }
    }
}

private struct ProfileActivityRow: View {
    let title: String
    let subtitle: String?
    let date: String
    let icon: String
    let color: Color
    let kind: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(FWBFont.footnote.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(FWBFont.subheadline.weight(.semibold))
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            ProfileActivityDate(day: date)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("profile.activity.\(kind)")
    }
}

private struct ProfileActivityDate: View {
    let day: String

    var body: some View {
        Text(ClientStatsStore.apiDateFormatter.date(from: day)?.formatted(.dateTime.month(.abbreviated).day()) ?? day)
            .font(FWBFont.caption)
            .foregroundStyle(Color.fwbMuted)
            .fixedSize(horizontal: true, vertical: false)
    }
}

private extension Color {
    static let profileActivityGreen = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 87 / 255, green: 220 / 255, blue: 163 / 255, alpha: 1)
            : UIColor(red: 17 / 255, green: 111 / 255, blue: 71 / 255, alpha: 1)
    })

    static let profileActivityPurple = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 199 / 255, green: 164 / 255, blue: 1, alpha: 1)
            : UIColor(red: 86 / 255, green: 47 / 255, blue: 153 / 255, alpha: 1)
    })
}
