import SwiftUI

enum SpotterReview {
    static var isEnabled: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--spotter-review")
        #else
        false
        #endif
    }
}

struct SpotterReviewDockHiddenKey: PreferenceKey {
    static var defaultValue: Bool { false }

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

struct SpotterReviewView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var stage: Stage = .welcome
    @State private var birthDate = Self.sampleBirthDate
    @State private var showsAgeError = false
    @State private var draft = ProfileDraft()
    @State private var showsWaiver = false
    @State private var agreesToWaiver = false
    @State private var selection: Section = .discover
    @State private var memberIndex = 0
    @State private var partnerGender = PartnerGender.all
    @State private var sentRequests: Set<String> = []
    @State private var invitation: Invitation = .pending
    @State private var messages: [String] = []
    @State private var message = ""

    private static var sampleBirthDate: Date {
        Calendar.current.date(byAdding: .year, value: -19, to: .now) ?? .distantPast
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch stage {
                case .welcome: welcome
                case .age: ageGate
                case .setup(let step): setup(step)
                case .activated: activation
                case .browse: browse
                }
            }
            .frame(maxWidth: 520)
            .padding(FWBLayout.pagePadding)
            .frame(maxWidth: .infinity, alignment: .center)
            .id(stage)
            .transition(reduceMotion ? .identity : .offset(x: 8).combined(with: .opacity))
        }
        .observesClientTabDockScroll(isEnabled: stage == .browse)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.fwbCanvas.ignoresSafeArea())
        .navigationTitle("Spotter")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
        .tint(Color.fwbFocus)
        .preference(key: SpotterReviewDockHiddenKey.self, value: stage.isEnrolling)
        .sheet(isPresented: $showsWaiver) {
            waiver
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Find a workout partner", icon: "person.2.fill")
            Text("Find someone who shares your training goals, schedule, and gym preferences.")
            reviewNote("This preview uses sample profiles. Your entries stay in this session.")
            Button("Get started") { open(.age) }
                .buttonStyle(FWBPrimaryButtonStyle())
                .accessibilityIdentifier("spotter.beginSetup")
        }
    }

    private var ageGate: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Confirm your age", icon: "person.crop.circle.badge.checkmark")
            Text("Spotter is for adults 18 and older. Use the sample birth date in this preview.")
            DatePicker("Date of birth", selection: $birthDate, in: ...Date.now, displayedComponents: .date)
                .padding(12)
                .background(Color.fwbSurfaceRaised, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
                .accessibilityIdentifier("spotter.age.birthDate")
                .onChange(of: birthDate) { _, _ in showsAgeError = false }
            if showsAgeError {
                Text("You must be 18 or older to continue.")
                    .foregroundStyle(Color.fwbRed)
            }
            Button("Continue") {
                let calendar = Calendar.current
                let today = calendar.startOfDay(for: .now)
                guard let cutoff = calendar.date(byAdding: .year, value: -18, to: today),
                      calendar.startOfDay(for: birthDate) <= cutoff else {
                    showsAgeError = true
                    return
                }
                birthDate = Self.sampleBirthDate
                open(.setup(.goals))
            }
            .buttonStyle(FWBPrimaryButtonStyle())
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
                }
                .accessibilityHidden(true)
            }

            heading(step.title, icon: step.icon)
                .accessibilityIdentifier("spotter.setup.title")

            setupFields(step)

            Button(step == .profile ? "Review draft waiver" : "Continue") {
                if let next = Step(rawValue: step.rawValue + 1) {
                    open(.setup(next))
                } else {
                    agreesToWaiver = false
                    showsWaiver = true
                }
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(!draft.isComplete(step))
            .accessibilityIdentifier("spotter.setup.continue")

            backButton {
                if let previous = Step(rawValue: step.rawValue - 1) {
                    open(.setup(previous))
                } else {
                    open(.age)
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
                TextField("Sample gym name (optional)", text: $draft.gymName)
                    .textFieldStyle(.roundedBorder)
                Toggle("Open to a different gym", isOn: $draft.otherGym)
            }
        case .location:
            TextField("Training ZIP code", text: $draft.zip)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("spotter.setup.zip")
            Picker("Search coverage", selection: $draft.searchArea) {
                ForEach(SearchArea.allCases) { area in Text(area.rawValue).tag(area) }
            }
            .pickerStyle(.segmented)
            if draft.searchArea == .radius {
                Picker("Search radius", selection: $draft.radius) {
                    ForEach([5, 10, 25, 50], id: \.self) { miles in
                        Text("\(miles) miles").tag(miles)
                    }
                }
            }
        case .frequency:
            singleChoice(["1 session", "2 sessions", "3 sessions", "4 or more sessions"], selection: $draft.frequency)
        case .profile:
            reviewNote("Use a sample name and photo for this review.")
            TextField("Display name", text: $draft.name)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("spotter.setup.name")
            TextField("About you (optional)", text: $draft.about, axis: .vertical)
                .lineLimit(2...3)
                .textFieldStyle(.roundedBorder)
            Toggle("Use a sample profile photo", isOn: $draft.showAvatar)
        }
    }

    private var waiver: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    heading("Spotter liability waiver", icon: "doc.text")
                    reviewNote("Draft for review. Agreement is demonstrated only in this preview.")
                    Text("Working out and meeting other members involve risks, including injury. You choose whether to meet, where to train, and which activities are appropriate for you.")
                    Text("The draft asks members to accept those risks and, where the law permits, release GRUNTR from claims arising from voluntary workouts or meetups arranged through Spotter.")
                    Toggle("I have read and agree to the draft waiver", isOn: $agreesToWaiver)
                        .accessibilityIdentifier("spotter.waiver.agree")

                    Button("Agree and activate") {
                        showsWaiver = false
                        open(.activated)
                    }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .disabled(!agreesToWaiver)
                    .accessibilityIdentifier("spotter.waiver.activate")
                }
                .padding(FWBLayout.pagePadding)
            }
            .background(Color.fwbCanvas.ignoresSafeArea())
            .navigationTitle("Draft waiver")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showsWaiver = false }
                }
            }
        }
    }

    private var activation: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: draft.showAvatar ? "person.crop.circle.badge.checkmark" : "checkmark.circle.fill")
                .font(.system(size: 66, weight: .medium))
                .foregroundStyle(Color.fwbBrandPrimary)
                .accessibilityHidden(true)
                .transition(.scale(scale: 0.94).combined(with: .opacity))
            heading("Your sample profile is ready", icon: "checkmark")
            Text(draft.name.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(FWBFont.headline)
            reviewNote("Browse the sample profiles to try Spotter.")
            Button("Browse profiles") { open(.browse) }
                .buttonStyle(FWBPrimaryButtonStyle())
                .accessibilityIdentifier("spotter.activation.browse")
        }
    }

    private var browse: some View {
        VStack(alignment: .leading, spacing: 16) {
            reviewNote("Sample profiles, requests, and messages for review.")
            tabBar

            switch selection {
            case .discover: discover
            case .requests: requests
            case .chats: chats
            }
        }
    }

    private var tabBar: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))

        return layout {
            ForEach(Section.allCases) { section in
                Button {
                    selection = section
                } label: {
                    Text(section.rawValue)
                        .font(FWBFont.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(selection == section ? Color.fwbBrandPrimaryInk : Color.fwbWarmWhite)
                        .background(selection == section ? Color.fwbBrandPrimary : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == section ? .isSelected : [])
                .accessibilityIdentifier("spotter.tab.\(section.rawValue.lowercased())")
            }
        }
        .padding(4)
        .background(Color.fwbSurfaceRaised, in: RoundedRectangle(cornerRadius: 16))
    }

    private var visibleMembers: [SampleMember] {
        SampleMember.people.filter { member in
            let matchesGender = partnerGender == .all || member.gender == partnerGender
            let matchesArea = draft.searchArea == .zip
                ? member.zip == draft.zip : draft.zip == "94105" && member.distance <= draft.radius
            return matchesGender && matchesArea
        }
    }

    private var discover: some View {
        let members = visibleMembers
        return VStack(alignment: .leading, spacing: 12) {
            Picker("Search coverage", selection: $draft.searchArea) {
                ForEach(SearchArea.allCases) { area in Text(area.rawValue).tag(area) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("spotter.discover.coverage")

            Picker("Partner gender", selection: $partnerGender) {
                ForEach(PartnerGender.allCases, id: \.self) { gender in Text(gender.rawValue).tag(gender) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("spotter.discover.gender")

            if members.isEmpty {
                reviewNote("No sample profiles match these filters. Try a different search area or choose Everyone.")
            } else {
                let member = members[min(memberIndex, members.count - 1)]
                let requestSent = sentRequests.contains(member.name)
                memberCard(member)
                    .contentShape(Rectangle())
                    .simultaneousGesture(DragGesture(minimumDistance: 34).onEnded { gesture in
                        guard abs(gesture.translation.width) > abs(gesture.translation.height) else { return }
                        browseProfile(gesture.translation.width < 0 ? 1 : -1, count: members.count)
                    })
                Button(requestSent ? "Request sent in preview" : "Connect") {
                    sentRequests.insert(member.name)
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(requestSent)
                .accessibilityIdentifier("spotter.discover.connect")

                if members.count > 1 {
                    Button("Next profile") { browseProfile(1, count: members.count) }
                        .buttonStyle(FWBSecondaryButtonStyle())
                        .accessibilityIdentifier("spotter.discover.next")
                }
            }
        }
        .onChange(of: draft.searchArea) { _, _ in memberIndex = 0 }
        .onChange(of: partnerGender) { _, _ in memberIndex = 0 }
    }

    private func browseProfile(_ step: Int, count: Int) {
        memberIndex = (memberIndex + step + count) % count
    }

    private var requests: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("Incoming", icon: "tray")
            if invitation == .pending {
                memberCard(.invited)
                Button("Accept sample request") { invitation = .accepted }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .accessibilityIdentifier("spotter.requests.accept")
                Button("Decline") { invitation = .declined }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    .accessibilityIdentifier("spotter.requests.decline")
            } else {
                reviewNote("No pending sample requests.")
            }

            FWBRule()
            heading("Sent", icon: "paperplane")
            if sentRequests.isEmpty {
                reviewNote("Use Connect on a sample profile to see a request here.")
            }
            ForEach(sentRequests.sorted(), id: \.self) { name in
                Label(name, systemImage: "clock")
                    .foregroundStyle(Color.fwbWarmWhite)
            }
        }
    }

    @ViewBuilder
    private var chats: some View {
        if invitation == .accepted {
            VStack(alignment: .leading, spacing: 12) {
                heading(SampleMember.invited.name, icon: "bubble.left.and.bubble.right")
                reviewNote("Try a message with this sample connection.")
                ForEach(messages.indices, id: \.self) { index in
                    Text(messages[index])
                        .padding(12)
                        .background(Color.fwbSurfaceRaised, in: RoundedRectangle(cornerRadius: 12))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                TextField("Sample message", text: $message)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("spotter.chats.message")
                Button("Send in preview") {
                    messages.append(message.trimmingCharacters(in: .whitespacesAndNewlines))
                    message = ""
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("spotter.chats.send")
            }
        } else {
            reviewNote("Accept the sample request to try a chat.")
        }
    }

    private func memberCard(_ member: SampleMember) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(member.name, systemImage: "person.crop.circle.fill")
                .font(FWBFont.title3.weight(.bold))
            Text(member.summary)
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbBrandPrimary)
            Text(member.about)
                .foregroundStyle(Color.fwbWarmWhite)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.fwbSurfaceRaised, in: RoundedRectangle(cornerRadius: FWBLayout.cardRadius))
        .accessibilityElement(children: .combine)
    }

    private func heading(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(FWBFont.title3.weight(.bold))
            .foregroundStyle(Color.fwbHeading)
            .accessibilityAddTraits(.isHeader)
    }

    private func reviewNote(_ copy: String) -> some View {
        Text(copy)
            .font(FWBFont.subheadline)
            .foregroundStyle(Color.fwbMuted)
    }

    private func multiChoice(_ options: [String], selection: Binding<Set<String>>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            reviewNote("Choose all that apply.")
            choices(options, isSelected: { selection.wrappedValue.contains($0) }) { option in
                if selection.wrappedValue.remove(option) == nil {
                    selection.wrappedValue.insert(option)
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

    private func open(_ nextStage: Stage) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            stage = nextStage
        }
    }
}

private extension SpotterReviewView {
    enum Stage: Hashable {
        case welcome, age, setup(Step), activated, browse

        var isEnrolling: Bool {
            switch self {
            case .age, .setup, .activated: true
            case .welcome, .browse: false
            }
        }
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

    enum SearchArea: String, CaseIterable, Identifiable {
        case zip = "Same ZIP", radius = "Radius"
        var id: Self { self }
    }

    enum Section: String, CaseIterable, Identifiable {
        case discover = "Discover", requests = "Requests", chats = "Chats"
        var id: Self { self }
    }

    enum Invitation {
        case pending, accepted, declined
    }

    struct ProfileDraft {
        var goals: Set<String> = []
        var preferences: Set<String> = []
        var availability: Set<String> = []
        var level = ""
        var gym = ""
        var gymName = ""
        var otherGym = false
        var zip = "94105"
        var searchArea: SearchArea = .zip
        var radius = 5
        var frequency = ""
        var name = "Review Member"
        var about = ""
        var showAvatar = false

        func isComplete(_ step: Step) -> Bool {
            switch step {
            case .goals: !goals.isEmpty
            case .preferences: !preferences.isEmpty
            case .availability: !availability.isEmpty
            case .level: !level.isEmpty
            case .gym: !gym.isEmpty
            case .location: zip.utf8.count == 5 && zip.utf8.allSatisfy { (48...57).contains($0) }
            case .frequency: !frequency.isEmpty
            case .profile: !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
    }

    enum PartnerGender: String, CaseIterable {
        case all = "Everyone"
        case women = "Women"
        case men = "Men"
        case nonbinary = "Nonbinary"
    }

    struct SampleMember {
        let name: String
        let summary: String
        let about: String
        var gender: PartnerGender = .all
        var zip = "94105"
        var distance = 1

        static let people = [
            SampleMember(name: "Alex M.", summary: "Strength · Tue & Thu evenings",
                         about: "Looking for a regular lifting partner to stay accountable.", gender: .men),
            SampleMember(name: "Dani R.", summary: "Strength · Thursday evenings",
                         about: "I’m building a consistent strength routine and like training with a partner.", gender: .women),
            SampleMember(name: "Sam T.", summary: "Circuit training · Saturday mornings",
                         about: "Looking for someone to keep each other motivated through morning sessions.",
                         gender: .nonbinary, zip: "94107", distance: 3)
        ]

        static let invited = SampleMember(name: "Casey L.", summary: "Strength · Tuesday evenings",
                                          about: "Looking for a Tuesday lifting partner.")
    }
}
