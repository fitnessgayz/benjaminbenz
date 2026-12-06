import SwiftUI
import UIKit

struct WorkoutPraiseBannerItem: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let detail: String
    let icon: String
}

struct WorkoutCelebration: Identifiable {
    let id = UUID()
    let sessionKey: String
    let workoutTitle: String
    let entryDate: String
    let headline: String
    let atariPose: AtariMascotPose
    let message: String
    let metrics: [WorkoutCelebrationMetric]
    let achievements: [WorkoutPraiseAchievement]
    let weeklyCompleted: Int
    let weeklyGoal: Int
    var progress: AchievementSnapshot? = nil
    var earnedXP = 0
    var leveledUp = false
    var awardsPendingSync = false
    var analysis: WorkoutAnalysis? = nil
    var gymName: String? = nil
    var shareExercises: [ProgressShareExercise] = []
    var shareFormat: WorkoutShareFormat? = nil
}

struct WorkoutCelebrationMetric: Identifiable {
    let title: String
    let value: String

    var id: String { title }
}

struct WorkoutAnalysisExercise: Identifiable {
    let id: String
    let name: String
    let metrics: [WorkoutCelebrationMetric]
    let comparison: WorkoutAnalysisComparison?
}

struct WorkoutAnalysisComparison {
    struct Result {
        let entryDate: String
        let weight: Double
        let reps: Int
    }

    let current: Result?
    let previous: Result?
    let loggedTargets: [WorkoutProgressionTarget]
    let next: WorkoutProgressionRecommendation

    var nextWorkoutAction: String {
        switch next.kind {
        case "increase": "Increase weight"
        case "reps": "Add one rep"
        case "review": "Review your plan"
        case "disabled": "Suggestions off"
        case "unavailable": "Check your working sets"
        default: next.targets.isEmpty ? "Build a baseline" : "Repeat your working sets"
        }
    }

    var previewPriority: Int? {
        switch next.kind {
        case "review": 0
        case "increase": 1
        case "reps": 2
        case "hold" where !next.targets.isEmpty: 3
        default: nil
        }
    }

    var previewDetail: String? {
        switch next.kind {
        case "review":
            return "Keep the same weight and review your rest or rep targets."
        case "increase":
            return next.targets.first.map {
                next.targets.count > 1 ? "\(next.targets.count) sets of \(Self.targetText($0))" : Self.targetText($0)
            }
        case "reps":
            let changed = next.targets.first { target in
                loggedTargets.contains { $0.setNumber == target.setNumber && $0.reps < target.reps }
            }
            return changed.map { "Set \($0.setNumber) · \(Self.targetText($0))" }
        default:
            return next.targets.count == 1 ? next.targets.first.map(Self.targetText) : nil
        }
    }

    static func targetText(_ target: WorkoutProgressionTarget) -> String {
        "\(load(target.weight)) × \(target.reps) \(target.reps == 1 ? "rep" : "reps")"
    }

    static func load(_ weight: Double) -> String {
        "\(weight.formatted(.number.precision(.fractionLength(0...2)))) lb"
    }
}

struct WorkoutAnalysis: Identifiable {
    let id = UUID()
    let workoutTitle: String
    let entryDate: String
    let metrics: [WorkoutCelebrationMetric]
    let highlights: [String]
    let exercises: [WorkoutAnalysisExercise]

    var nextWorkoutPreview: WorkoutAnalysisExercise? {
        exercises.compactMap { exercise in
            exercise.comparison?.previewPriority.map { (exercise, $0) }
        }.min { $0.1 < $1.1 }?.0
    }

    static func canAnalyze(_ session: WorkoutHistorySession) -> Bool {
        guard !session.records.isEmpty else { return false }
        if session.records.contains(where: { $0.completedAt != nil }) { return true }
        return session.sessionID == nil && session.records.allSatisfy {
            !$0.hasSessionIdentity || $0.sourceVersion == 0
        }
    }

    static func fromSavedDrafts(
        workoutTitle: String, entryDate: String, sessionID: UUID?,
        drafts: [WorkoutSetDraft], durationSeconds: Int? = nil, gymName: String? = nil,
        completedAt: Date = Date(), history: [WorkoutHistorySession] = [], historyComplete: Bool = false,
        exerciseIdentity: ExerciseHistoryIdentity = ExerciseHistoryIdentity()
    ) -> Self {
        let session = savedSession(workoutTitle: workoutTitle, entryDate: entryDate, sessionID: sessionID,
                                   drafts: drafts, durationSeconds: durationSeconds, gymName: gymName, completedAt: completedAt)
        return Self(session: session, exerciseIdentity: exerciseIdentity, history: history, historyComplete: historyComplete)
    }

    fileprivate static func savedSession(
        workoutTitle: String, entryDate: String, sessionID: UUID?, drafts: [WorkoutSetDraft],
        durationSeconds: Int?, gymName: String?, completedAt: Date
    ) -> WorkoutHistorySession {
        let records = drafts.enumerated().compactMap { index, draft -> WorkoutHistoryRecord? in
            guard draft.isCompleted, draft.containsEntry else { return nil }
            let timed = draft.setType == .timed
            let isCardio = draft.exerciseCode.caseInsensitiveCompare("CARDIO") == .orderedSame
            let effort = draft.validatedEffortValue
            return WorkoutHistoryRecord(sessionID: sessionID, setID: draft.id,
                entryDate: entryDate, workoutTitle: workoutTitle, exerciseCode: draft.exerciseCode,
                exerciseName: draft.exerciseName, gymName: gymName, exerciseOrder: index, setNumber: draft.setNumber,
                weightUsed: timed && isCardio ? draft.durationValue / 60 : draft.weightValue,
                reps: timed && !isCardio ? nil : Double(draft.reps), notes: draft.notes, completedAt: completedAt,
                effortScale: effort == nil ? nil : draft.effortScale, effortValue: effort,
                setType: draft.setType, durationSeconds: timed || draft.exerciseCode == WorkoutWarmUpExercise.exerciseCode
                    ? Double(draft.duration) : nil,
                workoutDurationSeconds: durationSeconds.map(Double.init), progressionTarget: draft.progressionTarget)
        }
        return WorkoutHistorySession(entryDate: entryDate, workoutTitle: workoutTitle, records: records)
    }

    static func queuedHistory(_ queue: [OfflineWorkoutSession], email: String) -> [WorkoutHistorySession] {
        let email = ContinuitySync.normalize(email: email)
        return queue.compactMap { pending in
            guard pending.isFinished, ContinuitySync.normalize(email: pending.clientEmail) == email else { return nil }
            let exercises = pending.restoredExercises
            let drafts = pending.loggableSets.map { set in
                var draft = set.draft(exercises: exercises)
                draft.isCompleted = true
                return draft
            }
            let session = savedSession(workoutTitle: pending.workoutTitle, entryDate: pending.entryDate,
                                       sessionID: pending.stableSessionID, drafts: drafts,
                                       durationSeconds: pending.workoutDurationSeconds, gymName: pending.gymName,
                                       completedAt: pending.updatedAt)
            return canAnalyze(session) ? session : nil
        }
    }

