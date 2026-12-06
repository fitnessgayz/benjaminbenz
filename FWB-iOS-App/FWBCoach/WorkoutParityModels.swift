import Foundation

enum WorkoutMuscleTarget: String, CaseIterable {
    case chest = "Chest", back = "Back", shoulders = "Shoulders"
    case biceps = "Biceps", triceps = "Triceps", forearms = "Forearms"
    case core = "Core", glutes = "Glutes", quads = "Quads"
    case hamstrings = "Hamstrings", calves = "Calves", hips = "Hips"
    case neck = "Neck", fullBody = "Full Body"

    init?(muscle: String) {
        switch muscle.lowercased() {
        case "front delts", "rear delts", "side delts": self = .shoulders
        default:
            guard let target = Self.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(muscle) == .orderedSame }) else {
                return nil
            }
            self = target
        }
    }
}

struct WorkoutExerciseBrowseCatalog: Sendable {
    struct Entry: Identifiable, Sendable {
        let name: String
        let canonicalName: String
        let displayName: String
        let category: String
        let primaryMuscle: String
        let muscles: [String]
        let equipment: String
        let aliases: [String]
        let substitutionGroup: String
        let recentRank: Int?
        let useCount: Int

        var id: String { name }
        var muscleSummary: String { muscles.joined(separator: " · ") }
        var muscleTarget: WorkoutMuscleTarget? { WorkoutMuscleTarget(muscle: primaryMuscle) }
        var fallbackIconSymbol: String { WorkoutExerciseBrowseCatalog.fallbackIconSymbol(for: category) }
    }

    struct Section: Identifiable {
        let muscle: String
        let entries: [Entry]
        var id: String { muscle }
    }

    struct Family: Identifiable {
        let id: String
        let title: String
        let entries: [Entry]
    }

    private static let equipmentPattern = #"smith machine|trap[ -]?bar|ez[ -]?bar|bodyweight|dumbbells?|barbells?|kettlebells?|cables?|machines?|bands?|suspension"#
    private static let equipmentInName = try! NSRegularExpression(
        pattern: "^(\(equipmentPattern))[ -]+(.+)$|^(.+?)[ -]+(\(equipmentPattern))$|^(incline|decline|flat) (\(equipmentPattern)) (.+)$",
        options: .caseInsensitive
    )

