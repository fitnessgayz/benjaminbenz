import Combine
import Foundation
import HealthKit

enum AppleHealthNutritionNutrient: CaseIterable, Sendable {
    case calories, protein, carbohydrate, fat
}

struct AppleHealthNutritionSource: Identifiable, Equatable, Sendable {
    /// HealthKit's exact source bundle identifier. Display names are not identities.
    let id: String
    let name: String
}

struct AppleHealthNutritionDay: Identifiable, Equatable, Sendable {
    let date: Date
    var calories: Double?
    var proteinGrams: Double?
    var carbohydrateGrams: Double?
    var fatGrams: Double?

    var id: Date { date }

    var hasData: Bool {
        [calories, proteinGrams, carbohydrateGrams, fatGrams].contains { $0 != nil }
    }

    fileprivate mutating func add(_ amount: Double, nutrient: AppleHealthNutritionNutrient) {
        let keyPath: WritableKeyPath<AppleHealthNutritionDay, Double?> = switch nutrient {
        case .calories: \.calories
        case .protein: \.proteinGrams
        case .carbohydrate: \.carbohydrateGrams
        case .fat: \.fatGrams
        }
        let total = (self[keyPath: keyPath] ?? 0) + amount
        if total.isFinite { self[keyPath: keyPath] = total }
    }
}

struct AppleHealthNutritionSample: Equatable, Sendable {
    let source: AppleHealthNutritionSource
    let date: Date
    let nutrient: AppleHealthNutritionNutrient
    let amount: Double
}

struct AppleHealthNutritionSnapshot: Equatable, Sendable {
    let sources: [AppleHealthNutritionSource]
    private let daysBySource: [String: [AppleHealthNutritionDay]]

    func days(for sourceID: String) -> [AppleHealthNutritionDay] {
        daysBySource[sourceID] ?? []
    }

    static func dayStarts(asOf date: Date, calendar: Calendar, dayCount: Int = 7) -> [Date] {
        let today = calendar.startOfDay(for: date)
        return (0..<min(7, max(1, dayCount))).compactMap {
            calendar.date(byAdding: .day, value: -$0, to: today)
        }
    }

    static func aggregate(
        _ samples: [AppleHealthNutritionSample], asOf date: Date, calendar: Calendar = .current, dayCount: Int = 7
    ) -> Self {
        let days = dayStarts(asOf: date, calendar: calendar, dayCount: dayCount)
        let dates = Set(days)
        var totals: [String: [Date: AppleHealthNutritionDay]] = [:]
        var sourceNames: [String: AppleHealthNutritionSource] = [:]
        for sample in samples {
            guard !sample.source.id.isEmpty, sample.amount.isFinite, sample.amount >= 0 else { continue }
            let day = calendar.startOfDay(for: sample.date)
            guard dates.contains(day) else { continue }
            sourceNames[sample.source.id] = sourceNames[sample.source.id] ?? sample.source
            totals[sample.source.id, default: [:]][day, default: AppleHealthNutritionDay(date: day)]
                .add(sample.amount, nutrient: sample.nutrient)
        }
        let sources = sourceNames.values.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        return Self(sources: sources, daysBySource: totals.mapValues { sourceDays in
            days.map { sourceDays[$0] ?? AppleHealthNutritionDay(date: $0) }
        })
    }
}

@MainActor
protocol AppleHealthNutritionReading {
    var isAvailable: Bool { get }
    func requestAccess() async throws
    func read(from start: Date, until end: Date) async throws -> [AppleHealthNutritionSample]
}

/// Nutrition samples stay in memory. Only the opt-in and explicit source
/// choice are stored as account-scoped device preferences.
@MainActor
final class AppleHealthNutritionStore: ObservableObject {
    enum Status: Equatable {
        case idle, requestingAccess, loading, ready, unavailable, failed
    }

    @Published private(set) var status: Status
    @Published private(set) var isConnected: Bool
    @Published private(set) var sources: [AppleHealthNutritionSource] = []
    @Published private(set) var selectedSourceID: String?
    @Published private(set) var days: [AppleHealthNutritionDay] = []

    private let reader: any AppleHealthNutritionReading
    private let calendar: Calendar
    private let dayCount: Int
    private let defaults: UserDefaults
    private let preferenceKey: String?
    private var preferredSourceID: String?
    private var requestID = UUID()
    private var snapshot: AppleHealthNutritionSnapshot?

    init(
        accountID: UUID? = nil, dayCount: Int = 7, reader: (any AppleHealthNutritionReading)? = nil,
        calendar: Calendar = .autoupdatingCurrent, defaults: UserDefaults = .standard
    ) {
        let reader = reader ?? AppleHealthNutritionReader()
        self.reader = reader
        self.calendar = calendar
        self.dayCount = min(7, max(1, dayCount))
        self.defaults = defaults
        let key = accountID.map { "fwb.apple-health-nutrition.opt-in.v1.\($0.uuidString.lowercased())" }
        preferenceKey = key
        let optedIn = reader.isAvailable && (key.map { defaults.bool(forKey: $0) } ?? false)
        isConnected = optedIn
        preferredSourceID = optedIn ? key.flatMap { defaults.string(forKey: $0 + ".source") } : nil
        status = reader.isAvailable ? .idle : .unavailable
    }

    func requestAccessAndLoad() async {
        await load(requestingAccess: true)
    }