    static func savedHistory(_ history: [WorkoutHistorySession], queued: [WorkoutHistorySession]) -> [WorkoutHistorySession] {
        let syncedIDs = Set(history.filter(canAnalyze).compactMap(\.sessionID))
        let unsynced = queued.filter { $0.sessionID.map { !syncedIDs.contains($0) } ?? false }
        let unsyncedIDs = Set(unsynced.compactMap(\.sessionID))
        return history.filter { $0.sessionID.map { !unsyncedIDs.contains($0) } ?? true } + unsynced
    }

    static func savedAnalyses(in sessions: [WorkoutHistorySession], activeSessionID: UUID?) -> [WorkoutHistorySession] {
        sessions.filter { canAnalyze($0) && (activeSessionID == nil || $0.sessionID != activeSessionID) }
            .sorted {
                if $0.entryDate != $1.entryDate { return $0.entryDate > $1.entryDate }
                let left = completionTime($0) ?? .distantPast
                let right = completionTime($1) ?? .distantPast
                if left != right { return left > right }
                return $0.id < $1.id
            }
    }

    static func atCompletion(
        _ session: WorkoutHistorySession, exerciseIdentity: ExerciseHistoryIdentity,
        history: [WorkoutHistorySession], historyComplete: Bool
    ) -> Self {
        Self(session: session, exerciseIdentity: exerciseIdentity, history: history, historyComplete: historyComplete,
             now: completionTime(session) ?? WorkoutHistoryFormat.dateValue(session.entryDate) ?? Date())
    }

    init(session: WorkoutHistorySession, exerciseIdentity: ExerciseHistoryIdentity = ExerciseHistoryIdentity(),
         history: [WorkoutHistorySession] = [], historyComplete: Bool = false, now: Date = Date()) {
        workoutTitle = session.workoutTitle
        entryDate = session.entryDate
        let priorSessions = Self.priorSessions(to: session, in: history)
        let workoutExercises = session.exercises(using: exerciseIdentity)
        let breakdown = workoutExercises.compactMap { exercise -> WorkoutAnalysisExercise? in
            let cardio = Self.cardioMetrics(exercise.records)
            let lifted = Self.strengthMetrics(exercise.records)
            let metrics = lifted + cardio
            guard !metrics.isEmpty else { return nil }
            let comparison = Self.compare(exercise, session: session, priorSessions: priorSessions,
                                          historyComplete: historyComplete, identity: exerciseIdentity, now: now)
            return WorkoutAnalysisExercise(id: exercise.id, name: exercise.name, metrics: metrics, comparison: comparison)
        }
        if session.isCardioOnly, breakdown.count == 1, let activity = breakdown.first {
            metrics = activity.metrics
            exercises = []
            highlights = []
            return
        }

        var overview: [WorkoutCelebrationMetric] = []
        if !breakdown.isEmpty {
            overview.append(.init(title: "Exercises", value: breakdown.count.formatted()))
        }
        if let seconds = Self.positive(session.workoutDurationSeconds) {
            overview.append(.init(title: "Duration", value: Self.duration(seconds)))
        }
        let strength = Self.strengthMetrics(session.records)
        if strength.isEmpty {
            let warmUpCount = Set(session.records.filter {
                $0.isWarmUp && (($0.reps ?? 0) > 0 || ($0.durationSeconds ?? 0) > 0
                    || ($0.isSessionWarmUpExercise && !($0.notes ?? "").isEmpty))
            }.map(\.exerciseName)).count
            if warmUpCount > 0 { overview.append(.init(title: "Warm-up exercises", value: warmUpCount.formatted())) }
        }
        overview += strength
        overview += Self.cardioMetrics(session.records, groupsActivities: true)
        metrics = overview
        exercises = breakdown

        let loadedExercises = workoutExercises.compactMap { exercise -> (String, Double)? in
            let volume = Self.sum(Self.strengthRecords(exercise.records).map(\.volume))
            return volume > 0 ? (exercise.name, volume) : nil
        }
        if loadedExercises.count > 1, let mostVolume = loadedExercises.max(by: { $0.1 < $1.1 }),
           loadedExercises.filter({ $0.1 == mostVolume.1 }).count == 1 {
            highlights = ["\(mostVolume.0) had the most volume at \(Self.number(mostVolume.1)) lb."]
        } else {
            highlights = []
        }
    }

    private static func completionTime(_ session: WorkoutHistorySession) -> Date? {
        session.records.compactMap(\.completedAt).max()
    }

    private static func priorSessions(to session: WorkoutHistorySession, in history: [WorkoutHistorySession]) -> [WorkoutHistorySession] {
        let completedAt = completionTime(session)
        return history.filter {
            guard $0.id != session.id else { return false }
            if $0.entryDate != session.entryDate { return $0.entryDate < session.entryDate }
            guard let earlierTime = completionTime($0), let completedAt else { return false }
            return earlierTime < completedAt
        }.sorted {
            if $0.entryDate != $1.entryDate { return $0.entryDate > $1.entryDate }
            return (completionTime($0) ?? .distantPast) > (completionTime($1) ?? .distantPast)
        }
    }

    private static func compare(
        _ exercise: WorkoutHistoryExercise, session: WorkoutHistorySession, priorSessions: [WorkoutHistorySession],
        historyComplete: Bool, identity: ExerciseHistoryIdentity, now: Date
    ) -> WorkoutAnalysisComparison? {
        guard WorkoutProgression.supportsExercise(exercise.name), WorkoutAssistance.kind(exercise.name) == nil else { return nil }
        let currentRows = strengthRecords(exercise.records)
        guard currentRows.contains(where: { $0.resolvedSetType == .working }) else { return nil }
        let currentGym = WorkoutGym.cleaned(session.gymName)
        let currentAtGym = currentRows.filter { sameGym($0.gymName, currentGym) }
        let currentTargets = recordedTargets(currentAtGym)
        let current = strongestResult(currentTargets, entryDate: session.entryDate)

        // Unfinished or incompatible rows still block progression when they are the latest evidence.
        let prior = priorSessions.compactMap { previous -> (session: WorkoutHistorySession, rows: [WorkoutHistoryRecord])? in
            let rows = strengthRecords(previous.records).filter {
                identity.matches(exercise.name, $0.exerciseName) && sameGym($0.gymName, currentGym) && !$0.isWarmUp
            }
            return rows.isEmpty ? nil : (previous, rows)
        }
        let previous = prior.lazy.filter { canAnalyze($0.session) }.compactMap {
            strongestResult(recordedTargets($0.rows), entryDate: $0.session.entryDate)
        }.first

        let recommendation: WorkoutProgressionRecommendation
        if !hasDistinctWorkingSets(currentAtGym) {
            recommendation = .init(kind: "unavailable",
                reason: "This workout recorded the exercise in more than one place. Review those sets before choosing targets.", targets: [])
        } else if let config = currentAtGym.first(where: { $0.resolvedSetType == .working && $0.progressionTarget != nil })?.progressionTarget {
            if !config.enabled {
                recommendation = .init(kind: "disabled", reason: "Progression suggestions are off for this exercise.", targets: [])
            } else if config.unit != "lb" || WorkoutProgression.normalizedConfig(config) == nil {
                recommendation = .init(kind: "unavailable", reason: "Review this exercise’s planned targets before progressing.", targets: [])
            } else {
                recommendation = progressionRecommendation(config: config, current: currentAtGym,
                    prior: prior.map(\.rows), repeatTargets: currentTargets, historyComplete: historyComplete, now: now)
            }
        } else {
            recommendation = .init(kind: "hold", reason: currentTargets.isEmpty
                ? "Log a working set with weight and reps to get a target."
                : "Use the sets you logged as a starting point. Set a rep range in Progression settings to get more specific suggestions.",
                targets: currentTargets)
        }
        return WorkoutAnalysisComparison(current: current, previous: previous, loggedTargets: currentTargets, next: recommendation)
    }

