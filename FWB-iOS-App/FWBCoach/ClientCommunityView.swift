import SwiftUI
import Supabase

extension Notification.Name {
    static let fwbSquadRelationshipChanged = Notification.Name("fwb.community.squadRelationshipChanged")
    static let fwbCommunitySettingsChanged = Notification.Name("fwb.community.settingsChanged")
    fileprivate static let fwbAutoWorkoutSharingChanged = Notification.Name("fwb.community.autoWorkoutSharingChanged")
}

struct ClientProfileSharedPost {
    let thread: CommunityWallCommentThread
    let propsCount: Int
    let allowsComments: Bool
}

enum ClientProfileSharedActivityKey: Equatable {
    case workout(UUID)
    case gymCheckIn(String)

    static func resolve(eventID: String, eventType: String?, isOwn: Bool, accountID: UUID) -> Self? {
        let parts = eventID.split(separator: ":", omittingEmptySubsequences: false)
        guard isOwn, parts.count == 3, UUID(uuidString: String(parts[1])) == accountID else { return nil }
        if eventType == "workout", parts[0] == "workout", let sessionID = UUID(uuidString: String(parts[2])) {
            return .workout(sessionID)
        }
        if eventType == "gym_visit", parts[0] == "gym" {
            let day = String(parts[2])
            // This key can only match the exact date of the signed-in owner's
            // existing private check-in. It never becomes a Wall action ID.
            guard day.count == 10, day.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#,
                                            options: .regularExpression) != nil else { return nil }
            return .gymCheckIn(day)
        }
        return nil
    }

    static func isCommentable(occurredAt: Date?, now: Date = Date()) -> Bool {
        guard let occurredAt else { return false }
        return occurredAt <= now && now.timeIntervalSince(occurredAt) <= 72 * 60 * 60
    }
}

struct ClientProfileSharedActivity {
    var workouts: [UUID: ClientProfileSharedPost] = [:]
    var gymCheckIns: [String: ClientProfileSharedPost] = [:]

    @MainActor
    static func load(for account: SignedInAccount) async -> Self {
        await ClientCommunityStore(account: account).loadProfileSharedActivity()
    }
}

private let communityAvatarBucket = "community-avatars"

struct CommunityMemberAvatar: View {
    let emojiID: String
    let photoPath: String?
    let size: CGFloat
    @State private var loadedPhoto: (path: String, data: Data)?

    var body: some View {
        Group {
            if let loadedPhoto, loadedPhoto.path == photoPath {
                ProfilePhotoAvatar(data: loadedPhoto.data, size: size)
            } else {
                Text(CommunityAvatar.emoji(for: emojiID))
                    .font(.system(size: size * 0.62))
                    .frame(width: size, height: size)
                    .background(Color.fwbSurfaceSoft, in: Circle())
            }
        }
        .accessibilityHidden(true)
        .task(id: photoPath) {
            loadedPhoto = nil
            guard let path = photoPath,
                  let data = try? await AppConfiguration.supabase.storage.from(communityAvatarBucket).download(path: path),
                  !Task.isCancelled else { return }
            loadedPhoto = (path, data)
        }
    }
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

struct SocialMessagingToolbarLink: View {
    @ObservedObject var store: MessagingInboxStore

    var body: some View {
        NavigationLink {
            SocialMessagesView(coachMessages: store)
        } label: {
            SocialMessageBadge(unreadCount: store.socialUnreadCount)
        }
        .accessibilityIdentifier("social.messages")
    }
}

struct SquadRequestsInbox<Content: View>: View {
    private let account: SignedInAccount
    private let onRefresh: () async -> Void
    @ViewBuilder private let content: () -> Content
    @StateObject private var requests: ClientCommunityStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.clientNavigationTabIsSelected) private var tabIsSelected

    init(account: SignedInAccount, onRefresh: @escaping () async -> Void, @ViewBuilder content: @escaping () -> Content) {
        self.account = account
        self.onRefresh = onRefresh
        self.content = content
        _requests = StateObject(wrappedValue: ClientCommunityStore(account: account))
    }

    var body: some View {
        List {
            if !requests.connections.isEmpty || !requests.message.isEmpty {
                Section("Squad Requests") {
                    ForEach(requests.connections) { request in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                let sender = requests.peers[request.requestedBy]
                                CommunityMemberAvatar(emojiID: sender?.avatarID ?? "strength", photoPath: nil, size: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(sender?.displayName ?? "Community member").font(FWBFont.headline)
                                    Text("Sent you a Squad request")
                                        .font(FWBFont.footnote)
                                        .foregroundStyle(Color.fwbMuted)
                                }
                            }
                            ViewThatFits(in: .horizontal) {
                                HStack { requestActions(request) }
                                VStack(alignment: .leading) { requestActions(request) }
                            }
                            // A List row can forward a tap to every automatic button in the row.
                            .buttonStyle(.borderless)
                            .disabled(requests.busy)
                        }
                        .padding(.vertical, 4)
                        .accessibilityIdentifier("messages.squadRequest.\(request.id)")
                    }
                    if !requests.message.isEmpty {
                        Text(requests.message)
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                    }
                }
            }
            content()
        }
        .refreshable {
            await reloadRequests()
            await onRefresh()
        }
        .task(id: scenePhase == .active && tabIsSelected) {
            guard scenePhase == .active, tabIsSelected else { return }
            await reloadRequests()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                if requests.message.isEmpty { await reloadRequests() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbSquadRelationshipChanged)) { update in
            guard update.object as? UUID == account.id else { return }
            Task { await reloadRequests() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbCommunityBlockChanged)) { update in
            guard let change = update.object as? CommunityBlockChange, change.ownerID == account.id else { return }
            requests.applyBlockChange(change)
            Task { await reloadRequests() }
        }
    }

    @ViewBuilder
    private func requestActions(_ request: CommunityConnection) -> some View {
        Button("Approve") { Task { await requests.accept(request, requestsOnly: true) } }
            .accessibilityIdentifier("messages.squadRequest.approve")
        Button("Decline", role: .destructive) { Task { await requests.remove(request, requestsOnly: true) } }
            .accessibilityIdentifier("messages.squadRequest.decline")
    }

    private func reloadRequests() async {
        guard !requests.busy else { return }
        await requests.loadSquadRequests()
    }
}

private struct SocialMessageBadge: View {
    let unreadCount: Int

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: unreadCount > 0 ? "message.fill" : "message")
                .font(FWBFont.body.weight(.bold))
                .foregroundStyle(Color.fwbLime)
                .frame(width: 38, height: 38)

            if unreadCount > 0 {
                UnreadMessageCountBadge(count: unreadCount)
                    .offset(x: 5, y: -3)
            }
        }
        .accessibilityLabel(
            unreadCount == 0
                ? "Messages, no unread messages"
                : "Messages, \(unreadCount) unread"
        )
    }
}

/// Opt-in Community summaries and private connections. Raw records remain private.
struct ClientCommunityView: View {
    private enum Section: String, CaseIterable, Identifiable {
        case wall = "Feed"
        case leaderboard = "Leaderboard"
        case connections = "Squad"
        case challenges = "Challenges"

        var id: String { rawValue }
    }

    let account: SignedInAccount
    private let isSocialRoot: Bool
    private let opensSquadRequests: Bool
    private let publishesAchievementsOnOpen: Bool
    @State private var section: Section = .wall
    @StateObject private var community: ClientCommunityStore
    @StateObject private var history = WorkoutHistoryStore()
    @State private var challengeConnection: CommunityConnection?
    @State private var removalConnection: CommunityConnection?
    @State private var selectedWallAuthor: CommunityWallEvent?
    @State private var showsJoinSettings = false
    @State private var profileSetupPromptFor: UUID?
    @StateObject private var autoSharing = AutoWorkoutSharingStore()
    @State private var offeredAutoSharingTo: UUID?
    @State private var autoSharingPromptFor: UUID?
    @State private var loadingSquadRequests = true
    @State private var showsSquadWorkoutInbox = false
    @State private var showsSquadActivity = false
    @State private var squadWorkoutCapabilityOwner: UUID?
    @Environment(\.clientNavigationTabIsSelected) private var isSelected
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var duoLayout = ClientDuoLayout()

    private var usesDuoCommunityLayout: Bool {
        isSocialRoot && duoLayout.showsColumns
    }

    init(account: SignedInAccount, opensChallenges: Bool = false, isSocialRoot: Bool = false,
         publishesAchievementsOnOpen: Bool = true, opensSquadRequests: Bool = false) {
        self.account = account
        self.isSocialRoot = isSocialRoot
        self.opensSquadRequests = opensSquadRequests
        self.publishesAchievementsOnOpen = publishesAchievementsOnOpen
        _section = State(initialValue: opensChallenges ? .challenges : .wall)
        _community = StateObject(wrappedValue: ClientCommunityStore(account: account))
    }

    var body: some View {
        if opensSquadRequests {
            incomingSquadRequests
        } else {
            communityPage
        }
    }