    static func displayName(for name: String) -> String {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.hasSuffix(")"),
              let match = equipmentInName.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)) else {
            return title.fwbTitleCased
        }

        func capture(_ index: Int) -> String? {
            Range(match.range(at: index), in: title).map { String(title[$0]) }
        }

        let equipment = capture(1) ?? capture(4) ?? capture(6) ?? ""
        let equipmentName = switch ExerciseNameIdentity.displayKey(for: equipment) {
        case "trapbar", "trap bar": "Trap Bar"
        case "ezbar", "ez bar": "EZ Bar"
        default: singularSearchWord(equipment.lowercased()).fwbTitleCased
        }
        var movement = capture(2) ?? capture(3) ?? capture(7) ?? title
        if equipmentName == "Barbell", movement.caseInsensitiveCompare("Back Squat") == .orderedSame {
            movement = "Squat"
        }
        if let angle = capture(5) {
            if ["Dumbbell", "Barbell"].contains(equipmentName), ["press", "chest press"].contains(movement.lowercased()) {
                movement = "Bench Press"
            }
            movement = "\(angle) \(movement)"
        }
        return "\(movement.fwbTitleCased) (\(equipmentName))"
    }

    private static func searchWords(_ value: String) -> [String] {
        let words = ExerciseNameIdentity.displayKey(for: value)
            .replacingOccurrences(of: "pull down", with: "pulldown")
            .split(separator: " ").map(String.init)
        return words.enumerated().map { index, word in
            if word == "one", index + 1 < words.count, ["arm", "leg"].contains(words[index + 1]) { return "single" }
            switch word {
            case "db", "dbs", "dumbell", "dumbells": return "dumbbell"
            case "bb": return "barbell"
            case "kb", "kbs": return "kettlebell"
            default: return singularSearchWord(word)
            }
        }
    }

    private static func singularSearchWord(_ word: String) -> String {
        guard word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss"), !word.hasSuffix("us") else {
            return word
        }
        if word.hasSuffix("ies"), word.count > 4 { return String(word.dropLast(3)) + "y" }
        if ["sses", "ches", "shes", "xes", "zes"].contains(where: word.hasSuffix) {
            return String(word.dropLast(2))
        }
        return String(word.dropLast())
    }

    private static func family(for entry: Entry) -> (key: String, title: String) {
        let name = searchWords(entry.name).joined(separator: " ")
        let muscle = entry.primaryMuscle

        // Keep this list narrow. A shared movement pattern (for example, every
        // horizontal press) does not mean two exercises are variations of one lift.
        let groups: [(String, String, (String) -> Bool)] = [
            ("chest", "Chest Press", { $0.contains("bench press") || $0.contains("chest press")
                || $0.contains("dumbbell press") }),
            ("chest", "Chest Fly", { $0.contains("chest fly") || $0.contains("cable fly") || $0.contains("pec deck") }),
            ("chest", "Push-Up", { $0.contains("push up") }),
            ("back", "Lat Pulldown", { $0.contains("lat pulldown") && !$0.contains("straight arm") }),
            ("back", "Straight-Arm Pulldown", { $0.contains("straight arm") && $0.contains("pulldown") }),
            ("back", "Row", { $0.contains("row") && !$0.contains("upright row") }),
            ("back", "Pull-Up", { $0.contains("pull up") && !$0.contains(" or ") }),
            ("shoulders", "Shoulder Press", { $0.contains("shoulder press") || $0.contains("overhead press") }),
            ("shoulders", "Lateral Raise", { $0.contains("lateral raise") }),
            ("biceps", "Biceps Curl", { $0.contains("curl") }),
            ("triceps", "Triceps Pushdown", { $0.contains("tricep") && ($0.contains("pushdown") || $0.contains("pressdown") || $0.contains("pulldown")) }),
            ("triceps", "Triceps Kickback", { $0.contains("tricep") && $0.contains("kickback") }),
            ("triceps", "Skull Crusher", { $0.contains("skull crusher") }),
            ("triceps", "Triceps Extension", { $0.contains("tricep") && ($0.contains("extension") || $0.contains(" ext")) }),
            ("triceps", "Triceps Dip", { $0.contains("dip") }),
            ("triceps", "Triceps Press", { $0.contains("press") || $0 == "tricep push" }),
            ("quads", "Leg Press", { $0.contains("leg press") }),
            ("quads", "Squat", { Self.isSquatVariation($0) }),
            ("glutes", "Squat", { Self.isSquatVariation($0) }),
            ("full body", "Squat", { Self.isSquatVariation($0) }),
            ("quads", "Deadlift", { $0.contains("deadlift") || $0.contains(" rdl") }),
            ("glutes", "Deadlift", { $0.contains("deadlift") || $0.contains(" rdl") }),
            ("hamstrings", "Deadlift", { $0.contains("deadlift") || $0.contains(" rdl") }),
            ("full body", "Deadlift", { $0.contains("deadlift") || $0.contains(" rdl") }),
            ("quads", "Lunge", { $0.contains("lunge") }),
            ("glutes", "Lunge", { $0.contains("lunge") }),
            ("hamstrings", "Leg Curl", { $0.contains("leg curl") }),
            ("glutes", "Hip Thrust", { $0.contains("hip thrust") }),
            ("glutes", "Glute Bridge", { $0.contains("glute bridge") || $0.contains("floor bridge") }),
            ("glutes", "Glute Kickback", { $0.contains("glute kickback") || $0.contains("machine kickback") }),
            ("calves", "Calf Raise", { $0.contains("calf raise") }),
            ("core", "Sit-Up", { $0 == "sit up" || $0.contains(" sit up") }),
            ("core", "Plank", { $0 == "plank" || $0.contains(" plank") && !$0.contains("side plank") }),
            ("core", "Side Plank", { $0.contains("side plank") })
        ]
        if let group = groups.first(where: { $0.0 == muscle.lowercased() && $0.2(name) }) {
            return (group.1.lowercased(), group.1)
        }
        return (name, entry.name)
    }

    private static func isSquatVariation(_ name: String) -> Bool {
        name.contains("squat") && !["jump", "stretch", "rotation", "to row", "hip hinge", " rdl"]
            .contains(where: name.contains)
    }

    private static func browseMuscle(for entry: Entry, familyTitle: String) -> String {
        switch familyTitle {
        case "Deadlift": return "Full Body"
        case "Squat": return "Quads"
        default: return entry.primaryMuscle
        }
    }

    private static func variationOrder(_ name: String, familyTitle: String) -> (Int, Int) {
        let value = searchWords(name).joined(separator: " ")
        if value == searchWords(familyTitle).joined(separator: " ") { return (0, 0) }
        if familyTitle == "Deadlift", value == "barbell deadlift" { return (0, 1) }
        if familyTitle == "Squat", value == "barbell back squat" { return (0, 1) }
        let equipment = ["dumbbell", "barbell", "trap bar", "cable", "machine", "smith", "kettlebell", "band"]
        let equipmentRank = equipment.firstIndex(where: value.contains).map { $0 + 1 } ?? 0
        if familyTitle == "Biceps Curl" {
            if value == "dumbbell curl" { return (0, 0) }
            if value == "barbell curl" || value == "cable curl" { return (1, equipmentRank) }
            if value.contains("hammer") { return (2, equipmentRank) }
            if value.contains("preacher") { return (3, equipmentRank) }
            if value.contains("spider") { return (4, equipmentRank) }
            if value.contains("concentration") { return (5, equipmentRank) }
            if value.contains("incline") { return (6, equipmentRank) }
            if value.contains("single arm") { return (7, equipmentRank) }
            return (8, equipmentRank)
        }
        if familyTitle == "Triceps Pushdown", value == "cable tricep pushdown" { return (0, 0) }
        if familyTitle == "Deadlift" {
            if value.contains("romanian") || value.contains(" rdl") { return (2, equipmentRank) }
            if value.contains("sumo") { return (3, equipmentRank) }
            if value.contains("stiff leg") { return (4, equipmentRank) }
        }
        if familyTitle == "Squat" {
            if value.contains("front squat") { return (2, equipmentRank) }
            if value.contains("single leg") || value.contains("pistol") { return (4, equipmentRank) }
            if value.contains("bulgarian") || value.contains("split squat") { return (5, equipmentRank) }
        }
        if value.contains("incline") { return (2, equipmentRank) }
        if value.contains("decline") { return (3, equipmentRank) }
        if value.contains("single arm") || value.contains("single leg") { return (4, equipmentRank) }
        if value.contains("neutral grip") { return (5, equipmentRank) }
        if value.contains("underhand grip") || value.contains("supinated") { return (6, equipmentRank) }
        if value.contains("overhand grip") || value.contains("pronated") { return (7, equipmentRank) }
        if value.contains("wide grip") || value.contains("close grip") || value.contains("narrow grip") {
            return (8, equipmentRank)
        }
        return (1, equipmentRank)
    }

    func families(for entries: [Entry], byUsage: Bool = false) -> [Family] {
        let grouped = Dictionary(grouping: entries) { "\(browseMuscleByName[$0.name] ?? $0.primaryMuscle)|\(familyByName[$0.name]?.key ?? $0.name)" }
        return grouped.map { key, variants in
            let first = variants[0]
            let title = familyByName[first.name]?.title ?? first.name
            let ranked = variants.map { entry in
                (entry: entry, order: Self.variationOrder(entry.name, familyTitle: title))
            }
            let sorted = ranked.sorted { left, right in
                if byUsage {
                    if left.entry.useCount != right.entry.useCount { return left.entry.useCount > right.entry.useCount }
                    let leftRank = left.entry.recentRank ?? Int.max
                    let rightRank = right.entry.recentRank ?? Int.max
                    if leftRank != rightRank { return leftRank < rightRank }
                }
                if left.order != right.order { return left.order < right.order }
                return left.entry.name.localizedStandardCompare(right.entry.name) == .orderedAscending
            }
            return Family(id: key, title: title, entries: sorted.map(\.entry))
        }.sorted { left, right in
            if byUsage {
                let leftCount = left.entries.reduce(0) { $0 + $1.useCount }
                let rightCount = right.entries.reduce(0) { $0 + $1.useCount }
                if leftCount != rightCount { return leftCount > rightCount }
                let leftRank = left.entries.compactMap(\.recentRank).min() ?? Int.max
                let rightRank = right.entries.compactMap(\.recentRank).min() ?? Int.max
                if leftRank != rightRank { return leftRank < rightRank }
            }
            return left.title.localizedStandardCompare(right.title) == .orderedAscending
        }
    }

    let entries: [Entry]
    let muscleGroups: [String]
    let equipmentGroups: [String]
    private let searchTextByName: [String: String]
    private let displayKeyByName: [String: String]
    private let exactEntriesByKey: [String: Entry]
    private let browseMuscleByName: [String: String]
    private let familyByName: [String: (key: String, title: String)]

    private static let muscleOrder = [
        "Chest", "Back", "Shoulders", "Biceps", "Triceps", "Forearms",
        "Core", "Glutes", "Quads", "Hamstrings", "Calves", "Hips",
        "Neck", "Full Body"
    ]

    static func fallbackIconSymbol(for category: String) -> String {
        switch category {
        case "Mobility", "Stretching": return "figure.flexibility"
        case "Foam Rolling": return "figure.cooldown"
        case "Core": return "figure.core.training"
        default: return "figure.strengthtraining.traditional"
        }
    }

    init(names: [String], approvedExercises: [ApprovedExercise], recentNames: [String] = []) {
        let approvedByName = ExerciseNameIdentity.catalogEntriesByName(approvedExercises)
        func canonicalKey(for name: String) -> String {
            let key = ExerciseNameIdentity.key(for: name)
            return approvedByName[key].map { ExerciseNameIdentity.key(for: $0.name) } ?? key
        }

        var recentRanks: [String: Int] = [:]
        var useCounts: [String: Int] = [:]
        for (index, name) in recentNames.enumerated() {
            let key = canonicalKey(for: name)
            if recentRanks[key] == nil { recentRanks[key] = index }
            useCounts[key, default: 0] += 1
        }

        let namesByCanonicalKey = Dictionary(grouping: names, by: canonicalKey)
        var seenKeys: Set<String> = []
        var knownEquipment: Set<String> = []
        let builtEntries = names.compactMap { name -> Entry? in
            let key = canonicalKey(for: name)
            guard !key.isEmpty, seenKeys.insert(key).inserted else { return nil }
            let approved = approvedByName[ExerciseNameIdentity.key(for: name)]
            let catalogName = ExerciseNameIdentity.catalogCanonicalName(forKey: key)
            let canonicalName = catalogName ?? approved?.name ?? name
            let equipment = catalogName == nil ? (approved?.equipment ?? "") : "barbell"
            var seenMuscles: Set<String> = []
            let muscles = ([approved?.primaryMuscle].compactMap { $0 }
                + (approved?.secondaryMuscles ?? [])).compactMap(Self.muscleName)
                .filter { seenMuscles.insert($0).inserted }
            if !equipment.isEmpty { knownEquipment.insert(equipment) }
            let category = ExerciseLibrary.category(for: canonicalName) ?? ExerciseLibrary.category(for: name)
            let fallback = category ?? "Other"
            return Entry(name: canonicalName,
                canonicalName: canonicalName,
                displayName: Self.displayName(for: canonicalName),
                category: category ?? "Program & history",
                primaryMuscle: muscles.first ?? fallback,
                muscles: muscles.isEmpty ? [fallback] : muscles,
                equipment: equipment,
                aliases: (approved?.aliases ?? []) + (namesByCanonicalKey[key] ?? []).filter { $0 != canonicalName },
                substitutionGroup: approved?.substitutionGroup ?? "",
                recentRank: recentRanks[key],
                useCount: useCounts[key, default: 0])
        }
        entries = builtEntries
        searchTextByName = builtEntries.reduce(into: [:]) { index, entry in
            let labels = [entry.name, entry.canonicalName, entry.displayName, entry.primaryMuscle, entry.equipment] + entry.aliases
            index[entry.name] = Self.searchWords(labels.joined(separator: " ")).joined(separator: " ")
        }
        displayKeyByName = builtEntries.reduce(into: [:]) { index, entry in
            index[entry.name] = ExerciseNameIdentity.displayKey(for: entry.displayName)
        }
        var exactEntries: [String: Entry] = [:]
        func registerExactName(_ name: String, entry: Entry) {
            let key = ExerciseNameIdentity.key(for: name)
            if !key.isEmpty && exactEntries[key] == nil { exactEntries[key] = entry }
        }
        for entry in builtEntries {
            registerExactName(entry.canonicalName, entry: entry)
        }
        for entry in builtEntries {
            for name in [entry.name] + entry.aliases {
                registerExactName(name, entry: entry)
            }
        }
        for entry in builtEntries {
            registerExactName(entry.displayName, entry: entry)
        }
        exactEntriesByKey = exactEntries
        var browseIndex: [String: String] = [:]
        var familyIndex: [String: (key: String, title: String)] = [:]
        for entry in builtEntries {
            let family = Self.family(for: entry)
            familyIndex[entry.name] = family
            browseIndex[entry.name] = Self.browseMuscle(for: entry, familyTitle: family.title)
        }
        browseMuscleByName = browseIndex
        familyByName = familyIndex
        equipmentGroups = knownEquipment.sorted()
        let knownGroups = Set(builtEntries.flatMap { [$0.primaryMuscle, browseIndex[$0.name] ?? $0.primaryMuscle] })
        muscleGroups = knownGroups.sorted { left, right in
            let leftIndex = Self.muscleOrder.firstIndex(of: left) ?? Int.max
            let rightIndex = Self.muscleOrder.firstIndex(of: right) ?? Int.max
            return leftIndex == rightIndex ? left < right : leftIndex < rightIndex
        }
    }

    func exactMatch(for query: String) -> Entry? {
        exactEntriesByKey[ExerciseNameIdentity.key(for: query)]
    }

    func muscles(for entries: [Entry]) -> [String] {
        let available = Set(entries.flatMap { [$0.primaryMuscle, browseMuscleByName[$0.name] ?? $0.primaryMuscle] })
        return muscleGroups.filter(available.contains)
    }

    func visible(query: String, category: String, muscle: String?, equipment: String? = nil, recentOnly: Bool = false) -> [Entry] {
        let queryKey = ExerciseNameIdentity.displayKey(for: query)
        let search = Self.searchWords(queryKey)
        let matching = entries.filter { entry in
            let matchesMuscle = muscle.map { target in
                entry.primaryMuscle == target || browseMuscleByName[entry.name] == target
            } ?? true
            return (search.isEmpty || search.allSatisfy { searchTextByName[entry.name]?.contains($0) == true })
                && (category == "All" || entry.category == category)
                && matchesMuscle
                && (equipment.map { entry.equipment == $0 } ?? true)
                && (!recentOnly || entry.recentRank != nil)
        }
        guard !search.isEmpty else { return matching }

        func rank(_ entry: Entry) -> Int {
            guard let label = displayKeyByName[entry.name] else { return 3 }
            if label == queryKey { return 0 }
            if label.hasPrefix(queryKey) { return 1 }
            return label.contains(queryKey) ? 2 : 3
        }
        return matching.sorted { left, right in
            let leftRank = rank(left)
            let rightRank = rank(right)
            return leftRank == rightRank
                ? left.displayName.localizedStandardCompare(right.displayName) == .orderedAscending
                : leftRank < rightRank
        }
    }

    func sections(for entries: [Entry], selectedMuscle: String? = nil) -> [Section] {
        let grouped = Dictionary(grouping: entries) { selectedMuscle ?? browseMuscleByName[$0.name] ?? $0.primaryMuscle }
        return grouped.keys.sorted { left, right in
            let leftIndex = Self.muscleOrder.firstIndex(of: left) ?? Int.max
            let rightIndex = Self.muscleOrder.firstIndex(of: right) ?? Int.max
            return leftIndex == rightIndex ? left < right : leftIndex < rightIndex
        }.map { muscle in
            Section(muscle: muscle, entries: (grouped[muscle] ?? []).sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            })
        }
    }

    private static func muscleName(_ raw: String) -> String? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased().replacingOccurrences(of: "_", with: " ")
        guard !key.isEmpty else { return nil }
        switch key {
        case "pecs", "pectorals", "chest": return "Chest"
        case "back", "lats", "traps", "lower back", "upper back", "spinal erectors": return "Back"
        case "shoulder", "shoulders", "delts", "deltoids": return "Shoulders"
        case "bicep", "biceps": return "Biceps"
        case "tricep", "triceps": return "Triceps"
        case "forearm", "forearms": return "Forearms"
        case "abs", "abdominals", "obliques", "core": return "Core"
        case "glute", "glutes": return "Glutes"
        case "quad", "quads", "quadriceps": return "Quads"
        case "hamstring", "hamstrings": return "Hamstrings"
        case "calf", "calves": return "Calves"
        case "hips", "hip flexors", "adductors", "abductors": return "Hips"
        case "full body", "total body": return "Full Body"
        default: return key.capitalized
        }
    }
}

