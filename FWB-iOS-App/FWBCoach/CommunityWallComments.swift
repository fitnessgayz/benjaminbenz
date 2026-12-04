import SwiftUI
import Supabase

struct CommunityWallCommentThread: Identifiable {
    let id: String
    let authorName: String
    let headline: String
    var authorID: UUID? = nil
}

struct CommunityWallPropsControl: View {
    let gaveProps: Bool
    let canGiveProps: Bool
    var actionID = "community.wall.giveProps"
    let onGiveProps: () -> Void

    var body: some View {
        if gaveProps {
            CommunityWallReactionLabel(title: "Props given", systemImage: "checkmark.circle.fill", isSelected: true)
                .accessibilityAddTraits(.isSelected)
        } else {
            Button(action: onGiveProps) {
                CommunityWallReactionLabel(title: "Give props", systemImage: "hand.thumbsup")
            }
            .buttonStyle(.plain)
            .disabled(!canGiveProps)
            .accessibilityIdentifier(actionID)
        }
    }
}

private struct CommunityWallReactionLabel: View {
    @Environment(\.isEnabled) private var isEnabled

    let title: String
    let systemImage: String
    var isSelected = false

    var body: some View {
        Label(title, systemImage: systemImage)
            .labelStyle(.titleAndIcon)
            .font(FWBFont.caption.weight(.semibold))
            .foregroundStyle(Color.fwbLime)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .background(
                isSelected ? Color.fwbFocusSurface(opacity: 0.12) : Color.fwbSurfaceSoft,
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(isSelected ? Color.fwbLime.opacity(0.55) : Color.fwbLine)
            }
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Capsule())
    }
}

struct CommunityWallCommentsButton: View {
    let thread: CommunityWallCommentThread
    let accountID: UUID
    let canPost: Bool
    var joinAccount: SignedInAccount?
    @State private var isShowingThread = false

    var body: some View {
        Button {
            isShowingThread = true
        } label: {
            CommunityWallReactionLabel(title: "Comments", systemImage: "bubble")
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens comments for this post")
        .accessibilityIdentifier("community.wall.comments")
        .sheet(isPresented: $isShowingThread) {
            CommunityWallComments(thread: thread, accountID: accountID, canPost: canPost, joinAccount: joinAccount)
        }
    }
}

struct CommunityWallComments: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store: CommunityWallCommentStore
    @State private var draft = ""
    @State private var pendingDeletion: CommunityWallComment?
    let thread: CommunityWallCommentThread
    let accountID: UUID
    let canPost: Bool
    let joinAccount: SignedInAccount?

    init(thread: CommunityWallCommentThread, accountID: UUID, canPost: Bool, joinAccount: SignedInAccount? = nil) {
        self.thread = thread
        self.accountID = accountID
        self.canPost = canPost
        self.joinAccount = joinAccount
        _store = StateObject(wrappedValue: CommunityWallCommentStore(eventID: thread.id, accountID: accountID))
    }

    private var draftText: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(thread.authorName).font(FWBFont.headline.weight(.bold))
                        Text(thread.headline).font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                    threadContent
                }
                .padding(FWBLayout.pagePadding)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if store.state == .loaded && canPost { composer }
            }
            .background(Color.fwbBackground.ignoresSafeArea())
            .foregroundStyle(Color.fwbWarmWhite)
            .navigationTitle("Comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task { await store.load() }
            .onReceive(NotificationCenter.default.publisher(for: .fwbCommunityBlockChanged)) { notification in
                guard let change = notification.object as? CommunityBlockChange, change.ownerID == accountID else { return }
                if change.isBlocked, thread.authorID == change.memberID {
                    dismiss()
                } else {
                    store.applyBlockChange(change)
                    Task { await store.load() }
                }
            }
            .alert("Delete comment?", isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ), presenting: pendingDeletion) { comment in
                Button("Delete", role: .destructive) { Task { await store.remove(comment.id) } }
                Button("Cancel", role: .cancel) { }
            }
        }
        .withoutClientTabDock()
    }

    @ViewBuilder
    private var threadContent: some View {
        switch store.state {
        case .loading:
            ProgressView("Loading comments").frame(maxWidth: .infinity, minHeight: 100)
        case .unavailable:
            Text("Comments aren’t available on this build yet.")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
        case .failed:
            Button("Couldn’t load comments. Try again.") { Task { await store.load() } }
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbLime)
        case .loaded:
            if store.comments.isEmpty {
                Text("No comments yet.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
            }
            ForEach(store.comments) { comment in
                if comment.id != store.comments.first?.id { Divider() }
                commentRow(comment)
            }
            if !canPost, let joinAccount {
                NavigationLink {
                    CommunitySettingsView(account: joinAccount)
                } label: {
                    Text("Set up a profile to comment")
                }
                .buttonStyle(FWBSecondaryButtonStyle())
                .accessibilityIdentifier("community.comments.join")
            }
        }
        if let error = store.actionError {
            Text(error).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
        }
    }

    private func commentRow(_ comment: CommunityWallComment) -> some View {
        HStack(alignment: .top, spacing: 10) {
            CommunityMemberAvatar(emojiID: comment.avatarID, photoPath: store.photoPaths[comment.userID], size: 32)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(comment.nickname).font(FWBFont.footnote.weight(.bold))
                    Spacer(minLength: 4)
                    if let date = comment.date {
                        Text(date.formatted(.relative(presentation: .named)))
                            .font(FWBFont.caption)
                            .foregroundStyle(Color.fwbMuted)
                    }
                }
                Text(comment.body)
                    .font(FWBFont.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if comment.isOwn {
                Menu {
                    Button("Delete comment", systemImage: "trash", role: .destructive) {
                        pendingDeletion = comment
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }
                .accessibilityLabel("More options for your comment")
                .disabled(store.isMutating)
            } else {
                CommunityModerationMenu(ownerID: accountID, target: CommunityModerationTarget(
                    kind: .comment, contentID: comment.id.uuidString.lowercased(), memberID: comment.userID,
                    memberName: comment.nickname
                ))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Add a comment", text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(FWBTextFieldStyle())
                .accessibilityIdentifier("community.comments.composer")
            Button {
                let outgoing = draftText
                Task {
                    if await store.send(outgoing) && draftText == outgoing { draft = "" }
                }
            } label: {
                Image(systemName: "arrow.up")
                    .font(FWBFont.headline.weight(.bold))
                    .frame(width: 44, height: 44)
                    .background(Color.fwbAccentFill, in: Circle())
                    .foregroundStyle(Color.black)
            }
            .disabled(draftText.isEmpty || draftText.unicodeScalars.count > 500 || store.isMutating)
            .accessibilityLabel("Send comment")
            .accessibilityIdentifier("community.comments.send")
        }
        .padding(FWBLayout.pagePadding)
        .background(Color.fwbBackground)
    }
}

private struct CommunityWallComment: Decodable, Identifiable {
    let id: UUID
    let userID: UUID
    let nickname: String
    let avatarID: String
    let body: String
    let createdAt: String
    let isOwn: Bool

    var date: Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: createdAt) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: createdAt)
    }

    enum CodingKeys: String, CodingKey {
        case id, nickname, body
        case userID = "user_id", avatarID = "avatar_id", createdAt = "created_at", isOwn = "is_own"
    }
}