    private var communityPage: some View {
        duoLayout.measuring(ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if usesDuoCommunityLayout {
                    HStack(alignment: .top, spacing: duoLayout.columnSpacing) {
                        socialFeed
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .frame(width: duoLayout.leadingColumnWidth)
                        connectionsContent
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                } else if isSocialRoot {
                    socialFeed
                } else {
                    communityIntroduction
                    achievementsLink
                    sectionPicker
                    selectedSectionContent
                }

                Label(community.profile == nil
                      ? "Browse without joining. Your activity stays private unless you choose to share."
                      : "Shared posts may show workout summaries. Individual workout logs and health records stay private.",
                      systemImage: "lock.shield")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        })
        .observesClientTabDockScroll()
        .background(Color.fwbBackground.ignoresSafeArea())
        .foregroundStyle(Color.fwbWarmWhite)
        .fwbInlinePageTitle(Text(isSocialRoot ? ClientRootTab.community.title : "Community"))
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .task {
            await community.load()
            if publishesAchievementsOnOpen,
               community.preferences?.badgesOptIn == true || community.preferences?.xpOptIn == true ||
                community.preferences?.workoutCountOptIn == true {
                await publishAchievements()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbSquadRelationshipChanged)) { update in
            guard update.object as? UUID == account.id else { return }
            Task { await community.load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbCommunitySettingsChanged)) { _ in
            Task { await community.load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbCommunityBlockChanged)) { notification in
            guard let change = notification.object as? CommunityBlockChange, change.ownerID == account.id else { return }
            community.applyBlockChange(change)
            Task { await community.load() }
        }
        .task(id: isSocialRoot && isSelected ? account.id : nil) {
            guard isSocialRoot, isSelected else { return }
            let accountID = account.id
            let hasProfile = await community.confirmedOwnProfilePresence()
            guard !Task.isCancelled, isSelected, accountID == account.id else { return }
            if !opensSquadRequests, !showsJoinSettings, selectedWallAuthor == nil,
               challengeConnection == nil, autoSharingPromptFor == nil,
               SocialProfilePromptGate.claimIfNeeded(accountID: accountID, hasProfile: hasProfile) {
                profileSetupPromptFor = accountID
            }
            // People without a profile can still choose auto-sharing separately in Sharing options.
            // Do not stack a second prompt over either the offer or the profile setup screen.
            await refreshAutoSharing(offerPrompt: hasProfile == true && !opensSquadRequests)
        }
        .task(id: (section == .connections || usesDuoCommunityLayout) && isSelected ? account.id : nil) {
            squadWorkoutCapabilityOwner = nil
            guard (section == .connections || usesDuoCommunityLayout), isSelected else { return }
            await loadSquadWorkoutCapability()
        }
        .navigationDestination(isPresented: $showsSquadWorkoutInbox) {
            SquadWorkoutInbox(account: account)
        }
        .navigationDestination(isPresented: $showsSquadActivity) {
            squadActivity
        }
        .alert("Set up your social profile now?", isPresented: Binding(
            get: { profileSetupPromptFor == account.id },
            set: { if !$0 { profileSetupPromptFor = nil } }
        )) {
            Button("Set up profile") {
                profileSetupPromptFor = nil
                showsJoinSettings = true
            }
            Button("Not now", role: .cancel) { profileSetupPromptFor = nil }
        } message: {
            Text("A social profile is optional. You can browse privately without one. Automatic activity sharing is a separate choice in Sharing options.")
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbAutoWorkoutSharingChanged)) { notification in
            guard isSocialRoot, isSelected, notification.object as? UUID == account.id else { return }
            Task { await refreshAutoSharing(offerPrompt: false) }
        }
        .sheet(isPresented: Binding(
            get: { autoSharingPromptFor == account.id },
            set: { if !$0 { autoSharingPromptFor = nil } }
        )) {
            AutoActivitySharingPrompt(
                choices: autoSharing.promptChoices(for: account.id),
                unavailable: autoSharing.unavailableChoices(for: account.id)
            ) { selected in
                autoSharingPromptFor = nil
                let accountID = account.id
                Task { await autoSharing.chooseFromPrompt(selected, for: accountID) }
            }
            .presentationDetents([.medium, .large])
            .presentationBackground(Color.fwbBackground)
        }
        .navigationDestination(isPresented: $showsJoinSettings) {
            CommunitySettingsView(account: account)
        }
        .sheet(item: $selectedWallAuthor) { post in
            if let authorID = post.avatarOwnerID {
                CommunityWorkoutAuthorProfile(
                    profilePost: post,
                    workouts: community.wallEvents.filter { $0.workoutAuthorID == authorID },
                    photoPath: community.avatarPhotoPaths[authorID],
                    viewer: account
                )
            }
        }
        .alert("Remove from Squad?", isPresented: Binding(
            get: { removalConnection != nil },
            set: { if !$0 { removalConnection = nil } }
        ), presenting: removalConnection) { connection in
            Button("Remove from Squad", role: .destructive) { Task { await community.removeAccepted(connection) } }
            Button("Cancel", role: .cancel) {}
        } message: { connection in
            let member = community.peers[connection.peer(for: account.id)]?.displayName ?? "this member"
            Text("You’ll disconnect from \(member) and stop seeing each other’s Squad-only progress.")
        }
        .sheet(item: $challengeConnection) { connection in
            CommunityCircleChallengeComposer(
                recipientName: community.peers[connection.peer(for: account.id)]?.displayName, owner: account.id
            ) { proposal in
                await community.createChallenge(connection: connection, proposal: proposal)
            }
        }
    }

    private var communityIntroduction: some View {
        HStack(spacing: 14) {
            Image("NavCommunity")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 32, height: 32)
                .foregroundStyle(Color.fwbLime)
                .frame(width: 60, height: 60)
                .background(Color.fwbFocusSurface(opacity: 0.1), in: RoundedRectangle(cornerRadius: 18))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text("Better Together")
                    .font(FWBFont.title2.weight(.bold))
                    .foregroundStyle(Color.fwbHeading)
                Text("Your community. Your Squad. Your wins.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
            }
        }
    }

    private var socialFeed: some View {
        VStack(alignment: .leading, spacing: 16) {
            squadActivityLink
            let pendingCount = community.connections.filter { $0.isIncomingPending(for: account.id) }.count
            if pendingCount > 0 {
                NavigationLink {
                    ClientCommunityView(account: account, opensSquadRequests: true)
                } label: {
                    squadActivityRow("Squad Requests", subtitle: "\(pendingCount) pending", icon: "person.badge.plus")
                        .padding(.horizontal, 14)
                        .fwbCardSurface()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("community.pendingSquadRequests")
            }
            Text("Squad Feed")
                .fwbPageTitleHighlight()
                .font(FWBFont.title.weight(.bold))
                .foregroundStyle(Color.fwbHeading)
                .accessibilityAddTraits(.isHeader)
            wallContent
            anonymousWorkoutSummaries
            publicProgressContent
        }
    }

    private var squadActivityLink: some View {
        Button {
            showsSquadActivity = true
        } label: {
            squadActivityRow("Squad Activity", subtitle: "Leaderboard and challenges", icon: "trophy")
                .padding(.horizontal, 14)
                .fwbCardSurface()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("community.squadActivity")
    }

    private var squadActivity: some View {
        squadActivityPage("Squad Activity") {
            VStack(spacing: 0) {
                NavigationLink {
                    squadActivityPage("Leaderboard") { CommunityLeaderboardView(account: account) }
                } label: {
                    squadActivityRow("Leaderboard", subtitle: "Weekly rankings", icon: "trophy")
                }
                .accessibilityIdentifier("community.leaderboard")
                Divider()
                NavigationLink {
                    squadActivityPage("Challenges") { challengesContent }
                } label: {
                    squadActivityRow("Challenges", subtitle: "Daily and Squad challenges", icon: "target")
                }
                .accessibilityIdentifier("community.challenges")
                Divider()
                NavigationLink {
                    squadConnectionsPage
                } label: {
                    squadActivityRow("Your Squad", subtitle: "Connections and requests", icon: "person.2")
                }
                .accessibilityIdentifier("community.squad")
                Divider()
                sharingOptionsLink
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .fwbCardSurface()
        }
    }

    private func squadActivityRow(_ title: LocalizedStringKey, subtitle: LocalizedStringKey, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbFocus)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbInk)
                Text(subtitle)
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(FWBFont.caption.weight(.semibold))
                .foregroundStyle(Color.fwbFocus)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 9)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private func squadActivityPage<Content: View>(
        _ title: LocalizedStringKey, @ViewBuilder content: () -> Content
    ) -> some View {
        ScrollView {
            content()
                .frame(maxWidth: 620, alignment: .leading)
                .padding(FWBLayout.pagePadding)
                .frame(maxWidth: .infinity)
        }
        .observesClientTabDockScroll()
        .background(Color.fwbBackground.ignoresSafeArea())
        .foregroundStyle(Color.fwbInk)
        .fwbInlinePageTitle(Text(title))
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
    }

    private var squadConnectionsPage: some View {
        squadActivityPage("Your Squad") { connectionsContent }
            .task(id: isSelected ? account.id : nil) {
                guard isSelected else { return }
                await loadSquadWorkoutCapability()
            }
    }

    private func loadSquadWorkoutCapability() async {
        guard !account.isCoach else { return }
        let owner = account.id
        let available = await SquadWorkoutTemplateRepository().available(owner: owner)
        if !Task.isCancelled, available { squadWorkoutCapabilityOwner = owner }
    }

    @ViewBuilder
    private var selectedSectionContent: some View {
        switch section {
        case .wall:
            wallContent
            anonymousWorkoutSummaries
            publicProgressContent
        case .leaderboard:
            CommunityLeaderboardView(account: account)
        case .connections:
            connectionsContent
        case .challenges:
            challengesContent
        }
    }

    private func refreshAutoSharing(offerPrompt: Bool) async {
        let accountID = account.id
        await autoSharing.load(for: accountID, includeFeed: false)
        if !Task.isCancelled, offerPrompt, offeredAutoSharingTo != accountID,
           profileSetupPromptFor == nil, !showsJoinSettings, selectedWallAuthor == nil, challengeConnection == nil,
           autoSharing.shouldPrompt(for: accountID) {
            offeredAutoSharingTo = accountID
            autoSharingPromptFor = accountID
        }
        await autoSharing.loadFeed(for: accountID)
    }

    private var anonymousWorkoutSummaries: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error = autoSharing.saveError(for: account.id) {
                Text(error)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbInk)
            }
            ForEach(autoSharing.posts(for: account.id)) { post in
                Divider()
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "checkmark.circle")
                        .foregroundStyle(Color.fwbLime)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(post.category.genericHeadline)
                            .font(FWBFont.subheadline.weight(.semibold))
                        Text(post.activityDay)
                            .font(FWBFont.caption)
                            .foregroundStyle(Color.fwbMuted)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 5)
                .accessibilityIdentifier("community.anonymousActivitySummary")
            }
        }
    }

    private var achievementsLink: some View {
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
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("community.achievements")
    }

    private var sharingOptionsLink: some View {
        NavigationLink {
            CommunitySettingsView(account: account)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3").accessibilityHidden(true)
                Text("Sharing options")
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }
            .font(FWBFont.headline)
            .foregroundStyle(Color.fwbInk)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("community.wall.manageSharing")
    }

    private var wallContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !isSocialRoot {
                Text("Feed")
                    .font(FWBFont.title3.weight(.bold))
                    .foregroundStyle(Color.fwbHeading)
                sharingOptionsLink
            }
            if community.wallEvents.isEmpty && community.wallMessage.isEmpty
                && autoSharing.posts(for: account.id).isEmpty {
                Text("No shared wins in the past 3 days.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
            ForEach(community.wallEvents) { event in
                if isSocialRoot {
                    wallPost(event).fwbCard()
                } else {
                    if event.id != community.wallEvents.first?.id { Divider() }
                    wallPost(event).padding(.vertical, 4)
                }
            }
            if !community.wallMessage.isEmpty {
                Text(community.wallMessage)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .accessibilityIdentifier("community.wall.status")
            }
            if isSocialRoot {
                NavigationLink {
                    ScrollView {
                        ClientSharedWorkoutFeed(account: account).padding(FWBLayout.pagePadding)
                    }
                    .observesClientTabDockScroll()
                    .fwbInlinePageTitle(Text("Shared workouts"))
                    .background(Color.fwbBackground.ignoresSafeArea())
                } label: {
                    Label("Browse shared workouts", systemImage: "dumbbell")
                        .font(FWBFont.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("community.wall.sharedWorkouts")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("community.wall")
    }

    private func wallPost(_ event: CommunityWallEvent) -> some View {
        let isWorkout = event.eventType == "workout"
        return VStack(alignment: .leading, spacing: isWorkout ? 12 : 7) {
            HStack(spacing: 6) {
                wallAuthorWithSquadAction(event)
                Spacer(minLength: 0)
                if !isWorkout {
                    Text(event.occurredDate?.formatted(.dateTime.month(.abbreviated).day())
                        ?? String(event.occurredAt.prefix(10)))
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                }
                if !event.isOwn {
                    CommunityModerationMenu(ownerID: account.id, target: event.moderationTarget)
                }
            }
            if isWorkout {
                CommunityWorkoutPostBody(event: event)
            } else {
                Text(event.headline).font(FWBFont.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !event.isOwn || isSocialRoot {
                wallPostActions(event)
            }
        }
    }

    private func wallPostActions(_ event: CommunityWallEvent) -> some View {
        HStack(spacing: 8) {
            if !event.isOwn {
                CommunityWallPropsControl(
                    gaveProps: event.gaveProps,
                    canGiveProps: (event.canGiveProps || community.profile == nil) && !community.wallBusy,
                    actionID: "community.wall.props.\(event.eventID)"
                ) {
                    if community.profile == nil {
                        showsJoinSettings = true
                    } else {
                        Task { await community.giveWallProps(to: event) }
                    }
                }
            }
            if isSocialRoot {
                CommunityWallCommentsButton(
                    thread: CommunityWallCommentThread(
                        id: event.id, authorName: event.nickname, headline: event.displayHeadline, authorID: event.avatarOwnerID
                    ),
                    accountID: account.id,
                    canPost: community.profile != nil || event.canGiveProps,
                    joinAccount: account
                )
            }
            Spacer(minLength: 0)
            if !event.isOwn {
                Text("\(event.propsCount) props")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func wallAuthorWithSquadAction(_ event: CommunityWallEvent) -> some View {
        if isSocialRoot, let member = event.squadRequestAuthorID, let state = community.feedSquadAction(for: member) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    wallAuthor(event)
                    feedSquadControl(event, member: member, state: state)
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 5) {
                    wallAuthor(event)
                    feedSquadControl(event, member: member, state: state)
                }
            }
        } else {
            wallAuthor(event)
        }
    }

    @ViewBuilder
    private func feedSquadControl(_ event: CommunityWallEvent, member: UUID, state: FeedSquadAction) -> some View {
        switch state {
        case .available, .failed:
            Button {
                Task { await community.requestSquadFromFeed(member, eventID: event.id) }
            } label: {
                Label("Add to Squad", systemImage: "person.badge.plus")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbLime)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(Color.fwbSurface, in: Capsule())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add \(event.nickname) to Squad")
            .accessibilityHint(state == .failed ? "The last request couldn’t be confirmed. Tap to retry." : "Sends a request for this member to approve.")
        case .pending(let connectionID):
            Button {
                Task { await community.cancelOutgoingSquadRequest(connectionID: connectionID, member: member) }
            } label: {
                Label("Cancel request", systemImage: "xmark.circle")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel Squad request to \(event.nickname)")
        case .sending, .submitted, .canceling:
            Text(state == .sending ? "Sending request…" : state == .canceling ? "Canceling…" : "Squad request submitted")
                .font(.footnote)
                .foregroundStyle(Color.fwbMuted)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    @ViewBuilder
    private func wallAuthor(_ event: CommunityWallEvent) -> some View {
        if isSocialRoot, !event.isOwn, event.avatarOwnerID != nil {
            Button { selectedWallAuthor = event } label: {
                wallAuthorLabel(event)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("View \(event.nickname)’s profile")
        } else {
            wallAuthorLabel(event)
        }
    }

    private func wallAuthorLabel(_ event: CommunityWallEvent) -> some View {
        let isWorkout = event.eventType == "workout"
        return HStack(spacing: isWorkout ? 10 : 6) {
            CommunityMemberAvatar(
                emojiID: event.avatarID,
                photoPath: event.avatarOwnerID.flatMap { community.avatarPhotoPaths[$0] },
                size: isWorkout ? 42 : 24
            )
            VStack(alignment: .leading, spacing: 3) {
                Text(event.nickname)
                    .font(isWorkout ? FWBFont.headline : FWBFont.subheadline.weight(.semibold))
                if isWorkout, let date = event.occurredDate {
                    Text("\(date, style: .relative) ago")
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                }
            }
        }
    }

    private var publicProgressContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Text("Shared progress")
                .font(FWBFont.title3.weight(.bold)).foregroundStyle(Color.fwbHeading)
            Text("Clients who opt in appear here by nickname and avatar.")
                .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            if community.publicProgress.isEmpty {
                Text("No clients have chosen to share progress yet.")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            }
            ForEach(Array(community.publicProgress.enumerated()), id: \.offset) { item in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        CommunityMemberAvatar(emojiID: item.element.avatarID, photoPath: nil, size: 28)
                        Text(item.element.nickname).font(FWBFont.headline)
                    }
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
            } else if community.profile == nil {
                NavigationLink {
                    CommunitySettingsView(account: account)
                } label: {
                    Text("Set up a profile to start a challenge")
                }
                .buttonStyle(FWBSecondaryButtonStyle())
                .accessibilityIdentifier("community.challenges.join")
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
                HStack(spacing: 8) {
                    CommunityMemberAvatar(emojiID: item.element.avatarID, photoPath: nil, size: 28)
                    Text("\(item.element.nickname) · \(item.element.title)").font(FWBFont.subheadline)
                }
            }
            Divider()
            Text("Squad challenges")
                .font(FWBFont.title3.weight(.bold)).foregroundStyle(Color.fwbHeading)
            Text(community.dailySquadChallengesAvailable
                ? "Challenge someone in your Squad to a daily or weekly workout or gym check-in goal."
                : "Challenge someone in your Squad to a seven-day workout or gym check-in goal.")
                .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            if community.challenges.isEmpty && community.dailySquadChallenges.isEmpty {
                Text(isSocialRoot ? "No challenges yet." : "No challenges yet. Start one from the Squad tab.")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            }
            if isSocialRoot {
                NavigationLink {
                    squadConnectionsPage
                } label: {
                    Label("Manage Squad", systemImage: "person.2")
                        .font(FWBFont.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("community.challenges.connections")
            }
            ForEach(community.dailySquadChallenges) { challenge in
                Divider()
                squadChallengeRow(challenge, period: .daily)
            }
            ForEach(community.challenges) { challenge in
                Divider()
                squadChallengeRow(challenge, period: .weekly)
            }
            if let message = community.dailySquadMessage {
                Text(message).font(.footnote).foregroundStyle(Color.fwbMuted)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("community.challengesContent")
    }

    private func squadChallengeRow(_ challenge: CommunityChallenge, period: SquadChallengePeriod) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                CommunityMemberAvatar(emojiID: challenge.peerAvatarID, photoPath: nil, size: 28)
                Text(challenge.peerNickname).font(FWBFont.headline)
                Text(period.rawValue).font(.caption.weight(.semibold)).foregroundStyle(Color.fwbMuted)
            }
            let goal = challenge.metric == "workouts" ? "workout" : "gym check-in"
            Text("\(challenge.targetCount) \(goal)\(challenge.targetCount == 1 ? "" : "s") each in \(period.duration)")
                .font(FWBFont.footnote)
            if challenge.status == "pending" {
                Text(challenge.incoming ? "Waiting for you to accept" : "Waiting for your friend to accept")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                if challenge.incoming {
                    Button("Accept challenge") { Task { await community.acceptChallenge(challenge, period: period) } }
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .disabled(community.busy)
                }
            } else {
                Text("You: \(challenge.myCount ?? 0)/\(challenge.targetCount) · \(challenge.peerNickname): \(challenge.peerCount ?? 0)/\(challenge.targetCount)")
                    .font(FWBFont.subheadline.weight(.semibold))
                if let endsAt = challenge.localizedEnd {
                    Text("Ends \(endsAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                }
            }
            if ["pending", "accepted"].contains(challenge.status) {
                Button("Cancel challenge", role: .destructive) { Task { await community.cancelChallenge(challenge, period: period) } }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    .disabled(community.busy)
            }
        }
        .padding(.vertical, 8)
    }

    private var connectionsContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Your Squad")
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbHeading)
            Text("Open someone’s profile from the Feed and tap Add to Squad. They’ll need to approve your request.")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
            if !account.isCoach {
                NavigationLink {
                    CommunityContactsView(accountID: account.id, hasSquadProfile: community.profile != nil)
                } label: {
                    Label("Find & Invite Friends", systemImage: "person.crop.rectangle")
                }
                .buttonStyle(FWBSecondaryButtonStyle())
                .accessibilityIdentifier("community.findContacts")
            }
            NavigationLink {
                CommunitySettingsView(account: account)
            } label: {
                Label("Manage nickname, avatar & sharing", systemImage: "person.crop.circle.badge.checkmark")
            }
            .buttonStyle(FWBSecondaryButtonStyle())
            if squadWorkoutCapabilityOwner == account.id {
                Button {
                    showsSquadWorkoutInbox = true
                } label: {
                    Label("Shared workouts", systemImage: "tray")
                }
                .buttonStyle(FWBSecondaryButtonStyle())
            }
            if community.profile == nil {
                Text("Set up your Social profile in Settings to send Squad requests and give props.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            } else {
                Text("Props from your Squad: \(community.props[account.id]?.receivedCount ?? 0)")
                    .font(FWBFont.footnote.weight(.semibold))
                if community.connections.isEmpty {
                    Text("No Squad connections or requests yet.")
                        .foregroundStyle(Color.fwbMuted)
                }
                ForEach(community.connections) { connection in
                    Divider()
                    connectionRow(connection)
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
        .accessibilityIdentifier("community.sectionContent")
    }

    private var incomingSquadRequests: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if loadingSquadRequests {
                    ProgressView("Loading requests")
                } else if community.connections.isEmpty && community.message.isEmpty {
                    FWBEmptyState(icon: "person.badge.plus", title: "No pending Squad requests",
                                  message: "New requests will appear here.")
                } else {
                    ForEach(community.connections) { connection in
                        if connection.id != community.connections.first?.id { Divider() }
                        connectionRow(connection)
                    }
                    if !community.message.isEmpty {
                        Text(community.message).foregroundStyle(Color.fwbMuted)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(FWBLayout.pagePadding)
        }
        .observesClientTabDockScroll()
        .background(Color.fwbBackground.ignoresSafeArea())
        .foregroundStyle(Color.fwbWarmWhite)
        .fwbInlinePageTitle(Text("Squad Requests"))
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .accessibilityIdentifier("community.squadRequests")
        .onReceive(NotificationCenter.default.publisher(for: .fwbCommunityBlockChanged)) { notification in
            guard let change = notification.object as? CommunityBlockChange, change.ownerID == account.id else { return }
            community.applyBlockChange(change)
            Task { await community.loadSquadRequests() }
        }
        .task {
            await community.loadSquadRequests()
            loadingSquadRequests = false
        }
        .refreshable { await community.loadSquadRequests() }
    }

    private func connectionRow(_ connection: CommunityConnection) -> some View {
        let peer = connection.peer(for: account.id)
        let achievement = connection.status == "accepted" ? community.achievements[peer] : nil
        let props = community.props[peer]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                CommunityMemberAvatar(
                    emojiID: community.peers[peer]?.avatarID ?? "strength",
                    photoPath: community.avatarPhotoPaths[peer],
                    size: 44
                )
                Text(community.peers[peer]?.displayName ?? "Community member")
                    .font(FWBFont.headline)
                Spacer(minLength: 4)
                CommunityModerationMenu(ownerID: account.id, target: CommunityModerationTarget(
                    kind: .profile, contentID: peer.uuidString.lowercased(), memberID: peer,
                    memberName: community.peers[peer]?.displayName ?? "Community member"
                ), removeFromSquad: connection.isAccepted(for: account.id) ? { removalConnection = connection } : nil)
            }
            Text(connection.status == "accepted" ? "In your Squad" : connection.requestedBy == account.id ? "Squad request sent" : "Squad request received")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
            if connection.isAccepted(for: account.id), let goal = community.squadFitnessGoals[peer] {
                CommunitySquadFitnessGoalLabel(goal: goal)
            }
            if let achievement, achievement.hasSharedMilestones {
                CommunitySquadAchievementStrip(progress: achievement, viewer: account)
            } else if connection.status == "accepted" {
                Text("Milestones are private until this member chooses to share them.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
            if connection.status == "accepted" {
                Text("\(props?.receivedCount ?? 0) props received")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            }
            let actionLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                : AnyLayout(HStackLayout(spacing: 8))
            actionLayout {
                if connection.status == "pending" && connection.requestedBy != account.id {
                    squadConnectionAction("Approve", symbol: "checkmark", prominent: true) {
                        Task { await community.accept(connection, requestsOnly: opensSquadRequests) }
                    }
                    .disabled(community.busy)
                    squadConnectionAction("Decline", symbol: "xmark") {
                        Task { await community.remove(connection, requestsOnly: opensSquadRequests) }
                    }
                    .disabled(community.busy)
                }
                if connection.status == "accepted" {
                    squadConnectionAction(props?.sentToday == true ? "Props sent" : "Give Props",
                                          symbol: props?.sentToday == true ? "checkmark" : "hands.clap",
                                          prominent: true) {
                        Task { await community.giveProps(to: peer) }
                    }
                    .disabled(props?.sentToday == true || community.busy)
                    squadConnectionAction("Challenge", symbol: "flag.checkered") {
                        challengeConnection = connection
                    }
                    .accessibilityLabel("Send a Challenge")
                    .disabled(community.busy)
                }
                if connection.isOutgoingPending(for: account.id), community.canCancelSquadRequests {
                    squadConnectionAction("Cancel request", symbol: "xmark") {
                        Task { await community.cancelOutgoingSquadRequest(connectionID: connection.id, member: peer) }
                    }
                    .disabled(community.isCancelingSquadRequest(to: peer))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
    }

    private func squadConnectionAction(
        _ title: LocalizedStringKey, symbol: String, prominent: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(FWBFont.footnote.weight(.semibold))
                .foregroundStyle(prominent ? Color.fwbBrandPrimaryInk : Color.fwbActionTint)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(prominent ? Color.fwbAccentFill : Color.fwbCard, in: RoundedRectangle(cornerRadius: 10))
                .overlay {
                    if !prominent { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.fwbLine) }
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
        let sections = Section.allCases.filter { !isSocialRoot || $0 != .connections }
        return layout {
            ForEach(sections) { item in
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
        .padding(.vertical, 4)
        .overlay(alignment: .bottom) { Divider().allowsHitTesting(false) }
    }
}

struct CommunitySettingsView: View {
    private enum AvatarChoice: Hashable { case emoji, photo }

    let account: SignedInAccount
    @StateObject private var community: ClientCommunityStore
    @StateObject private var profilePhoto: ProfilePhotoStore
    @StateObject private var history = WorkoutHistoryStore()
    @StateObject private var autoSharing = AutoWorkoutSharingStore()
    @State private var displayName = ""
    @State private var avatarChoice: AvatarChoice = .emoji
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
        _profilePhoto = StateObject(wrappedValue: ProfilePhotoStore(accountID: account.id))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                autoSharingSettings
                if community.profile == nil {
                    profileSection
                    Divider()
                    sharingSection
                } else {
                    sharingSection
                    Divider()
                    profileSection
                }
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    NavigationLink {
                        CommunityBlockedMembersView(ownerID: account.id)
                    } label: {
                        Label("Blocked members", systemImage: "hand.raised")
                            .frame(minHeight: 44, alignment: .leading)
                    }
                    .accessibilityIdentifier("community.moderation.blockedMembers")
                    Link(destination: AppConfiguration.supportURL) {
                        Label("Contact GRUNTR support", systemImage: "envelope")
                            .frame(minHeight: 44, alignment: .leading)
                    }
                }
                .tint(Color.fwbLime)
            }
            .padding(FWBLayout.pagePadding)
        }
        .observesClientTabDockScroll()
        .background(Color.fwbBackground.ignoresSafeArea())
        .foregroundStyle(Color.fwbWarmWhite)
        .fwbInlinePageTitle(Text("Community & Sharing"))
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .task {
            await community.load()
            syncFromStore()
        }
        .task(id: account.id) {
            await autoSharing.load(for: account.id, includeFeed: false)
        }
        .task(id: avatarChoice) {
            if avatarChoice == .photo { await profilePhoto.load() }
        }
        .confirmationDialog("Leave Community?", isPresented: $confirmLeave) {
            Button("Leave and remove Squad connections", role: .destructive) {
                Task {
                    await community.leave()
                    syncFromStore()
                    NotificationCenter.default.post(name: .fwbCommunitySettingsChanged, object: nil)
                }
            }
        } message: {
            Text("Your Squad connections and shared achievement summary will be removed.")
        }
    }

    @ViewBuilder
    private var autoSharingSettings: some View {
        if let choices = autoSharing.choices(for: account.id) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Auto-sharing")
                    .font(FWBFont.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(AutoActivitySharingPrompt.disclosure)
                    .font(FWBFont.footnote)
                ForEach(AutoShareCategory.allCases) { category in
                    if let preference = choices.record(category), preference.available {
                        Toggle(isOn: Binding(
                            get: { preference.enabled },
                            set: { desired in
                                let accountID = account.id
                                Task {
                                    if await autoSharing.choose(desired, category: category, for: accountID) {
                                        NotificationCenter.default.post(name: .fwbAutoWorkoutSharingChanged, object: accountID)
                                    }
                                }
                            }
                        )) { Text(category.title) }
                        .disabled(autoSharing.isSaving(for: account.id))
                        .accessibilityIdentifier("community.autoShare.setting.\(category.rawValue)")
                    } else {
                        Label("\(category.title) · Not available", systemImage: "lock")
                            .font(FWBFont.footnote)
                    }
                }
                if let error = autoSharing.saveError(for: account.id) {
                    Text(error)
                        .font(FWBFont.footnote)
                }
            }
            .foregroundStyle(Color.fwbInk)
            Divider()
        }
    }

    private var profileSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Community profile")
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbHeading)
            Text("Only your nickname and avatar appear with the wins you choose to share.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
            if community.profile == nil {
                Text("Joining can put your nickname, avatar, and weekly counts for workouts, gym check-ins, personal records, and earned badges on the leaderboard. You can turn this off under Leaderboard. Browsing doesn’t require joining.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .accessibilityIdentifier("community.join.leaderboardDisclosure")
            }
            TextField("Nickname", text: $displayName)
                .textContentType(.nickname)
                .textInputAutocapitalization(.words)
                .textFieldStyle(FWBTextFieldStyle())
                .accessibilityIdentifier("community.nickname")
            Text("Choose an avatar")
                .font(FWBFont.footnote.weight(.semibold))
            Picker("Community avatar", selection: $avatarChoice) {
                Text("Emoji").tag(AvatarChoice.emoji)
                Text("Profile Photo").tag(AvatarChoice.photo)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("community.avatar.source")

            if avatarChoice == .emoji {
                emojiAvatarPicker
            } else {
                photoAvatarPicker
            }
            Button(community.profile == nil ? "Join Community" : "Save nickname and avatar") {
                Task {
                    let saved = await community.saveProfile(
                        name: displayName,
                        avatarID: CommunityAvatar.isValidID(avatarID) ? avatarID : "strength",
                        useProfilePhoto: avatarChoice == .photo
                    )
                    if saved {
                        syncFromStore()
                        NotificationCenter.default.post(name: .fwbCommunitySettingsChanged, object: nil)
                    }
                }
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(displayName.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 ||
                      (avatarChoice == .emoji && !CommunityAvatar.isValidID(avatarID)) ||
                      (avatarChoice == .photo && (!community.avatarPhotosAvailable || profilePhoto.imageData == nil)) ||
                      community.busy)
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
        .accessibilityIdentifier("community.profileSettings")
    }

    private var emojiAvatarPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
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
            Text("Or choose your own emoji")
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
        }
    }

    private var photoAvatarPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ProfilePhotoAvatar(data: profilePhoto.imageData, size: 54)
                Text("Use a copy of your current profile photo in Community. You can switch back to an emoji anytime.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
            Text("You can see your photo as soon as you save. Other members can see it after GRUNTR approves it.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
                .accessibilityIdentifier("community.avatar.photoReviewNotice")
            if profilePhoto.isLoading {
                ProgressView("Loading your profile photo")
                    .font(FWBFont.caption)
            } else if profilePhoto.imageData == nil {
                Text("Add a profile photo in Settings before choosing it here.")
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
            } else if !community.avatarPhotosAvailable {
                Text("Photo sharing is not available in this environment yet.")
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
            }
        }
        .accessibilityIdentifier("community.avatar.photoPreview")
    }

    private var sharingSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your sharing choices")
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbHeading)
            Text("Choose what other signed-in clients can see. These choices start off. Workout and gym posts need their own Wall choice, and leaderboard sharing is managed under Leaderboard.")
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
                .tint(Color.fwbActionTint)
                Text("To post workouts or gym check-ins, also turn on public progress and the matching workout or gym visit choice above.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                Text("Posts from the past 3 days show your nickname, avatar, and the date. Gym check-in posts show that you checked in.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                Text("Workout posts can show the title, duration, sets, volume, and up to three exercise names with set counts. Individual weights, reps, gym locations, and notes stay private.")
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
        .accessibilityIdentifier("community.sharingChoices")
    }

    private func syncFromStore() {
        displayName = community.profile?.displayName ?? ""
        avatarChoice = community.avatarPhotoPaths[account.id] == nil ? .emoji : .photo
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

    private var recentWallEvents: [CommunityWallEvent] {
        let events = community.wallEvents
        guard let latest = events.compactMap(\.occurredDate).max() else { return Array(events.prefix(1)) }
        return events.filter { event in
            guard let date = event.occurredDate else { return false }
            return Calendar.current.isDate(date, inSameDayAs: latest)
        }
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
                if recentWallEvents.isEmpty {
                    Text(previewMode ? "Shared wins will appear here." : community.wallMessage.isEmpty ? "No shared wins in the past 3 days." : community.wallMessage)
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                        .padding(.bottom, 12)
                }
                ForEach(recentWallEvents) { event in
                    HStack(alignment: .top, spacing: 10) {
                        CommunityMemberAvatar(
                            emojiID: event.avatarID,
                            photoPath: event.avatarOwnerID.flatMap { community.avatarPhotoPaths[$0] },
                            size: 38
                        )
                            .background(Color.fwbSurfaceSoft, in: Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(event.nickname) shared a win")
                                .font(FWBFont.subheadline.weight(.semibold))
                            Text(event.headline)
                                .font(FWBFont.footnote)
                                .foregroundStyle(Color.fwbMuted)
                            HStack(spacing: 12) {
                                if event.gaveProps || (event.canGiveProps && !event.isOwn) {
                                    CommunityWallPropsControl(
                                        gaveProps: event.gaveProps,
                                        canGiveProps: event.canGiveProps && !community.wallBusy,
                                        actionID: "home.community.props"
                                    ) {
                                        Task { await community.giveWallProps(to: event) }
                                    }
                                }
                                if let date = event.occurredDate {
                                    Text(date, style: .relative)
                                }
                            }
                            .font(FWBFont.caption.weight(.semibold))
                            .foregroundStyle(Color.fwbLime)
                        }
                        if !previewMode, !event.isOwn {
                            Spacer(minLength: 0)
                            CommunityModerationMenu(ownerID: account.id, target: event.moderationTarget)
                        }
                    }
                    .padding(.vertical, 4)
                    if event.id != recentWallEvents.last?.id {
                        Divider().overlay(Color.fwbLine).padding(.vertical, 10)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("home.community")
        .task { if !previewMode { await community.loadHomePreview() } }
        .onChange(of: isSelected) { _, selected in
            if selected && !previewMode { Task { await community.loadHomePreview() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbCommunitySettingsChanged)) { _ in
            if !previewMode { Task { await community.loadHomePreview() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbCommunityBlockChanged)) { notification in
            guard !previewMode, let change = notification.object as? CommunityBlockChange,
                  change.ownerID == account.id else { return }
            community.applyBlockChange(change)
            Task { await community.loadHomePreview() }
        }
    }
}

struct ClientSharedWorkoutFeed: View {
    @StateObject private var community: ClientCommunityStore
    @State private var isLoading = true
    @State private var selectedProfilePost: CommunityWallEvent?
    private let viewer: SignedInAccount

    init(account: SignedInAccount) {
        viewer = account
        _community = StateObject(wrappedValue: ClientCommunityStore(account: account))
    }

    private var workouts: [CommunityWallEvent] {
        community.wallEvents.filter { $0.eventType == "workout" && !$0.isOwn }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if isLoading {
                ProgressView("Loading shared workouts")
            } else if workouts.isEmpty {
                if community.wallMessage.isEmpty {
                    Text("No workouts have been shared in the past 3 days.")
                        .foregroundStyle(Color.fwbMuted)
                } else {
                    Button("Couldn’t load workouts. Try again.") {
                        Task { await loadWorkouts() }
                    }
                    .foregroundStyle(Color.fwbLime)
                }
            } else {
                ForEach(workouts) { event in
                    if event.id != workouts.first?.id { Divider() }
                    workoutPost(event)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("home.sharedWorkouts")
        .task { await loadWorkouts() }
        .onReceive(NotificationCenter.default.publisher(for: .fwbCommunitySettingsChanged)) { _ in
            Task { await loadWorkouts() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbCommunityBlockChanged)) { notification in
            guard let change = notification.object as? CommunityBlockChange, change.ownerID == viewer.id else { return }
            community.applyBlockChange(change)
            Task { await loadWorkouts() }
        }
        .sheet(item: $selectedProfilePost) { post in
            if let authorID = post.workoutAuthorID {
                CommunityWorkoutAuthorProfile(
                    profilePost: post,
                    workouts: workouts.filter { $0.workoutAuthorID == authorID },
                    photoPath: community.avatarPhotoPaths[authorID],
                    viewer: viewer
                )
            }
        }
    }

    private func workoutPost(_ event: CommunityWallEvent) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                if event.workoutAuthorID != nil {
                    Button { selectedProfilePost = event } label: {
                        HStack(spacing: 12) {
                            authorLabel(event)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.fwbMuted)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("View \(event.nickname)’s profile")
                } else {
                    authorLabel(event)
                    Spacer(minLength: 0)
                }
                CommunityModerationMenu(ownerID: viewer.id, target: event.moderationTarget)
            }
            CommunityWorkoutPostBody(event: event)
            HStack(spacing: 8) {
                if event.gaveProps || event.canGiveProps {
                    CommunityWallPropsControl(
                        gaveProps: event.gaveProps,
                        canGiveProps: event.canGiveProps && !community.wallBusy
                    ) {
                        Task { await community.giveWallProps(to: event) }
                    }
                }
                CommunityWallCommentsButton(
                    thread: CommunityWallCommentThread(
                        id: event.id, authorName: event.nickname, headline: event.displayHeadline, authorID: event.avatarOwnerID
                    ),
                    accountID: viewer.id,
                    canPost: event.canGiveProps || event.isOwn,
                    joinAccount: viewer
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func authorLabel(_ event: CommunityWallEvent) -> some View {
        HStack(spacing: 12) {
            CommunityMemberAvatar(
                emojiID: event.avatarID,
                photoPath: event.avatarOwnerID.flatMap { community.avatarPhotoPaths[$0] },
                size: 42
            )
                .background(Color.fwbSurfaceSoft, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(event.nickname).font(.headline)
                if let date = event.occurredDate {
                    Text("\(date, style: .relative) ago")
                        .font(.caption)
                        .foregroundStyle(Color.fwbMuted)
                }
            }
        }
    }

    private func loadWorkouts() async {
        isLoading = true
        await community.loadHomePreview()
        isLoading = false
    }
}

private struct CommunityWorkoutPostBody: View {
    let event: CommunityWallEvent
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if let summary = event.workoutSummary {
            VStack(alignment: .leading, spacing: 12) {
                Text(event.displayHeadline)
                    .font(.title3.bold())
                    .fixedSize(horizontal: false, vertical: true)
                let metricLayout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
                metricLayout {
                    if let minutes = summary.minutes, minutes > 0 {
                        metric("Duration", "\(minutes.formatted()) min")
                    }
                    if let sets = summary.sets, sets > 0 {
                        metric("Sets", sets.formatted())
                    }
                    if let volumeLb = summary.volumeLb, volumeLb > 0 {
                        metric("Volume", "\(volumeLb.formatted(.number.precision(.fractionLength(0...1)))) lb")
                    }
                }
                if let exercises = summary.exercises, !exercises.isEmpty {
                    Divider()
                    ForEach(Array(exercises.prefix(3).enumerated()), id: \.offset) { _, exercise in
                        let sets = exercise.sets == 1 ? "1 set" : "\(exercise.sets) sets"
                        Label("\(sets) · \(exercise.name)", systemImage: "dumbbell")
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        } else {
            Text(event.headline).font(.subheadline.weight(.semibold))
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Color.fwbMuted)
            Text(value).font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct CommunityWorkoutAuthorProfile: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var squadProgress: CommunityAchievement?
    @State private var squadFitnessGoal: ClientFitnessGoals.Goal?
    @State private var squadProfileRevision = UUID()
    let profilePost: CommunityWallEvent
    let workouts: [CommunityWallEvent]
    let photoPath: String?
    let viewer: SignedInAccount

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 14) {
                            CommunityMemberAvatar(emojiID: profilePost.avatarID, photoPath: photoPath, size: 64)
                                .background(Color.fwbSurfaceSoft, in: Circle())
                            Text(profilePost.nickname)
                                .fwbPageTitleHighlight()
                                .font(.title2.bold())
                                .accessibilityAddTraits(.isHeader)
                            Spacer(minLength: 0)
                            if let author = profilePost.avatarOwnerID, author != viewer.id {
                                CommunityModerationMenu(ownerID: viewer.id, target: CommunityModerationTarget(
                                    kind: .profile, contentID: author.uuidString.lowercased(), memberID: author,
                                    memberName: profilePost.nickname
                                ))
                            }
                        }
                        if let author = profilePost.avatarOwnerID, author != viewer.id {
                            if let squadFitnessGoal {
                                CommunitySquadFitnessGoalLabel(goal: squadFitnessGoal)
                            }
                            if let squadProgress, squadProgress.userID == author, squadProgress.hasSharedMilestones {
                                CommunitySquadAchievementStrip(progress: squadProgress, viewer: viewer)
                            }
                            CommunityCircleProfileAction(memberID: author, memberName: profilePost.nickname, viewer: viewer)
                        }
                    }
                    Text("Shared workouts")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(workouts) { event in
                        Divider()
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 6) {
                                CommunityWorkoutPostBody(event: event)
                                if let date = event.occurredDate {
                                    Text(date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(Color.fwbMuted)
                                }
                            }
                            Spacer(minLength: 0)
                            if !event.isOwn {
                                CommunityModerationMenu(ownerID: viewer.id, target: event.moderationTarget)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(FWBLayout.pagePadding)
            }
            .background(Color.fwbBackground.ignoresSafeArea())
            .fwbInlinePageTitle(Text("Profile"))
            .onReceive(NotificationCenter.default.publisher(for: .fwbSquadRelationshipChanged)) { update in
                guard update.object as? UUID == viewer.id,
                      let author = profilePost.avatarOwnerID,
                      update.userInfo?["member"] as? UUID == author else { return }
                squadProgress = nil
                squadFitnessGoal = nil
                squadProfileRevision = UUID()
            }
            .onReceive(NotificationCenter.default.publisher(for: .fwbCommunityBlockChanged)) { notification in
                guard let change = notification.object as? CommunityBlockChange, change.isBlocked,
                      change.ownerID == viewer.id, change.memberID == profilePost.avatarOwnerID else { return }
                dismiss()
            }
            .task(id: squadProfileRevision) { await reloadSquadProfile() }
            .onChange(of: scenePhase) { _, _ in squadProfileRevision = UUID() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .withoutClientTabDock()
    }

    private func reloadSquadProfile() async {
        squadProgress = nil
        squadFitnessGoal = nil
        guard scenePhase == .active, let author = profilePost.avatarOwnerID, author != viewer.id else { return }
        let revision = squadProfileRevision
        async let progress = CommunityAchievement.loadShared(for: author, viewer: viewer)
        async let goals = CommunitySquadFitnessGoal.load(for: viewer)
        let (sharedProgress, sharedGoals) = await (progress, goals)
        guard !Task.isCancelled, revision == squadProfileRevision else { return }
        squadProgress = sharedProgress
        squadFitnessGoal = sharedGoals[author]
    }
}

private struct CommunitySquadFitnessGoalLabel: View {
    let goal: ClientFitnessGoals.Goal

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "target")
                .foregroundStyle(Color.fwbHeading)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Fitness goal")
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
                Text(goal.title)
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbHeading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CommunitySquadAchievementStrip: View {
    let progress: CommunityAchievement
    let viewer: SignedInAccount
    @State private var showsBadgeGrid = false

    private var badges: [ClientAchievementBadge] { progress.sharedBadges }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { indicators }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 8) { indicators }
            }
            if !badges.isEmpty {
                Button {
                    showsBadgeGrid = true
                } label: {
                    HStack(spacing: 8) {
                        ForEach(badges.prefix(5)) { badge in
                            Image(systemName: badge.icon)
                                .frame(width: 30, height: 30)
                                .background(Color.fwbSurfaceSoft, in: Circle())
                                .accessibilityHidden(true)
                        }
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(Color.fwbLime)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show \(badges.count) shared earned badges")
                .accessibilityIdentifier("community.squad.sharedBadges")
            }
        }
        .sheet(isPresented: $showsBadgeGrid) {
            CommunitySharedBadgeGrid(memberID: progress.userID, viewer: viewer)
        }
    }

    @ViewBuilder
    private var indicators: some View {
        if !badges.isEmpty {
            Label("\(badges.count) badges", systemImage: "medal.fill")
        }
        if let xp = progress.xp {
            Label("\(xp) XP", systemImage: "star.fill")
        }
        if let workouts = progress.workoutCount {
            Label("\(workouts) \(workouts == 1 ? "workout" : "workouts")", systemImage: "dumbbell.fill")
        }
        if let visits = progress.gymVisitCount {
            Label("\(visits) gym \(visits == 1 ? "visit" : "visits")", systemImage: "checkmark.circle.fill")
        }
    }
}

private struct CommunitySharedBadgeGrid: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let memberID: UUID
    let viewer: SignedInAccount
    @State private var badges: [ClientAchievementBadge]?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let badges {
                    if badges.isEmpty {
                        Text("No shared earned badges are available.").padding(FWBLayout.pagePadding)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 12) {
                        ForEach(badges) { badge in
                            VStack(spacing: 8) {
                                Image(systemName: badge.icon)
                                    .font(.title2)
                                    .foregroundStyle(Color.fwbLime)
                                    .accessibilityHidden(true)
                                Text(badge.title).font(.subheadline.weight(.semibold))
                                    .multilineTextAlignment(.center)
                            }
                            .accessibilityElement(children: .combine)
                            .frame(maxWidth: .infinity, minHeight: 84)
                        }
                    }.padding(FWBLayout.pagePadding)
                } else {
                    ProgressView("Checking shared badges…").padding(FWBLayout.pagePadding)
                }
            }
            .task(id: scenePhase) {
                badges = nil
                guard scenePhase == .active else { return }
                let result = await CommunityAchievement.loadShared(for: memberID, viewer: viewer)
                guard !Task.isCancelled else { return }
                badges = result?.sharedBadges ?? []
            }
            .background(Color.fwbBackground.ignoresSafeArea())
            .foregroundStyle(Color.fwbInk)
            .fwbInlinePageTitle(Text("Shared earned badges"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

enum SharedSquadBadgeCatalog {
    static func match<Entry>(ids: [String], catalog: [Entry], id: KeyPath<Entry, String>) -> [Entry] {
        let allowed = Set(ids)
        return catalog.filter { allowed.contains($0[keyPath: id]) }
    }
}

private struct CommunityCircleProfileAction: View {
    let memberID: UUID
    let memberName: String
    let viewer: SignedInAccount
    @State private var connection: CommunityConnection?
    @State private var hasProfile = false
    @State private var isLoaded = false
    @State private var isBusy = false
    @State private var showingChallenge = false
    @State private var message: String?
    @State private var canCancelRequest = false
    @State private var removalRequest: CommunityConnection?

    private var client: SupabaseClient { AppConfiguration.supabase }
    private var isInCircles: Bool { connection?.status == "accepted" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isInCircles {
                Label("In your Squad", systemImage: "checkmark.circle.fill")
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbHeading)
                Button("Send a Challenge", systemImage: "flag.checkered") { showingChallenge = true }
                    .buttonStyle(FWBSecondaryButtonStyle())
                if let connection {
                    Menu {
                        Button("Remove from Squad", role: .destructive) { removalRequest = connection }
                    } label: {
                        Label("Manage Squad connection", systemImage: "ellipsis.circle")
                            .frame(minHeight: 44)
                    }
                    .disabled(isBusy)
                }
            } else if let connection, connection.isOutgoingPending(for: viewer.id) {
                Label("Squad request sent", systemImage: "clock")
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbMuted)
                if canCancelRequest {
                    Button("Cancel request", systemImage: "xmark.circle") { Task { await cancel(connection) } }
                        .buttonStyle(FWBSecondaryButtonStyle())
                        .disabled(isBusy)
                }
            } else if let connection, connection.status == "pending" {
                Button("Approve Squad Request", systemImage: "person.badge.plus") {
                    Task { await approve(connection) }
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(isBusy)
            } else if hasProfile {
                Button {
                    Task { await request() }
                } label: {
                    Label("Add to Squad", systemImage: "person.badge.plus")
                        .font(FWBFont.footnote.weight(.semibold))
                        .foregroundStyle(Color.fwbLime)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Color.fwbSurfaceSoft, in: Capsule())
                        .overlay { Capsule().strokeBorder(Color.fwbLine) }
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
            } else if isLoaded {
                NavigationLink("Join Community to add members to your Squad") {
                    CommunitySettingsView(account: viewer)
                }
            }
            if let message {
                Text(message).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            }
        }
        .accessibilityIdentifier("community.profile.circles")
        .task(id: memberID) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .fwbSquadRelationshipChanged)) { update in
            guard update.object as? UUID == viewer.id, update.userInfo?["member"] as? UUID == memberID else { return }
            Task { await load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbCommunitySettingsChanged)) { _ in
            Task { await load() }
        }
        .alert("Remove from Squad?", isPresented: Binding(
            get: { removalRequest != nil },
            set: { if !$0 { removalRequest = nil } }
        ), presenting: removalRequest) { confirmed in
            Button("Remove from Squad", role: .destructive) { Task { await removeAccepted(confirmed) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("You’ll disconnect from \(memberName) and stop seeing each other’s Squad-only progress.")
        }
        .sheet(isPresented: $showingChallenge) {
            CommunityCircleChallengeComposer(recipientName: memberName, owner: viewer.id) { proposal in
                await sendChallenge(proposal)
            }
        }
    }

    private func load() async {
        guard isAuthorized(viewer) else { return }
        do {
            let profile: CommunityPeer? = try await client.from("client_community_profiles")
                .select("user_id,display_name,avatar_id")
                .eq("user_id", value: viewer.id.uuidString.lowercased()).maybeSingle().execute().value
            async let capability = SquadRequestCancellation.available(owner: viewer.id)
            let match = try await findConnection(viewer)
            let canCancel = await capability
            guard isAuthorized(viewer), !Task.isCancelled else { return }
            hasProfile = profile != nil
            connection = match
            canCancelRequest = canCancel
            isLoaded = true
        } catch {
            if isAuthorized(viewer), !Task.isCancelled { message = "Couldn’t load your Squad." }
        }
    }

    private func isAuthorized(_ account: SignedInAccount) -> Bool {
        !account.isCoach && client.auth.currentUser?.id == account.id
    }

    private func findConnection(_ account: SignedInAccount) async throws -> CommunityConnection? {
        let members = [account.id, memberID].map { $0.uuidString.lowercased() }.sorted()
        return try await client.from("client_community_connections")
            .select("id,user_a,user_b,requested_by,status")
            .eq("user_a", value: members[0]).eq("user_b", value: members[1]).maybeSingle().execute().value
    }

    private func request() async {
        guard isAuthorized(viewer), hasProfile, connection == nil, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        message = nil
        do {
            let id = try await requestCommunitySquadMember(memberID, as: viewer.id)
            let updated = try await findConnection(viewer)
            if isAuthorized(viewer) {
                connection = updated
                if updated?.id == id { announceSquadRelationshipChange(owner: viewer.id, member: memberID) }
            }
        } catch {
            guard isAuthorized(viewer) else { return }
            message = (error as? PostgrestError)?.code == "PGRST202"
                ? "Squad requests aren’t available right now."
                : "Couldn’t send the Squad request."
        }
    }

    private func cancel(_ pending: CommunityConnection) async {
        guard isAuthorized(viewer), !isBusy, canCancelRequest,
              connection?.id == pending.id, pending.isOutgoingPending(for: viewer.id) else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let canceled = try await SquadRequestCancellation.cancel(pending.id, owner: viewer.id)
            guard isAuthorized(viewer) else { return }
            if canceled { connection = nil }
            else { connection = try await findConnection(viewer) }
            message = canceled ? "Request canceled." : "The request is no longer pending."
            announceSquadRelationshipChange(owner: viewer.id, member: memberID)
        } catch {
            if isAuthorized(viewer) { message = "Couldn’t cancel the request. Try again." }
        }
    }

    private func removeAccepted(_ confirmed: CommunityConnection) async {
        guard isAuthorized(viewer), !isBusy, connection?.id == confirmed.id,
              confirmed.isAccepted(for: viewer.id) else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let removed = try await removeAcceptedSquadMember(confirmed.id, member: memberID, owner: viewer.id)
            guard isAuthorized(viewer) else { return }
            if removed { connection = nil }
            else { connection = try await findConnection(viewer) }
            message = removed ? "Removed from Squad." : "This Squad connection has changed."
            announceSquadRelationshipChange(owner: viewer.id, member: memberID)
        } catch {
            if isAuthorized(viewer) { message = "Couldn’t remove this member. Try again." }
        }
    }

    private func approve(_ pending: CommunityConnection) async {
        guard isAuthorized(viewer), pending.requestedBy != viewer.id, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        message = nil
        do {
            try await client.rpc("community_accept_connection", params: [
                "p_connection_id": pending.id.uuidString.lowercased()
            ]).execute()
            let updated = try await findConnection(viewer)
            if isAuthorized(viewer) { connection = updated }
        } catch {
            if isAuthorized(viewer) { message = "Couldn’t approve the Squad request." }
        }
    }

    private func sendChallenge(_ proposal: SquadChallengeProposal) async -> Bool {
        guard isAuthorized(viewer), let connection, connection.isAccepted(for: viewer.id) else { return false }
        do {
            try await sendCommunityChallenge(proposal, connection: connection.id, owner: viewer.id)
            guard isAuthorized(viewer) else { return false }
            message = "Challenge sent."
            announceSquadRelationshipChange(owner: viewer.id, member: memberID)
            return true
        } catch {
            return false
        }
    }
}

struct SquadWeeklyChallengeGoal: Equatable {
    enum Metric: String {
        case workouts
        case gymCheckIns = "gym_visits"
    }

    let metric: Metric
    let target: Int

    // The existing server contract supports only workout and gym check-in counts for Squad.
    static let suggestions: [Self] = [
        .init(metric: .workouts, target: 1), .init(metric: .workouts, target: 2),
        .init(metric: .gymCheckIns, target: 1), .init(metric: .gymCheckIns, target: 2)
    ]

    static func draw(excluding previous: Self?, from catalog: [Self] = suggestions) -> Self? {
        let alternatives = catalog.filter { $0 != previous }
        return (alternatives.isEmpty ? catalog : alternatives).randomElement()
    }

    var title: String {
        switch metric {
        case .workouts: return target == 1 ? "Log 1 workout each" : "Log \(target) workouts each"
        case .gymCheckIns: return target == 1 ? "Log 1 gym check-in each" : "Log \(target) gym check-ins each"
        }
    }
}

enum SquadChallengePeriod: String, Equatable {
    case daily = "Daily", weekly = "Weekly"

    var duration: String { self == .daily ? "24 hours" : "7 days" }
}

struct SquadChallengeProposal: Equatable {
    let period: SquadChallengePeriod
    let goal: SquadWeeklyChallengeGoal
    let requestID: UUID

    static func draw(_ period: SquadChallengePeriod, excluding previous: Self?) -> Self? {
        let eligible = SquadWeeklyChallengeGoal.suggestions.filter { period == .weekly || $0.target == 1 }
        guard let goal = SquadWeeklyChallengeGoal.draw(excluding: previous?.period == period ? previous?.goal : nil, from: eligible)
        else { return nil }
        return .init(period: period, goal: goal, requestID: UUID())
    }
}

@MainActor
private struct SquadDailyChallengeRepository {
    func available(owner: UUID) async -> Bool {
        do {
            let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: owner)
            let enabled: Bool = try await transport.rpc("community_squad_daily_challenge_capability").execute().value
            return enabled && !Task.isCancelled && AppConfiguration.supabase.auth.currentUser?.id == owner
        } catch { return false }
    }

    func create(_ proposal: SquadChallengeProposal, connection: UUID, owner: UUID) async throws {
        struct Parameters: Encodable {
            let p_connection_id: UUID
            let p_metric: String
            let p_request_id: UUID
        }
        guard proposal.period == .daily, proposal.goal.target == 1, await available(owner: owner) else {
            throw CancellationError()
        }
        let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: owner)
        let _: UUID = try await transport.rpc("community_create_squad_daily_challenge", params:
            Parameters(p_connection_id: connection, p_metric: proposal.goal.metric.rawValue, p_request_id: proposal.requestID)
        ).execute().value
    }

    func summary(owner: UUID) async throws -> [CommunityChallenge] {
        let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: owner)
        let rows: [CommunityChallenge] = try await transport.rpc("community_squad_daily_challenge_summary").execute().value
        return rows.filter { $0.targetCount == 1 && ["workouts", "gym_visits"].contains($0.metric) }
    }

    func respond(_ challenge: UUID, accept: Bool, owner: UUID) async throws -> Bool {
        guard await available(owner: owner) else { throw CancellationError() }
        let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: owner)
        let function = accept ? "community_accept_squad_daily_challenge" : "community_cancel_squad_daily_challenge"
        return try await transport.rpc(function, params: ["p_challenge_id": challenge]).execute().value
    }
}

@MainActor
private func sendCommunityChallenge(_ proposal: SquadChallengeProposal, connection: UUID, owner: UUID) async throws {
    if proposal.period == .daily {
        try await SquadDailyChallengeRepository().create(proposal, connection: connection, owner: owner)
    } else {
        let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: owner)
        _ = try await transport.rpc("community_create_challenge", params: CommunityChallengeCreate(
            connectionID: connection, metric: proposal.goal.metric.rawValue, targetCount: proposal.goal.target
        )).execute()
    }
}

private struct CommunityCircleChallengeComposer: View {
    @Environment(\.dismiss) private var dismiss
    @State private var proposal: SquadChallengeProposal?
    @State private var dailyAvailable = false
    @State private var isSending = false
    @State private var message: String?
    let recipientName: String?
    let owner: UUID
    let submit: (SquadChallengeProposal) async -> Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("Challenge type") {
                    if dailyAvailable {
                        Button("Draw a random daily challenge", systemImage: "calendar.day.timeline.left") { draw(.daily) }
                            .disabled(isSending)
                    } else {
                        Text("Daily Squad challenges are currently unavailable.")
                            .font(.footnote)
                            .foregroundStyle(Color.fwbMuted)
                    }
                    Button("Draw a random weekly challenge", systemImage: "shuffle") { draw(.weekly) }
                        .disabled(isSending)
                }
                if let proposal {
                    Section("Preview") {
                        Label("\(proposal.period.rawValue): \(proposal.goal.title)", systemImage: "flag.checkered")
                            .font(.headline)
                        if let recipientName { Text("To: \(recipientName)") }
                        Text("You’ll each have \(proposal.period.duration) after your Squad member accepts. Only the two of you can see your counts.")
                            .font(.footnote)
                    }
                }
                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(Color.fwbRed)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fwbCanvas.ignoresSafeArea())
            .fwbInlinePageTitle(Text("Send a Challenge"))
            .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
            .interactiveDismissDisabled(isSending)
            .task(id: owner) {
                let available = await SquadDailyChallengeRepository().available(owner: owner)
                if !Task.isCancelled { dailyAvailable = available }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(isSending)
                }
                if let proposal {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(isSending ? "Sending…" : "Send") { Task { await send(proposal) } }
                            .disabled(isSending)
                            .accessibilityLabel("Send \(proposal.period.rawValue.lowercased()) challenge")
                    }
                }
            }
        }
    }

    private func draw(_ period: SquadChallengePeriod) {
        guard !isSending, period == .weekly || dailyAvailable else { return }
        proposal = SquadChallengeProposal.draw(period, excluding: proposal)
        message = proposal == nil ? "No \(period.rawValue.lowercased()) challenges are available right now." : nil
    }

    private func send(_ reviewed: SquadChallengeProposal) async {
        guard !isSending, reviewed == proposal, reviewed.period == .weekly || dailyAvailable else { return }
        isSending = true
        message = nil
        defer { isSending = false }
        if await submit(reviewed) {
            dismiss()
        } else {
            // Retry the same reviewed Daily proposal with the same nonce, never a hidden draw/send.
            message = "Couldn’t confirm sending. Check that your Squad connection is active and you don’t already have a challenge of this type."
        }
    }
}

private struct CommunityProfile: Decodable {
    let userID: UUID
    let displayName: String
    let avatarID: String

    enum CodingKeys: String, CodingKey {
        case userID = "user_id", displayName = "display_name", avatarID = "avatar_id"
    }
}

private struct CommunityPeer: Decodable, Equatable {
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

private struct CommunityWorkoutExerciseSummary: Decodable {
    let name: String
    let sets: Int
}

private struct CommunityWorkoutSummary: Decodable {
    var eventID: String? = nil
    let title: String?
    let minutes: Int?
    let sets: Int?
    let volumeLb: Double?
    var exercises: [CommunityWorkoutExerciseSummary]? = nil

    enum CodingKeys: String, CodingKey {
        case eventID = "event_id"
        case title, minutes, sets, exercises
        case volumeLb = "volume_lb"
    }
}

private struct CommunityWallWorkoutSummaryRequest: Encodable {
    let eventIDs: [String]

    enum CodingKeys: String, CodingKey {
        case eventIDs = "p_event_ids"
    }
}

enum FeedSquadAuthorIdentity {
    static func memberID(eventID: String, eventType: String?, occurredAt: Date?, now: Date = .now) -> UUID? {
        guard let occurredAt, occurredAt <= now, now.timeIntervalSince(occurredAt) <= 72 * 60 * 60 else { return nil }
        let parts = eventID.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[2].isEmpty else { return nil }
        switch (eventType, parts[0]) {
        case ("workout", "workout"), ("gym_visit", "gym"), ("daily_challenge", "daily"):
            return UUID(uuidString: String(parts[1]))
        case ("weekly_challenge", "weekly"):
            guard UUID(uuidString: String(parts[1])) != nil else { return nil }
            return UUID(uuidString: String(parts[2]))
        default: return nil
        }
    }
}

private enum FeedSquadAction: Equatable {
    case available, sending, submitted, failed, canceling
    case pending(UUID)
}

@MainActor
private func requestCommunitySquadMember(_ member: UUID, as owner: UUID) async throws -> UUID {
    let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: owner)
    return try await transport.rpc("community_request_circle", params: ["p_member_id": member]).execute().value
}

@MainActor
private enum SquadRequestCancellation {
    static func available(owner: UUID) async -> Bool {
        do {
            let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: owner)
            let enabled: Bool = try await transport.rpc("community_cancel_squad_request_capability").execute().value
            return enabled && !Task.isCancelled && AppConfiguration.supabase.auth.currentUser?.id == owner
        } catch { return false }
    }

    static func cancel(_ id: UUID, owner: UUID) async throws -> Bool {
        let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: owner)
        return try await transport.rpc("community_cancel_outgoing_squad_request",
                                       params: ["p_connection_id": id]).execute().value
    }
}

@MainActor
private func removeAcceptedSquadMember(_ connectionID: UUID, member: UUID, owner: UUID) async throws -> Bool {
    let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: owner)
    let live: CommunityConnection? = try await transport.from("client_community_connections")
        .select("id,user_a,user_b,requested_by,status")
        .eq("id", value: connectionID).maybeSingle().execute().value
    // Accepted is terminal until deletion; a re-added pair has a new UUID.
    guard let live, live.isAccepted(for: owner), live.peer(for: owner) == member else { return false }
    return try await transport.rpc("community_remove_connection",
                                   params: ["p_connection_id": connectionID]).execute().value
}

func announceSquadRelationshipChange(owner: UUID, member: UUID) {
    NotificationCenter.default.post(name: .fwbSquadRelationshipChanged, object: owner, userInfo: ["member": member])
}

private struct CommunityWallEvent: Decodable, Identifiable {
    let eventID: String
    let eventType: String?
    let nickname: String
    let avatarID: String
    let headline: String
    let occurredAt: String
    let propsCount: Int
    let gaveProps: Bool
    let canGiveProps: Bool
    let isOwn: Bool
    var workoutSummary: CommunityWorkoutSummary? = nil

    var id: String { eventID }

    var moderationTarget: CommunityModerationTarget {
        CommunityModerationTarget(kind: .post, contentID: eventID, memberID: avatarOwnerID, memberName: nickname)
    }

    var displayHeadline: String {
        guard let title = workoutSummary?.title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else { return headline }
        return title
    }

    var workoutAuthorID: UUID? {
        eventType == "workout" ? avatarOwnerID : nil
    }

    var avatarOwnerID: UUID? {
        let parts = eventID.split(separator: ":", maxSplits: 2)
        guard parts.count == 3 else { return nil }
        switch parts[0] {
        case "workout", "gym", "daily": return UUID(uuidString: String(parts[1]))
        case "weekly": return UUID(uuidString: String(parts[2]))
        default: return nil
        }
    }

    var squadRequestAuthorID: UUID? {
        guard !isOwn else { return nil }
        return FeedSquadAuthorIdentity.memberID(eventID: eventID, eventType: eventType, occurredAt: occurredDate)
    }

    var occurredDate: Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: occurredAt) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: occurredAt)
    }

    enum CodingKeys: String, CodingKey {
        case nickname, headline
        case eventID = "event_id", eventType = "event_type", avatarID = "avatar_id", occurredAt = "occurred_at"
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

    var localizedEnd: Date? {
        guard let endsAt else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = parser.date(from: endsAt) { return date }
        parser.formatOptions = [.withInternetDateTime]
        return parser.date(from: endsAt)
    }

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

struct CommunityConnection: Decodable, Identifiable {
    let id: UUID
    let userA: UUID
    let userB: UUID
    let requestedBy: UUID
    let status: String

    enum CodingKeys: String, CodingKey {
        case id, userA = "user_a", userB = "user_b", requestedBy = "requested_by", status
    }

    func peer(for id: UUID) -> UUID { userA == id ? userB : userA }

    func isAccepted(for owner: UUID) -> Bool {
        status == "accepted" && (userA == owner || userB == owner)
    }

    func isOutgoingPending(for owner: UUID) -> Bool {
        Self.isOutgoingPending(status: status, requestedBy: requestedBy, participants: [userA, userB], owner: owner)
    }

    func isIncomingPending(for owner: UUID) -> Bool {
        status == "pending" && (userA == owner || userB == owner) && requestedBy == peer(for: owner)
    }

    static func isOutgoingPending(status: String, requestedBy: UUID, participants: Set<UUID>, owner: UUID) -> Bool {
        status == "pending" && requestedBy == owner && participants.contains(owner)
    }
}

private struct CommunitySquadFitnessGoal: Decodable {
    let userID: UUID
    let goal: String

    enum CodingKeys: String, CodingKey {
        case userID = "user_id", goal
    }

    @MainActor
    static func load(for viewer: SignedInAccount) async -> [UUID: ClientFitnessGoals.Goal] {
        guard !viewer.isCoach else { return [:] }
        do {
            let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: viewer.id)
            let rows: [Self] = try await transport.rpc("community_squad_fitness_goals").execute().value
            guard !Task.isCancelled, AppConfiguration.supabase.auth.currentSession?.user.id == viewer.id else { return [:] }
            let goals = rows.compactMap { row in
                ClientFitnessGoals.Goal(rawValue: row.goal).map { (row.userID, $0) }
            }
            return Dictionary(goals, uniquingKeysWith: { first, _ in first })
        } catch {
            return [:]
        }
    }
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

    var sharedBadges: [ClientAchievementBadge] {
        guard let badgeIDs, !badgeIDs.isEmpty else { return [] }
        let definitions = ClientAchievementEngine.evaluate(records: [], today: AchievementDisplay.today).badges
        return SharedSquadBadgeCatalog.match(ids: badgeIDs, catalog: definitions, id: \.id)
    }

    @MainActor
    static func loadShared(for memberID: UUID, viewer: SignedInAccount) async -> Self? {
        guard memberID != viewer.id, !viewer.isCoach else { return nil }
        do {
            let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: viewer.id)
            // Accepted status and individual category disclosure are enforced by this existing RPC.
            let rows: [Self] = try await transport.rpc("community_shared_progress").execute().value
            guard !Task.isCancelled, AppConfiguration.supabase.auth.currentSession?.user.id == viewer.id else { return nil }
            return rows.first { $0.userID == memberID }
        } catch {
            return nil
        }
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

private struct CommunityAvatarPhoto: Decodable {
    let userID: UUID
    let path: String

    enum CodingKeys: String, CodingKey {
        case userID = "user_id", path = "avatar_photo_path"
    }
}

private struct CommunityAvatarProfileSave: Encodable {
    let nickname: String
    let avatarID: String
    let photoPath: String?

    enum CodingKeys: String, CodingKey {
        case nickname = "p_display_name", avatarID = "p_avatar_id", photoPath = "p_avatar_photo_path"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(nickname, forKey: .nickname)
        try container.encode(avatarID, forKey: .avatarID)
        try container.encode(photoPath, forKey: .photoPath)
    }
}

private enum CommunityAvatarSaveError: Error {
    case missingAccountPhoto, unconfirmedSave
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
    @Published private var feedRelationshipsKnown = false
    @Published private(set) var canCancelSquadRequests = false
    private var feedRelationshipRead = UUID()
    @Published private var feedSquadRequests: [UUID: FeedSquadAction] = [:]
    @Published private(set) var peers: [UUID: CommunityPeer] = [:]
    @Published private(set) var achievements: [UUID: CommunityAchievement] = [:]
    @Published private(set) var squadFitnessGoals: [UUID: ClientFitnessGoals.Goal] = [:]
    @Published private(set) var props: [UUID: CommunityPropsSummary] = [:]
    @Published private(set) var publicProgress: [CommunityPublicProgress] = []
    @Published private(set) var wallEvents: [CommunityWallEvent] = []
    private var locallyBlockedMembers: Set<UUID> = []
    @Published private(set) var wallMessage = ""
    @Published private(set) var wallBusy = false
    @Published private(set) var avatarPhotoPaths: [UUID: String] = [:]
    @Published private(set) var avatarPhotosAvailable = false
    @Published private(set) var challenges: [CommunityChallenge] = []
    @Published private(set) var dailySquadChallenges: [CommunityChallenge] = []
    @Published private(set) var dailySquadChallengesAvailable = false
    @Published private(set) var dailySquadMessage: String?
    @Published private(set) var dailyChallenge: CommunityDailyChallenge?
    @Published private(set) var dailyWins: [CommunityDailyWin] = []
    @Published private(set) var dailyMessage = ""
    @Published private(set) var message = ""
    @Published private(set) var busy = false

    private let account: SignedInAccount
    private let client: SupabaseClient
    private var usesLegacyAvatarBackend = false
    private var squadRequestRead = UUID()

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
            guard authorized, !Task.isCancelled else { return }
            let cutoff = Date().addingTimeInterval(-3 * 24 * 60 * 60)
            let visibleRows = rows.filter { ($0.occurredDate ?? .distantPast) >= cutoff }
            let summaries = (try? await loadWallWorkoutSummaries(for: visibleRows)) ?? [:]
            guard authorized, !Task.isCancelled else { return }
            wallEvents = visibleRows.filter { event in
                event.avatarOwnerID.map { !locallyBlockedMembers.contains($0) } ?? true
            }.map { event in
                var updated = event
                updated.workoutSummary = summaries[event.id]
                return updated
            }
            wallMessage = ""
            await loadAvatarPhotos(for: Set(wallEvents.compactMap(\.avatarOwnerID)).union([account.id]))
        } catch {
            if authorized, !Task.isCancelled {
                wallEvents = []
                wallMessage = "Couldn’t load the Feed. Open Social again to retry."
            }
        }
    }

    private func loadWallWorkoutSummaries(for events: [CommunityWallEvent]) async throws -> [String: CommunityWorkoutSummary] {
        let workoutIDs = events.filter { $0.eventType == "workout" }.map(\.id)
        guard !workoutIDs.isEmpty else { return [:] }
        let request = CommunityWallWorkoutSummaryRequest(eventIDs: workoutIDs)
        let summaries: [CommunityWorkoutSummary] = try await client.rpc(
            "community_wall_workout_summaries", params: request
        ).execute().value

        let requestedIDs = Set(workoutIDs)
        let entries = summaries.compactMap { summary -> (String, CommunityWorkoutSummary)? in
            guard let eventID = summary.eventID, requestedIDs.contains(eventID) else { return nil }
            return (eventID, summary)
        }
        return Dictionary(entries, uniquingKeysWith: { first, _ in first })
    }

    func loadHomePreview() async {
        guard authorized else { return }
        await loadWall()
    }

    func applyBlockChange(_ change: CommunityBlockChange) {
        guard authorized, change.ownerID == account.id else { return }
        if change.isBlocked {
            locallyBlockedMembers.insert(change.memberID)
            wallEvents.removeAll { $0.avatarOwnerID == change.memberID }
            connections.removeAll { $0.peer(for: account.id) == change.memberID }
            squadFitnessGoals.removeValue(forKey: change.memberID)
            feedSquadRequests.removeValue(forKey: change.memberID)
        } else {
            locallyBlockedMembers.remove(change.memberID)
        }
    }

    func loadProfileSharedActivity() async -> ClientProfileSharedActivity {
        guard authorized,
              let events: [CommunityWallEvent] = try? await client.rpc("community_wall_feed").execute().value,
              authorized, !Task.isCancelled else { return .init() }
        return events.reduce(into: ClientProfileSharedActivity()) { result, event in
            guard let key = ClientProfileSharedActivityKey.resolve(eventID: event.id,
                eventType: event.eventType, isOwn: event.isOwn, accountID: account.id) else { return }
            let post = ClientProfileSharedPost(
                thread: .init(id: event.id, authorName: event.nickname, headline: event.headline),
                propsCount: event.propsCount,
                allowsComments: ClientProfileSharedActivityKey.isCommentable(occurredAt: event.occurredDate)
            )
            switch key {
            case .workout(let sessionID): result.workouts[sessionID] = post
            case .gymCheckIn(let day): result.gymCheckIns[day] = post
            }
        }
    }

    private func avatarPhotos(for userIDs: Set<UUID>) async throws -> [CommunityAvatarPhoto] {
        try await client.rpc(
            "community_avatar_paths",
            params: ["p_user_ids": userIDs.map { $0.uuidString.lowercased() }.sorted()]
        ).execute().value
    }

    private func loadAvatarPhotos(for userIDs: Set<UUID>) async {
        do {
            let photos = try await avatarPhotos(for: userIDs)
            guard authorized else { return }
            avatarPhotoPaths = Dictionary(photos.map { ($0.userID, $0.path) }, uniquingKeysWith: { first, _ in first })
            avatarPhotosAvailable = true
            usesLegacyAvatarBackend = false
        } catch {
            guard authorized else { return }
            avatarPhotoPaths = [:]
            avatarPhotosAvailable = false
            usesLegacyAvatarBackend = (error as? PostgrestError)?.code == "PGRST202"
        }
    }

    func loadSquadRequests() async {
        guard authorized else { return }
        let id = account.id.uuidString.lowercased()
        let read = UUID()
        squadRequestRead = read
        do {
            let rows: [CommunityConnection] = try await client.from("client_community_connections")
                .select("id,user_a,user_b,requested_by,status")
                .or("user_a.eq.\(id),user_b.eq.\(id)")
                .eq("status", value: "pending").neq("requested_by", value: id).execute().value
            let incoming = rows.filter { $0.isIncomingPending(for: account.id) }
            let people = incoming.isEmpty ? [] : (try? await connectionPeerProfiles()) ?? []
            guard authorized, !Task.isCancelled, squadRequestRead == read else { return }
            let next = incoming.filter { !locallyBlockedMembers.contains($0.peer(for: account.id)) }
            if connections.map(\.id) != next.map(\.id) { connections = next }
            let nextPeers = Dictionary(people.map { ($0.userID, $0) }, uniquingKeysWith: { first, _ in first })
            if peers != nextPeers { peers = nextPeers }
            if !message.isEmpty { message = "" }
        } catch {
            guard authorized, !Task.isCancelled, squadRequestRead == read else { return }
            message = "Squad requests couldn’t load. Pull to refresh."
        }
    }

    private func connectionPeerProfiles() async throws -> [CommunityPeer] {
        do {
            return try await client.rpc("community_connection_peer_profiles").execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            return try await client.from("client_community_profiles")
                .select("user_id,display_name,avatar_id").execute().value
        }
    }

    func confirmedOwnProfilePresence() async -> Bool? {
        guard authorized else { return nil }
        do {
            let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: account.id)
            let ownProfile: CommunityProfile? = try await transport.from("client_community_profiles")
                .select("user_id,display_name,avatar_id")
                .eq("user_id", value: account.id.uuidString.lowercased())
                .maybeSingle().execute().value
            guard authorized, !Task.isCancelled else { return nil }
            return ownProfile != nil
        } catch {
            return nil
        }
    }

    func feedSquadAction(for member: UUID) -> FeedSquadAction? {
        guard authorized, client.auth.currentUser?.isAnonymous == false, profile != nil,
              member != account.id else { return nil }
        guard feedRelationshipsKnown else {
            // No Add affordance during a reload. Keep existing immediate request feedback visible.
            let local = feedSquadRequests[member]
            return local == .sending || local == .submitted || local == .canceling ? local : nil
        }
        // A full participant-only read excludes any existing relationship, irrespective of status.
        if let relationship = connections.first(where: { $0.peer(for: account.id) == member }) {
            guard relationship.isOutgoingPending(for: account.id) else { return nil }
            if feedSquadRequests[member] == .canceling { return .canceling }
            if canCancelSquadRequests { return .pending(relationship.id) }
            return feedSquadRequests[member] == .submitted ? .submitted : nil
        }
        return feedSquadRequests[member] ?? .available
    }

    func requestSquadFromFeed(_ member: UUID, eventID: String) async {
        guard let action = feedSquadAction(for: member), action == .available || action == .failed,
              wallEvents.contains(where: { $0.id == eventID && $0.squadRequestAuthorID == member }) else { return }
        feedSquadRequests[member] = .sending
        do {
            let id = try await requestCommunitySquadMember(member, as: account.id)
            guard authorized else { return }
            // The idempotent RPC may return an existing incoming/accepted pair. Only
            // a verified row may produce the outgoing-pending cancel action.
            feedSquadRequests[member] = .submitted
            let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: account.id)
            let result: CommunityConnection? = try? await transport.from("client_community_connections")
                .select("id,user_a,user_b,requested_by,status")
                .eq("id", value: id).maybeSingle().execute().value
            guard authorized else { return }
            if let result, result.peer(for: account.id) == member, result.userA == account.id || result.userB == account.id {
                connections.removeAll { $0.id == result.id }
                connections.append(result)
            }
            announceSquadRelationshipChange(owner: account.id, member: member)
        } catch {
            guard authorized else { return }
            feedSquadRequests[member] = .failed
        }
    }

    func isCancelingSquadRequest(to member: UUID) -> Bool {
        feedSquadRequests[member] == .canceling
    }

    func cancelOutgoingSquadRequest(connectionID: UUID, member: UUID) async {
        guard authorized, feedRelationshipsKnown, canCancelSquadRequests,
              feedSquadRequests[member] != .canceling,
              connections.contains(where: {
                  $0.id == connectionID && $0.peer(for: account.id) == member && $0.isOutgoingPending(for: account.id)
              }) else { return }
        feedSquadRequests[member] = .canceling
        do {
            let canceled = try await SquadRequestCancellation.cancel(connectionID, owner: account.id)
            guard authorized else { return }
            if canceled { connections.removeAll { $0.id == connectionID } }
            else { feedRelationshipsKnown = false }
            feedSquadRequests[member] = nil
            message = canceled ? "Request canceled." : "The request is no longer pending."
            announceSquadRelationshipChange(owner: account.id, member: member)
        } catch {
            guard authorized else { return }
            feedSquadRequests[member] = .submitted
            message = "Couldn’t cancel the request. Try again."
        }
    }

    func load() async {
        let relationshipRead = UUID()
        feedRelationshipRead = relationshipRead
        feedRelationshipsKnown = false
        canCancelSquadRequests = false
        dailySquadChallengesAvailable = false
        dailySquadChallenges = []
        squadFitnessGoals = [:]
        guard authorized else {
            message = "Your Squad is available only when you sign in as this client."
            return
        }
        let id = account.id.uuidString.lowercased()
        do {
            let publicRows: [CommunityPublicProgress] = try await client.rpc("community_public_progress").execute().value
            await loadDailyWins()
            await loadWall()
            async let loadedProfile: CommunityProfile? = client.from("client_community_profiles")
                .select("user_id,display_name,avatar_id").eq("user_id", value: id).maybeSingle().execute().value
            async let loadedPreferences: CommunityPreferences? = client.from("client_community_preferences")
                .select("user_id,badges_opt_in,xp_opt_in,workout_count_opt_in,gym_visits_opt_in,public_progress_opt_in,daily_challenge_opt_in,wall_activity_opt_in,weekly_challenge_opt_in")
                .eq("user_id", value: id).maybeSingle().execute().value
            let (nextProfile, nextPreferences) = try await (loadedProfile, loadedPreferences)
            guard authorized, !Task.isCancelled, feedRelationshipRead == relationshipRead else { return }
            profile = nextProfile
            preferences = nextPreferences
            publicProgress = publicRows
            if nextProfile == nil {
                connections = []; peers = [:]; achievements = [:]; props = [:]; challenges = []; dailyChallenge = nil
                message = "Join Community to exchange invitations."
                return
            }
            async let cancelCapability = SquadRequestCancellation.available(owner: account.id)
            let rows: [CommunityConnection] = try await client.from("client_community_connections")
                .select("id,user_a,user_b,requested_by,status")
                .or("user_a.eq.\(id),user_b.eq.\(id)").execute().value
            let canCancel = await cancelCapability
            guard authorized, !Task.isCancelled, feedRelationshipRead == relationshipRead else { return }
            connections = rows.filter { !locallyBlockedMembers.contains($0.peer(for: account.id)) }
            canCancelSquadRequests = canCancel
            feedRelationshipsKnown = true
            async let sharedFitnessGoals = CommunitySquadFitnessGoal.load(for: account)
            let peerRows = try await connectionPeerProfiles()
            let shared: [CommunityAchievement] = try await client.rpc("community_shared_progress").execute().value
            let propRows: [CommunityPropsSummary] = try await client.rpc("community_props_summary").execute().value
            let challengeRows: [CommunityChallenge] = try await client.rpc("community_challenge_summary").execute().value
            let dailyRepository = SquadDailyChallengeRepository()
            let dailyEnabled = await dailyRepository.available(owner: account.id)
            let dailyRows = dailyEnabled ? (try? await dailyRepository.summary(owner: account.id)) : nil
            let goals = await sharedFitnessGoals
            guard authorized, !Task.isCancelled, feedRelationshipRead == relationshipRead else { return }
            peers = Dictionary(uniqueKeysWithValues: peerRows.map { ($0.userID, $0) })
            achievements = Dictionary(uniqueKeysWithValues: shared.map { ($0.userID, $0) })
            squadFitnessGoals = goals.filter { !locallyBlockedMembers.contains($0.key) }
            props = Dictionary(uniqueKeysWithValues: propRows.map { ($0.userID, $0) })
            challenges = challengeRows
            dailySquadChallengesAvailable = dailyRows != nil
            dailySquadChallenges = dailyRows ?? []
            message = "Feed posts follow your sharing choices. You can add someone to your Squad from their Feed post or profile."
        } catch {
            guard authorized else { return }
            message = "Community could not load. Please try again."
        }
    }

    @discardableResult
    private func mutate(requestsOnly: Bool = false, _ work: () async throws -> Void) async -> Bool {
        guard authorized, !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            try await work()
            guard authorized else { return false }
            if requestsOnly { await loadSquadRequests() } else { await load() }
            return true
        } catch {
            if authorized {
                let detail = error.localizedDescription
                message = detail.contains("A connection or invitation already exists") ? "An invitation already exists."
                    : detail.contains("An active challenge already exists") ? "A challenge for this goal is already active."
                    : "Could not save. Please try again."
            }
            return false
        }
    }

    func saveProfile(name: String, avatarID: String, useProfilePhoto: Bool) async -> Bool {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...40).contains(cleaned.count), CommunityAvatar.isValidID(avatarID) else {
            message = "Use a nickname between 2 and 40 characters and choose an avatar."
            return false
        }
        if usesLegacyAvatarBackend && !useProfilePhoto {
            return await mutate {
                if profile == nil {
                    try await client.from("client_community_profiles")
                        .insert(CommunityProfileCreate(userID: account.id, displayName: cleaned, avatarID: avatarID)).execute()
                } else {
                    try await client.from("client_community_profiles")
                        .update(["display_name": cleaned, "avatar_id": avatarID])
                        .eq("user_id", value: account.id.uuidString.lowercased()).execute()
                }
            }
        }
        guard avatarPhotosAvailable else {
            message = "Couldn’t confirm your avatar settings. Open Community settings again and retry."
            return false
        }
        return await mutate {
            try await saveAvatarProfile(nickname: cleaned, avatarID: avatarID, useProfilePhoto: useProfilePhoto)
        }
    }

    private func saveAvatarProfile(nickname: String, avatarID: String, useProfilePhoto: Bool) async throws {
        let oldPath = avatarPhotoPaths[account.id]
        let nextPath = useProfilePhoto ? try await uploadProfilePhotoCopy() : nil
        let bucket = client.storage.from(communityAvatarBucket)
        do {
            let savedPath: String? = try await client.rpc(
                "community_save_avatar_profile",
                params: CommunityAvatarProfileSave(nickname: nickname, avatarID: avatarID, photoPath: nextPath)
            ).execute().value
            guard savedPath == nextPath else { throw CommunityAvatarSaveError.unconfirmedSave }
        } catch {
            // Confirm a failed response did not publish the image before removing the upload.
            if let nextPath, let rows = try? await avatarPhotos(for: [account.id]),
               rows.first?.path != nextPath {
                _ = try? await bucket.remove(paths: [nextPath])
            }
            throw error
        }
        if let oldPath, oldPath != nextPath {
            _ = try? await bucket.remove(paths: [oldPath])
        }
    }

    private func uploadProfilePhotoCopy() async throws -> String {
        let photos = SupabaseProfilePhotoRepository(client: client)
        let owner = try await photos.currentProfile()
        guard owner.accountID == account.id, let originalPath = owner.path else {
            throw CommunityAvatarSaveError.missingAccountPhoto
        }
        let source = try await photos.download(path: originalPath, accountID: account.id)
        let jpeg = try await Task.detached { try ProfilePhotoProcessor.jpegData(from: source) }.value
        let path = "\(account.id.uuidString.lowercased())/\(UUID().uuidString.lowercased()).jpg"
        try await client.storage.from(communityAvatarBucket)
            .upload(path, data: jpeg, options: FileOptions(cacheControl: "0", contentType: "image/jpeg", upsert: false))
        return path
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

    func createChallenge(connection: CommunityConnection, proposal: SquadChallengeProposal) async -> Bool {
        guard connection.isAccepted(for: account.id) else { return false }
        return await mutate {
            try await sendCommunityChallenge(proposal, connection: connection.id, owner: account.id)
        }
    }

    func acceptChallenge(_ challenge: CommunityChallenge, period: SquadChallengePeriod) async {
        guard challenge.incoming, challenge.status == "pending" else { return }
        if period == .daily {
            await respondToDailyChallenge(challenge, accept: true)
        } else {
            await mutate {
                try await client.rpc("community_accept_challenge", params: [
                    "p_challenge_id": challenge.id.uuidString.lowercased()
                ]).execute()
            }
        }
    }

    func cancelChallenge(_ challenge: CommunityChallenge, period: SquadChallengePeriod) async {
        guard ["pending", "accepted"].contains(challenge.status) else { return }
        if period == .daily {
            await respondToDailyChallenge(challenge, accept: false)
        } else {
            await mutate {
                try await client.rpc("community_cancel_challenge", params: [
                    "p_challenge_id": challenge.id.uuidString.lowercased()
                ]).execute()
            }
        }
    }

    private func respondToDailyChallenge(_ challenge: CommunityChallenge, accept: Bool) async {
        guard authorized, !busy, dailySquadChallengesAvailable,
              dailySquadChallenges.contains(where: { $0.id == challenge.id && $0.status == challenge.status }) else { return }
        busy = true
        dailySquadMessage = nil
        defer { busy = false }
        do {
            let changed = try await SquadDailyChallengeRepository().respond(challenge.id, accept: accept, owner: account.id)
            guard authorized else { return }
            await load()
            if !changed { dailySquadMessage = "This Daily Squad challenge is no longer available." }
        } catch {
            if authorized { dailySquadMessage = "Couldn’t update the Daily Squad challenge. Try again." }
        }
    }

    func accept(_ connection: CommunityConnection, requestsOnly: Bool = false) async {
        guard connection.isIncomingPending(for: account.id) else { return }
        let accepted = await mutate(requestsOnly: requestsOnly) {
            squadRequestRead = UUID()
            try await client.rpc("community_accept_connection", params: ["p_connection_id": connection.id.uuidString]).execute()
        }
        if accepted {
            if requestsOnly { connections.removeAll { $0.id == connection.id } }
            announceSquadRelationshipChange(owner: account.id, member: connection.requestedBy)
        }
    }

    func removeAccepted(_ connection: CommunityConnection) async {
        guard authorized, !busy, connection.isAccepted(for: account.id),
              connections.contains(where: { $0.id == connection.id && $0.isAccepted(for: account.id) })
        else { return }
        let member = connection.peer(for: account.id)
        busy = true
        defer { busy = false }
        do {
            let removed = try await removeAcceptedSquadMember(connection.id, member: member, owner: account.id)
            guard authorized else { return }
            if removed {
                connections.removeAll { $0.id == connection.id }
                achievements[member] = nil
                squadFitnessGoals[member] = nil
                feedSquadRequests[member] = nil
            }
            message = removed ? "Removed from Squad." : "This Squad connection has changed."
            announceSquadRelationshipChange(owner: account.id, member: member)
        } catch {
            if authorized { message = "Couldn’t remove this member. Try again." }
        }
    }

    func remove(_ connection: CommunityConnection, requestsOnly: Bool = false) async {
        guard connection.isIncomingPending(for: account.id) else { return }
        let removed = await mutate(requestsOnly: requestsOnly) {
            squadRequestRead = UUID()
            try await client.rpc("community_remove_connection", params: ["p_connection_id": connection.id.uuidString]).execute()
        }
        if removed {
            if requestsOnly { connections.removeAll { $0.id == connection.id } }
            feedSquadRequests[connection.requestedBy] = nil
            announceSquadRelationshipChange(owner: account.id, member: connection.requestedBy)
        }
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
        let photoPath = avatarPhotoPaths[account.id]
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
            if let photoPath {
                _ = try? await client.storage.from(communityAvatarBucket).remove(paths: [photoPath])
            }
        }
    }

    func badgeTitles(_ ids: [String]) -> [String] {
        let definitions = ClientAchievementEngine.evaluate(records: [], today: AchievementDisplay.today).badges
        let titles = Dictionary(uniqueKeysWithValues: definitions.map { ($0.id, $0.title) })
        return ids.map { titles[$0] ?? $0.replacingOccurrences(of: "-", with: " ") }
    }
}

