import SwiftUI
import Supabase

private struct MessagingInboxKey: EnvironmentKey {
    static let defaultValue: MessagingInboxStore? = nil
}

extension EnvironmentValues {
    var messagingInbox: MessagingInboxStore? {
        get { self[MessagingInboxKey.self] }
        set { self[MessagingInboxKey.self] = newValue }
    }
}

struct MessageCoachCard: View {
    @ObservedObject var inbox: MessagingInboxStore

    var body: some View {
        NavigationLink {
            MessageConversationView(store: inbox.conversation())
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(FWBFont.title2).foregroundStyle(Color.fwbLime)
                    .frame(width: 46, height: 46)
                    .background(Color.fwbFocusSurface(opacity: 0.1), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Message coach").font(FWBFont.headline.weight(.bold)).foregroundStyle(Color.fwbWarmWhite)
                    Text(inbox.unreadCount > 0 ? "You have a new reply" : "Questions, updates, or a little support.")
                        .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                }
                Spacer(minLength: 0)
                if inbox.unreadCount > 0 { MessageUnreadBadge(count: inbox.unreadCount) }
                Image(systemName: "chevron.right").font(FWBFont.caption.bold()).foregroundStyle(Color.fwbMuted)
            }
            .modifier(FWBCardModifier())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.messageCoach")
        .accessibilityLabel("Message coach, \(inbox.unreadCount) unread messages")
    }
}

struct CoachMessageInboxView: View {
    @ObservedObject var inbox: MessagingInboxStore

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("STAY CONNECTED").font(FWBFont.caption.weight(.bold)).foregroundStyle(Color.fwbLime)
                    Text("Client conversations").font(FWBFont.title.weight(.bold))
                    Text("Messages and replies stay in sync with the website.")
                        .font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
                }.padding(.bottom, 6)
                if let error = inbox.errorMessage {
                    MessageErrorBanner(message: error) { Task { await inbox.refresh() } }
                }
                if inbox.isLoading && !inbox.hasLoaded {
                    ProgressView("Loading conversations…").frame(maxWidth: .infinity).padding(30)
                } else if inbox.items.isEmpty && inbox.errorMessage == nil {
                    FWBEmptyState(icon: "tray", title: "Your inbox is ready",
                        message: "When a client taps Message coach, their conversation will appear here.")
                }
                ForEach(inbox.items) { item in
                    NavigationLink {
                        MessageConversationView(store: inbox.conversation(clientEmail: item.clientEmail, clientName: item.displayName))
                    } label: {
                        MessageInboxRow(item: item)
                    }.buttonStyle(.plain)
                    .accessibilityIdentifier("messaging.thread.\(item.clientEmail)")
                }
            }.padding(16)
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .navigationTitle("Inbox")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await inbox.refresh() }
        .task { await inbox.refresh() }
    }
}

private struct MessageInboxRow: View {
    let item: MessageInboxItem
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(String(item.displayName.prefix(1)).uppercased())
                .font(FWBFont.headline.bold()).foregroundStyle(Color.fwbLime)
                .frame(width: 42, height: 42)
                .background(Color.fwbFocusSurface(opacity: 0.1), in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.displayName).font(FWBFont.headline).foregroundStyle(Color.fwbWarmWhite)
                    Spacer(minLength: 0)
                    if let date = CheckInDateCoding.date(from: item.lastMessageAt) {
                        Text(date, style: .relative).font(FWBFont.caption).foregroundStyle(Color.fwbMuted)
                    }
                }
                Text((item.lastSenderRole == .coach ? "Coach: " : "") + item.lastMessageBody)
                    .font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted).lineLimit(2)
                if item.unreadCount > 0 {
                    Text("\(item.unreadCount) unread").font(FWBFont.caption.weight(.bold)).foregroundStyle(Color.fwbLime)
                }
            }
            if item.unreadCount > 0 { Circle().fill(Color.fwbLime).frame(width: 8, height: 8).padding(.top, 6) }
        }.modifier(FWBCardModifier())
    }
}

