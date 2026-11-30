import PhotosUI
import SwiftUI
import UIKit

struct SpotterView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.clientNavigationTabIsSelected) private var isSelectedTab
    @Environment(\.clientTabDockBottomClearance) private var dockClearance
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store: SpotterStore
    private var duoLayout = ClientDuoLayout()
    private let onExit: () -> Void
    private let notificationUnreadCount: Int
    private let requestsRoute: UUID?
    private let onOpenNotifications: () -> Void
    @State private var stage = Stage.welcome
    @State private var draft = SpotterProfile()
    @State private var trainingDetailsDraft = SpotterProfileDetails()
    @State private var isSavingActivationDetails = false
    @State private var activationDetailsFailed = false
    @State private var editingProfile = false
    @State private var trainingZIPError: String?
    @State private var setupMovesForward = true
    @State private var confirmsAdult = false
    @State private var waiverPresentation: WaiverPresentation?
    @State private var agreesToWaiver = false
    @State private var selectedSetupPhoto: PhotosPickerItem?
    @State private var setupPhotoPreview: UIImage?
    @State private var setupPhotoIsUploading = false
    @State private var setupPhotoUploaded = false
    @State private var setupPhotoError: String?
    @State private var section = Section.discover
    @State private var expandsMatchRequests = false
    @State private var profileDestination: ProfileDestination?
    @State private var pendingProfileChatID: UUID?
    @State private var ownProfileReloadID = UUID()
    @State private var browsesDemoProfiles = false
    @State private var selectedDemoProfileID: Int?
    @State private var showsDemoConnectionPreview = false
    @State private var showsDiscoveryFilters = false
    @State private var discoveryPreferences: DeviceDiscoveryPreferences
    @State private var draftPartnerGender = PartnerGender.everyone
    @State private var loadedDiscoveryScope: DiscoveryScope?
    @State private var discoveryPosition = DiscoveryPosition.nearest
    @State private var discoveryPageRequest: UUID?
    @State private var discoveryDirection = 1
    @State private var showsConversation = false
    @State private var clubBoardID: String?
    @State private var clubToLeave: SpotterLocalClub?
    @State private var showsClubMembers = false
    @State private var selectedClubAuthor: SpotterClubMember?
    @State private var showsGroupCityPicker = false
    @State private var clubWaiverRequest: ClubWaiverRequest?
    @State private var clubPostDraft = ""
    @State private var selectedClubMentions: [SpotterClubMention] = []
    @State private var clubMentionResults: [SpotterClubMember] = []
    @State private var reportingClubPost: ClubPostAction?
    @State private var deletingClubPost: ClubPostAction?
    @State private var clubReportReason = ""
    @State private var conversationProfileDestination: ProfileDestination?
    @State private var selectedChatID: UUID?
    @State private var visibleIncomingMessage: ReadMarker?
    @State private var message = ""
    @State private var reportTarget: ReportTarget?
    @State private var reportReason = "Harassment"
    @State private var reportDetails = ""
    @State private var blockTarget: SpotterMember?
    @State private var confirmsPause = false
    @State private var notice: String?
    private let previewMode: Bool
    private let discoveryPreferencesKey: String

    @MainActor
    init(
        account: SignedInAccount, previewMode: Bool = false, notificationUnreadCount: Int,
        requestsRoute: UUID? = nil,
        onOpenNotifications: @escaping () -> Void, onExit: @escaping () -> Void
    ) {
        _store = StateObject(wrappedValue: SpotterStore(accountID: account.id))
        self.previewMode = previewMode
        self.onExit = onExit
        self.notificationUnreadCount = notificationUnreadCount
        self.requestsRoute = requestsRoute
        self.onOpenNotifications = onOpenNotifications
        let key = "gruntr.spotter.discovery.\(account.id.uuidString.lowercased())"
        discoveryPreferencesKey = key
        let saved = previewMode ? nil : UserDefaults.standard.data(forKey: key)
        let preferences = saved.flatMap { try? JSONDecoder().decode(DeviceDiscoveryPreferences.self, from: $0) }
            ?? DeviceDiscoveryPreferences()
        _discoveryPreferences = State(initialValue: preferences)
        _draftPartnerGender = State(initialValue: preferences.gender)
    }

    var body: some View {
        withModeration(on: .spotter) { spotterBody }
    }

    private var spotterBody: some View {
        spotterLiveContent
            .navigationDestination(isPresented: $showsConversation) { conversationScreen }
            .navigationDestination(item: $profileDestination) { destination in
                profileScreen(destination)
            }
            .navigationDestination(item: $clubBoardID) { clubBoardScreen($0) }
            .sheet(item: $waiverPresentation) { _ in waiver }
            .sheet(isPresented: $showsDiscoveryFilters) {
                DiscoveryFilterSheet(filters: appliedDiscoveryFilters,
                                     searchRadius: discoverySearchRadius,
                                     showsDemos: !discoveryPreferences.demosAreHidden,
                                     hasHiddenDemos: !hiddenDemoIDs.isEmpty,
                                     onApply: applyDiscoveryFilters)
            }
            .sheet(item: $clubWaiverRequest) { clubWaiverSheet($0) }
            .sheet(isPresented: $showsGroupCityPicker) { SpotterGroupCityPicker(store: store) }
            .alert("Connection preview", isPresented: $showsDemoConnectionPreview) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Tap Connect on a member’s profile to send them a request.")
            }
            .confirmationDialog("Turn off workout partner matching?", isPresented: $confirmsPause, titleVisibility: .visible) {
                Button("Turn off matching", role: .destructive) { changeActive(false) }
            } message: {
                Text("Your profile will be hidden from Discover. You can still use Groups, and your matches will be here when you turn matching back on.")
            }
    }

    private var spotterChrome: some View {
        duoLayout.measuring(
            VStack(spacing: 0) {
                spotterTopBar
                if showsDiscovery {
                    discover
                } else {
                    scrollContent.scrollDismissesKeyboard(.interactively)
                }
                if showsSpotterNavigation {
                    spotterBottomBar
                }
            }
        )
        .background(Color.fwbCanvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .tint(Color.fwbFocus)
    }

    private var showsSpotterNavigation: Bool {
        (stage == .browse || stage == .clubsOnly) && (!previewMode || isGlassAudit)
    }

    private var spotterTopBar: some View {
        groupedGlass {
            spotterHeader
                .frame(maxWidth: duoLayout.showsColumns ? 900 : 520)
                .padding(.horizontal, 14)
                .padding(.top, 7)
                .padding(.bottom, 5)
                .frame(maxWidth: .infinity)
        }
        .background { Color.fwbCanvas.ignoresSafeArea(edges: .top) }
    }

    private var spotterBottomBar: some View {
        groupedGlass {
            VStack(spacing: 6) {
                if showsDiscovery {
                    discoveryActions
                        .padding(4)
                        .modifier(SpotterGlassSurface(shape: RoundedRectangle(cornerRadius: 24)))
                        .frame(maxWidth: 520)
                        .accessibilityElement(children: .contain)
                }
                spotterSections
                    .frame(maxWidth: duoLayout.showsColumns ? 900 : 520)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
        }
        .background { Color.fwbCanvas.ignoresSafeArea(edges: .bottom) }
    }

    private var spotterHeader: some View {
        HStack(spacing: 7) {
            Button(action: onExit) {
                ViewThatFits(in: .horizontal) {
                    Label("Back", systemImage: "chevron.left")
                        .font(FWBFont.caption.weight(.semibold))
                        .fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "chevron.left")
                        .font(FWBFont.body.weight(.semibold))
                }
                .foregroundStyle(Color.fwbFocus)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(SpotterGlassSurface(shape: Capsule(), interactive: true))
            .accessibilityLabel("Back to GRUNTR")
            .accessibilityIdentifier("spotter.exit")
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 7) {
                FWBMark(size: 26, assetName: "ApprovedGRUNTRIcon").accessibilityHidden(true)
                Text("Spotter")
                    .font(FWBFont.title3.weight(.bold))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.8)
                    .accessibilityAddTraits(.isHeader)
            }
            .layoutPriority(1)

            Group {
                if showsSpotterNavigation {
                    Button(action: onOpenNotifications) {
                        NotificationInboxBadge(unreadCount: notificationUnreadCount)
                            .imageScale(.large)
                            .foregroundStyle(Color.fwbFocus)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .modifier(SpotterGlassSurface(shape: Circle(), interactive: true))
                    .accessibilityIdentifier("spotter.notifications.open")
                } else {
                    Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .foregroundStyle(Color.fwbInk)
    }

    @ViewBuilder
    private func groupedGlass<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 0) { content() }
        } else {
            content()
        }
    }

    private var spotterLiveContent: some View {
        spotterChrome
        .task(id: isSelectedTab) {
            guard isSelectedTab else { return }
            #if DEBUG
            if isGlassAudit {
                if !store.hasLoaded {
                    let isNewProfile = ProcessInfo.processInfo.arguments.contains("--spotter-audit-new-profile")
                    store.seedGlassAudit(hasProfile: !isNewProfile)
                }
                loadedDiscoveryScope = discoveryScope
                if !stage.isEnrolling { open(profileStage) }
                return
            }
            #endif
            guard !previewMode else { return }
            await loadProfile()
        }
        .task(id: contentLoad) {
            guard contentLoad.active else { return }
            await loadCurrentSection()
        }
        .onChange(of: requestsRoute, initial: true) { _, route in
            guard route != nil else { return }
            showMatchRequests()
        }
        .task(id: liveUpdates) {
            if let updates = liveUpdates, !updates.isConversation { await pollIncomingActivity(updates) }
        }
        .refreshable {
            guard !previewMode else { return }
            await loadProfile()
            await loadCurrentSection()
            if section == .profile { ownProfileReloadID = UUID() }
        }
        .onChange(of: profileDestination) { previous, current in
            guard current == nil else { return }
            if case .own = previous { ownProfileReloadID = UUID() }
            if let chatID = pendingProfileChatID {
                pendingProfileChatID = nil
                openChat(chatID)
            }
        }
        .onChange(of: discoveryScope) { _, _ in resetDiscoveryPosition() }
        .onChange(of: discoveryMembers.map(\.id), initial: true) { previous, current in
            reconcileDiscovery(previous: previous, current: current)
        }
        .onChange(of: canRecoverDiscoveryPosition) { _, canRecover in
            if canRecover { recoverDiscoveryPosition() }
        }
        .onChange(of: store.connections) { previous, connections in
            reconcileConnectionAccess(previous, connections)
        }
        .onChange(of: showsConversation) { _, visible in
            if !visible && selectedChatID != nil { resetConversation() }
        }
    }

    @ViewBuilder
    private func profileScreen(_ destination: ProfileDestination, inConversation: Bool = false) -> some View {
        switch destination {
        case .own(let firstActivation):
            SpotterProfileEditor(store: store) {
                guard profileDestination == destination else { return }
                profileDestination = nil
                if firstActivation { open(.browse) }
            }
            .toolbar(.visible, for: .navigationBar)
        case .member(let member):
            let connection = acceptedConnections.first { $0.member.id == member.id }
            withModeration(on: inConversation ? .conversationProfile : .profile) {
                SpotterMemberProfileView(
                    store: store, member: member,
                    onMessage: previewMode ? nil : connection.map { match in
                        { openChatFromProfile(match.id, inConversation: inConversation) }
                    }
                )
                    .toolbar(.visible, for: .navigationBar)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) { moderationMenu(member) }
                    }
                    .onChange(of: store.connections) { previous, connections in
                        reconcileConnectionAccess(previous, connections)
                    }
            }
        }
    }

    private var scrollContent: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 0).id("spotter.top").accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 16) {
                        if previewMode && !isGlassAudit {
                            spotterPreview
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
                    .padding(.horizontal, 14)
                    .padding(.top, 6)
                    .padding(.bottom, 20)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .onChange(of: stage) { _, _ in proxy.scrollTo("spotter.top", anchor: .top) }
            .onChange(of: section) { _, _ in proxy.scrollTo("spotter.top", anchor: .top) }
            .onChange(of: requestsRoute) { _, _ in proxy.scrollTo("spotter.top", anchor: .top) }
        }
    }

    @ViewBuilder
    private var stageContent: some View {
        switch stage {
        case .welcome: welcome
        case .age(let groupsOnly): ageGate(groupsOnly: groupsOnly)
        case .setup(let step): setup(step)
        case .activated: activation
        case .browse: browse
        case .clubSetup(let outsideMatchingArea): clubSetup(outsideMatchingArea: outsideMatchingArea)
        case .clubsOnly:
            if selectedSection == .profile { spotterProfileTab }
            else { clubsOnly }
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

    private var spotterPreview: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("Join a group or find a workout partner", icon: "person.3")
            Text("Create a GRUNTR account or sign in to join a local group. You can create a Spotter profile just for Groups and keep workout partner matching off.")
            note("You can turn on Discover and Matches later in your Spotter profile.")
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 16) {
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    Image("SpotterDemoMateo")
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width * 0.56 - 1, height: 220)
                        .clipped()
                    Image("SpotterDemoJanelle")
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width * 0.44 - 1, height: 220)
                        .clipped()
                }
            }
                .frame(height: 220)
                .overlay(alignment: .bottomLeading) {
                    Text("SAMPLE PROFILES")
                        .font(FWBFont.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(8)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 7))
                        .padding(12)
                }
                .clipShape(RoundedRectangle(cornerRadius: FWBLayout.cardRadius))
                .accessibilityHidden(true)
            heading("Join a group or find a workout partner", icon: "person.2.fill")
            Text("Join local groups with workout partner matching off. Turn it on whenever you want to use Discover and Matches.")
            Button("Join groups only") { beginSetup(groupsOnly: true) }
                .buttonStyle(FWBPrimaryButtonStyle())
                .accessibilityIdentifier("spotter.beginGroupsOnly")
            Button("Set up workout partner matching") { beginSetup() }
                .buttonStyle(FWBSecondaryButtonStyle())
                .accessibilityIdentifier("spotter.beginSetup")
        }
    }

    private func ageGate(groupsOnly: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Before you set up", icon: "doc.text")
            Text("Spotter is for adults 18 and older.")
            Button {
                waiverPresentation = .review
            } label: {
                Label("Review waiver", systemImage: "doc.text")
            }
            .buttonStyle(FWBSecondaryButtonStyle())
            .accessibilityIdentifier("spotter.waiver.review")

            Toggle("I’m 18 or older", isOn: $confirmsAdult)
                .accessibilityIdentifier("spotter.age.confirm")
            Toggle("I have read and agree to the Spotter waiver.", isOn: $agreesToWaiver)
                .accessibilityIdentifier("spotter.waiver.agree")
            Button("Agree and continue") {
                open(groupsOnly ? .clubSetup(outsideMatchingArea: false) : .setup(.location))
            }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(!confirmsAdult || !agreesToWaiver)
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

            VStack(alignment: .leading, spacing: 16) {
                heading(step.title, icon: step.icon)
                    .accessibilityIdentifier("spotter.setup.title")
                setupFields(step)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: FWBLayout.cardRadius))
            .overlay {
                RoundedRectangle(cornerRadius: FWBLayout.cardRadius)
                    .strokeBorder(Color.fwbLine.opacity(0.65))
                    .allowsHitTesting(false)
            }
            .id(step)
            .transition(reduceMotion ? .identity : .asymmetric(
                insertion: .offset(x: setupMovesForward ? 14 : -14).combined(with: .opacity),
                removal: .opacity
            ))

            Button(step == .profile ? (editingProfile ? "Save profile" : "Finish questions") : "Continue") {
                advanceSetup(step)
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(!isComplete(step) || store.isWorking)
            .accessibilityIdentifier("spotter.setup.continue")

            backButton {
                if let previous = Step(rawValue: step.rawValue - 1) {
                    open(.setup(previous))
                } else {
                    open(editingProfile || store.profile?.clubsOnly == true ? profileStage : .age(groupsOnly: false))
                }
            }
        }
    }

    private func clubSetup(outsideMatchingArea: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Set up your Groups profile", icon: "person.3")
            if outsideMatchingArea {
                Text(SpotterStore.outsidePilotMessage)
                    .accessibilityIdentifier("spotter.pilot.outside")
            } else {
                Text("Choose a display name and enter your training ZIP to find local groups. Workout partner matching stays off.")
            }
            TextField("Display name", text: $draft.name)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("spotter.pilot.clubName")
            TextField("Training ZIP", text: $draft.zip)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("spotter.groups.trainingZIP")
            Button("Continue to groups") { enableClubs() }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || draft.name.unicodeScalars.count > SpotterStore.displayNameLimit
                          || !isComplete(.location) || store.isWorking)
                .accessibilityIdentifier("spotter.pilot.openClubs")
            if outsideMatchingArea {
                Button("Back to matching setup") {
                    store.clearError()
                    open(.setup(.location))
                }
                .buttonStyle(FWBSecondaryButtonStyle())
                .disabled(store.isWorking)
            } else {
                backButton { open(.age(groupsOnly: true)) }
            }
        }
    }

    private var clubsOnly: some View {
        VStack(alignment: .leading, spacing: 16) {
            groups
            let otherClubs = store.joinedLocalClubs.filter { $0.city?.id != store.selectedGroupCity?.id }
            if !otherClubs.isEmpty {
                FWBRule()
                heading("Joined groups in other cities", icon: "person.3")
                ForEach(otherClubs, id: \.key) { club in
                    localClubRow(club)
                }
            }
        }
    }

    @ViewBuilder
    private func setupFields(_ step: Step) -> some View {
        switch step {
        case .goals:
            multiChoice(Self.discoveryGoals, selection: $draft.goals)
        case .preferences:
            multiChoice(["Accountability", "A regular workout buddy", "Shared motivation", "Learning from each other"], selection: $draft.preferences)
            Picker("Preferred partner gender", selection: $draftPartnerGender) {
                ForEach(PartnerGender.allCases) { gender in Text(gender.title).tag(gender) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("spotter.setup.partnerGender")
        case .availability:
            if editingProfile {
                multiChoice(["Weekday mornings", "Weekday afternoons", "Weekday evenings", "Weekend mornings", "Weekend afternoons", "Weekend evenings"], selection: $draft.availability)
            } else {
                SpotterAvailabilityFields(schedule: $trainingDetailsDraft.availabilitySchedule)
            }
        case .level:
            singleChoice(["Beginner", "Intermediate", "Advanced"], selection: $draft.level)
        case .gym:
            singleChoice(["I have a gym membership", "I’m open to any gym", "Home or outdoors"], selection: $draft.gym)
            if draft.gym == "I have a gym membership" {
                if editingProfile {
                    TextField("Gym name (optional)", text: $draft.gymName)
                        .textFieldStyle(.roundedBorder)
                } else {
                    SpotterGymsFields(names: $trainingDetailsDraft.gymNames, share: $trainingDetailsDraft.shareGyms)
                }
                Toggle("Open to a different gym", isOn: $draft.otherGym)
            }
        case .location:
            TextField("Training ZIP code", text: $draft.zip)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("spotter.setup.zip")
                .onChange(of: draft.zip) { _, _ in trainingZIPError = nil }
            note("Your ZIP code is used for matching and hidden from other members.")
            if let trainingZIPError {
                Text(trainingZIPError)
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbRed)
                    .accessibilityIdentifier("spotter.setup.zipError")
            }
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
            if !editingProfile {
                FWBRule()
                SpotterTrainingDetailsFields(details: $trainingDetailsDraft)
                note("You can add a separate Spotter profile photo after these questions. It will be reviewed before appearing in Discover.")
            }
        }
    }

    private var waiver: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    heading("Spotter liability waiver", icon: "doc.text")
                    Text("Meeting and exercising with other members is voluntary and involves risks, including injury. Spotter connects members. You decide where, how, and with whom you train.")
                    Text("To the extent permitted by law, you assume those risks and release GRUNTR from claims arising from your voluntary participation in workouts or meetups you arrange through Spotter.")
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
                    Button("Done") {
                        waiverPresentation = nil
                    }
                    .accessibilityIdentifier("spotter.waiver.done")
                }
            }
        }
    }

    private var activation: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Add a Spotter photo", icon: "person.crop.square")
            Text("This photo is separate from your client profile and is optional.")
            ZStack {
                RoundedRectangle(cornerRadius: 18)
                    .fill(Color.fwbSurfaceRaised)
                if let setupPhotoPreview {
                    Image(uiImage: setupPhotoPreview)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 178, height: 178)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                } else {
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.system(size: 52))
                        .foregroundStyle(Color.fwbMuted)
                }
            }
            .frame(width: 178, height: 178)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
            note("Your photo is reviewed before it appears in Discover. Other photos in your gallery are shared only with accepted connections.")
            PhotosPicker(selection: $selectedSetupPhoto, matching: .images) {
                Label("Choose Spotter photo", systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(setupPhotoIsUploading || isSavingActivationDetails || setupPhotoUploaded)
            .accessibilityIdentifier("spotter.activation.photo")
            .onChange(of: selectedSetupPhoto) { _, selected in
                guard let selected else { return }
                selectedSetupPhoto = nil
                uploadSetupPhoto(selected)
            }
            if setupPhotoIsUploading { ProgressView("Submitting photo for review…") }
            if setupPhotoUploaded { note("Photo submitted for review. You can browse while it is being reviewed.") }
            if let setupPhotoError {
                Text(setupPhotoError).foregroundStyle(Color.fwbRed)
                    .accessibilityIdentifier("spotter.activation.photoError")
            }
            if isSavingActivationDetails {
                ProgressView("Saving optional training details…")
            } else if activationDetailsFailed {
                note("Your profile is active. The optional training details couldn’t be saved yet.")
                Button("Retry saving details") { Task { await saveActivationDetails() } }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .accessibilityIdentifier("spotter.activation.retryDetails")
            }
            Button(setupPhotoUploaded ? "Continue to Discover" : "Skip photo and browse") {
                trainingDetailsDraft = SpotterProfileDetails()
                activationDetailsFailed = false
                open(.browse)
            }
            .buttonStyle(FWBSecondaryButtonStyle())
            .disabled(isSavingActivationDetails || setupPhotoIsUploading)
            .accessibilityIdentifier("spotter.activation.browse")
            Button("Personalize profile") { profileDestination = .own(firstActivation: true) }
                .buttonStyle(.plain)
                .foregroundStyle(Color.fwbFocus)
                .disabled(isSavingActivationDetails || setupPhotoIsUploading)
                .accessibilityIdentifier("spotter.activation.personalize")
        }
    }

    private func uploadSetupPhoto(_ item: PhotosPickerItem) {
        guard !setupPhotoIsUploading else { return }
        setupPhotoIsUploading = true
        setupPhotoError = nil
        Task {
            defer { setupPhotoIsUploading = false }
            do {
                guard let bytes = try await item.loadTransferable(type: Data.self) else {
                    throw ProfilePhotoProcessor.ProcessingError.invalidImage
                }
                let jpeg = try await Task.detached(priority: .userInitiated) {
                    try ProfilePhotoProcessor.jpegData(from: bytes, cropToAvatar: true)
                }.value
                try await store.uploadProfilePhoto(jpeg, slot: 0, replacing: nil)
                setupPhotoPreview = UIImage(data: jpeg)
                setupPhotoUploaded = true
            } catch is CancellationError { }
            catch let problem as ProfilePhotoProcessor.ProcessingError {
                setupPhotoError = problem.errorDescription
            } catch {
                setupPhotoError = "The photo could not be submitted. Try again or skip for now."
            }
        }
    }

    private var browse: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch section {
            case .discover: EmptyView()
            case .groups: groups
            case .matches: matchesView
            case .profile: spotterProfileTab
            }
        }
    }

    private var spotterSections: some View {
        HStack(spacing: 4) {
            let tabs: [Section] = stage == .clubsOnly ? [.groups, .profile] : Section.allCases
            ForEach(tabs) { tab in sectionButton(tab) }
        }
        .padding(4)
        .modifier(SpotterGlassSurface(shape: RoundedRectangle(cornerRadius: 22)))
    }

    private func sectionButton(_ tab: Section) -> some View {
        let unreadCount = tab == .matches ? acceptedConnections.reduce(0) { $0 + $1.unreadCount } : 0
        return Button {
            section = tab
            notice = nil
            store.clearError()
        } label: {
            Image(systemName: tab.symbol)
                .font(.system(size: 19, weight: .semibold))
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selectedSection == tab ? Color.fwbBrandPrimaryInk : Color.fwbWarmWhite)
                .background {
                    if selectedSection == tab {
                        RoundedRectangle(cornerRadius: 17).fill(SpotterDiscoveryButtonStyle.gold)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if unreadCount > 0 {
                        unreadBadge(unreadCount)
                            .scaleEffect(0.8, anchor: .topTrailing)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.rawValue)
        .accessibilityValue(unreadMessageLabel(unreadCount))
        .accessibilityAddTraits(selectedSection == tab ? .isSelected : [])
        .accessibilityIdentifier("spotter.tab.\(tab.rawValue.lowercased())")
    }

    private var discover: some View {
        GeometryReader { geometry in
            let minimumHeight: CGFloat = dynamicTypeSize.isAccessibilitySize ? 390 : 250
            if geometry.size.height < minimumHeight {
                ScrollView {
                    discoveryLayout.frame(height: minimumHeight)
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                discoveryLayout
            }
        }
        .frame(maxWidth: duoLayout.showsColumns ? 900 : 520)
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
    }

    private var discoveryLayout: some View {
        let layout = duoLayout.showsColumns
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        return layout {
            VStack(alignment: .leading, spacing: 6) {
                statusMessages
                discoverFilters
            }
            .frame(maxWidth: duoLayout.showsColumns ? 225 : .infinity, alignment: .leading)

            if isShowingDemoProfiles {
                SpotterDemoProfilesDeck(hiddenIDs: hiddenDemoIDs, selectedID: $selectedDemoProfileID)
            } else {
                discoverResults
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var hiddenDemoIDs: Set<Int> { discoveryPreferences.hiddenDemoProfileIDs ?? [] }

    private var canShowDemoProfiles: Bool {
        !discoveryPreferences.demosAreHidden && !SpotterDemoProfilesDeck.profileIDs.isSubset(of: hiddenDemoIDs)
    }

    private var isShowingDemoProfiles: Bool {
        canShowDemoProfiles && (browsesDemoProfiles || (discoveryMembers.isEmpty && discoveryMatchesExhausted))
    }

    private var discoveryMatchesExhausted: Bool {
        loadedDiscoveryScope == discoveryScope && !store.hasMoreMembers && !store.isLoadingMembers
            && discoveryPageRequest == nil && store.didLoadLatestMemberPage
    }

    private var discoverFilters: some View {
        let layout = duoLayout.showsColumns || dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 6))
        return layout {
            if currentDiscoveryMember != nil || currentDiscoveryDemo != nil {
                note("Swipe up/down to browse")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("Discover")
                    .font(FWBFont.title3.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if isShowingDemoProfiles && !discoveryMembers.isEmpty {
                discoveryTool("Back to matches", identifier: "spotter.demos.backToMatches", action: returnToMatches)
            } else if canShowDemoProfiles && !isShowingDemoProfiles && !discoveryMembers.isEmpty {
                discoveryTool("Demo profiles", identifier: "spotter.demos.open") { browsesDemoProfiles = true }
            }
            Button { showsDiscoveryFilters = true } label: {
                Label("Filters", systemImage: "slider.horizontal.3")
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(hasDiscoveryFilters ? Color.fwbFocus : Color.fwbInk)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .modifier(SpotterGlassSurface(shape: RoundedRectangle(cornerRadius: 12), interactive: true))
            }
            .buttonStyle(.plain)
            .disabled(store.isWorking)
            .accessibilityIdentifier("spotter.discover.filters")
        }
    }

    private var hasDiscoveryFilters: Bool {
        discoverySearchRadius != nil || appliedDiscoveryFilters != SpotterDiscoveryFilters()
    }

    private func discoveryTool(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbFocus)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private var groups: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Groups")
                    .font(FWBFont.title3.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                if !store.supportsCityGroups { note("Near your training ZIP") }
            }
            if store.supportsCityGroups { groupCityButton }
            if store.localClubs.isEmpty && store.isLoadingClubs {
                ProgressView("Loading groups…")
            } else if store.supportsCityGroups && store.selectedGroupCity == nil && store.errorMessage == nil {
                note("Choose a city to find groups.")
            } else if store.localClubs.isEmpty && store.errorMessage == nil {
                note("No groups are available right now.")
            }
            ForEach(store.localClubs, id: \.key) { club in
                localClubRow(club)
            }
            if store.errorMessage != nil {
                Button("Retry") { Task { await loadLocalClubs() } }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    .disabled(store.isLoadingClubs || store.isWorking)
                    .accessibilityIdentifier("spotter.groups.retry")
            }
        }
        .frame(maxWidth: 560, alignment: .leading)
    }

    private var groupCityButton: some View {
        Button { showsGroupCityPicker = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "mappin.circle")
                    .foregroundStyle(Color.fwbActionTint)
                    .accessibilityHidden(true)
                Text(store.selectedGroupCity?.displayName ?? "Choose a city")
                    .font(FWBFont.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.up.chevron.down")
                    .font(FWBFont.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 48)
            .background(Color.fwbCard, in: .rect(cornerRadius: FWBLayout.cardRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.isWorking)
        .accessibilityLabel(store.selectedGroupCity.map { "Groups city, \($0.displayName)" } ?? "Choose a Groups city")
        .accessibilityHint("Browse clubs in another city")
        .accessibilityIdentifier("spotter.groups.city")
    }

    @ViewBuilder
    private func localClubRow(_ club: SpotterLocalClub) -> some View {
        let (title, icon) = localClubPresentation(club.id)
        if club.joined {
            Button { openClubBoard(club) } label: {
                HStack(spacing: 12) {
                    localClubLabel(club, title: title, icon: icon)
                    Image(systemName: "chevron.right")
                        .font(FWBFont.caption.weight(.semibold))
                        .foregroundStyle(Color.fwbFocus)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .padding(12)
                .background(Color.fwbCard, in: .rect(cornerRadius: FWBLayout.cardRadius))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the club message board")
            .accessibilityIdentifier("spotter.groups.board.\(club.id)")
        } else {
            let stacked = dynamicTypeSize.isAccessibilitySize
            let layout = stacked
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                localClubLabel(club, title: title, icon: icon)
                Button("Join") { joinClub(club) }
                    .buttonStyle(SpotterClubJoinButtonStyle(expands: stacked))
                    .disabled(store.isWorking)
                    .accessibilityLabel("Join \(title)")
                    .accessibilityIdentifier("spotter.groups.membership.\(club.id)")
            }
            .padding(12)
            .background(Color.fwbCard, in: .rect(cornerRadius: FWBLayout.cardRadius))
        }
    }

    private func clubMemberCount(_ club: SpotterLocalClub) -> String {
        club.memberCount == 1 ? "1 member" : "\(club.memberCount) members"
    }

    private func localClubLabel(_ club: SpotterLocalClub, title: String, icon: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbBrandPrimary)
                .frame(width: 36, height: 36)
                .background(Color(red: 51 / 255, green: 43 / 255, blue: 18 / 255), in: .rect(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(club.joined ? Color.fwbFocus : Color.fwbHeading)
                let count = clubMemberCount(club)
                note(club.joined ? "\(count) · Joined" : count)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func localClubPresentation(_ id: String) -> (title: String, icon: String) {
        switch id {
        case "running": ("Run Club", "figure.run")
        case "pickleball": ("Pickleball", "figure.pickleball")
        case "volleyball": ("Volleyball", "figure.volleyball")
        case "tennis": ("Tennis", "figure.tennis")
        case "hiking": ("Hiking", "figure.hiking")
        case "cycling": ("Cycling", "bicycle")
        case "basketball": ("Basketball", "basketball")
        case "soccer": ("Soccer", "soccerball")
        case "frisbee": ("Frisbee", "circle.circle")
        case "swimming": ("Swim Club", "figure.pool.swim")
        default: (id.replacingOccurrences(of: "_", with: " ").capitalized, "person.3")
        }
    }

    private func loadLocalClubs() async {
        guard contentLoad.active, contentLoad.section == .groups else { return }
        await store.refreshLocalClubs()
        if !Task.isCancelled && stage == .clubsOnly && store.errorMessage == nil {
            await store.refreshJoinedLocalClubs()
        }
    }

    private var spotterProfileTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            matchingSetting
            if let profile = store.profile {
                if profile.clubsOnly == true {
                    heading(profile.name, icon: "person.crop.circle")
                    Link("Spotter support", destination: AppConfiguration.supportURL)
                } else {
                    profileActions
                    profileSetupActions
                    SpotterOwnProfileView(store: store, profile: profile, reloadID: ownProfileReloadID)
                }
            }
            FWBRule()
            heading("Joined groups", icon: "person.3")
            let joined = store.joinedLocalClubs
            if joined.isEmpty {
                note(store.isLoadingJoinedClubs ? "Loading groups…" : "Groups you join appear here.")
            }
            ForEach(joined, id: \.key) { club in
                Button { openClubBoard(club) } label: {
                    HStack {
                        let presentation = localClubPresentation(club.id)
                        VStack(alignment: .leading, spacing: 4) {
                            Label(presentation.title, systemImage: presentation.icon)
                            if let city = club.city { note(city.displayName) }
                        }
                        .padding(.vertical, 7)
                        Spacer()
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .padding(.horizontal, 12)
                    .background(Color.fwbCard, in: .rect(cornerRadius: 13))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("spotter.profile.group.\(club.key)")
            }
        }
        .frame(maxWidth: 560, alignment: .leading)
    }

    private var matchingSetting: some View {
        Toggle(isOn: Binding(
            get: { store.profile?.active == true },
            set: { enabled in
                guard let profile = store.profile, profile.active != enabled else { return }
                if !enabled {
                    confirmsPause = true
                } else if profile.clubsOnly == true {
                    beginSetup(clubProfile: profile)
                } else {
                    changeActive(true)
                }
            }
        )) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Workout partner matching")
                    .font(FWBFont.subheadline.weight(.semibold))
                note("Shows your profile in Discover and enables Matches. Groups are available either way.")
            }
        }
        .tint(Color.fwbBrandPrimary)
        .disabled(store.isWorking || previewMode)
        .accessibilityIdentifier("spotter.profile.matching")
    }

    private var profileActions: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) :
            AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Button {
                profileDestination = .own(firstActivation: false)
            } label: {
                Label("Edit profile", systemImage: "pencil").frame(minHeight: 44)
            }
            .accessibilityLabel("Edit Spotter profile")
            .accessibilityIdentifier("spotter.profile.open")

            Spacer(minLength: 0)
            profileOptions
        }
        .font(FWBFont.subheadline.weight(.semibold))
        .buttonStyle(.plain)
        .foregroundStyle(Color.fwbFocus)
        .padding(.horizontal, 12)
        .background(Color.fwbCard, in: .rect(cornerRadius: 13))
    }

    private var profileSetupActions: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Button(action: editProfile) {
                Label("Matching questionnaire", systemImage: "list.bullet.clipboard")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .disabled(store.isWorking || previewMode)
            .accessibilityIdentifier("spotter.profile.questionnaire")

            Button {
                waiverPresentation = .review
            } label: {
                Label("View waiver", systemImage: "doc.text")
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("spotter.profile.waiver")
        }
        .font(FWBFont.subheadline.weight(.semibold))
        .buttonStyle(.plain)
        .foregroundStyle(Color.fwbFocus)
        .padding(.horizontal, 12)
        .background(Color.fwbCard, in: .rect(cornerRadius: 13))
    }

    private var profileOptions: some View {
        Menu {
            if store.profile?.active == true && !discoveryPreferences.hiddenMembers.isEmpty {
                Button("Show hidden profiles", systemImage: "eye") {
                    section = .discover
                    showHiddenProfiles()
                }
                .accessibilityIdentifier("spotter.discover.showHidden")
            }
            Link("Spotter support", destination: AppConfiguration.supportURL)
        } label: {
            Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(store.isWorking || previewMode)
        .accessibilityLabel("Spotter profile options")
    }

    private func joinClub(_ club: SpotterLocalClub) {
        guard !previewMode || isGlassAudit else { return }
        if !club.waiverAccepted {
            clubWaiverRequest = ClubWaiverRequest(club: club)
        } else {
            Task {
                guard await store.setLocalClubMembership(club, joined: true),
                      let updated = store.localClub(withKey: club.key) else { return }
                openClubBoard(updated)
            }
        }
    }

    private func openClubBoard(_ club: SpotterLocalClub) {
        guard club.joined else { return }
        clubPostDraft = ""
        selectedClubMentions = []
        clubMentionResults = []
        clubBoardID = club.key
    }

    private func leaveClub(_ club: SpotterLocalClub) {
        guard !previewMode || isGlassAudit else { return }
        Task {
            guard await store.setLocalClubMembership(club, joined: false),
                  clubBoardID == club.key else { return }
            clubBoardID = nil
        }
    }

    private func clubBoardOptions(_ club: SpotterLocalClub) -> some View {
        Menu {
            if club.waiverAccepted {
                Button("Members", systemImage: "person.2") { showsClubMembers = true }
                    .accessibilityIdentifier("spotter.groups.members")
            }
            Button("Leave club", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                clubToLeave = club
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuOrder(.fixed)
        .disabled(store.isWorking || (previewMode && !isGlassAudit))
        .accessibilityLabel("Club options")
        .accessibilityIdentifier("spotter.groups.options")
    }

    private func clubWaiverSheet(_ request: ClubWaiverRequest) -> some View {
        SpotterClubWaiverSheet(clubName: clubBoardTitle(request.club),
                               isWorking: store.isWorking, error: store.errorMessage) {
            clubWaiverRequest = nil
        } onAgree: {
            Task {
                guard await store.setLocalClubMembership(request.club, joined: true,
                                                         waiverVersion: SpotterStore.clubWaiverVersion) else { return }
                clubWaiverRequest = nil
                if clubBoardID != request.club.key, let updated = store.localClub(withKey: request.club.key) {
                    openClubBoard(updated)
                }
            }
        }
    }

    private func joinedClub(_ id: String) -> SpotterLocalClub? {
        guard let club = store.localClub(withKey: id), club.joined else { return nil }
        return club
    }

    private var canLoadClubBoard: Bool {
        isSelectedTab && (isGlassAudit || (!previewMode && (stage == .browse || stage == .clubsOnly)))
    }

    private func clubBoardTitle(_ club: SpotterLocalClub) -> String {
        let sport = localClubPresentation(club.id).title
        return club.city.map { "\($0.name) \(sport)" } ?? sport
    }

    private func clubBoardScreen(_ id: String) -> some View {
        let membership = joinedClub(id)
        let club = membership.flatMap { $0.waiverAccepted ? $0 : nil }
        let posts = store.clubPosts
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                statusMessages
                if let club {
                    if posts.isEmpty {
                        if store.isLoadingClubPosts {
                            ProgressView("Loading posts…")
                        } else if store.errorMessage == nil {
                            messageEmptyState("No posts yet", detail: "Start the conversation with your club.",
                                              symbol: "text.bubble")
                        }
                    }
                    ForEach(Array(posts.enumerated()), id: \.element.id) { index, post in
                        if let day = clubPostDay(post, after: index > 0 ? posts[index - 1] : nil) {
                            Text(day)
                                .font(FWBFont.caption.weight(.semibold))
                                .foregroundStyle(Color.fwbMuted)
                                .frame(maxWidth: .infinity)
                                .accessibilityAddTraits(.isHeader)
                        }
                        clubPostRow(post, club: club)
                    }
                    if store.hasOlderClubPosts {
                        Button(store.isLoadingClubPosts ? "Loading posts…" : "Load older posts") {
                            Task { await store.refreshClubPosts(club, loadOlder: true) }
                        }
                        .disabled(store.isLoadingClubPosts)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("spotter.groups.posts.older")
                    }
                } else if let membership {
                    note("Agree to the club waiver to view posts and members.")
                    Button("Review club waiver") { clubWaiverRequest = ClubWaiverRequest(club: membership) }
                        .buttonStyle(FWBSecondaryButtonStyle())
                        .disabled(store.isWorking || (previewMode && !isGlassAudit))
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(FWBLayout.pagePadding)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let membership { clubBoardHeader(membership) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let club { clubComposer(club) }
        }
        .background(Color.fwbCanvas.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Club Message Board")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
        .toolbar {
            if let membership {
                ToolbarItem(placement: .topBarTrailing) { clubBoardOptions(membership) }
            }
        }
        .task(id: canLoadClubBoard && club != nil) { await loadClubBoard(id) }
        .refreshable { await loadClubBoard(id) }
        .onDisappear { store.closeClubBoard() }
        .sheet(isPresented: $showsClubMembers) {
            if let club { SpotterClubMembersView(store: store, club: club) }
        }
        .sheet(item: $selectedClubAuthor) { member in
            SpotterClubMemberCard(store: store, member: member)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $reportingClubPost) { target in reportClubPostSheet(target) }
        .alert(
            "Leave \(clubToLeave.map(clubBoardTitle) ?? "club")?",
            isPresented: Binding(get: { clubToLeave != nil }, set: { if !$0 { clubToLeave = nil } }),
            presenting: clubToLeave
        ) { club in
            Button("Stay in club", role: .cancel) {}
            Button("Leave club", role: .destructive) { leaveClub(club) }
        } message: { _ in
            Text("You’ll lose access to the club’s message board until you join again.")
        }
        .confirmationDialog(
            "Delete this post?",
            isPresented: Binding(get: { deletingClubPost != nil }, set: { if !$0 { deletingClubPost = nil } }),
            titleVisibility: .visible, presenting: deletingClubPost
        ) { target in
            Button("Delete post", role: .destructive) {
                Task { _ = await store.deleteClubPost(target.post, in: target.club) }
            }
        }
    }

    private func loadClubBoard(_ id: String) async {
        guard canLoadClubBoard, let club = joinedClub(id), club.waiverAccepted else { return }
        await store.refreshClubPosts(club)
    }

    private func clubBoardHeader(_ club: SpotterLocalClub) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: localClubPresentation(club.id).icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.fwbActionTint)
                    .frame(width: 44, height: 44)
                    .background(Color.fwbActionTint.opacity(0.12), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(clubBoardTitle(club))
                        .font(FWBFont.headline)
                        .accessibilityAddTraits(.isHeader)
                    Text(clubMemberCount(club))
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, FWBLayout.pagePadding)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            Divider()
        }
        .background(Color.fwbCanvas)
    }

    private func clubComposer(_ club: SpotterLocalClub) -> some View {
        let draft = clubPostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = SpotterClubMention.activeQuery(in: clubPostDraft)?.query
        return VStack(spacing: 0) {
            if query != nil, !clubMentionResults.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(clubMentionResults) { member in
                        Button { tagClubMember(member) } label: {
                            HStack(spacing: 8) {
                                SpotterClubPortrait(store: store, path: member.portraitPath, name: member.name, size: 28)
                                Text(member.name)
                                    .font(FWBFont.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.fwbInk)
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Mention \(member.name)")
                    }
                }
                .frame(maxWidth: 680)
                .padding(.horizontal, FWBLayout.pagePadding)
                .frame(maxWidth: .infinity)
                .background(Color.fwbCanvas)
            }
            messageComposer(
                "Write a club post", draft: $clubPostDraft, limit: SpotterStore.clubPostLimit,
                identifier: "spotter.groups.post.draft"
            ) {
                Button("Post") {
                    let mentions = selectedClubMentions.filter { $0.appears(in: draft) }
                    Task {
                        guard !previewMode || isGlassAudit,
                              await store.postToClub(club, body: draft, mentions: mentions),
                              clubPostDraft.trimmingCharacters(in: .whitespacesAndNewlines) == draft else { return }
                        clubPostDraft = ""
                        selectedClubMentions = []
                    }
                }
                .buttonStyle(FWBPrimaryButtonStyle(fill: .fwbBrandPrimary, expands: false))
                .disabled(store.isWorking || draft.isEmpty || draft.unicodeScalars.count > SpotterStore.clubPostLimit)
                .accessibilityIdentifier("spotter.groups.post.submit")
            }
        }
        .onChange(of: clubPostDraft) { _, body in
            selectedClubMentions.removeAll { !$0.appears(in: body) }
        }
        .task(id: query) {
            clubMentionResults = []
            guard let query, selectedClubMentions.count < 10 else { return }
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled,
                  let matches = try? await store.clubMembers(club, query: query, excludingSelf: true),
                  !Task.isCancelled else { return }
            clubMentionResults = Array(matches.prefix(3))
        }
    }

    private func tagClubMember(_ member: SpotterClubMember) {
        guard let token = SpotterClubMention.activeQuery(in: clubPostDraft), selectedClubMentions.count < 10 else { return }
        let mention = SpotterClubMention(id: member.id, label: member.name)
        clubPostDraft.replaceSubrange(token.start..., with: "@\(member.name) ")
        selectedClubMentions.removeAll { $0.id == mention.id }
        selectedClubMentions.append(mention)
        clubMentionResults = []
    }

    private func clubPostText(_ post: SpotterClubPost) -> AttributedString {
        var text = AttributedString(post.body)
        for mention in post.mentions ?? [] {
            if let range = text.range(of: "@\(mention.name)") {
                text[range].foregroundColor = Color.fwbHeading
            }
        }
        return text
    }

    private func clubPostDay(_ post: SpotterClubPost, after previousPost: SpotterClubPost?) -> String? {
        guard let date = ContinuityDateCoding.date(from: post.createdAt) else { return nil }
        let calendar = Calendar.current
        if let previousPost, let previous = ContinuityDateCoding.date(from: previousPost.createdAt),
           calendar.isDate(date, inSameDayAs: previous) { return nil }
        return calendar.isDateInToday(date) ? "Today" : date.formatted(.dateTime.month(.abbreviated).day())
    }

    private func clubPostRow(_ post: SpotterClubPost, club: SpotterLocalClub) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if let author = post.author {
                Button { selectedClubAuthor = author } label: {
                    SpotterClubPortrait(store: store, path: author.portraitPath, name: author.name, size: 34)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("View \(author.name)’s club profile")
            } else {
                SpotterClubPortrait(store: store, path: nil, name: post.authorName, size: 34)
                    .frame(width: 44, height: 44)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(post.authorName)
                        .font(FWBFont.subheadline.weight(.bold))
                    if let date = ContinuityDateCoding.date(from: post.createdAt) {
                        Text(date, format: .dateTime.hour().minute())
                            .font(FWBFont.caption)
                            .foregroundStyle(Color.fwbMuted)
                    }
                }
                Text(clubPostText(post)).font(FWBFont.subheadline).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                if post.mine {
                    Button("Delete post", systemImage: "trash", role: .destructive) {
                        deletingClubPost = ClubPostAction(club: club, post: post)
                    }
                } else {
                    Button("Report post", systemImage: "flag") {
                        clubReportReason = ""
                        reportingClubPost = ClubPostAction(club: club, post: post)
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Color.fwbMuted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .disabled(store.isWorking || previewMode)
            .accessibilityLabel("Post options")
        }
        .padding(10)
        .background(Color.fwbCard, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.fwbLine).allowsHitTesting(false) }
    }

    private func reportClubPostSheet(_ target: ClubPostAction) -> some View {
        let reason = clubReportReason.trimmingCharacters(in: .whitespacesAndNewlines)
        return NavigationStack {
            Form {
                TextField("Reason", text: $clubReportReason, axis: .vertical).lineLimit(2...4)
                statusMessages
                Button("Send report") {
                    Task {
                        if await store.reportClubPost(target.post, in: target.club, reason: reason) {
                            reportingClubPost = nil
                            notice = "Report sent."
                        }
                    }
                }
                .disabled(store.isWorking || reason.isEmpty || reason.unicodeScalars.count > SpotterStore.reportReasonLimit)
            }
            .scrollContentBackground(.hidden)
            .background(Color.fwbCanvas.ignoresSafeArea())
            .navigationTitle("Report post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { reportingClubPost = nil }.disabled(store.isWorking)
                }
            }
        }
        .interactiveDismissDisabled(store.isWorking)
    }

    private var discoverResults: some View {
        let members = discoveryMembers
        return VStack(alignment: .leading, spacing: 12) {
            if loadedDiscoveryScope != discoveryScope ||
                (members.isEmpty && (store.isLoadingMembers || discoveryPageRequest != nil)) {
                ProgressView("Finding partners…")
            } else if members.isEmpty {
                note("No profiles match these filters.")
                if canLoadNextDiscoveryPage {
                    Button("Load more matches") { moveDiscovery(by: 1) }
                        .buttonStyle(FWBSecondaryButtonStyle())
                }
                if !discoveryPreferences.hiddenMembers.isEmpty {
                    Button("Show hidden profiles", systemImage: "eye") { showHiddenProfiles() }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("spotter.discover.showHidden")
                }
            } else {
                if let index = discoveryIndex {
                    let member = members[index]
                    let nextMember = members.indices.contains(index + 1) ? members[index + 1] : nil
                    discoveryMemberCard(member, nextMember: nextMember)
                        .id(member.id)
                        .transition(reduceMotion ? .identity : .asymmetric(
                            insertion: .offset(y: CGFloat(discoveryDirection) * 42).combined(with: .opacity),
                            removal: .offset(y: CGFloat(discoveryDirection) * -42).combined(with: .opacity)
                        ))
                } else if store.isLoadingMembers || store.isWorking || discoveryPageRequest != nil {
                    ProgressView("Finding partners…")
                } else {
                    note("You’ve reached the end of these matches.")
                        .accessibilityActions { discoveryAccessibilityActions }
                    if canLoadNextDiscoveryPage {
                        Button("Load more matches") { moveDiscovery(by: 1) }
                            .buttonStyle(FWBSecondaryButtonStyle())
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
    }

    @ViewBuilder
    private var discoveryAccessibilityActions: some View {
        if discoveryIndex(for: -1) != nil {
            Button("Previous profile") { moveDiscovery(by: -1) }
        }
        if discoveryIndex(for: 1) != nil {
            Button("Next profile") { moveDiscovery(by: 1) }
        } else if canLoadNextDiscoveryPage {
            Button("Load more matches") { moveDiscovery(by: 1) }
        } else if canShowDemoProfiles && discoveryMatchesExhausted {
            Button("Next demo profile") { browsesDemoProfiles = true }
        }
    }

    private func unreadBadge(_ count: Int) -> some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(FWBFont.caption.weight(.bold).monospacedDigit())
            .foregroundStyle(Color.fwbBrandPrimaryInk)
            .padding(.horizontal, 6)
            .frame(minWidth: 24, minHeight: 24)
            .background(Color.fwbBrandPrimary, in: Capsule())
            .overlay { Capsule().strokeBorder(.black, lineWidth: 1) }
    }

    private var currentDiscoveryMember: SpotterMember? {
        guard stage == .browse, section == .discover, !previewMode || isGlassAudit,
              !isShowingDemoProfiles, let index = discoveryIndex else { return nil }
        return discoveryMembers[index]
    }

    private var currentDiscoveryDemo: SpotterDemoProfilesDeck.Example? {
        guard stage == .browse, section == .discover, !previewMode || isGlassAudit,
              isShowingDemoProfiles else { return nil }
        let visible = SpotterDemoProfilesDeck.visibleProfiles(excluding: hiddenDemoIDs)
        return visible.first { $0.id == selectedDemoProfileID } ?? visible.first
    }

    private var showsDiscovery: Bool {
        showsSpotterNavigation && section == .discover
    }

    private var isGlassAudit: Bool {
        #if DEBUG
        previewMode && ProcessInfo.processInfo.arguments.contains("--spotter-glass-audit")
        #else
        false
        #endif
    }

    private var discoveryActions: some View {
        let demo = currentDiscoveryDemo
        let member = currentDiscoveryMember
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            if let demo {
                hideDiscoveryButton(name: demo.name, identifier: "spotter.demos.hide") { hideDemoProfile(demo.id) }
            } else if let member {
                hideDiscoveryButton(name: member.name, identifier: "spotter.discover.hide") { hideFromDiscovery(member) }
            }

            refreshDiscoveryButton

            if demo != nil {
                connectDiscoveryButton(identifier: "spotter.demos.connect") { showsDemoConnectionPreview = true }
                    .accessibilityHint("Opens a connection preview for this demo profile")
            } else if let member {
                partnerAction(member)
            }
        }
    }

    private var isDiscoveryRefreshUnavailable: Bool {
        store.isWorking || store.isLoadingMembers || discoveryPageRequest != nil
    }

    private var refreshDiscoveryButton: some View {
        Button {
            Task { await refreshDiscovery(startsFromClosest: true) }
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 17, weight: .semibold))
        }
        .buttonStyle(neutralDiscoveryAction)
        .frame(width: 50)
        .disabled(isDiscoveryRefreshUnavailable)
        .accessibilityLabel("Refresh Discover")
        .accessibilityIdentifier("spotter.discover.refresh")
    }

    private var neutralDiscoveryAction: SpotterDiscoveryButtonStyle {
        SpotterDiscoveryButtonStyle(prominent: false)
    }

    private func hideDiscoveryButton(name: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("Hide", systemImage: "eye.slash")
        }
        .buttonStyle(neutralDiscoveryAction)
        .disabled(store.isWorking)
        .accessibilityHint("Hides \(name) from Discover on this device")
        .accessibilityIdentifier(identifier)
    }

    private func connectDiscoveryButton(identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("Connect", systemImage: "person.badge.plus")
        }
        .buttonStyle(SpotterDiscoveryButtonStyle(prominent: true))
        .disabled(store.isWorking)
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func partnerAction(_ member: SpotterMember) -> some View {
        if let connection = store.connections.first(where: { $0.member.id == member.id }) {
            if connection.status == .accepted {
                Button("Open chat") { openChat(connection.id) }
                    .buttonStyle(neutralDiscoveryAction)
            } else if connection.direction == .incoming {
                Button("View request", action: showMatchRequests)
                    .buttonStyle(neutralDiscoveryAction)
            } else {
                note("Request sent")
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
        } else {
            connectDiscoveryButton(identifier: "spotter.discover.connect") {
                Task {
                    guard !previewMode else { return }
                    if await store.connect(memberID: member.id) { notice = "Request sent." }
                }
            }
        }
    }

    private func showMatchRequests() {
        if showsConversation { closeChat() }
        expandsMatchRequests = true
        section = .matches
    }

    private var matchRequests: some View {
        let incomingCount = store.connections.filter { $0.status == .pending && $0.direction == .incoming }.count
        return DisclosureGroup(isExpanded: $expandsMatchRequests) {
            requests
                .padding(.top, 8)
        } label: {
            HStack(spacing: 6) {
                Label("Requests", systemImage: "tray")
                if incomingCount > 0 {
                    unreadBadge(incomingCount).accessibilityLabel("\(incomingCount) incoming")
                }
            }
            .font(FWBFont.subheadline.weight(.semibold))
            .foregroundStyle(Color.fwbFocus)
            .frame(minHeight: 44)
        }
        .tint(Color.fwbFocus)
        .accessibilityIdentifier("spotter.matches.requests")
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
                    memberProfileButton(connection.member)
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
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(connection.member.name, systemImage: "clock")
                            .foregroundStyle(Color.fwbWarmWhite)
                        Spacer(minLength: 0)
                        memberProfileButton(connection.member)
                    }
                    Button("Cancel request") {
                        Task {
                            notice = nil
                            if await store.cancelRequest(connectionID: connection.id) {
                                notice = "Request canceled."
                            }
                        }
                    }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    .disabled(store.isWorking || previewMode)
                    .accessibilityLabel("Cancel request to \(connection.member.name)")
                    .accessibilityIdentifier("spotter.requests.cancel")
                }
            }
            Button("Refresh requests") { Task { await store.refreshConnections() } }
                .disabled(store.isLoadingConnections)
        }
    }

    private var matchesView: some View {
        let accepted = acceptedConnections
        return VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Matches")
                    .font(FWBFont.title.weight(.bold))
                    .foregroundStyle(Color.fwbInk)
                    .accessibilityAddTraits(.isHeader)
                if !accepted.isEmpty {
                    note(accepted.count == 1 ? "1 connection" : "\(accepted.count) connections")
                }
            }
            .padding(.top, 4)
            matchRequests
            if accepted.isEmpty {
                if store.isLoadingConnections {
                    ProgressView("Loading matches…")
                } else {
                    note("Once a request is accepted, you can message each other here.")
                    if store.errorMessage != nil {
                        Button("Refresh matches") { Task { await store.refreshConnections() } }
                    }
                }
            } else {
                matchGroups(accepted)
            }
        }
    }

    private var acceptedConnections: [SpotterConnection] {
        store.connections.filter { $0.status == .accepted }
    }

    private func matchGroups(_ connections: [SpotterConnection], inConversation: Bool = false) -> some View {
        let groups = MatchGroup.grouped(connections)
        return LazyVStack(alignment: .leading, spacing: 20) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: group.symbol)
                            .foregroundStyle(Color.fwbGoldText)
                            .accessibilityHidden(true)
                        Text(group.title)
                            .foregroundStyle(Color.fwbInk)
                    }
                    .font(FWBFont.title3.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 4)

                    LazyVStack(spacing: 0) {
                        ForEach(group.connections) { connection in
                            if connection.id != group.connections.first?.id {
                                Divider().overlay(Color.fwbLine).padding(.horizontal, 14)
                            }
                            matchRow(connection, inConversation: inConversation)
                        }
                    }
                    .background(Color.fwbCard, in: .rect(cornerRadius: FWBLayout.cardRadius))
                }
            }
        }
    }

    private func matchRow(_ connection: SpotterConnection, inConversation: Bool) -> some View {
        let member = connection.member
        let availability = member.availability.lazy
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        let profileLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return HStack(spacing: 8) {
            Button {
                if inConversation {
                    conversationProfileDestination = .member(member)
                } else {
                    profileDestination = .member(member)
                }
            } label: {
                profileLayout {
                    SpotterClubPortrait(store: store, path: member.portraitPath, name: member.name,
                                        size: inConversation ? 44 : 56)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(member.name)
                            .font(FWBFont.headline.weight(.bold))
                            .foregroundStyle(Color.fwbInk)
                        if let availability { note(availability) }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens this Spotter profile")
            .accessibilityIdentifier("spotter.matches.profile.\(connection.id)")

            Button { openChat(connection.id) } label: {
                Image(systemName: "ellipsis.bubble")
                    .font(FWBFont.headline.weight(.semibold))
                    .foregroundStyle(Color.fwbFocus)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .overlay(alignment: .topTrailing) {
                        if connection.unreadCount > 0 {
                            unreadBadge(connection.unreadCount)
                                .scaleEffect(0.72, anchor: .topTrailing)
                                .offset(x: 3, y: -4)
                                .accessibilityHidden(true)
                        }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Message \(member.name)")
            .accessibilityValue(unreadMessageLabel(connection.unreadCount))
            .accessibilityIdentifier("spotter.matches.message.\(connection.id)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var conversationScreen: some View {
        withModeration(on: .conversation) { conversationContent }
    }

    private var conversationContent: some View {
        let selected = acceptedConnections.first { $0.id == selectedChatID }
        let showsConversationSidebar = duoLayout.showsColumns && !dynamicTypeSize.isAccessibilitySize
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Color.clear.frame(height: 0).id("spotter.conversation.top").accessibilityHidden(true)
                    statusMessages
                    if let selected, showsConversationSidebar {
                        HStack(alignment: .top, spacing: 24) {
                            matchGroups(acceptedConnections, inConversation: true)
                                .frame(width: 260, alignment: .leading)
                            conversation(selected).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else if let selected {
                        conversation(selected)
                    }
                }
                .frame(maxWidth: showsConversationSidebar ? 900 : 560, alignment: .leading)
                .padding(FWBLayout.pagePadding)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: selectedChatID) { _, _ in proxy.scrollTo("spotter.conversation.top", anchor: .top) }
            .onChange(of: store.messages.last?.id) { previous, current in
                if let current, selectedChatID != nil, previous == nil || store.messages.last?.mine == true {
                    proxy.scrollTo(current, anchor: .bottom)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let selected { conversationComposer(selected) }
        }
        .observesClientTabDockScroll(isEnabled: true)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.fwbCanvas.ignoresSafeArea())
        .navigationTitle(selected?.member.name ?? "Conversation")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
        .toolbar {
            if let selected {
                ToolbarItem(placement: .topBarTrailing) {
                    moderationMenu(selected.member)
                }
            }
        }
        .navigationDestination(item: $conversationProfileDestination) { destination in
            profileScreen(destination, inConversation: true)
        }
        .task(id: conversationSelection) { await loadConversation() }
        .task(id: liveUpdates) {
            if let updates = liveUpdates, updates.isConversation { await pollIncomingActivity(updates) }
        }
        .refreshable { await loadConversation(refreshConnections: true) }
        .onChange(of: store.connections) { previous, connections in
            reconcileConnectionAccess(previous, connections)
        }
    }

    private func unreadMessageLabel(_ count: Int) -> String {
        switch count {
        case 0: ""
        case 1: "1 unread message"
        default: "\(count) unread messages"
        }
    }

    private func conversation(_ connection: SpotterConnection) -> some View {
        let latestIncomingID = store.messages.last(where: { !$0.mine })?.id
        let readMarker = visibleReadMarker(connectionID: connection.id)
        let bottomClearance = dockClearance
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    conversationProfileDestination = .member(connection.member)
                } label: {
                    SpotterPortraitTile(store: store, member: connection.member)
                        .frame(width: 48, height: 48)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("View \(connection.member.name)’s Spotter profile")
                .accessibilityIdentifier("spotter.connections.avatar")
                VStack(alignment: .leading, spacing: 0) {
                    Text(connection.member.name)
                        .font(FWBFont.headline)
                        .accessibilityAddTraits(.isHeader)
                    memberProfileButton(connection.member, inConversation: true)
                        .foregroundStyle(Color.fwbFocus)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            if store.hasOlderMessages {
                Button("Load earlier messages") { Task { await store.loadOlderMessages(connectionID: connection.id) } }
                    .disabled(store.isLoadingMessages)
            }
            if store.isLoadingMessages && store.messages.isEmpty {
                ProgressView("Loading messages…")
            } else if store.messages.isEmpty {
                messageEmptyState("No messages yet", detail: "Say hello to \(connection.member.name).",
                                  symbol: "bubble.left")
            }
            ForEach(store.messages) { item in
                if item.id == latestIncomingID {
                    let marker = ReadMarker(connectionID: connection.id, messageID: item.id)
                    messageRow(item, member: connection.member)
                        .id(item.id)
                        .onGeometryChange(for: Bool.self) { geometry in
                            guard let viewport = geometry.bounds(of: .scrollView) else { return false }
                            let row = geometry.frame(in: .scrollView)
                            let seenHeight = min(viewport.height - bottomClearance, row.maxY) - max(0, row.minY)
                            return row.height > 0 && seenHeight >= min(row.height * 0.5, 48)
                        } action: { isVisible in
                            if isVisible {
                                visibleIncomingMessage = marker
                            } else if visibleIncomingMessage == marker {
                                visibleIncomingMessage = nil
                            }
                        }
                } else {
                    messageRow(item, member: connection.member).id(item.id)
                }
            }
        }
        .task(id: readMarker) {
            guard let readMarker else { return }
            do { try await Task.sleep(for: .milliseconds(300)) }
            catch { return }
            guard !Task.isCancelled,
                  visibleReadMarker(connectionID: connection.id) == readMarker else { return }
            await store.markConversationRead(connectionID: readMarker.connectionID, through: readMarker.messageID)
        }
    }

    private func conversationComposer(_ connection: SpotterConnection) -> some View {
        messageComposer("Message \(connection.member.name)", draft: $message,
                        limit: SpotterStore.messageLimit, identifier: "spotter.chats.message") {
            Button {
                send(to: connection.id)
            } label: {
                Image(systemName: "arrow.up")
                    .accessibilityHidden(true)
            }
            .buttonStyle(FWBPrimaryButtonStyle(fill: .fwbBrandPrimary, expands: false))
            .disabled(store.isWorking || cleanedMessage.isEmpty || cleanedMessage.unicodeScalars.count > SpotterStore.messageLimit)
            .accessibilityLabel("Send message")
            .accessibilityIdentifier("spotter.chats.send")
        }
    }

    private func messageComposer<Submit: View>(
        _ placeholder: String, draft: Binding<String>, limit: Int, identifier: String,
        @ViewBuilder submit: () -> Submit
    ) -> some View {
        VStack(spacing: 0) {
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                if draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count > limit {
                    Text("Use \(limit) characters or fewer.")
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbRed)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(placeholder, text: draft, axis: .vertical)
                        .font(FWBFont.body)
                        .lineLimit(1...4)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(minHeight: 44)
                        .background(Color.fwbSurfaceRaised, in: .rect(cornerRadius: 14))
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.fwbLine).allowsHitTesting(false) }
                        .accessibilityIdentifier(identifier)
                    submit()
                }
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, FWBLayout.pagePadding)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
        }
        .background { Color.fwbCanvas.ignoresSafeArea(edges: .bottom) }
    }

    private func messageEmptyState(_ title: String, detail: String, symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Color.fwbActionTint)
                .frame(width: 46, height: 46)
                .background(Color.fwbActionTint.opacity(0.12), in: .rect(cornerRadius: 14))
                .accessibilityHidden(true)
            Text(title).font(FWBFont.headline)
            Text(detail)
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
                .multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .combine)
        .frame(maxWidth: .infinity, minHeight: 170)
    }

    private func visibleReadMarker(connectionID: UUID) -> ReadMarker? {
        guard isSpotterActive, showsConversation, scenePhase == .active,
              conversationProfileDestination == nil, reportTarget == nil, blockTarget == nil,
              selectedChatID == connectionID,
              store.connections.contains(where: { $0.id == connectionID && $0.status == .accepted && $0.unreadCount > 0 }),
              let marker = visibleIncomingMessage, marker.connectionID == connectionID,
              marker.messageID == store.messages.last(where: { !$0.mine })?.id else { return nil }
        return marker
    }

    private func messageRow(_ item: SpotterMessage, member: SpotterMember) -> some View {
        HStack(alignment: .top) {
            if item.mine { Spacer(minLength: 20) }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.body).textSelection(.enabled)
                if let date = item.date {
                    Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(item.mine ? Color.fwbBrandPrimary.opacity(0.12) : Color.fwbSurfaceRaised,
                        in: RoundedRectangle(cornerRadius: 16))
            if !item.mine {
                moderationMenu(member, messageID: item.id)
                Spacer(minLength: 20)
            }
        }
    }

    private func memberProfileButton(_ member: SpotterMember, inConversation: Bool = false) -> some View {
        Button("View profile", systemImage: "person.crop.circle") {
            if inConversation { conversationProfileDestination = .member(member) }
            else { profileDestination = .member(member) }
        }
            .font(FWBFont.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .accessibilityLabel("View \(member.name)’s Spotter profile")
            .accessibilityIdentifier("spotter.member.viewProfile")
    }

    private func discoveryMemberCard(_ member: SpotterMember, nextMember: SpotterMember?) -> some View {
        let focus = [member.goals.first, member.availability.first].compactMap { $0 }.joined(separator: " · ")
        return SpotterDiscoveryPhotoCard(
            isDemo: false,
            canGoBack: discoveryIndex(for: -1) != nil,
            canGoForward: discoveryIndex(for: 1) != nil || canLoadNextDiscoveryPage
                || (canShowDemoProfiles && discoveryMatchesExhausted),
            onPrevious: { moveDiscovery(by: -1) },
            onNext: { moveDiscovery(by: 1) },
            portrait: {
                SpotterDiscoveryPortrait(store: store, member: member, nextMember: nextMember)
            },
            summary: {
                SpotterDiscoveryProfileSummary(
                    name: member.name, focus: focus, brief: member.preferences.first ?? member.about,
                    profileLabel: "View \(member.name)’s Spotter profile"
                ) { profileDestination = .member(member) }
            },
            options: {
                moderationMenu(member)
                    .foregroundStyle(.white)
                    .background(.black.opacity(0.45), in: Circle())
            }
        )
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
        .disabled(previewMode)
    }

    private var moderationSurface: ModerationSurface {
        if showsConversation {
            return conversationProfileDestination == nil ? .conversation : .conversationProfile
        }
        return profileDestination == nil ? .spotter : .profile
    }

    private func withModeration<Content: View>(on surface: ModerationSurface, content: () -> Content) -> some View {
        content()
            .sheet(item: Binding(
                get: { moderationSurface == surface ? reportTarget : nil },
                set: { if moderationSurface == surface { reportTarget = $0 } }
            )) { target in
                reportSheet(target)
            }
            .confirmationDialog(
                "Block this member?",
                isPresented: Binding(
                    get: { moderationSurface == surface && blockTarget != nil },
                    set: { if !$0, moderationSurface == surface { blockTarget = nil } }
                ),
                titleVisibility: .visible, presenting: blockTarget
            ) { member in
                Button("Block \(member.name)", role: .destructive) { block(member) }
            } message: { _ in
                Text("This member will be removed from your matches, requests, and chats.")
            }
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
            .scrollContentBackground(.hidden)
            .background(Color.fwbCanvas.ignoresSafeArea())
            .navigationTitle(target.messageID == nil ? "Report profile" : "Report message")
            .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { reportTarget = nil }.disabled(store.isWorking)
                }
            }
        }
        .interactiveDismissDisabled(store.isWorking)
    }

    private var cleanedMessage: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var partnerGender: PartnerGender { discoveryPreferences.gender }

    private var appliedDiscoveryFilters: SpotterDiscoveryFilters {
        var filters = discoveryPreferences.filters ?? SpotterDiscoveryFilters()
        filters.gender = partnerGender.filter
        return filters
    }

    private var completeReportReason: String {
        let details = reportDetails.trimmingCharacters(in: .whitespacesAndNewlines)
        return details.isEmpty ? reportReason : "\(reportReason): \(details)"
    }

    private var profileStage: Stage {
        guard let profile = store.profile else { return .welcome }
        return profile.active ? .browse : .clubsOnly
    }

    private var selectedSection: Section {
        stage == .clubsOnly && section != .profile ? .groups : section
    }

    private var contentLoad: ContentLoad {
        let current = selectedSection
        let groupsOnly = stage == .clubsOnly && isSelectedTab && !previewMode
        return ContentLoad(active: (isSpotterActive && !showsConversation) || groupsOnly,
                           section: current, filters: appliedDiscoveryFilters,
                           trainingZIP: current == .groups || current == .profile ? store.profile?.zip : nil,
                           requestsRoute: current == .matches ? requestsRoute : nil)
    }

    private var isSpotterActive: Bool { isSelectedTab && stage == .browse && !previewMode }

    private var conversationSelection: LiveUpdateScope? {
        guard isSpotterActive, showsConversation, let selectedChatID else { return nil }
        return LiveUpdateScope(isConversation: true, chatID: selectedChatID)
    }

    private var liveUpdates: LiveUpdateScope? {
        guard isSpotterActive, scenePhase == .active else { return nil }
        return conversationSelection ?? LiveUpdateScope(isConversation: false, chatID: nil)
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
        guard contentLoad.active else { return }
        switch contentLoad.section {
        case .groups:
            await loadLocalClubs()
        case .profile:
            async let clubs: Void = store.refreshJoinedLocalClubs()
            if isSpotterActive { await store.refreshConnections() }
            await clubs
        case .matches:
            await store.refreshConnections()
        case .discover:
            await store.refreshConnections()
            if !Task.isCancelled, contentLoad.active, section == .discover {
                await refreshDiscovery()
            }
        }
    }

    private func loadConversation(refreshConnections: Bool = false) async {
        guard let chatID = conversationSelection?.chatID else { return }
        if refreshConnections { await store.refreshConnections() }
        guard !Task.isCancelled, conversationSelection?.chatID == chatID,
              acceptedConnections.contains(where: { $0.id == chatID }) else { return }
        await store.refreshMessages(connectionID: chatID)
    }

    private func reconcileConnectionAccess(_ previous: [SpotterConnection], _ connections: [SpotterConnection]) {
        let allowed = connections.filter { $0.status == .accepted }
        if let selectedChatID, !allowed.contains(where: { $0.id == selectedChatID }) { closeChat() }
        let removedMemberIDs = Set(previous.filter { $0.status == .accepted }.map(\.member.id))
            .subtracting(allowed.map(\.member.id))
        if case .member(let member) = profileDestination, removedMemberIDs.contains(member.id) {
            profileDestination = nil
        }
        if case .member(let member) = conversationProfileDestination, removedMemberIDs.contains(member.id) {
            conversationProfileDestination = nil
        }
    }

    private var discoverySearchRadius: Int? {
        guard let profile = store.profile, profile.searchArea == "radius" else { return nil }
        return profile.radius
    }

    private var discoveryScope: DiscoveryScope {
        DiscoveryScope(filters: appliedDiscoveryFilters, zip: store.profile?.zip, area: store.profile?.searchArea,
                       radius: discoverySearchRadius)
    }

    private var discoveryMembers: [SpotterMember] {
        // Preserve the backend’s matching order across pages.
        guard loadedDiscoveryScope == discoveryScope else { return [] }
        let excluded = discoveryPreferences.hiddenMembers.union(acceptedConnections.lazy.map(\.member.id))
        return store.members.filter { !excluded.contains($0.id) }
    }

    private var discoveryIndex: Int? {
        switch discoveryPosition {
        case .nearest: discoveryMembers.indices.first
        case .member(let id): discoveryMembers.firstIndex { $0.id == id }
        case .after: nil
        }
    }

    private func discoveryIndex(for direction: Int) -> Int? {
        let members = discoveryMembers
        let index: Int
        if case .after(let precedingID) = discoveryPosition {
            let preceding = members.firstIndex { $0.id == precedingID } ?? members.count - 1
            index = direction < 0 ? preceding : preceding + 1
        } else if let current = discoveryIndex {
            index = current + direction
        } else {
            return nil
        }
        return members.indices.contains(index) ? index : nil
    }

    private var canLoadNextDiscoveryPage: Bool {
        loadedDiscoveryScope == discoveryScope && store.hasMoreMembers && !store.isLoadingMembers
            && discoveryPageRequest == nil && !store.isWorking
    }

    private var canRecoverDiscoveryPosition: Bool {
        guard section == .discover, case .after = discoveryPosition, loadedDiscoveryScope == discoveryScope,
              !store.isLoadingMembers, !store.isWorking, discoveryPageRequest == nil else { return false }
        return discoveryIndex(for: 1) != nil || (!store.hasMoreMembers && discoveryIndex(for: -1) != nil)
    }

    private func recoverDiscoveryPosition() {
        if discoveryIndex(for: 1) != nil {
            moveDiscovery(by: 1)
        } else {
            showPreviousMatchAfterRemoval()
        }
    }

    private func resetDiscoveryPosition() {
        discoveryPosition = .nearest
        discoveryPageRequest = nil
        browsesDemoProfiles = false
        selectedDemoProfileID = nil
    }

    private func reconcileDiscovery(previous: [UUID], current: [UUID]) {
        guard loadedDiscoveryScope == discoveryScope else { return }
        switch discoveryPosition {
        case .nearest:
            if let nearest = current.first { discoveryPosition = .member(nearest) }
        case .member(let id):
            guard !current.contains(id), let oldIndex = previous.firstIndex(of: id) else { return }
            let remainingIDs = Set(current)
            if let next = previous.dropFirst(oldIndex + 1).first(where: remainingIDs.contains) {
                discoveryPosition = .member(next)
            } else {
                let previousMatch = previous.prefix(oldIndex).last(where: remainingIDs.contains)
                discoveryPosition = .after(previousMatch)
            }
        case .after(let id):
            guard let id, !current.contains(id), let oldIndex = previous.firstIndex(of: id) else { return }
            let remainingIDs = Set(current)
            discoveryPosition = .after(previous.prefix(oldIndex).last(where: remainingIDs.contains))
        }
    }

    private func refreshDiscovery(startsFromClosest: Bool = false) async {
        if startsFromClosest && isDiscoveryRefreshUnavailable { return }
        let scope = discoveryScope
        discoveryPageRequest = nil
        if !isGlassAudit {
            if startsFromClosest { store.clearError() }
            await store.refreshMembers(filters: scope.filters)
        }
        guard !Task.isCancelled, discoveryScope == scope else { return }
        loadedDiscoveryScope = scope
        if startsFromClosest, section == .discover, store.didLoadLatestMemberPage {
            resetDiscoveryPosition()
            if discoveryMembers.isEmpty {
                selectedDemoProfileID = currentDiscoveryDemo?.id
            }
        }
        if discoveryMembers.isEmpty, section == .discover, canLoadNextDiscoveryPage {
            resetDiscoveryPosition()
            moveDiscovery(by: 1)
        }
    }

    private func moveDiscovery(by direction: Int) {
        if let index = discoveryIndex(for: direction) {
            showDiscoveryMember(discoveryMembers[index].id, direction: direction)
        } else if direction > 0, canLoadNextDiscoveryPage {
            let requestID = UUID()
            let originalPosition = discoveryPosition
            let scope = discoveryScope
            let loadedIDs = Set(discoveryMembers.map(\.id))
            discoveryPageRequest = requestID
            Task {
                defer {
                    if discoveryPageRequest == requestID {
                        discoveryPageRequest = nil
                        if !Task.isCancelled, section == .discover, discoveryScope == scope,
                           discoveryPosition == originalPosition, !store.isLoadingMembers, !store.hasMoreMembers {
                            if canShowDemoProfiles && discoveryMatchesExhausted {
                                browsesDemoProfiles = true
                            } else {
                                showPreviousMatchAfterRemoval()
                            }
                        }
                    }
                }
                while !Task.isCancelled, discoveryPageRequest == requestID, section == .discover,
                      discoveryScope == scope, discoveryPosition == originalPosition, store.hasMoreMembers,
                      !store.isLoadingMembers, !store.isWorking {
                    let fetchedCount = store.members.count
                    await store.loadMoreMembers()
                    guard !Task.isCancelled, discoveryPageRequest == requestID, section == .discover,
                          discoveryScope == scope, discoveryPosition == originalPosition else { return }
                    if let next = discoveryMembers.first(where: { !loadedIDs.contains($0.id) }) {
                        showDiscoveryMember(next.id, direction: direction)
                        return
                    }
                    // A failed or stalled page must allow the member to retry.
                    if store.members.count == fetchedCount { return }
                }
            }
        } else if direction > 0, canShowDemoProfiles, discoveryMatchesExhausted {
            browsesDemoProfiles = true
        }
    }

    private func returnToMatches() {
        if discoveryIndex == nil { showPreviousMatchAfterRemoval() }
        browsesDemoProfiles = false
        selectedDemoProfileID = nil
    }

    private func showDiscoveryMember(_ id: UUID, direction: Int) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
            discoveryDirection = direction
            discoveryPosition = .member(id)
        }
    }

    private func setPartnerGender(_ gender: PartnerGender) {
        guard discoveryPreferences.gender != gender else { return }
        var updated = discoveryPreferences
        updated.gender = gender
        loadedDiscoveryScope = nil
        saveDiscoveryPreferences(updated)
        if isGlassAudit { loadedDiscoveryScope = discoveryScope }
    }

    private func applyDiscoveryFilters(_ filters: SpotterDiscoveryFilters, searchRadius: Int?,
                                       showsDemos: Bool, restoresHiddenDemos: Bool) async -> String? {
        let coverageChanged = searchRadius != discoverySearchRadius
        if coverageChanged {
            guard await saveSearchCoverage(searchRadius) else {
                return store.errorMessage ?? "Couldn’t save your search area. Try again."
            }
            resetDiscoveryPosition()
        }
        let filtersChanged = filters != appliedDiscoveryFilters
        var updated = discoveryPreferences
        if filtersChanged {
            updated.gender = filters.gender.flatMap(PartnerGender.init(rawValue:)) ?? .everyone
            var extraFilters = filters
            extraFilters.gender = nil
            updated.filters = extraFilters == SpotterDiscoveryFilters() ? nil : extraFilters
            loadedDiscoveryScope = nil
        }
        updated.hidesDemoProfiles = showsDemos ? nil : true
        if restoresHiddenDemos { updated.hiddenDemoProfileIDs = nil }
        saveDiscoveryPreferences(updated)
        if !showsDemos { returnToMatches() }
        if filtersChanged && isGlassAudit { loadedDiscoveryScope = discoveryScope }
        if coverageChanged && !filtersChanged { await refreshDiscovery() }
        return nil
    }

    private func hideDemoProfile(_ id: Int) {
        let visible = SpotterDemoProfilesDeck.visibleProfiles(excluding: hiddenDemoIDs)
        guard let index = visible.firstIndex(where: { $0.id == id }) else { return }
        let next = visible.indices.contains(index + 1) ? visible[index + 1].id : visible.prefix(index).last?.id
        var updated = discoveryPreferences
        updated.hiddenDemoProfileIDs = hiddenDemoIDs.union([id])
        saveDiscoveryPreferences(updated)
        selectedDemoProfileID = next
        if !canShowDemoProfiles { returnToMatches() }
    }

    private func hideFromDiscovery(_ member: SpotterMember) {
        let previous = discoveryMembers.map(\.id)
        var updated = discoveryPreferences
        updated.hiddenMembers.insert(member.id)
        saveDiscoveryPreferences(updated)
        reconcileDiscovery(previous: previous, current: discoveryMembers.map(\.id))
        if discoveryIndex == nil {
            if canLoadNextDiscoveryPage {
                moveDiscovery(by: 1)
            } else if !store.isLoadingMembers, !store.hasMoreMembers {
                showPreviousMatchAfterRemoval()
            }
        }
    }

    private func showPreviousMatchAfterRemoval() {
        guard case .after = discoveryPosition, let previous = discoveryIndex(for: -1) else { return }
        showDiscoveryMember(discoveryMembers[previous].id, direction: -1)
    }

    private func showHiddenProfiles() {
        var updated = discoveryPreferences
        updated.hiddenMembers.removeAll()
        resetDiscoveryPosition()
        saveDiscoveryPreferences(updated)
        if discoveryMembers.isEmpty { Task { await refreshDiscovery() } }
    }

    private func saveDiscoveryPreferences(_ preferences: DeviceDiscoveryPreferences) {
        discoveryPreferences = preferences
        if !previewMode, let encoded = try? JSONEncoder().encode(preferences) {
            UserDefaults.standard.set(encoded, forKey: discoveryPreferencesKey)
        }
    }

    private func beginSetup(clubProfile: SpotterProfile? = nil, groupsOnly: Bool = false) {
        draft = clubProfile ?? SpotterProfile()
        draftPartnerGender = partnerGender
        trainingDetailsDraft = SpotterProfileDetails()
        activationDetailsFailed = false
        editingProfile = false
        confirmsAdult = clubProfile != nil
        agreesToWaiver = clubProfile != nil
        setupPhotoPreview = nil
        setupPhotoUploaded = false
        setupPhotoError = nil
        trainingZIPError = nil
        store.clearError()
        open(clubProfile == nil ? .age(groupsOnly: groupsOnly) : .setup(.location))
    }

    private func advanceSetup(_ step: Step) {
        guard let next = Step(rawValue: step.rawValue + 1) else {
            saveProfile()
            return
        }
        guard step == .location, !editingProfile || draft.zip != store.profile?.zip else {
            open(.setup(next))
            return
        }
        let zip = draft.zip
        trainingZIPError = nil
        Task {
            let eligibility = await store.checkMatchingEligibility(zip: zip)
            guard stage == .setup(.location), draft.zip == zip else { return }
            switch eligibility {
            case .eligible: open(.setup(next))
            case .outsidePilot:
                if editingProfile { trainingZIPError = SpotterStore.outsidePilotMessage }
                else { open(.clubSetup(outsideMatchingArea: true)) }
            case .invalidZIP: trainingZIPError = SpotterStore.invalidTrainingZIPMessage
            case nil: break
            }
        }
    }

    private func enableClubs() {
        guard confirmsAdult, agreesToWaiver else { return }
        let zip = draft.zip
        let displayName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            guard await store.enableClubs(zip: zip, displayName: displayName) else { return }
            confirmsAdult = false
            agreesToWaiver = false
            section = .groups
            open(profileStage)
        }
    }

    private func saveProfile() {
        let isEditing = editingProfile
        var profile = draft
        if !isEditing {
            guard confirmsAdult, agreesToWaiver, trainingDetailsDraft.isValidTrainingDetails,
                  isComplete(.availability), isComplete(.gym) else { return }
            profile.active = true
            profile.availability = trainingDetailsDraft.legacyAvailability
            // Keep the shared gym list subject to its own visibility setting.
            profile.gymName = ""
        }
        if profile.gym != "I have a gym membership" {
            profile.gymName = ""
            profile.otherGym = false
        }
        let adult = confirmsAdult
        let preferredGender = draftPartnerGender
        Task {
            guard await store.saveProfile(profile, adult: !isEditing && adult,
                waiverVersion: isEditing ? nil : SpotterStore.waiverVersion) else {
                if !isEditing && store.errorMessage == SpotterStore.outsidePilotMessage {
                    store.clearError()
                    open(.clubSetup(outsideMatchingArea: true))
                }
                return
            }
            setPartnerGender(preferredGender)
            if !isEditing && profile.gym != "I have a gym membership" {
                trainingDetailsDraft.gymNames = []
                trainingDetailsDraft.shareGyms = false
            }
            waiverPresentation = nil
            confirmsAdult = false
            agreesToWaiver = false
            editingProfile = false
            if !isEditing { section = .discover }
            open(isEditing ? profileStage : .activated)
            if !isEditing { await saveActivationDetails() }
        }
    }

    private func saveActivationDetails() async {
        guard stage == .activated, !isSavingActivationDetails, trainingDetailsDraft.hasOptionalContent else { return }
        isSavingActivationDetails = true
        activationDetailsFailed = false
        defer { isSavingActivationDetails = false }
        do {
            _ = try await store.saveProfileDetails(trainingDetailsDraft)
            trainingDetailsDraft = SpotterProfileDetails()
        } catch {
            activationDetailsFailed = true
        }
    }

    private func editProfile() {
        guard let profile = store.profile else { return }
        draft = profile
        draftPartnerGender = partnerGender
        editingProfile = true
        trainingZIPError = nil
        open(.setup(.location))
    }

    private func changeActive(_ active: Bool) {
        Task {
            guard await store.setActive(active) else { return }
            closeChat()
            resetDiscoveryPosition()
            section = .profile
            open(profileStage)
        }
    }

    private func saveSearchCoverage(_ radius: Int?) async -> Bool {
        guard !previewMode, var profile = store.profile else { return false }
        profile.searchArea = radius == nil ? "same_zip" : "radius"
        if let radius { profile.radius = radius }
        return await store.saveProfile(profile)
    }

    private func respond(to connection: SpotterConnection, accept: Bool) {
        Task {
            guard await store.respond(connectionID: connection.id, accept: accept) else { return }
            notice = accept ? "Connection accepted." : "Request declined."
        }
    }

    private func openChatFromProfile(_ id: UUID, inConversation: Bool) {
        guard acceptedConnections.contains(where: { $0.id == id }) else { return }
        if inConversation {
            conversationProfileDestination = nil
            openChat(id)
        } else {
            pendingProfileChatID = id
            profileDestination = nil
        }
    }

    private func openChat(_ id: UUID) {
        guard acceptedConnections.contains(where: { $0.id == id }) else { return }
        if selectedChatID != id { resetConversation() }
        section = .matches
        selectedChatID = id
        showsConversation = true
    }

    private func closeChat() {
        showsConversation = false
        resetConversation()
    }

    private func resetConversation() {
        store.closeConversation()
        selectedChatID = nil
        conversationProfileDestination = nil
        visibleIncomingMessage = nil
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
            if case .member(let displayedMember) = profileDestination, displayedMember.id == member.id {
                profileDestination = nil
            }
            if case .member(let displayedMember) = conversationProfileDestination, displayedMember.id == member.id {
                conversationProfileDestination = nil
            }
            notice = "Member blocked."
        }
    }

    private func isComplete(_ step: Step) -> Bool {
        switch step {
        case .goals: !draft.goals.isEmpty
        case .preferences: !draft.preferences.isEmpty
        case .availability:
            editingProfile ? !draft.availability.isEmpty
                : !trainingDetailsDraft.availabilitySchedule.isEmpty && trainingDetailsDraft.isValidAvailability
        case .level: !draft.level.isEmpty
        case .gym:
            !draft.gym.isEmpty && (draft.gym != "I have a gym membership"
                || (editingProfile
                    ? draft.gymName.unicodeScalars.count <= SpotterStore.gymNameLimit
                    : trainingDetailsDraft.isValidGyms))
        case .location: draft.zip.utf8.count == 5 && draft.zip.utf8.allSatisfy { (48...57).contains($0) }
        case .frequency: !draft.frequency.isEmpty
        case .profile:
            !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && draft.name.unicodeScalars.count <= SpotterStore.displayNameLimit
                && draft.about.unicodeScalars.count <= SpotterStore.aboutLimit
                && (editingProfile || trainingDetailsDraft.isValidTrainingDetails)
        }
    }

    private func open(_ next: Stage) {
        guard stage != next else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            if case .setup(let nextStep) = next {
                if case .setup(let currentStep) = stage {
                    setupMovesForward = nextStep.rawValue > currentStep.rawValue
                } else {
                    setupMovesForward = true
                }
            }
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
                            .foregroundStyle(selected ? Color.fwbActionTint : Color.fwbMuted)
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

private struct SpotterGlassSurface<Surface: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    let shape: Surface
    var interactive = false

    private var tint: Color {
        colorScheme == .dark ? Color(red: 39 / 255, green: 44 / 255, blue: 55 / 255) : .fwbSurfaceRaised
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(tint, in: shape)
        } else if #available(iOS 26, *) {
            content.glassEffect(.regular.tint(tint.opacity(0.55)).interactive(interactive), in: shape)
        } else {
            content.background {
                shape.fill(.ultraThinMaterial)
                    .overlay { shape.fill(tint.opacity(0.65)) }
                    .overlay { shape.strokeBorder(colorScheme == .dark ? .white.opacity(0.18) : Color.fwbBorder) }
            }
        }
    }
}

