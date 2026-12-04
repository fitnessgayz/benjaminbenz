import CoreLocation
import SwiftUI

struct SpotterTrainingZIPField: View {
    @Binding var zip: String
    let accessibilityID: String
    @StateObject private var location = SpotterTrainingLocation()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button("Use my location", systemImage: "location") {
                location.request()
            }
            .buttonStyle(FWBSecondaryButtonStyle())
            .disabled(location.state == .locating)
            .accessibilityIdentifier("spotter.trainingZIP.useLocation")

            if let message = location.state.message {
                Text(message)
                    .font(FWBFont.subheadline)
                    .foregroundStyle(.secondary)
            }

            TextField("Training ZIP code", text: $zip)
                .keyboardType(.numberPad)
                .textContentType(.postalCode)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier(accessibilityID)
        }
        .onChange(of: location.state) { _, state in
            if case let .suggested(suggestion) = state { zip = suggestion }
        }
        .onChange(of: zip) { _, value in
            if location.state != .suggested(value) { location.cancel() }
        }
        .onDisappear { location.cancel() }
    }
}

@MainActor
private final class SpotterTrainingLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum State: Equatable {
        case idle, locating, suggested(String), failed(String)

        var message: String? {
            switch self {
            case .idle: nil
            case .locating: "Finding your training area…"
            case .suggested(let zip): "Suggested ZIP: \(zip). Change it if you train somewhere else."
            case .failed(let message): message
            }
        }
    }

    @Published private(set) var state = State.idle
    private lazy var manager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.delegate = self
        return manager
    }()
    private var waitingForPermission = false
    private var lookupTask: Task<Void, Never>?
    private var locationTimeout: Task<Void, Never>?

    func request() {
        guard state != .locating else { return }
        state = .locating
        if manager.authorizationStatus == .notDetermined {
            waitingForPermission = true
            manager.requestWhenInUseAuthorization()
        } else {
            handleAuthorization(manager.authorizationStatus)
        }
    }

    func cancel() {
        guard state != .idle else { return }
        reset(to: .idle)
    }

    private func reset(to next: State) {
        waitingForPermission = false
        lookupTask?.cancel()
        lookupTask = nil
        locationTimeout?.cancel()
        locationTimeout = nil
        manager.stopUpdatingLocation()
        state = next
    }

    private func handleAuthorization(_ status: CLAuthorizationStatus) {
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
            locationTimeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(12))
                guard !Task.isCancelled else { return }
                self?.reset(to: .failed("Couldn’t get your location. Try again or enter your training ZIP."))
            }
        case .notDetermined:
            break
        default:
            reset(to: .failed("Location access is off. Enter your training ZIP instead."))
        }
    }

    private func received(latitude: Double, longitude: Double, accuracy: Double) {
        guard state == .locating, !waitingForPermission, lookupTask == nil else { return }
        locationTimeout?.cancel()
        locationTimeout = nil
        guard latitude.isFinite, abs(latitude) <= 90, longitude.isFinite, abs(longitude) <= 180,
              accuracy.isFinite, (0...10_000).contains(accuracy) else {
            reset(to: .failed("Couldn’t narrow down your training area. Enter your training ZIP instead."))
            return
        }

        lookupTask = Task { [weak self] in
            let result: State
            do {
                if let zip = try await SpotterZIPReference.suggest(latitude: latitude, longitude: longitude) {
                    result = .suggested(zip)
                } else {
                    result = .failed("Couldn’t find a nearby U.S. training ZIP. You can enter it manually.")
                }
            } catch {
                result = .failed("ZIP lookup is unavailable. Enter your training ZIP instead.")
            }
            guard !Task.isCancelled else { return }
            self?.reset(to: result)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self, waitingForPermission, status != .notDetermined else { return }
            waitingForPermission = false
            handleAuthorization(status)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        let latitude = location.coordinate.latitude
        let longitude = location.coordinate.longitude
        let accuracy = location.horizontalAccuracy
        Task { @MainActor [weak self] in
            self?.received(latitude: latitude, longitude: longitude, accuracy: accuracy)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self, state == .locating, !waitingForPermission, lookupTask == nil else { return }
            reset(to: .failed("Couldn’t get your location. Try again or enter your training ZIP."))
        }
    }
}

enum SpotterZIPReference {
    private static let url = URL(string: "https://gruntr.app/js/data/spotter-zcta-2025.txt")!

    static func suggest(latitude: Double, longitude: Double) async throws -> String? {
        // Coordinates are matched on-device. The request only downloads public ZIP reference points.
        let request = URLRequest(url: url, timeoutInterval: 10)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return nearest(in: String(decoding: data, as: UTF8.self), latitude: latitude, longitude: longitude)
    }

    static func nearest(in points: String, latitude: Double, longitude: Double) -> String? {
        let maximumDistanceKm = 25.0
        let radians = Double.pi / 180
        let latitudeCosine = cos(latitude * radians)
        var closestDistance = pow(sin(maximumDistanceKm / (2 * 6_371)), 2)
        var closestZIP: String?
        for row in points.split(separator: "\n") {
            let values = row.split(separator: "|")
            guard values.count == 3,
                  let pointLatitude = Double(values[1]),
                  abs(pointLatitude - latitude) <= maximumDistanceKm / 110,
                  let pointLongitude = Double(values[2]) else { continue }
            let latitudeSine = sin((pointLatitude - latitude) * radians / 2)
            let longitudeSine = sin((pointLongitude - longitude) * radians / 2)
            let distance = latitudeSine * latitudeSine
                + latitudeCosine * cos(pointLatitude * radians) * longitudeSine * longitudeSine
            if distance < closestDistance {
                closestZIP = String(values[0])
                closestDistance = distance
            }
        }
        return closestZIP
    }
}