/// Reference data changes when the exercise catalog or history changes, not when
/// a workout metric is typed. Keep this value outside the logger's render path.
struct WorkoutEntryReferenceData {
    let suggestionNames: [String]
    let suggestionMuscleLabels: [String: String]
    let exerciseIdentity: ExerciseHistoryIdentity
    private let workingRecords: [ExerciseKey: WorkoutHistoryRecord]
    private let gymName: String?
    private let scopedHistory: [WorkoutHistorySession]
    private let timedRecords: [ExerciseKey: WorkoutHistoryRecord]
    private let previousRecords: [ExerciseKey: [Int: WorkoutHistoryRecord]]

    static let empty = WorkoutEntryReferenceData(
        suggestionNames: [], suggestionMuscleLabels: [:], exerciseIdentity: ExerciseHistoryIdentity(), workingRecords: [:],
        gymName: nil, scopedHistory: [], timedRecords: [:], previousRecords: [:]
    )

    static func make(
        exercises: [Exercise],
        suggestedExercises: [Exercise],
        approvedExercises: [ApprovedExercise],
        historyNames: [String],
        history: [WorkoutHistorySession],
        gymName: String? = nil,
        before entryDate: String = "9999-12-31",
        excluding sessionID: UUID? = nil
    ) -> Self {
        guard !Task.isCancelled else { return .empty }
        let exerciseIdentity = ExerciseHistoryIdentity(approvedExercises: approvedExercises)
        let approvedByName = ExerciseNameIdentity.catalogEntriesByName(approvedExercises)
        var canonicalNames = approvedByName.mapValues { $0.name.fwbTitleCased }
        let muscleLabels = approvedByName.compactMapValues { exercise -> String? in
            var seen = Set<String>()
            let muscles = ([exercise.primaryMuscle] + exercise.secondaryMuscles)
                .map { $0.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            return muscles.isEmpty ? nil : muscles.map(\.fwbTitleCased).joined(separator: " · ")
        }
        for name in ExerciseLibrary.names {
            let key = ExerciseNameIdentity.key(for: name)
            if !key.isEmpty && canonicalNames[key] == nil {
                canonicalNames[key] = name.fwbTitleCased
            }
        }
        let rawNames = [
            ExerciseSuggestionLibrary.merged([approvedExercises.map(\.name)]),
            ExerciseLibrary.names,
            WorkoutAssistance.suggestedNames,
            suggestedExercises.map(\.name),
            exercises.map(\.name),
            historyNames
        ].flatMap { $0 }.map { name -> String in
            let key = ExerciseNameIdentity.key(for: name)
            guard !key.isEmpty else { return "Exercise" }
            return ExerciseNameIdentity.catalogCanonicalName(forKey: key)
                ?? canonicalNames[key]
                ?? name.trimmingCharacters(in: .whitespacesAndNewlines).fwbTitleCased
        }

        let scopedHistory = WorkoutParityModel.history(atGym: gymName, sessions: history)
        let records = scopedHistory.flatMap(\.records)
        var workingRecords: [ExerciseKey: WorkoutHistoryRecord] = [:]
        var timedRecords: [ExerciseKey: WorkoutHistoryRecord] = [:]
        var previousRecords: [ExerciseKey: [Int: WorkoutHistoryRecord]] = [:]
        for exercise in exercises {
            guard !Task.isCancelled else { return .empty }
            let key = ExerciseKey(exercise)
            let eligibleRecords = WorkoutAssistance.kind(exercise.name) == nil ? records : records.filter {
                $0.entryDate <= entryDate && (sessionID == nil || $0.sessionID != sessionID)
            }
            workingRecords[key] = WorkoutParityModel.personalRecord(for: exercise, history: eligibleRecords, setType: .working,
                gymName: gymName, exerciseIdentity: exerciseIdentity)
            timedRecords[key] = WorkoutParityModel.personalRecord(for: exercise, history: records, setType: .timed,
                gymName: gymName, exerciseIdentity: exerciseIdentity)
            let recent = WorkoutParityModel.recentHistory(for: exercise, sessions: history,
                through: entryDate, excluding: sessionID, limit: 24, gymName: gymName,
                exerciseIdentity: exerciseIdentity)
            if let latestSessionID = recent.first?.sessionID {
                previousRecords[key] = Dictionary(recent.filter { $0.sessionID == latestSessionID }
                    .map { ($0.setNumber, $0) }, uniquingKeysWith: { first, _ in first })
            } else if let latestDate = recent.first?.entryDate {
                previousRecords[key] = Dictionary(recent.filter { $0.entryDate == latestDate }
                    .map { ($0.setNumber, $0) }, uniquingKeysWith: { first, _ in first })
            }
        }
        return Self(
            suggestionNames: ExerciseSuggestionLibrary.merged([rawNames]),
            suggestionMuscleLabels: muscleLabels,
            exerciseIdentity: exerciseIdentity,
            workingRecords: workingRecords,
            gymName: WorkoutGym.cleaned(gymName),
            scopedHistory: scopedHistory,
            timedRecords: timedRecords,
            previousRecords: previousRecords
        )
    }

    func personalRecord(for exercise: Exercise, setType: WorkoutSetType) -> WorkoutHistoryRecord? {
        let key = ExerciseKey(exercise)
        return setType == .timed ? timedRecords[key] : workingRecords[key]
    }

    // A gym edit is immediately visible to SwiftUI, while the heavier index
    // rebuild is debounced. Never use the previous gym's snapshot meanwhile.
    func displayedPersonalRecord(for exercise: Exercise, setType: WorkoutSetType, selectedGym: String?) -> WorkoutHistoryRecord? {
        guard isCurrentGym(selectedGym) else { return nil }
        return personalRecord(for: exercise, setType: setType)
    }

    func historyForDisplay(selectedGym: String?) -> [WorkoutHistorySession] {
        isCurrentGym(selectedGym) ? scopedHistory : []
    }

    private func isCurrentGym(_ selectedGym: String?) -> Bool {
        guard let selected = WorkoutGym.cleaned(selectedGym) else { return gymName == nil }
        return WorkoutGym.matches(gymName, selectedGym: selected)
    }

    func previousRecord(for exercise: Exercise, setNumber: Int) -> WorkoutHistoryRecord? {
        previousRecords[ExerciseKey(exercise)]?[setNumber]
    }

    func previousRecords(for exercise: Exercise) -> [Int: WorkoutHistoryRecord] {
        previousRecords[ExerciseKey(exercise)] ?? [:]
    }

    func displayedPreviousRecords(for exercise: Exercise, selectedGym: String?) -> [Int: WorkoutHistoryRecord] {
        isCurrentGym(selectedGym) ? previousRecords(for: exercise) : [:]
    }

    // An exercise can be renamed while retaining its code. Include both so an
    // old snapshot cannot briefly show that code's previous exercise record.
    private struct ExerciseKey: Hashable {
        let code: String
        let name: String

        init(_ exercise: Exercise) {
            code = exercise.code
            name = exercise.name
        }
    }
}

/// The same projection is used by assigned and custom workout screens. Exercise
/// prescriptions and persisted set numbers remain untouched by presentation.
struct WorkoutParityGroup: Identifiable, Equatable {
    let id: String
    let number: Int
    let format: CustomWorkoutFormat
    let exercises: [Exercise]
    let title: String
}

enum WorkoutParityMetric: String, Equatable {
    case weight, reps, duration