private struct SpotterDiscoveryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    let prominent: Bool

    static let gold = LinearGradient(colors: [Color(red: 1, green: 0.9, blue: 0.45), .fwbBrandPrimary,
                                               Color(red: 1, green: 0.76, blue: 0)],
                                     startPoint: .top, endPoint: .bottom)

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22)
        return configuration.label
            .font(FWBFont.subheadline.weight(.bold))
            .multilineTextAlignment(.center)
            .foregroundStyle(prominent ? Color.fwbBrandPrimaryInk : Color.fwbInk)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background {
                if prominent && colorScheme == .dark {
                    shape.fill(Self.gold)
                } else if prominent {
                    shape.fill(Color.fwbAccentFill)
                } else {
                    shape.fill(colorScheme == .dark ? .black.opacity(0.24) : Color.fwbInk.opacity(0.07))
                }
            }
            .overlay {
                let border: Color = prominent ? .white.opacity(0.3)
                    : (colorScheme == .dark ? .white.opacity(0.15) : .fwbBorder)
                shape.strokeBorder(border).allowsHitTesting(false)
            }
            .opacity(isEnabled ? 1 : 0.44)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
    }
}

private struct SpotterClubJoinButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    let expands: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        return configuration.label
            .font(FWBFont.subheadline.weight(.bold))
            .foregroundStyle(Color.fwbBrandPrimaryInk)
            .padding(.horizontal, 10)
            .frame(minWidth: 62, maxWidth: expands ? .infinity : nil, minHeight: 44)
            .background(Color.fwbBrandPrimary, in: shape)
            .opacity(isEnabled && !configuration.isPressed ? 1 : 0.55)
    }
}