enum SocialProfilePromptGate {
    // Device-local prompt history is scoped by account. This does not save consent,
    // create a profile, or change Community preferences on any device.
    @MainActor
    static func claimIfNeeded(accountID: UUID, hasProfile: Bool?, defaults: UserDefaults = .standard) -> Bool {
        guard hasProfile == false else { return false }
        let key = "gruntr.social.profile-setup-prompt.v1.\(accountID.uuidString.lowercased())"
        guard !defaults.bool(forKey: key) else { return false }
        defaults.set(true, forKey: key)
        return true
    }
}

enum AutoShareCategory: String, CaseIterable, Identifiable, Decodable, Hashable {
    case workouts
    case checkIns = "check_ins"
    case achievements

    var id: String { rawValue }
    var title: String {
        switch self {
        case .workouts: "Workouts"
        case .checkIns: "Gym check-ins"
        case .achievements: "Achievements"
        }
    }
    var genericHeadline: String {
        switch self {
        case .workouts: "A client completed a workout"
        case .checkIns: "A client checked in"
        case .achievements: "A client earned an achievement"
        }
    }
}

struct AutoWorkoutSharingRecord: Decodable, Equatable {
    let enabled: Bool
    let decidedAt: String?
    let capability: Bool?

    var available: Bool { capability ?? true }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case decidedAt = "decided_at"
        case capability = "available"
    }
}

