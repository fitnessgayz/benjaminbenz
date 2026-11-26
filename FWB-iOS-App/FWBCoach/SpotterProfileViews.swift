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
                    trainingEditor
                    statsEditor(details)
                    errorLabel
                    Button("Save profile", action: save)
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .disabled(isBusy || details.supplements.unicodeScalars.count > 240
                            || details.currentProgram.unicodeScalars.count > 120)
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
            Text("Choose a profile photo and up to three more. Photos appear to others after review.")
                .font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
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
        }
    }

    private var trainingEditor: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Training details").font(FWBFont.headline.bold())
            Picker("Body type", selection: field(\.bodyType)) {
                Text("Prefer not to say").tag("")
                Text("Ectomorph").tag("ectomorph")
                Text("Mesomorph").tag("mesomorph")
                Text("Endomorph").tag("endomorph")
                Text("Mixed").tag("mixed")
            }
            .accessibilityIdentifier("spotter.profile.bodyType")
            TextField("Current program (optional)", text: field(\.currentProgram))
                .textFieldStyle(.roundedBorder)
            TextField("Current supplements (optional)", text: field(\.supplements), axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...3)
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

    private func field(_ keyPath: WritableKeyPath<SpotterProfileDetails, String>) -> Binding<String> {
        Binding(get: { details?[keyPath: keyPath] ?? "" }, set: { details?[keyPath: keyPath] = $0 })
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
            if let photo, photo.status != .approved {
                Text(photo.status == .pending ? "In review" : "Not approved")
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

private struct SpotterPhotoImage: View {
    let store: SpotterStore
    let path: String?
    let name: String
    let aspectRatio: CGFloat
    @State private var photo: UIImage?

    var body: some View {
        Color.fwbSurfaceRaised
            .aspectRatio(aspectRatio, contentMode: .fit)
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
                guard let path, let data = try? await store.profilePhotoData(path: path), !Task.isCancelled else { return }
                photo = UIImage(data: data)
            }
            .onDisappear { photo = nil }
    }
}

struct SpotterMemberProfileView: View {
    let store: SpotterStore
    let member: SpotterMember

    @State private var details: SpotterProfileDetails?
    @State private var selectedPhoto: SpotterPhoto?
    @State private var reportingPhoto: SpotterPhoto?
    @State private var photoNotice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let details, !details.photos.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 4)], spacing: 4) {
                    ForEach(details.photos) { photo in
                        Button { selectedPhoto = photo } label: {
                            SpotterPhotoImage(store: store, path: photo.path, name: member.name, aspectRatio: 1)
                                .clipShape(.rect(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(photo.slot == 0 ? "Open profile photo" : "Open photo \(photo.slot + 1)")
                        .contextMenu {
                            Button("Report photo", systemImage: "flag") { reportingPhoto = photo }
                        }
                    }
                }
                .padding(4)
                .background(.black, in: RoundedRectangle(cornerRadius: 12))
            } else {
                SpotterPortraitTile(store: store, member: member)
                    .frame(maxWidth: 210).clipShape(.rect(cornerRadius: 16))
            }
            if let details {
                if !details.currentProgram.isEmpty { info("Current program", details.currentProgram) }
                if !details.bodyType.isEmpty { info("Body type", details.bodyType.capitalized) }
                if !details.supplements.isEmpty { info("Current supplements", details.supplements) }
                if !details.sharedStats.isEmpty {
                    Text("Shared training stats").font(FWBFont.headline.bold())
                    ForEach(SpotterMetric.allCases, id: \.self) { metric in
                        if let count = details.sharedStats[keyPath: metric.keyPath] {
                            LabeledContent(metric.title, value: count.formatted())
                                .font(FWBFont.subheadline)
                        }
                    }
                }
            }
            if let photoNotice { Text(photoNotice).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted) }
        }
        .task(id: member.id) {
            details = nil
            let fetched = try? await store.profileDetails(memberID: member.id)
            if !Task.isCancelled { details = fetched }
        }
        .sheet(item: $selectedPhoto) { photo in
            NavigationStack {
                SpotterPhotoImage(store: store, path: photo.path, name: member.name, aspectRatio: 1)
                    .frame(maxWidth: 620)
                    .navigationTitle(member.name)
                    .navigationBarTitleDisplayMode(.inline)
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

    private func info(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(FWBFont.subheadline.weight(.semibold))
            Text(value).font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
        }
    }
}

struct SpotterExampleProfilesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selected: Example?
    @State private var page = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Fictional profiles for preview")
                        .font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 138 : 99), spacing: 4)], spacing: 4) {
                        ForEach(Example.all) { example in
                            Button {
                                page = example.id
                                selected = example
                            } label: {
                                examplePortrait(example)
                                    .overlay(alignment: .bottomLeading) {
                                        Text(example.name).font(.subheadline.bold()).foregroundStyle(.white)
                                            .padding(9)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(.black.opacity(0.75))
                                    }
                                    .clipShape(.rect(cornerRadius: 9))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Preview \(example.name)’s profile")
                        }
                    }
                    .padding(4)
                    .background(.black, in: RoundedRectangle(cornerRadius: 12))
                }
                .frame(maxWidth: 600)
                .padding(FWBLayout.pagePadding)
                .frame(maxWidth: .infinity)
            }
            .background(Color.fwbCanvas.ignoresSafeArea())
            .navigationTitle("Sample profiles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $selected) { _ in
                NavigationStack {
                    TabView(selection: $page) {
                        ForEach(Example.all) { example in
                            ScrollView {
                                VStack(alignment: .leading, spacing: 13) {
                                    examplePortrait(example).clipShape(.rect(cornerRadius: 18))
                                    Text(example.name).font(FWBFont.title.bold())
                                    Text(example.focus).font(FWBFont.headline).foregroundStyle(Color.fwbHeading)
                                    Text(example.about).font(FWBFont.body).foregroundStyle(Color.fwbMuted)
                                }
                                .frame(maxWidth: 470).padding(.horizontal, 20).padding(.bottom, 44)
                                .frame(maxWidth: .infinity)
                            }
                            .tag(example.id)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .always))
                    .navigationTitle("Sample profile")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Close") { selected = nil } }
                    }
                }
            }
        }
    }

    private func examplePortrait(_ example: Example) -> some View {
        Color.fwbSurfaceRaised.aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image = example.image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    Text(example.name.prefix(1)).font(.largeTitle.bold()).foregroundStyle(Color.fwbMuted)
                }
            }
            .accessibilityHidden(true)
    }

    private struct Example: Identifiable {
        let id: Int
        let name: String
        let focus: String
        let about: String

        var image: UIImage? {
            let portraits = Self.portraits
            guard portraits.indices.contains(id) else { return nil }
            return portraits[id]
        }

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
                    about: "I’m on a four-day strength split and usually train after work."),
            Example(id: 1, name: "Janelle", focus: "Powerlifting · Mornings",
                    about: "I’m getting ready for my first meet and looking for an early-morning training partner."),
            Example(id: 2, name: "Ari", focus: "Basketball · Evenings",
                    about: "I mix pickup games with two full-body gym sessions each week."),
            Example(id: 3, name: "Theo", focus: "Running · Weekends",
                    about: "I’m building up to a half marathon and do a strength session on Saturdays."),
            Example(id: 4, name: "Avery", focus: "Mobility · Weekdays",
                    about: "I’m working on consistency and prefer a slower-paced session."),
            Example(id: 5, name: "Jordan", focus: "Full body · Evenings",
                    about: "I’m following a beginner program and looking for someone to train with after work.")
        ]
    }
}
