import Foundation
import HealthKit
import Combine

@MainActor
protocol AppleHealthImportReading {
    var isAvailable: Bool { get }
    func requestAccess(to categories: Set<AppleHealthImportCategory>) async throws
    func read(categories: Set<AppleHealthImportCategory>, now: Date) async throws -> AppleHealthImportSnapshot
    func setBackgroundWorkoutDelivery(enabled: Bool) async throws
    func observe(categories: Set<AppleHealthImportCategory>, changed: @escaping @MainActor () async -> Void)
    func stopObserving()
}

extension AppleHealthImportReading {
    func setBackgroundWorkoutDelivery(enabled: Bool) async throws {}
}

enum AppleHealthImportError: Error { case unavailable, tooManySamples, wrongAccount, invalidSelection, backgroundDeliveryFailed }

/// Finishes every HealthKit delivery once, including cancellation and a stalled sync.
/// Pending sync state belongs to the store so a timed-out delivery can retry later.
@MainActor
final class AppleHealthObserverDelivery {
    private var completion: (() -> Void)?
    private let timeoutNanoseconds: UInt64
    private var processingTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?

    init(timeoutNanoseconds: UInt64 = 20_000_000_000, completion: @escaping () -> Void) {
        self.timeoutNanoseconds = timeoutNanoseconds
        self.completion = completion
    }

    func start(operation: @escaping @MainActor () async -> Void) {
        guard completion != nil, processingTask == nil else { return }
        processingTask = Task { @MainActor in
            defer { self.finish() }
            guard !Task.isCancelled else { return }
            await operation()
        }
        timeoutTask = Task { @MainActor [timeoutNanoseconds] in
            do { try await Task.sleep(nanoseconds: timeoutNanoseconds) }
            catch { return }
            self.cancel()
        }
    }

    func cancel() {
        processingTask?.cancel()
        finish()
    }

    private func finish() {
        guard let completion else { return }
        self.completion = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        processingTask = nil
        completion()
    }
}

/// HealthKit never reveals read authorization status. An empty result means either
/// no readable samples or permission was withheld; neither is rendered as zero.
@MainActor
final class AppleHealthImportReader: AppleHealthImportReading {
    private let healthStore: HKHealthStore
    private var observers: [HKObserverQuery] = []
    private var observationGeneration = UUID()
    private var deliveries: [UUID: AppleHealthObserverDelivery] = [:]
    private var backgroundDeliveryTask: Task<Void, Error>?
    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
    init(healthStore: HKHealthStore = HKHealthStore()) { self.healthStore = healthStore }

    func requestAccess(to categories: Set<AppleHealthImportCategory>) async throws {
        guard isAvailable else { throw AppleHealthImportError.unavailable }
        try await healthStore.requestAuthorization(toShare: [], read: Set(types(for: categories)))
    }

    private var homeTypes: [HKSampleType] { [HKCategoryType(.sleepAnalysis), HKQuantityType(.stepCount)] }

    func requestHomeAccess() async throws {
        guard isAvailable else { throw AppleHealthImportError.unavailable }
        try await healthStore.requestAuthorization(toShare: [], read: Set(homeTypes))
    }

    func readHome(now: Date) async -> AppleHealthHomeSnapshot {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        async let steps = try? dailyStatistics(.stepCount, unit: .count(), options: .cumulativeSum,
                                               since: yesterday, until: now)
        async let sleep = try? sleepIntervals(since: now.addingTimeInterval(-24 * 60 * 60), until: now)
        let (counts, sleepSamples) = await (steps, sleep)
        func count(for day: Date) -> Int? {
            AppleHealthImportRules.valid(counts?[AppleHealthImportRules.day(day)], in: 0...200_000)
                .map { Int($0.rounded(.down)) }
        }
        return AppleHealthHomeSnapshot(
            date: now, recentSleepMinutes: AppleHealthHomeSnapshot.recentSleep(in: sleepSamples ?? [], asOf: now),
            todaySteps: count(for: today), yesterdaySteps: count(for: yesterday)
        )
    }