struct AutoActivitySharingChoices: Decodable, Equatable {
    let workouts: AutoWorkoutSharingRecord?
    let checkIns: AutoWorkoutSharingRecord?
    let achievements: AutoWorkoutSharingRecord?

    private enum CodingKeys: String, CodingKey {
        case workouts, achievements
        case checkIns = "check_ins"
    }

    func record(_ category: AutoShareCategory) -> AutoWorkoutSharingRecord? {
        switch category {
        case .workouts: workouts
        case .checkIns: checkIns?.capability == true ? checkIns : nil
        case .achievements: achievements?.capability == true ? achievements : nil
        }
    }
}

struct AnonymousWorkoutCompletion: Decodable, Equatable, Identifiable {
    let id: UUID
    let activityDay: String
    let category: AutoShareCategory

    private enum CodingKeys: String, CodingKey {
        case id = "post_id"
        case activityDay = "activity_day"
        case workoutDay = "workout_day"
        case category = "kind"
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        if fields.contains(.activityDay) {
            activityDay = try fields.decode(String.self, forKey: .activityDay)
            category = try fields.decode(AutoShareCategory.self, forKey: .category)
        } else {
            activityDay = try fields.decode(String.self, forKey: .workoutDay)
            category = .workouts
        }
    }
}

@MainActor
protocol AutoWorkoutSharingRepository {
    func read(owner: UUID) async throws -> AutoWorkoutSharingRecord
    func write(_ enabled: Bool, owner: UUID) async throws -> AutoWorkoutSharingRecord
    func feed(owner: UUID) async throws -> [AnonymousWorkoutCompletion]
    func readChoices(owner: UUID) async throws -> AutoActivitySharingChoices
    func writeChoices(_ choices: [AutoShareCategory: Bool], owner: UUID, firstVisit: Bool) async throws -> AutoActivitySharingChoices
}