    private static func sameGym(_ recordGym: String?, _ currentGym: String?) -> Bool {
        if currentGym == nil { return WorkoutGym.cleaned(recordGym) == nil }
        return WorkoutGym.matches(recordGym, selectedGym: currentGym)
    }

    private static func hasDistinctWorkingSets(_ records: [WorkoutHistoryRecord]) -> Bool {
        let rows = records.filter { $0.resolvedSetType == .working }
        return Set(rows.map(\.exerciseCode)).count <= 1 && Set(rows.map(\.setNumber)).count == rows.count
    }

    private static func recordedTargets(_ records: [WorkoutHistoryRecord]) -> [WorkoutProgressionTarget] {
        records.sorted { $0.setNumber < $1.setNumber }.compactMap { row in
            guard row.hasKnownSetType, row.resolvedSetType == .working, (1..<1000).contains(row.setNumber),
                  row.completedAt != nil || row.sessionID == nil && (!row.hasSessionIdentity || row.sourceVersion == 0),
                  row.progressionTarget?.unit != "kg", row.weightUsed.isFinite, row.weightUsed > 0,
                  let value = row.reps, let reps = Int(exactly: value), (1...1000).contains(reps) else { return nil }
            return WorkoutProgressionTarget(setNumber: row.setNumber, weight: row.weightUsed, reps: reps)
        }
    }

    private static func strongestResult(
        _ targets: [WorkoutProgressionTarget], entryDate: String
    ) -> WorkoutAnalysisComparison.Result? {
        let target = targets.max { left, right in
            left.weight == right.weight ? left.reps < right.reps : left.weight < right.weight
        }
        return target.map { .init(entryDate: entryDate, weight: $0.weight, reps: $0.reps) }
    }

    private static func progressionRecommendation(
        config: WorkoutProgressionConfig, current: [WorkoutHistoryRecord], prior: [[WorkoutHistoryRecord]],
        repeatTargets: [WorkoutProgressionTarget], historyComplete: Bool, now: Date
    ) -> WorkoutProgressionRecommendation {
        guard historyComplete else {
            let reason = repeatTargets.isEmpty
                ? "Log a working set with weight and reps to get a target."
                : "Use the sets you logged as a starting point while your recent history loads."
            return .init(kind: "hold", reason: reason, targets: repeatTargets)
        }
        let name = String(config.exerciseKey.dropFirst(5))
        let relevantCurrent = current.filter { !$0.isWarmUp }
        let inputs = (relevantCurrent + prior.flatMap { $0 }).map { WorkoutProgressionHistoryInput($0, matchingExerciseName: name) }
        let recommendation = WorkoutProgression.recommend(config: config, inputs: inputs, now: now,
                                                          requiresRecordedEffort: true)
        let needsMultipleSessions = recommendation.kind == "increase" || recommendation.kind == "review"
        guard needsMultipleSessions || recommendation.kind == "reps" else {
            return .init(kind: "hold", reason: recommendation.reason, targets: repeatTargets)
        }
        // Historical entry dates define precedence in Analyze. A late sync or edit
        // must not let the engine substitute older evidence for a more recent log.
        let newest = relevantCurrent.compactMap(\.completedAt).max()
        let priorTimes = prior.map { $0.compactMap(\.completedAt).max() }
        let ranked = ([newest] + priorTimes).compactMap { $0 }
        guard newest != nil, zip(ranked, ranked.dropFirst()).allSatisfy({ $0.0 > $0.1 }),
              !needsMultipleSessions || prior.prefix(config.requiredSessions - 1).allSatisfy({ rows in
                  hasDistinctWorkingSets(rows) && rows.allSatisfy { $0.completedAt != nil }
              }) else {
            return .init(kind: "hold", reason: "Repeat your recorded targets until recent sessions can be compared reliably.",
                         targets: repeatTargets)
        }
        if recommendation.kind == "review" {
            return .init(kind: "review",
                reason: "Recent sessions missed the lower rep target. Keep the same weight and review your rest times or rep targets.",
                targets: [])
        }
        return recommendation
    }

    private static func strengthRecords(_ records: [WorkoutHistoryRecord]) -> [WorkoutHistoryRecord] {
        records.filter { !$0.isCardio && $0.exerciseCode.caseInsensitiveCompare("WARMUP") != .orderedSame }
    }

    private static func strengthMetrics(_ records: [WorkoutHistoryRecord]) -> [WorkoutCelebrationMetric] {
        let strength = strengthRecords(records)
        let working = strength.filter(\.countsTowardWorkingMetrics)
        var metrics: [WorkoutCelebrationMetric] = []
        if !working.isEmpty { metrics.append(.init(title: "Working sets", value: working.count.formatted())) }
        let reps = sum(working.map { $0.reps ?? 0 })
        if reps > 0 { metrics.append(.init(title: "Reps", value: number(reps))) }
        let volume = sum(working.map(\.volume))
        if volume > 0 { metrics.append(.init(title: "Volume", value: "\(number(volume)) lb")) }
        let timed = sum(strength.filter { $0.resolvedSetType == .timed }.map { $0.durationSeconds ?? 0 })
        if timed > 0 { metrics.append(.init(title: "Timed work", value: duration(timed))) }
        return metrics
    }

    private static func cardioMetrics(_ records: [WorkoutHistoryRecord], groupsActivities: Bool = false) -> [WorkoutCelebrationMetric] {
        let cardio = records.filter(\.isCardio)
        var metrics: [WorkoutCelebrationMetric] = []
        let seconds = sum(cardio.map { $0.weightUsed * 60 })
        if seconds > 0 { metrics.append(.init(title: groupsActivities ? "Cardio time" : "Duration", value: duration(seconds))) }
        let distance = sum(cardio.map { $0.reps ?? 0 })
        if distance > 0 { metrics.append(.init(title: "Distance", value: "\(number(distance)) mi")) }
        let calories = cardio.compactMap { Double($0.cardioDetails.calories) }.filter { $0.isFinite && $0 >= 0 }
        if !calories.isEmpty { metrics.append(.init(title: "Calories", value: number(sum(calories)))) }
        if !groupsActivities, seconds > 0, distance > 0,
           cardio.allSatisfy({ positive($0.weightUsed) != nil && positive($0.reps) != nil }),
           let pace = Int(exactly: (seconds / distance).rounded()), pace > 0 {
            let paceSeconds = String(format: "%02d", pace % 60)
            metrics.append(.init(title: "Average pace", value: "\(pace / 60):\(paceSeconds) /mi"))
        }
        return metrics
    }

