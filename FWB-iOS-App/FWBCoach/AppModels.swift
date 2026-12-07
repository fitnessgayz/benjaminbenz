import Foundation
import JavaScriptCore

enum AccountRole: String, CaseIterable, Identifiable {
    case client, coach

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct SignedInAccount: Equatable {
    let id: UUID
    let email: String
    let role: AccountRole

    var isCoach: Bool { role == .coach }

    init(id: UUID, email: String, role: AccountRole = .client) {
        self.id = id
        self.email = email
        self.role = role
    }
}

struct ClientProgram: Decodable, Identifiable, Equatable {
    let id: UUID
    let clientEmail: String
    let clientName: String
    let accountType: String
    let membershipType: String
    let membershipRequestedType: String?
    let firstLoginQuestionnaireCompletedAt: String?
    let initials: String
    let programTitle: String
    let programSummary: String
    let sessionCountUsed: Int
    let sessionCountTotal: Int
    let sessionPackageCountsKnown: Bool
    let fitnessGoal: String
    let focusTarget: String
    let coachNoteTitle: String
    let coachNoteBody: String
    let nutritionPlan: NutritionPlan?
    let workouts: [Workout]
    let assignedWorkouts: [Workout]
    let clientWorkoutLayout: ClientWorkoutLayout?
    private let rawAssignedWorkouts: WorkoutLayoutJSON?
    let updatedAt: String?
    let syncSource: String?
    let sourceVersion: Int?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id
        case clientEmail = "client_email"
        case clientName = "client_name"
        case accountType = "account_type"
        case membershipType = "membership_type"
        case membershipRequestedType = "membership_requested_type"
        case firstLoginQuestionnaireCompletedAt = "first_login_questionnaire_completed_at"
        case initials
        case programTitle = "program_title"
        case programSummary = "program_summary"
        case sessionCountUsed = "session_count_used"
        case sessionCountTotal = "session_count_total"
        case fitnessGoal = "fitness_goal"
        case focusTarget = "focus_target"
        case coachNoteTitle = "coach_note_title"
        case coachNoteBody = "coach_note_body"
        case nutritionPlan = "nutrition_plan"
        case workouts
        case clientWorkoutLayout = "client_workout_layout"
        case updatedAt = "updated_at"
        case syncSource = "sync_source"
        case sourceVersion = "source_version"
    }

    init(
        id: UUID, clientEmail: String, clientName: String, initials: String,
        programTitle: String, programSummary: String, sessionCountUsed: Int,
        sessionCountTotal: Int, fitnessGoal: String, focusTarget: String,
        coachNoteTitle: String, coachNoteBody: String, nutritionPlan: NutritionPlan?,
        workouts: [Workout], updatedAt: String?, syncSource: String?, sourceVersion: Int?,
        assignedWorkouts: [Workout]? = nil, clientWorkoutLayout: ClientWorkoutLayout? = nil,
        rawAssignedWorkouts: WorkoutLayoutJSON? = nil, accountType: String = "client",
        membershipType: String = "personal_training",
        membershipRequestedType: String? = nil,
        firstLoginQuestionnaireCompletedAt: String? = nil,
        sessionPackageCountsKnown: Bool = true
    ) {
        self.id = id
        self.clientEmail = clientEmail
        self.clientName = clientName
        self.accountType = accountType
        self.membershipType = membershipType
        self.membershipRequestedType = membershipRequestedType
        self.firstLoginQuestionnaireCompletedAt = firstLoginQuestionnaireCompletedAt
        self.initials = initials
        self.programTitle = programTitle
        self.programSummary = programSummary
        self.sessionCountUsed = sessionCountUsed
        self.sessionCountTotal = sessionCountTotal
        self.sessionPackageCountsKnown = sessionPackageCountsKnown
        self.fitnessGoal = fitnessGoal
        self.focusTarget = focusTarget
        self.coachNoteTitle = coachNoteTitle
        self.coachNoteBody = coachNoteBody
        self.nutritionPlan = nutritionPlan
        self.workouts = workouts
        self.assignedWorkouts = assignedWorkouts ?? workouts
        self.clientWorkoutLayout = clientWorkoutLayout
        self.rawAssignedWorkouts = rawAssignedWorkouts
        self.updatedAt = updatedAt
        self.syncSource = syncSource
        self.sourceVersion = sourceVersion
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        clientEmail = try container.decode(String.self, forKey: .clientEmail)
        clientName = try container.decodeIfPresent(String.self, forKey: .clientName) ?? "Client"
        accountType = try container.decodeIfPresent(String.self, forKey: .accountType) ?? "unknown"
        membershipType = try container.decodeIfPresent(String.self, forKey: .membershipType) ?? "unknown"
        membershipRequestedType = try container.decodeIfPresent(String.self, forKey: .membershipRequestedType)
        firstLoginQuestionnaireCompletedAt = try container.decodeIfPresent(String.self, forKey: .firstLoginQuestionnaireCompletedAt)
        initials = try container.decodeIfPresent(String.self, forKey: .initials) ?? ""
        programTitle = try container.decodeIfPresent(String.self, forKey: .programTitle) ?? "Your Program"
        programSummary = try container.decodeIfPresent(String.self, forKey: .programSummary) ?? ""
        let used = try container.decodeIfPresent(Int.self, forKey: .sessionCountUsed)
        let total = try container.decodeIfPresent(Int.self, forKey: .sessionCountTotal)
        sessionCountUsed = used ?? 0
        sessionCountTotal = total ?? 0
        sessionPackageCountsKnown = used != nil && total != nil
        fitnessGoal = try container.decodeIfPresent(String.self, forKey: .fitnessGoal) ?? ""
        focusTarget = try container.decodeIfPresent(String.self, forKey: .focusTarget) ?? ""
        coachNoteTitle = try container.decodeIfPresent(String.self, forKey: .coachNoteTitle) ?? ""
        coachNoteBody = try container.decodeIfPresent(String.self, forKey: .coachNoteBody) ?? ""
        nutritionPlan = try container.decodeIfPresent(NutritionPlan.self, forKey: .nutritionPlan)
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt)
        syncSource = try container.decodeIfPresent(String.self, forKey: .syncSource)
        sourceVersion = try container.decodeIfPresent(Int.self, forKey: .sourceVersion)
        assignedWorkouts = try container.decodeIfPresent([Workout].self, forKey: .workouts) ?? []
        clientWorkoutLayout = try? container.decodeIfPresent(ClientWorkoutLayout.self, forKey: .clientWorkoutLayout)
        let source = try container.decodeIfPresent(WorkoutLayoutJSON.self, forKey: .workouts) ?? .array([])
        rawAssignedWorkouts = source
        workouts = clientWorkoutLayout?.apply(to: assignedWorkouts, source: source) ?? assignedWorkouts
    }

    var displayInitials: String {
        let saved = initials.trimmingCharacters(in: .whitespacesAndNewlines)
        guard saved.isEmpty else { return saved }

        return clientName
            .split(separator: " ")
            .prefix(2)
            .compactMap(\.first)
            .map(String.init)
            .joined()
            .uppercased()
    }

    var sessionProgress: Double {
        guard sessionCountTotal > 0 else { return 0 }
        return min(Double(sessionCountUsed) / Double(sessionCountTotal), 1)
    }

    func replacingNutritionPlan(_ plan: NutritionPlan) -> ClientProgram {
        ClientProgram(
            id: id,
            clientEmail: clientEmail,
            clientName: clientName,
            initials: initials,
            programTitle: programTitle,
            programSummary: programSummary,
            sessionCountUsed: sessionCountUsed,
            sessionCountTotal: sessionCountTotal,
            fitnessGoal: fitnessGoal,
            focusTarget: focusTarget,
            coachNoteTitle: coachNoteTitle,
            coachNoteBody: coachNoteBody,
            nutritionPlan: plan,
            workouts: workouts,
            updatedAt: updatedAt,
            syncSource: ContinuitySync.source,
            sourceVersion: ContinuitySync.sourceVersion,
            assignedWorkouts: assignedWorkouts,
            clientWorkoutLayout: clientWorkoutLayout,
            rawAssignedWorkouts: rawAssignedWorkouts, accountType: accountType,
            membershipType: membershipType,
            membershipRequestedType: membershipRequestedType,
            firstLoginQuestionnaireCompletedAt: firstLoginQuestionnaireCompletedAt,
            sessionPackageCountsKnown: sessionPackageCountsKnown
        )
    }

    func hasSameWorkoutRevision(as other: ClientProgram) -> Bool {
        id == other.id && rawAssignedWorkouts == other.rawAssignedWorkouts
            && assignedWorkouts == other.assignedWorkouts && clientWorkoutLayout == other.clientWorkoutLayout
    }

    func workoutLayoutPreviewResponseData() throws -> Data {
        try JSONEncoder().encode(WorkoutLayoutJSON.object(["workouts": workoutSource]))
    }

    func replacingWorkoutLayout(_ layout: ClientWorkoutLayout) -> ClientProgram {
        ClientProgram(
            id: id, clientEmail: clientEmail, clientName: clientName, initials: initials,
            programTitle: programTitle, programSummary: programSummary,
            sessionCountUsed: sessionCountUsed, sessionCountTotal: sessionCountTotal,
            fitnessGoal: fitnessGoal, focusTarget: focusTarget, coachNoteTitle: coachNoteTitle,
            coachNoteBody: coachNoteBody, nutritionPlan: nutritionPlan,
            workouts: layout.apply(to: assignedWorkouts, source: workoutSource),
            updatedAt: updatedAt, syncSource: syncSource, sourceVersion: sourceVersion,
            assignedWorkouts: assignedWorkouts, clientWorkoutLayout: layout,
            rawAssignedWorkouts: workoutSource, accountType: accountType,
            membershipType: membershipType,
            membershipRequestedType: membershipRequestedType,
            firstLoginQuestionnaireCompletedAt: firstLoginQuestionnaireCompletedAt,
            sessionPackageCountsKnown: sessionPackageCountsKnown
        )
    }

    private var workoutSource: WorkoutLayoutJSON {
        rawAssignedWorkouts ?? .array(assignedWorkouts.map { workout in
            .object([
                "id": .string(workout.id.uuidString), "title": .string(workout.title),
                "focus": .string(workout.focus), "format": .string(workout.format),
                "exercises": .array(workout.exercises.map { exercise in
                    .object([
                        "code": .string(exercise.code), "name": .string(exercise.name),
                        "prescription": .string(exercise.prescription), "rest": .string(exercise.rest),
                        "instructions": .array(exercise.instructions.map(WorkoutLayoutJSON.string)),
                        "video": .string(exercise.video),
                        "progression": WorkoutProgressionIntegration.json(exercise.progression)
                    ])
                })
            ])
        })
    }
}

/// Matches WorkoutLayout.apply in js/workout-layout.js: version 2 changes only
/// exercises. Coach changes invalidate the saved edit, including source fields
/// that this version of the native Workout model does not otherwise display.
struct ClientWorkoutLayout: Codable, Equatable {
    private let value: WorkoutLayoutJSON

    init(from decoder: Decoder) throws {
        value = try WorkoutLayoutJSON(from: decoder)
    }

    fileprivate init(value: WorkoutLayoutJSON) { self.value = value }

    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }

    fileprivate func apply(to assigned: [Workout], source: WorkoutLayoutJSON) -> [Workout] {
        return assigned.enumerated().map { index, workout in
            guard let values = exerciseOverride(at: index, source: source),
                  let data = try? JSONEncoder().encode(values),
                  let exercises = try? JSONDecoder().decode([Exercise].self, from: data) else { return workout }
            return Workout(id: workout.id, title: workout.title, focus: workout.focus, format: workout.format, exercises: exercises)
        }
    }

    fileprivate func exerciseOverride(at index: Int, source: WorkoutLayoutJSON) -> [WorkoutLayoutJSON]? {
        guard case .object(let layout) = value,
              layout["version"] == .number(2),
              case .string(let serializedSource) = layout["source"],
              let sourceData = serializedSource.data(using: .utf8),
              let savedSource = try? JSONDecoder().decode(WorkoutLayoutJSON.self, from: sourceData),
              savedSource == source else { return nil }
        let replacement: WorkoutLayoutJSON?
        // JavaScript supports both arrays and numeric-keyed objects here.
        switch layout["exercises"] {
        case .array(let values): replacement = values.indices.contains(index) ? values[index] : nil
        case .object(let values): replacement = values[String(index)]
        default: replacement = nil
        }
        guard case .array(let values) = replacement,
              values.allSatisfy({ exercise in
                  guard case .object(let fields) = exercise,
                        case .string(let name) = fields["name"] else { return false }
                  return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              }),
              let data = try? JSONEncoder().encode(values),
              (try? JSONDecoder().decode([Exercise].self, from: data)) != nil else { return nil }
        return values
    }
}