    func refresh() async {
        guard isConnected else { return }
        if let preferenceKey {
            guard defaults.bool(forKey: preferenceKey) else {
                clearConnection()
                return
            }
            preferredSourceID = defaults.string(forKey: preferenceKey + ".source")
        }
        await load(requestingAccess: false)
    }

    func selectSource(_ id: String) {
        guard snapshot?.sources.contains(where: { $0.id == id }) == true else { return }
        preferredSourceID = id
        if let preferenceKey { defaults.set(id, forKey: preferenceKey + ".source") }
        displaySource(id)
    }

    func disconnect() {
        if let preferenceKey {
            defaults.removeObject(forKey: preferenceKey)
            defaults.removeObject(forKey: preferenceKey + ".source")
        }
        clearConnection()
    }

    private func clearConnection() {
        requestID = UUID()
        isConnected = false
        preferredSourceID = nil
        snapshot = nil
        sources = []
        selectedSourceID = nil
        days = []
        status = reader.isAvailable ? .idle : .unavailable
    }

    private func load(requestingAccess: Bool) async {
        guard status != .requestingAccess, status != .loading else { return }
        guard reader.isAvailable else {
            status = .unavailable
            return
        }
        let request = UUID()
        requestID = request
        status = requestingAccess ? .requestingAccess : .loading
        do {
            if requestingAccess {
                try await reader.requestAccess()
                try Task.checkCancellation()
                guard requestID == request else { return }
                // HealthKit does not disclose which read permissions the user granted.
                // Persist the person's choice to display Apple Health nutrition.
                isConnected = true
                if let preferenceKey { defaults.set(true, forKey: preferenceKey) }
                status = .loading
            }
            let now = Date()
            let days = AppleHealthNutritionSnapshot.dayStarts(asOf: now, calendar: calendar, dayCount: dayCount)
            guard let start = days.last, let today = days.first,
                  let end = calendar.date(byAdding: .day, value: 1, to: today) else {
                throw AppleHealthNutritionReadError.invalidDateWindow
            }
            let samples = try await reader.read(from: start, until: end)
            try Task.checkCancellation()
            guard requestID == request else { return }
            if let preferenceKey, !defaults.bool(forKey: preferenceKey) {
                clearConnection()
                return
            }
            let result = AppleHealthNutritionSnapshot.aggregate(samples, asOf: now, calendar: calendar, dayCount: dayCount)
            snapshot = result
            sources = result.sources
            if let preferredSourceID, sources.contains(where: { $0.id == preferredSourceID }) {
                displaySource(preferredSourceID)
            } else if sources.count == 1, let source = sources.first {
                displaySource(source.id)
            } else {
                displaySource(nil)
            }
            status = .ready
        } catch is CancellationError {
            guard requestID == request else { return }
            status = snapshot == nil ? .idle : .ready
        } catch {
            guard requestID == request else { return }
            snapshot = nil
            sources = []
            selectedSourceID = nil
            days = []
            status = .failed
        }
    }

    private func displaySource(_ id: String?) {
        selectedSourceID = id
        days = id.flatMap { snapshot?.days(for: $0) } ?? []
    }
}

private enum AppleHealthNutritionReadError: Error {
    case invalidDateWindow, tooManySamples
}

@MainActor
private final class AppleHealthNutritionReader: AppleHealthNutritionReading {
    private let healthStore = HKHealthStore()
    private let maximumSamples = 10_000

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    func requestAccess() async throws {
        let types: Set<HKObjectType> = Set(AppleHealthNutritionNutrient.allCases.map { quantityType(for: $0) })
        try await healthStore.requestAuthorization(toShare: [], read: types)
    }

    func read(from start: Date, until end: Date) async throws -> [AppleHealthNutritionSample] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        async let calories = samples(for: .calories, predicate: predicate)
        async let protein = samples(for: .protein, predicate: predicate)
        async let carbohydrate = samples(for: .carbohydrate, predicate: predicate)
        async let fat = samples(for: .fat, predicate: predicate)
        return try await calories + protein + carbohydrate + fat
    }

    private func samples(for nutrient: AppleHealthNutritionNutrient, predicate: NSPredicate) async throws -> [AppleHealthNutritionSample] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: quantityType(for: nutrient), predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: maximumSamples + 1
        )
        let records: [HKQuantitySample]
        do {
            records = try await descriptor.result(for: healthStore)
        } catch let error as HKError where error.code == .errorAuthorizationDenied || error.code == .errorAuthorizationNotDetermined {
            // Missing access to a single nutrient should not hide the readable ones.
            return []
        }
        guard records.count <= maximumSamples else { throw AppleHealthNutritionReadError.tooManySamples }
        let unit: HKUnit = nutrient == .calories ? .kilocalorie() : .gram()
        return records.map { record in
            let source = record.sourceRevision.source
            let name = source.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return AppleHealthNutritionSample(
                source: .init(id: source.bundleIdentifier, name: name.isEmpty ? source.bundleIdentifier : name),
                date: record.startDate, nutrient: nutrient, amount: record.quantity.doubleValue(for: unit)
            )
        }
    }

    private func quantityType(for nutrient: AppleHealthNutritionNutrient) -> HKQuantityType {
        let identifier: HKQuantityTypeIdentifier = switch nutrient {
        case .calories: .dietaryEnergyConsumed
        case .protein: .dietaryProtein
        case .carbohydrate: .dietaryCarbohydrates
        case .fat: .dietaryFatTotal
        }
        return HKQuantityType(identifier)
    }
}