    private static func positive(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    private static func sum(_ values: [Double]) -> Double {
        let total = values.compactMap { positive($0) }.reduce(0, +)
        return total.isFinite ? total : 0
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }

    private static func duration(_ seconds: Double) -> String {
        guard let rounded = Int(exactly: seconds.rounded()) else { return "\(number(seconds / 60)) min" }
        let minutes = rounded / 60
        let remainder = rounded % 60
        if minutes == 0 { return "\(number(seconds)) sec" }
        return remainder == 0 ? "\(minutes.formatted()) min" : "\(minutes.formatted()) min \(remainder) sec"
    }
}

struct WorkoutPraiseAchievement: Identifiable, Hashable {
    let id: String
    let icon: String
    let title: String
    let detail: String
    var badgeID: String? = nil
}

@MainActor
enum WorkoutPraiseHaptics {
    static func exerciseComplete(isEnabled: Bool) {
        guard isEnabled else { return }
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.prepare()
        generator.impactOccurred()
    }

    static func workoutComplete(isEnabled: Bool) {
        guard isEnabled else { return }
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.success)
    }
}

@MainActor
enum WorkoutPraiseEvaluator {
    static let completionHeadlines = [
        "WAY TO GO!", "YOU DID IT!", "STRONG WORK!", "NICE WORK!",
        "KEEP IT UP!", "THAT'S A WIN!", "YOU SHOWED UP!", "GREAT EFFORT!",
        "WORKOUT CRUSHED!", "LOOK AT YOU GO!", "ONE STEP STRONGER!", "WELL DONE!"
    ]

    static func strength(
        clientEmail: String, workoutTitle: String, entryDate: String, startedAt: Date,
        drafts: [WorkoutSetDraft], history: [WorkoutHistorySession], weeklyGoal: Int,
        sessionID: UUID? = nil, historyIsComplete: Bool = true,
        syncPending: Bool = false, recordAwards: Bool = true, analysis: WorkoutAnalysis? = nil,
        gymName: String? = nil, shareFormat: WorkoutShareFormat? = nil
    ) -> WorkoutCelebration {
        let finishedAt = history.flatMap(\.records).filter { sessionID != nil && $0.sessionID == sessionID }
            .compactMap(\.completedAt).min() ?? Date()
        let workout = WorkoutAnalysis.savedSession(workoutTitle: workoutTitle, entryDate: entryDate, sessionID: sessionID,
            drafts: drafts, durationSeconds: nil, gymName: gymName, completedAt: finishedAt)
        let completed = drafts.filter { !$0.isWarmUp && $0.isCompleted }
        let hasWorkingSets = workout.records.contains { !$0.isWarmUp && !$0.isCardio }
        let duration = max(Int(Date().timeIntervalSince(startedAt) / 60), 1)
        let metrics = hasWorkingSets ? [
            WorkoutCelebrationMetric(title: "TIME", value: "\(duration) min"),
            WorkoutCelebrationMetric(title: "SETS", value: "\(completed.count)"),
            WorkoutCelebrationMetric(title: "VOLUME", value: format(completed.reduce(0) { $0 + $1.volume }, suffix: " lb"))
        ] : (analysis?.metrics ?? WorkoutAnalysis(session: workout).metrics)
        var result = celebration(clientEmail: clientEmail, workoutTitle: workoutTitle, entryDate: entryDate,
            sessionID: sessionID, records: workout.records, history: history, weeklyGoal: weeklyGoal,
            metrics: metrics, historyIsComplete: historyIsComplete, syncPending: syncPending, recordAwards: recordAwards)
        result.analysis = analysis
        result.gymName = WorkoutGym.cleaned(gymName)
        result.shareFormat = !hasWorkingSets && !workout.cardioRecords.isEmpty ? .cardio : shareFormat
        return result
    }

    static func cardio(
        clientEmail: String, cardioType: String, entryDate: String,
        durationMinutes: Double, distanceMiles: Double?, calories: Double?,
        history: [WorkoutHistorySession], weeklyGoal: Int, sessionID: UUID? = nil,
        historyIsComplete: Bool = true, syncPending: Bool = false
    ) -> WorkoutCelebration {
        let record = WorkoutHistoryRecord(sessionID: sessionID, entryDate: entryDate, workoutTitle: "Cardio",
            exerciseCode: "CARDIO", exerciseName: cardioType, setNumber: 1,
            weightUsed: durationMinutes, reps: distanceMiles, notes: nil, completedAt: Date())
        var metrics = [WorkoutCelebrationMetric(title: "TIME", value: format(durationMinutes, suffix: " min"))]
        if let distanceMiles, distanceMiles > 0 { metrics.append(.init(title: "DISTANCE", value: format(distanceMiles, suffix: " mi"))) }
        if let calories, calories > 0 { metrics.append(.init(title: "CALORIES", value: format(calories, suffix: ""))) }
        var result = celebration(clientEmail: clientEmail, workoutTitle: cardioType, entryDate: entryDate,
            sessionID: sessionID, records: [record], history: history, weeklyGoal: weeklyGoal, metrics: metrics,
            historyIsComplete: historyIsComplete, syncPending: syncPending, recordAwards: true)
        result.shareFormat = .cardio
        return result
    }

    private static func celebration(
        clientEmail: String, workoutTitle: String, entryDate: String, sessionID: UUID?,
        records: [WorkoutHistoryRecord], history: [WorkoutHistorySession], weeklyGoal: Int,
        metrics: [WorkoutCelebrationMetric], historyIsComplete: Bool, syncPending: Bool, recordAwards: Bool
    ) -> WorkoutCelebration {
        let sessionKey = ClientAchievementEngine.sessionKey(sessionID: sessionID, entryDate: entryDate,
                                                            workoutTitle: records.first?.workoutTitle ?? workoutTitle)
        let previousRecords = history.flatMap(\.records)
        let prior = previousRecords.filter {
            ClientAchievementEngine.sessionKey(sessionID: $0.sessionID, entryDate: $0.entryDate, workoutTitle: $0.workoutTitle) != sessionKey
        }
        let all = prior + records
        let reliable = historyIsComplete && !syncPending
        let before = ClientAchievementEngine.evaluate(records: previousRecords, today: AchievementDisplay.today)
        let after = ClientAchievementEngine.evaluate(records: all, today: AchievementDisplay.today)
        let previousEventIDs = Set(before.events.map(\.id))
        let freshEvents = reliable ? after.events.filter { $0.sessionID == sessionKey && !previousEventIDs.contains($0.id) } : []
        let candidates = freshEvents.map { event in
            WorkoutPraiseAchievement(id: event.id,
                icon: event.badgeID.flatMap { id in after.badges.first { $0.id == id }?.icon } ?? "trophy.fill",
                title: event.title, detail: event.detail, badgeID: event.badgeID)
        }
        let achievements = recordAwards ? WorkoutPraiseLedger.unawarded(candidates, clientEmail: clientEmail, sessionKey: sessionKey) : candidates
        let firstPresentation = !WorkoutPraiseLedger.hasPresented(clientEmail: clientEmail, sessionKey: sessionKey)
        if reliable && recordAwards {
            WorkoutPraiseLedger.record(achievements, clientEmail: clientEmail, sessionKey: sessionKey)
            WorkoutPraiseLedger.markPresented(clientEmail: clientEmail, sessionKey: sessionKey)
        }
        let leveledUp = reliable && (firstPresentation || !recordAwards) && after.level.number > before.level.number
        let weeklyCompleted = completedThisWeek(all, reference: entryDate)
        let workout = WorkoutHistorySession(entryDate: entryDate, workoutTitle: workoutTitle, records: records)
        return WorkoutCelebration(sessionKey: sessionKey, workoutTitle: workoutTitle, entryDate: entryDate,
            headline: completionHeadlines.randomElement() ?? "WELL DONE!",
            atariPose: AtariMascotPose.allHomePoses.randomElement() ?? .celebrating,
            message: syncPending ? "Your workout is saved on this iPhone. Your wins will update after it syncs."
                : !historyIsComplete ? "Workout saved. Refresh your history to see your latest badges and level."
                : "Another step forward. Celebrate your effort, then recover well.",
            metrics: metrics, achievements: achievements, weeklyCompleted: weeklyCompleted,
            weeklyGoal: max(weeklyGoal, 1), progress: reliable ? after : nil,
            earnedXP: reliable && (firstPresentation || !recordAwards) ? max(0, after.xp - before.xp) : 0,
            leveledUp: leveledUp, awardsPendingSync: !reliable,
            shareExercises: ProgressShareExercise.rows(from: workout.exercises))
    }