extension AutoWorkoutSharingRepository {
    func readChoices(owner: UUID) async throws -> AutoActivitySharingChoices {
        try await AutoActivitySharingChoices(workouts: read(owner: owner), checkIns: nil, achievements: nil)
    }

    func writeChoices(_ choices: [AutoShareCategory: Bool], owner: UUID, firstVisit: Bool) async throws -> AutoActivitySharingChoices {
        guard choices.count == 1, let workouts = choices[.workouts] else { throw CancellationError() }
        return try await AutoActivitySharingChoices(workouts: write(workouts, owner: owner), checkIns: nil, achievements: nil)
    }
}

@MainActor
struct SupabaseAutoWorkoutSharing: AutoWorkoutSharingRepository {
    func read(owner: UUID) async throws -> AutoWorkoutSharingRecord {
        let transport = try await authenticatedTransport(owner: owner)
        return try await transport.rpc("community_get_auto_workout_sharing").execute().value
    }

    func write(_ enabled: Bool, owner: UUID) async throws -> AutoWorkoutSharingRecord {
        let transport = try await authenticatedTransport(owner: owner)
        return try await transport.rpc("community_set_auto_workout_sharing", params: ["p_enabled": enabled])
            .execute().value
    }

    func readChoices(owner: UUID) async throws -> AutoActivitySharingChoices {
        let transport = try await authenticatedTransport(owner: owner)
        do {
            return try await transport.rpc("community_get_auto_activity_sharing").execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            return try await AutoActivitySharingChoices(workouts: read(owner: owner), checkIns: nil, achievements: nil)
        }
    }