private struct SpotterClubWaiverSheet: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var agrees = false
    let clubName: String
    let isWorking: Bool
    let error: String?
    let onCancel: () -> Void
    let onAgree: () -> Void
    private let consentLabel = "I’ve read and agree to this club waiver."

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Join \(clubName)").font(FWBFont.title3.weight(.bold))
                    Text("Draft for legal review · v1").font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        term("Activity and meetup risks", "Participation is voluntary. Member-organized activities and in-person meetups can involve injury, illness, or property loss from falls, collisions, traffic, weather, water conditions, or other people's conduct. I accept the inherent risks of activities and meetups I choose to attend.")
                        term("Online and in-person conduct", "I’ll treat members with respect and use my own judgment when making plans. I won’t harass, threaten, impersonate, or share another person's private information, location, photos, or messages without their permission.")
                        term("Limited release", "To the extent permitted by law, I release the operator of GRUNTR from claims arising solely from the inherent risks of member-organized activities and meetups I choose to attend. This preserves claims for gross negligence, intentional misconduct, fraud, and any rights or liability the law protects from waiver.")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                consentFooter
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(FWBLayout.pagePadding)
            .frame(maxWidth: .infinity)
            .background(Color.fwbCanvas.ignoresSafeArea())
            .navigationTitle("Club waiver")
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled(isWorking)
    }

    private var consentFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { agrees.toggle() } label: {
                Label(consentLabel, systemImage: agrees ? "checkmark.square.fill" : "square")
                    .font(FWBFont.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(Color.fwbSurfaceRaised, in: .rect(cornerRadius: 9))
            }
            .buttonStyle(.plain)
            .accessibilityRepresentation { Toggle(consentLabel, isOn: $agrees) }
            .accessibilityIdentifier("spotter.groups.waiver.agree")
            .disabled(isWorking)
            if let error {
                Text(error).font(FWBFont.subheadline).foregroundStyle(Color.fwbRed)
            }
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Button("Cancel", action: onCancel)
                    .buttonStyle(FWBPrimaryButtonStyle(fill: .fwbSurfaceRaised, ink: .fwbHeading))
                    .disabled(isWorking)
                Button("Agree and join", action: onAgree)
                    .buttonStyle(FWBPrimaryButtonStyle(fill: agrees ? .fwbBrandPrimary : .fwbSurfaceRaised,
                                                      ink: agrees ? .fwbBrandPrimaryInk : .fwbMuted))
                    .disabled(!agrees || isWorking)
                    .accessibilityIdentifier("spotter.groups.waiver.submit")
            }
        }
    }

    private func term(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(FWBFont.headline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(body).font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
        }
    }
}