    private static func completedThisWeek(_ records: [WorkoutHistoryRecord], reference: String) -> Int {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let reference = formatter.date(from: reference) else { return 0 }
        let calendar = Calendar(identifier: .iso8601)
        return Set(records.compactMap { record -> String? in
            guard record.completedAt != nil, let date = formatter.date(from: record.entryDate),
                  calendar.isDate(date, equalTo: reference, toGranularity: .weekOfYear) else { return nil }
            return ClientAchievementEngine.sessionKey(sessionID: record.sessionID, entryDate: record.entryDate, workoutTitle: record.workoutTitle)
        }).count
    }

    private static func format(_ value: Double, suffix: String) -> String {
        let number = value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
        return number + suffix
    }
}

@MainActor
private enum WorkoutPraiseLedger {
    private static let key = "workoutPraiseAwardLedger.v1"

    static func hasPresented(clientEmail: String, sessionKey: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).contains("\(clientEmail.lowercased())|\(sessionKey)|presented")
    }

    static func markPresented(clientEmail: String, sessionKey: String) {
        var awarded = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        awarded.insert("\(clientEmail.lowercased())|\(sessionKey)|presented")
        UserDefaults.standard.set(Array(awarded).sorted(), forKey: key)
    }

    static func unawarded(
        _ achievements: [WorkoutPraiseAchievement],
        clientEmail: String,
        sessionKey: String
    ) -> [WorkoutPraiseAchievement] {
        let awarded = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        return achievements.filter { !awarded.contains(awardKey($0, clientEmail: clientEmail, sessionKey: sessionKey)) }
    }

    static func record(
        _ achievements: [WorkoutPraiseAchievement],
        clientEmail: String,
        sessionKey: String
    ) {
        guard !achievements.isEmpty else { return }
        var awarded = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        achievements.forEach { awarded.insert(awardKey($0, clientEmail: clientEmail, sessionKey: sessionKey)) }
        UserDefaults.standard.set(Array(awarded).sorted(), forKey: key)
    }

    private static func awardKey(
        _ achievement: WorkoutPraiseAchievement,
        clientEmail: String,
        sessionKey: String
    ) -> String {
        "\(clientEmail.lowercased())|\(sessionKey)|\(achievement.id)"
    }
}

struct WorkoutPraiseBanner: View {
    let item: WorkoutPraiseBannerItem

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.icon)
                .font(FWBFont.headline.weight(.black))
                .foregroundStyle(Color.black)
                .frame(width: 42, height: 42)
                .background(Color.fwbAccentFill, in: Rectangle())

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(FWBFont.headline.weight(.black))
                    .foregroundStyle(Color.fwbWarmWhite)
                Text(item.detail)
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.fwbCard, in: Rectangle())
        .overlay { Rectangle().stroke(Color.fwbLime, lineWidth: 1) }
        .shadow(color: .black.opacity(0.24), radius: 12, y: 4)
        .accessibilityElement(children: .combine)
    }
}

struct WorkoutDifficultyPromptRequest: Identifiable {
    let id = UUID()
    let workoutTitle: String
}

private enum WorkoutDifficultyRating: Int, CaseIterable, Identifiable {
    case veryEasy = 1
    case easy = 2
    case moderate = 3
    case hard = 4
    case veryHard = 5

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .veryEasy: return "VERY EASY"
        case .easy: return "EASY"
        case .moderate: return "MODERATE"
        case .hard: return "HARD"
        case .veryHard: return "VERY HARD"
        }
    }
}

struct WorkoutDifficultyPromptView: View {
    @Environment(\.dismiss) private var dismiss
    let request: WorkoutDifficultyPromptRequest
    let onEnergyChange: (Int?, Int?) -> Void
    let onCancel: (() -> Void)?
    let onComplete: (Int?) -> Void

    @State private var selection: Int?
    @State private var energyBefore: Int?
    @State private var energyAfter: Int?
    @State private var hasResolved = false

    init(
        request: WorkoutDifficultyPromptRequest,
        onEnergyChange: @escaping (Int?, Int?) -> Void = { _, _ in },
        onCancel: (() -> Void)? = nil,
        onComplete: @escaping (Int?) -> Void
    ) {
        self.request = request
        self.onEnergyChange = onEnergyChange
        self.onCancel = onCancel
        self.onComplete = onComplete
    }

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("WORKOUT COMPLETE")
                                .font(FWBFont.footnote.weight(.black))
                                .tracking(1.5)
                                .foregroundStyle(Color.fwbLime)
                            Spacer()
                            if onCancel != nil {
                                Button {
                                    cancel()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(FWBFont.body.weight(.bold))
                                        .frame(width: 44, height: 44)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Cancel and return to workout")
                                .accessibilityIdentifier("workout.difficulty.cancel")
                            }
                        }

                        Text("How was your workout?")
                            .font(FWBFont.sized(30).weight(.black))
                            .foregroundStyle(Color.fwbWarmWhite)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(request.workoutTitle.fwbTitleCased)
                            .font(FWBFont.headline.weight(.bold))
                            .foregroundStyle(Color.fwbMuted)
                            .fixedSize(horizontal: false, vertical: true)