struct ClientWorkoutLayoutUpdate: Encodable {
    let clientWorkoutLayout: ClientWorkoutLayout
    let source: String

    enum CodingKeys: String, CodingKey { case clientWorkoutLayout = "client_workout_layout" }

    /// Uses the raw PostgREST response so JavaScript object-key ordering and
    /// JSON.stringify escaping match the web's exact source fingerprint.
    /// Only fixed JSON parsing/stringifying code runs; server text is a JS string.
    static func make(
        from program: ClientProgram, responseData: Data,
        workoutID: UUID? = nil, exercises: [Exercise]? = nil, restoring: Bool = false
    ) throws -> ClientWorkoutLayoutUpdate {
        guard case .object(let row) = try JSONDecoder().decode(WorkoutLayoutJSON.self, from: responseData),
              case .array(let rawWorkouts) = row["workouts"],
              rawWorkouts.count == program.assignedWorkouts.count,
              let responseText = String(data: responseData, encoding: .utf8), let context = JSContext() else {
            throw ClientWorkoutLayoutError.invalidSource
        }
        context.setObject(responseText, forKeyedSubscript: "programJSON" as NSString)
        guard let source = context.evaluateScript("JSON.stringify(JSON.parse(programJSON).workouts)")?.toString(),
              context.exception == nil,
              let sourceData = source.data(using: .utf8),
              let sourceValue = try? JSONDecoder().decode(WorkoutLayoutJSON.self, from: sourceData),
              sourceValue == .array(rawWorkouts) else { throw ClientWorkoutLayoutError.invalidSource }

        var overrides = rawWorkouts.enumerated().map { index, value -> [WorkoutLayoutJSON] in
            if !restoring, let saved = program.clientWorkoutLayout?.exerciseOverride(at: index, source: sourceValue) { return saved }
            guard case .object(let fields) = value, case .array(let assigned) = fields["exercises"] else { return [] }
            return assigned
        }
        if !restoring {
            guard let workoutID, let exercises,
                  let index = program.assignedWorkouts.firstIndex(where: { $0.id == workoutID }),
                  exercises.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                throw ClientWorkoutLayoutError.invalidWorkout
            }
            overrides[index] = try merging(exercises, into: overrides[index])
        }
        return ClientWorkoutLayoutUpdate(
            clientWorkoutLayout: ClientWorkoutLayout(value: .object([
                "version": .number(2), "source": .string(source),
                "order": .array(rawWorkouts.indices.map { .number(Double($0)) }),
                "exercises": .array(overrides.map(WorkoutLayoutJSON.array))
            ])), source: source
        )
    }

    private static func merging(_ exercises: [Exercise], into raw: [WorkoutLayoutJSON]) throws -> [WorkoutLayoutJSON] {
        let decoded = try JSONDecoder().decode([Exercise].self, from: JSONEncoder().encode(raw))
        var remaining = Set(raw.indices)
        return exercises.map { exercise in
            let indices = remaining.sorted()
            let match = indices.first(where: { decoded[$0] == exercise })
                ?? indices.first(where: { !exercise.code.isEmpty && decoded[$0].code == exercise.code })
                ?? indices.first(where: { decoded[$0].name == exercise.name })
            if let match { remaining.remove(match) }
            if let match, decoded[match] == exercise { return raw[match] }
            var fields: [String: WorkoutLayoutJSON] = [:]
            if let match, case .object(let original) = raw[match] { fields = original }
            let previous = match.map { decoded[$0] }
            if previous?.code != exercise.code { fields["code"] = .string(exercise.code) }
            if previous?.name != exercise.name { fields["name"] = .string(exercise.name) }
            if previous?.prescription != exercise.prescription { fields["prescription"] = .string(exercise.prescription) }
            if previous?.rest != exercise.rest { fields["rest"] = .string(exercise.rest) }
            if previous?.instructions != exercise.instructions {
                ["instruction", "howTo", "how_to", "cues"].forEach { fields.removeValue(forKey: $0) }
                fields["instructions"] = .array(exercise.instructions.map(WorkoutLayoutJSON.string))
            }
            if previous?.video != exercise.video {
                ["videoUrl", "video_url", "youtube_url"].forEach { fields.removeValue(forKey: $0) }
                fields["video"] = .string(exercise.video)
            }
            if previous?.progression != exercise.progression {
                fields["progression"] = WorkoutProgressionIntegration.json(exercise.progression)
            }
            return .object(fields)
        }
    }
}

enum ClientWorkoutLayoutError: Error { case invalidSource, invalidWorkout }