    func read(categories: Set<AppleHealthImportCategory>, now: Date) async throws -> AppleHealthImportSnapshot {
        guard isAvailable else { throw AppleHealthImportError.unavailable }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let since = calendar.date(byAdding: .day, value: -29, to: today)!
        var snapshot = AppleHealthImportSnapshot(since: since)
        var days: [String: AppleHealthDailySummary] = [:]
        for offset in 0..<30 {
            let date = AppleHealthImportRules.day(calendar.date(byAdding: .day, value: offset, to: since)!)
            days[date] = AppleHealthDailySummary(date: date)
        }

        if categories.contains(.workouts) {
            let samples = try await samples(type: .workoutType(), since: since, until: now, limit: 1_001)
            snapshot.workouts = samples.compactMap { $0 as? HKWorkout }.filter {
                !AppleHealthImportRules.isFWBWorkout(bundleIdentifier: $0.sourceRevision.source.bundleIdentifier,
                    syncIdentifier: $0.metadata?[HKMetadataKeySyncIdentifier] as? String)
            }.compactMap { workout in
                guard workout.endDate <= now, workout.endDate >= workout.startDate else { return nil }
                guard let duration = AppleHealthImportRules.valid(workout.duration, in: 1...604_800) else { return nil }
                let hr = HKQuantityType(.heartRate)
                let energy = HKQuantityType(.activeEnergyBurned)
                return AppleHealthImportedWorkout(
                    healthkitID: workout.uuid, activityType: Self.name(workout.workoutActivityType),
                    startedAt: workout.startDate, endedAt: workout.endDate, durationSeconds: duration,
                    activeCalories: AppleHealthImportRules.valid(workout.statistics(for: energy)?.sumQuantity()?.doubleValue(for: .kilocalorie()), in: 0...100_000),
                    distanceMeters: AppleHealthImportRules.valid(workout.totalDistance?.doubleValue(for: .meter()), in: 0...2_000_000),
                    averageHeartRate: AppleHealthImportRules.valid(workout.statistics(for: hr)?.averageQuantity()?.doubleValue(for: .count().unitDivided(by: .minute())), in: 20...300),
                    sourceName: String(workout.sourceRevision.source.name.prefix(200)))
            }
        }
        try Task.checkCancellation()
        if categories.contains(.activity) {
            let values = try await dailyStatistics(.stepCount, unit: .count(), options: .cumulativeSum, since: since, until: now)
            for (day, value) in values { days[day]?.steps = AppleHealthImportRules.valid(value, in: 0...200_000) }
        }
        if categories.contains(.recovery) {
            let heart = try await dailyStatistics(.restingHeartRate, unit: .count().unitDivided(by: .minute()), options: .discreteAverage, since: since, until: now)
            for (day, value) in heart { days[day]?.restingHeartRate = AppleHealthImportRules.valid(value, in: 20...300) }
            let hrv = try await dailyStatistics(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), options: .discreteAverage, since: since, until: now)
            for (day, value) in hrv { days[day]?.hrvMS = AppleHealthImportRules.valid(value, in: 0...2_000) }
            let sleep = try await sleepIntervals(since: since, until: now)
            for offset in 0..<30 {
                let start = calendar.date(byAdding: .day, value: offset, to: since)!
                let end = min(calendar.date(byAdding: .day, value: 1, to: start)!, now)
                days[AppleHealthImportRules.day(start)]?.sleepMinutes = AppleHealthImportRules.minutesInUnion(sleep, clippedTo: DateInterval(start: start, end: end))
            }
        }
        // Profile history is local. Only the existing 30-day daily summary can be shared.
        let measurementSince = calendar.date(byAdding: .day, value: -364, to: today) ?? since
        var measurements: [String: AppleHealthBodyMeasurement] = [:]
        if categories.contains(.bodyWeight) {
            let weights = try await dailyMeasurementSamples(.bodyMass, unit: .gramUnit(with: .kilo),
                range: 1...700, since: measurementSince, until: now)
            for (day, sample) in weights {
                measurements[day, default: AppleHealthBodyMeasurement(day: day)].weightKG = sample.value
                days[day]?.bodyWeightKG = sample.value
                days[day]?.bodyWeightSampleID = sample.id
            }
        }
        if categories.contains(.bodyComposition) {
            async let fat = dailyMeasurementSamples(.bodyFatPercentage, unit: .percent(),
                range: 0...1, since: measurementSince, until: now)
            async let lean = dailyMeasurementSamples(.leanBodyMass, unit: .gramUnit(with: .kilo),
                range: 1...700, since: measurementSince, until: now)
            for (day, sample) in try await fat {
                measurements[day, default: AppleHealthBodyMeasurement(day: day)].bodyFatPercent = sample.value * 100
            }
            for (day, sample) in try await lean {
                measurements[day, default: AppleHealthBodyMeasurement(day: day)].leanMassKG = sample.value
            }
        }
        snapshot.bodyMeasurements = measurements.values.sorted { $0.day > $1.day }
        try Task.checkCancellation()
        snapshot.daily = days.values.filter(\.hasData).sorted { $0.date > $1.date }
        return snapshot
    }

    func setBackgroundWorkoutDelivery(enabled: Bool) async throws {
        guard isAvailable else {
            if enabled { throw AppleHealthImportError.unavailable }
            return
        }
        let previous = backgroundDeliveryTask
        // HealthKit registration is asynchronous. Queue changes so a slow enable
        // cannot finish after the disable requested by disconnect or sign-out.
        let operation = Task { @MainActor [healthStore] in
            if let previous { _ = await previous.result }
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let completion: @Sendable (Bool, Error?) -> Void = { success, error in
                    if let error { continuation.resume(throwing: error) }
                    else if success { continuation.resume() }
                    else { continuation.resume(throwing: AppleHealthImportError.backgroundDeliveryFailed) }
                }
                if enabled {
                    healthStore.enableBackgroundDelivery(for: HKWorkoutType.workoutType(), frequency: .immediate, withCompletion: completion)
                } else {
                    healthStore.disableBackgroundDelivery(for: HKWorkoutType.workoutType(), withCompletion: completion)
                }
            }
        }
        backgroundDeliveryTask = operation
        try await operation.value
    }

    func observe(categories: Set<AppleHealthImportCategory>, changed: @escaping @MainActor () async -> Void) {
        observe(types: types(for: categories), changed: changed)
    }

    func observeHome(changed: @escaping @MainActor () async -> Void) {
        observe(types: homeTypes, changed: changed)
    }

    private func observe(types: [HKSampleType], changed: @escaping @MainActor () async -> Void) {
        stopObserving()
        guard isAvailable else { return }
        let generation = observationGeneration
        for type in types {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { [weak self] _, completion, error in
                guard error == nil else { completion(); return }
                Task { @MainActor [weak self] in
                    guard let self, self.observationGeneration == generation else { completion(); return }
                    let deliveryID = UUID()
                    let delivery = AppleHealthObserverDelivery { [weak self] in
                        self?.deliveries.removeValue(forKey: deliveryID)
                        completion()
                    }
                    self.deliveries[deliveryID] = delivery
                    delivery.start { [weak self] in
                        guard self?.observationGeneration == generation, !Task.isCancelled else { return }
                        await changed()
                    }
                }
            }
            observers.append(query)
            healthStore.execute(query)
        }
    }
    func stopObserving() {
        observationGeneration = UUID()
        observers.forEach(healthStore.stop)
        observers.removeAll()
        let pendingDeliveries = Array(deliveries.values)
        deliveries.removeAll()
        pendingDeliveries.forEach { $0.cancel() }
    }

    private func types(for categories: Set<AppleHealthImportCategory>) -> [HKSampleType] {
        var result: [HKSampleType] = []
        if categories.contains(.workouts) { result += [.workoutType(), HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceCycling), HKQuantityType(.distanceSwimming)] }
        if categories.contains(.activity) { result.append(HKQuantityType(.stepCount)) }
        if categories.contains(.recovery) { result += [HKCategoryType(.sleepAnalysis), HKQuantityType(.restingHeartRate), HKQuantityType(.heartRateVariabilitySDNN)] }
        if categories.contains(.bodyWeight) { result.append(HKQuantityType(.bodyMass)) }
        if categories.contains(.bodyComposition) { result += [HKQuantityType(.bodyFatPercentage), HKQuantityType(.leanBodyMass)] }
        return result
    }

    private func dailyMeasurementSamples(
        _ identifier: HKQuantityTypeIdentifier, unit: HKUnit, range: ClosedRange<Double>,
        since: Date, until: Date
    ) async throws -> [String: (value: Double, id: UUID)] {
        let samples = try await samples(type: HKQuantityType(identifier), since: since, until: until,
                                        limit: HKObjectQueryNoLimit)
        var daily: [String: (value: Double, id: UUID)] = [:]
        for case let sample as HKQuantitySample in samples {
            try Task.checkCancellation()
            guard sample.endDate <= until,
                  let value = AppleHealthImportRules.valid(sample.quantity.doubleValue(for: unit), in: range) else { continue }
            let day = AppleHealthImportRules.day(sample.endDate)
            if daily[day] == nil { daily[day] = (value, sample.uuid) }
        }
        return daily
    }

    private func sleepIntervals(since: Date, until: Date) async throws -> [DateInterval] {
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        return try await samples(type: HKCategoryType(.sleepAnalysis), since: since, until: until,
                                 limit: 20_001, strictStart: false)
            .compactMap { sample in
                guard let stage = sample as? HKCategorySample, asleep.contains(stage.value),
                      stage.startDate < stage.endDate else { return nil }
                return DateInterval(start: stage.startDate, end: stage.endDate)
            }
    }

    private func samples(type: HKSampleType, since: Date, until: Date, limit: Int, strictStart: Bool = true) async throws -> [HKSample] {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type,
                predicate: HKQuery.predicateForSamples(withStart: since, end: until, options: strictStart ? [.strictStartDate] : []),
                limit: limit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, samples, error in
                    if let error { continuation.resume(throwing: error) }
                    else if limit != HKObjectQueryNoLimit, (samples?.count ?? 0) >= limit { continuation.resume(throwing: AppleHealthImportError.tooManySamples) }
                    else { continuation.resume(returning: samples ?? []) }
                }
            healthStore.execute(query)
        }
    }

    private func dailyStatistics(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, options: HKStatisticsOptions, since: Date, until: Date) async throws -> [String: Double] {
        let statistics: [Date: Double] = try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsCollectionQuery(quantityType: HKQuantityType(identifier), quantitySamplePredicate:
                HKQuery.predicateForSamples(withStart: since, end: until), options: options,
                anchorDate: Calendar.current.startOfDay(for: since), intervalComponents: DateComponents(day: 1))
            query.initialResultsHandler = { [healthStore] query, collection, error in
                healthStore.stop(query)
                if let error { continuation.resume(throwing: error); return }
                var result: [Date: Double] = [:]
                collection?.enumerateStatistics(from: since, to: until) { item, _ in
                    let quantity = options == .cumulativeSum ? item.sumQuantity() : item.averageQuantity()
                    if let quantity { result[item.startDate] = quantity.doubleValue(for: unit) }
                }
                continuation.resume(returning: result)
            }
            healthStore.execute(query)
        }
        return Dictionary(uniqueKeysWithValues: statistics.map { (AppleHealthImportRules.day($0.key), $0.value) })
    }

    private static func name(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: "Running"
        case .walking: "Walking"
        case .cycling: "Cycling"
        case .swimming: "Swimming"
        case .traditionalStrengthTraining: "Strength training"
        case .functionalStrengthTraining: "Functional strength"
        case .highIntensityIntervalTraining: "HIIT"
        case .rowing: "Rowing"
        case .elliptical: "Elliptical"
        case .stairClimbing: "Stair climbing"
        case .yoga: "Yoga"
        case .pilates: "Pilates"
        case .hiking: "Hiking"
        case .dance, .cardioDance: "Dance"
        default: "Apple Health workout"
        }
    }
}

