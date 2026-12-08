import PhotosUI
import SwiftUI
import UIKit

struct SpotterProfileEditor<MatchingControls: View>: View {
    @ObservedObject var store: SpotterStore
    let showsProfileDetails: Bool
    @ViewBuilder let matchingControls: () -> MatchingControls
    let onDone: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var details: SpotterProfileDetails?
    @State private var latestStats: SpotterSharedStats?
    @State private var isSaving = false
    @State private var busySlot: Int?
    @State private var error: String?
    @State private var modeError: String?
    @State private var loadID = UUID()

    private var isBusy: Bool { isSaving || busySlot != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                matchingControls()
                if let listing = store.profile?.professionalProfile { profileMode(listing) }
                if showsProfileDetails {
                    if store.profile?.professionalProfile == nil {
                        SpotterProfessionalApplicationCard(store: store)
                    }
                    SpotterTrainingShowcaseEditor(store: store)
                    profileDetailsEditor
                }
            }
            .frame(maxWidth: 630, alignment: .leading)
            .padding(FWBLayout.pagePadding)
            .frame(maxWidth: .infinity)
        }
        .background(Color.fwbCanvas.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .fwbInlinePageTitle(Text("Edit Spotter Profile"))
        .interactiveDismissDisabled(isBusy)
        .task(id: loadID) {
            if showsProfileDetails {
                await store.refresh()
                guard !Task.isCancelled else { return }
                await load()
            }
        }
        .task(id: store.profile?.professionalProfile?.isVisible) {
            if showsProfileDetails && store.profile?.professionalProfile?.isVisible != true {
                latestStats = await store.loadShareableStats()
            }
        }
    }

    @ViewBuilder
    private var profileDetailsEditor: some View {
        if let details {
            heading(details)
            photoEditor(details)
            if let profile = store.profile, let listing = profile.professionalProfile, listing.isVisible {
                professionalEditor(listing, trainingZIP: profile.zip)
                errorLabel
            } else {
                SpotterTrainingDetailsFields(store: store, details: profileFields)
                SpotterAvailabilityFields(schedule: profileFields.availabilitySchedule)
                SpotterGymsFields(names: profileFields.gymNames, share: profileFields.shareGyms)
                statsEditor(details)
                errorLabel
                Button("Save profile", action: save)
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .disabled(isBusy || !details.isValidTrainingDetails
                        || !details.isValidAvailability || !details.isValidGyms)
                if let profile = store.profile, let listing = profile.professionalProfile {
                    DisclosureGroup(listing.kind == .fitnessInstructor ? "Edit Instructor Profile" : "Edit Trainer Profile") {
                        professionalEditor(listing, trainingZIP: profile.zip)
                            .padding(.top, 12)
                    }
                    .padding(14)
                    .fwbCardSurface()
                }
            }
        } else if let error {
            Text(error).foregroundStyle(Color.fwbMuted)
            Button("Try again") { loadID = UUID() }
                .buttonStyle(FWBPrimaryButtonStyle(expands: false))
        } else {
            ProgressView("Loading Spotter profile")
        }
    }

    private func professionalEditor(_ listing: SpotterTrainerProfile, trainingZIP: String) -> some View {
        SpotterTrainerEditor(profile: listing, trainingZIP: trainingZIP,
                             disabled: busySlot != nil, isSaving: $isSaving) { draft, zip in
            try await store.saveTrainerProfile(draft, trainingZIP: zip)
            onDone()
        }
    }

    private func profileMode(_ listing: SpotterTrainerProfile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(listing.kind.visibilityTitle, isOn: Binding(
                get: { store.profile?.professionalProfile?.isVisible == true },
                set: setTrainerVisibility
            ))
            .tint(Color.fwbActionTint)
            .disabled(isBusy || store.isWorking)
            .accessibilityIdentifier("spotter.trainer.visibility")
            Text(listing.isVisible
                 ? "Nearby members see your \(listing.kind == .fitnessInstructor ? "class" : "coaching") details."
                 : "Nearby members see your workout-partner profile.")
                .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            if let modeError {
                Text(modeError).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
            }
        }
        .padding(14)
        .fwbCardSurface()
    }

    private func setTrainerVisibility(_ visible: Bool) {
        guard !isBusy, store.profile?.professionalProfile?.isVisible != visible else { return }
        isSaving = true
        modeError = nil
        Task {
            defer { isSaving = false }
            do { try await store.setTrainerProfileVisibility(visible) }
            catch is CancellationError { }
            catch { modeError = "Profile visibility couldn’t be changed. Try again." }
        }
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
                .tint(Color.fwbActionTint)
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

private struct SpotterTrainerEditor: View {
    let disabled: Bool
    @Binding var isSaving: Bool
    let onSave: @MainActor (SpotterTrainerProfile, String) async throws -> Void

    @State private var draft: SpotterTrainerProfile
    @State private var years: String
    @State private var trainingZIP: String
    @State private var saveError: String?

    init(profile: SpotterTrainerProfile, trainingZIP: String, disabled: Bool, isSaving: Binding<Bool>,
         onSave: @escaping @MainActor (SpotterTrainerProfile, String) async throws -> Void) {
        self.disabled = disabled
        _isSaving = isSaving
        self.onSave = onSave
        _draft = State(initialValue: profile)
        _years = State(initialValue: profile.yearsExperience.map(String.init) ?? "")
        _trainingZIP = State(initialValue: trainingZIP)
    }

    private var experienceText: String { years.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var validExperience: Bool {
        experienceText.isEmpty
            || (Int(experienceText).map(SpotterTrainerProfile.experienceRange.contains) ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.kind.questionnaire)
                .font(FWBFont.headline.bold())
                .accessibilityAddTraits(.isHeader)
            Text(draft.kind == .fitnessInstructor
                ? "These details appear when you show your Instructor Profile."
                : "These details appear on your Spotter trainer profile.")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
            VStack(alignment: .leading, spacing: 5) {
                Text("Training Location").font(FWBFont.subheadline.weight(.semibold))
                SpotterTrainingZIPField(zip: $trainingZIP, accessibilityID: "spotter.trainer.trainingZIP")
                Text("Your ZIP is used for matching and is private.")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            }
            field("Certifications & Education", text: $draft.certifications)
            VStack(alignment: .leading, spacing: 5) {
                Text(draft.kind.yearsTitle).font(FWBFont.subheadline.weight(.semibold))
                TextField("Optional", text: $years)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numberPad)
                    .accessibilityLabel(draft.kind.yearsTitle)
            }
            field(draft.kind.specialtiesTitle, text: $draft.specialties)
            field(draft.kind.affiliationsTitle, text: $draft.gymAffiliations)
            field(draft.kind.locationsTitle, text: $draft.trainingLocations)
            field(draft.kind.availabilityTitle, text: $draft.availability)
            Toggle("Allow Direct Connections", isOn: $draft.directConnections)
                .tint(Color.fwbActionTint)
                .accessibilityIdentifier("spotter.trainer.directConnections")
            Text("Members can start a conversation without waiting for you to connect back.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
            if !draft.isValid || !validExperience {
                Text("Use 0–80 years and up to 600 characters per field.")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
            }
            if let saveError {
                Label(saveError, systemImage: "exclamationmark.circle")
                    .font(FWBFont.subheadline).foregroundStyle(Color.fwbRed)
            }
            Button(isSaving ? "Saving…" : draft.kind.saveTitle, action: save)
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(!draft.isValid || !validExperience || trainingZIP.utf8.count != 5)
                .accessibilityIdentifier("spotter.trainer.save")
        }
        .disabled(disabled || isSaving)
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(FWBFont.subheadline.weight(.semibold))
            TextField("Optional", text: text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...5)
                .accessibilityLabel(title)
        }
    }

    private func save() {
        guard !isSaving, !disabled, draft.isValid, validExperience else { return }
        var updates = draft
        updates.yearsExperience = Int(experienceText)
        isSaving = true
        saveError = nil
        Task {
            defer { isSaving = false }
            do { try await onSave(updates, trainingZIP) }
            catch is CancellationError { }
            catch let error as SpotterStore.TrainerLocationError { saveError = error.errorDescription }
            catch { saveError = "Your profile couldn’t be saved. Try again." }
        }
    }
}

