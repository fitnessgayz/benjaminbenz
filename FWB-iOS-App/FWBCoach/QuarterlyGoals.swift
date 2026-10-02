import Foundation

struct QuarterlyGoals: Codable, Identifiable, Equatable {
    var clientID: UUID
    var quarterStart: String
    var workoutsWeek = 3
    var workoutsMonth = 12
    var workoutsQuarter = 36
    var visitsWeek = 3
    var visitsMonth = 12
    var visitsQuarter = 36
    var weightTarget: Double?
    var weightDirection = "at_or_below"
    var bodyfatTarget: Double?
    var motivation = ""
    var id: String { quarterStart }
    enum CodingKeys: String, CodingKey {
        case clientID = "client_id", quarterStart = "quarter_start"
        case workoutsWeek = "workouts_week", workoutsMonth = "workouts_month", workoutsQuarter = "workouts_quarter"
        case visitsWeek = "visits_week", visitsMonth = "visits_month", visitsQuarter = "visits_quarter"
        case weightTarget = "weight_target", weightDirection = "weight_direction", bodyfatTarget = "bodyfat_target", motivation
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(clientID, forKey: .clientID); try c.encode(quarterStart, forKey: .quarterStart)
        try c.encode(workoutsWeek, forKey: .workoutsWeek); try c.encode(workoutsMonth, forKey: .workoutsMonth)
        try c.encode(workoutsQuarter, forKey: .workoutsQuarter); try c.encode(visitsWeek, forKey: .visitsWeek)
        try c.encode(visitsMonth, forKey: .visitsMonth); try c.encode(visitsQuarter, forKey: .visitsQuarter)
        try c.encode(weightTarget, forKey: .weightTarget); try c.encode(weightDirection, forKey: .weightDirection)
        try c.encode(bodyfatTarget, forKey: .bodyfatTarget); try c.encode(motivation, forKey: .motivation)
    }
    var isValid: Bool {
        QuarterGoalEngine.quarterStart(for: quarterStart) == quarterStart
        && (1...21).contains(workoutsWeek) && (1...93).contains(workoutsMonth) && (1...279).contains(workoutsQuarter)
        && (1...7).contains(visitsWeek) && (1...31).contains(visitsMonth) && (1...92).contains(visitsQuarter)
        && (weightTarget.map { $0.isFinite && $0 > 0 && $0 <= 1500 } ?? true)
        && (bodyfatTarget.map { $0.isFinite && $0 > 0 && $0 < 100 } ?? true)
        && ["at_or_below", "at_or_above"].contains(weightDirection) && motivation.count <= 1000
    }
}

struct QuarterMeasurement: Decodable, Equatable {
    let entryDate: String
    let bodyweight: Double?
    let bodyfat: Double?
    enum CodingKeys: String, CodingKey { case entryDate = "entry_date", bodyweight, bodyfat }
}

struct QuarterGoalBadge: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    let current: Double
    let target: Double
    let earnedOn: String?
    var unlocked: Bool { earnedOn != nil }
    var progress: Double { min(1, max(0, current / max(1, target))) }
}

/// Calendar dates use UTC only to avoid DST offsets. Activity dates themselves
/// are the client's saved local dates. Weeks begin on Monday on both platforms.
enum QuarterGoalEngine {
    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }
    static func date(_ key: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = calendar; formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard key.count == 10, !key.hasPrefix("0000"), let date = formatter.date(from: key), formatter.string(from: date) == key else { return nil }
        return date
    }
    static func key(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone; formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"; return formatter.string(from: date)
    }
    static func quarterStart(for day: String) -> String {
        guard let date = date(day) else { return "" }
        let year = calendar.component(.year, from: date), month = calendar.component(.month, from: date)
        return String(format: "%04d-%02d-01", year, ((month - 1) / 3) * 3 + 1)
    }
    static func quarterEnd(_ start: String) -> String {
        guard let date = date(start), let next = calendar.date(byAdding: .month, value: 3, to: date) else { return "" }
        return key(next)
    }
    static func label(_ start: String) -> String {
        guard let date = date(start) else { return "Quarter" }
        return "Q\((calendar.component(.month, from: date) - 1) / 3 + 1) · \(calendar.component(.year, from: date))"
    }
    static func evaluate(_ goal: QuarterlyGoals, workouts: [String], visits: [String], measurements: [QuarterMeasurement], today: String) -> [QuarterGoalBadge] {
        guard goal.isValid, date(today) != nil else { return [] }
        let end = quarterEnd(goal.quarterStart)
        func inQuarter(_ day: String) -> Bool { date(day) != nil && day >= goal.quarterStart && day < end && day <= today }
        var badges: [QuarterGoalBadge] = []
        for (metric, days, targets, title, icon) in [
            ("workouts", workouts.filter(inQuarter).sorted(), [goal.workoutsWeek, goal.workoutsMonth, goal.workoutsQuarter], "Workout", "dumbbell.fill"),
            ("visits", Array(Set(visits.filter(inQuarter))).sorted(), [goal.visitsWeek, goal.visitsMonth, goal.visitsQuarter], "Gym visit", "figure.strengthtraining.traditional")
        ] {
            for (index, period) in ["week", "month", "quarter"].enumerated() {
                var counts: [String: Int] = [:], earned: String?
                for day in days {
                    let bucket: String
                    if period == "week", let d = date(day) {
                        let offset = (calendar.component(.weekday, from: d) + 5) % 7
                        bucket = key(calendar.date(byAdding: .day, value: -offset, to: d)!)
                    } else { bucket = period == "month" ? String(day.prefix(7)) : goal.quarterStart }
                    counts[bucket, default: 0] += 1
                    if earned == nil && counts[bucket, default: 0] >= targets[index] { earned = day }
                }
                let best = counts.values.max() ?? 0
                badges.append(QuarterGoalBadge(id: "\(goal.id):\(metric):\(period)", title: "\(title) \(period) goal", detail: "\(targets[index]) \(metric == "visits" ? "gym visits" : "completed workouts") in a \(period) · \(label(goal.id))", icon: icon, current: Double(min(best, targets[index])), target: Double(targets[index]), earnedOn: earned))
            }
        }
        let entries = measurements.filter { inQuarter($0.entryDate) }.sorted { $0.entryDate < $1.entryDate }
        for (metric, target, icon, title) in [("weight", goal.weightTarget, "scalemass.fill", "Weight goal"), ("bodyfat", goal.bodyfatTarget, "target", "Body-fat goal")] {
            guard let target else { continue }
            let achieved = entries.first { entry in
                let value = metric == "weight" ? entry.bodyweight : entry.bodyfat
                guard let value, value.isFinite, value > 0, metric != "bodyfat" || value < 100 else { return false }
                return metric == "weight" && goal.weightDirection == "at_or_above" ? value >= target : value <= target
            }
            let direction = metric == "weight" && goal.weightDirection == "at_or_above" ? "at or above" : "at or below"
            badges.append(QuarterGoalBadge(id: "\(goal.id):\(metric)", title: title, detail: "\(direction) \(target.formatted())\(metric == "weight" ? " lb" : "%") · \(label(goal.id))", icon: icon, current: achieved == nil ? 0 : 1, target: 1, earnedOn: achieved?.entryDate))
        }
        return badges
    }
}