/// Home has its own opt-in and never hands these readings to account sharing.
@MainActor
final class AppleHealthHomeStore: ObservableObject {
    @Published private(set) var snapshot: AppleHealthHomeSnapshot?
    @Published private(set) var isAuthorizing = false
    @Published private(set) var authorizationError = false
    private let reader = AppleHealthImportReader()
    private var observationID: UUID?
    private var isRefreshing = false
    private var refreshRequested = false

    var isAvailable: Bool { reader.isAvailable }
    var todaySnapshot: AppleHealthHomeSnapshot? {
        guard let snapshot, Calendar.current.isDateInToday(snapshot.date) else { return nil }
        return snapshot
    }

    func authorize() async -> Bool {
        guard !isAuthorizing else { return false }
        isAuthorizing = true
        authorizationError = false
        defer { isAuthorizing = false }
        do {
            try await reader.requestHomeAccess()
            return !Task.isCancelled
        } catch {
            authorizationError = !Task.isCancelled
            return false
        }
    }

    func start() async {
        guard isAvailable, observationID == nil else { return }
        observationID = UUID()
        reader.observeHome { [weak self] in await self?.refresh() }
        await refresh()
    }

    func stop() {
        observationID = nil
        isRefreshing = false
        refreshRequested = false
        reader.stopObserving()
        snapshot = nil
    }

    func refresh() async {
        guard let observationID else { return }
        if isRefreshing {
            refreshRequested = true
            return
        }
        isRefreshing = true
        repeat {
            refreshRequested = false
            let next = await reader.readHome(now: Date())
            guard observationID == self.observationID else { return }
            if !Task.isCancelled { snapshot = next }
        } while refreshRequested && !Task.isCancelled
        isRefreshing = false
    }
}
