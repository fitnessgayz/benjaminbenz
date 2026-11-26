import Combine
import Foundation
import Supabase

struct SpotterProfile: Codable, Equatable {
    var name = ""
    var about = ""
    var goals: [String] = []
    var preferences: [String] = []
    var availability: [String] = []
    var level = ""
    var gym = ""
    var gymName = ""
    var otherGym = false
    var zip = ""
    var searchArea = "same_zip"
    var radius = 5
    var frequency = ""
    var gender = "undisclosed"
    var active = false

    enum CodingKeys: String, CodingKey {
        case name, about, goals, preferences, availability, level, gym, zip, radius, frequency, gender, active
        case gymName = "gym_name"
        case otherGym = "other_gym"
        case searchArea = "search_area"
    }
}

struct SpotterMember: Decodable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let about: String
    let goals: [String]
    let preferences: [String]
    let availability: [String]
    let level: String
    let gym: String
    let frequency: String
    let gender: String
}

struct SpotterConnection: Decodable, Identifiable, Equatable {
    enum Direction: String, Decodable { case incoming, outgoing }
    enum Status: String, Decodable { case pending, accepted }

    let id: UUID
    let member: SpotterMember
    let direction: Direction
    let status: Status
    let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, member, direction, status
        case updatedAt = "updated_at"
    }
}

struct SpotterMessage: Decodable, Identifiable, Equatable {
    let id: UUID
    let mine: Bool
    let body: String
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, mine, body
        case createdAt = "created_at"
    }

    var date: Date? { ContinuityDateCoding.date(from: createdAt) }
}

@MainActor
final class SpotterStore: ObservableObject {
    static let waiverVersion = "spotter-waiver-v1"
    static let messageLimit = 1_000
    static let reportReasonLimit = 500
    static let aboutLimit = 500
    static let displayNameLimit = 60
    static let gymNameLimit = 80

    @Published private(set) var profile: SpotterProfile?
    @Published private(set) var hasLoaded = false
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var members: [SpotterMember] = []
    @Published private(set) var connections: [SpotterConnection] = []
    @Published private(set) var messages: [SpotterMessage] = []
    @Published private(set) var isLoadingMembers = false
    @Published private(set) var isLoadingConnections = false
    @Published private(set) var isLoadingMessages = false
    @Published private(set) var isWorking = false
    @Published private(set) var hasMoreMembers = false
    @Published private(set) var hasOlderMessages = false

    private static let memberPageSize = 25
    private static let messagePageSize = 50

    private let accountID: UUID
    private let client: SupabaseClient
    private var profileRequestID = UUID()
    private var membersRequestID = UUID()
    private var connectionsRequestID = UUID()
    private var messagesRequestID = UUID()
    private var memberGender: String?
    private var nextMemberOffset = 0
    private var selectedConversation: UUID?
    private var pendingMessages: [UUID: PendingMessage] = [:]

    private struct PendingMessage {
        let id = UUID()
        let body: String
    }

    private struct ProfileInput: Encodable {
        let profile: SpotterProfile
        let adult: Bool
        let waiverVersion: String?

        enum CodingKeys: String, CodingKey {
            case adult
            case waiverVersion = "waiver_version"
        }

        func encode(to encoder: Encoder) throws {
            try profile.encode(to: encoder)
            if adult || waiverVersion != nil {
                var consent = encoder.container(keyedBy: CodingKeys.self)
                try consent.encode(adult, forKey: .adult)
                try consent.encodeIfPresent(waiverVersion, forKey: .waiverVersion)
            }
        }
    }

    init(accountID: UUID, client: SupabaseClient = AppConfiguration.supabase) {
        self.accountID = accountID
        self.client = client
    }

    func clearError() { errorMessage = nil }

    func load() async {
        if !hasLoaded { await refresh() }
    }

    func refresh() async {
        guard !isWorking else { return }
        let requestID = UUID()
        profileRequestID = requestID
        isLoading = true
        clearError()
        defer { if profileRequestID == requestID { isLoading = false } }
        do {
            let transport = try await authenticatedTransport()
            let updated: SpotterProfile? = try await transport.rpc("spotter_get_profile").execute().value
            try verifyAccount()
            guard profileRequestID == requestID else { return }
            applyProfile(updated)
        } catch {
            if profileRequestID == requestID { showError(error, fallback: "Spotter couldn’t load. Try again.") }
        }
    }