private extension SpotterView {
    static let radii = [5, 10, 25, 50]
    static let discoveryGoals = ["Build strength", "Gain muscle", "Improve endurance", "Stay consistent",
                                 "Improve overall fitness", "Manage weight"]

    struct MatchGroup: Identifiable {
        let id: String?
        let title: String
        let connections: [SpotterConnection]

        var symbol: String {
            switch id {
            case "build strength", "gain muscle": "dumbbell"
            case "endurance": "figure.run"
            case "stay consistent": "calendar"
            case "improve overall fitness": "figure.mixed.cardio"
            case "manage weight": "scalemass"
            case nil: "person.2"
            default: "target"
            }
        }

        @MainActor
        static func grouped(_ connections: [SpotterConnection]) -> [Self] {
            let groups = Dictionary(grouping: connections) { connection in
                let key = firstGoal(for: connection)?.lowercased()
                return key == "improve endurance" ? "endurance" : key
            }
            return groups.map { key, connections in
                let title = switch key {
                case nil: "Other connections"
                case "endurance": "Endurance"
                case let key?:
                    SpotterView.discoveryGoals.first { $0.lowercased() == key }
                        ?? connections.first.flatMap { firstGoal(for: $0) } ?? key
                }
                return Self(id: key, title: title, connections: connections)
            }
            .sorted { lhs, rhs in
                guard let lhsID = lhs.id else { return false }
                guard let rhsID = rhs.id else { return true }
                return lhsID.localizedStandardCompare(rhsID) == .orderedAscending
            }
        }

