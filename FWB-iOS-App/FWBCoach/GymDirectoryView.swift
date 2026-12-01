import CoreLocation
import MapKit
import PhotosUI
import Supabase
import SwiftUI
import UIKit

private struct GymCoordinates: Equatable {
    let latitude: Double
    let longitude: Double
}

@MainActor
private final class GymLocationProvider: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var coordinates: GymCoordinates?
    @Published var error: String?
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
    }

    func request() {
        error = nil
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            manager.requestLocation()
        } else {
            error = "Allow location access in iPhone Settings to search nearby gyms."
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        let authorized = status == .authorizedWhenInUse || status == .authorizedAlways
        if authorized {
            Task { @MainActor [weak self] in self?.manager.requestLocation() }
        } else if status == .denied || status == .restricted {
            Task { @MainActor [weak self] in self?.error = "Allow location access in iPhone Settings to search nearby gyms." }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        let latitude = location.coordinate.latitude
        let longitude = location.coordinate.longitude
        Task { @MainActor [weak self] in self?.coordinates = GymCoordinates(latitude: latitude, longitude: longitude) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in self?.error = "Could not get your location. Try again." }
    }
}

private struct GymPlace: Identifiable, Decodable {
    let id: UUID
    let source: String
    let osmType: String?
    let osmID: Int64?
    let kind: String
    let name: String
    let latitude: Double
    let longitude: Double
    let address: String?
    let distanceKm: Double?

    enum CodingKeys: String, CodingKey {
        case id, source, kind, name, latitude, longitude, address
        case osmType = "osm_type", osmID = "osm_id", distanceKm = "distance_km"
    }
}

private struct GymSearchResult: Decodable {
    let places: [GymPlace]
    let stale: Bool
}

private struct GymReview: Identifiable, Decodable {
    let id: UUID
    let rating: Int
    let body: String
    let nickname: String
    let avatarID: String
    let isMine: Bool
    let photoPaths: [String]

    enum CodingKeys: String, CodingKey {
        case id, rating, body, nickname
        case avatarID = "avatar_id", isMine = "is_mine", photoPaths = "photo_paths"
    }
}

private struct GymReviewPayload: Encodable {
    let gym_id: UUID
    let user_id: UUID
    let rating: Int
    let body: String
    let updated_at: Date
}

private struct GymPhotoPayload: Encodable {
    let gym_id: UUID
    let user_id: UUID
    let storage_path: String
}

private struct GymPlacePayload: Encodable {
    let source = "client"
    let kind: String
    let name: String
    let latitude: Double
    let longitude: Double
    let address: String
    let created_by: UUID
}

enum GymReviewPhotoEncoder {
    /// Decode pixels and make a fresh JPEG instead of uploading source bytes,
    /// which may contain location or camera metadata.
    static func jpegData(from source: Data) -> Data? {
        UIImage(data: source)?.jpegData(compressionQuality: 0.72)
    }
}

struct GymDirectoryView: View {
    let onSelect: ((String) -> Void)?

    init(onSelect: ((String) -> Void)? = nil) { self.onSelect = onSelect }

    @Environment(\.dismiss) private var dismiss
    @StateObject private var location = GymLocationProvider()
    @State private var places: [GymPlace] = []
    @State private var selected: GymPlace?
    @State private var reviews: [GymReview] = []
    @State private var photoURLs: [String: URL] = [:]
    @State private var hotelsOnly = false
    @State private var searchAddress = ""
    @State private var searching = false
    @State private var saving = false
    @State private var resolvingAddress = false
    @State private var message = "Search near your location, address, or ZIP code. Your search location is not saved."
    @State private var rating = 0
    @State private var reviewText = ""
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var isConfirmingReviewDelete = false
    @State private var addedName = ""
    @State private var addedAddress = ""
    @State private var addedKind = "gym"
    @State private var resolvedAddress: String?
    @State private var resolvedCoordinates: GymCoordinates?

    private let client = AppConfiguration.supabase

