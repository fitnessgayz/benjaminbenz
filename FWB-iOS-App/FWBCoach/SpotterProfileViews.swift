import PhotosUI
import SwiftUI
import UIKit

struct SpotterProfileEditor: View {
    @ObservedObject var store: SpotterStore
    let onDone: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var details: SpotterProfileDetails?
    @State private var latestStats: SpotterSharedStats?
    @State private var isSaving = false
    @State private var busySlot: Int?
    @State private var error: String?
    @State private var loadID = UUID()

    private var isBusy: Bool { isSaving || busySlot != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if let details {
                    heading(details)
                    photoEditor(details)
                    SpotterTrainingDetailsFields(details: profileFields)
                    SpotterAvailabilityFields(schedule: profileFields.availabilitySchedule)
                    SpotterGymsFields(names: profileFields.gymNames, share: profileFields.shareGyms)
                    statsEditor(details)
                    errorLabel
                    Button("Save profile", action: save)
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .disabled(isBusy || !details.isValidTrainingDetails
                            || !details.isValidAvailability || !details.isValidGyms)
                } else if let error {
                    Text(error).foregroundStyle(Color.fwbMuted)
                    Button("Try again") { loadID = UUID() }
                        .buttonStyle(FWBPrimaryButtonStyle(expands: false))
                } else {
                    ProgressView("Loading Spotter profile")
                }
            }
            .frame(maxWidth: 630, alignment: .leading)
            .padding(FWBLayout.pagePadding)
            .frame(maxWidth: .infinity)
        }
        .background(Color.fwbCanvas.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("My Spotter Profile")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(isBusy)
        .task(id: loadID) { await load() }
        .task { latestStats = await store.loadShareableStats() }
    }

    private var profileFields: Binding<SpotterProfileDetails> {
        Binding(get: { details ?? SpotterProfileDetails() }, set: { details = $0 })
    }

    private func heading(_ details: SpotterProfileDetails) -> some View {
        HStack(spacing: 16) {
            SpotterPhotoImage(store: store, path: details.photos.first { $0.slot == 0 }?.path,
                              name: store.profile?.name ?? "", aspectRatio: 1)
                .frame(width: 68, height: 68).clipShape(.circle)
            VStack(alignment: .leading, spacing: 5) {
                Text(store.profile?.name ?? "My profile")
                    .font(FWBFont.title2.bold())
                Text("These details belong to your Spotter profile.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
            }
        }
    }

    private func photoEditor(_ details: SpotterProfileDetails) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Photos").font(FWBFont.headline.bold())
            SpotterPrimaryPhotoStatus(status: details.photos.first { $0.slot == 0 }?.status)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 145 : 112), spacing: 6)], spacing: 8) {
                ForEach(0..<4) { slot in
                    let photo = details.photos.first { $0.slot == slot }
                    SpotterPhotoSlot(
                        store: store, slot: slot, photo: photo, busy: busySlot == slot,
                        disabled: isBusy, select: { item in upload(item, slot: slot, oldPhoto: photo) },
                        remove: { if let photo { remove(photo) } }
                    )
                }
            }
            .padding(4)
            .background(.black, in: RoundedRectangle(cornerRadius: 12))
            Text("Only accepted connections can see your additional photos after approval.")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
        }
    }

    private func statsEditor(_ details: SpotterProfileDetails) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Share training stats").font(FWBFont.headline.bold())
            Text("Choose which stats to share with accepted connections. Saving your profile shares the values shown here.")
                .font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
            ForEach(SpotterMetric.allCases, id: \.self) { metric in
                let current = latestStats?[keyPath: metric.keyPath]
                let shared = details.sharedStats[keyPath: metric.keyPath]
                Toggle(isOn: Binding(
                    get: { self.details?.sharedStats[keyPath: metric.keyPath] != nil },
                    set: { on in self.details?.sharedStats[keyPath: metric.keyPath] = on ? (current ?? shared) : nil }
                )) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(metric.title)
                        Text((current ?? shared)?.formatted() ?? "Unavailable")
                            .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                    }
                }
                .tint(Color.fwbBrandPrimary)
                .disabled(current == nil && shared == nil)
            }
        }
    }

    @ViewBuilder private var errorLabel: some View {
        if let error {
            Label(error, systemImage: "exclamationmark.circle")
                .font(FWBFont.subheadline).foregroundStyle(Color.fwbRed)
        }
    }

    private func load() async {
        error = nil
        do { details = try await store.profileDetails() }
        catch is CancellationError { }
        catch { self.error = "Spotter could not load your profile. Try again." }
    }

    private func save() {
        guard var updates = details, !isBusy else { return }
        isSaving = true
        error = nil
        for metric in SpotterMetric.allCases where updates.sharedStats[keyPath: metric.keyPath] != nil {
            if let latest = latestStats?[keyPath: metric.keyPath] {
                updates.sharedStats[keyPath: metric.keyPath] = latest
            }
        }
        Task {
            defer { isSaving = false }
            do {
                details = try await store.saveProfileDetails(updates)
                onDone()
            } catch is CancellationError { }
            catch { self.error = "Your profile could not be saved. Check the fields and try again." }
        }
    }

    private func upload(_ item: PhotosPickerItem, slot: Int, oldPhoto: SpotterPhoto?) {
        guard !isBusy else { return }
        busySlot = slot
        error = nil
        Task {
            defer { busySlot = nil }
            do {
                guard let bytes = try await item.loadTransferable(type: Data.self) else {
                    throw ProfilePhotoProcessor.ProcessingError.invalidImage
                }
                let jpeg = try await Task.detached(priority: .userInitiated) {
                    try ProfilePhotoProcessor.jpegData(from: bytes, cropToAvatar: slot == 0)
                }.value
                try await store.uploadProfilePhoto(jpeg, slot: slot, replacing: oldPhoto?.path)
                details?.photos = try await store.profileDetails().photos
            } catch is CancellationError { }
            catch let problem as ProfilePhotoProcessor.ProcessingError { error = problem.errorDescription }
            catch { self.error = "The photo could not be uploaded. Try again." }
        }
    }

    private func remove(_ photo: SpotterPhoto) {
        guard !isBusy else { return }
        busySlot = photo.slot
        error = nil
        Task {
            defer { busySlot = nil }
            do {
                try await store.removeProfilePhoto(photo)
                details?.photos = try await store.profileDetails().photos
            } catch is CancellationError { }
            catch { self.error = "The photo could not be removed. Try again." }
        }
    }
}