    var keyboardStep: Int? {
        switch self {
        case .weight: 5
        case .reps: 1
        case .duration: nil
        }
    }

    func adjustKeyboardValue(in draft: inout WorkoutSetDraft, increasing: Bool) {
        guard let keyboardStep else { return }
        let text = (self == .weight ? draft.weight : draft.reps)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard let value = text.isEmpty ? 0 : Double(text), value.isFinite else { return }
        let delta = Double(increasing ? keyboardStep : -keyboardStep)
        let adjusted = WorkoutParityModel.numberStringForDisplay(max(0, value + delta))
        switch self {
        case .weight: draft.weight = adjusted
        case .reps: draft.reps = adjusted
        case .duration: break
        }
    }
}

struct WorkoutParityCopyChange: Equatable {
    let draftID: UUID
    let field: WorkoutParityMetric
    let previousValue: String
    let copiedValue: String
}

struct WorkoutParityCopyResult: Equatable {
    let drafts: [WorkoutSetDraft]
    let changes: [WorkoutParityCopyChange]

    var copiedDraftIDs: Set<UUID> { Set(changes.map(\.draftID)) }
}

struct WorkoutNextSetWeightAdvice: Equatable {
    let message: String
    let suggestedWeight: Double?
}

/// Existing set storage keeps assistance in the load field, disambiguated by the
/// exact assisted exercise name. Never infer from generic strength-history aliases.
enum WorkoutAssistance {
    enum Kind: String { case dip, pullUp }

    static func gym(_ name: String?) -> String? {
        guard let gym = WorkoutGym.cleaned(name),
              !["home", "outdoors"].contains(gym.lowercased()) else { return nil }
        return gym
    }

    static let suggestedNames = ["Assisted Dip", "Assisted Pull-Up"]

    private static func normalized(_ name: String) -> String {
        name.lowercased().split { !$0.isLetter }.joined(separator: " ")
    }

    static func assistedAlternative(to name: String) -> String? {
        switch normalized(name) {
        case "dip", "dips", "bodyweight dip", "bodyweight dips", "weighted dip", "weighted dips":
            return suggestedNames[0]
        case "pull up", "pull ups", "pullup", "pullups", "bodyweight pull up", "bodyweight pull ups",
             "weighted pull up", "weighted pull ups":
            return suggestedNames[1]
        default: return nil
        }
    }

    enum SwitchDisposition: Equatable { case unchangedMode, replaceBlank, keepOriginal }

    static func switchDisposition(from current: String, to destination: String,
                                  hasExistingValues: Bool) -> SwitchDisposition {
        let originalKind = kind(current), newKind = kind(destination)
        guard originalKind != newKind else { return .unchangedMode }
        return hasExistingValues ? .keepOriginal : .replaceBlank
    }

    static func kind(_ name: String) -> Kind? {
        switch normalized(name) {
        case "assisted dip", "assisted dips", "assisted machine dip", "assisted machine dips",
             "machine assisted dip", "machine assisted dips", "assisted dip machine", "assisted dips machine":
            return .dip
        case "assisted pull up", "assisted pull ups", "assisted pullup", "assisted pullups",
             "machine assisted pull up", "machine assisted pull ups", "assisted machine pull up",
             "assisted machine pull ups", "assisted pull up machine", "assisted pull ups machine":
            return .pullUp
        default: return nil
        }
    }

    static func improves(assistance: Double, reps: Double, over baseline: WorkoutHistoryRecord) -> Bool {
        guard let baselineReps = baseline.reps,
              assistance.isFinite, assistance >= 0, reps.isFinite, reps > 0 else { return false }
        return assistance <= baseline.weightUsed && reps >= baselineReps
            && (assistance < baseline.weightUsed || reps > baselineReps)
    }

    static func canUse(_ row: WorkoutHistoryRecord) -> Bool {
        row.completedAt != nil && row.setType == .working && !row.isCardio && !row.isWarmUp
            && row.weightUsed.isFinite && row.weightUsed >= 0
            // Old importers could substitute a numeric zero for an absent load.
            && (row.weightUsed > 0 || (row.source == ContinuitySync.source && row.sourceVersion >= ContinuitySync.sourceVersion))
            && (row.reps.map { $0.isFinite && $0 > 0 } ?? false)
    }