    func writeChoices(_ choices: [AutoShareCategory: Bool], owner: UUID, firstVisit: Bool) async throws -> AutoActivitySharingChoices {
        let transport = try await authenticatedTransport(owner: owner)
        do {
            if !firstVisit, let decision = choices.first, choices.count == 1 {
                struct Parameters: Encodable { let p_category: String; let p_enabled: Bool }
                return try await transport.rpc("community_set_auto_activity_sharing",
                    params: Parameters(p_category: decision.key.rawValue, p_enabled: decision.value)).execute().value
            }
            let parameters = Dictionary(uniqueKeysWithValues: choices.map { ("p_\($0.key.rawValue)", $0.value) })
            return try await transport.rpc("community_set_auto_activity_sharing_choices", params: parameters).execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" && choices.count == 1 {
            guard let workouts = choices[.workouts] else { throw error }
            if firstVisit, let previous = try await read(owner: owner).decidedAt, !previous.isEmpty { throw error }
            return try await AutoActivitySharingChoices(workouts: write(workouts, owner: owner), checkIns: nil, achievements: nil)
        }
    }

    func feed(owner: UUID) async throws -> [AnonymousWorkoutCompletion] {
        let transport = try await authenticatedTransport(owner: owner)
        do {
            return try await transport.rpc("community_auto_activity_feed").execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            return try await transport.rpc("community_auto_workout_feed").execute().value
        }
    }