struct MessageConversationView: View {
    @ObservedObject var store: MessageConversationStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.clientNavigationTabIsSelected) private var tabIsSelected
    @State private var isVisible = false
    @State private var visibleMessageIDs: Set<Int64> = []
    @State private var historyHeight: CGFloat = 0
    @State private var followsLatest = true
    @State private var didPositionHistory = false
    @State private var sendScrollRequest = 0
    @FocusState private var composerFocused: Bool

    private var isActive: Bool { isVisible && scenePhase == .active && tabIsSelected }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    conversationHeader
                    if store.isLoading && !store.hasLoaded {
                        ProgressView("Loading messages…").frame(maxWidth: .infinity).padding(30)
                    }
                    if let error = store.errorMessage {
                        MessageErrorBanner(message: error) { Task { await store.refresh() } }
                    }
                    if store.hasOlder {
                        Button {
                            let oldestID = store.messages.first?.id
                            Task {
                                await store.loadOlder()
                                if let oldestID { proxy.scrollTo(oldestID, anchor: .top) }
                            }
                        } label: {
                            HStack {
                                if store.isLoadingOlder { ProgressView() }
                                Text(store.isLoadingOlder ? "Loading earlier messages…" : "Load earlier messages")
                            }.frame(maxWidth: .infinity).padding(.vertical, 8)
                        }
                        .disabled(store.isLoadingOlder)
                        .accessibilityIdentifier("messaging.loadEarlier")
                    }
                    if store.hasLoaded && store.messages.isEmpty {
                        FWBEmptyState(icon: "bubble.left.and.bubble.right", title: "No messages yet",
                            message: store.account.isCoach
                                ? "Your client can start a conversation with Message coach."
                                : "Ask a question, share an update, or tell your coach how training is going.")
                    }
                    ForEach(store.messages) { message in
                        MessageBubble(message: message, account: store.account)
                            .id(message.id)
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.preference(key: MessageFramePreference.self,
                                        value: [message.id: geometry.frame(in: .named("message-history"))])
                                }
                            }
                    }
                    Color.clear.frame(height: 1).id("latest-message")
                }.padding(16)
            }
            .coordinateSpace(name: "message-history")
            .background {
                GeometryReader { geometry in
                    Color.clear.onAppear { historyHeight = geometry.size.height }
                        .onChange(of: geometry.size.height) { _, height in historyHeight = height }
                }
            }
            .onPreferenceChange(MessageFramePreference.self) { frames in
                // Lazy stack onAppear can prefetch offscreen rows. Read receipts use
                // viewport intersection so arrivals below the scroll position stay unread.
                visibleMessageIDs = Set(frames.filter { $0.value.maxY > 0 && $0.value.minY < historyHeight }.keys)
                if let lastID = store.messages.last?.id, let frame = frames[lastID] {
                    followsLatest = frame.maxY <= historyHeight + 20 && frame.maxY > 0
                } else if didPositionHistory { followsLatest = false }
                if isActive, let visibleID = visibleMessageIDs.max() {
                    Task { await store.markVisible(throughID: visibleID) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await store.refresh() }
            .onChange(of: store.messages.last?.id) { _, _ in
                // Paging earlier history preserves the newest ID, so it never jumps down.
                if followsLatest || !didPositionHistory {
                    proxy.scrollTo("latest-message", anchor: .bottom)
                    if !store.messages.isEmpty { didPositionHistory = true }
                }
            }
            .onChange(of: sendScrollRequest) { _, _ in proxy.scrollTo("latest-message", anchor: .bottom) }
            .onAppear { proxy.scrollTo("latest-message", anchor: .bottom) }
            .onChange(of: composerFocused) { _, focused in
                if focused { proxy.scrollTo("latest-message", anchor: .bottom) }
            }
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .navigationTitle(store.account.isCoach ? store.title : "Message coach")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .task(id: isActive) {
            guard isActive else { return }
            await store.refresh()
            if let visibleID = visibleMessageIDs.max() { await store.markVisible(throughID: visibleID) }
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 10_000_000_000) } catch { return }
                guard !Task.isCancelled else { return }
                await store.refresh()
                if let visibleID = visibleMessageIDs.max() { await store.markVisible(throughID: visibleID) }
                await store.retryReadStatus()
            }
        }
    }

    private var conversationHeader: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "bubble.left.and.bubble.right.fill").font(FWBFont.title2).foregroundStyle(Color.fwbLime)
            VStack(alignment: .leading, spacing: 4) {
                Text(store.account.isCoach ? "Your conversation with \(store.title)" : "A direct line to your coach")
                    .font(FWBFont.headline)
                Text("Pick up this conversation in the app or on the website.")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            }
        }.padding(.bottom, 10)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = store.sendError {
                Text(error).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
                    .accessibilityIdentifier("messaging.sendError")
            }
            if let error = store.readError {
                Text(error).font(FWBFont.caption).foregroundStyle(Color.fwbMuted)
            }
            if store.account.isCoach && store.hasLoaded && store.messages.isEmpty {
                Text("Replies will be available after your client sends a message.")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted).padding(.vertical, 6)
            } else {
                HStack(alignment: .bottom, spacing: 10) {
                    TextField(store.account.isCoach ? "Write a reply…" : "Message your coach…", text: $store.draft, axis: .vertical)
                        .lineLimit(1...5).font(FWBFont.body).padding(12)
                        .background(Color.fwbBackground, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.fwbLine))
                        .focused($composerFocused)
                        .disabled(store.isSending || store.pendingRequestID != nil)
                        .accessibilityIdentifier("messaging.composer")
                    Button {
                        composerFocused = false
                        Task {
                            await store.send()
                            if store.sendError == nil { sendScrollRequest += 1 }
                        }
                    } label: {
                        Group {
                            if store.isSending { ProgressView().tint(.black) }
                            else { Image(systemName: store.pendingRequestID == nil ? "arrow.up" : "arrow.clockwise").font(FWBFont.headline.bold()) }
                        }
                        .frame(width: 46, height: 46)
                        .foregroundStyle(.black)
                        .background(Color.fwbAccentFill.opacity(store.canSend ? 1 : 0.4), in: Circle())
                    }
                    .disabled(!store.canSend)
                    .accessibilityLabel(store.pendingRequestID == nil ? "Send message" : "Retry sending message")
                    .accessibilityIdentifier("messaging.send")
                }
                if store.characterCount > 3_500 {
                    Text("\(store.characterCount) / \(MessageConversationStore.messageLimit)")
                        .font(FWBFont.caption)
                        .foregroundStyle(store.characterCount > MessageConversationStore.messageLimit ? Color.fwbRed : Color.fwbMuted)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.fwbCard)
        .overlay(alignment: .top) { Color.fwbLine.frame(height: 1) }
    }
}