    static func key(for row: WorkoutHistoryRecord) -> String? {
        guard canUse(row), let kind = kind(row.exerciseName), let gym = gym(row.gymName) else { return nil }
        let gymKey = gym.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return "assistance:\(kind.rawValue):\(gymKey)"
    }

    static func record(for kind: Kind, in history: [WorkoutHistoryRecord], gym: String?, baseline: WorkoutHistoryRecord? = nil) -> WorkoutHistoryRecord? {
        guard let gym = Self.gym(gym) else { return nil }
        let ordered = history.filter {
            Self.kind($0.exerciseName) == kind && canUse($0)
                && WorkoutGym.matches($0.gymName, selectedGym: gym)
        }.sorted {
            if $0.entryDate != $1.entryDate { return $0.entryDate < $1.entryDate }
            if $0.completedAt != $1.completedAt {
                return ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast)
            }
            if $0.setNumber != $1.setNumber { return $0.setNumber < $1.setNumber }
            return String(describing: $0.setID ?? $0.rowID) < String(describing: $1.setID ?? $1.rowID)
        }
        var best = baseline
        for candidate in ordered {
            if let current = best, let reps = candidate.reps {
                if improves(assistance: candidate.weightUsed, reps: reps, over: current) { best = candidate }
            } else {
                best = candidate
            }
        }
        return best
    }
}

enum WorkoutParityModel {
    static func numberStringForDisplay(_ value: Double) -> String { numberString(value) }

    static func historySummary(_ record: WorkoutHistoryRecord) -> String {
        if record.resolvedSetType == .timed, let duration = record.durationSeconds {
            return "\(numberString(duration)) sec · \(record.entryDate)"
        }
        let unit = WorkoutAssistance.kind(record.exerciseName) == nil ? "lb" : "lb assistance"
        return "\(numberString(record.weightUsed)) \(unit) × \(numberString(record.reps ?? 0)) reps · \(record.entryDate)"
    }

    static func history(atGym gymName: String?, sessions: [WorkoutHistorySession]) -> [WorkoutHistorySession] {
        guard let gymName = WorkoutGym.cleaned(gymName) else { return sessions }
        return sessions.compactMap { session in
            let matchingRecords = session.records.filter { WorkoutGym.matches($0.gymName, selectedGym: gymName) }
            guard !matchingRecords.isEmpty else { return nil }
            return WorkoutHistorySession(entryDate: session.entryDate, workoutTitle: session.workoutTitle, records: matchingRecords)
        }
    }

    static func recentHistory(
        for exercise: Exercise,
        sessions: [WorkoutHistorySession],
        through entryDate: String,
        excluding sessionID: UUID?,
        limit: Int = 12,
        gymName: String? = nil,
        exerciseIdentity: ExerciseHistoryIdentity = ExerciseHistoryIdentity()
    ) -> [WorkoutHistoryRecord] {
        let exerciseKey = exerciseIdentity.key(for: exercise.name)
        guard limit > 0, !exerciseKey.isEmpty else { return [] }
        let eligible = sessions.filter { $0.entryDate <= entryDate && (sessionID == nil || $0.sessionID != sessionID) }
            .map { session in
                (session: session, updatedAt: session.records.compactMap(\.updatedAt).max() ?? .distantPast)
            }
            .sorted { left, right in
                if left.session.entryDate != right.session.entryDate {
                    return left.session.entryDate > right.session.entryDate
                }
                if left.updatedAt != right.updatedAt { return left.updatedAt > right.updatedAt }
                return left.session.workoutTitle.localizedCaseInsensitiveCompare(right.session.workoutTitle) == .orderedAscending
            }
        var result: [WorkoutHistoryRecord] = []
        for (session, _) in eligible {
            for record in session.records.sorted(by: { $0.setNumber < $1.setNumber }) {
                let assistance = WorkoutAssistance.kind(exercise.name)
                let recordAssistance = WorkoutAssistance.kind(record.exerciseName)
                guard (assistance == nil ? recordAssistance == nil && exerciseIdentity.key(for: record.exerciseName) == exerciseKey : assistance == recordAssistance),
                      (assistance == nil || (WorkoutAssistance.gym(gymName) != nil && WorkoutAssistance.canUse(record))),
                      WorkoutGym.matches(record.gymName, selectedGym: gymName),
                      !record.isWarmUp, !record.isCardio else { continue }
                if record.resolvedSetType == .timed {
                    guard let seconds = record.durationSeconds, seconds.isFinite, seconds > 0 else { continue }
                } else {
                    guard record.countsTowardWorkingMetrics, record.weightUsed.isFinite,
                          record.weightUsed >= 0, let reps = record.reps, reps.isFinite, reps > 0 else { continue }
                }
                result.append(record)
                if result.count == limit { return result }
            }
        }
        return result
    }

    static func groups(
        exercises: [Exercise],
        assignments: [String: WorkoutGroupAssignment]
    ) -> [WorkoutParityGroup] {
        var result: [WorkoutParityGroup] = []
        var emitted: Set<String> = []

        for exercise in exercises {
            let assignment = assignments[exercise.id]
            let members = assignment.map { assignment in
                exercises.filter {
                    assignments[$0.id]?.id == assignment.id &&
                        assignments[$0.id]?.kind == assignment.kind
                }
            } ?? [exercise]
            let grouped = assignment != nil && members.count > 1
            let id = grouped
                ? "group:\(assignment!.kind.rawValue):\(assignment!.id)"
                : "exercise:\(exercise.id)"
            guard emitted.insert(id).inserted else { continue }

            let format: CustomWorkoutFormat = grouped
                ? (assignment!.kind == .superset ? .superset : .circuit)
                : .single
            let number = result.count + 1
            let singleTitle = exercise.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = format == .single
                ? (singleTitle.isEmpty ? "Exercise \(number)" : singleTitle)
                : "\(format.title) \(number)"
            result.append(WorkoutParityGroup(
                id: id, number: number, format: format,
                exercises: grouped ? members : [exercise],
                title: title
            ))
        }
        return result
    }

    /// Reorder visible cards as units so a superset or circuit keeps its members
    /// and every logged set continues to refer to the same exercise code.
    static func movingGroup(
        in exercises: [Exercise],
        assignments: [String: WorkoutGroupAssignment],
        from sourceID: String,
        to targetID: String
    ) -> [Exercise]? {
        var cards = groups(exercises: exercises, assignments: assignments)
        guard sourceID != targetID,
              let source = cards.firstIndex(where: { $0.id == sourceID }),
              let target = cards.firstIndex(where: { $0.id == targetID }) else { return nil }
        let moved = cards.remove(at: source)
        cards.insert(moved, at: target)
        return cards.flatMap(\.exercises)
    }

    /// Round zero contains optional warm-ups. Working rounds are ordinal, not
    /// storage set numbers; this supports gaps and unequal assigned set counts.
    static func roundDrafts(
        group: WorkoutParityGroup,
        round: Int,
        drafts: [WorkoutSetDraft]
    ) -> [WorkoutSetDraft] {
        guard round >= 0 else { return [] }
        return group.exercises.flatMap { exercise -> [WorkoutSetDraft] in
            let rows = drafts.filter {
                WorkoutSequencePlanner.matches($0, exercise) && $0.isWarmUp == (round == 0)
            }.sorted { $0.setNumber < $1.setNumber }
            if round == 0 { return rows }
            guard rows.indices.contains(round - 1) else { return [] }
            return [rows[round - 1]]
        }
    }

    static func roundCount(group: WorkoutParityGroup, drafts: [WorkoutSetDraft]) -> Int {
        group.exercises.map { exercise in
            drafts.filter { WorkoutSequencePlanner.matches($0, exercise) && !$0.isWarmUp }.count
        }.max() ?? 0
    }

    static func warmUpCount(group: WorkoutParityGroup, drafts: [WorkoutSetDraft]) -> Int {
        group.exercises.map { exercise in
            drafts.filter { WorkoutSequencePlanner.matches($0, exercise) && $0.isWarmUp }.count
        }.max() ?? 0
    }

