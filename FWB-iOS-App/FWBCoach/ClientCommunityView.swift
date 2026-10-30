import SwiftUI
import Supabase

private extension Notification.Name {
    static let fwbCommunitySettingsChanged = Notification.Name("fwb.community.settingsChanged")
}

struct CommunityAvatar: Identifiable {
    let id: String
    let emoji: String
    let label: String

    static let options: [CommunityAvatar] = [
        .init(id: "strength", emoji: "💪", label: "Strength"),
        .init(id: "runner", emoji: "🏃", label: "Runner"),
        .init(id: "cycling", emoji: "🚴", label: "Cycling"),
        .init(id: "boxing", emoji: "🥊", label: "Boxing"),
        .init(id: "yoga", emoji: "🧘", label: "Yoga"),
        .init(id: "swimming", emoji: "🏊", label: "Swimming"),
        .init(id: "martial", emoji: "🥋", label: "Martial arts"),
        .init(id: "star", emoji: "⭐", label: "Star"),
        .init(id: "lifting", emoji: "🏋️", label: "Weightlifting"),
        .init(id: "walking", emoji: "🚶", label: "Walking"),
        .init(id: "hiking", emoji: "🥾", label: "Hiking"),
        .init(id: "basketball", emoji: "🏀", label: "Basketball"),
        .init(id: "soccer", emoji: "⚽", label: "Soccer"),
        .init(id: "tennis", emoji: "🎾", label: "Tennis"),
        .init(id: "rowing", emoji: "🚣", label: "Rowing"),
        .init(id: "climbing", emoji: "🧗", label: "Climbing")
    ]

    static func customID(for value: String) -> String? {
        let emoji = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
        let scalars = emoji.unicodeScalars
        guard emoji.count == 1, scalars.count <= 16, emoji.utf8.count <= 64,
              !scalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) ||
                  ($0.value != 0x200D && CharacterSet.controlCharacters.contains($0)) }),
              scalars.contains(where: { ($0.properties.isEmoji && $0.value > 127) || $0.value == 0x20E3 })
        else { return nil }
        return "emoji:\(emoji)"
    }

    static func isValidID(_ id: String) -> Bool {
        options.contains(where: { $0.id == id }) ||
            (id.hasPrefix("emoji:") && customID(for: String(id.dropFirst(6))) == id)
    }

    static func emoji(for id: String) -> String {
        if id.hasPrefix("emoji:"), customID(for: String(id.dropFirst(6))) == id {
            return String(id.dropFirst(6))
        }
        return options.first(where: { $0.id == id })?.emoji ?? "💪"
    }
}

