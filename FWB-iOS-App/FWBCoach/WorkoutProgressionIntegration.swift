import Foundation
import Supabase

/// Planned targets belong to the session, not to the number of sets left after editing.
enum WorkoutProgressionIntegration {
    static func withGoalTargets(_ exercise: Exercise, drafts: [WorkoutSetDraft], goals: ClientFitnessGoals?) -> Exercise {
        guard let goals, exercise.prescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              exercise.progression == nil, !exercise.hasInvalidProgression else { return exercise }
        let workingSets = drafts.filter { $0.exerciseCode == exercise.code &&
            $0.exerciseName == exercise.name && $0.setType == .working }.count
        guard let progression = goals.progression(for: exercise, sets: max(1, workingSets)) else { return exercise }
        return Exercise(code: exercise.code, name: exercise.name, rest: exercise.rest,
                        instructions: exercise.instructions, video: exercise.video, progression: progression)
    }

    static func loggerRecommendations(exercises: [Exercise], drafts: [WorkoutSetDraft],
                                      sessions: [WorkoutHistorySession], gym: String?,
                                      goals: ClientFitnessGoals?, sessionID: UUID,
                                      historyComplete: Bool, now: Date = Date()) -> [String: WorkoutProgressionRecommendation] {
        var recordsByExercise: [String: [WorkoutHistoryRecord]] = [:]
        if historyComplete {
            for session in sessions {
                guard !Task.isCancelled else { return [:] }
                for record in session.records where WorkoutGym.matches(record.gymName, selectedGym: gym) {
                    recordsByExercise[WorkoutProgression.exerciseKey(record.exerciseName), default: []].append(record)
                }
            }
        }
        var recommendations: [String: WorkoutProgressionRecommendation] = [:]
        for exercise in exercises where !exercise.name.isEmpty {
            guard !Task.isCancelled else { return [:] }
            let plannedExercise = withGoalTargets(exercise, drafts: drafts, goals: goals)
            guard let config = config(for: plannedExercise, drafts: drafts) else {
                recommendations[exercise.code] = WorkoutProgressionRecommendation(kind: "baseline", reason: "Add a reps-per-set target to this exercise to build comparable progression history.", targets: [])
                continue
            }
            guard config.enabled else { continue }
            // The workout entry screen uses pounds.
            guard config.unit == "lb" else {
                recommendations[exercise.code] = WorkoutProgressionRecommendation(kind: "baseline", reason: "This plan uses kilograms. Review its targets with your coach before entering weights in this pounds-based logger.", targets: [])
                continue
            }
            recommendations[exercise.code] = WorkoutProgression.recommend(config: config,
                history: recordsByExercise[config.exerciseKey] ?? [], now: now, excludedSessionID: sessionID,
                historyComplete: historyComplete, goalBased: exercise.progression == nil && plannedExercise.progression != nil)
        }
        return recommendations
    }

    static func recommendedRepRange(for exercise: Exercise, drafts: [WorkoutSetDraft]) -> ClosedRange<Int>? {
        guard let config = config(for: exercise, drafts: drafts), config.enabled else { return nil }
        return config.repMin...config.repMax
    }