    private var shownPlaces: [GymPlace] {
        places.filter { !hotelsOnly || $0.kind == "hotel_gym" }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Find gyms and hotels with mapped gyms, then add reviews and photos.")
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                    TextField("Address or ZIP code", text: $searchAddress)
                        .textContentType(.fullStreetAddress)
                        .submitLabel(.search)
                        .onSubmit { Task { await searchByAddress() } }
                        .accessibilityIdentifier("gym.search.address")
                    Button { Task { await searchByAddress() } } label: {
                        Label(searching ? "Searching…" : "Search address or ZIP", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .disabled(searching || searchAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("gym.search.submit")
                    Button { location.request() } label: {
                        Label(searching ? "Searching…" : "Search near me", systemImage: "location")
                    }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    .disabled(searching)
                    if let error = location.error {
                        Text(error).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
                    }
                    Toggle("Hotels with gyms only", isOn: $hotelsOnly)
                    Text(message)
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                        .accessibilityAddTraits(.updatesFrequently)
                    ForEach(shownPlaces) { place in
                        Button { Task { await select(place) } } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(place.name).font(FWBFont.headline)
                                    Text(place.kind == "hotel_gym" ? "Hotel with gym" : "Gym")
                                        .font(FWBFont.footnote)
                                    if let address = place.address { Text(address).font(FWBFont.footnote) }
                                }
                                Spacer()
                                Text(String(format: "%.1f km", place.distanceKm ?? 0)).font(FWBFont.footnote)
                                Image(systemName: "chevron.right")
                            }
                            .foregroundStyle(Color.fwbWarmWhite)
                            .padding(14)
                            .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                    DisclosureGroup("Can’t find a gym? Add it here") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Add a public gym or hotel using its street address. Its approximate map location and address are visible to other signed-in clients.")
                                .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                            TextField("Gym or hotel name", text: $addedName)
                                .textInputAutocapitalization(.words)
                                .accessibilityIdentifier("gym.add.name")
                            TextField("Street address, city, state, ZIP", text: $addedAddress)
                                .textContentType(.fullStreetAddress)
                                .textInputAutocapitalization(.words)
                                .onChange(of: addedAddress) { _, _ in
                                    resolvedAddress = nil
                                    resolvedCoordinates = nil
                                }
                                .accessibilityIdentifier("gym.add.address")
                            Picker("Place type", selection: $addedKind) {
                                Text("Gym").tag("gym")
                                Text("Hotel with gym").tag("hotel_gym")
                            }
                            Button(resolvingAddress ? "Finding address…" : "Verify address") {
                                Task { await resolveAddedAddress() }
                            }
                            .disabled(resolvingAddress || saving || addedAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            if let resolvedAddress {
                                Text("Matched address: \(resolvedAddress)")
                                    .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                            }
                            Button("Add gym") { Task { await addPlace() } }
                                .buttonStyle(FWBPrimaryButtonStyle())
                                .disabled(addedName.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 ||
                                          resolvedCoordinates == nil || saving || resolvingAddress)
                                .accessibilityIdentifier("gym.add.submit")
                        }
                        .padding(.top, 8)
                    }
                    Link("Place data © OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                        .font(FWBFont.footnote)
                }
                .padding()
            }
            .background(Color.fwbBackground)
            .navigationTitle("Nearby gyms")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $selected) { place in placeDetail(place) }
            .onChange(of: location.coordinates) { _, coordinates in
                guard let coordinates else { return }
                Task { await search(coordinates, label: "near you") }
            }
        }
    }

    @ViewBuilder
    private func placeDetail(_ place: GymPlace) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(place.kind == "hotel_gym" ? "Hotel with gym" : "Gym")
                        .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                    if let onSelect {
                        Button("Use this gym for workout") {
                            onSelect(place.name)
                            selected = nil
                            dismiss()
                        }
                        .buttonStyle(FWBPrimaryButtonStyle())
                    }
                    if place.source == "osm", let type = place.osmType, let id = place.osmID,
                       let url = URL(string: "https://www.openstreetmap.org/\(type)/\(id)") {
                        Link("View on OpenStreetMap", destination: url)
                    }
                    Text("Client reviews").font(FWBFont.headline)
                    if reviews.isEmpty { Text("No reviews yet.").foregroundStyle(Color.fwbMuted) }
                    ForEach(reviews) { review in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(CommunityAvatar.emoji(for: review.avatarID))
                                Text(review.nickname).font(FWBFont.subheadline.weight(.bold))
                                Spacer()
                                Text(String(repeating: "★", count: review.rating)).foregroundStyle(Color.fwbGoldText)
                            }
                            Text(review.body)
                            ScrollView(.horizontal) {
                                HStack(spacing: 8) {
                                    ForEach(review.photoPaths, id: \.self) { path in
                                        if let url = photoURLs[path] {
                                            AsyncImage(url: url) { image in image.resizable().scaledToFill() }
                                                placeholder: { Color.fwbSurface }
                                                .frame(width: 110, height: 110).clipped().clipShape(RoundedRectangle(cornerRadius: 8))
                                        }
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 12))
                    }
                    Text("Leave a review").font(FWBFont.headline)
                    Text(message).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                    Picker("Rating", selection: $rating) {
                        Text("Choose stars").tag(0)
                        ForEach(1...5, id: \.self) { value in Text("\(value) stars").tag(value) }
                    }
                    TextField("What should other clients know?", text: $reviewText, axis: .vertical)
                        .lineLimit(3...7)
                    PhotosPicker(selection: $selectedPhotos, maxSelectionCount: 3, matching: .images) {
                        Label("Add up to 3 photos", systemImage: "photo.on.rectangle")
                    }
                    Button("Save review") { Task { await saveReview(place) } }
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .disabled(rating == 0 || reviewText.trimmingCharacters(in: .whitespacesAndNewlines).count < 5 || saving)
                    if reviews.contains(where: \.isMine) {
                        Button("Delete my review and photos", role: .destructive) { isConfirmingReviewDelete = true }
                            .disabled(saving)
                    }
                    Text("Reviews and photos are visible to signed-in GRUNTR clients by nickname and avatar.")
                        .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                }
                .padding()
            }
            .background(Color.fwbBackground)
            .navigationTitle(place.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { selected = nil } } }
            .confirmationDialog("Delete your review and photos?", isPresented: $isConfirmingReviewDelete) {
                Button("Delete review and photos", role: .destructive) { Task { await deleteReview(place) } }
            }
        }
    }

    private func mapAddress(_ query: String) async throws -> MKMapItem? {
        let request = MKLocalSearch.Request(naturalLanguageQuery: query)
        request.resultTypes = .address
        return try await MKLocalSearch(request: request).start().mapItems.first
    }

    private func searchByAddress() async {
        let query = searchAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !searching else { return }
        searching = true
        message = "Finding \(query)…"
        defer { searching = false }
        do {
            guard let item = try await mapAddress(query) else {
                message = "Address or ZIP code not found. Try a more complete location."
                return
            }
            let coordinate = item.placemark.coordinate
            await loadPlaces(near: GymCoordinates(latitude: coordinate.latitude, longitude: coordinate.longitude),
                             label: "near \(query)")
        } catch {
            message = "Could not find that address or ZIP code. Try again."
        }
    }

    private func search(_ coordinates: GymCoordinates, label: String) async {
        guard !searching else { return }
        searching = true
        message = "Searching gyms \(label)…"
        defer { searching = false }
        await loadPlaces(near: coordinates, label: label)
    }

    private func loadPlaces(near coordinates: GymCoordinates, label: String) async {
        do {
            let body: [String: AnyJSON] = ["latitude": .double(coordinates.latitude), "longitude": .double(coordinates.longitude)]
            let response: GymSearchResult = try await client.functions.invoke("gym-search",
                options: FunctionInvokeOptions(body: body, timeoutInterval: 20))
            places = response.places
            message = "\(places.count) gyms found \(label)\(response.stale ? " (cached results)" : "")."
        } catch {
            message = "Gym search is unavailable right now. Try again shortly."
        }
    }

    private func resolveAddedAddress() async {
        let query = addedAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !resolvingAddress else { return }
        resolvingAddress = true
        defer { resolvingAddress = false }
        do {
            guard let item = try await mapAddress(query),
                  item.placemark.subThoroughfare != nil,
                  item.placemark.thoroughfare != nil else {
                message = "Enter a complete street address. A ZIP code alone cannot locate a gym precisely."
                return
            }
            guard addedAddress.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
            let coordinate = item.placemark.coordinate
            resolvedCoordinates = GymCoordinates(latitude: coordinate.latitude, longitude: coordinate.longitude)
            resolvedAddress = String((item.placemark.title ?? query).prefix(300))
            message = "Address verified. Review the match, then add the gym."
        } catch {
            message = "Could not verify that street address. Try a more complete address."
        }
    }

    private func select(_ place: GymPlace) async {
        selected = place
        await loadReviews(place)
    }

    private func loadReviews(_ place: GymPlace) async {
        do {
            let rows: [GymReview] = try await client.rpc("gym_reviews_for_place", params: ["p_gym_id": place.id.uuidString]).execute().value
            guard selected?.id == place.id else { return }
            reviews = rows
            if let mine = rows.first(where: \.isMine) {
                rating = mine.rating
                reviewText = mine.body
            } else { rating = 0; reviewText = "" }
            photoURLs = [:]
            for path in rows.flatMap(\.photoPaths) {
                if let url = try? await client.storage.from("gym-review-photos").createSignedURL(path: path, expiresIn: 3600) {
                    photoURLs[path] = url
                }
            }
        } catch { message = "Could not load reviews." }
    }

    private func saveReview(_ place: GymPlace) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let user = try await client.auth.user()
            let existingPhotos = reviews.first(where: \.isMine)?.photoPaths.count ?? 0
            guard existingPhotos + selectedPhotos.count <= 3 else {
                message = "A review can have up to 3 photos."
                return
            }
            let payload = GymReviewPayload(gym_id: place.id, user_id: user.id, rating: rating,
                body: String(reviewText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1200)), updated_at: Date())
            try await client.from("gym_reviews").upsert(payload, onConflict: "gym_id,user_id").execute()
            for item in selectedPhotos {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let jpeg = GymReviewPhotoEncoder.jpegData(from: data),
                      jpeg.count <= 5 * 1024 * 1024 else {
                    throw NSError(domain: "GymPhoto", code: 1, userInfo: [NSLocalizedDescriptionKey: "Choose a smaller photo."])
                }
                let path = "\(UUID().uuidString.lowercased()).jpg"
                try await client.storage.from("gym-review-photos").upload(path, data: jpeg,
                    options: FileOptions(contentType: "image/jpeg", upsert: false))
                do {
                    try await client.from("gym_review_photos").insert(
                        GymPhotoPayload(gym_id: place.id, user_id: user.id, storage_path: path)).execute()
                } catch {
                    _ = try? await client.storage.from("gym-review-photos").remove(paths: [path])
                    throw error
                }
            }
            selectedPhotos = []
            message = "Review saved."
            await loadReviews(place)
        } catch {
            message = "Review or photo could not be saved: \(error.localizedDescription)"
        }
    }

    private func addPlace() async {
        guard let coordinates = resolvedCoordinates, let address = resolvedAddress, !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let user = try await client.auth.user()
            // Client suggestions use the same coarse grid enforced by the
            // backend. Do not save the device's precise coordinates as a place.
            let approximateLatitude = (coordinates.latitude * 100).rounded() / 100
            let approximateLongitude = (coordinates.longitude * 100).rounded() / 100
            let payload = GymPlacePayload(kind: addedKind,
                name: String(addedName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180)),
                latitude: approximateLatitude, longitude: approximateLongitude,
                address: address, created_by: user.id)
            let place: GymPlace = try await client.from("gym_places").insert(payload)
                .select("id,source,osm_type,osm_id,kind,name,latitude,longitude,address")
                .single().execute().value
            places.insert(place, at: 0)
            addedName = ""
            addedAddress = ""
            resolvedAddress = nil
            resolvedCoordinates = nil
            message = "Gym added."
            await select(place)
        } catch {
            message = "Could not add gym. Try again."
        }
    }

    private func deleteReview(_ place: GymPlace) async {
        guard let mine = reviews.first(where: \.isMine), !saving else { return }
        saving = true
        defer { saving = false }
        do {
            let user = try await client.auth.user()
            if !mine.photoPaths.isEmpty {
                _ = try await client.storage.from("gym-review-photos").remove(paths: mine.photoPaths)
                try await client.from("gym_review_photos").delete()
                    .eq("gym_id", value: place.id.uuidString)
                    .eq("user_id", value: user.id.uuidString).execute()
            }
            try await client.from("gym_reviews").delete()
                .eq("gym_id", value: place.id.uuidString)
                .eq("user_id", value: user.id.uuidString).execute()
            message = "Review and photos deleted."
            await loadReviews(place)
        } catch {
            message = "Could not delete review and photos. Try again."
        }
    }
}