    func recordCompletion(sessionID: UUID, keepPrivate: Bool, owner: UUID, expectedDecisionAt: String) async throws {
        // Do not publish under a different consent choice (including disable/re-enable while saving).
        let record = try await read(owner: owner)
        guard keepPrivate || (record.enabled && record.decidedAt == expectedDecisionAt) else { return }
        let transport = try await authenticatedTransport(owner: owner)
        struct Parameters: Encodable {
            let p_session_id: UUID
            let p_keep_private: Bool
        }
        _ = try await transport.rpc(
            "community_record_auto_workout",
            params: Parameters(p_session_id: sessionID, p_keep_private: keepPrivate)
        ).execute()
    }

    func authenticatedTransport(owner: UUID) async throws -> PostgrestClient {
        let client = AppConfiguration.supabase
        guard client.auth.currentSession?.user.id == owner else { throw CancellationError() }
        let session = try await client.auth.session
        try Task.checkCancellation()
        guard session.user.id == owner, client.auth.currentSession?.user.id == owner else {
            throw CancellationError()
        }
        return PostgrestClient(
            url: AppConfiguration.supabaseURL.appendingPathComponent("rest/v1"),
            headers: ["apikey": AppConfiguration.supabasePublishableKey, "Authorization": "Bearer \(session.accessToken)"],
            fetch: { request in
                try Task.checkCancellation()
                guard client.auth.currentSession?.user.id == owner else { throw CancellationError() }
                return try await URLSession.shared.data(for: request)
            }
        )
    }
}