    func saveProfile(_ profile: SpotterProfile, adult: Bool = false, waiverVersion: String? = nil) async -> Bool {
        struct Parameters: Encodable { let p_profile: ProfileInput }
        var profile = profile
        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.about = profile.about.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.gymName = profile.gymName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !profile.name.isEmpty, profile.name.unicodeScalars.count <= Self.displayNameLimit,
              profile.about.unicodeScalars.count <= Self.aboutLimit, profile.gymName.unicodeScalars.count <= Self.gymNameLimit else {
            errorMessage = "Use up to \(Self.displayNameLimit) characters for your name, \(Self.aboutLimit) for About, and \(Self.gymNameLimit) for your gym."
            return false
        }
        return await mutation("Your Spotter profile couldn’t be saved. Try again.") {
            let updated: SpotterProfile = try await rpc(
                "spotter_save_profile", params: Parameters(p_profile: .init(profile: profile, adult: adult, waiverVersion: waiverVersion))
            )
            applyProfileMutation(updated)
        }
    }

    func setActive(_ active: Bool) async -> Bool {
        struct Parameters: Encodable { let p_active: Bool }
        return await mutation("Your Spotter status couldn’t be updated. Try again.") {
            let updated: SpotterProfile = try await rpc("spotter_set_active", params: Parameters(p_active: active))
            applyProfileMutation(updated)
        }
    }

    func refreshMembers(gender: String? = nil) async {
        guard profile?.active == true else { return }
        if gender != memberGender { members = [] }
        memberGender = gender
        hasMoreMembers = false
        nextMemberOffset = 0
        await fetchMembers(offset: 0)
    }

    func loadMoreMembers() async {
        guard profile?.active == true, hasMoreMembers, !isLoadingMembers else { return }
        await fetchMembers(offset: nextMemberOffset)
    }

    private func fetchMembers(offset: Int) async {
        struct Parameters: Encodable {
            let p_gender: String?
            let p_offset: Int
        }
        let requestID = UUID()
        membersRequestID = requestID
        isLoadingMembers = true
        defer { if membersRequestID == requestID { isLoadingMembers = false } }
        do {
            let page: [SpotterMember] = try await rpc("spotter_discover", params: Parameters(
                p_gender: memberGender, p_offset: offset
            ))
            guard membersRequestID == requestID else { return }
            var seen = Set<UUID>()
            members = ((offset == 0 ? [] : members) + page).filter { seen.insert($0.id).inserted }
            nextMemberOffset = offset + page.count
            hasMoreMembers = page.count == Self.memberPageSize
        } catch {
            if membersRequestID == requestID { showError(error, fallback: "Spotter matches couldn’t refresh. Try again.") }
        }
    }

    func refreshConnections(quietly: Bool = false) async {
        guard profile?.active == true, !quietly || (!isLoadingConnections && !isWorking) else { return }
        let requestID = UUID()
        connectionsRequestID = requestID
        if !quietly { isLoadingConnections = true }
        defer { if !quietly, connectionsRequestID == requestID { isLoadingConnections = false } }
        do {
            let transport = try await authenticatedTransport()
            let rows: [SpotterConnection] = try await transport.rpc("spotter_connections").execute().value
            try verifyAccount()
            guard connectionsRequestID == requestID, !quietly || !isWorking else { return }
            if connections != rows { connections = rows }
            let accepted = Set(rows.filter { $0.status == .accepted }.map(\.id))
            pendingMessages = pendingMessages.filter { accepted.contains($0.key) }
            if let selectedConversation, !accepted.contains(selectedConversation) { closeConversation() }
        } catch {
            if !quietly, connectionsRequestID == requestID {
                showError(error, fallback: "Spotter connections couldn’t refresh. Try again.")
            }
        }
    }

    func connect(memberID: UUID) async -> Bool {
        struct Parameters: Encodable { let p_member_id: UUID }
        return await mutation("This connection request couldn’t be sent. Try again.") {
            let confirmed: Bool = try await rpc("spotter_connect", params: Parameters(p_member_id: memberID))
            guard confirmed else { throw SpotterError.notConfirmed }
            removeFromDiscover(memberID: memberID)
            await refreshConnections()
            await refreshMembers(gender: memberGender)
        }
    }

