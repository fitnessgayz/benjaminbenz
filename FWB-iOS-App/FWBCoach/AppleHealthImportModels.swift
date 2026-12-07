import Foundation

enum AppleHealthImportCategory: String, CaseIterable, Codable, Identifiable {
    case workouts, activity, recovery, bodyWeight, bodyComposition
    var id: String { rawValue }
    var canShare: Bool { self != .bodyComposition }
    var sharingFields: String {
        switch self {
        case .workouts: "Workout type, dates, duration, active calories, distance, average heart rate, source app and workout identifiers."
        case .activity: "Daily step counts."
        case .recovery: "Daily sleep duration, resting heart rate and heart-rate variability (HRV)."
        case .bodyWeight: "Daily body weight and measurement identifiers."
        case .bodyComposition: ""
        }
    }
    var title: String {
        switch self {
        case .workouts: "Workouts & workout heart rate"
        case .activity: "Daily steps"
        case .recovery: "Sleep, resting heart rate & HRV"
        case .bodyWeight: "Body Weight"
        case .bodyComposition: "Body Composition (body fat and lean mass)"
        }
    }
}

struct AppleHealthImportedWorkout: Codable, Identifiable, Equatable {
    var healthkitID: UUID
    var activityType: String
    var startedAt: Date
    var endedAt: Date
    var durationSeconds: Double
    var activeCalories: Double?
    var distanceMeters: Double?
    var averageHeartRate: Double?
    var sourceName: String
    var id: UUID { healthkitID }
    enum CodingKeys: String, CodingKey {
        case healthkitID = "healthkit_id", activityType = "activity_type", startedAt = "started_at", endedAt = "ended_at"
        case durationSeconds = "duration_seconds", activeCalories = "active_calories", distanceMeters = "distance_meters"
        case averageHeartRate = "average_heart_rate", sourceName = "source_name"
    }
}

struct AppleHealthDailySummary: Codable, Identifiable, Equatable {
    var date: String
    var steps: Double?
    var sleepMinutes: Double?
    var restingHeartRate: Double?
    var hrvMS: Double?
    var bodyWeightKG: Double?
    var bodyWeightSampleID: UUID?
    var id: String { date }
    var hasData: Bool {
        steps != nil || sleepMinutes != nil || restingHeartRate != nil || hrvMS != nil || bodyWeightKG != nil
    }
    enum CodingKeys: String, CodingKey {
        case date, steps, sleepMinutes = "sleep_minutes", restingHeartRate = "resting_heart_rate"
        case hrvMS = "hrv_ms", bodyWeightKG = "body_weight_kg", bodyWeightSampleID = "body_weight_sample_id"
    }
    func filtered(to categories: Set<AppleHealthImportCategory>) -> Self {
        var copy = self
        if !categories.contains(.activity) { copy.steps = nil }
        if !categories.contains(.recovery) { copy.sleepMinutes = nil; copy.restingHeartRate = nil; copy.hrvMS = nil }
        if !categories.contains(.bodyWeight) { copy.bodyWeightKG = nil; copy.bodyWeightSampleID = nil }
        return copy
    }
}

struct AppleHealthBodyMeasurement: Equatable {
    let day: String
    var weightKG: Double?
    var bodyFatPercent: Double?
    var leanMassKG: Double?

    func filtered(to categories: Set<AppleHealthImportCategory>) -> Self? {
        var copy = self
        if !categories.contains(.bodyWeight) { copy.weightKG = nil }
        if !categories.contains(.bodyComposition) {
            copy.bodyFatPercent = nil
            copy.leanMassKG = nil
        }
        return copy.weightKG != nil || copy.bodyFatPercent != nil || copy.leanMassKG != nil ? copy : nil
    }
}

struct AppleHealthImportSnapshot: Equatable {
    var since: Date
    var workouts: [AppleHealthImportedWorkout] = []
    var daily: [AppleHealthDailySummary] = []
    var bodyMeasurements: [AppleHealthBodyMeasurement] = []
    func filtered(to categories: Set<AppleHealthImportCategory>) -> Self {
        Self(since: since, workouts: categories.contains(.workouts) ? workouts : [],
             daily: daily.map { $0.filtered(to: categories) }.filter(\.hasData),
             bodyMeasurements: bodyMeasurements.compactMap { $0.filtered(to: categories) })
    }
}

/// A device-only snapshot for Home. Cloud sharing uses AppleHealthImportSnapshot.
struct AppleHealthHomeSnapshot: Equatable {
    let date: Date
    let recentSleepMinutes: Int?
    let todaySteps: Int?
    let yesterdaySteps: Int?

    var suggestedIntensity: WorkoutGenerationIntensity? {
        recentSleepMinutes.map { $0 < 7 * 60 ? .easy : .moderate }
    }

    var stepsRemaining: Int? {
        guard let todaySteps, let yesterdaySteps, yesterdaySteps > 0 else { return nil }
        return max(yesterdaySteps - todaySteps, 0)
    }

    static func recentSleep(in intervals: [DateInterval], asOf date: Date) -> Int? {
        let window = DateInterval(start: date.addingTimeInterval(-24 * 60 * 60), end: date)
        let intervals = intervals.filter { $0.end > window.start && $0.start < date }
            .sorted { $0.start < $1.start }
        var bouts: [[DateInterval]] = []
        var lastEnd = Date.distantPast
        for interval in intervals {
            if bouts.isEmpty || interval.start.timeIntervalSince(lastEnd) > 2 * 60 * 60 {
                bouts.append([])
            }
            bouts[bouts.count - 1].append(interval)
            lastEnd = max(lastEnd, interval.end)
        }
        guard let longest = bouts.compactMap({
            AppleHealthImportRules.minutesInUnion($0, clippedTo: window)
        }).max(), longest >= 60 else { return nil }
        return Int(longest.rounded(.down))
    }
}

enum AppleHealthImportRules {
    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
    static func day(_ date: Date) -> String { dayFormatter.string(from: date) }
    static func valid(_ value: Double?, in range: ClosedRange<Double>) -> Double? {
        guard let value, value.isFinite, range.contains(value) else { return nil }
        return value
    }
    static func isFWBWorkout(bundleIdentifier: String, syncIdentifier: String?) -> Bool {
        bundleIdentifier.lowercased().hasPrefix("com.benjaminbenz.fwb")
            || (syncIdentifier?.hasPrefix("com.benjaminbenz.fwb.") ?? false)
    }
    /// Sum the union, not individual samples: Watch and phone sleep sources can overlap.
    static func minutesInUnion(_ intervals: [DateInterval], clippedTo window: DateInterval) -> Double? {
        let clipped = intervals.compactMap { interval -> DateInterval? in
            let start = max(interval.start, window.start), end = min(interval.end, window.end)
            return end > start ? DateInterval(start: start, end: end) : nil
        }.sorted { $0.start < $1.start }
        guard var current = clipped.first else { return nil }
        var seconds: TimeInterval = 0
        for interval in clipped.dropFirst() {
            if interval.start <= current.end {
                current = DateInterval(start: current.start, end: max(current.end, interval.end))
            } else { seconds += current.duration; current = interval }
        }
        return (seconds + current.duration) / 60
    }
}
