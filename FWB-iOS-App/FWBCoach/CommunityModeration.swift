import SwiftUI

extension Notification.Name {
    static let fwbCommunityBlockChanged = Notification.Name("fwb.community.blockChanged")
}

struct CommunityBlockChange {
    let ownerID: UUID
    let memberID: UUID
    let isBlocked: Bool
}

struct CommunityModerationTarget {
    enum Kind: String {
        case post = "wall_post"
        case comment = "wall_comment"
        case profile

        var title: String {
            switch self {
            case .post: "Report post"
            case .comment: "Report comment"
            case .profile: "Report profile"
            }
        }
    }

    let kind: Kind
    let contentID: String
    let memberID: UUID?
    let memberName: String
}

private enum CommunityReportReason: String, CaseIterable, Identifiable {
    case harassment, inappropriate, spam, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .harassment: "Harassment or bullying"
        case .inappropriate: "Inappropriate content"
        case .spam: "Spam"
        case .other: "Other"
        }
    }
}

private struct CommunityBlockedMember: Decodable, Identifiable {
    let id: UUID
    let nickname: String?

    enum CodingKeys: String, CodingKey {
        case id = "user_id"
        case nickname
    }

    var displayName: String { nickname.flatMap { $0.isEmpty ? nil : $0 } ?? "Community member" }
}

@MainActor
private struct CommunityModerationRepository {
    let ownerID: UUID

    func report(_ target: CommunityModerationTarget, reason: CommunityReportReason, details: String) async throws {
        struct Parameters: Encodable {
            let p_content_kind: String
            let p_content_id: String
            let p_reason: String
            let p_details: String?
        }
        let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: ownerID)
        try await transport.rpc("community_report_content", params: Parameters(
            p_content_kind: target.kind.rawValue, p_content_id: target.contentID,
            p_reason: reason.rawValue, p_details: details.isEmpty ? nil : details
        )).execute()
    }

    func setBlocked(_ blocked: Bool, memberID: UUID) async throws {
        let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: ownerID)
        try await transport.rpc(blocked ? "community_block_member" : "community_unblock_member",
                                params: ["p_member_id": memberID]).execute()
        guard AppConfiguration.supabase.auth.currentSession?.user.id == ownerID else { return }
        NotificationCenter.default.post(name: .fwbCommunityBlockChanged,
            object: CommunityBlockChange(ownerID: ownerID, memberID: memberID, isBlocked: blocked))
    }

    func blockedMembers() async throws -> [CommunityBlockedMember] {
        let transport = try await SupabaseAutoWorkoutSharing().authenticatedTransport(owner: ownerID)
        return try await transport.rpc("community_blocked_members").execute().value
    }
}

struct CommunityModerationMenu: View {
    let ownerID: UUID
    let target: CommunityModerationTarget
    var removeFromSquad: (() -> Void)? = nil
    @State private var showsReport = false
    @State private var confirmsBlock = false
    @State private var isBlocking = false
    @State private var blockFailed = false