    static func convertingRoundToWarmUp(
        containing draftID: UUID, in group: WorkoutParityGroup, drafts: [WorkoutSetDraft]
    ) -> [WorkoutSetDraft]? {
        guard group.format != .single,
              let selected = drafts.first(where: { $0.id == draftID }),
              selected.exerciseCode != "CARDIO",
              selected.setType.countsTowardWorkingMetrics,
              let source = group.exercises.first(where: { WorkoutSequencePlanner.matches(selected, $0) })
        else { return nil }

        func workingIndices(for exercise: Exercise) -> [Int] {
            drafts.indices.filter {
                !drafts[$0].isWarmUp && WorkoutSequencePlanner.matches(drafts[$0], exercise)
            }.sorted { drafts[$0].setNumber < drafts[$1].setNumber }
        }

        guard let roundIndex = workingIndices(for: source).firstIndex(where: { drafts[$0].id == draftID })
        else { return nil }

        // Take the same working-round position in each exercise. Use one
        // reserved number for the converted rows, even after unequal warm-ups.
        let warmUps = roundDrafts(group: group, round: 0, drafts: drafts)
        let warmUpNumber = max(warmUps.map(\.setNumber).max() ?? 0, WorkoutSetNumber.warmUpBase) + 1
        var updated = drafts
        for exercise in group.exercises where exercise.code != "CARDIO" {
            var working = workingIndices(for: exercise)
            guard working.indices.contains(roundIndex),
                  drafts[working[roundIndex]].setType.countsTowardWorkingMetrics else { continue }
            let converted = working.remove(at: roundIndex)
            updated[converted].setType = .warmUp
            updated[converted].setNumber = warmUpNumber
            updated[converted].effortScale = nil
            updated[converted].effort = ""
            for (offset, index) in working.enumerated() {
                updated[index].setNumber = offset + 1
            }
        }
        return updated
    }

    /// A grouped count applies to every exercise. Resize on a local copy so a
    /// populated trailing set in any exercise leaves the whole group unchanged.
    static func resizedGroupSetDrafts(
        group: WorkoutParityGroup,
        warmUp: Bool,
        count: Int,
        drafts: [WorkoutSetDraft]
    ) -> [WorkoutSetDraft]? {
        guard !group.exercises.isEmpty else { return nil }
        var result = drafts
        for exercise in group.exercises {
            guard let resized = resizedStraightSetDrafts(
                for: exercise, warmUp: warmUp, count: count, drafts: result
            ) else { return nil }
            result = resized
        }
        return result
    }

    /// Resize one custom straight-set exercise without disturbing existing set IDs,
    /// values, or saved rows. A populated trailing row must be cleared first.
    static func resizedStraightSetDrafts(
        for exercise: Exercise,
        warmUp: Bool,
        count: Int,
        drafts: [WorkoutSetDraft]
    ) -> [WorkoutSetDraft]? {
        guard (warmUp ? 0...3 : 1...10).contains(count) else { return nil }
        let existing = drafts.filter {
            WorkoutSequencePlanner.matches($0, exercise) && $0.isWarmUp == warmUp
        }.sorted { $0.setNumber < $1.setNumber }
        if count == existing.count { return drafts }

        if count < existing.count {
            let removed = existing.suffix(existing.count - count)
            guard removed.allSatisfy({ !$0.isCompleted && !$0.containsEntry }) else { return nil }
            let removedIDs = Set(removed.map(\.id))
            return drafts.filter { !removedIDs.contains($0.id) }
        }

        var result = drafts
        let base = warmUp ? WorkoutSetNumber.warmUpBase : 0
        let lastNumber = max(existing.map(\.setNumber).max() ?? base, base)
        let addedSetType: WorkoutSetType = warmUp ? .warmUp : (existing.first?.setType ?? .working)
        for offset in 1...(count - existing.count) {
            result.append(WorkoutSetDraft(
                exercise: exercise,
                setNumber: lastNumber + offset,
                setType: addedSetType
            ))
        }
        return result
    }

    /// Compare the persisted set arrangement rather than its total count.
    /// Moving one set between exercises can leave the total unchanged.
    static func matchesSetLayout(_ drafts: [WorkoutSetDraft], baseline: [WorkoutSetDraft]) -> Bool {
        guard drafts.count == baseline.count else { return false }
        return zip(drafts, baseline).allSatisfy { current, expected in
            current.exerciseCode == expected.exerciseCode &&
                current.exerciseName == expected.exerciseName &&
                current.setNumber == expected.setNumber &&
                current.setType == expected.setType
        }
    }

    static func nextUnloggedRound(
        groups: [WorkoutParityGroup], drafts: [WorkoutSetDraft]
    ) -> (groupID: String, round: Int)? {
        for group in groups {
            if let round = nextUnloggedRound(group: group, drafts: drafts) {
                return (group.id, round)
            }
        }
        return nil
    }

    static func nextUnloggedRound(group: WorkoutParityGroup, drafts: [WorkoutSetDraft]) -> Int? {
        let count = roundCount(group: group, drafts: drafts)
        guard count > 0 else { return nil }
        return (1...count).first { round in
            roundDrafts(group: group, round: round, drafts: drafts).contains { !$0.isCompleted }
        }
    }

    static func nextKeyboardSetField(
        after loggedID: UUID, groups: [WorkoutParityGroup], drafts: [WorkoutSetDraft],
        excluding queuedIDs: Set<UUID> = []
    ) -> WorkoutParityField? {
        guard let logged = drafts.first(where: { $0.id == loggedID }),
              let groupIndex = groups.firstIndex(where: { group in
                  group.exercises.contains(where: { WorkoutSequencePlanner.matches(logged, $0) })
              }) else { return nil }
        for (index, group) in groups.enumerated().dropFirst(groupIndex) {
            let rounds = 0...roundCount(group: group, drafts: drafts)
            let rows = rounds.flatMap { roundDrafts(group: group, round: $0, drafts: drafts) }
            let candidates: ArraySlice<WorkoutSetDraft>
            if index == groupIndex {
                guard let rowIndex = rows.firstIndex(where: { $0.id == loggedID }) else { return nil }
                candidates = rows.dropFirst(rowIndex + 1)
            } else {
                candidates = rows[...]
            }
            if let next = candidates.first(where: {
                !$0.isCompleted && !queuedIDs.contains($0.id)
                    && !trimmed($0.exerciseName).isEmpty && (logged.isWarmUp || !$0.isWarmUp)
            }) {
                return next.setType == .timed ? .duration(next.id) : .weight(next.id)
            }
        }
        return nil
    }

    static func canPromptForAnotherSet(after loggedID: UUID, drafts: [WorkoutSetDraft]) -> Bool {
        guard let logged = drafts.first(where: { $0.id == loggedID && $0.isCompleted }),
              !logged.isWarmUp, logged.setType != .timed else { return false }
        return !drafts.contains {
            $0.exerciseCode == logged.exerciseCode && $0.exerciseName == logged.exerciseName
                && !$0.isWarmUp && !$0.isCompleted
        }
    }

    /// Prefer another exercise with an unfinished set before returning to the
    /// current exercise. This also works when group members have different
    /// warm-up or working-set counts.
    static func nextExerciseToLog(after loggedID: UUID, group: WorkoutParityGroup,
                                  drafts: [WorkoutSetDraft]) -> Exercise? {
        guard group.exercises.count > 1 else { return nil }
        guard let logged = drafts.first(where: { $0.id == loggedID }),
              let index = group.exercises.firstIndex(where: { $0.code == logged.exerciseCode }) else { return nil }
        let following = Array(group.exercises.dropFirst(index + 1)) + Array(group.exercises.prefix(index))
        let hasUnfinishedSet: (Exercise) -> Bool = { exercise in
            drafts.contains { $0.exerciseCode == exercise.code && !$0.exerciseName.isEmpty && !$0.isCompleted }
        }
        return following.first(where: hasUnfinishedSet)
            ?? (hasUnfinishedSet(group.exercises[index]) ? group.exercises[index] : nil)
    }

    /// Working-round logging includes fully entered optional warm-ups without
    /// letting an unfinished warm-up block the working sets. Explicit warm-up
    /// logging returns entered invalid rows so the caller can explain the error.
    static func rowsToLog(
        group: WorkoutParityGroup,
        round: Int,
        drafts: [WorkoutSetDraft],
        ignoresUnusedExercises: Bool = false
    ) -> [WorkoutSetDraft] {
        guard round >= 0 else { return [] }
        let current = roundDrafts(group: group, round: round, drafts: drafts)
            .filter { !$0.isCompleted }
        if round == 0 { return current.filter(hasMetricEntry) }
        let startedCodes = Set(finishWorkingDrafts(drafts).map(\.exerciseCode))
        let working = ignoresUnusedExercises
            ? current.filter { startedCodes.contains($0.exerciseCode) }
            : current
        let warmUps = roundDrafts(group: group, round: 0, drafts: drafts).filter {
            !$0.isCompleted && hasMetricEntry($0) &&
                !trimmed($0.exerciseName).isEmpty && validationMessage(for: $0) == nil
        }
        return working + warmUps
    }