private struct CommunityCommentAvatarPath: Decodable {
    let userID: UUID
    let photoPath: String

    enum CodingKeys: String, CodingKey {
        case userID = "user_id", photoPath = "avatar_photo_path"
    }
}

@MainActor
private final class CommunityWallCommentStore: ObservableObject {
    enum State: Equatable { case loading, loaded, failed, unavailable }

    @Published private(set) var state: State = .loading
    @Published private(set) var comments: [CommunityWallComment] = []
    @Published private(set) var photoPaths: [UUID: String] = [:]
    @Published private(set) var isMutating = false
    @Published private(set) var actionError: String?
    private let eventID: String
    private let accountID: UUID
    private let client = AppConfiguration.supabase
    private var locallyBlockedMembers: Set<UUID> = []

    init(eventID: String, accountID: UUID) {
        self.eventID = eventID
        self.accountID = accountID
    }

    private var isAuthorized: Bool {
        return client.auth.currentUser?.id == accountID
    }

    func load() async {
        guard isAuthorized else { state = .failed; return }
        do {
            try await refresh()
        } catch {
            guard !Task.isCancelled else { return }
            state = (error as? PostgrestError)?.code == "PGRST202" ? .unavailable : .failed
        }
    }

    func send(_ body: String) async -> Bool {
        let message = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, message.unicodeScalars.count <= 500, !isMutating else { return false }
        actionError = nil
        guard isAuthorized else { return false }
        isMutating = true
        defer { isMutating = false }
        do {
            try await client.rpc("community_add_wall_comment", params: ["p_event_id": eventID, "p_body": message]).execute()
            do { try await refresh() }
            catch { actionError = "Comment posted. Reopen Comments to refresh." }
            return true
        } catch {
            actionError = "Couldn’t post your comment. Try again."
            return false
        }
    }

    func remove(_ id: UUID) async {
        guard !isMutating, comments.contains(where: { $0.id == id && $0.isOwn }) else { return }
        actionError = nil
        guard isAuthorized else { return }
        isMutating = true
        defer { isMutating = false }
        do {
            let removed: Bool = try await client.rpc(
                "community_delete_wall_comment", params: ["p_comment_id": id.uuidString.lowercased()]
            ).execute().value
            if removed {
                comments.removeAll { $0.id == id }
            } else {
                try await refresh()
            }
        } catch {
            actionError = "Couldn’t delete your comment. Try again."
        }
    }

    func applyBlockChange(_ change: CommunityBlockChange) {
        guard isAuthorized, change.ownerID == accountID else { return }
        if change.isBlocked {
            locallyBlockedMembers.insert(change.memberID)
            comments.removeAll { $0.userID == change.memberID }
        } else {
            locallyBlockedMembers.remove(change.memberID)
        }
    }

    private func refresh() async throws {
        let posts: [CommunityWallComment] = try await client.rpc(
            "community_wall_comments", params: ["p_event_id": eventID]
        ).execute().value
        guard isAuthorized, !Task.isCancelled else { return }
        comments = posts.filter { !locallyBlockedMembers.contains($0.userID) }
        state = .loaded
        let authors = Set(comments.map { $0.userID.uuidString.lowercased() })
        guard !authors.isEmpty else { photoPaths = [:]; return }
        let paths: [CommunityCommentAvatarPath] = (try? await client.rpc(
            "community_avatar_paths", params: ["p_user_ids": Array(authors).sorted()]
        ).execute().value) ?? []
        guard isAuthorized, !Task.isCancelled else { return }
        photoPaths = Dictionary(paths.map { ($0.userID, $0.photoPath) }, uniquingKeysWith: { first, _ in first })
    }
}