/// Structural JSON comparison avoids Swift dictionary ordering differences while
/// retaining unknown source keys, array order, nulls, and primitive types.
enum WorkoutLayoutJSON: Codable, Equatable {
    case string(String), number(Double), bool(Bool), array([WorkoutLayoutJSON]), object([String: WorkoutLayoutJSON]), null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode([WorkoutLayoutJSON].self) { self = .array(value) }
        else { self = .object(try container.decode([String: WorkoutLayoutJSON].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

struct NutritionPlan: Codable, Equatable {
    let calories: String
    let protein: String
    let carbs: String
    let fat: String
    let guide: String
    let source: String
    let goal: String
    let sex: String
    let age: String
    let height: String
    let currentWeight: String
    let workoutsPerWeek: String
    let dailyMovement: String
    let trainingIntensity: String
    let activityFactor: String
    let maintenanceCalories: String
    let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case calories
        case protein
        case carbs
        case fat
        case guide
        case source
        case goal
        case sex
        case age
        case height
        case currentWeight = "current_weight"
        case workoutsPerWeek = "workouts_per_week"
        case dailyMovement = "daily_movement"
        case trainingIntensity = "training_intensity"
        case activityFactor = "activity_factor"
        case maintenanceCalories = "maintenance_calories"
        case updatedAt = "updated_at"
    }

    init(
        calories: String = "",
        protein: String = "",
        carbs: String = "",
        fat: String = "",
        guide: String = "",
        source: String = "",
        goal: String = "",
        sex: String = "",
        age: String = "",
        height: String = "",
        currentWeight: String = "",
        workoutsPerWeek: String = "",
        dailyMovement: String = "",
        trainingIntensity: String = "",
        activityFactor: String = "",
        maintenanceCalories: String = "",
        updatedAt: String = ""
    ) {
        self.calories = calories
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.guide = guide
        self.source = source
        self.goal = goal
        self.sex = sex
        self.age = age
        self.height = height
        self.currentWeight = currentWeight
        self.workoutsPerWeek = workoutsPerWeek
        self.dailyMovement = dailyMovement
        self.trainingIntensity = trainingIntensity
        self.activityFactor = activityFactor
        self.maintenanceCalories = maintenanceCalories
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        calories = try container.decodeIfPresent(String.self, forKey: .calories) ?? ""
        protein = try container.decodeIfPresent(String.self, forKey: .protein) ?? ""
        carbs = try container.decodeIfPresent(String.self, forKey: .carbs) ?? ""
        fat = try container.decodeIfPresent(String.self, forKey: .fat) ?? ""
        guide = try container.decodeIfPresent(String.self, forKey: .guide) ?? ""
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? ""
        goal = try container.decodeIfPresent(String.self, forKey: .goal) ?? ""
        sex = try container.decodeIfPresent(String.self, forKey: .sex) ?? ""
        age = try container.decodeIfPresent(String.self, forKey: .age) ?? ""
        height = try container.decodeIfPresent(String.self, forKey: .height) ?? ""
        currentWeight = try container.decodeIfPresent(String.self, forKey: .currentWeight) ?? ""
        workoutsPerWeek = try container.decodeIfPresent(String.self, forKey: .workoutsPerWeek) ?? ""
        dailyMovement = try container.decodeIfPresent(String.self, forKey: .dailyMovement) ?? ""
        trainingIntensity = try container.decodeIfPresent(String.self, forKey: .trainingIntensity) ?? ""
        activityFactor = try container.decodeIfPresent(String.self, forKey: .activityFactor) ?? ""
        maintenanceCalories = try container.decodeIfPresent(String.self, forKey: .maintenanceCalories) ?? ""
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
    }

    var hasTargets: Bool {
        [calories, protein, carbs, fat].contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var statusLabel: String {
        switch source {
        case "client_calculator": "CLIENT SETUP"
        case "client_manual": "CLIENT EDITED"
        default: "COACH PLAN"
        }
    }
}

struct ClientNutritionPlanUpdate: Encodable {
    let nutritionPlan: NutritionPlan

    enum CodingKeys: String, CodingKey {
        case nutritionPlan = "nutrition_plan"
    }
}

struct ClientNutritionPlanSyncUpdate: Encodable {
    let nutritionPlan: NutritionPlan
    let syncSource = ContinuitySync.source
    let sourceVersion = ContinuitySync.sourceVersion
    let clientUpdatedAt: String

    init(nutritionPlan: NutritionPlan) {
        self.nutritionPlan = nutritionPlan
        clientUpdatedAt = nutritionPlan.updatedAt.isEmpty
            ? ContinuityDateCoding.string(from: Date())
            : nutritionPlan.updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case nutritionPlan = "nutrition_plan"
        case syncSource = "sync_source"
        case sourceVersion = "source_version"
        case clientUpdatedAt = "client_updated_at"
    }
}

struct Workout: Decodable, Identifiable, Equatable, Hashable {
    let id: UUID
    let title: String
    let focus: String
    let format: String
    let exercises: [Exercise]

    enum CodingKeys: String, CodingKey {
        case id
        case workoutID = "workout_id"
        case templateID = "template_id"
        case title
        case focus
        case format
        case exercises
    }

    init(
        id: UUID = UUID(),
        title: String,
        focus: String = "",
        format: String = "",
        exercises: [Exercise] = []
    ) {
        self.id = id
        self.title = title
        self.focus = focus
        self.format = format
        self.exercises = exercises
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? "Workout"
        focus = try container.decodeIfPresent(String.self, forKey: .focus) ?? ""
        format = try container.decodeIfPresent(String.self, forKey: .format) ?? ""
        exercises = try container.decodeIfPresent([Exercise].self, forKey: .exercises) ?? []

        let suppliedID = (try? container.decodeIfPresent(UUID.self, forKey: .id))
            ?? (try? container.decodeIfPresent(UUID.self, forKey: .workoutID))
            ?? (try? container.decodeIfPresent(UUID.self, forKey: .templateID))
        id = suppliedID ?? ContinuitySync.stableUUID(
            namespace: "fwb-workout-template-v1",
            name: [title, focus, format].joined(separator: "|").lowercased()
        )
    }

    var formatLabel: String {
        switch format.lowercased() {
        case "superset": "Superset"
        case "circuit": "Circuit"
        case "custom": "Custom"
        case "mobility": "Mobility"
        default: "Strength"
        }
    }
}

struct Exercise: Decodable, Identifiable, Equatable, Hashable {
    let code: String
    let name: String
    let prescription: String
    let rest: String
    let instructions: [String]
    let video: String
    let progression: WorkoutProgressionConfig?
    let hasInvalidProgression: Bool

    var id: String {
        code.isEmpty ? name : code
    }

    enum CodingKeys: String, CodingKey {
        case progression
        case code
        case name
        case prescription
        case rest
        case instructions
        case instruction
        case howTo
        case howToSnake = "how_to"
        case cues
        case video
        case videoUrl
        case videoURLSnake = "video_url"
        case youtubeURL = "youtube_url"
    }

    init(
        code: String,
        name: String,
        prescription: String = "",
        rest: String = "",
        instructions: [String] = [],
        video: String = "",
        progression: WorkoutProgressionConfig? = nil,
        hasInvalidProgression: Bool = false
    ) {
        self.code = code
        self.name = name
        self.prescription = prescription
        self.rest = rest
        self.instructions = instructions
        self.video = video
        self.progression = progression
        self.hasInvalidProgression = hasInvalidProgression
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        progression = try? container.decodeIfPresent(WorkoutProgressionConfig.self, forKey: .progression)
        hasInvalidProgression = container.contains(.progression) && (try? container.decodeNil(forKey: .progression)) != true && progression == nil
        code = try container.decodeIfPresent(String.self, forKey: .code) ?? ""
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Exercise"
        prescription = try container.decodeIfPresent(String.self, forKey: .prescription) ?? ""
        rest = try container.decodeIfPresent(String.self, forKey: .rest) ?? ""
        instructions = Self.decodeInstructions(from: container)
        video = try container.decodeIfPresent(String.self, forKey: .video)
            ?? container.decodeIfPresent(String.self, forKey: .videoUrl)
            ?? container.decodeIfPresent(String.self, forKey: .videoURLSnake)
            ?? container.decodeIfPresent(String.self, forKey: .youtubeURL)
            ?? ""
    }

    var instructionSteps: [String] {
        let suppliedSteps = instructions
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return suppliedSteps.isEmpty ? ExerciseInstructionLibrary.steps(for: name) : suppliedSteps
    }

    var demoURL: URL? {
        let savedVideo = video.trimmingCharacters(in: .whitespacesAndNewlines)
        let libraryVideo = WorkoutGenerator.safeDemoURL(savedVideo)
        if !libraryVideo.isEmpty, let url = URL(string: libraryVideo) {
            return url
        }
        guard !savedVideo.isEmpty else {
            return Self.youtubeSearchURL(for: name)
        }

        var rawURL = savedVideo
        if !rawURL.contains("://") {
            rawURL = "https://\(rawURL)"
        }

        guard let url = URL(string: rawURL),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = url.host?.lowercased().replacingOccurrences(of: "www.", with: ""),
              Self.allowedYouTubeHosts.contains(host) else {
            return Self.youtubeSearchURL(for: name)
        }

        return url
    }

    private static let allowedYouTubeHosts: Set<String> = [
        "youtube.com",
        "youtube-nocookie.com",
        "m.youtube.com",
        "youtu.be"
    ]

    private static func youtubeSearchURL(for exerciseName: String) -> URL? {
        let trimmedName = exerciseName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }

        var components = URLComponents(string: "https://www.youtube.com/results")
        components?.queryItems = [
            URLQueryItem(name: "search_query", value: "\(trimmedName) exercise demo")
        ]
        return components?.url
    }

    private static func decodeInstructions(
        from container: KeyedDecodingContainer<CodingKeys>
    ) -> [String] {
        let keys: [CodingKeys] = [.instructions, .instruction, .howTo, .howToSnake, .cues]

        for key in keys {
            if let steps = try? container.decode([String].self, forKey: key), !steps.isEmpty {
                return steps
            }
            if let text = try? container.decode(String.self, forKey: key) {
                let steps = text
                    .components(separatedBy: .newlines)
                    .map {
                        $0.trimmingCharacters(in: .whitespacesAndNewlines)
                            .replacingOccurrences(
                                of: #"^\s*(?:\d+[.)]|[-•])\s*"#,
                                with: "",
                                options: .regularExpression
                            )
                    }
                    .filter { !$0.isEmpty }
                if !steps.isEmpty { return steps }
            }
        }

        return []
    }
}

enum ExerciseInstructionLibrary {
    static func steps(for exerciseName: String) -> [String] {
        let name = exerciseName.lowercased()

        if name.contains("jump rope") {
            return [
                "Stand tall with soft knees and keep your elbows close to your sides.",
                "Turn the rope with small wrist circles and make low, quiet jumps.",
                "Stay relaxed and stop before your calves tighten or your landing gets heavy."
            ]
        }
        if name.contains("knee-to-wall") || name.contains("ankle rock") {
            return [
                "Plant your full foot and point the knee over the second or third toe.",
                "Drive the knee forward toward the wall without letting the heel lift.",
                "Pause briefly, return with control, and use a comfortable range."
            ]
        }
        if name.contains("soleus") || name.contains("bent-knee calf") {
            return [
                "Keep the knee bent so the lower calf stays loaded throughout the rep.",
                "Press through the ball of the foot, lift the heel, and pause at the top.",
                "Lower slowly without bouncing and keep the ankle tracking straight."
            ]
        }
        if name.contains("tibialis") || name.contains("toe raise") {
            return [
                "Keep your heels planted and your body tall.",
                "Pull your toes toward your shins without rocking your hips backward.",
                "Pause at the top and lower the feet under control."
            ]
        }
        if name.contains("pogo") || name.contains("hop") {
            return [
                "Stand tall with soft knees and brace lightly through your trunk.",
                "Use quick, low contacts and land quietly under your center of mass.",
                "Stop the set if rhythm, control, or comfortable calf tolerance changes."
            ]
        }
        if name.contains("squat") {
            return [
                "Set your feet securely, brace your trunk, and keep pressure through the whole foot.",
                "Sit down between your hips while the knees track with the toes.",
                "Drive the floor away and finish tall without rushing the rep."
            ]
        }
        if name.contains("deadlift") || name.contains("rdl") || name.contains("romanian") {
            return [
                "Brace your trunk and keep the weight close to your legs.",
                "Push the hips back while maintaining a long, neutral spine.",
                "Drive through the floor and squeeze the glutes to stand tall."
            ]
        }
        if name.contains("row") {
            return [
                "Set your torso and keep the shoulder away from your ear.",
                "Pull the elbow toward your hip without twisting or shrugging.",
                "Pause briefly, then return to the start under control."
            ]
        }
        if name.contains("press") || name.contains("push-up") || name.contains("pushup") {
            return [
                "Create a stable base and keep your wrists stacked under the load.",
                "Lower with control while keeping your shoulders comfortably positioned.",
                "Press smoothly without bouncing or losing your trunk position."
            ]
        }
        if name.contains("walk") || name.contains("bike") || name.contains("treadmill") {
            return [
                "Begin at an easy pace and gradually settle into the planned effort.",
                "Keep your breathing controlled and your movement relaxed.",
                "Ease down for the final minute instead of stopping abruptly."
            ]
        }

        return [
            "Set up in a stable position and review the prescribed sets, reps, and rest.",
            "Move through a controlled, comfortable range without using momentum.",
            "Stop if you feel sharp pain, unusual symptoms, or cannot maintain good form."
        ]
    }
}

enum CardioLogCodec {
    static func intervalTotalSeconds(work: String, rest: String, rounds: String, stationCount: Int = 1) -> Int? {
        guard let work = Int(work), (1...3600).contains(work),
              let rest = Int(rest), (0...3600).contains(rest),
              let rounds = Int(rounds), (1...100).contains(rounds),
              (1...20).contains(stationCount) else { return nil }
        return work * stationCount * rounds + rest * (rounds - 1)
    }

    static func buildNotes(calories: String, notes: String, heartRate: String = "", effort: String = "",
                           mode: String = "steady", workSeconds: String = "", restSeconds: String = "", rounds: String = "",
                           stations: String = "", amrapCap: String = "", amrapRounds: String = "", amrapReps: String = "",
                           hybridSegments: String = "", hybridSplits: String = "") -> String {
        var parts: [String] = []
        let calories = calories.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !calories.isEmpty { parts.append("Calories: \(calories)") }
        if !heartRate.isEmpty { parts.append("Average heart rate: \(heartRate) bpm") }
        if !effort.isEmpty { parts.append("Effort: \(effort)/10") }
        if mode == "intervals" {
            parts += ["Cardio format: intervals", "Work: \(workSeconds) seconds",
                      "Rest: \(restSeconds) seconds", "Rounds: \(rounds)"]
            let names = stations.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !names.isEmpty { parts.append("Stations: \(names.joined(separator: " | "))") }
        }
        if mode == "amrap" {
            parts += ["Cardio format: amrap", "AMRAP cap: \(amrapCap) minutes"]
            if !amrapRounds.isEmpty { parts.append("AMRAP rounds: \(amrapRounds)") }
            if !amrapReps.isEmpty { parts.append("AMRAP extra reps: \(amrapReps)") }
        }
        if mode == "hybrid" {
            parts.append("Cardio format: hybrid")
            let names = hybridSegments.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !names.isEmpty { parts.append("Hybrid segments: \(names.joined(separator: " | "))") }
            if !hybridSplits.isEmpty { parts.append("Hybrid splits: \(hybridSplits)") }
        }
        if !notes.isEmpty { parts.append(notes) }
        return parts.joined(separator: "\n")
    }

    static func parseNotes(_ value: String?) -> (calories: String, notes: String) {
        let details = parseDetails(value)
        return (details.calories, details.notes)
    }

    static func parseDetails(_ value: String?) -> (calories: String, notes: String, heartRate: String,
        effort: String, mode: String, workSeconds: String, restSeconds: String, rounds: String, stations: String,
        amrapCap: String, amrapRounds: String, amrapReps: String, hybridSegments: String, hybridSplits: String) {
        var fields: [String: String] = [:]
        let patterns: [(String, String)] = [
            ("calories", #"^Calories:\s*(\d+(?:\.\d+)?)\s*$"#),
            ("heartRate", #"^Average heart rate:\s*(\d+)\s*bpm\s*$"#),
            ("effort", #"^Effort:\s*(\d+)\s*/\s*10\s*$"#),
            ("mode", #"^Cardio format:\s*(intervals|steady|amrap|hybrid)\s*$"#),
            ("workSeconds", #"^Work:\s*(\d+)\s*seconds?\s*$"#),
            ("restSeconds", #"^Rest:\s*(\d+)\s*seconds?\s*$"#),
            ("rounds", #"^Rounds:\s*(\d+)\s*$"#),
            ("stations", #"^Stations:\s*(.+)\s*$"#),
            ("amrapCap", #"^AMRAP cap:\s*(\d+)\s*minutes?\s*$"#),
            ("amrapRounds", #"^AMRAP rounds:\s*(\d+)\s*$"#),
            ("amrapReps", #"^AMRAP extra reps:\s*(\d+)\s*$"#),
            ("hybridSegments", #"^Hybrid segments:\s*(.+)\s*$"#),
            ("hybridSplits", #"^Hybrid splits:\s*(.+)\s*$"#)
        ]
        var userLines: [String] = []
        for line in (value ?? "").components(separatedBy: .newlines) {
            var recognized = false
            for (key, pattern) in patterns {
                guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                      let match = expression.firstMatch(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line)),
                      let range = Range(match.range(at: 1), in: line) else { continue }
                fields[key] = String(line[range])
                recognized = true
                break
            }
            if !recognized { userLines.append(line) }
        }
        return (fields["calories"] ?? "", userLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
                fields["heartRate"] ?? "", fields["effort"] ?? "", fields["mode"] ?? "steady",
                fields["workSeconds"] ?? "", fields["restSeconds"] ?? "", fields["rounds"] ?? "",
                (fields["stations"] ?? "").replacingOccurrences(of: " | ", with: "\n"),
                fields["amrapCap"] ?? "", fields["amrapRounds"] ?? "", fields["amrapReps"] ?? "",
                (fields["hybridSegments"] ?? "").replacingOccurrences(of: " | ", with: "\n"),
                fields["hybridSplits"] ?? "")
    }
}

struct ExerciseNameRecord: Decodable {
    let exerciseCode: String
    let exerciseName: String

    enum CodingKeys: String, CodingKey {
        case exerciseCode = "exercise_code"
        case exerciseName = "exercise_name"
    }
}

enum ExerciseNameIdentity {
    private static let tokenAliases: [String: String] = [
        "db": "dumbbell",
        "dumbell": "dumbbell",
        "bb": "barbell",
        "asst": "assisted"
    ]

    private static let inclineBarbellBenchPress = "Incline Barbell Bench Press"
    private static let inclineBarbellBenchPressKey = "incline barbell bench press"
    private static let machineStepUp = "Machine Step-Up"
    private static let machineStepUpKey = "machine step up"
    private static let builtInNamesByKey: [String: String] = {
        Dictionary(ExerciseLibrary.items.map { item in
            (key(for: item.exercise.name), item.exercise.name.fwbTitleCased)
        }, uniquingKeysWith: { first, _ in first })
    }()

    static func displayKey(for name: String) -> String {
        name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
            .replacingOccurrences(of: "&", with: " and ")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func key(for name: String) -> String {
        let tokens = displayKey(for: name)
            .split(separator: " ")
            .map(String.init)
            .map { tokenAliases[$0] ?? $0 }
            .joined(separator: " ")
        switch tokens {
        case "incline bench press", "incline bench press barbell", "barbell incline bench press":
            return inclineBarbellBenchPressKey
        case "step up machine bootybuilder", "booty builder selectorized step up", "booty builder step up machine":
            return machineStepUpKey
        default:
            return tokens
        }
    }

    static func catalogCanonicalName(forKey key: String) -> String? {
        switch key {
        case inclineBarbellBenchPressKey: return inclineBarbellBenchPress
        case machineStepUpKey: return machineStepUp
        default: return nil
        }
    }

    static func canonicalCatalogExercise(forKey key: String, in exercises: [ApprovedExercise]) -> ApprovedExercise? {
        guard catalogCanonicalName(forKey: key) != nil else { return nil }
        return exercises.first { displayKey(for: $0.name) == key }
    }

    static func catalogEntriesByName(_ exercises: [ApprovedExercise]) -> [String: ApprovedExercise] {
        var entries: [String: ApprovedExercise] = [:]
        for exercise in exercises {
            for label in [exercise.name] + exercise.aliases {
                let key = key(for: label)
                if !key.isEmpty, entries[key] == nil {
                    entries[key] = exercise
                }
            }
        }
        for key in [inclineBarbellBenchPressKey, machineStepUpKey] {
            if let canonical = canonicalCatalogExercise(forKey: key, in: exercises) {
                entries[key] = canonical
            }
        }
        return entries
    }

    static func canonicalName(
        for name: String,
        approvedExercises: [ApprovedExercise] = []
    ) -> String {
        let identity = key(for: name)
        guard !identity.isEmpty else { return "Exercise" }
        if let canonical = catalogCanonicalName(forKey: identity) { return canonical }

        if let approved = approvedExercises.first(where: { exercise in
            key(for: exercise.name) == identity
                || exercise.aliases.contains { key(for: $0) == identity }
        }) {
            return approved.name.fwbTitleCased
        }

        return builtInNamesByKey[identity] ?? name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .fwbTitleCased
    }
}

/// Resolves historical labels using the approved catalog. An exact catalog
/// name takes priority, and a label shared by distinct lifts stays separate.
struct ExerciseHistoryIdentity {
    private let namesByKey: [String: String]
    private let canonicalKeyByAlias: [String: String]
    private let aliasesByCanonicalKey: [String: [String]]

    init(approvedExercises: [ApprovedExercise] = []) {
        var names: [String: String] = [:]
        for exercise in approvedExercises {
            let key = ExerciseNameIdentity.key(for: exercise.name)
            if !key.isEmpty, names[key] == nil { names[key] = exercise.name.fwbTitleCased }
        }

        var claims: [String: Set<String>] = [:]
        for exercise in approvedExercises {
            let owner = ExerciseNameIdentity.key(for: exercise.name)
            guard !owner.isEmpty else { continue }
            for alias in exercise.aliases {
                let key = ExerciseNameIdentity.key(for: alias)
                guard !key.isEmpty, names[key] == nil else { continue }
                claims[key, default: []].insert(owner)
            }
        }

        let unique = claims.compactMapValues { $0.count == 1 ? $0.first : nil }
        namesByKey = names
        canonicalKeyByAlias = unique
        aliasesByCanonicalKey = Dictionary(grouping: unique.keys.sorted(), by: { unique[$0] ?? $0 })
    }

    func key(for name: String) -> String {
        let key = ExerciseNameIdentity.key(for: name)
        return canonicalKeyByAlias[key] ?? key
    }

    func matches(_ first: String, _ second: String) -> Bool {
        let firstKey = key(for: first)
        return !firstKey.isEmpty && firstKey == key(for: second)
    }

    func canonicalName(for name: String) -> String {
        let key = key(for: name)
        return ExerciseNameIdentity.catalogCanonicalName(forKey: key)
            ?? namesByKey[key]
            ?? ExerciseNameIdentity.canonicalName(for: name)
    }

    func searchLabels(for name: String) -> [String] {
        [name, canonicalName(for: name)] + (aliasesByCanonicalKey[key(for: name)] ?? [])
    }
}

struct ApprovedExercise: Decodable, Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    let aliases: [String]
    let primaryMuscle: String
    let secondaryMuscles: [String]
    let equipment: String
    let difficulty: String
    let movementPattern: String
    let defaultSets: Int
    let defaultReps: String
    let defaultRestSeconds: Int
    let substitutionGroup: String
    let demoURL: String?
    var imageURL: String? = nil
    var motionURL: String? = nil
    let instructions: String

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case aliases
        case primaryMuscle = "primary_muscle"
        case secondaryMuscles = "secondary_muscles"
        case equipment
        case difficulty
        case movementPattern = "movement_pattern"
        case defaultSets = "default_sets"
        case defaultReps = "default_reps"
        case defaultRestSeconds = "default_rest_seconds"
        case substitutionGroup = "substitution_group"
        case demoURL = "demo_url"
        case imageURL = "image_url"
        case motionURL = "motion_url"
        case instructions
    }
}

enum ExerciseSuggestionLibrary {
    static func merged(_ groups: [[String]]) -> [String] {
        var namesByKey: [String: String] = [:]

        for name in groups.flatMap({ $0 }) {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = ExerciseNameIdentity.key(for: trimmed)
            guard !trimmed.isEmpty, namesByKey[key] == nil else { continue }
            namesByKey[key] = trimmed.fwbTitleCased
        }

        return namesByKey.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static func matches(query: String, within names: [String], limit: Int = 6) -> [String] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedQuery = ExerciseNameIdentity.key(for: trimmedQuery)
        let displayQuery = ExerciseNameIdentity.displayKey(for: trimmedQuery)

        return names
            .compactMap { candidate -> (name: String, score: Double)? in
                let normalizedCandidate = ExerciseNameIdentity.key(for: candidate)
                let displayCandidate = ExerciseNameIdentity.displayKey(for: candidate)

                guard displayCandidate != displayQuery else { return nil }
                guard !normalizedQuery.isEmpty else { return (candidate, 0) }

                let score = similarityScore(normalizedQuery, normalizedCandidate)
                return score >= 0.60 ? (candidate, score) : nil
            }
            .sorted { left, right in
                let leftStartsWithQuery = ExerciseNameIdentity.key(for: left.name).hasPrefix(normalizedQuery)
                let rightStartsWithQuery = ExerciseNameIdentity.key(for: right.name).hasPrefix(normalizedQuery)
                if leftStartsWithQuery != rightStartsWithQuery {
                    return leftStartsWithQuery
                }
                if left.score != right.score {
                    return left.score > right.score
                }
                return left.name.localizedCaseInsensitiveCompare(right.name) == .orderedAscending
            }
            .prefix(limit)
            .map(\.name)
    }

    static func matchesWordPrefixes(query: String, candidate: String) -> Bool {
        let prefixes = ExerciseNameIdentity.key(for: query).split(separator: " ")
        let words = ExerciseNameIdentity.key(for: candidate).split(separator: " ")
        return !prefixes.isEmpty && prefixes.allSatisfy { prefix in
            words.contains { $0.hasPrefix(prefix) }
        }
    }

    private static func similarityScore(_ query: String, _ candidate: String) -> Double {
        if query == candidate { return 1 }
        if hasConflictingModifier(query, candidate) { return 0 }
        if matchesWordPrefixes(query: query, candidate: candidate) {
            return candidate.hasPrefix(query) ? 0.96 : 0.88
        }
        // A partial word is not a typo: "Che" must not match "Crunches".
        guard query.count >= 6 || query.split(separator: " ").count > 1 else { return 0 }
        if candidate.contains(query) || query.contains(candidate) { return 0.88 }

        let queryTokens = Set(query.split(separator: " ").map(String.init))
        let candidateTokens = Set(candidate.split(separator: " ").map(String.init))
        let union = queryTokens.union(candidateTokens).count
        let tokenOverlap = union == 0
            ? 0
            : Double(queryTokens.intersection(candidateTokens).count) / Double(union)
        let longestNameLength = max(max(query.count, candidate.count), 1)
        let editSimilarity = 1 - Double(editDistance(query, candidate)) / Double(longestNameLength)
        return max(tokenOverlap, (tokenOverlap * 0.55) + (editSimilarity * 0.45))
    }

    private static func hasConflictingModifier(_ query: String, _ candidate: String) -> Bool {
        let groups = [
            ["incline", "decline", "flat"],
            ["abduction", "adduction"],
            ["chest", "reverse"],
            ["seated", "standing", "lying"]
        ]
        let queryTokens = Set(query.split(separator: " ").map(String.init))
        let candidateTokens = Set(candidate.split(separator: " ").map(String.init))

        if groups.contains(where: { group in
            let queryModifier = group.first(where: queryTokens.contains)
            let candidateModifier = group.first(where: candidateTokens.contains)
            return queryModifier != nil && candidateModifier != nil && queryModifier != candidateModifier
        }) {
            return true
        }

        let equipment = Set(["dumbbell", "barbell", "cable", "machine", "smith"])
        let queryEquipment = queryTokens.intersection(equipment)
        let candidateEquipment = candidateTokens.intersection(equipment)
        if !queryEquipment.isEmpty, !candidateEquipment.isEmpty, queryEquipment != candidateEquipment {
            return true
        }

        let queryWithoutEquipment = queryTokens.subtracting(equipment)
        let candidateWithoutEquipment = candidateTokens.subtracting(equipment)
        return queryWithoutEquipment == candidateWithoutEquipment
            && queryEquipment != candidateEquipment
    }

    private static func editDistance(_ left: String, _ right: String) -> Int {
        let leftCharacters = Array(left)
        let rightCharacters = Array(right)
        var previous = Array(0...rightCharacters.count)

        for (leftIndex, leftCharacter) in leftCharacters.enumerated() {
            var current = [leftIndex + 1]
            for (rightIndex, rightCharacter) in rightCharacters.enumerated() {
                current.append(min(
                    current[rightIndex] + 1,
                    previous[rightIndex + 1] + 1,
                    previous[rightIndex] + (leftCharacter == rightCharacter ? 0 : 1)
                ))
            }
            previous = current
        }

        return previous.last ?? 0
    }
}

struct ExerciseLibraryItem: Identifiable, Hashable {
    let category: String
    let exercise: Exercise

    var id: String { exercise.id }
}

enum ExerciseLibrary {
    static let items: [ExerciseLibraryItem] = {
        var results: [ExerciseLibraryItem] = []

        func add(_ category: String, _ names: [String]) {
            for name in names {
                let code = "LIB-" + name
                    .uppercased()
                    .replacingOccurrences(of: "[^A-Z0-9]+", with: "-", options: .regularExpression)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
                results.append(
                    ExerciseLibraryItem(
                        category: category,
                        exercise: Exercise(code: code, name: name, prescription: "3 sets")
                    )
                )
            }
        }

        add("Upper Body", [
            "Barbell Bench Press", "Dumbbell Bench Press", "Incline Dumbbell Press",
            "Push-Up", "Cable Chest Fly", "Dumbbell Chest Fly", "Pec Deck Chest Fly",
            "Overhead Press", "Seated Dumbbell Shoulder Press", "Standing Dumbbell Shoulder Press",
            "Lateral Raise", "Rear Delt Fly", "Dumbbell Reverse Fly", "Pull-Up", "Chin-Up", "Lat Pulldown",
            "Barbell Row", "One-Arm Dumbbell Row", "Seated Cable Row", "Face Pull",
            "Barbell Curl", "Dumbbell Curl", "Hammer Curl", "Cable Triceps Pushdown",
            "Overhead Triceps Extension", "Seated Dip Machine", "Assisted Dip"
        ])
        add("Lower Body", [
            "Back Squat", "Front Squat", "Goblet Squat", "Leg Press", "Split Squat",
            "Bulgarian Split Squat", "Reverse Lunge", "Walking Lunge", "Step-Up",
            "Romanian Deadlift", "Conventional Deadlift", "Sumo Deadlift", "Hip Thrust",
            "Glute Bridge", "Leg Extension", "Seated Leg Curl", "Lying Leg Curl",
            "Standing Calf Raise", "Seated Calf Raise", "Cable Hip Abduction"
        ])
        add("Core", [
            "Dead Bug", "Bird Dog", "Front Plank", "Side Plank", "Pallof Press",
            "Cable Chop", "Hanging Knee Raise", "Lying Leg Raise", "Reverse Crunch", "Ab Wheel Rollout",
            "Farmer Carry", "Suitcase Carry"
        ])
        add("Bodyweight", [
            "Bodyweight Squat", "Bench Dip", "Inverted Row", "Bear Crawl",
            "Mountain Climber", "Jumping Jack", "Burpee", "Single-Leg Glute Bridge"
        ])

        results.append(contentsOf: mobilityItems)
        return results
    }()

    static let mobilityItems: [ExerciseLibraryItem] = [
        mobility("Mobility", "90/90 Hip Switch", "2 x 8 each side", [
            "Sit tall with both knees bent and feet wider than hip width.",
            "Rotate both knees together toward the opposite side without forcing the range.",
            "Keep the movement slow and use your hands for support if needed."
        ]),
        mobility("Mobility", "Cat-Cow", "2 x 8 slow reps", [
            "Start on hands and knees with your hands under shoulders and knees under hips.",
            "Slowly alternate between rounding and extending your spine.",
            "Move with your breath and stay within a comfortable range."
        ]),
        mobility("Mobility", "Open Book Thoracic Rotation", "2 x 8 each side", [
            "Lie on your side with hips and knees bent and arms extended in front.",
            "Rotate the top arm and chest open while keeping both knees together.",
            "Pause briefly, then return without forcing your shoulder toward the floor."
        ]),
        mobility("Mobility", "Half-Kneeling Ankle Rock", "2 x 10 each side", [
            "Set up half-kneeling with the front foot flat.",
            "Drive the front knee forward over the middle toes while keeping the heel down.",
            "Return smoothly and avoid letting the arch collapse."
        ]),
        mobility("Mobility", "World's Greatest Stretch", "2 x 5 each side", [
            "Step into a long lunge and place both hands inside the front foot.",
            "Rotate the inside arm toward the ceiling while keeping the back leg long.",
            "Return with control and switch sides."
        ]),
        mobility("Mobility", "Wall Shoulder Slide", "2 x 10", [
            "Stand with your back against a wall and ribs gently down.",
            "Slide your arms upward while keeping the movement comfortable.",
            "Lower slowly without shrugging."
        ]),
        mobility("Stretching", "Half-Kneeling Hip Flexor Stretch", "2 x 30 sec each side", [
            "Start half-kneeling and gently tuck your pelvis.",
            "Shift forward until you feel the front of the rear hip stretch.",
            "Keep your ribs stacked and avoid arching your lower back."
        ]),
        mobility("Stretching", "Doorway Pec Stretch", "2 x 30 sec each side", [
            "Place one forearm on a doorway with the elbow near shoulder height.",
            "Turn your chest away until you feel a gentle stretch across the chest.",
            "Keep the shoulder relaxed and stop if you feel pinching."
        ]),
        mobility("Stretching", "Supine Hamstring Stretch", "2 x 30 sec each side", [
            "Lie on your back and raise one leg with a strap behind the thigh or foot.",
            "Straighten the knee only as far as you can without lifting your hips.",
            "Breathe slowly and keep the opposite leg relaxed."
        ]),
        mobility("Stretching", "Figure-Four Glute Stretch", "2 x 30 sec each side", [
            "Lie on your back and cross one ankle over the opposite thigh.",
            "Draw the supporting leg toward you until the glute stretches.",
            "Keep your head and shoulders relaxed."
        ]),
        mobility("Stretching", "Child's Pose Lat Stretch", "2 x 30 sec", [
            "Sit your hips toward your heels with both hands reaching forward.",
            "Walk your hands slightly to one side to emphasize the opposite lat.",
            "Breathe into your back and avoid forcing the shoulder."
        ]),
        mobility("Stretching", "Standing Calf Stretch", "2 x 30 sec each side", [
            "Place both hands on a wall and step one foot back.",
            "Keep the rear heel down and the toes pointing forward.",
            "Lean forward gently until the calf stretches."
        ]),
        mobility("Foam Rolling", "Upper Back Foam Roll", "1 x 60–90 sec", [
            "Place the roller across your upper back and support your head with your hands.",
            "Lift your hips slightly and roll from the upper ribs to the shoulder blades.",
            "Move slowly and do not roll directly on your neck or lower back."
        ]),
        mobility("Foam Rolling", "Lat Foam Roll", "1 x 45–60 sec each side", [
            "Lie on your side with the roller below the armpit.",
            "Rotate slightly backward and roll along the outer upper back.",
            "Use your legs to control pressure and avoid numbness or tingling."
        ]),
        mobility("Foam Rolling", "Quad Foam Roll", "1 x 60 sec each side", [
            "Lie face down with the roller under one thigh.",
            "Use your arms and opposite leg to roll from below the hip to above the knee.",
            "Pause on tight areas without pressing directly on the kneecap."
        ]),
        mobility("Foam Rolling", "Glute Foam Roll", "1 x 60 sec each side", [
            "Sit on the roller and cross one ankle over the opposite knee.",
            "Lean toward the crossed-leg side and roll across the glute.",
            "Keep the pressure tolerable and your breathing relaxed."
        ]),
        mobility("Foam Rolling", "Calf Foam Roll", "1 x 60 sec each side", [
            "Place one calf on the roller and support yourself with your hands.",
            "Roll from above the ankle to below the knee.",
            "Rotate the leg slightly to reach the inner and outer calf."
        ]),
        mobility("Foam Rolling", "Adductor Foam Roll", "1 x 45–60 sec each side", [
            "Lie face down with one knee bent out to the side and the roller under the inner thigh.",
            "Roll from just above the knee toward the groin with controlled pressure.",
            "Avoid sensitive areas and stop if you feel sharp pain."
        ])
    ]

    static var names: [String] { items.map(\.exercise.name) }
    static var categories: [String] {
        Array(Set(items.map(\.category))).sorted()
    }

    static func exercise(named name: String) -> Exercise? {
        items.first {
            $0.exercise.name.caseInsensitiveCompare(name.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
        }?.exercise
    }

    static func category(for name: String) -> String? {
        items.first {
            $0.exercise.name.caseInsensitiveCompare(name.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
        }?.category
    }

    private static func mobility(
        _ category: String,
        _ name: String,
        _ prescription: String,
        _ instructions: [String]
    ) -> ExerciseLibraryItem {
        let code = "MOB-" + name
            .uppercased()
            .replacingOccurrences(of: "[^A-Z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return ExerciseLibraryItem(
            category: category,
            exercise: Exercise(
                code: code,
                name: name,
                prescription: prescription,
                instructions: instructions
            )
        )
    }
}

enum WorkoutEffortScale: String, CaseIterable, Codable, Identifiable {
    case rpe
    case rir

    var id: String { rawValue }
    var title: String { rawValue.uppercased() }

    var range: ClosedRange<Double> {
        switch self {
        case .rpe: return 1...10
        case .rir: return 0...10
        }
    }

    var rangeLabel: String {
        switch self {
        case .rpe: return "1–10"
        case .rir: return "0–10"
        }
    }

    var explanation: String {
        switch self {
        case .rpe:
            return "Rate of perceived exertion. 1 feels very easy; 10 is your maximum effort."
        case .rir:
            return "Reps in reserve. 0 means no more reps were possible; 10 means about ten remained."
        }
    }

    func validationMessage(for text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let value = Double(trimmed), value.isFinite else {
            return "Enter a number from \(rangeLabel)."
        }
        guard range.contains(value) else {
            return "\(title) must be between \(rangeLabel)."
        }
        return nil
    }

    func formatted(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%g", value)
    }
}

enum WorkoutSetType: String, CaseIterable, Codable, Equatable, Hashable {
    case working
    case warmUp = "warm_up"
    case drop
    case failure
    case timed

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? .working
    }

    var title: String {
        switch self {
        case .working: return "Working"
        case .warmUp: return "Warm-up"
        case .drop: return "Drop"
        case .failure: return "Failure"
        case .timed: return "Timed"
        }
    }

    var compactTitle: String {
        switch self {
        case .working: return "WORK"
        case .warmUp: return "WARM"
        case .drop: return "DROP"
        case .failure: return "FAIL"
        case .timed: return "TIME"
        }
    }

    var systemImage: String {
        switch self {
        case .working: return "dumbbell.fill"
        case .warmUp: return "flame"
        case .drop: return "arrow.down.right"
        case .failure: return "bolt.fill"
        case .timed: return "stopwatch.fill"
        }
    }

    /// Warm-up and timed efforts remain visible in history, but they should not
    /// inflate working-set volume or compete for weight/repetition records.
    var countsTowardWorkingMetrics: Bool {
        self != .warmUp && self != .timed
    }
}

enum WorkoutGym {
    static func cleaned(_ name: String?) -> String? {
        guard let name else { return nil }
        let value = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !value.isEmpty else { return nil }
        return String(value.prefix(80))
    }

    static func matches(_ recordGym: String?, selectedGym: String?) -> Bool {
        guard let selected = cleaned(selectedGym) else { return true }
        return cleaned(recordGym)?.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            == selected.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    static func recent(for email: String, defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: preferenceKey(for: email)) ?? []
    }

    static func remember(_ name: String, for email: String, defaults: UserDefaults = .standard) {
        guard let name = cleaned(name) else { return }
        let names = [name] + recent(for: email, defaults: defaults).filter { !matches($0, selectedGym: name) }
        defaults.set(Array(names.prefix(8)), forKey: preferenceKey(for: email))
        defaults.set(hidden(for: email, defaults: defaults).filter { !matches($0, selectedGym: name) },
                     forKey: hiddenPreferenceKey(for: email))
    }

    static func hidden(for email: String, defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: hiddenPreferenceKey(for: email)) ?? []
    }

    static func forget(_ name: String, for email: String, defaults: UserDefaults = .standard) {
        guard let name = cleaned(name) else { return }
        defaults.set(recent(for: email, defaults: defaults).filter { !matches($0, selectedGym: name) },
                     forKey: preferenceKey(for: email))
        let names = [name] + hidden(for: email, defaults: defaults).filter { !matches($0, selectedGym: name) }
        defaults.set(Array(names.prefix(100)), forKey: hiddenPreferenceKey(for: email))
        if matches(defaultName(for: email, defaults: defaults), selectedGym: name) {
            setDefault(nil, for: email, defaults: defaults)
        }
    }

    static func history(recent: [String], sessionGyms: [String?], hidden: [String] = []) -> [String] {
        var names: [String] = []
        for candidate in recent.map(Optional.some) + sessionGyms {
            guard let name = cleaned(candidate),
                  !hidden.contains(where: { matches($0, selectedGym: name) }),
                  !names.contains(where: { matches($0, selectedGym: name) }) else { continue }
            names.append(name)
            if names.count == 8 { break }
        }
        return names
    }

    static func defaultName(for email: String, defaults: UserDefaults = .standard) -> String? {
        cleaned(defaults.string(forKey: defaultPreferenceKey(for: email)))
    }

    static func setDefault(_ name: String?, for email: String, defaults: UserDefaults = .standard) {
        let key = defaultPreferenceKey(for: email)
        if let name = cleaned(name) {
            defaults.set(name, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private static func preferenceKey(for email: String) -> String {
        "fwb.workoutGyms.v1.\(email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    private static func defaultPreferenceKey(for email: String) -> String {
        "fwb.defaultWorkoutGym.v1.\(email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    private static func hiddenPreferenceKey(for email: String) -> String {
        "fwb.hiddenWorkoutGyms.v1.\(email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }
}

struct WorkoutLogRecord: Decodable, Equatable {
    let sessionID: UUID?
    let setID: UUID?
    let exerciseCode: String
    let exerciseName: String
    let gymName: String?
    let setNumber: Int
    let weightUsed: Double
    let reps: Double?
    let notes: String?
    let exerciseOrder: Int?
    let source: String
    let sourceVersion: Int
    let updatedAt: Date?
    let updatedAtVersion: String?
    let completedAt: Date?
    let effortScale: WorkoutEffortScale?
    let effortValue: Double?
    let setType: WorkoutSetType?
    let durationSeconds: Double?
    let progressionTarget: WorkoutProgressionConfig?

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case setID = "set_id"
        case exerciseCode = "exercise_code"
        case exerciseName = "exercise_name"
        case gymName = "gym_name"
        case setNumber = "set_number"
        case weightUsed = "weight_used"
        case reps
        case notes
        case exerciseOrder = "exercise_order"
        case source
        case sourceVersion = "source_version"
        case updatedAt = "updated_at"
        case completedAt = "completed_at"
        case effortScale = "effort_scale"
        case effortValue = "effort_value"
        case setType = "set_type"
        case durationSeconds = "duration_seconds"
        case progressionTarget = "progression_target"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try container.decodeIfPresent(UUID.self, forKey: .sessionID)
        setID = try container.decodeIfPresent(UUID.self, forKey: .setID)
        exerciseCode = try container.decode(String.self, forKey: .exerciseCode)
        exerciseName = try container.decode(String.self, forKey: .exerciseName)
        gymName = WorkoutGym.cleaned(try container.decodeIfPresent(String.self, forKey: .gymName))
        setNumber = try container.decode(Int.self, forKey: .setNumber)
        weightUsed = try container.decode(Double.self, forKey: .weightUsed)
        reps = try container.decodeIfPresent(Double.self, forKey: .reps)
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        exerciseOrder = try container.decodeIfPresent(Int.self, forKey: .exerciseOrder)
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? "legacy"
        sourceVersion = try container.decodeIfPresent(Int.self, forKey: .sourceVersion) ?? 0
        updatedAtVersion = try container.decodeIfPresent(String.self, forKey: .updatedAt)
        updatedAt = ContinuityDateCoding.date(from: updatedAtVersion)
        completedAt = ContinuityDateCoding.date(from: try container.decodeIfPresent(String.self, forKey: .completedAt))
        effortScale = try container.decodeIfPresent(WorkoutEffortScale.self, forKey: .effortScale)
        effortValue = try container.decodeIfPresent(Double.self, forKey: .effortValue)
        setType = try container.decodeIfPresent(WorkoutSetType.self, forKey: .setType)
        durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
        progressionTarget = try? container.decodeIfPresent(WorkoutProgressionConfig.self, forKey: .progressionTarget)
    }

    var key: WorkoutLogKey {
        WorkoutLogKey(exerciseCode: exerciseCode, setNumber: setNumber)
    }

    var effortLabel: String? {
        guard let effortScale, let effortValue else { return nil }
        return "\(effortScale.title) \(effortScale.formatted(effortValue))"
    }

    var resolvedSetType: WorkoutSetType {
        setType ?? (setNumber >= WorkoutSetNumber.warmUpBase ? .warmUp : .working)
    }
}

struct WorkoutHistoryRecord: Codable, Equatable {
    let rowID: UUID?
    let hasSessionIdentity: Bool
    let sessionID: UUID?
    let setID: UUID?
    let entryDate: String
    let workoutTitle: String
    let exerciseCode: String
    let exerciseName: String
    let gymName: String?
    let setNumber: Int
    let weightUsed: Double
    let reps: Double?
    let notes: String?
    let exerciseOrder: Int?
    let source: String
    let sourceVersion: Int
    let updatedAt: Date?
    let completedAt: Date?
    let effortScale: WorkoutEffortScale?
    let effortValue: Double?
    let setType: WorkoutSetType?
    let hasKnownSetType: Bool
    let durationSeconds: Double?
    let workoutDurationSeconds: Double?
    let progressionTarget: WorkoutProgressionConfig?

    enum CodingKeys: String, CodingKey {
        case rowID = "id"
        case hasSessionIdentity = "fwb_session_identity_known"
        case sessionID = "session_id"
        case setID = "set_id"
        case entryDate = "entry_date"
        case workoutTitle = "workout_title"
        case exerciseCode = "exercise_code"
        case exerciseName = "exercise_name"
        case gymName = "gym_name"
        case setNumber = "set_number"
        case weightUsed = "weight_used"
        case reps
        case notes
        case exerciseOrder = "exercise_order"
        case source
        case sourceVersion = "source_version"
        case updatedAt = "updated_at"
        case completedAt = "completed_at"
        case effortScale = "effort_scale"
        case effortValue = "effort_value"
        case setType = "set_type"
        case hasKnownSetType = "fwb_set_type_known"
        case durationSeconds = "duration_seconds"
        case workoutDurationSeconds = "workout_duration_seconds"
        case progressionTarget = "progression_target"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rowID = try container.decodeIfPresent(UUID.self, forKey: .rowID)
        hasSessionIdentity = try container.decodeIfPresent(Bool.self, forKey: .hasSessionIdentity)
            ?? container.contains(.sessionID)
        sessionID = try container.decodeIfPresent(UUID.self, forKey: .sessionID)
        setID = try container.decodeIfPresent(UUID.self, forKey: .setID)
        entryDate = try container.decode(String.self, forKey: .entryDate)
        workoutTitle = try container.decode(String.self, forKey: .workoutTitle)
        exerciseCode = try container.decode(String.self, forKey: .exerciseCode)
        exerciseName = try container.decode(String.self, forKey: .exerciseName)
        gymName = WorkoutGym.cleaned(try container.decodeIfPresent(String.self, forKey: .gymName))
        setNumber = try container.decode(Int.self, forKey: .setNumber)
        weightUsed = try container.decode(Double.self, forKey: .weightUsed)
        reps = try container.decodeIfPresent(Double.self, forKey: .reps)
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        exerciseOrder = try container.decodeIfPresent(Int.self, forKey: .exerciseOrder)
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? "legacy"
        sourceVersion = try container.decodeIfPresent(Int.self, forKey: .sourceVersion) ?? 0
        updatedAt = ContinuityDateCoding.date(from: try container.decodeIfPresent(String.self, forKey: .updatedAt))
        completedAt = ContinuityDateCoding.date(from: try container.decodeIfPresent(String.self, forKey: .completedAt))
        effortScale = try container.decodeIfPresent(WorkoutEffortScale.self, forKey: .effortScale)
        effortValue = try container.decodeIfPresent(Double.self, forKey: .effortValue)
        let rawSetType = try? container.decodeIfPresent(String.self, forKey: .setType)
        hasKnownSetType = (try? container.decodeIfPresent(Bool.self, forKey: .hasKnownSetType)) ?? (rawSetType == nil || WorkoutSetType(rawValue: rawSetType!) != nil)
        setType = try container.decodeIfPresent(WorkoutSetType.self, forKey: .setType)
        durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
        workoutDurationSeconds = try container.decodeIfPresent(Double.self, forKey: .workoutDurationSeconds)
        progressionTarget = try? container.decodeIfPresent(WorkoutProgressionConfig.self, forKey: .progressionTarget)
    }

    init(
        rowID: UUID? = nil,
        hasSessionIdentity: Bool = true,
        sessionID: UUID? = nil,
        setID: UUID? = nil,
        entryDate: String,
        workoutTitle: String,
        exerciseCode: String,
        exerciseName: String,
        gymName: String? = nil,
        exerciseOrder: Int? = nil,
        setNumber: Int,
        weightUsed: Double,
        reps: Double?,
        notes: String?,
        source: String = "legacy",
        sourceVersion: Int = 0,
        updatedAt: Date? = nil,
        completedAt: Date? = nil,
        effortScale: WorkoutEffortScale? = nil,
        effortValue: Double? = nil,
        setType: WorkoutSetType? = nil,
        durationSeconds: Double? = nil,
        workoutDurationSeconds: Double? = nil,
        progressionTarget: WorkoutProgressionConfig? = nil
    ) {
        self.rowID = rowID
        self.hasSessionIdentity = hasSessionIdentity
        self.sessionID = sessionID
        self.setID = setID
        self.entryDate = entryDate
        self.workoutTitle = workoutTitle
        self.exerciseCode = exerciseCode
        self.exerciseName = exerciseName
        self.gymName = WorkoutGym.cleaned(gymName)
        self.exerciseOrder = exerciseOrder
        self.setNumber = setNumber
        self.weightUsed = weightUsed
        self.reps = reps
        self.notes = notes
        self.source = source
        self.sourceVersion = sourceVersion
        self.updatedAt = updatedAt
        self.completedAt = completedAt
        self.effortScale = effortScale
        self.effortValue = effortValue
        self.setType = setType
        self.hasKnownSetType = true
        self.durationSeconds = durationSeconds
        self.workoutDurationSeconds = workoutDurationSeconds
        self.progressionTarget = progressionTarget
    }

    var isCardio: Bool {
        exerciseCode.caseInsensitiveCompare("CARDIO") == .orderedSame
    }

    var isWarmUp: Bool {
        !isCardio && resolvedSetType == .warmUp
    }

    var isSessionWarmUpExercise: Bool {
        isWarmUp && exerciseCode == WorkoutWarmUpExercise.exerciseCode && warmUpOrdinal != nil
    }

    var warmUpOrdinal: Int? {
        WorkoutSetNumber.warmUpOrdinal(from: setNumber)
    }

    var cardioDetails: (calories: String, notes: String) {
        CardioLogCodec.parseNotes(notes)
    }

    var volume: Double {
        guard !isCardio, resolvedSetType.countsTowardWorkingMetrics, WorkoutAssistance.kind(exerciseName) == nil else { return 0 }
        return weightUsed * (reps ?? 0)
    }

    var effortLabel: String? {
        guard let effortScale, let effortValue else { return nil }
        return "\(effortScale.title) \(effortScale.formatted(effortValue))"
    }

    var resolvedSetType: WorkoutSetType {
        setType ?? (setNumber >= WorkoutSetNumber.warmUpBase ? .warmUp : .working)
    }

    var countsTowardWorkingMetrics: Bool {
        !isCardio && resolvedSetType.countsTowardWorkingMetrics
    }
}

struct WorkoutHistorySession: Identifiable, Equatable {
    let sessionID: UUID?
    let entryDate: String
    let workoutTitle: String
    let records: [WorkoutHistoryRecord]

    var id: String { "\(sessionID?.uuidString.lowercased() ?? "legacy")|\(entryDate)|\(workoutTitle)" }
    var gymName: String? { records.compactMap(\.gymName).first }

    init(entryDate: String, workoutTitle: String, records: [WorkoutHistoryRecord]) {
        self.entryDate = entryDate
        self.workoutTitle = workoutTitle
        self.records = records
        sessionID = records.compactMap(\.sessionID).first
    }

    var exercises: [WorkoutHistoryExercise] {
        exercises(using: ExerciseHistoryIdentity())
    }

    func exercises(using exerciseIdentity: ExerciseHistoryIdentity) -> [WorkoutHistoryExercise] {
        let grouped = Dictionary(grouping: records.filter { !$0.isSessionWarmUpExercise }) { record -> String in
            let nameKey = exerciseIdentity.key(for: record.exerciseName)
            if !nameKey.isEmpty {
                return "name:\(nameKey)"
            }
            return "code:\(ExerciseNameIdentity.key(for: record.exerciseCode))"
        }

        return grouped.compactMap { _, records in
            guard let representative = records.min(by: { left, right in
                let leftOrder = left.exerciseOrder ?? Int.max
                let rightOrder = right.exerciseOrder ?? Int.max
                if leftOrder != rightOrder { return leftOrder < rightOrder }
                return left.setNumber < right.setNumber
            }) else { return nil }

            return WorkoutHistoryExercise(
                code: representative.exerciseCode,
                name: exerciseIdentity.canonicalName(for: representative.exerciseName),
                order: records.compactMap(\.exerciseOrder).min(),
                records: records.sorted { left, right in
                    if left.isWarmUp != right.isWarmUp { return left.isWarmUp }
                    return left.setNumber < right.setNumber
                }
            )
        }
        .sorted { left, right in
            if let leftOrder = left.order, let rightOrder = right.order, leftOrder != rightOrder {
                return leftOrder < rightOrder
            }
            if left.order != nil, right.order == nil { return true }
            if left.order == nil, right.order != nil { return false }
            if left.code.localizedStandardCompare(right.code) == .orderedSame {
                return left.name.localizedCaseInsensitiveCompare(right.name) == .orderedAscending
            }
            return left.code.localizedStandardCompare(right.code) == .orderedAscending
        }
    }

    var totalSets: Int { records.filter { !$0.isWarmUp }.count }
    var sessionWarmUpExercises: [WorkoutHistoryRecord] {
        records.filter(\.isSessionWarmUpExercise).sorted { $0.setNumber < $1.setNumber }
    }
    var workoutDurationSeconds: Double? { records.compactMap(\.workoutDurationSeconds).max() }
    var workoutDurationLabel: String? {
        let minutes = workoutDurationSeconds.map { $0 / 60 }
            ?? (isCardioOnly ? totalCardioMinutes : 0)
        guard minutes.isFinite && minutes > 0 else { return nil }
        let rounded = max(1, minutes.rounded())
        let hours = (rounded / 60).rounded(.down)
        let remaining = rounded.truncatingRemainder(dividingBy: 60)
        if hours == 0 { return "\(remaining.formatted()) min" }
        return remaining == 0 ? "\(hours.formatted()) hr" : "\(hours.formatted()) hr \(remaining.formatted()) min"
    }
    var strengthSetCount: Int { records.filter(\.countsTowardWorkingMetrics).count }
    var totalReps: Double { records.filter(\.countsTowardWorkingMetrics).reduce(0) { $0 + ($1.reps ?? 0) } }
    var totalVolume: Double { records.reduce(0) { $0 + $1.volume } }
    var totalTimedSeconds: Double {
        records
            .filter { !$0.isCardio && $0.resolvedSetType == .timed }
            .reduce(0) { $0 + ($1.durationSeconds ?? 0) }
    }
    var cardioRecords: [WorkoutHistoryRecord] { records.filter(\.isCardio) }
    var isCardioOnly: Bool { !records.isEmpty && records.allSatisfy(\.isCardio) }
    var totalCardioMinutes: Double { cardioRecords.reduce(0) { $0 + $1.weightUsed } }
    var totalCardioDistance: Double { cardioRecords.reduce(0) { $0 + ($1.reps ?? 0) } }
    var totalCardioCalories: Double {
        cardioRecords.reduce(0) { result, record in
            result + (Double(record.cardioDetails.calories) ?? 0)
        }
    }
}

struct WorkoutHistoryExercise: Identifiable, Equatable {
    struct Key: Hashable {
        let code: String
        let name: String
    }

    let code: String
    let name: String
    let order: Int?
    let records: [WorkoutHistoryRecord]

    var id: String { "\(code)|\(name)" }
    var gymName: String? { records.compactMap(\.gymName).first }
    var workingRecords: [WorkoutHistoryRecord] { records.filter(\.countsTowardWorkingMetrics) }
    var warmUpRecords: [WorkoutHistoryRecord] { records.filter(\.isWarmUp) }
    var totalVolume: Double { workingRecords.reduce(0) { $0 + $1.volume } }
    var totalTimedSeconds: Double {
        records
            .filter { $0.resolvedSetType == .timed }
            .reduce(0) { $0 + ($1.durationSeconds ?? 0) }
    }
    var isCardio: Bool { code.caseInsensitiveCompare("CARDIO") == .orderedSame }
}

struct WorkoutExerciseCopySource: Equatable {
    let entryDate: String
    let workoutTitle: String
    let gymName: String?
    let records: [WorkoutHistoryRecord]
}

enum WorkoutCopyHistory {
    static func recentExercises(
        for exercise: Exercise,
        before entryDate: String,
        sessions: [WorkoutHistorySession],
        currentGym: String?,
        limit: Int = 3,
        exerciseIdentity: ExerciseHistoryIdentity = ExerciseHistoryIdentity()
    ) -> [WorkoutExerciseCopySource] {
        guard limit > 0 else { return [] }
        let orderedSessions = sessions
            .filter { $0.entryDate < entryDate }
            .sorted { $0.entryDate > $1.entryDate }
        let selectedGymKey = WorkoutGym.cleaned(currentGym).map(gymKey)
        var seenGyms = Set<String>()
        var sources: [WorkoutExerciseCopySource] = []

        for session in orderedSessions {
            for source in sourcesByGym(for: exercise, in: session, exerciseIdentity: exerciseIdentity) {
                let key = gymKey(source.gymName)
                guard selectedGymKey == nil || selectedGymKey == key,
                      seenGyms.insert(key).inserted else { continue }
                sources.append(source)
                if sources.count == limit || selectedGymKey != nil { return sources }
            }
        }
        return sources
    }

    static func previousExercise(
        for exercise: Exercise,
        workoutTitle: String,
        before entryDate: String,
        sessions: [WorkoutHistorySession],
        gymName: String? = nil,
        exerciseIdentity: ExerciseHistoryIdentity = ExerciseHistoryIdentity()
    ) -> WorkoutExerciseCopySource? {
        let eligibleSessions = sessions
            .filter { $0.entryDate < entryDate }
            .sorted {
                if $0.entryDate == $1.entryDate {
                    return $0.workoutTitle.localizedCaseInsensitiveCompare($1.workoutTitle) == .orderedAscending
                }
                return $0.entryDate > $1.entryDate
            }
        let matchingWorkoutSessions = eligibleSessions.filter {
            normalized($0.workoutTitle) == normalized(workoutTitle)
        }

        func preferredSource(in sessions: [WorkoutHistorySession]) -> WorkoutExerciseCopySource? {
            guard let gymName = WorkoutGym.cleaned(gymName) else {
                return firstSource(for: exercise, in: sessions, exerciseIdentity: exerciseIdentity)
            }
            for session in sessions {
                if let source = sourcesByGym(for: exercise, in: session, exerciseIdentity: exerciseIdentity)
                    .first(where: { WorkoutGym.matches($0.gymName, selectedGym: gymName) }) {
                    return source
                }
            }
            return nil
        }
        return preferredSource(in: matchingWorkoutSessions) ?? preferredSource(in: eligibleSessions)
    }

    private static func sourcesByGym(for exercise: Exercise, in session: WorkoutHistorySession,
                                     exerciseIdentity: ExerciseHistoryIdentity) -> [WorkoutExerciseCopySource] {
        guard let source = firstSource(for: exercise, in: [session], exerciseIdentity: exerciseIdentity) else { return [] }
        let knownGyms = WorkoutGym.history(recent: [], sessionGyms: session.records.map(\.gymName))
        let inheritedGym = knownGyms.count == 1 ? knownGyms.first : nil
        func gym(for record: WorkoutHistoryRecord) -> String? {
            WorkoutGym.cleaned(record.gymName) ?? inheritedGym
        }
        let groups = Dictionary(grouping: source.records) { gymKey(gym(for: $0)) }
        var seen = Set<String>()
        return source.records.compactMap { record in
            let name = gym(for: record)
            let key = gymKey(name)
            guard seen.insert(key).inserted, let records = groups[key] else { return nil }
            return WorkoutExerciseCopySource(entryDate: source.entryDate, workoutTitle: source.workoutTitle,
                                             gymName: name, records: records)
        }
    }

    private static func firstSource(
        for exercise: Exercise,
        in sessions: [WorkoutHistorySession],
        exerciseIdentity: ExerciseHistoryIdentity
    ) -> WorkoutExerciseCopySource? {
        let name = exerciseIdentity.key(for: exercise.name)
        guard !name.isEmpty else { return nil }
        for session in sessions {
            let match = session.exercises(using: exerciseIdentity).first {
                exerciseIdentity.key(for: $0.name) == name
            }
            guard let match else { continue }
            return WorkoutExerciseCopySource(
                entryDate: session.entryDate,
                workoutTitle: session.workoutTitle,
                gymName: WorkoutGym.cleaned(match.gymName ?? session.gymName),
                records: match.records.sorted { $0.setNumber < $1.setNumber }
            )
        }
        return nil
    }

    private static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func gymKey(_ name: String?) -> String {
        WorkoutGym.cleaned(name)?
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) ?? ""
    }
}

struct WorkoutDraftCopyResult: Equatable {
    let drafts: [WorkoutSetDraft]
    let copiedDraftIDs: Set<UUID>
}

enum WorkoutDraftCopy {
    static func lastWorkout(
        _ source: WorkoutExerciseCopySource,
        to exercise: Exercise,
        in drafts: [WorkoutSetDraft]
    ) -> WorkoutDraftCopyResult {
        var updated = drafts
        var copiedIDs: Set<UUID> = []

        for record in source.records {
            if let index = updated.firstIndex(where: {
                matches($0, exercise) && $0.setNumber == record.setNumber
            }) {
                copy(record, into: &updated[index])
                copiedIDs.insert(updated[index].id)
            } else {
                var draft = WorkoutSetDraft(
                    exercise: exercise,
                    setNumber: record.setNumber,
                    isCompleted: false
                )
                copy(record, into: &draft)
                updated.append(draft)
                copiedIDs.insert(draft.id)
            }
        }
        return WorkoutDraftCopyResult(drafts: updated, copiedDraftIDs: copiedIDs)
    }

    static func previousSet(
        _ draftID: UUID,
        for exercise: Exercise,
        in drafts: [WorkoutSetDraft]
    ) -> WorkoutDraftCopyResult {
        let exerciseDrafts = drafts
            .filter { matches($0, exercise) }
            .sorted { $0.setNumber < $1.setNumber }
        guard let offset = exerciseDrafts.firstIndex(where: { $0.id == draftID }),
              offset > 0,
              let targetIndex = drafts.firstIndex(where: { $0.id == draftID }) else {
            return WorkoutDraftCopyResult(drafts: drafts, copiedDraftIDs: [])
        }
        let source = exerciseDrafts[offset - 1]
        guard source.containsEntry else {
            return WorkoutDraftCopyResult(drafts: drafts, copiedDraftIDs: [])
        }

        var updated = drafts
        updated[targetIndex].weight = source.weight
        updated[targetIndex].reps = source.reps
        updated[targetIndex].duration = source.duration
        updated[targetIndex].notes = source.notes
        updated[targetIndex].effortScale = source.effortScale
        updated[targetIndex].effort = source.effort
        updated[targetIndex].setType = source.setType
        updated[targetIndex].isCompleted = false
        return WorkoutDraftCopyResult(drafts: updated, copiedDraftIDs: [draftID])
    }

    private static func copy(_ record: WorkoutHistoryRecord, into draft: inout WorkoutSetDraft) {
        draft.weight = numberString(record.weightUsed)
        draft.reps = record.reps.map(numberString) ?? ""
        draft.duration = record.durationSeconds.map(numberString) ?? ""
        draft.notes = record.notes ?? ""
        draft.effortScale = record.effortScale
        draft.effort = record.effortValue.map(numberString) ?? ""
        draft.setType = record.resolvedSetType
        draft.isCompleted = false
    }

    private static func matches(_ draft: WorkoutSetDraft, _ exercise: Exercise) -> Bool {
        draft.exerciseCode == exercise.code && draft.exerciseName == exercise.name
    }

    private static func numberString(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%g", value)
    }
}

struct PreviousWorkoutResult: Equatable {
    let entryDate: String
    let workoutTitle: String
    let exerciseName: String
    let setNumber: Int
    let firstValue: Double
    let secondValue: Double?
    let calories: Double?
    let effortScale: WorkoutEffortScale?
    let effortValue: Double?

    init(record: WorkoutHistoryRecord) {
        entryDate = record.entryDate
        workoutTitle = record.workoutTitle
        exerciseName = record.exerciseName
        setNumber = record.setNumber
        firstValue = record.weightUsed
        secondValue = record.reps
        calories = Double(record.cardioDetails.calories)
        effortScale = record.effortScale
        effortValue = record.effortValue
    }

    var effortLabel: String? {
        guard let effortScale, let effortValue else { return nil }
        return "\(effortScale.title) \(effortScale.formatted(effortValue))"
    }
}

enum PreviousWorkoutResults {
    static func sets(
        for exercise: Exercise,
        before entryDate: String,
        in sessions: [WorkoutHistorySession],
        gymName: String? = nil,
        exerciseIdentity: ExerciseHistoryIdentity = ExerciseHistoryIdentity()
    ) -> [Int: PreviousWorkoutResult] {
        let exerciseKey = exerciseIdentity.key(for: exercise.name)
        let exerciseCode = normalized(exercise.code)
        func matches(_ record: WorkoutHistoryRecord) -> Bool {
            if !exerciseKey.isEmpty { return exerciseIdentity.key(for: record.exerciseName) == exerciseKey }
            return !exerciseCode.isEmpty && normalized(record.exerciseCode) == exerciseCode
        }
        let matchingSessions = sessions.lazy.filter { session in
            session.entryDate < entryDate
                && session.records.contains {
                    matches($0)
                        && WorkoutGym.matches($0.gymName, selectedGym: gymName)
                }
        }
        guard let previousSession = matchingSessions.max(by: olderFirst) else {
            return [:]
        }

        return Dictionary(
            previousSession.records
                .filter {
                    matches($0)
                        && WorkoutGym.matches($0.gymName, selectedGym: gymName)
                }
                .map { ($0.setNumber, PreviousWorkoutResult(record: $0)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    static func cardio(
        named cardioType: String,
        before entryDate: String,
        in sessions: [WorkoutHistorySession]
    ) -> PreviousWorkoutResult? {
        let normalizedType = normalized(cardioType)
        let acceptsAnyCardio = normalizedType.isEmpty || normalizedType == "cardio"

        let matchingSessions = sessions.lazy.filter { session in
            session.entryDate < entryDate
                && session.records.contains { record in
                    record.isCardio && (acceptsAnyCardio || normalized(record.exerciseName) == normalizedType)
                }
        }
        guard let previousSession = matchingSessions.max(by: olderFirst),
              let record = previousSession.records.first(where: { record in
                  record.isCardio && (acceptsAnyCardio || normalized(record.exerciseName) == normalizedType)
              }) else {
            return nil
        }
        return PreviousWorkoutResult(record: record)
    }

    private static func normalized(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private static func olderFirst(_ left: WorkoutHistorySession, _ right: WorkoutHistorySession) -> Bool {
        if left.entryDate == right.entryDate {
            return left.workoutTitle.localizedCaseInsensitiveCompare(right.workoutTitle) == .orderedDescending
        }
        return left.entryDate < right.entryDate
    }
}

struct WorkoutLogKey: Hashable {
    let exerciseCode: String
    let setNumber: Int
}

struct WorkoutLogPayload: Encodable {
    let sessionID: UUID
    let setID: UUID
    let workoutTemplateID: UUID?
    let clientEmail: String
    let entryDate: String
    let workoutTitle: String
    let exerciseCode: String
    let exerciseName: String
    let exerciseOrder: Int
    let setNumber: Int
    let weightUsed: Double
    let reps: Double?
    let notes: String?
    let source: String
    let sourceVersion: Int
    let clientUpdatedAt: String
    let completedAt: String?
    let effortScale: WorkoutEffortScale?
    let effortValue: Double?
    let setType: WorkoutSetType
    let durationSeconds: Double?
    var workoutDurationSeconds: Int? = nil
    var progressionTarget: WorkoutProgressionConfig? = nil
    var gymName: String? = nil

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case setID = "set_id"
        case workoutTemplateID = "workout_template_id"
        case clientEmail = "client_email"
        case entryDate = "entry_date"
        case workoutTitle = "workout_title"
        case exerciseCode = "exercise_code"
        case exerciseName = "exercise_name"
        case exerciseOrder = "exercise_order"
        case setNumber = "set_number"
        case weightUsed = "weight_used"
        case reps
        case notes
        case source
        case sourceVersion = "source_version"
        case clientUpdatedAt = "client_updated_at"
        case completedAt = "completed_at"
        case effortScale = "effort_scale"
        case effortValue = "effort_value"
        case setType = "set_type"
        case durationSeconds = "duration_seconds"
        case workoutDurationSeconds = "workout_duration_seconds"
        case progressionTarget = "progression_target"
        case gymName = "gym_name"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(sessionID, forKey: .sessionID)
        try container.encode(setID, forKey: .setID)
        try container.encodeIfPresent(workoutTemplateID, forKey: .workoutTemplateID)
        try container.encode(clientEmail, forKey: .clientEmail)
        try container.encode(entryDate, forKey: .entryDate)
        try container.encode(workoutTitle, forKey: .workoutTitle)
        try container.encode(exerciseCode, forKey: .exerciseCode)
        try container.encode(exerciseName, forKey: .exerciseName)
        try container.encode(exerciseOrder, forKey: .exerciseOrder)
        try container.encode(setNumber, forKey: .setNumber)
        try container.encode(weightUsed, forKey: .weightUsed)
        try container.encodeIfPresent(reps, forKey: .reps)
        try container.encodeIfPresent(notes, forKey: .notes)
        try container.encode(source, forKey: .source)
        try container.encode(sourceVersion, forKey: .sourceVersion)
        try container.encode(clientUpdatedAt, forKey: .clientUpdatedAt)
        try container.encodeIfPresent(completedAt, forKey: .completedAt)
        try container.encode(setType, forKey: .setType)
        try container.encodeIfPresent(durationSeconds, forKey: .durationSeconds)
        try container.encodeIfPresent(workoutDurationSeconds, forKey: .workoutDurationSeconds)
        try container.encodeIfPresent(progressionTarget, forKey: .progressionTarget)
        try container.encodeIfPresent(WorkoutGym.cleaned(gymName), forKey: .gymName)

        if let effortScale, let effortValue {
            try container.encode(effortScale, forKey: .effortScale)
            try container.encode(effortValue, forKey: .effortValue)
        } else {
            // Explicit nulls clear a previously saved optional effort rating.
            try container.encodeNil(forKey: .effortScale)
            try container.encodeNil(forKey: .effortValue)
        }
    }
}

struct LegacyWorkoutLogPayload: Encodable {
    let clientEmail: String
    let entryDate: String
    let workoutTitle: String
    let exerciseCode: String
    let exerciseName: String
    let setNumber: Int
    let weightUsed: Double
    let reps: Double?
    let notes: String?

    init(_ payload: WorkoutLogPayload) {
        clientEmail = payload.clientEmail
        entryDate = payload.entryDate
        workoutTitle = payload.workoutTitle
        exerciseCode = payload.exerciseCode
        exerciseName = payload.exerciseName
        setNumber = payload.setNumber
        weightUsed = payload.weightUsed
        reps = payload.reps
        notes = payload.notes
    }

    enum CodingKeys: String, CodingKey {
        case clientEmail = "client_email"
        case entryDate = "entry_date"
        case workoutTitle = "workout_title"
        case exerciseCode = "exercise_code"
        case exerciseName = "exercise_name"
        case setNumber = "set_number"
        case weightUsed = "weight_used"
        case reps
        case notes
    }
}

enum WorkoutSetNumber {
    // Existing storage identifies a set by exercise + integer set number. A
    // high reserved range adds a backward-compatible type without live DDL or
    // collisions with the logger's supported 1...12 working-set range.
    static let warmUpBase = 1_000

    static func warmUp(_ ordinal: Int) -> Int {
        warmUpBase + max(ordinal, 1)
    }

    static func warmUpOrdinal(from setNumber: Int) -> Int? {
        guard setNumber >= warmUpBase else { return nil }
        return setNumber - warmUpBase
    }
}

struct WorkoutSetDraft: Identifiable, Equatable {
    let id: UUID
    let exerciseCode: String
    var exerciseName: String
    var setNumber: Int
    var weight: String
    var reps: String
    var duration: String
    var notes: String
    var effortScale: WorkoutEffortScale?
    var effort: String
    var isCompleted: Bool
    var setType: WorkoutSetType
    var progressionTarget: WorkoutProgressionConfig?

    init(
        id: UUID = UUID(),
        exercise: Exercise,
        setNumber: Int,
        weight: String = "",
        reps: String = "",
        duration: String = "",
        notes: String = "",
        effortScale: WorkoutEffortScale? = nil,
        effort: String = "",
        isCompleted: Bool = false,
        setType: WorkoutSetType = .working,
        progressionTarget: WorkoutProgressionConfig? = nil
    ) {
        self.progressionTarget = progressionTarget
        self.id = id
        exerciseCode = exercise.code
        exerciseName = exercise.name
        self.setNumber = setNumber
        self.weight = weight
        self.reps = reps
        self.duration = duration
        self.notes = notes
        self.effortScale = effortScale
        self.effort = effort
        self.isCompleted = isCompleted
        self.setType = setNumber >= WorkoutSetNumber.warmUpBase ? .warmUp : setType
    }

    var containsEntry: Bool {
        !weight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !reps.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !duration.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !effort.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var effortValidationMessage: String? {
        let trimmed = effort.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let effortScale else { return "Choose RPE or RIR for this effort rating." }
        return effortScale.validationMessage(for: trimmed)
    }

    var validatedEffortValue: Double? {
        guard effortValidationMessage == nil else { return nil }
        return Double(effort.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var isWarmUp: Bool {
        setType == .warmUp
    }

    var supportsRepsInReserve: Bool {
        !isWarmUp && setType != .timed && exerciseCode != "CARDIO"
    }

    var canEditRepsInReserve: Bool {
        supportsRepsInReserve && !isCompleted && effortScale != .rpe
    }

    mutating func setRepsInReserve(_ value: String) {
        guard canEditRepsInReserve else { return }
        effort = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        effortScale = effort.isEmpty ? nil : .rir
    }

    var warmUpOrdinal: Int? {
        WorkoutSetNumber.warmUpOrdinal(from: setNumber)
    }


    var logKey: WorkoutLogKey {
        WorkoutLogKey(exerciseCode: exerciseCode, setNumber: setNumber)
    }

    var weightValue: Double {
        Double(weight) ?? 0
    }

    var repsValue: Double {
        Double(reps) ?? 0
    }

    var durationValue: Double {
        Double(duration) ?? 0
    }

    var volume: Double {
        guard setType.countsTowardWorkingMetrics, WorkoutAssistance.kind(exerciseName) == nil else { return 0 }
        return weightValue * repsValue
    }
}

extension ClientProgram {
    static let preview = ClientProgram(
        id: UUID(),
        clientEmail: "alex@example.com",
        clientName: "Alex Morgan",
        initials: "AM",
        programTitle: "Strength Foundations",
        programSummary: "Build consistent strength with three focused sessions each week.",
        sessionCountUsed: 4,
        sessionCountTotal: 12,
        fitnessGoal: "Build strength and move better",
        focusTarget: "Three quality sessions each week",
        coachNoteTitle: "This week",
        coachNoteBody: "Keep two reps in reserve and prioritize clean movement.",
        nutritionPlan: NutritionPlan(
            calories: "2,725 cal",
            protein: "155g",
            carbs: "360g",
            fat: "75g",
            guide: "Starting target for building muscle and leaning out. Review with Benjamin and adjust based on energy, hunger, performance, and progress.",
            source: "client_calculator",
            goal: "recomposition",
            sex: "male",
            age: "42",
            height: "5'6\"",
            currentWeight: "154",
            workoutsPerWeek: "5",
            dailyMovement: "active_job",
            trainingIntensity: "moderate",
            activityFactor: "1.80",
            maintenanceCalories: "2775",
            updatedAt: "2026-08-21T15:00:00Z"
        ),
        workouts: [
            Workout(
                title: "Lower Body Strength",
                focus: "Quads + glutes",
                format: "superset",
                exercises: [
                    Exercise(code: "A1", name: "Goblet Squat", prescription: "3 × 10", rest: "60 sec"),
                    Exercise(code: "A2", name: "Romanian Deadlift", prescription: "3 × 8", rest: "60 sec")
                ]
            ),
            Workout(
                title: "Upper Body Strength",
                focus: "Back + shoulders",
                exercises: [
                    Exercise(code: "A1", name: "One-arm Row", prescription: "3 × 10 each", rest: "60 sec")
                ]
            )
        ],
        updatedAt: "2026-08-21T15:00:00Z",
        syncSource: "web_app",
        sourceVersion: 1
    )
}