    /// Unused exercise cards and optional warm-ups do not block completion.
    /// Once an exercise has a working entry, all its working rows are required.
    static func finishWorkingDrafts(_ drafts: [WorkoutSetDraft]) -> [WorkoutSetDraft] {
        let startedCodes = Set(drafts.filter {
            !$0.isWarmUp && ($0.containsEntry || $0.isCompleted)
        }.map(\.exerciseCode))
        return drafts.filter { !$0.isWarmUp && startedCodes.contains($0.exerciseCode) }
    }

    static func finishValidationMessage(
        drafts: [WorkoutSetDraft], warmUpExercises: [WorkoutWarmUpExercise] = [], allowsWarmUpOnly: Bool = false
    ) -> String? {
        let active = finishWorkingDrafts(drafts)
        if active.isEmpty {
            guard allowsWarmUpOnly else { return "Add an exercise and log its working sets before finishing." }
            let hasLoggedWarmUpSet = drafts.contains {
                $0.isWarmUp && $0.isCompleted && !trimmed($0.exerciseName).isEmpty
                    && hasMetricEntry($0) && validationMessage(for: $0) == nil
            }
            if warmUpExercises.contains(where: \.hasLoggedMetrics) || hasLoggedWarmUpSet { return nil }
            return "Log a warm-up, cardio, or a working set before finishing."
        }
        if active.contains(where: { trimmed($0.exerciseName).isEmpty }) {
            return "Name each exercise before finishing."
        }
        if let invalid = active.first(where: { !$0.isCompleted || validationMessage(for: $0) != nil }) {
            return "Log every working set for \(invalid.exerciseName) before finishing. Remove any unused sets."
        }
        return nil
    }

    private static func hasMetricEntry(_ draft: WorkoutSetDraft) -> Bool {
        [draft.weight, draft.reps, draft.duration, draft.effort].contains { !trimmed($0).isEmpty }
    }

    /// Optional blank warm-ups do not block a working round or completion.
    /// Explicit zero weight supports bodyweight exercises without treating an
    /// empty field as a logged zero.
    static func validationMessage(for draft: WorkoutSetDraft) -> String? {
        let weight = trimmed(draft.weight)
        let reps = trimmed(draft.reps)
        let duration = trimmed(draft.duration)
        let effort = trimmed(draft.effort)
        if draft.isWarmUp && [weight, reps, duration, effort].allSatisfy(\.isEmpty) {
            return nil
        }
        if draft.setType == .timed {
            guard let value = Double(duration), value.isFinite, value > 0 else {
                return "Enter a duration above 0 seconds."
            }
            if draft.exerciseCode == "CARDIO", !reps.isEmpty && !isNonnegativeNumber(reps) {
                return "Distance must be 0 or higher."
            }
            if draft.exerciseCode != "CARDIO", !weight.isEmpty && !isNonnegativeNumber(weight) {
                return WorkoutAssistance.kind(draft.exerciseName) == nil ? "Weight must be 0 or higher." : "Assistance must be 0 or higher."
            }
        } else {
            guard isNonnegativeNumber(weight) else {
                return WorkoutAssistance.kind(draft.exerciseName) == nil ? "Enter weight (0 is allowed)." : "Enter machine assistance (0 is allowed)."
            }
            guard let value = Double(reps), value.isFinite,
                  draft.isWarmUp ? value >= 0 : value > 0 else {
                return draft.isWarmUp ? "Enter warm-up reps (0 is allowed)." : "Enter reps above 0."
            }
        }
        if !effort.isEmpty {
            let range: ClosedRange<Double> = draft.effortScale == .rpe ? 1...10 : 0...5
            guard let value = Double(effort), value.isFinite, range.contains(value) else {
                return draft.effortScale == .rpe ? "RPE must be 1 to 10." : "RIR must be 0 to 5."
            }
        }
        return nil
    }

    /// Return one real performance, rather than combining weight and rep maxima
    /// from different sets. Exercise identity follows the existing history rules.
    static func personalRecord(
        for exercise: Exercise,
        history: [WorkoutHistoryRecord],
        setType: WorkoutSetType = .working,
        gymName: String? = nil,
        exerciseIdentity: ExerciseHistoryIdentity = ExerciseHistoryIdentity()
    ) -> WorkoutHistoryRecord? {
        let exerciseKey = exerciseIdentity.key(for: exercise.name)
        guard !exerciseKey.isEmpty else { return nil }
        let timed = setType == .timed
        if let kind = WorkoutAssistance.kind(exercise.name) {
            return timed ? nil : WorkoutAssistance.record(for: kind, in: history, gym: gymName)
        }
        return history.filter { record in
            guard WorkoutAssistance.kind(record.exerciseName) == nil,
                  exerciseIdentity.key(for: record.exerciseName) == exerciseKey, !record.isCardio, !record.isWarmUp,
                  WorkoutGym.matches(record.gymName, selectedGym: gymName) else { return false }
            if timed {
                guard record.resolvedSetType == .timed, let duration = record.durationSeconds else { return false }
                return duration.isFinite && duration > 0
            }
            guard record.countsTowardWorkingMetrics, record.weightUsed.isFinite,
                  record.weightUsed >= 0, let reps = record.reps else { return false }
            return reps.isFinite && reps > 0
        }.sorted { left, right in
            if timed, left.durationSeconds != right.durationSeconds {
                return (left.durationSeconds ?? 0) > (right.durationSeconds ?? 0)
            }
            if left.weightUsed != right.weightUsed { return left.weightUsed > right.weightUsed }
            if left.reps != right.reps { return (left.reps ?? 0) > (right.reps ?? 0) }
            // Keep the earliest occurrence when a later session ties a PR.
            if left.entryDate != right.entryDate { return left.entryDate < right.entryDate }
            return left.setNumber < right.setNumber
        }.first
    }

    static func copyPersonalRecords(
        group: WorkoutParityGroup,
        round: Int,
        drafts: [WorkoutSetDraft],
        history: [WorkoutHistoryRecord],
        gymName: String? = nil,
        exerciseIdentity: ExerciseHistoryIdentity = ExerciseHistoryIdentity()
    ) -> WorkoutParityCopyResult {
        guard round > 0 else { return WorkoutParityCopyResult(drafts: drafts, changes: []) }
        var updated = drafts
        var changes: [WorkoutParityCopyChange] = []
        for target in roundDrafts(group: group, round: round, drafts: drafts) {
            guard let exercise = group.exercises.first(where: { WorkoutSequencePlanner.matches(target, $0) }),
                  let record = personalRecord(for: exercise, history: history, setType: target.setType,
                    gymName: gymName, exerciseIdentity: exerciseIdentity),
                  let index = updated.firstIndex(where: { $0.id == target.id }) else { continue }
            if target.setType == .timed {
                if let duration = record.durationSeconds {
                    fill(.duration, value: numberString(duration), draft: &updated[index], changes: &changes)
                }
            } else {
                fill(.weight, value: numberString(record.weightUsed), draft: &updated[index], changes: &changes)
                if let reps = record.reps {
                    fill(.reps, value: numberString(reps), draft: &updated[index], changes: &changes)
                }
            }
        }
        return WorkoutParityCopyResult(drafts: updated, changes: changes)
    }

    static func copyPreviousRound(
        group: WorkoutParityGroup,
        round: Int,
        drafts: [WorkoutSetDraft]
    ) -> WorkoutParityCopyResult {
        guard round > 1 else { return WorkoutParityCopyResult(drafts: drafts, changes: []) }
        var updated = drafts
        var changes: [WorkoutParityCopyChange] = []
        let previous = roundDrafts(group: group, round: round - 1, drafts: drafts)
        for target in roundDrafts(group: group, round: round, drafts: drafts) {
            guard let source = previous.first(where: {
                $0.exerciseCode == target.exerciseCode && $0.exerciseName == target.exerciseName
            }), let index = updated.firstIndex(where: { $0.id == target.id }) else { continue }
            if target.setType == .timed {
                if source.setType == .timed, let value = Double(trimmed(source.duration)), value.isFinite, value > 0 {
                    fill(.duration, value: source.duration, draft: &updated[index], changes: &changes)
                }
            } else if source.setType != .timed {
                if isNonnegativeNumber(trimmed(source.weight)) {
                    fill(.weight, value: source.weight, draft: &updated[index], changes: &changes)
                }
                if let value = Double(trimmed(source.reps)), value.isFinite, value > 0 {
                    fill(.reps, value: source.reps, draft: &updated[index], changes: &changes)
                }
            }
        }
        return WorkoutParityCopyResult(drafts: updated, changes: changes)
    }