        private static func firstGoal(for connection: SpotterConnection) -> String? {
            connection.member.goals.lazy
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
        }
    }

    struct ClubWaiverRequest: Identifiable {
        let club: SpotterLocalClub
        var id: String { club.key }
    }

    struct ClubPostAction: Identifiable {
        let club: SpotterLocalClub
        let post: SpotterClubPost
        var id: UUID { post.id }
    }

    struct DiscoveryFilterSheet: View {
        @Environment(\.dismiss) private var dismiss
        @State private var filters: SpotterDiscoveryFilters
        @State private var searchRadius: Int?
        @State private var isApplying = false
        @State private var saveError: String?
        @State private var showsDemos: Bool
        @State private var restoresHiddenDemos = false
        let hasHiddenDemos: Bool
        let onApply: (SpotterDiscoveryFilters, Int?, Bool, Bool) async -> String?

        init(filters: SpotterDiscoveryFilters, searchRadius: Int?, showsDemos: Bool, hasHiddenDemos: Bool,
             onApply: @escaping (SpotterDiscoveryFilters, Int?, Bool, Bool) async -> String?) {
            _filters = State(initialValue: filters)
            _searchRadius = State(initialValue: searchRadius)
            _showsDemos = State(initialValue: showsDemos)
            self.hasHiddenDemos = hasHiddenDemos
            self.onApply = onApply
        }