    func respond(connectionID: UUID, accept: Bool) async -> Bool {
        struct Parameters: Encodable {
            let p_connection_id: UUID
            let p_accept: Bool
        }
        return await mutation("This connection request couldn’t be updated. Try again.") {
            let confirmed: Bool = try await rpc("spotter_respond", params: Parameters(
                p_connection_id: connectionID, p_accept: accept
            ))
            guard confirmed else { throw SpotterError.notConfirmed }
            invalidateConnectionsRequest()
            connections.removeAll { $0.id == connectionID && $0.status == .pending }
            await refreshConnections()
        }
    }

    func refreshMessages(connectionID: UUID, quietly: Bool = false) async {
        guard profile?.active == true else { return }
        if quietly {
            guard selectedConversation == connectionID, !isLoadingMessages, !isWorking else { return }
        }
        if selectedConversation != connectionID {
            closeConversation()
            selectedConversation = connectionID
        }
        await fetchMessages(connectionID: connectionID, before: nil, quietly: quietly)
    }

    func loadOlderMessages(connectionID: UUID) async {
        guard profile?.active == true, selectedConversation == connectionID, hasOlderMessages,
              !isLoadingMessages, let cursor = messages.first?.createdAt else { return }
        await fetchMessages(connectionID: connectionID, before: cursor)
    }

    func closeConversation() {
        messagesRequestID = UUID()
        selectedConversation = nil
        messages = []
        isLoadingMessages = false
        hasOlderMessages = false
    }

    private func fetchMessages(connectionID: UUID, before: String?, quietly: Bool = false) async {
        struct Parameters: Encodable {
            let p_connection_id: UUID
            let p_before: String?
        }
        let requestID = UUID()
        messagesRequestID = requestID
        if !quietly { isLoadingMessages = true }
        defer { if !quietly, messagesRequestID == requestID { isLoadingMessages = false } }
        do {
            let page: [SpotterMessage] = try await rpc("spotter_messages", params: Parameters(
                p_connection_id: connectionID, p_before: before
            ))
            guard messagesRequestID == requestID, !quietly || !isWorking else { return }
            if quietly {
                mergeRecentMessages(page)
                return
            }
            if before != nil {
                let displayed = Set(messages.map(\.id))
                messages.insert(contentsOf: page.filter { !displayed.contains($0.id) }, at: 0)
            } else {
                messages = page
            }
            hasOlderMessages = page.count == Self.messagePageSize
        } catch {
            guard messagesRequestID == requestID else { return }
            let code = (error as? PostgrestError)?.code
            if client.auth.currentSession?.user.id != accountID || code == "42501" || code == "P0002" {
                closeConversation()
            }
            if !quietly {
                showError(error, fallback: "This conversation couldn’t refresh. Try again.")
            }
        }
    }