private struct MessageFramePreference: PreferenceKey {
    static var defaultValue: [Int64: CGRect] = [:]
    static func reduce(value: inout [Int64: CGRect], nextValue: () -> [Int64: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct MessageWebLink {
    let range: Range<String.Index>
    let url: URL

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func detect(in text: String) -> [Self] {
        let matches = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        return matches.compactMap { match in
            guard let range = Range(match.range, in: text), let url = match.url,
                  let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = url.host, !host.isEmpty else { return nil }
            return Self(range: range, url: url)
        }
    }

    var isWeeklyCoachingNote: Bool {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == "gruntr.app",
              url.port == nil, url.user == nil, url.password == nil,
              ["/weekly-coaching", "/weekly-coaching.html"].contains(url.path) else { return false }
        let weeks = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "week" } ?? []
        return weeks.isEmpty || (weeks.count == 1 &&
            weeks[0].value?.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil)
    }
}

private struct MessageBodyText: View {
    let text: String
    let links: [MessageWebLink]

    var body: some View {
        if links.isEmpty {
            Text(text).textSelection(.enabled)
        } else {
            Text(linkedText)
        }
    }

    private var linkedText: AttributedString {
        var attributed = AttributedString(text)
        for link in links {
            if let range = Range(link.range, in: attributed) {
                attributed[range].link = link.url
            }
        }
        return attributed
    }
}

private struct MessageBubble: View {
    let message: CoachMessage
    let account: SignedInAccount

    private var isOwn: Bool { message.senderUserID == account.id }

    private var recapLinkRange: Range<String.Index>? {
        guard !account.isCoach, !isOwn, message.senderRole == .coach else { return nil }
        return message.body.range(
            of: #"(?<!\S)https://gruntr\.app/workout-unwrapped\.html(?=\s|$)"#,
            options: .regularExpression
        )
    }

    var body: some View {
        let links = MessageWebLink.detect(in: message.body)
        let report = !account.isCoach && !isOwn && message.senderRole == .coach
            ? links.first(where: \.isWeeklyCoachingNote) : nil
        let recap = recapLinkRange
        HStack {
            if isOwn { Spacer(minLength: 36) }
            VStack(alignment: .leading, spacing: 7) {
                if let report {
                    messageText(String(message.body[..<report.range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
                    Link(destination: report.url) {
                        Label("View your Weekly Coaching Note", systemImage: "arrow.up.right")
                            .font(FWBFont.body.weight(.semibold))
                            .foregroundStyle(Color.fwbActionTint)
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("messaging.weeklyCoachingNote")
                    messageText(String(message.body[report.range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines))
                } else if let range = recap {
                    messageText(String(message.body[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
                    NavigationLink {
                        WorkoutUnwrappedView(account: account)
                    } label: {
                        Label("View your Workout Unwrapped", systemImage: "trophy")
                            .font(FWBFont.body.weight(.semibold))
                            .foregroundStyle(Color.fwbActionTint)
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("messaging.workoutUnwrapped")
                    messageText(String(message.body[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines))
                } else {
                    MessageBodyText(text: message.body, links: links)
                        .font(FWBFont.body)
                        .tint(Color.fwbActionTint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 5) {
                    Text(isOwn ? "You · \(message.senderRole.title)" : message.senderRole.title)
                    if let date = message.date {
                        Text("·")
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                    }
                }.font(FWBFont.caption).foregroundStyle(Color.fwbMuted)
            }
            .padding(13)
            .background(isOwn ? Color.fwbFocusSurface(opacity: 0.12) : Color.fwbCard, in: RoundedRectangle(cornerRadius: 17))
            .overlay(RoundedRectangle(cornerRadius: 17).stroke(isOwn ? Color.fwbLime.opacity(0.35) : Color.fwbLine))
            if !isOwn { Spacer(minLength: 36) }
        }.accessibilityElement(children: recap == nil && links.isEmpty ? .combine : .contain)
    }

    @ViewBuilder
    private func messageText(_ text: String) -> some View {
        if !text.isEmpty {
            MessageBodyText(text: text, links: MessageWebLink.detect(in: text))
                .font(FWBFont.body)
                .tint(Color.fwbActionTint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct MessageUnreadBadge: View {
    let count: Int
    var body: some View {
        Text(count > 99 ? "99+" : "\(count)").font(FWBFont.caption.weight(.bold))
            .foregroundStyle(.black).padding(.horizontal, 8).padding(.vertical, 5)
            .background(Color.fwbAccentFill, in: Capsule())
    }
}

private struct MessageErrorBanner: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
            Button("Try again", action: retry).font(FWBFont.footnote.weight(.semibold))
        }.frame(maxWidth: .infinity, alignment: .leading).modifier(FWBCardModifier())
    }
}

struct UnreadMessageCountBadge: View {
    let count: Int

    var body: some View {
        Text(count > 99 ? "99+" : String(count))
            .font(FWBFont.sized(9).weight(.black))
            .foregroundStyle(Color.fwbBrandPrimaryInk)
            .lineLimit(1)
            .frame(minWidth: 17, minHeight: 17)
            .padding(.horizontal, count > 9 ? 2 : 0)
            .background(Color.fwbAccentFill, in: Capsule())
            .overlay { Capsule().strokeBorder(Color.fwbBackground, lineWidth: 1) }
            .accessibilityHidden(true)
    }
}

struct SocialMessagesView: View {
    @ObservedObject var coachMessages: MessagingInboxStore
    @State private var contacts: [SquadMessageContact] = []
    @State private var isLoading = true
    @State private var loadFailed = false
    @State private var contactsRead = UUID()

    private var repository: SupabaseMessagingRepository {
        SupabaseMessagingRepository(accountID: coachMessages.account.id)
    }

    var body: some View {
        SquadRequestsInbox(account: coachMessages.account, onRefresh: refresh) {
            Section {
                NavigationLink {
                    MessageConversationView(store: coachMessages.conversation())
                } label: {
                    Label("GRUNTR Admin", systemImage: "message")
                        .badge(coachMessages.unreadCount)
                }
            }

            Section("Squad") {
                if isLoading {
                    ProgressView()
                } else if loadFailed {
                    Button("Couldn’t load Squad. Try again.") { Task { await load() } }
                } else if contacts.isEmpty {
                    Text("Accepted Squad members will appear here.")
                        .foregroundStyle(Color.fwbMuted)
                }

                ForEach(contacts) { contact in
                    NavigationLink {
                        SquadMessageThreadView(contact: contact, repository: repository, inbox: coachMessages)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(contact.name).font(FWBFont.headline)
                            Text(contact.preview ?? "Start a conversation")
                                .foregroundStyle(Color.fwbMuted)
                                .font(FWBFont.subheadline)
                                .lineLimit(1)
                        }
                    }
                    .badge(coachMessages.squadUnreadCounts[contact.id, default: 0])
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.fwbBackground)
        .fwbInlinePageTitle(Text("Messages"))
        .task {
            await coachMessages.restorePrefetchedMessages()
            await refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: .fwbSquadRelationshipChanged)) { update in
            guard update.object as? UUID == coachMessages.account.id else { return }
            Task { await load() }
        }
    }

    private func refresh() async {
        async let contacts: Void = load()
        async let counts: Void = coachMessages.refresh()
        _ = await (contacts, counts)
    }

    private func load() async {
        let read = UUID()
        contactsRead = read
        defer { if contactsRead == read { isLoading = false } }
        do {
            let members = try await repository.squadContacts()
            guard !Task.isCancelled, contactsRead == read else { return }
            contacts = members
            loadFailed = false
        } catch {
            guard !Task.isCancelled, contactsRead == read else { return }
            contacts = []
            loadFailed = true
        }
    }
}

private struct SquadMessageThreadView: View {
    let contact: SquadMessageContact
    let repository: SupabaseMessagingRepository
    let inbox: MessagingInboxStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.clientNavigationTabIsSelected) private var tabIsSelected
    @State private var messages: [SquadMessage] = []
    @State private var draft = ""
    @State private var pending: (body: String, id: UUID)?
    @State private var errorText = ""
    @State private var isLoaded = false
    @State private var sending = false
    @State private var isRefreshing = false
    @State private var hasEarlier = false
    @State private var fetchedLatest: Int64?
    @State private var scrollToLatest = 0
    @State private var isVisible = false
    @State private var historyHeight: CGFloat = 0
    @State private var visibleIncomingID: Int64?
    @State private var readThroughID: Int64 = 0
    @State private var isMarkingRead = false

    private var cleanDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isActive: Bool { isVisible && scenePhase == .active && tabIsSelected }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if hasEarlier {
                            Button("Load earlier messages") { Task { await refresh(before: messages.first?.id) } }
                                .disabled(isRefreshing)
                        }
                        if messages.isEmpty && isLoaded {
                            Text("Say hello to start the conversation.")
                                .foregroundStyle(Color.fwbMuted)
                        }
                        ForEach(messages) { message in
                            bubble(message)
                                .id(message.id)
                                .background {
                                    if message.senderID != repository.accountID {
                                        GeometryReader { geometry in
                                            Color.clear.preference(key: MessageFramePreference.self,
                                                value: [message.id: geometry.frame(in: .named("squad-message-history"))])
                                        }
                                    }
                                }
                        }
                    }
                    .padding(16)
                }
                .coordinateSpace(name: "squad-message-history")
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.size.height
                } action: { height in
                    historyHeight = height
                }
                .onPreferenceChange(MessageFramePreference.self) { frames in
                    visibleIncomingID = frames.filter { $0.value.maxY > 0 && $0.value.minY < historyHeight }.keys.max()
                }
                .onChange(of: visibleIncomingID) {
                    Task { await markVisibleMessagesRead() }
                }
                .onChange(of: scrollToLatest) {
                    if let latest = messages.last { proxy.scrollTo(latest.id, anchor: .bottom) }
                }
                .refreshable { await refresh() }
            }
            if !errorText.isEmpty {
                Text(errorText)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
            }
            composer
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .fwbInlinePageTitle(Text(contact.name))
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .task(id: isActive) {
            guard isActive else { return }
            if !isLoaded, let page = inbox.prefetchedMessages(for: contact.id), !page.isEmpty {
                merge(page)
                hasEarlier = page.count == 50
                fetchedLatest = page.map(\.id).max()
                isLoaded = true
                scrollToLatest += 1
            }
            await refresh()
            await markVisibleMessagesRead()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(12)) } catch { return }
                await refresh()
                await markVisibleMessagesRead()
            }
        }
    }

    private func markVisibleMessagesRead() async {
        guard !isMarkingRead else { return }
        isMarkingRead = true
        defer { isMarkingRead = false }
        while isActive, !Task.isCancelled, let visibleIncomingID, visibleIncomingID > readThroughID {
            do {
                try await inbox.markSquadRead(connectionID: contact.id, throughID: visibleIncomingID)
                readThroughID = visibleIncomingID
            } catch {
                return
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Message…", text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .padding(10)
                .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 18))
                .disabled(sending || !isLoaded)
            Button {
                Task { await send() }
            } label: {
                Image(systemName: "arrow.up")
                    .font(FWBFont.headline)
                    .frame(width: 44, height: 44)
                    .foregroundStyle(Color.fwbBrandPrimaryInk)
                    .background(Color.fwbAccentFill, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(sending || isRefreshing || !isLoaded || cleanDraft.isEmpty || cleanDraft.unicodeScalars.count > 4000)
            .accessibilityLabel("Send message")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.fwbBackground)
    }

    private func bubble(_ message: SquadMessage) -> some View {
        let own = message.senderID == repository.accountID
        let links = MessageWebLink.detect(in: message.body)
        return VStack(alignment: .leading, spacing: 4) {
            MessageBodyText(text: message.body, links: links)
                .tint(own ? Color.fwbBrandPrimaryInk : Color.fwbActionTint)
            if let date = CheckInDateCoding.date(from: message.createdAt) {
                Text(date.formatted(date: .omitted, time: .shortened)).font(FWBFont.caption)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .foregroundStyle(own ? Color.fwbBrandPrimaryInk : Color.fwbHeading)
        .background(own ? Color.fwbAccentFill : Color.fwbCard, in: RoundedRectangle(cornerRadius: 17))
        .frame(maxWidth: .infinity, alignment: own ? .trailing : .leading)
        .accessibilityElement(children: links.isEmpty ? .ignore : .contain)
        .accessibilityLabel(Text(links.isEmpty ? "\(own ? "You" : contact.name): \(message.body)" : (own ? "You" : contact.name)))
    }

    private func refresh(before: Int64? = nil) async {
        guard !isRefreshing, !sending else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            var page = try await repository.squadHistory(connectionID: contact.id, before: before)
            if !isLoaded || before != nil { hasEarlier = page.count == 50 }
            var incoming = page
            while before == nil, let fetchedLatest, page.count == 50,
                  let earliest = page.last?.id, earliest > fetchedLatest {
                page = try await repository.squadHistory(connectionID: contact.id, before: earliest)
                incoming += page
            }
            guard !Task.isCancelled else { return }
            if before == nil {
                fetchedLatest = max(fetchedLatest ?? 0, incoming.map(\.id).max() ?? 0)
            }
            let initialLoad = !isLoaded
            merge(incoming)
            isLoaded = true
            if pending == nil { errorText = "" }
            if initialLoad { scrollToLatest += 1 }
        } catch {
            guard !Task.isCancelled else { return }
            handleFailure(error, fallback: "Couldn’t refresh the conversation. Pull down to try again.")
        }
    }

    private func send() async {
        let body = cleanDraft
        guard isLoaded, !isRefreshing, !sending, !body.isEmpty else { return }
        let id = pending.flatMap { $0.body == body ? $0.id : nil } ?? UUID()
        pending = (body, id)
        sending = true
        defer { sending = false }
        do {
            let message = try await repository.squadSend(connectionID: contact.id, body: body, requestID: id)
            merge([message])
            draft = ""
            pending = nil
            errorText = ""
            scrollToLatest += 1
        } catch {
            handleFailure(error, fallback: "Couldn’t confirm delivery. Try Send again.")
        }
    }

    private func merge(_ incoming: [SquadMessage]) {
        messages = Dictionary(messages.map { ($0.id, $0) } + incoming.map { ($0.id, $0) },
                              uniquingKeysWith: { _, latest in latest }).values.sorted { $0.id < $1.id }
    }

    private func handleFailure(_ error: Error, fallback: String) {
        if (error as? PostgrestError)?.code == "42501" {
            messages = []
            hasEarlier = false
            isLoaded = false
            pending = nil
            draft = ""
            fetchedLatest = nil
            errorText = "This conversation is unavailable."
        } else {
            errorText = fallback
        }
    }
}