private struct SpotterTrainerDetails: View {
    let profile: SpotterTrainerProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !profile.certifications.isEmpty {
                SpotterProfileField("Certifications & Education", profile.certifications)
            }
            if let years = profile.yearsExperience {
                SpotterProfileField(profile.kind.yearsTitle, years.formatted())
            }
            if !profile.specialties.isEmpty { SpotterProfileField(profile.kind.specialtiesTitle, profile.specialties) }
            if !profile.gymAffiliations.isEmpty { SpotterProfileField(profile.kind.affiliationsTitle, profile.gymAffiliations) }
            if !profile.trainingLocations.isEmpty { SpotterProfileField(profile.kind.locationsTitle, profile.trainingLocations) }
            if !profile.availability.isEmpty { SpotterProfileField(profile.kind.availabilityTitle, profile.availability) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("spotter.trainer.details")
    }
}

private struct SpotterTrainerLabel: View {
    let kind: SpotterProfessionalKind

    var body: some View {
        Text(kind.title)
            .font(FWBFont.footnote.weight(.semibold))
            .foregroundStyle(Color.fwbFocus)
    }
}


private struct SpotterTrainingShowcaseEditor: View {
    let store: SpotterStore
    @State private var expanded = false
    @State private var options: [SpotterSharedLift]?
    @State private var selected: [String] = []
    @State private var shareBadges = false
    @State private var search = ""
    @State private var isSaving = false
    @State private var loadFailed = false
    @State private var status: String?