        var body: some View {
            NavigationStack {
                Form {
                    SwiftUI.Section {
                        Picker("Search radius", selection: $searchRadius) {
                            Text("Same ZIP").tag(nil as Int?)
                            ForEach(SpotterView.radii, id: \.self) { miles in
                                Text("Within \(miles) miles").tag(Optional(miles))
                            }
                        }
                        .accessibilityIdentifier("spotter.filters.searchArea")
                    } footer: {
                        Text("Distances are approximate and based on your training ZIP.")
                    }
                    if let saveError {
                        Text(saveError)
                            .foregroundStyle(Color.fwbRed)
                            .accessibilityIdentifier("spotter.filters.saveError")
                    }
                    SwiftUI.Section {
                        Toggle("Profiles with a photo only", isOn: $filters.photosOnly)
                            .accessibilityIdentifier("spotter.filters.photosOnly")
                        Picker("Partner gender", selection: partnerGenderSelection) {
                            ForEach(PartnerGender.allCases) { gender in Text(gender.title).tag(gender) }
                        }
                        .accessibilityIdentifier("spotter.discover.gender")
                    }
                    SwiftUI.Section {
                        TextField("Gym name", text: $filters.gym)
                            .textInputAutocapitalization(.words)
                            .accessibilityIdentifier("spotter.filters.gym")
                    } footer: {
                        if gymNameIsValid {
                            Text("Matches gym names members chose to share.")
                        } else {
                            Text("Use \(SpotterStore.gymNameLimit) characters or fewer.")
                                .foregroundStyle(Color.fwbRed)
                        }
                    }
                    SwiftUI.Section {
                        DisclosureGroup(selectionTitle("Goals", count: filters.goals.count)) {
                            ForEach(SpotterView.discoveryGoals, id: \.self) { goal in
                                Toggle(goal, isOn: selected(goal, in: $filters.goals))
                            }
                        }
                        .accessibilityIdentifier("spotter.filters.goals")
                        DisclosureGroup(selectionTitle("Days available", count: filters.days.count)) {
                            ForEach(SpotterAvailabilityDay.allCases) { day in
                                Toggle(day.title, isOn: selected(day, in: $filters.days))
                            }
                        }
                        .accessibilityIdentifier("spotter.filters.days")
                        DisclosureGroup(selectionTitle("Times available", count: filters.periods.count)) {
                            ForEach(SpotterAvailabilityPeriod.allCases) { period in
                                Toggle(period.title, isOn: selected(period, in: $filters.periods))
                            }
                        }
                        .accessibilityIdentifier("spotter.filters.times")
                    }
                    if filters != SpotterDiscoveryFilters() {
                        SwiftUI.Section {
                            Button("Reset filters") { filters = SpotterDiscoveryFilters() }
                                .accessibilityIdentifier("spotter.filters.reset")
                        }
                    }
                    SwiftUI.Section {
                        Toggle("Show demo profiles", isOn: $showsDemos)
                            .accessibilityIdentifier("spotter.filters.showDemos")
                        if hasHiddenDemos {
                            Button(restoresHiddenDemos ? "Demo profiles will be restored" : "Restore hidden demo profiles") {
                                restoresHiddenDemos = true
                                showsDemos = true
                            }
                            .disabled(restoresHiddenDemos)
                            .accessibilityIdentifier("spotter.filters.restoreDemos")
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .disabled(isApplying)
                .background(Color.fwbCanvas.ignoresSafeArea())
                .tint(Color.fwbFocus)
                .navigationTitle("Filters")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }.disabled(isApplying)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(isApplying ? "Applying…" : "Apply") {
                            filters.gym = trimmedGymName
                            isApplying = true
                            saveError = nil
                            Task {
                                saveError = await onApply(filters, searchRadius, showsDemos, restoresHiddenDemos)
                                isApplying = false
                                if saveError == nil { dismiss() }
                            }
                        }
                        .disabled(!gymNameIsValid || isApplying)
                        .accessibilityIdentifier("spotter.filters.apply")
                    }
                }
            }
            .interactiveDismissDisabled(isApplying)
        }