    /// Show prescribed reps as guidance. A single exact target can be used when
    /// logging a blank field; a range still needs an exact performed count.
    static func recommendedRepsPlaceholder(for exercise: Exercise, drafts: [WorkoutSetDraft], setNumber: Int = 1) -> String? {
        if let range = recommendedRepRange(for: exercise, drafts: drafts) {
            return range.lowerBound == range.upperBound
                ? String(range.lowerBound)
                : "\(range.lowerBound)–\(range.upperBound)"
        }
        // Coach and generated prescriptions still provide guidance when progression is off.
        // Ranges still require an exact completed rep count when logging.
        var target = exercise.prescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }
        target = target.replacingOccurrences(of: #"\s*@\s*[\d.]+\s*(?:lb|kg)\s*$"#, with: "", options: .regularExpression)
        target = target.replacingOccurrences(of: #"^\s*\d{1,2}\s*(?:sets?|rounds?)\s*(?:[x×]|of)?\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
        target = target.replacingOccurrences(of: #"^\s*\d{1,2}\s*[x×]\s*"#, with: "", options: .regularExpression)
        target = target.replacingOccurrences(of: #"\s*[x×]\s*\d{1,2}\s*(?:sets?|rounds?)\s*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        target = target.replacingOccurrences(of: #"\s*\d{1,2}\s*(?:sets?|rounds?)\s*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        target = target.replacingOccurrences(of: #"\s*reps?\b"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let values = target.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let pattern = #"^\d{1,3}(?:\s*[-–—−]\s*\d{1,3})?(?:\s*(?:/side|per side|each))?$"#
        guard !values.isEmpty, values.allSatisfy({ $0.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }) else { return nil }
        return values[min(max(setNumber - 1, 0), values.count - 1)]
            .replacingOccurrences(of: #"\s*[-—−]\s*"#, with: "–", options: .regularExpression)
    }

    static func config(for exercise: Exercise, drafts: [WorkoutSetDraft]) -> WorkoutProgressionConfig? {
        let rows = drafts.filter { $0.exerciseCode == exercise.code && $0.exerciseName == exercise.name && $0.setType == .working }
        if let frozen = rows.compactMap(\.progressionTarget).first { return frozen }
        guard !rows.contains(where: \.isCompleted) else { return nil }
        return WorkoutProgression.defaultConfig(for: exercise, plannedSets: rows.count)
    }

    /// Older quick-workout snapshots saved library prescriptions with manually added exercises.
    static func removingLegacyQuickWorkoutTargets(
        exercises: [Exercise], drafts: [WorkoutSetDraft]
    ) -> (exercises: [Exercise], drafts: [WorkoutSetDraft]) {
        var cleanedNamesByCode: [String: String] = [:]
        let cleanedExercises = exercises.map { exercise -> Exercise in
            let suffix = exercise.code.dropFirst(3)
            guard exercise.code.hasPrefix("ADD"), !suffix.isEmpty, suffix.allSatisfy(\.isNumber),
                  !exercise.prescription.isEmpty, exercise.progression == nil else { return exercise }
            cleanedNamesByCode[exercise.code] = exercise.name
            return Exercise(code: exercise.code, name: exercise.name, rest: exercise.rest,
                            instructions: exercise.instructions, video: exercise.video)
        }
        let cleanedDrafts = drafts.map { draft -> WorkoutSetDraft in
            guard cleanedNamesByCode[draft.exerciseCode] == draft.exerciseName else { return draft }
            var cleaned = draft
            cleaned.progressionTarget = nil
            return cleaned
        }
        return (cleanedExercises, cleanedDrafts)
    }

    static func freeze(exercises: [Exercise], drafts: [WorkoutSetDraft]) -> [WorkoutSetDraft] {
        var result = drafts
        for exercise in exercises {
            guard let config = config(for: exercise, drafts: drafts), config.unit == "lb" else { continue }
            for index in result.indices where result[index].exerciseCode == exercise.code
                && result[index].exerciseName == exercise.name && result[index].setType == .working
                && result[index].progressionTarget == nil {
                result[index].progressionTarget = config
            }
        }
        return result
    }

    /// Fill each empty field independently. Logged sets and nonstandard sets are never touched.
    static func applying(_ targets: [WorkoutProgressionTarget], to exercise: Exercise,
                         drafts: [WorkoutSetDraft]) -> [WorkoutSetDraft] {
        var result = drafts
        for index in result.indices where result[index].exerciseCode == exercise.code
            && result[index].exerciseName == exercise.name && result[index].setType == .working
            && !result[index].isCompleted {
            guard let target = targets.first(where: { $0.setNumber == result[index].setNumber }) else { continue }
            if result[index].weight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result[index].weight = number(target.weight)
            }
            if result[index].reps.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result[index].reps = String(target.reps)
            }
        }
        return result
    }

    /// Retain coach effort/increment preferences while keeping edited prescriptions truthful.
    static func revisedConfig(from exercise: Exercise, name: String, prescription: String) -> WorkoutProgressionConfig? {
        guard WorkoutProgression.exerciseKey(exercise.name) == WorkoutProgression.exerciseKey(name),
              var config = exercise.progression else { return nil }
        guard exercise.prescription != prescription else { return config }
        if let parsed = WorkoutProgression.defaultConfig(name: name, prescription: prescription, plannedSets: nil) {
            config.repMin = parsed.repMin
            config.repMax = parsed.repMax
            config.plannedSets = parsed.plannedSets
        } else {
            config.enabled = false
        }
        return config
    }

    static func recoveryConfig(for exercise: Exercise) -> WorkoutProgressionConfig? {
        guard var config = WorkoutProgression.defaultConfig(for: exercise, plannedSets: nil) else { return nil }
        config.enabled = false
        return config
    }

    static func json(_ config: WorkoutProgressionConfig?) -> WorkoutLayoutJSON {
        guard let config, let data = try? JSONEncoder().encode(config),
              let value = try? JSONDecoder().decode(WorkoutLayoutJSON.self, from: data) else { return .null }
        return value
    }

    static func token(_ config: WorkoutProgressionConfig?) -> String {
        guard let config else { return "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(config)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    static func isMissingTargetColumn(_ error: Error) -> Bool {
        guard let databaseError = error as? PostgrestError,
              let code = databaseError.code, ["42703", "PGRST204"].contains(code) else { return false }
        return databaseError.message.lowercased().contains("progression_target")
    }

    static func number(_ value: Double) -> String {
        value.rounded() == value ? String(format: "%.0f", value) : String(value)
    }
}

/// Guidance for an unlogged working set. Exact placeholder values are copied
/// into blank fields only when the client logs the set.
struct WorkoutSetFieldGuidance {
    let previous: WorkoutHistoryRecord?
    let weight: String
    let reps: String
    let planRepTarget: String?

    init(previous: WorkoutHistoryRecord?, weight: String, reps: String, planRepTarget: String? = nil) {
        self.previous = previous
        self.weight = weight
        self.reps = reps
        self.planRepTarget = planRepTarget
    }

    /// A placeholder becomes a logged value only when it represents one exact,
    /// valid number. A rep range is a target, not a completed rep count.
    func applyingToBlankFields(of draft: WorkoutSetDraft) -> WorkoutSetDraft {
        var resolved = draft
        let suggestedWeight = weight.trimmingCharacters(in: .whitespacesAndNewlines)
        if resolved.weight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let value = Double(suggestedWeight), value.isFinite, value >= 0 {
            resolved.weight = suggestedWeight
        }
        let suggestedReps = reps.trimmingCharacters(in: .whitespacesAndNewlines)
        if resolved.setType != .timed,
           resolved.reps.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let value = Double(suggestedReps), value.isFinite, value > 0 {
            resolved.reps = suggestedReps
        }
        return resolved
    }

    static func make(
        for exercise: Exercise,
        draft: WorkoutSetDraft,
        drafts: [WorkoutSetDraft],
        previousRecords: [Int: WorkoutHistoryRecord]
    ) -> Self {
        if draft.setType == .timed {
            let previous = previousRecords[draft.setNumber]
            let weight = previous.map { WorkoutParityModel.numberStringForDisplay($0.weightUsed) } ?? "0"
            return Self(previous: previous, weight: weight, reps: "0")
        }
        guard draft.setType == .working else {
            return Self(previous: nil, weight: "0", reps: "0")
        }

        let eligible = previousRecords.filter { _, record in
            record.resolvedSetType == .working && record.weightUsed.isFinite && record.weightUsed >= 0
                && record.reps.map { $0.isFinite && $0 > 0 } == true
        }
        // A new plan may have more sets than the last session. Use its final
        // completed set for those extra rows rather than hiding useful history.
        let nearestNumber = eligible[draft.setNumber] != nil ? draft.setNumber
            : (eligible.keys.filter { $0 < draft.setNumber }.max() ?? eligible.keys.min())
        let previous = nearestNumber.flatMap { eligible[$0] }
        let weight = previous.map { WorkoutParityModel.numberStringForDisplay($0.weightUsed) } ?? "0"
        let planRepTarget = previous == nil ? WorkoutProgressionIntegration.recommendedRepsPlaceholder(
            for: exercise, drafts: drafts, setNumber: draft.setNumber
        ) : nil
        let reps = previous?.reps.map(WorkoutParityModel.numberStringForDisplay) ?? planRepTarget ?? "0"
        return Self(previous: previous, weight: weight, reps: reps, planRepTarget: planRepTarget)
    }
}