    var body: some View {
        DisclosureGroup("Heavy Lifts & Badges", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 11) {
                if let options {
                    Text("Choose up to 3 lifts · Matches only")
                        .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                    if options.isEmpty {
                        Text("Log a weighted working set to add a lift.")
                            .font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
                    } else {
                        if options.count > 8 {
                            TextField("Search your logged lifts", text: $search).textFieldStyle(.roundedBorder)
                        }
                        let matches = options.filter {
                            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
                        }
                        ForEach(matches) { lift in
                            Toggle(isOn: Binding(
                                get: { selected.contains(lift.id) },
                                set: { enabled in
                                    if enabled { selected.append(lift.id) }
                                    else { selected.removeAll { $0 == lift.id } }
                                }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(lift.name)
                                    Text(lift.setLabel).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                                }
                            }
                            .tint(Color.fwbActionTint)
                            .disabled(isSaving || (selected.count >= 3 && !selected.contains(lift.id)))
                        }
                    }
                    Toggle("Share earned badges with matches", isOn: $shareBadges)
                        .tint(Color.fwbActionTint)
                        .disabled(isSaving)
                    Button("Save Shared Lifts & Badges", action: save)
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .disabled(isSaving)
                    if let status { Text(status).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted) }
                } else if loadFailed {
                    Button("Retry Shared Lifts") { Task { await load() } }
                        .buttonStyle(FWBSecondaryButtonStyle())
                } else {
                    ProgressView("Loading your shared lifts")
                }
            }
            .padding(.top, 10)
        }
        .padding(14)
        .fwbCardSurface()
        .task(id: expanded) {
            if expanded && options == nil { await load() }
        }
    }

    private func load() async {
        loadFailed = false
        do {
            async let saved = store.trainingShowcase()
            let available = try await store.trainingShowcaseOptions()
            guard let showcase = try await saved, !Task.isCancelled else { return }
            let validIDs = Set(available.map(\.id))
            selected = showcase.lifts.map(\.id).filter(validIDs.contains)
            shareBadges = showcase.shareBadges == true
            options = available
        } catch is CancellationError { }
        catch { loadFailed = true }
    }

    private func save() {
        isSaving = true
        status = nil
        Task {
            defer { isSaving = false }
            do {
                try await store.saveTrainingShowcase(exerciseKeys: selected, shareBadges: shareBadges)
                status = "Shared lifts and badges saved."
            } catch is CancellationError { }
            catch { status = "Couldn’t save your shared lifts and badges. Try again." }
        }
    }
}

private struct SpotterTrainingShowcaseCard: View {
    let showcase: SpotterTrainingShowcase
    var memberName: String? = nil