        private var partnerGenderSelection: Binding<PartnerGender> {
            Binding(get: { filters.gender.flatMap(PartnerGender.init(rawValue:)) ?? .everyone },
                    set: { filters.gender = $0.filter })
        }

        private var trimmedGymName: String { filters.gym.trimmingCharacters(in: .whitespacesAndNewlines) }
        private var gymNameIsValid: Bool { trimmedGymName.unicodeScalars.count <= SpotterStore.gymNameLimit }

        private func selectionTitle(_ title: String, count: Int) -> String {
            count == 0 ? title : "\(title) (\(count))"
        }

        private func selected<Value: Equatable>(_ value: Value, in selection: Binding<[Value]>) -> Binding<Bool> {
            Binding(get: { selection.wrappedValue.contains(value) }, set: { isSelected in
                if isSelected {
                    if !selection.wrappedValue.contains(value) { selection.wrappedValue.append(value) }
                } else {
                    selection.wrappedValue.removeAll { $0 == value }
                }
            })
        }
    }

    enum WaiverPresentation: String, Identifiable {
        case review

        var id: Self { self }
    }

    enum Stage: Hashable {
        case welcome, age(groupsOnly: Bool), setup(Step), activated, browse
        case clubSetup(outsideMatchingArea: Bool), clubsOnly