/// Opt-in Community summaries and private connections. Raw records remain private.
struct ClientCommunityView: View {
    private enum Section: String, CaseIterable, Identifiable {
        case wall = "FWB Wall"
        case leaderboard = "Leaderboard"
        case connections = "Connections"
        case challenges = "Challenges"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .wall: "hands.clap"
            case .leaderboard: "trophy"
            case .connections: "person.2"
            case .challenges: "flag.checkered"
            }
        }
        var headline: String {
            switch self {
            case .wall: "Celebrate Every Win"
            case .leaderboard: "Celebrate Your Consistency"
            case .connections: "Connect With Your Training Friends"
            case .challenges: "A Little Friendly Competition"
            }
        }
        var detail: String {
            switch self {
            case .wall: "Give props to the workouts, gym visits, and challenge wins clients choose to share."
            case .leaderboard: "Compare XP, levels, and badges with other clients who choose to join. Weekly rankings give everyone a fresh start."
            case .connections: "Exchange invite codes and accept connections. Choose which milestones your friends can see."
            case .challenges: "Set a weekly workout or gym visit goal with a connection. Both people can compare their counts."
            }
        }
    }

    let account: SignedInAccount
    @State private var section: Section = .wall
    @StateObject private var community: ClientCommunityStore
    @StateObject private var history = WorkoutHistoryStore()
    @State private var enteredCode = ""
    @State private var challengeConnection: CommunityConnection?
    @State private var challengeMetric = "workouts"
    @State private var challengeTarget = 3
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(account: SignedInAccount, opensChallenges: Bool = false) {
        self.account = account
        _section = State(initialValue: opensChallenges ? .challenges : .wall)
        _community = StateObject(wrappedValue: ClientCommunityStore(account: account))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    Image("NavCommunity")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 32, height: 32)
                        .foregroundStyle(Color.fwbLime)
                        .frame(width: 60, height: 60)
                        .background(Color.fwbLime.opacity(0.1), in: RoundedRectangle(cornerRadius: 18))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Better Together")
                            .font(FWBFont.title2.weight(.bold))
                            .foregroundStyle(Color.fwbHeading)
                        Text("Your community. Your connections. Your wins.")
                            .font(FWBFont.subheadline)
                            .foregroundStyle(Color.fwbMuted)
                    }
                }

                NavigationLink {
                    ClientBadgesView(clientEmail: account.email)
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "medal")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(Color.fwbLime)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your XP & Badges")
                                .font(FWBFont.headline)
                                .foregroundStyle(Color.fwbWarmWhite)
                            Text("View your level and earned achievements.")
                                .font(FWBFont.footnote)
                                .foregroundStyle(Color.fwbMuted)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .foregroundStyle(Color.fwbLime)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fwbCard()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("community.achievements")

                sectionPicker

                if section == .wall {
                    wallContent
                    publicProgressContent
                } else if section == .connections {
                    connectionsContent
                } else if section == .challenges {
                    challengesContent
                } else {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Image(systemName: section.icon)
                            .font(.system(size: 30, weight: .medium))
                            .foregroundStyle(Color.fwbLime)
                            .accessibilityHidden(true)
                        Spacer()
                        Text("Coming Soon")
                            .font(FWBFont.caption.weight(.semibold))
                            .foregroundStyle(Color.fwbMuted)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.fwbSurfaceSoft, in: Capsule())
                    }
                    Text(section.headline)
                        .font(FWBFont.title3.weight(.bold))
                        .foregroundStyle(Color.fwbHeading)
                    Text(section.detail)
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fwbCard()
                .accessibilityIdentifier("community.sectionContent")
                }

                Label("Public progress shows only your nickname, avatar, and selected milestones. Workout logs and health records remain private.", systemImage: "lock.shield")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .foregroundStyle(Color.fwbWarmWhite)
        .navigationTitle("Community")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .task {
            await community.load()
            if community.preferences?.badgesOptIn == true || community.preferences?.xpOptIn == true ||
                community.preferences?.workoutCountOptIn == true { await publishAchievements() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbCommunitySettingsChanged)) { _ in
            Task { await community.load() }
        }
        .sheet(item: $challengeConnection) { connection in
            NavigationStack {
                Form {
                    Picker("Goal", selection: $challengeMetric) {
                        Text("Workouts").tag("workouts")
                        Text("Gym visits").tag("gym_visits")
                    }
                    Picker("Each person's seven-day target", selection: $challengeTarget) {
                        ForEach(1...7, id: \.self) { count in
                            Text("\(count)").tag(count)
                        }
                    }
                    Text("Your friend must accept before the seven-day challenge starts. Only the two of you can compare these counts.")
                        .font(FWBFont.footnote)
                }
                .navigationTitle("New challenge")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { challengeConnection = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send") {
                            let selected = connection
                            challengeConnection = nil
                            Task { await community.createChallenge(connection: selected, metric: challengeMetric, target: challengeTarget) }
                        }
                    }
                }
            }
        }
    }

    private var wallContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("FWB Wall")
                    .font(FWBFont.title3.weight(.bold))
                    .foregroundStyle(Color.fwbHeading)
                Spacer(minLength: 4)
                NavigationLink {
                    CommunitySettingsView(account: account)
                } label: {
                    Label("Sharing choices", systemImage: "slider.horizontal.3")
                        .font(FWBFont.caption.weight(.semibold))
                }
                .accessibilityIdentifier("community.wall.manageSharing")
            }
            if community.profile == nil {
                Text("Join Community in Settings to give props to another client's win.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
            if community.wallEvents.isEmpty && community.wallMessage.isEmpty {
                Text("No shared wins in the past 3 days.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
            ForEach(community.wallEvents) { event in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(CommunityAvatar.emoji(for: event.avatarID))
                            .accessibilityHidden(true)
                        Text(event.nickname)
                            .font(FWBFont.subheadline.weight(.semibold))
                        Spacer(minLength: 0)
                        Text(event.occurredDate?.formatted(.dateTime.month(.abbreviated).day())
                            ?? String(event.occurredAt.prefix(10)))
                            .font(FWBFont.caption)
                            .foregroundStyle(Color.fwbMuted)
                    }
                    Text(event.headline).font(FWBFont.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    if !event.isOwn {
                        HStack(spacing: 8) {
                            if event.gaveProps {
                                Label("Props given", systemImage: "checkmark.circle.fill")
                                    .font(FWBFont.caption.weight(.semibold))
                                    .foregroundStyle(Color.fwbHeading)
                            } else {
                                Button("Give props 👏") {
                                    Task { await community.giveWallProps(to: event) }
                                }
                                .font(FWBFont.caption.weight(.bold))
                                .foregroundStyle(Color.black)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 36)
                                .background(Color.fwbAccentFill, in: Capsule())
                                .buttonStyle(.plain)
                                .disabled(!event.canGiveProps || community.wallBusy)
                                .accessibilityIdentifier("community.wall.props.\(event.eventID)")
                            }
                            Spacer(minLength: 0)
                            Text("\(event.propsCount) props")
                                .font(FWBFont.footnote)
                                .foregroundStyle(Color.fwbMuted)
                                .fixedSize()
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.fwbSurfaceSoft, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).stroke(Color.fwbLine, lineWidth: 1) }
            }
            if !community.wallMessage.isEmpty {
                Text(community.wallMessage)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .accessibilityIdentifier("community.wall.status")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
        .accessibilityIdentifier("community.wall")
    }

    private var publicProgressContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Shared progress")
                .font(FWBFont.title3.weight(.bold)).foregroundStyle(Color.fwbHeading)
            Text("Clients who opt in appear here by nickname and avatar. Invite codes are only for private connections.")
                .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            if community.publicProgress.isEmpty {
                Text("No clients have chosen to share progress yet.")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            }
            ForEach(Array(community.publicProgress.enumerated()), id: \.offset) { item in
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(CommunityAvatar.emoji(for: item.element.avatarID))  \(item.element.nickname)")
                        .font(FWBFont.headline)
                    Text(item.element.summary)
                        .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                    if let badgeIDs = item.element.badgeIDs, !badgeIDs.isEmpty {
                        Text(community.badgeTitles(badgeIDs).joined(separator: " · "))
                            .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 5)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
        .accessibilityIdentifier("community.sharedProgress")
    }

    private var challengesContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Today's challenge")
                .font(FWBFont.title3.weight(.bold)).foregroundStyle(Color.fwbHeading)
            Text("Choose an easy day or workout day. One random challenge stays yours for today, with one reroll. Gentle activities are self-reported; logged workouts and gym check-ins count automatically.")
                .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            if let daily = community.dailyChallenge {
                Text(daily.category.capitalized)
                    .font(FWBFont.caption.weight(.bold)).foregroundStyle(Color.fwbHeading)
                Text(daily.title).font(FWBFont.headline)
                Text(daily.instruction).font(FWBFont.subheadline)
                if daily.completed {
                    Text("Completed today. Nice work!")
                        .foregroundStyle(Color.fwbHeading)
                } else {
                    if daily.completionKind == "self_report" {
                        Button("Mark complete") { Task { await community.completeDailyChallenge() } }
                            .buttonStyle(FWBPrimaryButtonStyle())
                    } else {
                        Text("Your logged workout or gym check-in will complete this automatically.")
                            .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                    }
                    if daily.rerollsUsed == 0 {
                        Button("Try another (1 left)") {
                            Task { await community.drawDailyChallenge(action: "reroll", trainingDay: daily.trainingDay) }
                        }
                        .buttonStyle(FWBSecondaryButtonStyle())
                    }
                    if daily.completionKind != "self_report" {
                        Button("Refresh status") {
                            Task { await community.drawDailyChallenge(trainingDay: daily.trainingDay) }
                        }
                        .buttonStyle(FWBSecondaryButtonStyle())
                    }
                }
            } else {
                HStack {
                    Button("Easy day") { Task { await community.drawDailyChallenge(trainingDay: false) } }
                        .buttonStyle(FWBPrimaryButtonStyle())
                    Button("Workout day") { Task { await community.drawDailyChallenge(trainingDay: true) } }
                        .buttonStyle(FWBSecondaryButtonStyle())
                }
            }
            if !community.dailyMessage.isEmpty {
                Text(community.dailyMessage).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            }
            Divider()
            Text("Shared daily wins")
                .font(FWBFont.headline.weight(.bold)).foregroundStyle(Color.fwbHeading)
            Text("Only clients who opt in appear here by nickname and avatar.")
                .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            if community.dailyWins.isEmpty {
                Text("No daily wins shared yet.").font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            }
            ForEach(Array(community.dailyWins.enumerated()), id: \.offset) { item in
                Text("\(CommunityAvatar.emoji(for: item.element.avatarID)) \(item.element.nickname) · \(item.element.title)")
                    .font(FWBFont.subheadline)
            }
            Divider()
            Text("Private challenges")
                .font(FWBFont.title3.weight(.bold)).foregroundStyle(Color.fwbHeading)
            Text("Challenge an accepted connection to complete weekly workouts or gym visits. Your friend must accept before the seven-day goal starts.")
                .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            if community.challenges.isEmpty {
                Text("No challenges yet. Start one from the Connections tab.")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            }
            ForEach(community.challenges) { challenge in
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(CommunityAvatar.emoji(for: challenge.peerAvatarID))  \(challenge.peerNickname)")
                        .font(FWBFont.headline)
                    Text("\(challenge.targetCount) \(challenge.metric == "workouts" ? "workouts" : "gym visits") each in seven days")
                        .font(FWBFont.footnote)
                    if challenge.status == "pending" {
                        Text(challenge.incoming ? "Waiting for you to accept" : "Waiting for your friend to accept")
                            .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                        if challenge.incoming {
                            Button("Accept challenge") { Task { await community.acceptChallenge(challenge) } }
                                .buttonStyle(FWBPrimaryButtonStyle())
                        }
                    } else {
                        Text("You: \(challenge.myCount ?? 0)/\(challenge.targetCount) · \(challenge.peerNickname): \(challenge.peerCount ?? 0)/\(challenge.targetCount)")
                            .font(FWBFont.subheadline.weight(.semibold))
                        if let endsAt = challenge.endsAt {
                            Text("Ends \(String(endsAt.prefix(10)))")
                                .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                        }
                    }
                    Button("Cancel challenge", role: .destructive) { Task { await community.cancelChallenge(challenge) } }
                        .buttonStyle(FWBSecondaryButtonStyle())
                }
                .padding(.vertical, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
        .accessibilityIdentifier("community.challengesContent")
    }

    private var connectionsContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Your connections")
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbHeading)
            Text("Connect by invitation to share private milestones and weekly challenges. Public Wall posts follow your separate sharing choices.")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
            NavigationLink {
                CommunitySettingsView(account: account)
            } label: {
                Label("Manage nickname, avatar & sharing", systemImage: "person.crop.circle.badge.checkmark")
            }
            .buttonStyle(FWBSecondaryButtonStyle())
            if community.profile == nil {
                Text("Join Community in Settings to exchange invitations and give props.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            } else {
                Text("Props from connections: \(community.props[account.id]?.receivedCount ?? 0)")
                    .font(FWBFont.footnote.weight(.semibold))
                Text("Your invite code")
                    .font(FWBFont.footnote.weight(.semibold))
                Text(community.profile?.inviteCode ?? "")
                    .font(.system(.headline, design: .monospaced))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("community.inviteCode")
                HStack {
                    ShareLink(item: community.profile?.inviteCode ?? "") {
                        Label("Share code", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    Button("New code") { Task { await community.rotateCode() } }
                        .buttonStyle(FWBSecondaryButtonStyle())
                }
                TextField("Friend's invite code", text: $enteredCode)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .textFieldStyle(FWBTextFieldStyle())
                    .accessibilityIdentifier("community.enterCode")
                Button("Send invite") {
                    Task {
                        await community.request(code: enteredCode)
                        enteredCode = ""
                    }
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(enteredCode.trimmingCharacters(in: .whitespacesAndNewlines).count != 16 || community.busy)

                if community.connections.isEmpty {
                    Text("No invitations yet. Share your code or enter a friend's code.")
                        .foregroundStyle(Color.fwbMuted)
                }
                ForEach(community.connections) { connection in
                    connectionCard(connection)
                }
            }
            if !community.message.isEmpty {
                Text(community.message)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .accessibilityIdentifier("community.status")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
        .accessibilityIdentifier("community.sectionContent")
    }

    private func connectionCard(_ connection: CommunityConnection) -> some View {
        let peer = connection.peer(for: account.id)
        let achievement = connection.status == "accepted" ? community.achievements[peer] : nil
        let props = community.props[peer]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(CommunityAvatar.emoji(for: community.peers[peer]?.avatarID ?? "strength"))
                    .font(.system(size: 30))
                    .frame(width: 44, height: 44)
                    .background(Color.fwbSurfaceSoft, in: Circle())
                    .accessibilityHidden(true)
                Text(community.peers[peer]?.displayName ?? "Community member")
                    .font(FWBFont.headline)
            }
            Text(connection.status == "accepted" ? "Connected" : connection.requestedBy == account.id ? "Invitation sent" : "Invitation received")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
            if let achievement, achievement.hasSharedMilestones {
                if let xp = achievement.xp {
                    Text("\(xp) XP")
                        .font(FWBFont.subheadline.weight(.semibold))
                }
                if let badgeIDs = achievement.badgeIDs {
                    Text(badgeIDs.isEmpty ? "No badges earned yet" : community.badgeTitles(badgeIDs).joined(separator: " · "))
                        .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                }
                if let count = achievement.workoutCount {
                    Text("\(count) completed \(count == 1 ? "workout" : "workouts")")
                        .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                }
                if let count = achievement.gymVisitCount {
                    Text("\(count) gym \(count == 1 ? "visit" : "visits")")
                        .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                }
            } else if connection.status == "accepted" {
                Text("Milestones are private until this member chooses to share them.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
            if connection.status == "accepted" {
                Text("\(props?.receivedCount ?? 0) props received")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            }
            HStack {
                if connection.status == "pending" && connection.requestedBy != account.id {
                    Button("Accept") { Task { await community.accept(connection) } }
                        .buttonStyle(FWBPrimaryButtonStyle())
                }
                if connection.status == "accepted" {
                    Button(props?.sentToday == true ? "Props sent today" : "Give props 👏") {
                        Task { await community.giveProps(to: peer) }
                    }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .disabled(props?.sentToday == true || community.busy)
                }
                Button(connection.status == "accepted" ? "Remove" : connection.requestedBy == account.id ? "Cancel invite" : "Decline") {
                    Task { await community.remove(connection) }
                }
                .buttonStyle(FWBSecondaryButtonStyle())
            }
            if connection.status == "accepted" {
                Button("Challenge to a weekly goal") { challengeConnection = connection }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    .disabled(community.busy)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
    }

    private func publishAchievements() async {
        await history.loadIfNeeded(email: account.email)
        guard history.hasCompleteHistory else { return }
        let snapshot = ClientAchievementEngine.evaluate(records: history.sessions.flatMap(\.records),
            today: AchievementDisplay.today)
        await community.publish(snapshot)
    }

    private var sectionPicker: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 6))
            : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            ForEach(Section.allCases) { item in
                Button { section = item } label: {
                    Text(item.rawValue)
                        .font(FWBFont.footnote.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(section == item ? Color.fwbBrandPrimaryInk : Color.fwbMuted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(section == item ? Color.fwbAccentFill : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(section == item ? .isSelected : [])
                .accessibilityIdentifier("community.\(item.rawValue.lowercased())")
            }
        }
        .padding(4)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.fwbLine, lineWidth: 1) }
    }
}

struct CommunitySettingsView: View {
    let account: SignedInAccount
    @StateObject private var community: ClientCommunityStore
    @StateObject private var history = WorkoutHistoryStore()
    @State private var displayName = ""
    @State private var avatarID = "strength"
    @State private var customEmoji = ""
    @State private var showMoreAvatars = false
    @State private var shareBadges = false
    @State private var shareXP = false
    @State private var shareWorkouts = false
    @State private var shareGymVisits = false
    @State private var sharePublic = false
    @State private var shareDaily = false
    @State private var shareWallActivity = false
    @State private var shareWeekly = false
    @State private var confirmLeave = false

    init(account: SignedInAccount) {
        self.account = account
        _community = StateObject(wrappedValue: ClientCommunityStore(account: account))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if community.profile == nil {
                    profileCard
                    sharingCard
                } else {
                    sharingCard
                    profileCard
                }
            }
            .padding(FWBLayout.pagePadding)
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .foregroundStyle(Color.fwbWarmWhite)
        .navigationTitle("Community & sharing")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .task {
            await community.load()
            syncFromStore()
        }
        .confirmationDialog("Leave Community?", isPresented: $confirmLeave) {
            Button("Leave and remove connections", role: .destructive) {
                Task {
                    await community.leave()
                    syncFromStore()
                    NotificationCenter.default.post(name: .fwbCommunitySettingsChanged, object: nil)
                }
            }
        } message: {
            Text("Your connections and shared achievement summary will be removed.")
        }
    }

    private var profileCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Community profile")
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbHeading)
            Text("Only your nickname and avatar appear with the wins you choose to share.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
            TextField("Nickname", text: $displayName)
                .textContentType(.nickname)
                .textInputAutocapitalization(.words)
                .textFieldStyle(FWBTextFieldStyle())
                .accessibilityIdentifier("community.nickname")
            Text("Choose an avatar")
                .font(FWBFont.footnote.weight(.semibold))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(showMoreAvatars ? CommunityAvatar.options : Array(CommunityAvatar.options.prefix(8))) { avatar in
                    Button { avatarID = avatar.id } label: {
                        Text(avatar.emoji)
                            .font(.system(size: 30))
                            .frame(maxWidth: .infinity, minHeight: 58)
                            .background(Color.fwbSurfaceSoft, in: RoundedRectangle(cornerRadius: 12))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(avatarID == avatar.id ? Color.fwbAccentFill : Color.fwbLine,
                                                  lineWidth: avatarID == avatar.id ? 2 : 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(avatar.label) avatar")
                    .accessibilityAddTraits(avatarID == avatar.id ? .isSelected : [])
                    .accessibilityIdentifier("community.avatar.\(avatar.id)")
                }
            }
            Button(showMoreAvatars ? "Show fewer avatars" : "Choose more avatars") {
                showMoreAvatars.toggle()
            }
            .buttonStyle(FWBSecondaryButtonStyle())
            Text("Or use your own emoji")
                .font(FWBFont.footnote.weight(.semibold))
            HStack(spacing: 8) {
                TextField("Type or paste one emoji", text: $customEmoji)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(FWBTextFieldStyle())
                    .onChange(of: customEmoji) { _, next in
                        if avatarID.hasPrefix("emoji:"), CommunityAvatar.customID(for: next) != avatarID {
                            avatarID = ""
                        }
                    }
                    .accessibilityIdentifier("community.avatar.customInput")
                Button(avatarID.hasPrefix("emoji:") ? "Selected \(CommunityAvatar.emoji(for: avatarID))" : "Use emoji") {
                    if let selected = CommunityAvatar.customID(for: customEmoji) {
                        avatarID = selected
                    }
                }
                .buttonStyle(FWBSecondaryButtonStyle())
                .disabled(CommunityAvatar.customID(for: customEmoji) == nil)
                .accessibilityAddTraits(avatarID.hasPrefix("emoji:") ? .isSelected : [])
                .accessibilityIdentifier("community.avatar.custom")
            }
            Text(avatarID.hasPrefix("emoji:") ? "\(CommunityAvatar.emoji(for: avatarID)) selected. Save your profile to use it." : "Choose one emoji, then save your Community profile.")
                .font(FWBFont.caption)
                .foregroundStyle(Color.fwbMuted)
            Button(community.profile == nil ? "Join Community" : "Save nickname and avatar") {
                Task {
                    if community.profile == nil {
                        await community.join(name: displayName, avatarID: avatarID)
                    } else {
                        await community.saveProfile(name: displayName, avatarID: avatarID)
                    }
                    NotificationCenter.default.post(name: .fwbCommunitySettingsChanged, object: nil)
                }
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(displayName.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 ||
                      !CommunityAvatar.isValidID(avatarID) || community.busy)
            if community.profile != nil {
                Button("Leave Community", role: .destructive) { confirmLeave = true }
                    .font(FWBFont.footnote)
            }
            if !community.message.isEmpty {
                Text(community.message)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .accessibilityIdentifier("community.status")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
        .accessibilityIdentifier("community.profileSettings")
    }

    private var sharingCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your sharing choices")
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbHeading)
            Text("Choose what other signed-in clients can see. Sharing starts off, and workout and gym posts need their own Wall choice.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
            if community.profile == nil {
                Text("Join Community above to save sharing choices.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            } else {
                Group {
                    Toggle("Show my progress to all signed-in clients", isOn: $sharePublic)
                        .accessibilityIdentifier("community.sharePublic")
                    Toggle("Training XP", isOn: $shareXP)
                        .accessibilityIdentifier("community.shareXP")
                    Toggle("Earned badges", isOn: $shareBadges)
                        .accessibilityIdentifier("community.shareBadges")
                    Toggle("Completed workouts", isOn: $shareWorkouts)
                        .accessibilityIdentifier("community.shareWorkouts")
                    Toggle("Gym visit count", isOn: $shareGymVisits)
                        .accessibilityIdentifier("community.shareGymVisits")
                    Toggle("Post workouts and gym check-ins on the Wall", isOn: $shareWallActivity)
                        .accessibilityIdentifier("community.shareWallActivity")
                    Toggle("Daily challenge wins", isOn: $shareDaily)
                        .accessibilityIdentifier("community.shareDaily")
                    Toggle("Weekly challenge wins", isOn: $shareWeekly)
                        .accessibilityIdentifier("community.shareWeekly")
                }
                .tint(Color.fwbAccentFill)
                Text("To post workouts or gym check-ins, also turn on public progress and the matching workout or gym visit choice above.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                Text("Wall posts show your nickname, avatar, and date from the past 3 days. Exercise details and gym locations stay private.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                Button("Save sharing choices") {
                    Task {
                        let saved = await community.saveSharing(xp: shareXP, badges: shareBadges,
                            workouts: shareWorkouts, gymVisits: shareGymVisits,
                            publicProgress: sharePublic, daily: shareDaily,
                            wallActivity: shareWallActivity, weekly: shareWeekly)
                        if saved {
                            if shareBadges || shareXP || shareWorkouts { await publishAchievements() }
                            NotificationCenter.default.post(name: .fwbCommunitySettingsChanged, object: nil)
                        } else {
                            syncFromStore()
                        }
                    }
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(community.busy)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
        .accessibilityIdentifier("community.sharingChoices")
    }

    private func syncFromStore() {
        displayName = community.profile?.displayName ?? ""
        avatarID = community.profile?.avatarID ?? "strength"
        customEmoji = avatarID.hasPrefix("emoji:") ? CommunityAvatar.emoji(for: avatarID) : ""
        showMoreAvatars = CommunityAvatar.options.dropFirst(8).contains { $0.id == avatarID }
        shareBadges = community.preferences?.badgesOptIn == true
        shareXP = community.preferences?.xpOptIn == true
        shareWorkouts = community.preferences?.workoutCountOptIn == true
        shareGymVisits = community.preferences?.gymVisitsOptIn == true
        sharePublic = community.preferences?.publicProgressOptIn == true
        shareDaily = community.preferences?.dailyChallengeOptIn == true
        shareWallActivity = community.preferences?.wallActivityOptIn == true
        shareWeekly = community.preferences?.weeklyChallengeOptIn == true
    }

    private func publishAchievements() async {
        await history.loadIfNeeded(email: account.email)
        guard history.hasCompleteHistory else { return }
        let snapshot = ClientAchievementEngine.evaluate(records: history.sessions.flatMap(\.records),
            today: AchievementDisplay.today)
        await community.publish(snapshot)
    }
}

struct ClientHomeCommunityPreview: View {
    let account: SignedInAccount
    let previewMode: Bool
    @StateObject private var community: ClientCommunityStore
    @Environment(\.clientNavigationTabIsSelected) private var isSelected

    init(account: SignedInAccount, previewMode: Bool) {
        self.account = account
        self.previewMode = previewMode
        _community = StateObject(wrappedValue: ClientCommunityStore(account: account))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Community")
                    .font(FWBFont.title3.weight(.bold))
                    .foregroundStyle(Color.fwbHeading)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                NavigationLink("See all →") { ClientCommunityView(account: account) }
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbLime)
                    .accessibilityIdentifier("home.community.open")
            }

            VStack(alignment: .leading, spacing: 0) {
                if let event = community.wallEvents.first {
                    HStack(alignment: .top, spacing: 10) {
                        Text(CommunityAvatar.emoji(for: event.avatarID))
                            .font(FWBFont.title3)
                            .frame(width: 38, height: 38)
                            .background(Color.fwbSurfaceSoft, in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(event.nickname) shared a win")
                                .font(FWBFont.subheadline.weight(.semibold))
                            Text(event.headline)
                                .font(FWBFont.footnote)
                                .foregroundStyle(Color.fwbMuted)
                            HStack(spacing: 12) {
                                if event.canGiveProps && !event.gaveProps && !event.isOwn {
                                    Button("👏 Give props") {
                                        Task { await community.giveWallProps(to: event) }
                                    }
                                    .disabled(community.wallBusy)
                                    .accessibilityIdentifier("home.community.props")
                                } else if event.gaveProps {
                                    Text("👏 Props given")
                                }
                                if let date = event.occurredDate {
                                    Text(date, style: .relative)
                                }
                            }
                            .font(FWBFont.caption.weight(.semibold))
                            .foregroundStyle(Color.fwbLime)
                        }
                    }
                    .padding(.vertical, 4)
                    Divider().overlay(Color.fwbLine).padding(.vertical, 10)
                } else {
                    Text(previewMode ? "Shared wins will appear here." : community.wallMessage.isEmpty ? "No shared wins in the past 3 days." : community.wallMessage)
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                        .padding(.bottom, 12)
                }

                NavigationLink {
                    ClientCommunityView(account: account, opensChallenges: true)
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "star.fill")
                            .foregroundStyle(Color.fwbLime)
                            .frame(width: 38, height: 38)
                            .background(Color.fwbSurfaceSoft, in: Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Today's challenge")
                                .font(FWBFont.subheadline.weight(.semibold))
                                .foregroundStyle(Color.fwbWarmWhite)
                            Text("Choose an easy day or workout day in Community.")
                                .font(FWBFont.footnote)
                                .foregroundStyle(Color.fwbMuted)
                            Text("Explore challenge →")
                                .font(FWBFont.caption.weight(.semibold))
                                .foregroundStyle(Color.fwbLime)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.community.challenge")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fwbCard()
        }
        .accessibilityIdentifier("home.community")
        .task { if !previewMode { await community.loadHomePreview() } }
        .onChange(of: isSelected) { _, selected in
            if selected && !previewMode { Task { await community.loadHomePreview() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbCommunitySettingsChanged)) { _ in
            if !previewMode { Task { await community.loadHomePreview() } }
        }
    }
}

private struct CommunityProfile: Decodable {
    let userID: UUID
    let displayName: String
    let avatarID: String
    let inviteCode: String

    enum CodingKeys: String, CodingKey {
        case userID = "user_id", displayName = "display_name", avatarID = "avatar_id", inviteCode = "invite_code"
    }
}

private struct CommunityPeer: Decodable {
    let userID: UUID
    let displayName: String
    let avatarID: String

    enum CodingKeys: String, CodingKey {
        case userID = "user_id", displayName = "display_name", avatarID = "avatar_id"
    }
}

private struct CommunityPropsSummary: Decodable {
    let userID: UUID
    let receivedCount: Int
    let sentToday: Bool

    enum CodingKeys: String, CodingKey {
        case userID = "user_id", receivedCount = "received_count", sentToday = "sent_today"
    }
}

private struct CommunityPreferences: Codable {
    let userID: UUID
    let badgesOptIn: Bool
    let xpOptIn: Bool
    let workoutCountOptIn: Bool
    let gymVisitsOptIn: Bool
    let publicProgressOptIn: Bool
    let dailyChallengeOptIn: Bool
    let wallActivityOptIn: Bool
    let weeklyChallengeOptIn: Bool

    enum CodingKeys: String, CodingKey {
        case userID = "user_id", badgesOptIn = "badges_opt_in", xpOptIn = "xp_opt_in"
        case workoutCountOptIn = "workout_count_opt_in", gymVisitsOptIn = "gym_visits_opt_in"
        case publicProgressOptIn = "public_progress_opt_in"
        case dailyChallengeOptIn = "daily_challenge_opt_in"
        case wallActivityOptIn = "wall_activity_opt_in"
        case weeklyChallengeOptIn = "weekly_challenge_opt_in"
    }
}

private struct CommunityWallEvent: Decodable, Identifiable {
    let eventID: String
    let nickname: String
    let avatarID: String
    let headline: String
    let occurredAt: String
    let propsCount: Int
    let gaveProps: Bool
    let canGiveProps: Bool
    let isOwn: Bool

    var id: String { eventID }

    var occurredDate: Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: occurredAt) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: occurredAt)
    }

    enum CodingKeys: String, CodingKey {
        case nickname, headline
        case eventID = "event_id", avatarID = "avatar_id", occurredAt = "occurred_at"
        case propsCount = "props_count", gaveProps = "gave_props"
        case canGiveProps = "can_give_props", isOwn = "is_own"
    }
}

private struct CommunityPublicProgress: Decodable {
    let nickname: String
    let avatarID: String
    let xp: Int?
    let badgeIDs: [String]?
    let workoutCount: Int?
    let gymVisitCount: Int?

    enum CodingKeys: String, CodingKey {
        case nickname, xp, avatarID = "avatar_id", badgeIDs = "badge_ids"
        case workoutCount = "workout_count", gymVisitCount = "gym_visit_count"
    }

    var summary: String {
        var parts: [String] = []
        if let xp { parts.append("\(xp) XP") }
        if let badgeIDs { parts.append("\(badgeIDs.count) badges") }
        if let workoutCount { parts.append("\(workoutCount) workouts") }
        if let gymVisitCount { parts.append("\(gymVisitCount) gym visits") }
        return parts.joined(separator: " · ")
    }
}

private struct CommunityChallenge: Decodable, Identifiable {
    let id: UUID
    let metric: String
    let targetCount: Int
    let status: String
    let peerNickname: String
    let peerAvatarID: String
    let incoming: Bool
    let endsAt: String?
    let myCount: Int?
    let peerCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, metric, status, incoming
        case targetCount = "target_count", peerNickname = "peer_nickname"
        case peerAvatarID = "peer_avatar_id", endsAt = "ends_at"
        case myCount = "my_count", peerCount = "peer_count"
    }
}

private struct CommunityDailyChallenge: Decodable {
    let title: String
    let instruction: String
    let category: String
    let completionKind: String
    let trainingDay: Bool
    let rerollsUsed: Int
    let completed: Bool

    enum CodingKeys: String, CodingKey {
        case title, instruction, category, completed
        case completionKind = "completion_kind", trainingDay = "training_day", rerollsUsed = "rerolls_used"
    }
}

private struct CommunityDailyWin: Decodable {
    let nickname: String
    let avatarID: String
    let title: String

    enum CodingKeys: String, CodingKey {
        case nickname, title, avatarID = "avatar_id"
    }
}

private struct CommunityDailyRequest: Encodable {
    let localDay: String
    let action: String
    let trainingDay: Bool

    enum CodingKeys: String, CodingKey {
        case localDay = "p_local_day", action = "p_action", trainingDay = "p_training_day"
    }
}

private struct CommunityConnection: Decodable, Identifiable {
    let id: UUID
    let userA: UUID
    let userB: UUID
    let requestedBy: UUID
    let status: String

    enum CodingKeys: String, CodingKey {
        case id, userA = "user_a", userB = "user_b", requestedBy = "requested_by", status
    }

    func peer(for id: UUID) -> UUID { userA == id ? userB : userA }
}

private struct CommunityAchievement: Decodable {
    let userID: UUID
    let xp: Int?
    let badgeIDs: [String]?
    let workoutCount: Int?
    let gymVisitCount: Int?

    var hasSharedMilestones: Bool {
        xp != nil || badgeIDs != nil || workoutCount != nil || gymVisitCount != nil
    }

    enum CodingKeys: String, CodingKey {
        case userID = "user_id", xp, badgeIDs = "badge_ids"
        case workoutCount = "workout_count", gymVisitCount = "gym_visit_count"
    }
}

private struct CommunityProfileCreate: Encodable {
    let userID: UUID
    let displayName: String
    let avatarID: String

    enum CodingKeys: String, CodingKey {
        case userID = "user_id", displayName = "display_name", avatarID = "avatar_id"
    }
}

private struct CommunityAchievementWrite: Encodable {
    let userID: UUID
    let xp: Int
    let badgeIDs: [String]
    let workoutCount: Int

    enum CodingKeys: String, CodingKey {
        case userID = "user_id", xp, badgeIDs = "badge_ids", workoutCount = "workout_count"
    }
}

private struct CommunityChallengeCreate: Encodable {
    let connectionID: UUID
    let metric: String
    let targetCount: Int

    enum CodingKeys: String, CodingKey {
        case connectionID = "p_connection_id", metric = "p_metric", targetCount = "p_target_count"
    }
}

@MainActor
private final class ClientCommunityStore: ObservableObject {
    @Published private(set) var profile: CommunityProfile?
    @Published private(set) var preferences: CommunityPreferences?
    @Published private(set) var connections: [CommunityConnection] = []
    @Published private(set) var peers: [UUID: CommunityPeer] = [:]
    @Published private(set) var achievements: [UUID: CommunityAchievement] = [:]
    @Published private(set) var props: [UUID: CommunityPropsSummary] = [:]
    @Published private(set) var publicProgress: [CommunityPublicProgress] = []
    @Published private(set) var wallEvents: [CommunityWallEvent] = []
    @Published private(set) var wallMessage = ""
    @Published private(set) var wallBusy = false
    @Published private(set) var challenges: [CommunityChallenge] = []
    @Published private(set) var dailyChallenge: CommunityDailyChallenge?
    @Published private(set) var dailyWins: [CommunityDailyWin] = []
    @Published private(set) var dailyMessage = ""
    @Published private(set) var message = ""
    @Published private(set) var busy = false

    private let account: SignedInAccount
    private let client: SupabaseClient

    init(account: SignedInAccount, client: SupabaseClient = AppConfiguration.supabase) {
        self.account = account
        self.client = client
    }

    private var authorized: Bool {
        !account.isCoach && client.auth.currentUser?.id == account.id
    }

    private var localDay: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    func drawDailyChallenge(action: String = "draw", trainingDay: Bool) async {
        guard authorized, !busy else { return }
        busy = true
        defer { busy = false }
        dailyMessage = "Loading today's challenge…"
        do {
            let rows: [CommunityDailyChallenge] = try await client.rpc("community_daily_challenge",
                params: CommunityDailyRequest(localDay: localDay, action: action, trainingDay: trainingDay))
                .execute().value
            guard authorized else { return }
            dailyChallenge = rows.first
            dailyMessage = ""
            await loadDailyWins()
        } catch {
            if authorized { dailyMessage = "Could not load the challenge. Join Community, then try again." }
        }
    }

    func completeDailyChallenge() async {
        guard authorized, dailyChallenge?.completionKind == "self_report", !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await client.rpc("community_complete_daily_challenge",
                params: ["p_local_day": localDay]).execute()
            let rows: [CommunityDailyChallenge] = try await client.rpc("community_daily_challenge",
                params: CommunityDailyRequest(localDay: localDay, action: "draw",
                    trainingDay: dailyChallenge?.trainingDay == true)).execute().value
            guard authorized else { return }
            dailyChallenge = rows.first
            await loadDailyWins()
        } catch {
            if authorized { dailyMessage = "Could not mark this challenge complete. Try again." }
        }
    }

    private func loadDailyWins() async {
        do {
            let rows: [CommunityDailyWin] = try await client.rpc("community_daily_wins").execute().value
            if authorized { dailyWins = rows }
        } catch {
            if authorized { dailyMessage = "Shared daily wins could not load." }
        }
    }

    private func loadWall() async {
        do {
            let rows: [CommunityWallEvent] = try await client.rpc("community_wall_feed").execute().value
            if authorized {
                let cutoff = Date().addingTimeInterval(-3 * 24 * 60 * 60)
                wallEvents = rows.filter { ($0.occurredDate ?? .distantPast) >= cutoff }
                wallMessage = ""
            }
        } catch {
            if authorized {
                wallEvents = []
                wallMessage = "The FWB Wall could not load. Try opening Community again."
            }
        }
    }

    func loadHomePreview() async {
        guard authorized else { return }
        await loadWall()
    }

    func load() async {
        guard authorized else {
            message = "Connections are available only when you sign in as this client."
            return
        }
        let id = account.id.uuidString.lowercased()
        do {
            let publicRows: [CommunityPublicProgress] = try await client.rpc("community_public_progress").execute().value
            await loadDailyWins()
            await loadWall()
            async let loadedProfile: CommunityProfile? = client.from("client_community_profiles")
                .select("user_id,display_name,avatar_id,invite_code").eq("user_id", value: id).maybeSingle().execute().value
            async let loadedPreferences: CommunityPreferences? = client.from("client_community_preferences")
                .select("user_id,badges_opt_in,xp_opt_in,workout_count_opt_in,gym_visits_opt_in,public_progress_opt_in,daily_challenge_opt_in,wall_activity_opt_in,weekly_challenge_opt_in")
                .eq("user_id", value: id).maybeSingle().execute().value
            let (nextProfile, nextPreferences) = try await (loadedProfile, loadedPreferences)
            guard authorized else { return }
            profile = nextProfile
            preferences = nextPreferences
            publicProgress = publicRows
            if nextProfile == nil {
                connections = []; peers = [:]; achievements = [:]; props = [:]; challenges = []; dailyChallenge = nil
                message = "Join Community to exchange invitations."
                return
            }
            let rows: [CommunityConnection] = try await client.from("client_community_connections")
                .select("id,user_a,user_b,requested_by,status")
                .or("user_a.eq.\(id),user_b.eq.\(id)").execute().value
            let peerRows: [CommunityPeer] = try await client.from("client_community_profiles")
                .select("user_id,display_name,avatar_id").execute().value
            let shared: [CommunityAchievement] = try await client.rpc("community_shared_progress").execute().value
            let propRows: [CommunityPropsSummary] = try await client.rpc("community_props_summary").execute().value
            let challengeRows: [CommunityChallenge] = try await client.rpc("community_challenge_summary").execute().value
            guard authorized else { return }
            connections = rows
            peers = Dictionary(uniqueKeysWithValues: peerRows.map { ($0.userID, $0) })
            achievements = Dictionary(uniqueKeysWithValues: shared.map { ($0.userID, $0) })
            props = Dictionary(uniqueKeysWithValues: propRows.map { ($0.userID, $0) })
            challenges = challengeRows
            message = "Wall posts follow your sharing choices. Private connections use invite codes."
        } catch {
            guard authorized else { return }
            message = "Community could not load. Please try again."
        }
    }

    @discardableResult
    private func mutate(_ work: () async throws -> Void) async -> Bool {
        guard authorized, !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            try await work()
            guard authorized else { return false }
            await load()
            return true
        } catch {
            if authorized {
                let detail = error.localizedDescription
                message = detail.contains("Invite code not found") ? "Invite code not found."
                    : detail.contains("A connection or invitation already exists") ? "An invitation already exists."
                    : detail.contains("An active challenge already exists") ? "A challenge for this goal is already active."
                    : "Could not save. Please try again."
            }
            return false
        }
    }

    func join(name: String, avatarID: String) async {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...40).contains(cleaned.count), CommunityAvatar.isValidID(avatarID) else {
            message = "Use a nickname between 2 and 40 characters and choose an avatar."
            return
        }
        await mutate {
            try await client.from("client_community_profiles")
                .insert(CommunityProfileCreate(userID: account.id, displayName: cleaned, avatarID: avatarID)).execute()
        }
    }

    func saveProfile(name: String, avatarID: String) async {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...40).contains(cleaned.count), CommunityAvatar.isValidID(avatarID) else {
            message = "Use a nickname between 2 and 40 characters and choose an avatar."
            return
        }
        await mutate {
            try await client.from("client_community_profiles")
                .update(["display_name": cleaned, "avatar_id": avatarID])
                .eq("user_id", value: account.id.uuidString.lowercased()).execute()
        }
    }

    func giveProps(to peer: UUID) async {
        guard authorized, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let sent: Bool = try await client.rpc("community_give_props",
                params: ["p_receiver_id": peer.uuidString.lowercased()]).execute().value
            guard authorized else { return }
            await load()
            message = sent ? "Props sent!" : "You already sent props today."
        } catch {
            if authorized { message = "Could not send props. Please try again." }
        }
    }

    func giveWallProps(to event: CommunityWallEvent) async {
        guard authorized, !wallBusy, event.canGiveProps, !event.gaveProps, !event.isOwn else { return }
        wallBusy = true
        defer { wallBusy = false }
        wallMessage = "Sending props…"
        do {
            let sent: Bool = try await client.rpc("community_give_wall_props",
                params: ["p_event_id": event.eventID]).execute().value
            guard authorized else { return }
            await loadWall()
            wallMessage = sent ? "Props sent!" : "Props were already sent for this win."
        } catch {
            if authorized { wallMessage = "Could not send props. Please try again." }
        }
    }

    func createChallenge(connection: CommunityConnection, metric: String, target: Int) async {
        guard connection.status == "accepted", ["workouts", "gym_visits"].contains(metric), (1...7).contains(target) else { return }
        await mutate {
            try await client.rpc("community_create_challenge", params: CommunityChallengeCreate(
                connectionID: connection.id, metric: metric, targetCount: target)).execute()
        }
    }

    func acceptChallenge(_ challenge: CommunityChallenge) async {
        await mutate {
            try await client.rpc("community_accept_challenge", params: [
                "p_challenge_id": challenge.id.uuidString.lowercased()
            ]).execute()
        }
    }

    func cancelChallenge(_ challenge: CommunityChallenge) async {
        await mutate {
            try await client.rpc("community_cancel_challenge", params: [
                "p_challenge_id": challenge.id.uuidString.lowercased()
            ]).execute()
        }
    }

    func request(code: String) async {
        let cleaned = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard cleaned.count == 16, cleaned.allSatisfy({ $0.isHexDigit }) else {
            message = "Enter the 16-character invite code."
            return
        }
        await mutate { try await client.rpc("community_request_connection", params: ["p_invite_code": cleaned]).execute() }
    }

    func accept(_ connection: CommunityConnection) async {
        await mutate { try await client.rpc("community_accept_connection", params: ["p_connection_id": connection.id.uuidString]).execute() }
    }

    func remove(_ connection: CommunityConnection) async {
        await mutate { try await client.rpc("community_remove_connection", params: ["p_connection_id": connection.id.uuidString]).execute() }
    }

    func rotateCode() async {
        await mutate { try await client.rpc("community_rotate_invite_code").execute() }
    }

    func saveSharing(xp: Bool, badges: Bool, workouts: Bool, gymVisits: Bool,
                     publicProgress: Bool, daily: Bool, wallActivity: Bool, weekly: Bool) async -> Bool {
        await mutate {
            let value = CommunityPreferences(userID: account.id, badgesOptIn: badges,
                xpOptIn: xp, workoutCountOptIn: workouts, gymVisitsOptIn: gymVisits,
                publicProgressOptIn: publicProgress, dailyChallengeOptIn: daily,
                wallActivityOptIn: wallActivity, weeklyChallengeOptIn: weekly)
            try await client.from("client_community_preferences")
                .upsert(value, onConflict: "user_id").execute()
        }
    }

    func publish(_ snapshot: AchievementSnapshot) async {
        guard authorized, profile != nil,
              preferences?.badgesOptIn == true || preferences?.xpOptIn == true || preferences?.workoutCountOptIn == true else { return }
        let value = CommunityAchievementWrite(userID: account.id, xp: snapshot.xp,
            badgeIDs: snapshot.badges.filter(\.unlocked).map(\.id), workoutCount: snapshot.workoutCount)
        do {
            try await client.from("client_community_achievements")
                .upsert(value, onConflict: "user_id").execute()
            let refreshed: [CommunityPublicProgress] = try await client.rpc("community_public_progress").execute().value
            if authorized { publicProgress = refreshed }
        } catch {
            if authorized { message = "Your achievements could not be shared yet. Try again later." }
        }
    }

    func leave() async {
        await mutate {
            try await client.from("client_community_preferences")
                .update(["badges_opt_in": false, "xp_opt_in": false,
                         "workout_count_opt_in": false, "gym_visits_opt_in": false,
                         "progress_opt_in": false, "public_progress_opt_in": false,
                         "daily_challenge_opt_in": false, "wall_activity_opt_in": false,
                         "weekly_challenge_opt_in": false])
                .eq("user_id", value: account.id.uuidString.lowercased()).execute()
            try await client.from("client_community_profiles")
                .delete().eq("user_id", value: account.id.uuidString.lowercased()).execute()
        }
    }

    func badgeTitles(_ ids: [String]) -> [String] {
        let definitions = ClientAchievementEngine.evaluate(records: [], today: AchievementDisplay.today).badges
        let titles = Dictionary(uniqueKeysWithValues: definitions.map { ($0.id, $0.title) })
        return ids.map { titles[$0] ?? $0.replacingOccurrences(of: "-", with: " ") }
    }
}