    private var comparable: [String: SpotterSharedLift] {
        Dictionary((showcase.viewerLifts ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var scale: Double? {
        let weights = showcase.lifts.flatMap { lift in
            comparable[lift.id].map { [lift.weightPounds, $0.weightPounds] } ?? []
        }
        return weights.max().map { ceil($0 / 50) * 50 }
    }

    var body: some View {
        let badges = ClientAchievementEngine.evaluate(records: [], today: "").badges.filter {
            showcase.badgeIDs.contains($0.id)
        }
        if !badges.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Earned Badges").font(FWBFont.headline.bold())
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 10) {
                    ForEach(badges) { badge in
                        VStack(spacing: 5) {
                            Image(systemName: badge.icon)
                                .foregroundStyle(badgeColor(badge.tier))
                                .frame(width: 32, height: 32)
                                .background(badgeColor(badge.tier).opacity(0.15), in: Circle())
                                .accessibilityHidden(true)
                            Text(badge.title).font(FWBFont.caption.weight(.semibold))
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                }
            }
            .padding(14)
            .fwbCardSurface()
        }
        if !showcase.lifts.isEmpty {
            let maxWeight = scale
            VStack(alignment: .leading, spacing: 9) {
                Text(maxWeight == nil ? "Heavy Lifts" : "Compare Lifts").font(FWBFont.headline.bold())
                if memberName == nil {
                    Label("Matches only", systemImage: "lock")
                        .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                }
                ForEach(showcase.lifts) { lift in
                    Divider()
                    Text(lift.name).font(FWBFont.subheadline.weight(.semibold))
                    if let memberName, let own = comparable[lift.id], let maxWeight, maxWeight > 0 {
                        bar("You", own, maximum: maxWeight, color: Color.fwbBrandPrimary)
                        bar(memberName, lift, maximum: maxWeight, color: .purple)
                    } else {
                        Text(lift.setLabel).font(FWBFont.footnote.monospacedDigit())
                    }
                }
                if let maxWeight {
                    HStack {
                        Text("0")
                        Spacer()
                        Text("\(maxWeight.formatted()) lb")
                    }
                    .font(FWBFont.caption).foregroundStyle(Color.fwbMuted)
                    .accessibilityHidden(true)
                }
            }
            .padding(14)
            .fwbCardSurface()
        }
    }

    private func bar(_ title: String, _ lift: SpotterSharedLift, maximum: Double, color: Color) -> some View {
        HStack(spacing: 7) {
            Text(title).lineLimit(1).frame(width: 57, alignment: .leading)
            GeometryReader { geometry in
                Capsule().fill(Color.fwbSurfaceRaised)
                    .overlay(alignment: .leading) {
                        Capsule().fill(color)
                            .frame(width: geometry.size.width * min(1, max(0, lift.weightPounds / maximum)))
                    }
            }
            .frame(height: 8)
            .accessibilityHidden(true)
            Text(lift.setLabel).monospacedDigit().fixedSize()
        }
        .font(FWBFont.caption)
        .accessibilityElement(children: .combine)
    }

    private func badgeColor(_ tier: String) -> Color {
        switch tier {
        case "gold": .yellow
        case "silver": Color.fwbHeading
        case "platinum": .purple
        default: .orange
        }
    }
}

private struct SpotterProfessionalApplicationCard: View {
    @ObservedObject var store: SpotterStore
    @State private var application: SpotterProfessionalApplication?
    @State private var selection: SpotterProfessionalKind?
    @State private var certifications = ""
    @State private var locations = ""
    @State private var isLoading = true
    @State private var isSubmitting = false
    @State private var loadError = false
    @State private var submitError = false

    private var canSubmit: Bool {
        [certifications, locations].allSatisfy {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && $0.unicodeScalars.count <= SpotterTrainerProfile.textLimit
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Professional Profile").font(FWBFont.headline.bold())
            if isLoading {
                ProgressView("Checking application status")
            } else if loadError {
                Button("Retry Application Status") { Task { await load() } }
                    .buttonStyle(FWBSecondaryButtonStyle())
            } else if application?.status == .pending {
                Label("\(application?.profileType.title ?? "Professional") Application Pending", systemImage: "clock")
                Text("Your application is under review. Check back here for an update.")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            } else if application?.status == .approved {
                Text("Application Approved")
                Text("Reopen your Spotter profile to set up your professional listing.")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            } else if let selection {
                Text(selection.title).font(FWBFont.subheadline.weight(.semibold))
                TextField("Certifications or Relevant Experience", text: $certifications, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                TextField(selection.locationsTitle, text: $locations, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                Text("Your answers go to GRUNTR Admin for review.")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                if submitError {
                    Text("Couldn’t submit your application. Try again.").foregroundStyle(Color.fwbRed)
                }
                Button("Submit Application") { submit(selection) }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .disabled(!canSubmit || isSubmitting)
                Button("Cancel") { self.selection = nil }
                    .disabled(isSubmitting)
            } else {
                if application?.status == .declined {
                    Text("Your last application wasn’t approved. You can apply again with updated details.")
                        .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                }
                ForEach(SpotterProfessionalKind.allCases, id: \.self) { type in
                    Button("Apply as a \(type.title)") {
                        certifications = ""
                        locations = ""
                        submitError = false
                        selection = type
                    }
                    .buttonStyle(FWBSecondaryButtonStyle())
                }
            }
        }
        .padding(14)
        .fwbCardSurface()
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        loadError = false
        defer { isLoading = false }
        do { application = try await store.professionalApplication() }
        catch is CancellationError { }
        catch { loadError = true }
    }

    private func submit(_ type: SpotterProfessionalKind) {
        guard !isSubmitting, canSubmit else { return }
        isSubmitting = true
        submitError = false
        Task {
            defer { isSubmitting = false }
            do {
                application = try await store.submitProfessionalApplication(
                    type: type, certifications: certifications, locations: locations
                )
                selection = nil
            } catch is CancellationError { }
            catch { submitError = true }
        }
    }
}

struct SpotterTrainingDetailsFields: View {
    let store: SpotterStore
    @Binding var details: SpotterProfileDetails
    @State private var isImporting = false
    @State private var importMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Training details").font(FWBFont.headline.bold())
            if details.heightInches == nil || details.weightPounds == nil {
                Button("Use My Saved Measurements") { Task { await importMeasurements() } }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    .disabled(isImporting)
            }
            if let importMessage {
                Text(importMessage).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            }
            height
            Toggle("Share height with accepted connections", isOn: Binding(
                get: { details.heightInches != nil && (details.shareHeight ?? (details.shareMeasurements == true)) },
                set: { details.shareHeight = $0 }
            ))
            .font(FWBFont.subheadline)
            .tint(Color.fwbActionTint)
            .disabled(details.heightInches == nil)
            weight
            Toggle("Share weight with accepted connections", isOn: Binding(
                get: { details.weightPounds != nil && (details.shareWeight ?? (details.shareMeasurements == true)) },
                set: { details.shareWeight = $0 }
            ))
            .font(FWBFont.subheadline)
            .tint(Color.fwbActionTint)
            .disabled(details.weightPounds == nil)
            SpotterBodyTypeField(value: details.bodyType, selection: $details.bodyType)
            TextField("Current workout program (optional)", text: $details.currentProgram)
                .textFieldStyle(.roundedBorder)
            TextField("Current supplements (optional)", text: $details.supplements, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...3)
            Text("Activities").font(FWBFont.subheadline.weight(.semibold))
            TextField("e.g. Volleyball, hiking, weightlifting", text: Binding(
                get: { details.activities ?? "" },
                set: { details.activities = $0 }
            ), axis: .vertical)
            .textFieldStyle(.roundedBorder)
            .lineLimit(2...4)
            .accessibilityLabel("Activities")
            .accessibilityIdentifier("spotter.profile.activities")
            Text("Visible to your Spotter matches.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
            if !details.isValidTrainingDetails {
                Text("Use a height between 3 ft and 8 ft, a weight between 40 and 900 lb, and keep training details brief.")
                    .font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
            }
        }
    }

    private func importMeasurements() async {
        isImporting = true
        defer { isImporting = false }
        do {
            let suggestions = try await store.setupSuggestions()
            var changed = false
            if details.heightInches == nil, let value = suggestions.heightInches {
                details.heightInches = value
                details.shareHeight = false
                changed = true
            }
            if details.weightPounds == nil, let value = suggestions.weightPounds {
                details.weightPounds = value
                details.shareWeight = false
                changed = true
            }
            importMessage = changed ? "Review the copied measurements and choose what to share." : "No additional saved measurements to copy."
        } catch is CancellationError { }
        catch { importMessage = "Couldn’t load saved measurements. Try again." }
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
            .fwbInlinePageTitle(Text("Body type guide"))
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
                    .foregroundStyle(Color.fwbActionTint)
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
             "clock", .fwbGoldText)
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
            .fwbInlinePageTitle(Text("Club Members"))
            .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
            .navigationDestination(item: $selection) { member in
                SpotterClubMemberCard(store: store, member: member)
                    .fwbInlinePageTitle(Text("Club Member"))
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
    var aspectRatio: CGFloat? = nil

    var body: some View {
        SpotterPhotoImage(store: store, path: member.portraitPath, name: member.name, aspectRatio: aspectRatio) {
            try await store.discoveryPortrait(for: member)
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
    @State private var showcase: SpotterTrainingShowcase?

    private var displayName: String { profile.name.isEmpty ? "My Spotter profile" : profile.name }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            identity
            if let showcase { SpotterTrainingShowcaseCard(showcase: showcase) }
            if let trainer = profile.professionalProfile, trainer.isVisible {
                SpotterTrainerDetails(profile: trainer)
            } else {
                if let details { measurements(details) }
                if !profile.goals.isEmpty {
                    SpotterProfileField("Goals", profile.goals.joined(separator: " · "))
                }
                trainingDetails
                if let details {
                    SpotterProfileCommunityFields(details: details)
                    SpotterProfileStats(stats: details.sharedStats)
                }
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
        .task(id: reloadID) { showcase = try? await store.trainingShowcase() }
        .sheet(item: $selectedPhoto) { photo in
            NavigationStack {
                SpotterPhotoImage(store: store, path: photo.path, name: displayName, aspectRatio: 1)
                    .frame(maxWidth: 620)
                    .padding(FWBLayout.pagePadding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.fwbCanvas.ignoresSafeArea())
                    .fwbInlinePageTitle(Text(photo.slot == 0 ? "Profile photo" : "Photo \(photo.slot + 1)"))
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
            if profile.professionalProfile?.isVisible != true {
                SpotterProfileAvailability(schedule: details?.availabilitySchedule ?? [],
                                           fallback: profile.availability, usesBanner: true,
                                           lookingFor: profile.preferences.joined(separator: " · "))
            }
            if let details {
                SpotterPrimaryPhotoStatus(status: details.photos.first { $0.slot == 0 }?.status)
                gallery(details.photos.filter { $0.slot > 0 }.sorted { $0.slot < $1.slot })
            }
            Text(displayName)
                .font(FWBFont.title2.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("spotter.profile.name")
            if let listing = profile.professionalProfile, listing.isVisible { SpotterTrainerLabel(kind: listing.kind) }
            if profile.professionalProfile?.isVisible != true && !profile.about.isEmpty {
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
    @ObservedObject var store: SpotterStore
    let member: SpotterMember
    let showsDiscoverySummary: Bool
    let onMessage: (() -> Void)?

    @State private var details: SpotterProfileDetails?
    @State private var showcase: SpotterTrainingShowcase?
    @State private var selectedPhotoSlot = 0
    @State private var showsFullPhoto = false
    @State private var reportingPhoto: SpotterPhoto?
    @State private var photoNotice: String?

    private var matchedMember: SpotterMember? {
        store.connections.first { $0.member.id == member.id && $0.status == .accepted }?.member
    }

    private var isMatched: Bool { matchedMember != nil }
    private var trainer: SpotterTrainerProfile? {
        (matchedMember ?? member).visibleProfessionalProfile
    }

    private var visiblePhotos: [SpotterPhoto] {
        (details?.photos ?? [])
            .filter { $0.status == .approved && ($0.slot == 0 || isMatched) }
            .sorted { $0.slot < $1.slot }
    }

    var body: some View {
        profileLayout
        .background(Color.fwbCanvas.ignoresSafeArea())
        .fwbInlinePageTitle(Text("Profile"))
        .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let onMessage {
                Button(action: onMessage) {
                    Label("Message", systemImage: "bubble.left")
                }
                .buttonStyle(SpotterDiscoveryButtonStyle(prominent: true))
                .accessibilityLabel("Message \(member.name)")
                .accessibilityIdentifier("spotter.member.message")
                .frame(maxWidth: 520)
                .padding(.horizontal, FWBLayout.pagePadding)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background { Color.fwbCanvas.ignoresSafeArea(edges: .bottom) }
            }
        }
        .task(id: isMatched) {
            let fetched = try? await store.profileDetails(memberID: member.id)
            if !Task.isCancelled { details = fetched }
        }
        .task(id: isMatched) {
            guard isMatched else { showcase = nil; return }
            let fetched = try? await store.trainingShowcase(memberID: member.id)
            if !Task.isCancelled { showcase = fetched }
        }
        .onChange(of: visiblePhotos.map(\.id)) { _, slots in
            if !slots.contains(selectedPhotoSlot) { selectedPhotoSlot = slots.first ?? 0 }
            if slots.isEmpty { showsFullPhoto = false }
        }
        .onChange(of: isMatched) { _, matched in
            if !matched {
                showsFullPhoto = false
                if reportingPhoto?.slot != 0 { reportingPhoto = nil }
            }
        }
        .sheet(isPresented: $showsFullPhoto) {
            NavigationStack {
                SpotterPhotoPager(photos: visiblePhotos, selectedSlot: $selectedPhotoSlot, aspectRatio: 1) { photo in
                    SpotterPhotoImage(store: store, path: photo.path, name: member.name, aspectRatio: nil)
                }
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.fwbCanvas.ignoresSafeArea())
                .fwbInlinePageTitle(Text(member.name))
                .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { showsFullPhoto = false } }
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

    @ViewBuilder
    private var profileLayout: some View {
        if isMatched {
            ScrollView { profileContent() }
        } else {
            GeometryReader { geometry in
                let photoShare: CGFloat = details?.joinedClubs?.isEmpty == false ? 0.40 : 0.43
                let photoHeight = min(280, max(175, geometry.size.height * photoShare))
                ScrollView { profileContent(photoHeight: photoHeight) }
                    .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func profileContent(photoHeight: CGFloat? = nil) -> some View {
        VStack(alignment: .leading, spacing: photoHeight == nil ? 16 : 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    nameHeading.fixedSize()
                    if isMatched { matchedLabel }
                }
                VStack(alignment: .leading, spacing: 6) {
                    nameHeading
                    if isMatched { matchedLabel }
                }
            }
            profilePhoto(height: photoHeight)
            if isMatched, let showcase {
                SpotterTrainingShowcaseCard(showcase: showcase, memberName: member.name)
            }
            if let trainer {
                SpotterTrainerDetails(profile: trainer)
            } else {
                SpotterProfileAvailability(schedule: details?.availabilitySchedule ?? [],
                                           fallback: member.availability, usesBanner: true,
                                           lookingFor: member.preferences.joined(separator: " · "))
                if let matchedMember {
                    matchedProfileDetails(matchedMember)
                } else {
                    trainingFields(member)
                    if let details {
                        SpotterProfileCommunityFields(details: details, showsActivities: false)
                    }
                }
            }
            if let photoNotice { Text(photoNotice).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted) }
        }
        .frame(maxWidth: 520, alignment: .leading)
        .padding(FWBLayout.pagePadding)
        .frame(maxWidth: .infinity)
    }

    private func profilePhoto(height: CGFloat?) -> some View {
        let aspectRatio: CGFloat? = height == nil ? 0.94 : nil
        return Group {
            if height == nil && !visiblePhotos.isEmpty {
                SpotterPhotoPager(photos: visiblePhotos, selectedSlot: $selectedPhotoSlot, aspectRatio: 0.94) { photo in
                    memberPhoto(photo)
                }
            } else if let photo = visiblePhotos.first {
                memberPhoto(photo)
            } else if showsDiscoverySummary {
                SpotterDiscoveryPortrait(store: store, member: member, aspectRatio: aspectRatio)
            } else {
                SpotterPhotoImage(store: store, path: member.portraitPath, name: member.name, aspectRatio: aspectRatio)
            }
        }
        .frame(height: height)
        .clipShape(.rect(cornerRadius: 16))
    }

    @ViewBuilder
    private func matchedProfileDetails(_ profile: SpotterMember) -> some View {
        if let details {
            if let value = details.heightInches { SpotterProfileField("Height", "\(value / 12) ft \(value % 12) in") }
            if let value = details.weightPounds {
                SpotterProfileField("Weight", "\(value.formatted(.number.precision(.fractionLength(0...1)))) lb")
            }
            if !details.bodyType.isEmpty { SpotterBodyTypeField(value: details.bodyType) }
        }
        if !profile.about.isEmpty { SpotterProfileField("About", profile.about) }
        trainingFields(profile)
        if let program = details?.currentProgram, !program.isEmpty {
            SpotterProfileField("Current program", program)
        }
        let trainingSetup = [profile.gym, profile.frequency].filter { !$0.isEmpty }
        if !trainingSetup.isEmpty { SpotterProfileField("Training setup", trainingSetup.joined(separator: " · ")) }
        if let details {
            if !details.gymNames.isEmpty { SpotterProfileField("Gyms", details.gymNames.joined(separator: " · ")) }
            if !details.supplements.isEmpty { SpotterProfileField("Current supplements", details.supplements) }
            SpotterProfileCommunityFields(details: details)
            SpotterProfileStats(stats: details.sharedStats)
        }
    }

    @ViewBuilder
    private func trainingFields(_ profile: SpotterMember) -> some View {
        if !profile.goals.isEmpty {
            SpotterProfileField("Training goals", profile.goals.joined(separator: " · "))
        }
        if !profile.level.isEmpty {
            SpotterProfileField("Training level", profile.level)
        }
    }

    private var nameHeading: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(member.name)
                .font(FWBFont.largeTitle.weight(.bold))
                .foregroundStyle(Color.fwbInk)
                .accessibilityAddTraits(.isHeader)
            if let trainer { SpotterTrainerLabel(kind: trainer.kind) }
        }
    }

    private var matchedLabel: some View {
        Text(trainer != nil ? "Connected" : "Matched")
            .font(FWBFont.caption.weight(.semibold))
            .foregroundStyle(Color.fwbGoldText)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.fwbBrandPrimary.opacity(0.16), in: Capsule())
    }

    private func memberPhoto(_ photo: SpotterPhoto) -> some View {
        Button {
            selectedPhotoSlot = photo.slot
            showsFullPhoto = true
        } label: {
            SpotterPhotoImage(store: store, path: photo.path, name: member.name, aspectRatio: nil)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(photo.slot == 0 ? "Open profile photo" : "Open photo \(photo.slot + 1)")
        .contextMenu {
            Button("Report photo", systemImage: "flag") { reportingPhoto = photo }
        }
    }
}

private struct SpotterPhotoPager<Photo: View>: View {
    let photos: [SpotterPhoto]
    @Binding var selectedSlot: Int
    let aspectRatio: CGFloat
    @ViewBuilder let photoContent: (SpotterPhoto) -> Photo

    private var selectedIndex: Int {
        photos.firstIndex { $0.slot == selectedSlot } ?? 0
    }

    var body: some View {
        if let first = photos.first {
            Group {
                if photos.count == 1 {
                    photoContent(first)
                } else {
                    TabView(selection: $selectedSlot) {
                        ForEach(photos) { photo in
                            photoContent(photo)
                                .tag(photo.slot)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .accessibilityIdentifier("spotter.member.photoCarousel")
                }
            }
            .aspectRatio(aspectRatio, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 16))
            .overlay(alignment: .topTrailing) {
                if photos.count > 1 { counter.padding(10) }
            }
            .overlay(alignment: .bottom) {
                if photos.count > 1 { pageDots.padding(.bottom, 10) }
            }
        }
    }

    private var counter: some View {
        Text("\(selectedIndex + 1) of \(photos.count)")
            .font(FWBFont.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.black.opacity(0.68), in: Capsule())
            .accessibilityLabel("Photo \(selectedIndex + 1) of \(photos.count)")
            .accessibilityIdentifier("spotter.member.photoPosition")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: changePage(by: 1)
                case .decrement: changePage(by: -1)
                @unknown default: break
                }
            }
    }

    private var pageDots: some View {
        HStack(spacing: 5) {
            ForEach(photos) { photo in
                Circle()
                    .fill(photo.slot == selectedSlot ? Color.fwbBrandPrimary : Color.white.opacity(0.55))
                    .frame(width: 6, height: 6)
            }
        }
        .padding(7)
        .background(.black.opacity(0.55), in: Capsule())
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func changePage(by offset: Int) {
        let next = selectedIndex + offset
        if photos.indices.contains(next) { selectedSlot = photos[next].slot }
    }
}

private struct SpotterProfileAvailability: View {
    let schedule: [SpotterAvailabilitySlot]
    let fallback: [String]
    var usesBanner = false
    var lookingFor = ""

    private var hasAvailability: Bool { !schedule.isEmpty || !fallback.isEmpty }

    var body: some View {
        if hasAvailability || !lookingFor.isEmpty {
            if usesBanner {
                VStack(alignment: .leading, spacing: 10) {
                    if hasAvailability {
                        HStack(alignment: .center, spacing: 10) {
                            Image(systemName: "calendar")
                                .font(FWBFont.title3)
                                .foregroundStyle(Color.fwbGoldText)
                                .accessibilityHidden(true)
                            content
                        }
                    }
                    if !lookingFor.isEmpty {
                        if hasAvailability { Divider().accessibilityHidden(true) }
                        SpotterProfileField("Looking for", lookingFor)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.fwbSurfaceRaised, in: .rect(cornerRadius: 14))
            } else {
                content
            }
        }
    }

    @ViewBuilder
    private var content: some View {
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
                    .padding(.horizontal, usesBanner ? 0 : 10)
                    .padding(.vertical, usesBanner ? 0 : 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(usesBanner ? Color.clear : Color.fwbSurfaceRaised, in: .rect(cornerRadius: 8))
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

private struct SpotterProfileCommunityFields: View {
    let details: SpotterProfileDetails
    var showsActivities = true

    var body: some View {
        if let clubs = details.joinedClubs, !clubs.isEmpty {
            SpotterProfileField("Clubs joined", clubs.joined(separator: " · "))
        }
        if showsActivities, let activities = details.activities, !activities.isEmpty {
            SpotterProfileField("Activities", activities)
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

struct SpotterDiscoveryRow<Portrait: View>: View {
    let name: String
    let goal: String?
    let availability: String?
    var professionalKind: SpotterProfessionalKind?
    let action: () -> Void
    @ViewBuilder let portrait: () -> Portrait

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                portrait()
                    .frame(width: 54, height: 54)
                    .clipShape(.rect(cornerRadius: 11))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name)
                        .font(FWBFont.headline)
                        .foregroundStyle(Color.fwbInk)
                    if let professionalKind { SpotterTrainerLabel(kind: professionalKind) }
                    if let goal, !goal.isEmpty { Text(goal) }
                    if let availability, !availability.isEmpty { Text(availability) }
                }
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbMuted)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens this Spotter profile")
    }
}

struct SpotterDemoProfileView: View {
    let example: Example

    static func visibleProfiles(
        excluding hiddenIDs: Set<Int>, gender: SpotterView.PartnerGender, photosOnly: Bool
    ) -> [Example] {
        Example.all.filter {
            !hiddenIDs.contains($0.id)
                && (gender == .everyone || $0.gender == gender)
                && (!photosOnly || $0.image != nil)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(example.name)
                    .font(FWBFont.largeTitle.weight(.bold))
                    .foregroundStyle(Color.fwbInk)
                    .accessibilityAddTraits(.isHeader)
                Self.portrait(example, aspectRatio: 0.94)
                    .clipShape(.rect(cornerRadius: 16))
                SpotterProfileAvailability(schedule: [], fallback: [example.availability],
                                           usesBanner: true, lookingFor: example.lookingFor)
                SpotterProfileField("Training goals", example.focus)
                SpotterProfileField("Training level", example.level)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(FWBLayout.pagePadding)
            .frame(maxWidth: .infinity)
        }
        .background(Color.fwbCanvas.ignoresSafeArea())
        .fwbInlinePageTitle(Text("Demo profile"))
        .toolbarBackground(Color.fwbCanvas, for: .navigationBar)
    }

    static func portrait(_ example: Example, aspectRatio: CGFloat? = nil) -> some View {
        Group {
            if let aspectRatio { Color.fwbSurfaceRaised.aspectRatio(aspectRatio, contentMode: .fit) }
            else { Color.fwbSurfaceRaised }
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
        let gender: SpotterView.PartnerGender?
        let focus: String
        let level: String
        let lookingFor: String
        let availability: String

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
            Example(id: 0, name: "Mateo", gender: .man, focus: "Build strength", level: "Intermediate",
                    lookingFor: "A regular workout buddy", availability: "M · W · F evenings, 6–8 PM"),
            Example(id: 1, name: "Janelle", gender: .woman, focus: "Powerlifting", level: "Intermediate",
                    lookingFor: "A training partner for meet prep", availability: "T · Th mornings, 6:30–8 AM"),
            Example(id: 6, name: "Sofia", gender: .woman, focus: "Improve endurance", level: "Intermediate",
                    lookingFor: "A trail running partner", availability: "Saturday mornings, 7–9 AM"),
            Example(id: 2, name: "Ari", gender: .nonbinary, focus: "Basketball", level: "Intermediate",
                    lookingFor: "Pick-up games and gym sessions", availability: "W · F evenings, 6–8 PM"),
            Example(id: 3, name: "Theo", gender: .man, focus: "Running", level: "Intermediate",
                    lookingFor: "A weekend running partner", availability: "Sa · Su mornings, 8–10 AM"),
            Example(id: 4, name: "Avery", gender: nil, focus: "Mobility", level: "Beginner",
                    lookingFor: "Accountability", availability: "M · W afternoons"),
            Example(id: 5, name: "Jordan", gender: nil, focus: "Full-body strength", level: "Beginner",
                    lookingFor: "A regular workout buddy", availability: "T · Th evenings, 7–8:30 PM")
        ]
    }
}