    var body: some View {
        Menu {
            if let removeFromSquad {
                Button("Remove from Squad", systemImage: "person.badge.minus", role: .destructive, action: removeFromSquad)
                Divider()
            }
            Button(target.kind.title, systemImage: "flag") { showsReport = true }
            if target.memberID != nil {
                Button("Block member", systemImage: "hand.raised", role: .destructive) { confirmsBlock = true }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbLime)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(isBlocking)
        .accessibilityLabel("More options for \(target.memberName)")
        .accessibilityIdentifier("community.moderation.\(target.kind.rawValue)")
        .sheet(isPresented: $showsReport) { CommunityReportView(ownerID: ownerID, target: target) }
        .alert("Block \(target.memberName)?", isPresented: $confirmsBlock) {
            Button("Block", role: .destructive) { Task { await block() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Their posts and comments will be hidden from you. You can unblock them in Community & sharing.")
        }
        .alert("Couldn’t block this member", isPresented: $blockFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check your connection and try again.")
        }
    }

    private func block() async {
        guard !isBlocking, let memberID = target.memberID, memberID != ownerID else { return }
        isBlocking = true
        defer { isBlocking = false }
        do {
            try await CommunityModerationRepository(ownerID: ownerID).setBlocked(true, memberID: memberID)
        } catch is CancellationError {
            return
        } catch {
            blockFailed = true
        }
    }
}

private struct CommunityReportView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var reason: CommunityReportReason?
    @State private var details = ""
    @State private var isSending = false
    @State private var sent = false
    @State private var errorMessage: String?
    let ownerID: UUID
    let target: CommunityModerationTarget

    private var trimmedDetails: String { details.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                if sent {
                    Label("Report sent for review", systemImage: "checkmark.circle")
                        .accessibilityIdentifier("community.report.sent")
                } else {
                    Picker("Reason", selection: $reason) {
                        Text("Select a reason").tag(nil as CommunityReportReason?)
                        ForEach(CommunityReportReason.allCases) { item in
                            Text(item.title).tag(Optional(item))
                        }
                    }
                    .accessibilityIdentifier("community.report.reason")
                    TextField("Details (optional)", text: $details, axis: .vertical)
                        .lineLimit(2...5)
                        .accessibilityIdentifier("community.report.details")
                    if trimmedDetails.unicodeScalars.count > 500 {
                        Text("Keep details to 500 characters.").foregroundStyle(Color.fwbRed)
                    }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Color.fwbRed)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fwbBackground.ignoresSafeArea())
            .navigationTitle(target.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(sent ? "Done" : "Cancel") { dismiss() }.disabled(isSending)
                }
                if !sent {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(isSending ? "Sending…" : "Send") { Task { await submit() } }
                            .disabled(reason == nil || trimmedDetails.unicodeScalars.count > 500 || isSending)
                            .accessibilityIdentifier("community.report.submit")
                    }
                }
            }
        }
        .interactiveDismissDisabled(isSending)
        .withoutClientTabDock()
    }

    private func submit() async {
        let details = trimmedDetails
        guard let reason, details.unicodeScalars.count <= 500, !isSending else { return }
        isSending = true
        errorMessage = nil
        defer { isSending = false }
        do {
            try await CommunityModerationRepository(ownerID: ownerID).report(target, reason: reason, details: details)
            sent = true
        } catch is CancellationError {
            return
        } catch {
            errorMessage = "Couldn’t send your report. Try again."
        }
    }
}

struct CommunityBlockedMembersView: View {
    let ownerID: UUID
    @State private var members: [CommunityBlockedMember] = []
    @State private var isLoading = true
    @State private var isUpdating = false
    @State private var loadFailed = false
    @State private var unblockFailed = false
    @State private var pendingUnblock: CommunityBlockedMember?

    var body: some View {
        List {
            if isLoading {
                ProgressView("Loading blocked members")
            } else if loadFailed {
                Button("Couldn’t load blocked members. Try again.") { Task { await load() } }
            } else if members.isEmpty {
                Text("You haven’t blocked any members.").foregroundStyle(Color.fwbMuted)
            }
            ForEach(members) { member in
                HStack {
                    Text(member.displayName)
                    Spacer()
                    Button("Unblock") { pendingUnblock = member }
                        .buttonStyle(.borderless)
                        .disabled(isUpdating)
                        .accessibilityLabel("Unblock \(member.displayName)")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.fwbBackground.ignoresSafeArea())
        .observesClientTabDockScroll()
        .navigationTitle("Blocked members")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .alert("Unblock member?", isPresented: Binding(
            get: { pendingUnblock != nil }, set: { if !$0 { pendingUnblock = nil } }
        ), presenting: pendingUnblock) { member in
            Button("Unblock") { Task { await unblock(member) } }
            Button("Cancel", role: .cancel) {}
        } message: { member in
            Text("Posts and comments from \(member.displayName) can appear in Social again.")
        }
        .alert("Couldn’t unblock this member", isPresented: $unblockFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func load() async {
        defer { isLoading = false }
        loadFailed = false
        do {
            members = try await CommunityModerationRepository(ownerID: ownerID).blockedMembers()
        } catch is CancellationError {
            return
        } catch {
            loadFailed = true
        }
    }

    private func unblock(_ member: CommunityBlockedMember) async {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        do {
            try await CommunityModerationRepository(ownerID: ownerID).setBlocked(false, memberID: member.id)
            members.removeAll { $0.id == member.id }
        } catch is CancellationError {
            return
        } catch {
            unblockFailed = true
        }
    }
}