@MainActor
final class AutoWorkoutSharingStore: ObservableObject {
    @Published private var owner: UUID?
    @Published private var preference: AutoActivitySharingChoices?
    @Published private var completions: [AnonymousWorkoutCompletion] = []
    @Published private var saving = false
    @Published private var errorMessage: String?
    private var generation = UUID()
    private var feedGeneration = UUID()
    private let repository: any AutoWorkoutSharingRepository

    init(repository: (any AutoWorkoutSharingRepository)? = nil) {
        self.repository = repository ?? SupabaseAutoWorkoutSharing()
    }

    func choices(for account: UUID) -> AutoActivitySharingChoices? { owner == account ? preference : nil }

    func record(for account: UUID, category: AutoShareCategory = .workouts) -> AutoWorkoutSharingRecord? {
        choices(for: account)?.record(category)
    }

    func promptChoices(for account: UUID) -> [AutoShareCategory] {
        AutoShareCategory.allCases.filter {
            guard let record = record(for: account, category: $0) else { return false }
            return record.available && !record.enabled && record.decidedAt == nil
        }
    }

    func shouldPrompt(for account: UUID) -> Bool { !promptChoices(for: account).isEmpty }

    func unavailableChoices(for account: UUID) -> [AutoShareCategory] {
        AutoShareCategory.allCases.filter { record(for: account, category: $0)?.available != true }
    }
    func posts(for account: UUID) -> [AnonymousWorkoutCompletion] { owner == account ? completions : [] }
    func isSaving(for account: UUID) -> Bool { owner == account && saving }
    func saveError(for account: UUID) -> String? { owner == account ? errorMessage : nil }

    func load(for account: UUID, includeFeed: Bool = true) async {
        if owner != account {
            owner = account
            preference = nil
            completions = []
            feedGeneration = UUID()
            saving = false
            errorMessage = nil
        }
        guard !saving else { return }
        generation = UUID()
        let request = generation
        let value = try? await repository.readChoices(owner: account)
        guard isCurrent(request, account) else { return }
        preference = value
        if includeFeed { await loadFeed(for: account) }
    }

    func loadFeed(for account: UUID) async {
        guard owner == account else { return }
        let request = UUID()
        feedGeneration = request
        let posts = (try? await repository.feed(owner: account)) ?? []
        guard !Task.isCancelled, owner == account, feedGeneration == request else { return }
        completions = posts.filter {
            $0.category != .achievements || record(for: account, category: .achievements)?.available == true
        }
    }

    @discardableResult
    func choose(_ enabled: Bool, category: AutoShareCategory = .workouts, for account: UUID) async -> Bool {
        await save([category: enabled], firstVisit: false, for: account)
    }

    @discardableResult
    func chooseFromPrompt(_ selected: Set<AutoShareCategory>, for account: UUID) async -> Bool {
        let offered = promptChoices(for: account)
        guard selected.isSubset(of: Set(offered)) else { return false }
        return await save(Dictionary(uniqueKeysWithValues: offered.map { ($0, selected.contains($0)) }),
                          firstVisit: true, for: account)
    }

    private func save(_ decisions: [AutoShareCategory: Bool], firstVisit: Bool, for account: UUID) async -> Bool {
        guard owner == account, !saving, !decisions.isEmpty,
              decisions.keys.allSatisfy({ record(for: account, category: $0)?.available == true }) else { return false }
        generation = UUID()
        let request = generation
        saving = true
        errorMessage = nil
        defer {
            if owner == account, generation == request { saving = false }
        }
        do {
            let updated = try await repository.writeChoices(decisions, owner: account, firstVisit: firstVisit)
            guard isCurrent(request, account) else { return false }
            guard decisions.allSatisfy({ category, enabled in
                updated.record(category)?.enabled == enabled && updated.record(category)?.decidedAt != nil
            }) else { throw SaveError.unconfirmed }
            preference = updated
            return true
        } catch {
            guard isCurrent(request, account) else { return false }
            errorMessage = "Couldn’t confirm your sharing choice. Check Community & sharing in Settings to try again."
            return false
        }
    }

    private func isCurrent(_ request: UUID, _ account: UUID) -> Bool {
        !Task.isCancelled && owner == account && generation == request
    }

    private enum SaveError: Error { case unconfirmed }
}

private struct AutoActivitySharingPrompt: View {
    static let disclosure = "Other signed-in clients will see only a generic activity, not your name, gym or location, weights, stats, or notes. Only future activities are shared. Change your choices anytime in Sharing options."
    let choices: [AutoShareCategory]
    let unavailable: [AutoShareCategory]
    let choose: (Set<AutoShareCategory>) -> Void
    @State private var selected: Set<AutoShareCategory> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("What would you like to share automatically?")
                    .font(FWBFont.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text(Self.disclosure)
                    .font(FWBFont.body)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(choices) { category in
                    Toggle(category.title, isOn: Binding(
                        get: { selected.contains(category) },
                        set: { if $0 { selected.insert(category) } else { selected.remove(category) } }
                    ))
                    .accessibilityIdentifier("social.autoShare.choice.\(category.rawValue)")
                }
                ForEach(unavailable) { category in
                    Label("\(category.title) · Not available", systemImage: "lock")
                        .font(FWBFont.footnote)
                }
                Button("Save selected") { choose(selected) }
                    .buttonStyle(AutoActivityChoiceButtonStyle())
                    .disabled(selected.isEmpty)
                    .accessibilityIdentifier("social.autoShare.saveSelected")
                Button("Not now") { choose([]) }
                    .buttonStyle(AutoActivityChoiceButtonStyle())
                    .accessibilityIdentifier("social.autoShare.notNow")
            }
            .foregroundStyle(Color.fwbInk)
            .padding(20)
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .presentationDragIndicator(.visible)
    }
}

private struct AutoActivityChoiceButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(FWBFont.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
            .opacity(isEnabled && !configuration.isPressed ? 1 : 0.55)
    }
}


private struct SquadWorkoutInbox: View {
    let account: SignedInAccount
    @Environment(\.openClientWorkout) private var openClientWorkout
    @Environment(\.activeWorkoutSessionStore) private var activeWorkout
    @State private var items: [SquadWorkoutTemplate] = []
    @State private var message: String?
    @State private var selection: SquadWorkoutTemplate?
    @State private var isAdding = false
    @State private var hasLoaded = false
    private let repository = SquadWorkoutTemplateRepository()

    var body: some View {
        List {
            Text("A shared workout contains exercises only. Adding it starts a separate workout without the sender’s results.")
                .listRowBackground(Color.fwbBackground)
            if let message { Text(message).accessibilityAddTraits(.updatesFrequently) }
            if !hasLoaded {
                ProgressView("Loading shared workouts")
            } else if items.isEmpty, message == nil {
                Text("No workouts shared to you yet.")
            }
            ForEach(items) { item in
                Section("Squad workout") {
                    ForEach(item.validatedExercises ?? []) { Text($0.name) }
                    Button("Add to my workouts") { selection = item }
                        .disabled(isAdding || openClientWorkout == nil)
                }
                .listRowBackground(Color.fwbBackground)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .observesClientTabDockScroll()
        .background(Color.fwbBackground.ignoresSafeArea())
        .fwbInlinePageTitle(Text("Shared workouts"))
        .task { await refresh() }
        .refreshable { await refresh() }
        .confirmationDialog("Start a new workout?", isPresented: Binding(
            get: { selection != nil },
            set: { if !$0 { selection = nil } }
        ), titleVisibility: .visible, presenting: selection) { item in
            Button("Start separate workout") { Task { await add(item) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This uses the shared exercise list. It won’t replace an active workout.")
        }
    }

    private func refresh() async {
        let owner = account.id
        do {
            guard !account.isCoach, await repository.available(owner: owner) else { throw CancellationError() }
            let current = try await repository.inbox(owner: owner)
            guard !Task.isCancelled, repository.isOwner(owner) else { return }
            items = current
            message = nil
        } catch {
            if !Task.isCancelled {
                items = []
                message = "Shared workouts are unavailable."
            }
        }
        if !Task.isCancelled { hasLoaded = true }
    }

    private func add(_ item: SquadWorkoutTemplate) async {
        guard !isAdding, let openClientWorkout else { return }
        guard let activeWorkout, activeWorkout.session == nil, activeWorkout.storageError == nil else {
            message = "Finish or discard your active workout before starting a shared workout."
            return
        }
        isAdding = true
        defer { isAdding = false }
        let owner = account.id
        do {
            guard await repository.available(owner: owner) else { throw CancellationError() }
            let current = try await repository.inbox(owner: owner)
            guard !Task.isCancelled, repository.isOwner(owner) else { return }
            items = current
            guard let reviewed = current.first(where: { $0.id == item.id }),
                  reviewed.validatedExercises == item.validatedExercises,
                  let workout = reviewed.workout else {
                message = "This workout is no longer available as shown. Review the current list before adding."
                return
            }
            guard activeWorkout.session == nil, activeWorkout.storageError == nil else {
                message = "Finish or discard your active workout before starting a shared workout."
                return
            }
            message = nil
            openClientWorkout(.squadTemplate(workout, owner: owner))
        } catch {
            if !Task.isCancelled { message = "Couldn’t verify this shared workout. Try again." }
        }
    }
}
