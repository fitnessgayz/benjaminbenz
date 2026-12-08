import Foundation
import Supabase

@MainActor
enum SpotterWorkoutStats {
    static func load(email: String) async -> SpotterSharedStats? {
        guard let history = await loadHistory(email: email) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return summarize(sessions: history.sessions, today: Date(), calendar: calendar)
    }

    static func earnedBadgeIDs(email: String) async -> [String]? {
        guard let history = await loadHistory(email: email) else { return nil }
        let today = ReadinessCheckIn.localDateKey(for: Date(), calendar: .current)
        let result = ClientAchievementEngine.evaluate(records: history.sessions.flatMap(\.records), today: today)
        return result.badges.filter(\.unlocked).map(\.id)
    }

    private static func loadHistory(email: String) async -> WorkoutHistoryStore? {
        let email = ContinuitySync.normalize(email: email)
        let auth = AppConfiguration.supabase.auth
        guard !email.isEmpty, let owner = auth.currentSession?.user,
              ContinuitySync.normalize(email: owner.email ?? "") == email else { return nil }

        let history = WorkoutHistoryStore()
        await history.loadIfNeeded(email: email)
        guard !Task.isCancelled, history.state == .loaded, history.hasCompleteHistory,
              let current = auth.currentSession?.user, current.id == owner.id,
              ContinuitySync.normalize(email: current.email ?? "") == email else { return nil }

        return history
    }

    static func summarize(sessions: [WorkoutHistorySession], today: Date, calendar: Calendar) -> SpotterSharedStats {
        let startOfToday = calendar.startOfDay(for: today)
        let recentDates = Set((0..<30).compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: startOfToday).map {
                ReadinessCheckIn.localDateKey(for: $0, calendar: calendar)
            }
        })

        var completedStrengthWorkouts = Set<String>()
        var countedSetIDs = Set<UUID>()
        var workingSets = 0
        for session in sessions where recentDates.contains(session.entryDate) {
            guard session.records.contains(where: { $0.completedAt?.timeIntervalSince1970.isFinite == true }) else { continue }
            let strengthSets = session.records.filter { record in
                record.countsTowardWorkingMetrics && record.setNumber < WorkoutSetNumber.warmUpBase
                    && record.exerciseCode.caseInsensitiveCompare("WARMUP") != .orderedSame
                    && record.weightUsed.isFinite && record.weightUsed >= 0
                    && record.reps.map { $0.isFinite && $0 > 0 } == true
                    && record.durationSeconds.map { $0.isFinite && $0 > 0 } != true
            }
            if !strengthSets.isEmpty {
                completedStrengthWorkouts.insert(ClientAchievementEngine.sessionKey(
                    sessionID: session.sessionID, entryDate: session.entryDate, workoutTitle: session.workoutTitle
                ))
                workingSets += strengthSets.filter { record in
                    guard let id = record.setID ?? record.rowID else { return true }
                    return countedSetIDs.insert(id).inserted
                }.count
            }
        }

        let dateKey = ReadinessCheckIn.localDateKey(for: today, calendar: calendar)
        let completedDates = ClientAchievementEngine.completedWorkoutDates(
            records: sessions.flatMap(\.records), today: dateKey
        )
        let streak = ClientWorkoutWeekStreak.count(workoutDays: Set(completedDates), today: today, calendar: calendar)
        return SpotterSharedStats(workouts: completedStrengthWorkouts.count, workingSets: workingSets, streakWeeks: streak)
    }
}