    /// Logging a row prepares the next unlogged row of the same exercise.
    /// Keep warm-ups and timed sets separate, and preserve values already entered.
    static func copyNextSet(after sourceID: UUID, drafts: [WorkoutSetDraft]) -> WorkoutParityCopyResult {
        guard let source = drafts.first(where: { $0.id == sourceID && $0.isCompleted }),
              let index = drafts.indices
                .filter({ index in
                    let target = drafts[index]
                    return target.exerciseCode == source.exerciseCode
                        && target.exerciseName == source.exerciseName
                        && target.isWarmUp == source.isWarmUp
                        && (target.setType == .timed) == (source.setType == .timed)
                        && !target.isCompleted
                        && target.setNumber > source.setNumber
                })
                .min(by: { drafts[$0].setNumber < drafts[$1].setNumber })
        else { return WorkoutParityCopyResult(drafts: drafts, changes: []) }

        var updated = drafts
        var changes: [WorkoutParityCopyChange] = []
        if isNonnegativeNumber(trimmed(source.weight)) {
            fill(.weight, value: source.weight, draft: &updated[index], changes: &changes)
        }
        if source.setType == .timed {
            if let value = Double(trimmed(source.duration)), value.isFinite, value > 0 {
                fill(.duration, value: source.duration, draft: &updated[index], changes: &changes)
            }
        } else if let value = Double(trimmed(source.reps)), value.isFinite, value > 0 {
            fill(.reps, value: source.reps, draft: &updated[index], changes: &changes)
        }
        return WorkoutParityCopyResult(drafts: updated, changes: changes)
    }

    /// A within-session cue, separate from the multi-session progression plan.
    /// Never changes a draft: the athlete chooses whether to enter the suggested load.
    static func nextSetWeightAdvice(
        previous: WorkoutSetDraft,
        next: WorkoutSetDraft,
        config: WorkoutProgressionConfig?
    ) -> WorkoutNextSetWeightAdvice? {
        guard previous.isCompleted, previous.setType == .working, next.setType == .working,
              !next.isCompleted, next.setNumber > previous.setNumber,
              previous.exerciseCode == next.exerciseCode, previous.exerciseName == next.exerciseName,
              previous.effortScale == .rir, let rir = previous.validatedEffortValue,
              rir.isFinite, (0...5).contains(rir),
              let weight = Double(previous.weight), weight.isFinite, weight > 0,
              let reps = Double(previous.reps), reps.isFinite, reps.rounded() == reps,
              reps > 0 else { return nil }
        if rir <= 1 {
            return WorkoutNextSetWeightAdvice(message: "No increase; lower the load if form slips.", suggestedWeight: nil)
        }
        guard let config else {
            return WorkoutNextSetWeightAdvice(message: "No increase; add a rep target for guidance.", suggestedWeight: nil)
        }
        guard config.enabled else { return nil }
        guard config.unit == "lb", WorkoutProgression.normalizedConfig(config) != nil else {
            return WorkoutNextSetWeightAdvice(message: "Review this exercise’s weight targets with your coach.", suggestedWeight: nil)
        }
        guard reps >= Double(config.repMin) else {
            return WorkoutNextSetWeightAdvice(message: "No increase until you reach the target reps.", suggestedWeight: nil)
        }
        guard rir >= max(4, config.targetRIR + 2) else {
            return WorkoutNextSetWeightAdvice(message: "Keep the load for the next set.", suggestedWeight: nil)
        }
        guard config.increment <= weight * 0.10 else {
            return WorkoutNextSetWeightAdvice(message: "Ask your coach for a smaller weight jump.", suggestedWeight: nil)
        }
        let suggestedWeight = weight + config.increment
        let nextWeight = next.weight.trimmingCharacters(in: .whitespacesAndNewlines)
        // Do not nag when the client has already chosen this weight or more.
        guard nextWeight.isEmpty || (Double(nextWeight).map { $0 < suggestedWeight } ?? false) else { return nil }
        return WorkoutNextSetWeightAdvice(
            message: "Try \(numberString(suggestedWeight)) lb next set",
            suggestedWeight: suggestedWeight
        )
    }

    static func copyHistoryRecord(
        _ record: WorkoutHistoryRecord,
        to targetID: UUID,
        drafts: [WorkoutSetDraft],
        exerciseIdentity: ExerciseHistoryIdentity = ExerciseHistoryIdentity()
    ) -> WorkoutParityCopyResult {
        var updated = drafts
        var changes: [WorkoutParityCopyChange] = []
        guard let index = updated.firstIndex(where: { $0.id == targetID }),
              !updated[index].isWarmUp,
              exerciseIdentity.matches(updated[index].exerciseName, record.exerciseName)
        else { return WorkoutParityCopyResult(drafts: drafts, changes: []) }
        guard !updated[index].isCompleted else { return WorkoutParityCopyResult(drafts: drafts, changes: []) }
        if updated[index].setType == .timed {
            if let duration = record.durationSeconds, duration.isFinite, duration > 0 {
                replace(.duration, value: numberString(duration), draft: &updated[index], changes: &changes)
            }
        } else if record.resolvedSetType != .timed, let reps = record.reps {
            replace(.weight, value: numberString(record.weightUsed), draft: &updated[index], changes: &changes)
            replace(.reps, value: numberString(reps), draft: &updated[index], changes: &changes)
        }
        return WorkoutParityCopyResult(drafts: updated, changes: changes)
    }

    /// Undo is field-specific and cannot erase a subsequent edit or logged set.
    static func undoCopy(_ copy: WorkoutParityCopyResult, in drafts: [WorkoutSetDraft]) -> [WorkoutSetDraft] {
        var updated = drafts
        for change in copy.changes.reversed() {
            guard let index = updated.firstIndex(where: { $0.id == change.draftID }),
                  !updated[index].isCompleted,
                  value(change.field, in: updated[index]) == change.copiedValue else { continue }
            set(change.field, value: change.previousValue, draft: &updated[index])
        }
        return updated
    }

    private static func fill(
        _ field: WorkoutParityMetric, value copied: String,
        draft: inout WorkoutSetDraft, changes: inout [WorkoutParityCopyChange]
    ) {
        let previous = value(field, in: draft)
        guard !draft.isCompleted, trimmed(previous).isEmpty, !trimmed(copied).isEmpty else { return }
        set(field, value: copied, draft: &draft)
        changes.append(WorkoutParityCopyChange(
            draftID: draft.id, field: field, previousValue: previous, copiedValue: copied
        ))
    }

    private static func replace(
        _ field: WorkoutParityMetric, value selected: String,
        draft: inout WorkoutSetDraft, changes: inout [WorkoutParityCopyChange]
    ) {
        let previous = value(field, in: draft)
        guard previous != selected else { return }
        set(field, value: selected, draft: &draft)
        changes.append(WorkoutParityCopyChange(
            draftID: draft.id, field: field, previousValue: previous, copiedValue: selected
        ))
    }

    private static func value(_ field: WorkoutParityMetric, in draft: WorkoutSetDraft) -> String {
        switch field {
        case .weight: draft.weight
        case .reps: draft.reps
        case .duration: draft.duration
        }
    }

    private static func set(_ field: WorkoutParityMetric, value: String, draft: inout WorkoutSetDraft) {
        switch field {
        case .weight: draft.weight = value
        case .reps: draft.reps = value
        case .duration: draft.duration = value
        }
    }

    private static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isNonnegativeNumber(_ text: String) -> Bool {
        guard let value = Double(text) else { return false }
        return value.isFinite && value >= 0
    }

    private static func numberString(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...8)).locale(Locale(identifier: "en_US_POSIX")))
    }
}
