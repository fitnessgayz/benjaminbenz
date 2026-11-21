import SwiftUI
import Supabase

struct CommunityLeaderboardView: View {
    let account: SignedInAccount
    @State private var leaderboard: CommunityLeaderboard?
    @State private var metric: CommunityLeaderboardMetric = .workouts
    @State private var isSaving = false
    @State private var message: String?

    private var client: SupabaseClient { AppConfiguration.supabase }
    private var isAuthorized: Bool { !account.isCoach && client.auth.currentUser?.id == account.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Weekly Leaderboard", systemImage: "trophy")
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbHeading)
                .accessibilityAddTraits(.isHeader)
            if let leaderboard {
                Text(leaderboard.weekLabel)
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbMuted)
                sharingControls(leaderboard)
                Divider()
                Picker("Rank by", selection: $metric) {
                    ForEach(CommunityLeaderboardMetric.allCases) { choice in
                        Text(choice.rawValue).tag(choice)
                            .accessibilityLabel(choice == .badges ? "Badges earned" : choice.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                rankings(leaderboard)
            } else if message == nil {
                ProgressView("Loading leaderboard")
            }
            if let message {
                Text(message)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                Button("Try again") { Task { await load() } }
                    .buttonStyle(FWBSecondaryButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
        .accessibilityIdentifier("community.weeklyLeaderboard")
        .task(id: account.id) { await load() }
    }

    @ViewBuilder
    private func sharingControls(_ leaderboard: CommunityLeaderboard) -> some View {
        if leaderboard.canParticipate {
            Toggle("Share my leaderboard activity", isOn: Binding(
                get: { self.leaderboard?.sharingEnabled ?? false },
                set: { enabled in Task { await setSharing(enabled) } }
            ))
            .font(FWBFont.subheadline.weight(.semibold))
            .tint(.fwbLime)
            .disabled(isSaving)
            .accessibilityIdentifier("community.leaderboard.sharing")
            Text("Sharing is on by default. Other members see your nickname, avatar, and weekly activity counts.")
                .font(FWBFont.caption)
                .foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            NavigationLink {
                CommunitySettingsView(account: account)
            } label: {
                Text("Create a Community profile to appear here")
                    .font(FWBFont.subheadline.weight(.semibold))
            }
        }
    }

    @ViewBuilder
    private func rankings(_ leaderboard: CommunityLeaderboard) -> some View {
        let entries = leaderboard.entries.filter { leaderboard.sharingEnabled || !$0.isOwn }
        let ranked = metric.rank(entries)
        if ranked.isEmpty {
            Text(metric.emptyMessage)
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
        }
        ForEach(Array(ranked.enumerated()), id: \.offset) { _, row in
            HStack(spacing: 10) {
                Text(row.rank.formatted())
                    .font(FWBFont.headline.monospacedDigit())
                    .foregroundStyle(row.rank == 1 ? Color.fwbHeading : Color.fwbMuted)
                    .frame(minWidth: 26, alignment: .leading)
                    .accessibilityLabel("Rank \(row.rank)")
                CommunityMemberAvatar(emojiID: row.entry.avatarID, photoPath: nil, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.entry.nickname).font(FWBFont.subheadline.weight(.semibold))
                    if row.entry.isOwn {
                        Text("You").font(FWBFont.caption).foregroundStyle(Color.fwbMuted)
                    }
                }
                Spacer(minLength: 4)
                Text(metric.label(for: row.count))
                    .font(FWBFont.footnote.monospacedDigit())
                    .foregroundStyle(Color.fwbLime)
                    .multilineTextAlignment(.trailing)
            }
            .padding(10)
            .background(Color.fwbSurfaceSoft, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .combine)
        }
    }

    private func load() async {
        guard isAuthorized else {
            message = "Sign in as a client to see the leaderboard."
            return
        }
        message = nil
        do {
            let result: CommunityLeaderboard = try await client.rpc("community_weekly_leaderboard").execute().value
            guard !Task.isCancelled, isAuthorized else { return }
            leaderboard = result
        } catch {
            guard !Task.isCancelled, isAuthorized else { return }
            message = "Couldn’t load the leaderboard."
        }
    }

    private func setSharing(_ enabled: Bool) async {
        guard isAuthorized, !isSaving, leaderboard?.canParticipate == true else { return }
        message = nil
        isSaving = true
        defer { isSaving = false }
        do {
            let saved: Bool = try await client.rpc(
                "community_set_leaderboard_sharing", params: ["p_enabled": enabled]
            ).execute().value
            guard isAuthorized else { return }
            leaderboard?.sharingEnabled = saved
            await load()
        } catch {
            if isAuthorized { message = "Couldn’t save your leaderboard sharing choice." }
        }
    }

}

private struct CommunityLeaderboard: Decodable {
    let weekStart: String
    let canParticipate: Bool
    var sharingEnabled: Bool
    let entries: [CommunityLeaderboardEntry]

    enum CodingKeys: String, CodingKey {
        case weekStart = "week_start", canParticipate = "can_participate"
        case sharingEnabled = "sharing_enabled", entries
    }

    static var weekFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.timeZone = TimeZone(identifier: "America/Los_Angeles")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    var weekLabel: String {
        let formatter = Self.weekFormatter
        guard let start = formatter.date(from: weekStart) else { return "Resets Mondays · Pacific time" }
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return "Week of \(formatter.string(from: start)) · Pacific time"
    }
}

private struct CommunityLeaderboardEntry: Decodable {
    let nickname: String
    let avatarID: String
    let workoutCount: Int
    let checkInCount: Int?
    let prCount: Int?
    let badgeCount: Int?
    let isOwn: Bool

    enum CodingKeys: String, CodingKey {
        case nickname, avatarID = "avatar_id", workoutCount = "workout_count", isOwn = "is_own"
        case checkInCount = "check_in_count", prCount = "pr_count", badgeCount = "badge_count"
    }
}

private enum CommunityLeaderboardMetric: String, CaseIterable, Identifiable {
    case workouts = "Workouts"
    case checkIns = "Check-ins"
    case prs = "PRs"
    case badges = "Badges"

    var id: Self { self }

    var emptyMessage: String {
        switch self {
        case .workouts: "No workouts on the leaderboard this week."
        case .checkIns: "No check-ins on the leaderboard this week."
        case .prs: "No personal records on the leaderboard this week."
        case .badges: "No badges earned on the leaderboard this week."
        }
    }

    func label(for count: Int) -> String {
        let formatted = count.formatted()
        switch self {
        case .workouts: return count == 1 ? "1 workout" : "\(formatted) workouts"
        case .checkIns: return count == 1 ? "1 check-in" : "\(formatted) check-ins"
        case .prs: return count == 1 ? "1 PR" : "\(formatted) PRs"
        case .badges: return count == 1 ? "1 badge earned" : "\(formatted) badges earned"
        }
    }

    func rank(_ entries: [CommunityLeaderboardEntry]) -> [(entry: CommunityLeaderboardEntry, count: Int, rank: Int)] {
        let scores = entries.compactMap { entry -> (entry: CommunityLeaderboardEntry, count: Int)? in
            let count = switch self {
            case .workouts: entry.workoutCount
            case .checkIns: entry.checkInCount ?? 0
            case .prs: entry.prCount ?? 0
            case .badges: entry.badgeCount ?? 0
            }
            guard count > 0 else { return nil }
            return (entry, count)
        }.sorted { first, second in
            if first.count == second.count {
                return first.entry.nickname.localizedStandardCompare(second.entry.nickname) == .orderedAscending
            }
            return first.count > second.count
        }
        var rank = 0
        var previousCount = 0
        return scores.enumerated().map { index, score in
            if score.count != previousCount { rank = index + 1 }
            previousCount = score.count
            return (score.entry, score.count, rank)
        }
    }
}