        var isEnrolling: Bool {
            switch self {
            case .age, .setup, .activated, .clubSetup: true
            case .welcome, .browse, .clubsOnly: false
            }
        }
    }

    enum Section: String, CaseIterable, Identifiable {
        case discover = "Discover", groups = "Groups", matches = "Matches", profile = "Profile"

        var symbol: String {
            switch self {
            case .discover: "safari"
            case .groups: "person.2"
            case .matches: "link"
            case .profile: "person.crop.circle"
            }
        }
        var id: Self { self }
    }

    enum DiscoveryPosition: Equatable {
        case nearest
        case member(UUID)
        case after(UUID?)
    }

    struct DiscoveryScope: Equatable {
        let filters: SpotterDiscoveryFilters
        let zip: String?
        let area: String?
        let radius: Int?
    }

    enum ProfileDestination: Hashable {
        case own(firstActivation: Bool)
        case member(SpotterMember)

        static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.own(let left), .own(let right)): left == right
            case (.member(let left), .member(let right)): left.id == right.id
            default: false
            }
        }

        func hash(into hasher: inout Hasher) {
            switch self {
            case .own(let firstActivation):
                hasher.combine(0)
                hasher.combine(firstActivation)
            case .member(let member):
                hasher.combine(1)
                hasher.combine(member.id)
            }
        }
    }

    struct ReadMarker: Equatable {
        let connectionID: UUID
        let messageID: UUID
    }

    struct DeviceDiscoveryPreferences: Codable {
        var gender = PartnerGender.everyone
        var hiddenMembers: Set<UUID> = []
        var filters: SpotterDiscoveryFilters?
        var hiddenDemoProfileIDs: Set<Int>?
        var hidesDemoProfiles: Bool?

        var demosAreHidden: Bool { hidesDemoProfiles == true }
    }

    enum PartnerGender: String, CaseIterable, Codable, Identifiable {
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

    enum ModerationSurface {
        case spotter, profile, conversation, conversationProfile
    }

    struct LiveUpdateScope: Equatable {
        let isConversation: Bool
        let chatID: UUID?
    }

    struct ContentLoad: Equatable {
        let active: Bool
        let section: Section
        let filters: SpotterDiscoveryFilters
        let trainingZIP: String?
        let requestsRoute: UUID?
    }

    enum Step: Int, CaseIterable {
        case location, goals, preferences, availability, level, gym, frequency, profile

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


private struct SpotterGroupCityPicker: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: SpotterStore
    @State private var query = ""
    @State private var cities: [SpotterGroupCity] = []
    @State private var isLoading = false
    @State private var searchFailed = false
    @State private var retry = 0

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var searchTaskID: String { "\(retry):\(trimmedQuery)" }

    var body: some View {
        NavigationStack {
            List {
                if trimmedQuery.isEmpty, let city = store.defaultGroupCity {
                    Section("Suggested city") { cityRow(city) }
                }
                Section(trimmedQuery.isEmpty ? "Browse cities" : "Search results") {
                    if trimmedQuery.count == 1 {
                        Text("Enter at least two characters.").foregroundStyle(.secondary)
                    } else if isLoading {
                        ProgressView("Searching cities…")
                    } else if searchFailed {
                        Button("Try again") { retry += 1 }
                    } else if visibleCities.isEmpty {
                        Text(trimmedQuery.isEmpty ? "Search for a city to get started." : "No cities found.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(visibleCities) { cityRow($0) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fwbCanvas.ignoresSafeArea())
            .navigationTitle("Groups city")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "City or state")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", role: .cancel) { dismiss() }
                }
            }
            .task(id: searchTaskID) { await search(trimmedQuery) }
        }
    }

    private var visibleCities: [SpotterGroupCity] {
        guard trimmedQuery.isEmpty else { return cities }
        return cities.filter { $0 != store.defaultGroupCity }
    }

    private func cityRow(_ city: SpotterGroupCity) -> some View {
        Button {
            dismiss()
            Task { await store.selectGroupCity(city) }
        } label: {
            HStack {
                Text(city.displayName).foregroundStyle(.primary)
                Spacer()
                if city == store.selectedGroupCity {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.fwbFocus)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(city == store.selectedGroupCity ? .isSelected : [])
        .accessibilityIdentifier("spotter.groups.city.\(city.id)")
    }

    @MainActor
    private func search(_ text: String) async {
        cities = []
        searchFailed = false
        guard text.count != 1 else {
            isLoading = false
            return
        }
        isLoading = true
        defer { if !Task.isCancelled, text == trimmedQuery { isLoading = false } }
        do {
            if !text.isEmpty { try await Task.sleep(for: .milliseconds(275)) }
            let results = try await store.searchGroupCities(text)
            guard !Task.isCancelled, text == trimmedQuery else { return }
            cities = results
        } catch {
            guard !Task.isCancelled, text == trimmedQuery else { return }
            searchFailed = true
        }
    }
}