                        Text("Congratulations for completing the workout!")
                            .font(FWBFont.subheadline)
                            .foregroundStyle(Color.fwbMuted)
                    }

                    ratingControl(
                        title: "How hard was it overall?",
                        value: $selection,
                        labels: WorkoutDifficultyRating.allCases.map { $0.title.lowercased() },
                        identifier: "workout.difficulty"
                    )

                    FWBRule()

                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("How was your energy?")
                                .font(FWBFont.title3.weight(.black))
                            Text("Rate your energy before and after this workout. Energy ratings are optional.")
                                .font(FWBFont.subheadline)
                                .foregroundStyle(Color.fwbMuted)
                        }

                        ratingControl(
                            title: "Before the workout",
                            value: $energyBefore,
                            labels: ["Very low", "Low", "Moderate", "High", "Very high"],
                            identifier: "workout.energy.before"
                        )
                        ratingControl(
                            title: "After the workout",
                            value: $energyAfter,
                            labels: ["Very low", "Low", "Moderate", "High", "Very high"],
                            identifier: "workout.energy.after"
                        )
                    }

                    HStack(spacing: 10) {
                        Button("SKIP") {
                            complete(with: nil, includeEnergy: false)
                        }
                        .buttonStyle(FWBSecondaryButtonStyle())
                        .accessibilityIdentifier("workout.difficulty.skip")

                        Button("SAVE") {
                            complete(with: selection, includeEnergy: true)
                        }
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .disabled(selection == nil)
                        .accessibilityIdentifier("workout.difficulty.save")
                    }
                }
                .padding(20)
                .padding(.bottom, 24)
                .disabled(hasResolved)
            }
        }
        .interactiveDismissDisabled()
        .onAppear {
            UIAccessibility.post(
                notification: .announcement,
                argument: "Workout complete. How was your workout?"
            )
        }
    }

    private func ratingControl(
        title: String,
        value: Binding<Int?>,
        labels: [String],
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(FWBFont.headline.weight(.bold))

            HStack(spacing: 8) {
                ForEach(1...5, id: \.self) { rating in
                    Button {
                        value.wrappedValue = value.wrappedValue == rating ? nil : rating
                    } label: {
                        Text("\(rating)")
                            .font(FWBFont.title3.weight(.black))
                            .foregroundStyle(value.wrappedValue == rating ? Color.black : Color.fwbWarmWhite)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(
                                value.wrappedValue == rating ? Color.fwbAccentFill : Color.fwbCard,
                                in: RoundedRectangle(cornerRadius: 12)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(value.wrappedValue == rating ? Color.fwbWarmWhite : Color.fwbLine, lineWidth: 1.5)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(title), \(rating), \(labels[rating - 1])")
                    .accessibilityAddTraits(value.wrappedValue == rating ? .isSelected : [])
                    .accessibilityIdentifier("\(identifier).\(rating)")
                }
            }

            HStack(alignment: .top) {
                Text("1 · \(labels[0].capitalized)")
                Spacer()
                Text("5 · \(labels[4].capitalized)")
                    .multilineTextAlignment(.trailing)
            }
            .font(FWBFont.footnote)
            .foregroundStyle(Color.fwbMuted)
        }
    }

    private func cancel() {
        guard !hasResolved else { return }
        hasResolved = true
        dismiss()
        onCancel?()
    }

    private func complete(with rating: Int?, includeEnergy: Bool) {
        guard !hasResolved else { return }
        hasResolved = true
        // Capture energy synchronously before the logger starts its save.
        onEnergyChange(includeEnergy ? energyBefore : nil, includeEnergy ? energyAfter : nil)
        dismiss()
        Task { @MainActor in
            await Task.yield()
            onComplete(rating)
        }
    }
}

struct WorkoutAnalysisButton: View {
    let identifier: String
    let makeAnalysis: () async -> WorkoutAnalysis?
    @State private var analysis: WorkoutAnalysis?
    @State private var isAnalyzing = false

    var body: some View {
        Button {
            isAnalyzing = true
        } label: {
            Group {
                if isAnalyzing {
                    ProgressView()
                        .accessibilityLabel("Loading workout analysis")
                } else {
                    Label("Analyze Workout", systemImage: "chart.bar.xaxis")
                }
            }
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbLime)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(minHeight: 44)
                .background(Color.fwbCard, in: Capsule())
                .overlay { Capsule().strokeBorder(Color.fwbLime, lineWidth: 1) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .disabled(isAnalyzing)
        .task(id: isAnalyzing) {
            guard isAnalyzing else { return }
            let result = await makeAnalysis()
            guard !Task.isCancelled else { return }
            analysis = result
            isAnalyzing = false
        }
        .sheet(item: $analysis) { analysis in
            WorkoutAnalysisView(analysis: analysis)
                .presentationDetents([.large])
        }
    }
}

struct WorkoutAnalysisHistoryView: View {
    @Environment(\.activeWorkoutSessionStore) private var activeWorkout
    @ObservedObject var history: WorkoutHistoryStore
    let clientEmail: String
    let isPreview: Bool
    @StateObject private var library = ExerciseLibraryStore()
    @State private var queued: [WorkoutHistorySession] = []
    @State private var didLoadQueue = false
    @State private var analysis: WorkoutAnalysis?

    var body: some View {
        let sessions = WorkoutAnalysis.savedHistory(history.sessions, queued: queued)
        let available = WorkoutAnalysis.savedAnalyses(in: sessions, activeSessionID: activeWorkout?.session?.id)
        ScrollView {
            if available.isEmpty {
                emptyState
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(available) { session in
                        Button {
                            analysis = WorkoutAnalysis.atCompletion(
                                session, exerciseIdentity: ExerciseHistoryIdentity(approvedExercises: library.exercises),
                                history: sessions, historyComplete: history.hasCompleteHistory
                            )
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "chart.bar.xaxis")
                                    .foregroundStyle(Color.fwbHeading)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(session.workoutTitle.fwbWorkoutDisplayTitle.fwbTitleCased)
                                        .font(FWBFont.subheadline.weight(.semibold))
                                        .foregroundStyle(Color.fwbInk)
                                    Text(WorkoutHistoryFormat.date(session.entryDate))
                                        .font(FWBFont.footnote)
                                        .foregroundStyle(Color.fwbMuted)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(FWBFont.footnote.weight(.semibold))
                                    .foregroundStyle(Color.fwbMuted)
                                    .accessibilityHidden(true)
                            }
                            .padding(.vertical, 10)
                            .frame(minHeight: 54)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens this workout’s analysis")
                        .accessibilityIdentifier("profile.workoutAnalysis.session")
                        FWBRule()
                    }
                }
                .padding(FWBLayout.pagePadding)
            }
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .navigationTitle("Workout Analysis")
        .navigationBarTitleDisplayMode(.inline)
        .clientCloseNavigation(true, accessibilityID: "profile.workoutAnalysis.close")
        .task {
            guard !isPreview else { return }
            async let refreshLibrary: Void = library.loadIfNeeded()
            await refresh()
            await refreshLibrary
        }
        .refreshable { await refresh(forceReload: true) }
        .sheet(item: $analysis) { analysis in
            WorkoutAnalysisView(analysis: analysis)
                .presentationDetents([.large])
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !isPreview && (!didLoadQueue || history.state == .loading || history.state == .idle) {
            ProgressView("Loading workout analysis…")
                .frame(maxWidth: .infinity)
                .padding(28)
        } else if case .failed(let message) = history.state {
            ContentUnavailableView {
                Label("Couldn’t load workout analysis", systemImage: "chart.bar.xaxis")
            } description: {
                Text(message)
            } actions: {
                Button("Retry") { Task { await refresh() } }
            }
        } else {
            ContentUnavailableView("No workout analyses yet", systemImage: "chart.bar.xaxis",
                                   description: Text("Finish a workout to see its analysis here."))
        }
    }