struct SpotterTrainingDetailsFields: View {
    @Binding var details: SpotterProfileDetails

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Training details").font(FWBFont.headline.bold())
            height
            weight
            SpotterBodyTypeField(value: details.bodyType, selection: $details.bodyType)
            TextField("Current workout program (optional)", text: $details.currentProgram)
                .textFieldStyle(.roundedBorder)
            TextField("Current supplements (optional)", text: $details.supplements, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...3)
            Toggle("Share height and weight with accepted connections", isOn: Binding(
                get: { details.shareMeasurements == true },
                set: { details.shareMeasurements = $0 }
            ))
            .font(FWBFont.subheadline)
            .tint(Color.fwbBrandPrimary)
            .disabled(details.heightInches == nil && details.weightPounds == nil)
            if !details.isValidTrainingDetails {
                Text("Use a height between 3 ft and 8 ft, a weight between 40 and 900 lb, and keep training details brief.")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
            }
        }
    }

    private var height: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Height (optional)")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
            HStack(spacing: 12) {
                Picker("Feet", selection: heightFeet) {
                    Text("Not set").tag(nil as Int?)
                    ForEach(3...8, id: \.self) { feet in
                        Text("\(feet) ft").tag(Optional(feet))
                    }
                }
                .accessibilityIdentifier("spotter.profile.height")
                Picker("Inches", selection: heightRemainder) {
                    ForEach(0...(heightFeet.wrappedValue == 8 ? 0 : 11), id: \.self) { inches in
                        Text("\(inches) in").tag(inches)
                    }
                }
                .disabled(details.heightInches == nil || heightFeet.wrappedValue == 8)
                .accessibilityIdentifier("spotter.profile.height.inches")
            }
            .pickerStyle(.menu)
        }
    }

    private var heightFeet: Binding<Int?> {
        Binding(
            get: { details.heightInches.map { $0 / 12 } },
            set: { feet in
                details.heightInches = feet.map { $0 * 12 + ($0 == 8 ? 0 : heightRemainder.wrappedValue) }
            }
        )
    }

    private var heightRemainder: Binding<Int> {
        Binding(
            get: { (details.heightInches ?? 0) % 12 },
            set: { inches in
                if let feet = heightFeet.wrappedValue {
                    details.heightInches = feet * 12 + inches
                }
            }
        )
    }

    private var weight: some View {
        TextField("Weight (lb)", value: $details.weightPounds, format: .number.precision(.fractionLength(0...1)))
            .keyboardType(.decimalPad)
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("spotter.profile.weight")
    }
}

private enum SpotterBodyTypeChoice: String, CaseIterable {
    case ectomorph, mesomorph, endomorph, mixed
    case undisclosed = ""

    var title: String {
        self == .undisclosed ? "Prefer not to say" : rawValue.capitalized
    }

    var explanation: String {
        switch self {
        case .ectomorph: "A more slender build, with a narrower frame."
        case .mesomorph: "A more muscular build, with a sturdier frame."
        case .endomorph: "A fuller, rounder build."
        case .mixed: "A combination of traits from more than one body type."
        case .undisclosed: "Leave body type off your Spotter profile."
        }
    }

    var accessibilityID: String { self == .undisclosed ? "undisclosed" : rawValue }
}

private struct SpotterBodyTypeField: View {
    let value: String
    var selection: Binding<String>? = nil

    @State private var showsGuide = false

    private var choice: SpotterBodyTypeChoice {
        SpotterBodyTypeChoice(rawValue: value.lowercased()) ?? .undisclosed
    }

    var body: some View {
        Button {
            showsGuide = true
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        fieldTitle
                        fieldValue
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    guideIcon
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        fieldTitle
                        Spacer(minLength: 0)
                        guideIcon
                    }
                    fieldValue
                }
            }
            .padding(.horizontal, selection == nil ? 0 : 12)
            .padding(.vertical, selection == nil ? 0 : 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
            .background(selection == nil ? Color.clear : Color.fwbSurfaceRaised, in: .rect(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Body type")
        .accessibilityValue(choice.title)
        .accessibilityHint(selection == nil ? "Opens explanations" : "Opens explanations and choices")
        .accessibilityIdentifier("spotter.profile.bodyType")
        .sheet(isPresented: $showsGuide) {
            SpotterBodyTypeGuide(choice: choice, selection: selection)
        }
    }

    private var fieldTitle: some View {
        Text("Body type").font(FWBFont.caption).foregroundStyle(Color.fwbMuted)
    }

    private var fieldValue: some View {
        Text(choice.title)
            .font(FWBFont.subheadline.weight(.semibold))
            .fixedSize(horizontal: choice != .undisclosed, vertical: true)
    }

    private var guideIcon: some View {
        Image(systemName: "info.circle")
            .foregroundStyle(Color.fwbHeading)
            .accessibilityHidden(true)
    }
}

private struct SpotterBodyTypeGuide: View {
    let choice: SpotterBodyTypeChoice
    let selection: Binding<String>?

    @Environment(\.dismiss) private var dismiss

    private var options: [SpotterBodyTypeChoice] {
        selection == nil ? [.ectomorph, .mesomorph, .endomorph, .mixed] : SpotterBodyTypeChoice.allCases
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Body type is an optional way to describe your build. Many people have a mix of these traits.")
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbMuted)
                        .padding(.bottom, 4)
                    ForEach(options, id: \.self) { option in
                        if let selection {
                            Button {
                                selection.wrappedValue = option.rawValue
                                dismiss()
                            } label: {
                                row(for: option)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(option == choice ? .isSelected : [])
                            .accessibilityIdentifier("spotter.bodyType.option.\(option.accessibilityID)")
                        } else {
                            row(for: option)
                                .accessibilityElement(children: .combine)
                        }
                    }
                }
                .frame(maxWidth: 520, alignment: .leading)
                .padding(FWBLayout.pagePadding)
                .frame(maxWidth: .infinity)
            }
            .background(Color.fwbCanvas.ignoresSafeArea())
            .navigationTitle("Body type guide")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func row(for option: SpotterBodyTypeChoice) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(option.title).font(FWBFont.headline.weight(.semibold))
                Text(option.explanation)
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if option == choice {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.fwbBrandPrimary)
                    .accessibilityHidden(true)
            }
        }
        .padding(13)
        .background(Color.fwbSurfaceRaised, in: .rect(cornerRadius: 12))
        .contentShape(Rectangle())
    }
}

