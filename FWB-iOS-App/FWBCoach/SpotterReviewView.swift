import SwiftUI

struct SpotterReviewDockHiddenKey: PreferenceKey {
    static var defaultValue: Bool { false }

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

struct SpotterView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.clientNavigationTabIsSelected) private var isSelectedTab
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store: SpotterStore
    private var duoLayout = ClientDuoLayout()
    @State private var stage = Stage.welcome
    @State private var draft = SpotterProfile()
    @State private var editingProfile = false
    @State private var confirmsAdult = false
    @State private var showsWaiver = false
    @State private var agreesToWaiver = false
    @State private var section = Section.discover
    @State private var memberIndex = 0
    @State private var partnerGender = PartnerGender.everyone
    @State private var selectedChatID: UUID?
    @State private var message = ""
    @State private var reportTarget: ReportTarget?
    @State private var reportReason = "Harassment"
    @State private var reportDetails = ""
    @State private var blockTarget: SpotterMember?
    @State private var confirmsPause = false
    @State private var notice: String?
    private let previewMode: Bool

    @MainActor
    init(account: SignedInAccount, previewMode: Bool = false) {
        _store = StateObject(wrappedValue: SpotterStore(accountID: account.id))
        self.previewMode = previewMode
    }

    var body: some View {
        duoLayout.measuring(scrollContent)
        .observesClientTabDockScroll(isEnabled: stage == .browse)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.fwbCanvas.ignoresSafeArea())
        .navigationTitle("Spotter")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
        .tint(Color.fwbFocus)
        .preference(key: SpotterReviewDockHiddenKey.self, value: stage.isEnrolling)
        .task(id: isSelectedTab) {
            guard isSelectedTab, !previewMode else { return }
            await loadProfile()
        }
        .task(id: contentLoad) {
            guard contentLoad.active else { return }
            await loadCurrentSection()
        }
        .task(id: liveUpdates) {
            if let updates = liveUpdates { await pollIncomingActivity(updates) }
        }
        .refreshable {
            guard !previewMode else { return }
            await loadProfile()
            await loadCurrentSection()
        }
        .onChange(of: store.members.map(\.id)) { _, ids in
            memberIndex = min(memberIndex, max(0, ids.count - 1))
        }
        .onChange(of: partnerGender) { _, _ in memberIndex = 0 }
        .onChange(of: store.connections) { _, connections in
            if let selectedChatID,
               !connections.contains(where: { $0.id == selectedChatID && $0.status == .accepted }) {
                closeChat()
            }
        }
        .sheet(isPresented: $showsWaiver) { waiver }
        .sheet(item: $reportTarget) { target in reportSheet(target) }
        .confirmationDialog(
            "Block this member?",
            isPresented: Binding(get: { blockTarget != nil }, set: { if !$0 { blockTarget = nil } }),
            titleVisibility: .visible, presenting: blockTarget
        ) { member in
            Button("Block \(member.name)", role: .destructive) { block(member) }
        } message: { _ in
            Text("This member will be removed from your matches, requests, and chats.")
        }
        .confirmationDialog("Pause Spotter?", isPresented: $confirmsPause, titleVisibility: .visible) {
            Button("Pause Spotter", role: .destructive) { changeActive(false) }
        } message: {
            Text("Your profile will be hidden from discovery until you resume.")
        }
    }

    private var scrollContent: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Color.clear.frame(height: 0).id("spotter.top").accessibilityHidden(true)
                    if previewMode {
                        note("Sign in to use Spotter.")
                    } else if store.hasLoaded {
                        statusMessages
                        stageContent
                    } else if store.isLoading {
                        ProgressView("Loading Spotter…")
                    } else if store.errorMessage != nil {
                        statusMessages
                        Button("Retry") { Task { await loadProfile() } }
                            .buttonStyle(FWBPrimaryButtonStyle())
                    } else {
                        ProgressView("Loading Spotter…")
                    }
                }
                .frame(maxWidth: stage == .browse && duoLayout.showsColumns ? 900 : 520)
                .padding(FWBLayout.pagePadding)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .onChange(of: stage) { _, _ in proxy.scrollTo("spotter.top", anchor: .top) }
            .onChange(of: section) { _, _ in proxy.scrollTo("spotter.top", anchor: .top) }
        }
    }

    @ViewBuilder
    private var stageContent: some View {
        switch stage {
        case .welcome: welcome
        case .age: ageGate
        case .setup(let step): setup(step)
        case .activated: activation
        case .paused: paused
        case .browse: browse
        }
    }

    @ViewBuilder
    private var statusMessages: some View {
        if let error = store.errorMessage {
            Text(error).font(FWBFont.subheadline).foregroundStyle(Color.fwbRed)
                .accessibilityIdentifier("spotter.error")
        }
        if let notice {
            Text(notice).font(FWBFont.subheadline).foregroundStyle(Color.fwbSuccessText)
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Find a workout partner", icon: "person.2.fill")
            Text("Find someone who shares your training goals, schedule, and gym preferences.")
            Button("Get started") {
                draft = SpotterProfile()
                editingProfile = false
                confirmsAdult = false
                open(.age)
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .accessibilityIdentifier("spotter.beginSetup")
        }
    }

    private var ageGate: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Confirm your age", icon: "person.crop.circle.badge.checkmark")
            Text("Spotter is for adults 18 and older.")
            Toggle("I’m 18 or older", isOn: $confirmsAdult)
                .accessibilityIdentifier("spotter.age.confirm")
            Button("Continue") { open(.setup(.goals)) }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(!confirmsAdult)
                .accessibilityIdentifier("spotter.age.continue")
            backButton { open(.welcome) }
        }
    }

    private func setup(_ step: Step) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text("Step \(step.rawValue + 1) of \(Step.allCases.count)")
                    .font(FWBFont.footnote.weight(.semibold))
                HStack(spacing: 5) {
                    ForEach(Step.allCases, id: \.self) { segment in
                        Capsule()
                            .fill(segment.rawValue <= step.rawValue ? Color.fwbBrandPrimary : Color.fwbSurfaceRaised)
                            .frame(height: 4)
                    }
                    .accessibilityHidden(true)
                }
            }

            heading(step.title, icon: step.icon)
                .accessibilityIdentifier("spotter.setup.title")
            setupFields(step)

            Button(step == .profile ? (editingProfile ? "Save profile" : "Review waiver") : "Continue") {
                if let next = Step(rawValue: step.rawValue + 1) {
                    open(.setup(next))
                } else if editingProfile {
                    saveProfile()
                } else {
                    agreesToWaiver = false
                    showsWaiver = true
                }
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(!isComplete(step) || store.isWorking)
            .accessibilityIdentifier("spotter.setup.continue")

            backButton {
                if let previous = Step(rawValue: step.rawValue - 1) {
                    open(.setup(previous))
                } else {
                    open(editingProfile ? profileStage : .age)
                }
            }
        }
    }

    @ViewBuilder
    private func setupFields(_ step: Step) -> some View {
        switch step {
        case .goals:
            multiChoice(["Build strength", "Gain muscle", "Improve endurance", "Stay consistent", "Improve overall fitness", "Manage weight"], selection: $draft.goals)
        case .preferences:
            multiChoice(["Accountability", "A regular workout buddy", "Shared motivation", "Learning from each other"], selection: $draft.preferences)
        case .availability:
            multiChoice(["Weekday mornings", "Weekday afternoons", "Weekday evenings", "Weekend mornings", "Weekend afternoons", "Weekend evenings"], selection: $draft.availability)
        case .level:
            singleChoice(["Beginner", "Intermediate", "Advanced"], selection: $draft.level)
        case .gym:
            singleChoice(["I have a gym membership", "I’m open to any gym", "Home or outdoors"], selection: $draft.gym)
            if draft.gym == "I have a gym membership" {
                TextField("Gym name (optional)", text: $draft.gymName)
                    .textFieldStyle(.roundedBorder)
                Toggle("Open to a different gym", isOn: $draft.otherGym)
            }
        case .location:
            TextField("Training ZIP code", text: $draft.zip)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("spotter.setup.zip")
            note("Your ZIP code is used for matching and hidden from other members.")
            Picker("Search coverage", selection: $draft.searchArea) {
                Text("Same ZIP").tag("same_zip")
                Text("Radius").tag("radius")
            }
            .pickerStyle(.segmented)
            if draft.searchArea == "radius" {
                Picker("Search radius", selection: $draft.radius) {
                    ForEach(Self.radii, id: \.self) { miles in Text("\(miles) miles").tag(miles) }
                }
                note("Approximate distance from your training ZIP.")
            }
        case .frequency:
            singleChoice(["1 session", "2 sessions", "3 sessions", "4 or more sessions"], selection: $draft.frequency)
        case .profile:
            TextField("Display name", text: $draft.name)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("spotter.setup.name")
            Picker("Gender", selection: $draft.gender) {
                Text("Prefer not to say").tag("undisclosed")
                Text("Woman").tag("woman")
                Text("Man").tag("man")
                Text("Nonbinary").tag("nonbinary")
            }
            .pickerStyle(.menu)
            TextField("About you (optional)", text: $draft.about, axis: .vertical)
                .lineLimit(2...3)
                .textFieldStyle(.roundedBorder)
        }
    }

    private var waiver: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    heading("Spotter liability waiver", icon: "doc.text")
                    Text("Meeting and exercising with other members is voluntary and involves risks, including injury. Spotter connects members. You decide where, how, and with whom you train.")
                    Text("To the extent permitted by law, you assume those risks and release GRUNTR from claims arising from your voluntary participation in workouts or meetups you arrange through Spotter.")
                    Toggle("I have read and agree to the Spotter waiver.", isOn: $agreesToWaiver)
                        .accessibilityIdentifier("spotter.waiver.agree")
                    statusMessages
                    Button("Agree and activate") { saveProfile() }
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .disabled(!agreesToWaiver || !confirmsAdult || store.isWorking)
                        .accessibilityIdentifier("spotter.waiver.activate")
                }
                .frame(maxWidth: 520)
                .padding(FWBLayout.pagePadding)
                .frame(maxWidth: .infinity)
            }
            .background(Color.fwbCanvas.ignoresSafeArea())
            .navigationTitle("Waiver")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showsWaiver = false }.disabled(store.isWorking)
                }
            }
        }
        .interactiveDismissDisabled(store.isWorking)
    }

    private var activation: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Your profile is ready", icon: "person.crop.circle.badge.checkmark")
            Button("Browse profiles") { open(.browse) }
                .buttonStyle(FWBPrimaryButtonStyle())
                .accessibilityIdentifier("spotter.activation.browse")
        }
    }

    private var paused: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("Your profile is paused", icon: "pause.circle")
            note("Other members can’t find your profile in discovery.")
            Button("Resume Spotter") { changeActive(true) }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(store.isWorking)
                .accessibilityIdentifier("spotter.resume")
            Button("Edit profile", action: editProfile)
                .buttonStyle(FWBSecondaryButtonStyle())
                .disabled(store.isWorking)
        }
    }

    private var browse: some View {
        VStack(alignment: .leading, spacing: 16) {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 4))
                : AnyLayout(HStackLayout(spacing: 4))
            layout {
                ForEach(Section.allCases) { tab in
                    Button {
                        section = tab
                        notice = nil
                        store.clearError()
                    } label: {
                        Text(tab.rawValue)
                            .font(FWBFont.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(section == tab ? Color.fwbBrandPrimaryInk : Color.fwbWarmWhite)
                            .background(section == tab ? Color.fwbBrandPrimary : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(section == tab ? .isSelected : [])
                    .accessibilityIdentifier("spotter.tab.\(tab.rawValue.lowercased())")
                }
            }
            .padding(4)
            .background(Color.fwbSurfaceRaised, in: RoundedRectangle(cornerRadius: 16))
            Menu {
                Button("Edit profile", action: editProfile)
                Button("Pause Spotter") { confirmsPause = true }
                Link("Spotter support", destination: AppConfiguration.supportURL)
            } label: {
                Label("My profile", systemImage: "person.crop.circle")
                    .font(FWBFont.subheadline.weight(.semibold))
            }
            .disabled(store.isWorking)
            .accessibilityIdentifier("spotter.profile")
            switch section {
            case .discover: discover
            case .requests: requests
            case .chats: chats
            }
        }
    }

    private var discover: some View {
        let layout = duoLayout.showsColumns
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        return layout {
            discoverFilters.frame(maxWidth: duoLayout.showsColumns ? 225 : .infinity, alignment: .leading)
            discoverResults.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var discoverFilters: some View {
        VStack(alignment: .leading, spacing: 12) {
            Menu {
                Button("Same ZIP") { changeSearchCoverage("same_zip") }
                ForEach(Self.radii, id: \.self) { radius in
                    Button("Within \(radius) miles") { changeSearchCoverage("radius", radius: radius) }
                }
            } label: {
                Label(store.profile?.searchArea == "radius" ? "Within \(store.profile?.radius ?? 5) miles" : "Same ZIP",
                      systemImage: "location.circle")
            }
            .disabled(store.isWorking)
            .accessibilityIdentifier("spotter.discover.coverage")

            if store.profile?.searchArea == "radius" {
                note("Approximate distance from your training ZIP.")
            }
            Picker("Partner gender", selection: $partnerGender) {
                ForEach(PartnerGender.allCases) { gender in Text(gender.title).tag(gender) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("spotter.discover.gender")
        }
    }

    private var discoverResults: some View {
        let members = store.members
        return VStack(alignment: .leading, spacing: 12) {
            if store.isLoadingMembers && members.isEmpty {
                ProgressView("Finding partners…")
            } else if members.isEmpty {
                note("No profiles match these filters.")
                Button("Refresh matches") { Task { await store.refreshMembers(gender: partnerGender.filter) } }
                    .buttonStyle(FWBSecondaryButtonStyle())
            } else {
                let member = members[min(memberIndex, members.count - 1)]
                memberCard(member)
                    .contentShape(Rectangle())
                    .simultaneousGesture(DragGesture(minimumDistance: 34).onEnded { gesture in
                        guard abs(gesture.translation.width) > abs(gesture.translation.height) else { return }
                        browseProfile(gesture.translation.width < 0 ? 1 : -1)
                    })
                partnerAction(member)
                HStack {
                    Button("Previous") { browseProfile(-1) }
                        .disabled(memberIndex == 0)
                        .accessibilityIdentifier("spotter.discover.previous")
                    Spacer()
                    Button("Next") { browseProfile(1) }
                        .disabled(memberIndex >= members.count - 1 && !store.hasMoreMembers)
                        .accessibilityIdentifier("spotter.discover.next")
                }
                .font(FWBFont.subheadline.weight(.semibold))
                .frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder
    private func partnerAction(_ member: SpotterMember) -> some View {
        if let connection = store.connections.first(where: { $0.member.id == member.id }) {
            if connection.status == .accepted {
                Button("Open chat") { openChat(connection.id) }.buttonStyle(FWBPrimaryButtonStyle())
            } else if connection.direction == .incoming {
                Button("View request") { section = .requests }.buttonStyle(FWBPrimaryButtonStyle())
            } else {
                note("Request sent")
            }
        } else {
            Button("Connect") {
                Task {
                    if await store.connect(memberID: member.id) { notice = "Request sent." }
                }
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(store.isWorking)
            .accessibilityIdentifier("spotter.discover.connect")
        }
    }

    private var requests: some View {
        let pending = store.connections.filter { $0.status == .pending }
        return VStack(alignment: .leading, spacing: 12) {
            heading("Incoming", icon: "tray")
            if store.isLoadingConnections && pending.isEmpty {
                ProgressView("Loading requests…")
            } else {
                let incoming = pending.filter { $0.direction == .incoming }
                if incoming.isEmpty { note("No incoming requests.") }
                ForEach(incoming) { connection in
                    memberCard(connection.member)
                    Button("Accept") { respond(to: connection, accept: true) }
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .disabled(store.isWorking)
                        .accessibilityIdentifier("spotter.requests.accept")
                    Button("Decline") { respond(to: connection, accept: false) }
                        .buttonStyle(FWBSecondaryButtonStyle())
                        .disabled(store.isWorking)
                        .accessibilityIdentifier("spotter.requests.decline")
                }
            }

            FWBRule()
            heading("Sent", icon: "paperplane")
            let outgoing = pending.filter { $0.direction == .outgoing }
            if outgoing.isEmpty { note("No outgoing requests.") }
            ForEach(outgoing) { connection in
                Label(connection.member.name, systemImage: "clock")
                    .foregroundStyle(Color.fwbWarmWhite)
            }
            Button("Refresh requests") { Task { await store.refreshConnections() } }
                .disabled(store.isLoadingConnections)
        }
    }

    @ViewBuilder
    private var chats: some View {
        let accepted = store.connections.filter { $0.status == .accepted }
        let selected = accepted.first { $0.id == selectedChatID }
        if duoLayout.showsColumns {
            HStack(alignment: .top, spacing: 24) {
                chatList(accepted).frame(maxWidth: 245, alignment: .leading)
                VStack(alignment: .leading) {
                    if let selected { conversation(selected) }
                    else if !accepted.isEmpty { note("Choose a conversation.") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if let selected {
            VStack(alignment: .leading, spacing: 10) {
                Button("All chats", action: closeChat)
                conversation(selected)
            }
        } else {
            chatList(accepted)
        }
    }

    private func chatList(_ accepted: [SpotterConnection]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Chats", icon: "bubble.left.and.bubble.right")
            if accepted.isEmpty {
                if store.isLoadingConnections {
                    ProgressView("Loading chats…")
                } else {
                    note("Chats open after a connection is accepted.")
                }
            }
            ForEach(accepted) { connection in
                Button { openChat(connection.id) } label: {
                    Label(connection.member.name, systemImage: "person.crop.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(FWBSecondaryButtonStyle())
                .accessibilityAddTraits(connection.id == selectedChatID ? .isSelected : [])
            }
            Button("Refresh chats") { Task { await store.refreshConnections() } }
                .disabled(store.isLoadingConnections)
        }
    }

    private func conversation(_ connection: SpotterConnection) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                heading(connection.member.name, icon: "bubble.left.and.bubble.right")
                Spacer()
                moderationMenu(connection.member)
            }
            if store.hasOlderMessages {
                Button("Load earlier messages") { Task { await store.loadOlderMessages(connectionID: connection.id) } }
                    .disabled(store.isLoadingMessages)
            }
            if store.isLoadingMessages && store.messages.isEmpty {
                ProgressView("Loading messages…")
            } else if store.messages.isEmpty {
                note("No messages yet.")
            }
            ForEach(store.messages) { item in
                HStack(alignment: .top) {
                    if item.mine { Spacer(minLength: 20) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.body)
                            .textSelection(.enabled)
                        if let date = item.date {
                            Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
                                .font(FWBFont.caption)
                                .foregroundStyle(Color.fwbMuted)
                        }
                    }
                    .padding(10)
                    .background(item.mine ? Color.fwbBrandPrimary.opacity(0.15) : Color.fwbSurfaceRaised,
                                in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
                    if !item.mine {
                        moderationMenu(connection.member, messageID: item.id)
                        Spacer(minLength: 20)
                    }
                }
            }
            Button("Refresh messages") { Task { await store.refreshMessages(connectionID: connection.id) } }
                .disabled(store.isLoadingMessages)
            TextField("Message", text: $message, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("spotter.chats.message")
            Button("Send") { send(to: connection.id) }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(store.isWorking || cleanedMessage.isEmpty || cleanedMessage.unicodeScalars.count > SpotterStore.messageLimit)
                .accessibilityIdentifier("spotter.chats.send")
        }
    }

    private func memberCard(_ member: SpotterMember) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Text(member.name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first)
                    .map(String.init).joined().uppercased())
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbBrandPrimaryInk)
                    .frame(width: 40, height: 40)
                    .background(Color.fwbBrandPrimary, in: Circle())
                    .accessibilityHidden(true)
                Text(member.name).font(FWBFont.title3.weight(.bold))
                Spacer()
                moderationMenu(member)
            }
            if !member.about.isEmpty { Text(member.about).foregroundStyle(Color.fwbWarmWhite) }
            profileLine("Goals", values: member.goals)
            profileLine("Availability", values: member.availability)
            profileLine("Looking for", values: member.preferences)
            profileLine("Training", values: [member.level, member.gym, member.frequency])
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.fwbSurfaceRaised, in: RoundedRectangle(cornerRadius: FWBLayout.cardRadius))
    }

    @ViewBuilder
    private func profileLine(_ title: String, values: [String]) -> some View {
        let parts = values.filter { !$0.isEmpty }
        if !parts.isEmpty {
            Text("\(title): \(parts.joined(separator: " · "))")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
        }
    }

    private func moderationMenu(_ member: SpotterMember, messageID: UUID? = nil) -> some View {
        Menu {
            Button(messageID == nil ? "Report profile" : "Report message", systemImage: "flag") {
                store.clearError()
                reportReason = "Harassment"
                reportDetails = ""
                reportTarget = ReportTarget(member: member, messageID: messageID)
            }
            Button("Block member", systemImage: "hand.raised", role: .destructive) { blockTarget = member }
            Link("Get help", destination: AppConfiguration.supportURL)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(FWBFont.body.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(messageID == nil ? "Options for \(member.name)" : "Message options")
    }

    private func reportSheet(_ target: ReportTarget) -> some View {
        NavigationStack {
            Form {
                Picker("Reason", selection: $reportReason) {
                    ForEach(["Harassment", "Inappropriate content", "Safety concern", "Spam", "Other"], id: \.self) { reason in
                        Text(reason).tag(reason)
                    }
                }
                TextField("Details (optional)", text: $reportDetails, axis: .vertical)
                    .lineLimit(2...4)
                statusMessages
                Button("Send report") {
                    let reason = completeReportReason
                    Task {
                        if await store.report(memberID: target.member.id, reason: reason, messageID: target.messageID) {
                            reportTarget = nil
                            notice = "Report sent."
                        }
                    }
                }
                .disabled(store.isWorking || completeReportReason.unicodeScalars.count > SpotterStore.reportReasonLimit)
                Link("Contact support", destination: AppConfiguration.supportURL)
            }
            .navigationTitle(target.messageID == nil ? "Report profile" : "Report message")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { reportTarget = nil }.disabled(store.isWorking)
                }
            }
        }
        .interactiveDismissDisabled(store.isWorking)
    }

    private var cleanedMessage: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var completeReportReason: String {
        let details = reportDetails.trimmingCharacters(in: .whitespacesAndNewlines)
        return details.isEmpty ? reportReason : "\(reportReason): \(details)"
    }

    private var profileStage: Stage {
        guard let profile = store.profile else { return .welcome }
        return profile.active ? .browse : .paused
    }

    private var contentLoad: ContentLoad {
        ContentLoad(active: isSelectedTab && stage == .browse && !previewMode,
                    section: section, chatID: selectedChatID, gender: partnerGender)
    }

    private var liveUpdates: LiveUpdateScope? {
        guard contentLoad.active, scenePhase == .active, section == .requests || section == .chats else { return nil }
        return LiveUpdateScope(section: section, chatID: section == .chats ? selectedChatID : nil)
    }

    private func pollIncomingActivity(_ scope: LiveUpdateScope) async {
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(15)) }
            catch { return }
            guard !Task.isCancelled, liveUpdates == scope else { return }
            await store.refreshConnections(quietly: true)
            guard !Task.isCancelled, liveUpdates == scope else { return }
            if let chatID = scope.chatID,
               store.connections.contains(where: { $0.id == chatID && $0.status == .accepted }) {
                await store.refreshMessages(connectionID: chatID, quietly: true)
            }
        }
    }

    private func loadProfile() async {
        if store.hasLoaded { await store.refresh() }
        else { await store.load() }
        guard !Task.isCancelled, store.hasLoaded, !stage.isEnrolling else { return }
        open(profileStage)
    }

    private func loadCurrentSection() async {
        guard stage == .browse else { return }
        await store.refreshConnections()
        guard !Task.isCancelled else { return }
        switch section {
        case .discover:
            await store.refreshMembers(gender: partnerGender.filter)
        case .requests:
            break
        case .chats:
            if let selectedChatID, store.connections.contains(where: { $0.id == selectedChatID && $0.status == .accepted }) {
                await store.refreshMessages(connectionID: selectedChatID)
            }
        }
    }

    private func saveProfile() {
        let isEditing = editingProfile
        guard isEditing || confirmsAdult && agreesToWaiver else { return }
        var profile = draft
        if !isEditing { profile.active = true }
        if profile.gym != "I have a gym membership" {
            profile.gymName = ""
            profile.otherGym = false
        }
        let adult = confirmsAdult
        Task {
            guard await store.saveProfile(profile, adult: !isEditing && adult,
                waiverVersion: isEditing ? nil : SpotterStore.waiverVersion) else { return }
            showsWaiver = false
            confirmsAdult = false
            agreesToWaiver = false
            editingProfile = false
            open(isEditing ? profileStage : .activated)
        }
    }

    private func editProfile() {
        guard let profile = store.profile else { return }
        draft = profile
        editingProfile = true
        open(.setup(.goals))
    }

    private func changeActive(_ active: Bool) {
        Task {
            guard await store.setActive(active) else { return }
            closeChat()
            memberIndex = 0
            open(profileStage)
        }
    }

    private func changeSearchCoverage(_ area: String, radius: Int? = nil) {
        guard var profile = store.profile else { return }
        profile.searchArea = area
        if let radius { profile.radius = radius }
        Task {
            guard await store.saveProfile(profile) else { return }
            memberIndex = 0
            await store.refreshMembers(gender: partnerGender.filter)
        }
    }

    private func browseProfile(_ step: Int) {
        let requested = memberIndex + step
        if store.members.indices.contains(requested) {
            memberIndex = requested
        } else if step > 0, store.hasMoreMembers, !store.isLoadingMembers {
            Task {
                await store.loadMoreMembers()
                if store.members.indices.contains(requested) { memberIndex = requested }
            }
        }
    }

    private func respond(to connection: SpotterConnection, accept: Bool) {
        Task {
            guard await store.respond(connectionID: connection.id, accept: accept) else { return }
            notice = accept ? "Connection accepted." : "Request declined."
        }
    }

    private func openChat(_ id: UUID) {
        if selectedChatID != id { closeChat() }
        selectedChatID = id
        section = .chats
    }

    private func closeChat() {
        store.closeConversation()
        selectedChatID = nil
        message = ""
    }

    private func send(to connectionID: UUID) {
        let body = cleanedMessage
        guard !body.isEmpty, body.unicodeScalars.count <= SpotterStore.messageLimit else { return }
        Task {
            if await store.sendMessage(connectionID: connectionID, body: body),
               selectedChatID == connectionID, cleanedMessage == body {
                message = ""
            }
        }
    }

    private func block(_ member: SpotterMember) {
        let chatID = store.connections.first { $0.member.id == member.id }?.id
        Task {
            guard await store.block(memberID: member.id) else { return }
            if let chatID, selectedChatID == chatID { closeChat() }
            memberIndex = 0
            notice = "Member blocked."
        }
    }

    private func isComplete(_ step: Step) -> Bool {
        switch step {
        case .goals: !draft.goals.isEmpty
        case .preferences: !draft.preferences.isEmpty
        case .availability: !draft.availability.isEmpty
        case .level: !draft.level.isEmpty
        case .gym:
            !draft.gym.isEmpty && (draft.gym != "I have a gym membership"
                || draft.gymName.unicodeScalars.count <= SpotterStore.gymNameLimit)
        case .location: draft.zip.utf8.count == 5 && draft.zip.utf8.allSatisfy { (48...57).contains($0) }
        case .frequency: !draft.frequency.isEmpty
        case .profile:
            !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && draft.name.unicodeScalars.count <= SpotterStore.displayNameLimit
                && draft.about.unicodeScalars.count <= SpotterStore.aboutLimit
        }
    }

    private func open(_ next: Stage) {
        guard stage != next else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            stage = next
        }
    }

    private func heading(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(FWBFont.title3.weight(.bold))
            .foregroundStyle(Color.fwbHeading)
            .accessibilityAddTraits(.isHeader)
    }

    private func note(_ copy: String) -> some View {
        Text(copy)
            .font(FWBFont.subheadline)
            .foregroundStyle(Color.fwbMuted)
    }

    private func multiChoice(_ options: [String], selection: Binding<[String]>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            note("Choose all that apply.")
            choices(options, isSelected: { selection.wrappedValue.contains($0) }) { option in
                if let index = selection.wrappedValue.firstIndex(of: option) {
                    selection.wrappedValue.remove(at: index)
                } else {
                    selection.wrappedValue.append(option)
                }
            }
        }
    }

    private func singleChoice(_ options: [String], selection: Binding<String>) -> some View {
        choices(options, isSelected: { selection.wrappedValue == $0 }) { selection.wrappedValue = $0 }
    }

    private func choices(
        _ options: [String],
        isSelected: @escaping (String) -> Bool,
        select: @escaping (String) -> Void
    ) -> some View {
        VStack(spacing: 8) {
            ForEach(options, id: \.self) { option in
                let selected = isSelected(option)
                Button {
                    select(option)
                } label: {
                    HStack {
                        Text(option)
                            .foregroundStyle(Color.fwbWarmWhite)
                        Spacer()
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? Color.fwbBrandPrimary : Color.fwbMuted)
                            .accessibilityHidden(true)
                    }
                    .font(FWBFont.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .background(Color.fwbSurfaceRaised, in: RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(selected ? Color.fwbFocus : .clear)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func backButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("Back", systemImage: "chevron.left")
                .frame(minHeight: 44)
        }
        .accessibilityIdentifier("spotter.setup.back")
    }

}

private extension SpotterView {
    static let radii = [5, 10, 25, 50]

    enum Stage: Hashable {
        case welcome, age, setup(Step), activated, paused, browse

        var isEnrolling: Bool {
            switch self {
            case .age, .setup, .activated: true
            case .welcome, .paused, .browse: false
            }
        }
    }

    enum Section: String, CaseIterable, Identifiable {
        case discover = "Discover", requests = "Requests", chats = "Chats"
        var id: Self { self }
    }

    enum PartnerGender: String, CaseIterable, Identifiable {
        case everyone, woman, man, nonbinary

        var id: Self { self }
        var filter: String? { self == .everyone ? nil : rawValue }
        var title: String {
            switch self {
            case .everyone: "Everyone"
            case .woman: "Women"
            case .man: "Men"
            case .nonbinary: "Nonbinary"
            }
        }
    }

    struct ReportTarget: Identifiable {
        let member: SpotterMember
        let messageID: UUID?
        var id: UUID { messageID ?? member.id }
    }

    struct LiveUpdateScope: Equatable {
        let section: Section
        let chatID: UUID?
    }

    struct ContentLoad: Equatable {
        let active: Bool
        let section: Section
        let chatID: UUID?
        let gender: PartnerGender
    }

    enum Step: Int, CaseIterable {
        case goals, preferences, availability, level, gym, location, frequency, profile

        var title: String {
            switch self {
            case .goals: "What are you training for?"
            case .preferences: "What do you want from a workout partner?"
            case .availability: "When can you train?"
            case .level: "What’s your fitness level?"
            case .gym: "Where would you train together?"
            case .location: "Where do you want to train?"
            case .frequency: "How often do you want to train together?"
            case .profile: "Set up your profile"
            }
        }

        var icon: String {
            switch self {
            case .goals: "target"
            case .preferences: "person.2"
            case .availability: "calendar"
            case .level: "chart.bar"
            case .gym: "dumbbell"
            case .location: "mappin"
            case .frequency: "repeat"
            case .profile: "person.crop.circle"
            }
        }
    }

}