    private func refresh(forceReload: Bool = false) async {
        guard !isPreview else { return }
        let queue = await OfflineWorkoutRepository.shared.queuedSessions()
        guard !Task.isCancelled else { return }
        queued = WorkoutAnalysis.queuedHistory(queue, email: clientEmail)
        didLoadQueue = true
        if forceReload || !history.hasCompleteHistory {
            await history.reload(email: clientEmail)
        }
    }
}

private struct WorkoutAnalysisView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let analysis: WorkoutAnalysis

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(analysis.workoutTitle.fwbWorkoutDisplayTitle.fwbTitleCased)
                        .font(FWBFont.title2.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    Text(WorkoutHistoryFormat.date(analysis.entryDate))
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                    if analysis.metrics.isEmpty {
                        Text("There aren’t any recorded metrics to analyze for this workout.")
                            .foregroundStyle(Color.fwbMuted)
                    } else {
                        metricGrid(analysis.metrics)
                        ForEach(analysis.highlights, id: \.self) { highlight in
                            Label(highlight, systemImage: "chart.bar.fill")
                                .font(FWBFont.subheadline)
                                .foregroundStyle(Color.fwbLime)
                        }
                    }
                    if analysis.exercises.contains(where: { $0.comparison != nil }) {
                        Text("Next workout")
                            .font(FWBFont.title3.weight(.bold))
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("workoutAnalysis.nextWorkout")
                    }
                    ForEach(analysis.exercises) { exercise in
                        FWBRule()
                        Text(exercise.name.fwbTitleCased)
                            .font(FWBFont.headline.weight(.bold))
                            .accessibilityAddTraits(.isHeader)
                        if let comparison = exercise.comparison {
                            nextWorkoutTargets(comparison)
                            exerciseComparison(comparison)
                        }
                        metricGrid(exercise.metrics)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(FWBLayout.pagePadding)
            }
            .foregroundStyle(Color.fwbWarmWhite)
            .background(Color.fwbBackground.ignoresSafeArea())
            .navigationTitle("Workout Analysis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("workoutAnalysis.done")
                }
            }
            .accessibilityIdentifier("workoutAnalysis.summary")
        }
    }

    private func nextWorkoutTargets(_ comparison: WorkoutAnalysisComparison) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(comparison.nextWorkoutAction)
                .font(FWBFont.subheadline.weight(.bold))
                .foregroundStyle(Color.fwbLime)
            Text(comparison.next.reason)
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: false, vertical: true)

            let targets = comparison.next.targets
            if let first = targets.first, targets.count > 1,
               targets.enumerated().allSatisfy({ index, target in
                   target.setNumber == index + 1 && target.weight == first.weight && target.reps == first.reps
               }) {
                comparisonLine("\(targets.count) sets", WorkoutAnalysisComparison.targetText(first))
            } else {
                ForEach(targets, id: \.setNumber) { target in
                    comparisonLine("Set \(target.setNumber)", WorkoutAnalysisComparison.targetText(target))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
        .accessibilityElement(children: .contain)
    }

    private func exerciseComparison(_ comparison: WorkoutAnalysisComparison) -> some View {
        let results = [
            comparison.previous.map {
                WorkoutCelebrationMetric(title: "Previous · \(WorkoutHistoryFormat.date($0.entryDate))",
                                         value: "\(WorkoutAnalysisComparison.load($0.weight)) × \($0.reps)")
            },
            comparison.current.map {
                WorkoutCelebrationMetric(title: "Top set this workout", value: "\(WorkoutAnalysisComparison.load($0.weight)) × \($0.reps)")
            }
        ].compactMap { $0 }

        return VStack(alignment: .leading, spacing: 8) {
            if !results.isEmpty { metricGrid(results) }
            if let current = comparison.current, let previous = comparison.previous {
                Text(workoutChange(current, from: previous))
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbLime)
            } else if comparison.previous == nil {
                Text("No comparable previous working set.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func workoutChange(_ current: WorkoutAnalysisComparison.Result,
                               from previous: WorkoutAnalysisComparison.Result) -> String {
        var changes: [String] = []
        let weightDifference = current.weight - previous.weight
        if weightDifference != 0 {
            changes.append("\(WorkoutAnalysisComparison.load(abs(weightDifference))) \(weightDifference > 0 ? "heavier" : "lighter")")
        }
        let repDifference = current.reps - previous.reps
        if repDifference != 0 {
            let unit = abs(repDifference) == 1 ? "rep" : "reps"
            changes.append("\(abs(repDifference)) \(unit) \(repDifference > 0 ? "more" : "fewer")")
        }
        return changes.isEmpty ? "Same weight and reps." : changes.joined(separator: " · ")
    }

    private func comparisonLine(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
            Text(value)
                .font(FWBFont.subheadline.weight(.semibold))
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func metricGrid(_ metrics: [WorkoutCelebrationMetric]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading),
                                  count: dynamicTypeSize.isAccessibilitySize ? 1 : 2),
                  alignment: .leading, spacing: 12) {
            ForEach(metrics) { metric in
                VStack(alignment: .leading, spacing: 4) {
                    Text(metric.title)
                        .font(FWBFont.footnote.weight(.semibold))
                        .foregroundStyle(Color.fwbMuted)
                    Text(metric.value)
                        .font(FWBFont.headline.weight(.bold))
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct WorkoutCelebrationView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.clientMotionDisabled) private var clientMotionDisabled
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    let celebration: WorkoutCelebration
    var showsAnalysis = true
    var onContinue: () -> Void = {}

    @State private var isAnimated = false
    @State private var animatedWeeklyProgress = 0.0
    @State private var isGoalCelebrated = false
    @State private var revealedAchievementIDs: Set<String> = []

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()

            if !reduceMotion && !clientMotionDisabled {
                WorkoutCelebrationBurst(isActive: isAnimated)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    celebrationHero
                    if showsAnalysis, let analysis = celebration.analysis {
                        if let exercise = analysis.nextWorkoutPreview, let comparison = exercise.comparison {
                            nextWorkoutCard(exercise: exercise, comparison: comparison, analysis: analysis)
                        } else {
                            WorkoutAnalysisButton(identifier: "celebration.analyze") { analysis }
                        }
                    }
                    summaryCard
                    if let progress = celebration.progress {
                        if celebration.earnedXP > 0 {
                            Label("+\(celebration.earnedXP) XP earned", systemImage: "sparkles")
                                .font(FWBFont.title3.weight(.bold)).foregroundStyle(Color.fwbLime)
                        }
                        ClientAchievementLevelCard(snapshot: progress)
                    }
                    weeklyGoalCard

                    if !celebration.achievements.isEmpty {
                        achievementSection
                    }

                    ProgressSharePanel(summary: .workout(celebration))

                    Button("Continue") {
                        dismiss()
                        onContinue()
                    }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .accessibilityIdentifier("celebration.continue")
                }
                .padding(20)
                .padding(.bottom, 24)
            }
        }
        .interactiveDismissDisabled()
        .task {
            UIAccessibility.post(notification: .announcement, argument: celebration.headline)
            await runCelebrationAnimation()
        }
    }

    private func nextWorkoutCard(exercise: WorkoutAnalysisExercise, comparison: WorkoutAnalysisComparison,
                                 analysis: WorkoutAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Next workout", systemImage: "arrow.forward.circle")
                .font(FWBFont.headline.weight(.bold))
                .foregroundStyle(Color.fwbLime)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("celebration.nextWorkout")
            Text(exercise.name.fwbTitleCased)
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbWarmWhite)
            Text(comparison.nextWorkoutAction)
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
            if let detail = comparison.previewDetail {
                Text(detail)
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
            }
            WorkoutAnalysisButton(identifier: "celebration.analyze") { analysis }
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
    }

    private var celebrationHero: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("WORKOUT COMPLETE", systemImage: "checkmark.seal.fill")
                .font(FWBFont.footnote.weight(.black))
                .tracking(1.5)
                .foregroundStyle(Color.fwbFocus)
            Text(celebration.headline)
                .font(FWBFont.largeTitle.weight(.black))
                .foregroundStyle(Color.fwbInk)
                .fixedSize(horizontal: false, vertical: true)
            Text(celebration.message)
                .font(FWBFont.headline)
                .foregroundStyle(Color.fwbTextMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer(minLength: 0)
                AtariMascotView(pose: celebration.atariPose, width: 104, height: 109)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 230, alignment: .bottomLeading)
        .fwbCardSurface()
        .scaleEffect(isAnimated ? 1 : 0.96)
        .opacity(isAnimated ? 1 : 0)
        .accessibilityElement(children: .combine)
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(celebration.workoutTitle.fwbTitleCased)
                .font(FWBFont.footnote.weight(.black))
                .tracking(1)
                .foregroundStyle(Color.fwbLime)

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2),
                alignment: .leading,
                spacing: 12
            ) {
                ForEach(celebration.metrics) { metric in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(metric.title)
                            .font(FWBFont.footnote.weight(.bold))
                            .foregroundStyle(Color.fwbMuted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                        Text(metric.value)
                            .font(FWBFont.title3.weight(.black))
                            .foregroundStyle(Color.fwbWarmWhite)
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .fwbCard()
    }

    private var weeklyGoalCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("WEEKLY GOAL")
                        .font(FWBFont.footnote.weight(.black))
                        .tracking(1)
                        .foregroundStyle(Color.fwbLime)
                    Text(celebration.weeklyCompleted >= celebration.weeklyGoal ? "GOAL COMPLETE" : "KEEP BUILDING")
                        .font(FWBFont.title3.weight(.black))
                        .foregroundStyle(Color.fwbWarmWhite)
                }
                Spacer()
                HStack(spacing: 8) {
                    if didMeetWeeklyGoal {
                        Image(systemName: "checkmark.seal.fill")
                            .font(FWBFont.title2.weight(.black))
                            .foregroundStyle(Color.fwbLime)
                            .scaleEffect(isGoalCelebrated ? 1 : 0.55)
                            .rotationEffect(.degrees(isGoalCelebrated ? 0 : -18))
                            .opacity(isGoalCelebrated ? 1 : 0)
                    }
                    Text("\(min(celebration.weeklyCompleted, celebration.weeklyGoal))/\(celebration.weeklyGoal)")
                        .font(FWBFont.title2.weight(.black))
                        .foregroundStyle(Color.fwbLime)
                }
            }

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.fwbSurface)
                    Rectangle()
                        .fill(Color.fwbAccentFill)
                        .frame(width: geometry.size.width * animatedWeeklyProgress)
                }
            }
            .frame(height: 8)
        }
        .fwbCard()
        .accessibilityElement(children: .combine)
    }

    private var achievementSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ACHIEVEMENT\(celebration.achievements.count == 1 ? "" : "S") EARNED")
                .font(FWBFont.footnote.weight(.black))
                .tracking(1)
                .foregroundStyle(Color.fwbLime)

            ForEach(Array(celebration.achievements.enumerated()), id: \.element.id) { index, achievement in
                let awardLayout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
                awardLayout {
                    ClientAchievementArtwork(badgeID: achievement.badgeID ?? "pr-1", size: 72)
                        .scaleEffect(isAnimated ? 1 : 0.2)
                        .rotationEffect(.degrees(isAnimated ? 0 : -18))
                        .animation(
                            reduceMotion || clientMotionDisabled ? nil : .spring(response: 0.6, dampingFraction: 0.58).delay(0.22 + Double(index) * 0.12),
                            value: isAnimated
                        )

                    VStack(alignment: .leading, spacing: 4) {
                        Text(achievement.title)
                            .font(FWBFont.headline.weight(.black))
                            .foregroundStyle(Color.fwbWarmWhite)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(achievement.detail)
                            .font(FWBFont.subheadline)
                            .foregroundStyle(Color.fwbMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fwbCard()
                .scaleEffect(revealedAchievementIDs.contains(achievement.id) ? 1 : 0.9)
                .offset(y: revealedAchievementIDs.contains(achievement.id) ? 0 : 14)
                .opacity(revealedAchievementIDs.contains(achievement.id) ? 1 : 0)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var weeklyProgress: Double {
        min(Double(celebration.weeklyCompleted) / Double(max(celebration.weeklyGoal, 1)), 1)
    }

    private var didMeetWeeklyGoal: Bool {
        celebration.weeklyCompleted >= max(celebration.weeklyGoal, 1)
    }

    @MainActor
    private func runCelebrationAnimation() async {
        if reduceMotion || clientMotionDisabled {
            isAnimated = true
            animatedWeeklyProgress = weeklyProgress
            isGoalCelebrated = didMeetWeeklyGoal
            revealedAchievementIDs = Set(celebration.achievements.map(\.id))
            return
        }

        withAnimation(.spring(response: 0.55, dampingFraction: 0.72)) { isAnimated = true }
        try? await Task.sleep(nanoseconds: 180_000_000)
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.7)) { animatedWeeklyProgress = weeklyProgress }

        if didMeetWeeklyGoal {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.62)) { isGoalCelebrated = true }
        }

        for achievement in celebration.achievements {
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.44, dampingFraction: 0.7)) {
                _ = revealedAchievementIDs.insert(achievement.id)
            }
        }
    }
}

private struct WorkoutCelebrationBurst: View {
    let isActive: Bool

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                ForEach(0..<22, id: \.self) { index in
                    Capsule()
                        .fill(index.isMultiple(of: 3) ? Color.fwbLime : index.isMultiple(of: 2) ? Color.fwbAccentFill : Color.fwbWarmWhite)
                        .frame(width: index.isMultiple(of: 2) ? 7 : 10, height: 18)
                        .rotationEffect(.degrees(isActive ? Double(index * 47) : 0))
                        .position(
                            x: isActive ? CGFloat((index * 73) % max(Int(geometry.size.width), 1)) : geometry.size.width / 2,
                            y: isActive ? CGFloat(70 + (index * 89) % max(Int(geometry.size.height), 120)) : 90
                        )
                        .opacity(isActive ? 0 : 1)
                        .animation(.easeOut(duration: 1.15).delay(Double(index % 5) * 0.035), value: isActive)
                }
            }
        }
    }
}