private enum SpotterMetric: CaseIterable {
    case workouts, sets, streak

    var keyPath: WritableKeyPath<SpotterSharedStats, Int?> {
        switch self {
        case .workouts: \.workouts
        case .sets: \.workingSets
        case .streak: \.streakWeeks
        }
    }

    var title: String {
        switch self {
        case .workouts: "Strength workouts · last 30 days"
        case .sets: "Working sets · last 30 days"
        case .streak: "Current training streak · weeks"
        }
    }
}

private struct SpotterPrimaryPhotoStatus: View {
    let status: SpotterPhoto.Status?

    private var message: (title: String, detail: String, icon: String, color: Color) {
        switch status {
        case .pending:
            ("Profile photo in review", "Only you can see it until it’s approved for Discover.",
             "clock", .fwbBrandPrimary)
        case .approved:
            ("Profile photo approved", "Your photo can appear in Discover while your Spotter profile is active.",
             "checkmark.circle", .fwbSuccessText)
        case .rejected:
            ("Profile photo not approved", "Upload a different photo to show in Discover after approval.",
             "exclamationmark.circle", .fwbRed)
        case nil:
            ("No profile photo", "Add a Spotter profile photo to show on your Discover card after approval.",
             "person.crop.circle", .fwbHeading)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(message.title, systemImage: message.icon)
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(message.color)
            Text(message.detail)
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.fwbSurfaceRaised, in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("spotter.profile.photo.visibility")
    }
}

private extension SpotterPhoto {
    var galleryReviewBadge: String? {
        guard slot > 0 else { return nil }
        switch status {
        case .pending: return "In review"
        case .approved: return nil
        case .rejected: return "Not approved"
        }
    }
}

private struct SpotterPhotoSlot: View {
    let store: SpotterStore
    let slot: Int
    let photo: SpotterPhoto?
    let busy: Bool
    let disabled: Bool
    let select: (PhotosPickerItem) -> Void
    let remove: () -> Void

    @State private var selected: PhotosPickerItem?
    @State private var confirmsRemoval = false

    private var title: String { slot == 0 ? "Profile photo" : "Photo \(slot + 1)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PhotosPicker(selection: $selected, matching: .images) {
                SpotterPhotoImage(store: store, path: photo?.path, name: "", aspectRatio: 1)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: photo == nil ? "plus" : "pencil")
                            .font(.subheadline.bold()).padding(8)
                            .background(.black, in: Circle()).foregroundStyle(.white).padding(6)
                    }
                    .overlay { if busy { ProgressView().tint(.white).padding(12).background(.black, in: Circle()) } }
                    .clipShape(.rect(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .accessibilityLabel(photo == nil ? "Add \(title.lowercased())" : "Replace \(title.lowercased())")
            .onChange(of: selected) { _, new in
                guard let new else { return }
                selected = nil
                select(new)
            }
            HStack {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white)
                Spacer(minLength: 2)
                if photo != nil {
                    Button(role: .destructive) { confirmsRemoval = true } label: {
                        Image(systemName: "trash").frame(minWidth: 32, minHeight: 32)
                    }
                    .buttonStyle(.plain).foregroundStyle(.white)
                    .disabled(disabled).accessibilityLabel("Remove \(title.lowercased())")
                }
            }
            if let badge = photo?.galleryReviewBadge {
                Text(badge)
                    .font(.caption2).foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(4)
        .confirmationDialog("Remove this Spotter photo?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Remove photo", role: .destructive, action: remove)
        }
    }
}

struct SpotterPortraitTile: View {
    let store: SpotterStore
    let member: SpotterMember

    var body: some View {
        SpotterPhotoImage(store: store, path: member.portraitPath, name: member.name, aspectRatio: 1)
    }
}

struct SpotterClubPortrait: View {
    let store: SpotterStore
    let path: String?
    let name: String
    var size: CGFloat

    var body: some View {
        SpotterPhotoImage(store: store, path: path, name: name, aspectRatio: 1)
            .frame(width: size, height: size)
            .clipShape(Circle())
    }
}

struct SpotterClubMemberCard: View {
    let store: SpotterStore
    let member: SpotterClubMember

    var body: some View {
        VStack(spacing: 14) {
            SpotterClubPortrait(store: store, path: member.portraitPath, name: member.name, size: 120)
            Text(member.name)
                .font(FWBFont.title2.weight(.bold))
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(Color.fwbInk)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
        .background(Color.fwbCanvas.ignoresSafeArea())
    }
}

struct SpotterClubMembersView: View {
    let store: SpotterStore
    let club: SpotterLocalClub
    @Environment(\.dismiss) private var dismiss
    @State private var members: [SpotterClubMember] = []
    @State private var query = ""
    @State private var selection: SpotterClubMember?
    @State private var nextOffset = 0
    @State private var hasMore = false
    @State private var isLoading = true
    @State private var loadError = false
    @State private var requestID = UUID()