    private func mergeRecentMessages(_ page: [SpotterMessage]) {
        guard !page.isEmpty else { return }
        if messages.isEmpty {
            messages = page
            hasOlderMessages = page.count == Self.messagePageSize
            return
        }
        let previous = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        guard page.contains(where: { previous[$0.id] != $0 }) else { return }
        let merged = previous.merging(page.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        // Spotter returns UTC timestamps with a unique microsecond cursor within each conversation.
        messages = merged.values.sorted { $0.createdAt < $1.createdAt }
    }

    func sendMessage(connectionID: UUID, body: String) async -> Bool {
        struct Parameters: Encodable {
            let p_connection_id: UUID
            let p_message_id: UUID
            let p_body: String
        }
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, body.unicodeScalars.count <= Self.messageLimit else {
            errorMessage = "Enter a message of up to \(Self.messageLimit) characters."
            return false
        }
        return await mutation("Your message couldn’t be confirmed. Retry to check or send it.") {
            let pending = pendingMessages[connectionID].flatMap { $0.body == body ? $0 : nil }
                ?? PendingMessage(body: body)
            pendingMessages[connectionID] = pending
            let sent: SpotterMessage = try await rpc("spotter_send_message", params: Parameters(
                p_connection_id: connectionID, p_message_id: pending.id, p_body: body
            ))
            guard sent.id == pending.id, sent.mine else { throw SpotterError.notConfirmed }
            pendingMessages.removeValue(forKey: connectionID)
            guard selectedConversation == connectionID else { return }
            // A read already in flight may represent the state before the send.
            messagesRequestID = UUID()
            isLoadingMessages = false
            if !messages.contains(where: { $0.id == sent.id }) { messages.append(sent) }
        }
    }

    func report(memberID: UUID, reason: String, messageID: UUID? = nil) async -> Bool {
        struct Parameters: Encodable {
            let p_member_id: UUID
            let p_reason: String
            let p_message_id: UUID?
        }
        let reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty, reason.unicodeScalars.count <= Self.reportReasonLimit else {
            errorMessage = "Enter a report reason of up to \(Self.reportReasonLimit) characters."
            return false
        }
        return await mutation("Your report couldn’t be sent. Try again.") {
            let confirmed: Bool = try await rpc("spotter_report", params: Parameters(
                p_member_id: memberID, p_reason: reason, p_message_id: messageID
            ))
            guard confirmed else { throw SpotterError.notConfirmed }
        }
    }

    func block(memberID: UUID) async -> Bool {
        struct Parameters: Encodable { let p_member_id: UUID }
        return await mutation("This member couldn’t be blocked. Try again.") {
            let confirmed: Bool = try await rpc("spotter_block", params: Parameters(p_member_id: memberID))
            guard confirmed else { throw SpotterError.notConfirmed }
            removeFromDiscover(memberID: memberID)
            invalidateConnectionsRequest()
            for connection in connections where connection.member.id == memberID {
                pendingMessages.removeValue(forKey: connection.id)
                if connection.id == selectedConversation { closeConversation() }
            }
            connections.removeAll { $0.member.id == memberID }
            await refreshConnections()
            await refreshMembers(gender: memberGender)
        }
    }

    private func applyProfile(_ updated: SpotterProfile?) {
        let searchChanged = profile?.zip != updated?.zip || profile?.searchArea != updated?.searchArea
            || profile?.radius != updated?.radius
        profile = updated
        hasLoaded = true
        if updated?.active != true || searchChanged {
            membersRequestID = UUID()
            isLoadingMembers = false
            hasMoreMembers = false
            nextMemberOffset = 0
            members = []
        }
        if updated?.active != true {
            invalidateConnectionsRequest()
            connections = []
            pendingMessages = [:]
            closeConversation()
        }
    }

    private func applyProfileMutation(_ updated: SpotterProfile) {
        profileRequestID = UUID()
        isLoading = false
        applyProfile(updated)
    }

    private func removeFromDiscover(memberID: UUID) {
        membersRequestID = UUID()
        isLoadingMembers = false
        hasMoreMembers = false
        members.removeAll { $0.id == memberID }
    }

    private func invalidateConnectionsRequest() {
        connectionsRequestID = UUID()
        isLoadingConnections = false
    }

    private func mutation(_ fallback: String, operation: () async throws -> Void) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        clearError()
        defer { isWorking = false }
        do {
            try await operation()
            return true
        } catch {
            showError(error, fallback: fallback)
            return false
        }
    }

    private func verifyAccount() throws {
        try Task.checkCancellation()
        guard client.auth.currentSession?.user.id == accountID else { throw CancellationError() }
    }

    private func authenticatedTransport() async throws -> PostgrestClient {
        try verifyAccount()
        let session = try await client.auth.session
        try verifyAccount()
        guard session.user.id == accountID else { throw CancellationError() }
        // Pin each RPC to the verified account. The shared SDK client can swap its token on account change.
        let client = client
        let accountID = accountID
        return PostgrestClient(
            url: AppConfiguration.supabaseURL.appendingPathComponent("rest/v1"),
            headers: ["apikey": AppConfiguration.supabasePublishableKey, "Authorization": "Bearer \(session.accessToken)"],
            logger: nil,
            fetch: { request in
                try Task.checkCancellation()
                guard client.auth.currentSession?.user.id == accountID else { throw CancellationError() }
                return try await URLSession.shared.data(for: request)
            }
        )
    }

    private func rpc<Output: Decodable>(_ function: String, params: some Encodable) async throws -> Output {
        let transport = try await authenticatedTransport()
        let value: Output = try await transport.rpc(function, params: params).execute().value
        try verifyAccount()
        return value
    }

    private enum SpotterError: Error { case notConfirmed }

    private func showError(_ error: Error, fallback: String) {
        guard !(error is CancellationError), !Task.isCancelled,
              client.auth.currentSession?.user.id == accountID else { return }
        if let failure = error as? PostgrestError {
            switch failure.code {
            case "PGRST202", "42883":
                errorMessage = "Spotter is temporarily unavailable."
            case "42501", "P0002":
                errorMessage = "This Spotter activity is no longer available."
            default:
                errorMessage = fallback
            }
        } else if let failure = error as? URLError, failure.code == .notConnectedToInternet {
            errorMessage = "Check your internet connection and try again."
        } else {
            errorMessage = fallback
        }
    }
}