    var body: some View {
        NavigationStack {
            List {
                ForEach(members) { member in
                    Button { selection = member } label: {
                        HStack(spacing: 12) {
                            SpotterClubPortrait(store: store, path: member.portraitPath, name: member.name, size: 44)
                            Text(member.name).font(FWBFont.body)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(FWBFont.caption)
                                .foregroundStyle(Color.fwbMuted)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if isLoading {
                    ProgressView("Loading members…")
                } else if loadError {
                    Button("Couldn’t load members. Retry") { Task { await load(query: query, offset: nextOffset) } }
                } else if members.isEmpty {
                    Text(query.isEmpty ? "No members to show." : "No members match your search.")
                        .foregroundStyle(Color.fwbMuted)
                } else if hasMore {
                    Button("Load more members") { Task { await load(query: query, offset: nextOffset) } }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fwbCanvas.ignoresSafeArea())
            .searchable(text: $query, prompt: "Find a member")
            .navigationTitle("Club Members")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
            .navigationDestination(item: $selection) { member in
                SpotterClubMemberCard(store: store, member: member)
                    .navigationTitle("Club Member")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .task(id: query) { await load(query: query, offset: 0) }
        }
    }

    @MainActor
    private func load(query: String, offset: Int) async {
        guard offset == 0 || !isLoading else { return }
        let request = UUID()
        requestID = request
        if offset == 0 {
            nextOffset = 0
            members = []
        }
        isLoading = true
        loadError = false
        defer { if requestID == request { isLoading = false } }

        do {
            if !query.isEmpty && offset == 0 { try await Task.sleep(for: .milliseconds(250)) }
            let page = try await store.clubMembers(club, query: query, offset: offset)
            guard !Task.isCancelled, requestID == request else { return }
            let loadedIDs = Set(members.map(\.id))
            members += page.filter { !loadedIDs.contains($0.id) }
            nextOffset = offset + page.count
            hasMore = page.count == 25
        } catch {
            if !Task.isCancelled, requestID == request { loadError = true }
        }
    }
}

struct SpotterDiscoveryPortrait: View {
    let store: SpotterStore
    let member: SpotterMember
    let nextMember: SpotterMember?

    var body: some View {
        SpotterPhotoImage(store: store, path: member.portraitPath, name: member.name, aspectRatio: nil) {
            try await store.discoveryPortrait(for: member)
        }
        .task(id: nextMember?.portraitPath, priority: .utility) {
            guard let nextMember, nextMember.portraitPath != nil else { return }
            // Let the visible portrait finish using the connection before downloading ahead.
            _ = try? await store.discoveryPortrait(for: member)
            guard !Task.isCancelled else { return }
            _ = try? await store.discoveryPortrait(for: nextMember)
        }
    }
}

private struct SpotterPhotoImage: View {
    let store: SpotterStore
    let path: String?
    let name: String
    let aspectRatio: CGFloat?
    var loadPortrait: (() async throws -> UIImage?)? = nil
    @State private var photo: UIImage?

    var body: some View {
        photoSurface
            .overlay {
                GeometryReader { geometry in
                    if let photo {
                        Image(uiImage: photo).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    } else {
                        ZStack {
                            LinearGradient(colors: [Color.fwbSurfaceRaised, Color.black.opacity(0.32)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                            if name.isEmpty {
                                Image(systemName: "photo").font(.title2)
                            } else {
                                Text(name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased())
                                    .font(.title2.weight(.heavy))
                            }
                        }
                        .foregroundStyle(Color.fwbMuted)
                    }
                }
            }
            .accessibilityHidden(true)
            .task(id: path) {
                photo = nil
                guard let path else { return }
                let loadedPhoto: UIImage?
                if let loadPortrait {
                    loadedPhoto = try? await loadPortrait()
                } else if let data = try? await store.profilePhotoData(path: path), !Task.isCancelled {
                    loadedPhoto = UIImage(data: data)
                } else {
                    loadedPhoto = nil
                }
                guard !Task.isCancelled else { return }
                photo = loadedPhoto
            }
            .onDisappear { photo = nil }
    }

    @ViewBuilder
    private var photoSurface: some View {
        if let aspectRatio {
            Color.fwbSurfaceRaised.aspectRatio(aspectRatio, contentMode: .fit)
        } else {
            Color.fwbSurfaceRaised
        }
    }
}

struct SpotterOwnProfileView: View {
    let store: SpotterStore
    let profile: SpotterProfile
    let reloadID: UUID

    @State private var details: SpotterProfileDetails?
    @State private var loadFailed = false
    @State private var retryID = UUID()
    @State private var selectedPhoto: SpotterPhoto?

    private var displayName: String { profile.name.isEmpty ? "My Spotter profile" : profile.name }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            identity
            if let details { measurements(details) }
            if !profile.preferences.isEmpty {
                SpotterProfileField("Looking for", profile.preferences.joined(separator: " · "))
            }
            if !profile.goals.isEmpty {
                SpotterProfileField("Goals", profile.goals.joined(separator: " · "))
            }
            trainingDetails
            SpotterProfileAvailability(schedule: details?.availabilitySchedule ?? [], fallback: profile.availability)
            if let details {
                SpotterProfileStats(stats: details.sharedStats)
            }
            if loadFailed {
                Text("Spotter couldn’t load your profile details.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
                Button("Try again") { retryID = UUID() }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    .accessibilityIdentifier("spotter.profile.retryDetails")
            } else if details == nil {
                ProgressView("Loading profile details…")
                    .font(FWBFont.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: [reloadID, retryID]) { await loadDetails() }
        .sheet(item: $selectedPhoto) { photo in
            NavigationStack {
                SpotterPhotoImage(store: store, path: photo.path, name: displayName, aspectRatio: 1)
                    .frame(maxWidth: 620)
                    .padding(FWBLayout.pagePadding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.fwbCanvas.ignoresSafeArea())
                    .navigationTitle(photo.slot == 0 ? "Profile photo" : "Photo \(photo.slot + 1)")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Close") { selectedPhoto = nil } }
                    }
            }
        }
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let photo = details?.photos.first(where: { $0.slot == 0 }) {
                photoButton(photo, aspectRatio: 4.0 / 3.0)
                    .accessibilityIdentifier("spotter.profile.photo.primary")
            } else {
                SpotterPhotoImage(store: store, path: nil, name: displayName, aspectRatio: 1)
                    .frame(width: 72, height: 72)
                    .clipShape(.circle)
            }
            if let details {
                SpotterPrimaryPhotoStatus(status: details.photos.first { $0.slot == 0 }?.status)
                gallery(details.photos.filter { $0.slot > 0 }.sorted { $0.slot < $1.slot })
            }
            Text(displayName)
                .font(FWBFont.title2.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("spotter.profile.name")
            if !profile.about.isEmpty {
                Text(profile.about)
                    .font(FWBFont.body)
                    .foregroundStyle(Color.fwbMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func measurements(_ details: SpotterProfileDetails) -> some View {
        if details.heightInches != nil || details.weightPounds != nil || !details.bodyType.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) { measurementFields(details) }
                VStack(alignment: .leading, spacing: 12) { measurementFields(details) }
            }
            .padding(14)
            .background(Color.fwbSurfaceRaised, in: .rect(cornerRadius: 14))
        }
    }

    @ViewBuilder
    private func measurementFields(_ details: SpotterProfileDetails) -> some View {
        if let value = details.heightInches {
            SpotterProfileField("Height", "\(value / 12) ft \(value % 12) in")
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let value = details.weightPounds {
            SpotterProfileField("Weight", "\(value.formatted(.number.precision(.fractionLength(0...1)))) lb")
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if !details.bodyType.isEmpty { SpotterBodyTypeField(value: details.bodyType) }
    }

    @ViewBuilder
    private var trainingDetails: some View {
        let gyms = details?.cleanedGymNames ?? []
        if !gyms.isEmpty {
            SpotterProfileField("Gyms", gyms.joined(separator: " · "))
        } else if !profile.gymName.isEmpty {
            SpotterProfileField("Gym", profile.gymName)
        } else if !profile.gym.isEmpty {
            SpotterProfileField("Gym preference", profile.gym)
        }
        if !profile.level.isEmpty { SpotterProfileField("Training level", profile.level) }
        if !profile.frequency.isEmpty { SpotterProfileField("Training frequency", profile.frequency) }
        if let details {
            if !details.currentProgram.isEmpty { SpotterProfileField("Current program", details.currentProgram) }
            if !details.supplements.isEmpty { SpotterProfileField("Current supplements", details.supplements) }
        }
    }

    @ViewBuilder
    private func gallery(_ photos: [SpotterPhoto]) -> some View {
        if !photos.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Photos").font(FWBFont.headline.bold()).accessibilityAddTraits(.isHeader)
                Text("Only accepted connections can see your approved photos here.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(photos) { photo in photoButton(photo, aspectRatio: 1) }
                }
            }
        }
    }

    private func photoButton(_ photo: SpotterPhoto, aspectRatio: CGFloat) -> some View {
        let badge = photo.galleryReviewBadge
        return Button {
            selectedPhoto = photo
        } label: {
            SpotterPhotoImage(store: store, path: photo.path, name: displayName, aspectRatio: aspectRatio)
                .overlay(alignment: .bottomLeading) {
                    if let badge {
                        Text(badge)
                            .font(FWBFont.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(.black.opacity(0.8), in: Capsule())
                            .padding(8)
                            .accessibilityHidden(true)
                    }
                }
                .clipShape(.rect(cornerRadius: aspectRatio == 1 ? 10 : 18))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(photo.slot == 0 ? "Open profile photo" : "Open photo \(photo.slot + 1)")
        .accessibilityValue(badge ?? "")
    }

    private func loadDetails() async {
        loadFailed = false
        do {
            let fetched = try await store.profileDetails()
            guard !Task.isCancelled else { return }
            details = fetched
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { loadFailed = true }
        }
    }
}

struct SpotterMemberProfileView: View {
    let store: SpotterStore
    let member: SpotterMember
    let onMessage: (() -> Void)?

    @State private var details: SpotterProfileDetails?
    @State private var selectedPhoto: SpotterPhoto?
    @State private var reportingPhoto: SpotterPhoto?
    @State private var photoNotice: String?

    var body: some View {
        ScrollView {
            profileContent
                .frame(maxWidth: 520, alignment: .leading)
                .padding(FWBLayout.pagePadding)
                .frame(maxWidth: .infinity)
        }
        .background(Color.fwbCanvas.ignoresSafeArea())
        .navigationTitle(member.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
        .task(id: member.id) {
            details = nil
            let fetched = try? await store.profileDetails(memberID: member.id)
            if !Task.isCancelled { details = fetched }
        }
        .sheet(item: $selectedPhoto) { photo in
            NavigationStack {
                SpotterPhotoImage(store: store, path: photo.path, name: member.name, aspectRatio: 1)
                    .frame(maxWidth: 620)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.fwbCanvas.ignoresSafeArea())
                    .navigationTitle(member.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Close") { selectedPhoto = nil } }
                    }
            }
        }
        .alert("Report this photo?", isPresented: Binding(
            get: { reportingPhoto != nil }, set: { if !$0 { reportingPhoto = nil } }
        ), presenting: reportingPhoto) { photo in
            Button("Report", role: .destructive) {
                Task {
                    do {
                        try await store.reportProfilePhoto(path: photo.path, reason: "Inappropriate Spotter photo")
                        photoNotice = "Report sent for review."
                    } catch is CancellationError { }
                    catch { photoNotice = "The report could not be sent. Try again." }
                }
            }
            Button("Cancel", role: .cancel) { reportingPhoto = nil }
        } message: { _ in
            Text("The photo will be sent to GRUNTR’s moderation team for review.")
        }
    }

    private var profileContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let photo = details?.photos.first(where: { $0.slot == 0 }) {
                memberPhoto(photo, aspectRatio: 4.0 / 3.0)
            } else {
                SpotterPortraitTile(store: store, member: member)
                    .frame(maxWidth: 210).clipShape(.rect(cornerRadius: 16))
            }
            if let extras = details?.photos.filter({ $0.slot > 0 }).sorted(by: { $0.slot < $1.slot }), !extras.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(extras) { memberPhoto($0, aspectRatio: 1) }
                }
            }
            if let onMessage {
                Button(action: onMessage) {
                    Label("Message", systemImage: "bubble.left")
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .accessibilityLabel("Message \(member.name)")
                .accessibilityIdentifier("spotter.member.message")
            }
            if !member.about.isEmpty { Text(member.about).foregroundStyle(Color.fwbWarmWhite) }
            if !member.goals.isEmpty { SpotterProfileField("Goals", member.goals.joined(separator: " · ")) }
            if !member.preferences.isEmpty {
                SpotterProfileField("Looking for", member.preferences.joined(separator: " · "))
            }
            let training = [member.level, member.gym, member.frequency].filter { !$0.isEmpty }
            if !training.isEmpty { SpotterProfileField("Training", training.joined(separator: " · ")) }
            if let details {
                if !details.currentProgram.isEmpty { SpotterProfileField("Current program", details.currentProgram) }
                if !details.gymNames.isEmpty { SpotterProfileField("Gyms", details.gymNames.joined(separator: " · ")) }
                if !details.bodyType.isEmpty { SpotterBodyTypeField(value: details.bodyType) }
                if !details.supplements.isEmpty { SpotterProfileField("Current supplements", details.supplements) }
                if let value = details.heightInches { SpotterProfileField("Height", "\(value / 12) ft \(value % 12) in") }
                if let value = details.weightPounds {
                    SpotterProfileField("Weight", "\(value.formatted(.number.precision(.fractionLength(0...1)))) lb")
                }
                SpotterProfileStats(stats: details.sharedStats)
            }
            SpotterProfileAvailability(schedule: details?.availabilitySchedule ?? [], fallback: member.availability)
            if let photoNotice { Text(photoNotice).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted) }
        }
    }

    private func memberPhoto(_ photo: SpotterPhoto, aspectRatio: CGFloat) -> some View {
        Button { selectedPhoto = photo } label: {
            SpotterPhotoImage(store: store, path: photo.path, name: member.name, aspectRatio: aspectRatio)
                .clipShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(photo.slot == 0 ? "Open profile photo" : "Open photo \(photo.slot + 1)")
        .contextMenu {
            Button("Report photo", systemImage: "flag") { reportingPhoto = photo }
        }
    }
}

private struct SpotterProfileAvailability: View {
    let schedule: [SpotterAvailabilitySlot]
    let fallback: [String]

    var body: some View {
        if !schedule.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Availability").font(FWBFont.headline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                ForEach(groups) { group in
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            daysLabel(group).fixedSize()
                            Spacer(minLength: 0)
                            timesLabel(group).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            daysLabel(group)
                            timesLabel(group)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.fwbSurfaceRaised, in: .rect(cornerRadius: 8))
                    .accessibilityElement(children: .combine)
                }
            }
        } else if !fallback.isEmpty {
            SpotterProfileField("Availability", fallback.joined(separator: " · "))
        }
    }

    private struct Group: Identifiable {
        let slot: SpotterAvailabilitySlot
        var days: [SpotterAvailabilityDay]
        var id: SpotterAvailabilityDay { slot.day }
    }

    private var groups: [Group] {
        SpotterAvailabilityDay.allCases.compactMap { day in
            schedule.first { $0.day == day }
        }.reduce(into: []) { groups, slot in
            if let index = groups.firstIndex(where: { group in
                Set(group.slot.periods) == Set(slot.periods)
                    && group.slot.startMinute == slot.startMinute && group.slot.endMinute == slot.endMinute
            }) {
                groups[index].days.append(slot.day)
            } else {
                groups.append(Group(slot: slot, days: [slot.day]))
            }
        }
    }

    private func daysLabel(_ group: Group) -> some View {
        Text(group.days.map { String($0.title.prefix(3)) }.joined(separator: ", "))
            .font(FWBFont.footnote.weight(.semibold))
            .accessibilityLabel(group.days.map(\.title).joined(separator: ", "))
    }

    private func timesLabel(_ group: Group) -> some View {
        let slot = group.slot
        let periods = SpotterAvailabilityPeriod.allCases.filter { slot.periods.contains($0) }.map(\.title)
        let time = slot.startMinute.flatMap { start in
            slot.endMinute.map { "\(Self.timeLabel(start)) – \(Self.timeLabel($0))" }
        }
        return Text((periods + (time.map { [$0] } ?? [])).joined(separator: " · "))
            .font(FWBFont.footnote)
            .foregroundStyle(Color.fwbMuted)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    private static func timeLabel(_ minute: Int) -> String {
        timeFormatter.string(from: Date(timeIntervalSinceReferenceDate: Double(minute * 60)))
    }

}

private struct SpotterProfileField: View {
    let title: String
    let value: String

    init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(FWBFont.subheadline.weight(.semibold))
            Text(value).font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
        }
    }
}

private struct SpotterProfileStats: View {
    let stats: SpotterSharedStats

    var body: some View {
        if !stats.isEmpty {
            Text("Shared training stats").font(FWBFont.headline.bold())
            ForEach(SpotterMetric.allCases, id: \.self) { metric in
                if let count = stats[keyPath: metric.keyPath] {
                    LabeledContent(metric.title, value: count.formatted())
                        .font(FWBFont.subheadline)
                }
            }
        }
    }
}

struct SpotterDiscoveryPhotoCard<Portrait: View, Summary: View, Options: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState(resetTransaction: Transaction(animation: .easeOut(duration: 0.18)))
    private var dragOffset: CGFloat = 0
    let isDemo: Bool
    let canGoBack: Bool
    let canGoForward: Bool
    let onPrevious: () -> Void
    let onNext: () -> Void
    @ViewBuilder let portrait: () -> Portrait
    @ViewBuilder let summary: () -> Summary
    @ViewBuilder let options: () -> Options

    var body: some View {
        Color.fwbSurfaceRaised
            .overlay { portrait().allowsHitTesting(false) }
            .contentShape(Rectangle())
            .simultaneousGesture(profileSwipe)
            .overlay(alignment: .bottomLeading) {
                summary()
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        LinearGradient(stops: [.init(color: .clear, location: 0),
                                               .init(color: .black.opacity(0.72), location: 0.53),
                                               .init(color: .black.opacity(0.96), location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                            .padding(.top, -48)
                            .allowsHitTesting(false)
                    }
            }
            .overlay(alignment: .topLeading) {
                if isDemo { demoBadge.padding(12) }
            }
            .overlay(alignment: .topTrailing) { options().padding(8) }
            .overlay(alignment: .trailing) { pageButtons }
            .clipShape(.rect(cornerRadius: 20))
            .offset(y: reduceMotion ? 0 : dragOffset)
    }

    private var demoBadge: some View {
        Text("Demo")
            .font(FWBFont.caption.weight(.bold))
            .foregroundStyle(Color.fwbBrandPrimaryInk)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.fwbBrandPrimary, in: Capsule())
            .accessibilityLabel("Demo profile")
    }

    private var pageButtons: some View {
        VStack(spacing: 0) {
            pageButton("Previous profile", icon: "chevron.up", enabled: canGoBack, action: onPrevious)
            pageButton("Next profile", icon: "chevron.down", enabled: canGoForward, action: onNext)
        }
        .padding(.trailing, 3)
    }

    private func pageButton(_ title: String, icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: 30, height: 30)
                .background(.black.opacity(0.34), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.42)
        .accessibilityLabel(title)
    }

    private var profileSwipe: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .global)
            .updating($dragOffset) { gesture, offset, _ in
                let vertical = gesture.translation.height
                let canPage = vertical < 0 ? canGoForward : canGoBack
                if canPage, isVerticalSwipe(gesture.translation) {
                    offset = max(-96, min(96, vertical * 0.7))
                } else {
                    offset = 0
                }
            }
            .onEnded { gesture in
                let vertical = gesture.translation.height
                guard abs(vertical) >= 60, isVerticalSwipe(gesture.translation) else { return }
                if vertical < 0, canGoForward { onNext() }
                if vertical > 0, canGoBack { onPrevious() }
            }
    }

    private func isVerticalSwipe(_ translation: CGSize) -> Bool {
        abs(translation.height) > abs(translation.width) * 1.5
    }
}

struct SpotterDiscoveryProfileSummary: View {
    let name: String
    let focus: String
    let brief: String
    let profileLabel: String
    let onOpen: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 12) {
                identity.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                openButton.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 6) {
                identity
                openButton
            }
        }
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name)
                .font(FWBFont.title.bold())
                .foregroundStyle(.white)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            if !focus.isEmpty {
                Text(focus)
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color(red: 90 / 255, green: 169 / 255, blue: 232 / 255))
                    .lineLimit(1)
            }
            if !brief.isEmpty && !dynamicTypeSize.isAccessibilitySize {
                Text(brief)
                    .font(FWBFont.footnote)
                    .foregroundStyle(.white.opacity(0.84))
                    .lineLimit(1)
            }
        }
    }

    private var openButton: some View {
        Button(action: onOpen) {
            Label("View profile", systemImage: "person.crop.circle")
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(.white.opacity(0.13), in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.24)) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(profileLabel)
    }
}

struct SpotterDemoProfilesDeck: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let hiddenIDs: Set<Int>
    @Binding var selectedID: Int?
    @State private var openedExample: Example?
    @State private var direction = 1

    static let profileIDs = Set(Example.all.map(\.id))

    static func visibleProfiles(excluding hiddenIDs: Set<Int>) -> [Example] {
        Example.all.filter { !hiddenIDs.contains($0.id) }
    }

    var body: some View {
        let profiles = Self.visibleProfiles(excluding: hiddenIDs)
        Group {
            if let index = profiles.firstIndex(where: { $0.id == selectedID }) ?? profiles.indices.first {
                let example = profiles[index]
                card(example, profiles: profiles, index: index)
                    .id(example.id)
                    .transition(reduceMotion ? .identity : .asymmetric(
                        insertion: .offset(y: CGFloat(direction) * 42).combined(with: .opacity),
                        removal: .offset(y: CGFloat(direction) * -42).combined(with: .opacity)
                    ))
            }
        }
        .clipped()
        .sheet(item: $openedExample) { example in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        examplePortrait(example)
                            .clipShape(.rect(cornerRadius: 16))
                        Text(example.focus).font(FWBFont.headline)
                        Text(example.about).font(FWBFont.body).foregroundStyle(Color.fwbMuted)
                        sampleStats(example)
                    }
                    .frame(maxWidth: 460)
                    .padding(FWBLayout.pagePadding)
                    .frame(maxWidth: .infinity)
                }
                .background(Color.fwbCanvas.ignoresSafeArea())
                .navigationTitle(example.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { openedExample = nil } }
                }
            }
        }
    }

    private func card(_ example: Example, profiles: [Example], index: Int) -> some View {
        SpotterDiscoveryPhotoCard(isDemo: true,
                                  canGoBack: index > profiles.startIndex,
                                  canGoForward: index + 1 < profiles.endIndex,
                                  onPrevious: { move(in: profiles, from: index, by: -1) },
                                  onNext: { move(in: profiles, from: index, by: 1) }) {
            examplePortrait(example, fillsFrame: true)
        } summary: {
            SpotterDiscoveryProfileSummary(name: example.name, focus: example.focus, brief: example.lookingFor,
                                           profileLabel: "View \(example.name)’s demo profile") {
                openedExample = example
            }
        } options: {
            EmptyView()
        }
        .accessibilityIdentifier("spotter.demos.card.\(example.id)")
    }

    private func move(in profiles: [Example], from index: Int, by distance: Int) {
        let next = index + distance
        guard profiles.indices.contains(next) else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            direction = distance
            selectedID = profiles[next].id
        }
    }

    private func sampleStats(_ example: Example) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if dynamicTypeSize.isAccessibilitySize {
                stackedSampleMeasurements(example)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        sampleStat("Height", value: example.height, keepsValueTogether: true)
                        sampleStat("Weight", value: example.weight, keepsValueTogether: true)
                        SpotterBodyTypeField(value: example.bodyType)
                    }
                    stackedSampleMeasurements(example)
                }
            }
            Divider()
            sampleStat("Looking for", value: example.lookingFor)
            sampleStat("Availability", value: example.availability)
            if !example.gyms.isEmpty { sampleStat("Gyms", value: example.gyms) }
            sampleStat("Current program", value: example.program)
        }
        .padding(16)
        .background(Color.fwbSurfaceRaised, in: .rect(cornerRadius: 16))
        .padding(.top, 5)
    }

    private func stackedSampleMeasurements(_ example: Example) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    sampleStat("Height", value: example.height, keepsValueTogether: true)
                    sampleStat("Weight", value: example.weight, keepsValueTogether: true)
                }
                VStack(alignment: .leading, spacing: 12) {
                    sampleStat("Height", value: example.height)
                    sampleStat("Weight", value: example.weight)
                }
            }
            SpotterBodyTypeField(value: example.bodyType)
        }
    }

    private func sampleStat(_ label: String, value: String, keepsValueTogether: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(FWBFont.caption).foregroundStyle(Color.fwbMuted)
            Text(value)
                .font(FWBFont.subheadline.weight(.semibold))
                .fixedSize(horizontal: keepsValueTogether, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func examplePortrait(_ example: Example, fillsFrame: Bool = false) -> some View {
        Group {
            if fillsFrame { Color.fwbSurfaceRaised }
            else { Color.fwbSurfaceRaised.aspectRatio(1, contentMode: .fit) }
        }
        .overlay {
            GeometryReader { geometry in
                if let image = example.image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                } else {
                    Text(example.name.prefix(1))
                        .font(.largeTitle.bold())
                        .foregroundStyle(Color.fwbMuted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .accessibilityHidden(true)
    }

    struct Example: Identifiable {
        let id: Int
        let name: String
        let focus: String
        let about: String
        let height: String
        let weight: String
        let bodyType: String
        let program: String
        let lookingFor: String
        let availability: String
        let gyms: String

        var image: UIImage? {
            if let asset = Self.profilePhotoAssets[id], let photo = UIImage(named: asset) {
                return photo
            }
            let portraits = Self.portraits
            guard portraits.indices.contains(id) else { return nil }
            return portraits[id]
        }

        private static let profilePhotoAssets = [
            0: "SpotterDemoMateo",
            1: "SpotterDemoJanelle"
        ]

        private static let portraits: [UIImage] = {
            guard let sheet = UIImage(named: "SpotterExamplePortraits")?.cgImage else { return [] }
            let width = sheet.width / 2
            let height = sheet.height / 2
            return (0..<4).compactMap { index in
                sheet.cropping(to: CGRect(x: index % 2 * width, y: index / 2 * height, width: width, height: height))
                    .map { UIImage(cgImage: $0) }
            }
        }()

        static let all = [
            Example(id: 0, name: "Mateo", focus: "Strength · Weekdays",
                    about: "I’m on a four-day strength split and usually train after work.",
                    height: "5 ft 10 in", weight: "181 lb", bodyType: "Mesomorph", program: "Four-day upper/lower strength",
                    lookingFor: "A regular workout buddy", availability: "M · W · F evenings, 6–8 PM", gyms: "Northside Strength · Harbor Barbell"),
            Example(id: 1, name: "Janelle", focus: "Powerlifting · Mornings",
                    about: "I’m getting ready for my first meet and looking for an early-morning training partner.",
                    height: "5 ft 7 in", weight: "150 lb", bodyType: "Mixed", program: "Powerlifting meet prep",
                    lookingFor: "A training partner for meet prep", availability: "T · Th mornings, 6:30–8 AM", gyms: "Iron Yard"),
            Example(id: 2, name: "Ari", focus: "Basketball · Evenings",
                    about: "I mix pickup games with two full-body gym sessions each week.",
                    height: "5 ft 9 in", weight: "162 lb", bodyType: "Ectomorph", program: "Basketball strength and mobility",
                    lookingFor: "Pick-up games and gym sessions", availability: "W · F evenings, 6–8 PM", gyms: "Court Lab"),
            Example(id: 3, name: "Theo", focus: "Running · Weekends",
                    about: "I’m building up to a half marathon and do a strength session on Saturdays.",
                    height: "6 ft 1 in", weight: "176 lb", bodyType: "Ectomorph", program: "Half marathon + full-body strength",
                    lookingFor: "A weekend running partner", availability: "Sa · Su mornings, 8–10 AM", gyms: ""),
            Example(id: 4, name: "Avery", focus: "Mobility · Weekdays",
                    about: "I’m working on consistency and prefer a slower-paced session.",
                    height: "5 ft 6 in", weight: "168 lb", bodyType: "Mixed", program: "Three-day full-body + mobility",
                    lookingFor: "Accountability", availability: "M · W afternoons", gyms: ""),
            Example(id: 5, name: "Jordan", focus: "Full body · Evenings",
                    about: "I’m following a beginner program and looking for someone to train with after work.",
                    height: "5 ft 11 in", weight: "192 lb", bodyType: "Endomorph", program: "Beginner full-body strength",
                    lookingFor: "A regular workout buddy", availability: "T · Th evenings, 7–8:30 PM", gyms: "Eastside Gym")
        ]
    }
}
