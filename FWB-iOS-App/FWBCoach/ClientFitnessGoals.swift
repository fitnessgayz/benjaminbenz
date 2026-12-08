import Foundation
import Supabase
import SwiftUI

struct ClientFitnessGoals: Equatable, Decodable {
    enum Goal: String, CaseIterable {
        case strength, muscle, endurance, general

        func repRange(experience: Experience) -> ClosedRange<Int> {
            switch (self, experience) {
            case (.strength, .regular): 5...8
            case (.endurance, _): 12...18
            default: 8...12
            }
        }

        var programGoal: WorkoutProgramGoal {
            switch self {
            case .strength: .strength
            case .muscle: .muscle
            case .endurance: .endurance
            case .general: .fitness
            }
        }

        var title: String {
            switch self {
            case .strength: "Build strength"
            case .muscle: "Build muscle"
            case .endurance: "Improve muscular endurance"
            case .general: "General fitness"
            }
        }
    }

    enum Experience: String, CaseIterable {
        case new, regular

        var title: String {
            switch self {
            case .new: "New or returning to lifting"
            case .regular: "I lift regularly"
            }
        }
    }

    let goal: String?
    let experience: String?
    let firstLoginRequired: Bool
    var trainingLocation: String? = nil
    var trainingZIP: String? = nil
    var heightInches: Int? = nil

    enum CodingKeys: String, CodingKey {
        case goal, experience
        case firstLoginRequired = "first_login_required"
        case trainingLocation = "training_location"
        case trainingZIP = "training_zip"
        case heightInches = "height_inches"
    }

    var programGoal: WorkoutProgramGoal? { goal.flatMap(Goal.init(rawValue:))?.programGoal }

    var programExperience: WorkoutProgramExperience? {
        experience.flatMap(Experience.init(rawValue:)).map { $0 == .new ? .beginner : .regular }
    }

    var generatorPreferences: WorkoutGenerationPreferences {
        WorkoutGenerationPreferences(intensity: programExperience?.intensity ?? .moderate, trainingGoal: programGoal)
    }

    func progression(for exercise: Exercise, sets: Int) -> WorkoutProgressionConfig? {
        guard exercise.code != "CARDIO", WorkoutProgression.supportsExercise(exercise.name),
              let goal = goal.flatMap(Goal.init(rawValue:)),
              let experience = experience.flatMap(Experience.init(rawValue:)) else { return nil }
        let range = goal.repRange(experience: experience)
        return WorkoutProgression.normalizedConfig(.init(
            enabled: true, exerciseKey: WorkoutProgression.exerciseKey(exercise.name),
            repMin: range.lowerBound, repMax: range.upperBound, plannedSets: sets,
            targetRIR: experience == .new ? 3 : 2, increment: 2.5, unit: "lb"
        ))
    }
}

@MainActor
final class ClientFitnessGoalsStore: ObservableObject {
    @Published private(set) var goals: ClientFitnessGoals?
    @Published private(set) var hasLoaded = false
    @Published private(set) var measurementRevision = 0
    private let account: SignedInAccount
    private var revision = 0

    init(account: SignedInAccount) { self.account = account }

    private var accountID: UUID { account.id }
    var clientEmail: String { account.email }

    var needsFirstLogin: Bool {
        hasLoaded && goals?.goal == nil && (goals?.firstLoginRequired ?? true)
    }

    func load() async {
        let client = AppConfiguration.supabase
        guard client.auth.currentSession?.user.id == accountID else { return }
        let requestRevision = revision
        do {
            let rows: [ClientFitnessGoals] = try await client.from("client_fitness_goals")
                .select("goal,experience,first_login_required,training_location,training_zip,height_inches")
                .eq("user_id", value: accountID)
                .limit(1).execute().value
            guard requestRevision == revision, client.auth.currentSession?.user.id == accountID,
                  !Task.isCancelled else { return }
            goals = rows.first
            hasLoaded = true
        } catch {
            // Existing builds and offline sessions can still open the dashboard.
        }
    }

    func save(
        goal: ClientFitnessGoals.Goal, experience: ClientFitnessGoals.Experience,
        trainingLocation: String, trainingZIP: String, height: Int?, weight: Double?, bodyFatPercent: Double?
    ) async throws {
        struct Parameters: Encodable {
            let p_goal: String
            let p_experience: String
            let p_training_location: String
            let p_training_zip: String
            let p_height_inches: Int?
            let p_weight_lb: Double?
            let p_body_fat_percent: Double?
            let p_measurement_date: String
        }
        let client = AppConfiguration.supabase
        guard client.auth.currentSession?.user.id == accountID else { throw CancellationError() }
        let saved: ClientFitnessGoals = try await client.rpc("gruntr_save_profile_setup", params: Parameters(
            p_goal: goal.rawValue, p_experience: experience.rawValue,
            p_training_location: trainingLocation, p_training_zip: trainingZIP, p_height_inches: height,
            p_weight_lb: weight, p_body_fat_percent: bodyFatPercent,
            p_measurement_date: ClientStatsStore.apiDateFormatter.string(from: Date())
        )).execute().value
        guard client.auth.currentSession?.user.id == accountID else { throw CancellationError() }
        revision += 1
        goals = saved
        hasLoaded = true
        if weight != nil || bodyFatPercent != nil { measurementRevision += 1 }
    }
}

private struct ClientFitnessGoalsStoreKey: EnvironmentKey {
    static let defaultValue: ClientFitnessGoalsStore? = nil
}

private struct ClientFitnessGoalsPreferenceKey: EnvironmentKey {
    static let defaultValue: ClientFitnessGoals? = nil
}

private struct ClientFitnessGoalsMeasurementRevisionKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    var clientFitnessGoalsStore: ClientFitnessGoalsStore? {
        get { self[ClientFitnessGoalsStoreKey.self] }
        set { self[ClientFitnessGoalsStoreKey.self] = newValue }
    }

    var clientFitnessGoalsPreference: ClientFitnessGoals? {
        get { self[ClientFitnessGoalsPreferenceKey.self] }
        set { self[ClientFitnessGoalsPreferenceKey.self] = newValue }
    }

    var clientFitnessGoalsMeasurementRevision: Int {
        get { self[ClientFitnessGoalsMeasurementRevisionKey.self] }
        set { self[ClientFitnessGoalsMeasurementRevisionKey.self] = newValue }
    }
}

struct ClientFitnessGoalsDestination: View {
    @Environment(\.clientFitnessGoalsStore) private var store

    var body: some View {
        if let store {
            ClientFitnessGoalsFlow(store: store)
        } else {
            ContentUnavailableView("Fitness goals unavailable", systemImage: "target")
        }
    }
}

struct ClientFitnessGoalsFlow: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: ClientFitnessGoalsStore
    @State private var showsProgramChoice = false
    @State private var showsProgramBuilder = false

    var body: some View {
        Group {
            if showsProgramChoice {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Fitness goals saved")
                            .font(FWBFont.title2.weight(.bold))
                            .accessibilityAddTraits(.isHeader)
                        Text("Build a weekly workout program around your goals and lifting experience with GRUNTR Trainer.")
                            .foregroundStyle(Color.fwbMuted)
                        Button("Create my program") { showsProgramBuilder = true }
                            .buttonStyle(FWBPrimaryButtonStyle())
                            .accessibilityIdentifier("fitnessGoals.createProgram")
                        Button("Build it later") { dismiss() }
                            .buttonStyle(FWBSecondaryButtonStyle())
                            .accessibilityIdentifier("fitnessGoals.buildLater")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(FWBLayout.pagePadding)
                }
                .background(Color.fwbBackground.ignoresSafeArea())
                .fwbInlinePageTitle(Text("Fitness Goals"))
            } else {
                ClientFitnessGoalsForm(store: store) { showsProgramChoice = true }
            }
        }
        .navigationDestination(isPresented: $showsProgramBuilder) {
            WorkoutProgramGeneratorView(clientEmail: store.clientEmail, initialFitnessGoals: store.goals) { _ in
                dismiss()
            }
        }
    }
}

private struct ClientFitnessGoalsForm: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: ClientFitnessGoalsStore
    var onFirstSave: () -> Void
    @State private var goal: ClientFitnessGoals.Goal?
    @State private var experience: ClientFitnessGoals.Experience?
    @State private var trainingLocation = ""
    @State private var trainingZIP = ""
    @State private var height = ""
    @State private var weightText = ""
    @State private var bodyFatText = ""
    @State private var isSaving = false
    @State private var saveFailed = false
    @State private var loadedFields = false

    private var isSetup: Bool { store.needsFirstLogin }
    private var location: String { trainingLocation.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var zip: String { trainingZIP.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var weight: Double? { try? FloatingPointFormatStyle<Double>.number.parseStrategy.parse(weightText) }
    private var bodyFatPercent: Double? { try? FloatingPointFormatStyle<Double>.number.parseStrategy.parse(bodyFatText) }
    private var validProfile: Bool {
        location.unicodeScalars.count <= 100
            && (zip.isEmpty || (zip.utf8.count == 5 && zip != "00000" && zip.utf8.allSatisfy { (48...57).contains($0) }))
            && (height.isEmpty || Int(height).map { (36...96).contains($0) } == true)
            && (weightText.isEmpty || weight.map { (40...900).contains($0) } == true)
            && (bodyFatText.isEmpty || bodyFatPercent.map { (0...100).contains($0) } == true)
    }

    var body: some View {
        Form {
            Section {
                Text("Use your goal and workout history to get rep and weight suggestions.")
                    .foregroundStyle(Color.fwbMuted)
                Picker("Primary goal", selection: $goal) {
                    Text("Choose a goal").tag(Optional<ClientFitnessGoals.Goal>.none)
                    ForEach(ClientFitnessGoals.Goal.allCases, id: \.self) {
                        Text($0.title).tag(Optional($0))
                    }
                }
                Text("Your accepted Squad members can see your primary goal.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                Picker("Lifting experience", selection: $experience) {
                    Text("Choose your experience").tag(Optional<ClientFitnessGoals.Experience>.none)
                    ForEach(ClientFitnessGoals.Experience.allCases, id: \.self) {
                        Text($0.title).tag(Optional($0))
                    }
                }
            }
            .disabled(isSaving)
            Section {
                TextField("City and state", text: $trainingLocation)
                    .textContentType(.addressCityAndState)
                TextField("Training ZIP", text: $trainingZIP)
                    .textContentType(.postalCode)
                    .keyboardType(.numberPad)
            } header: {
                Text("Training Location")
            } footer: {
                Text("Optional. You can choose to use your training ZIP in Spotter.")
            }
            .disabled(isSaving)
            Section {
                TextField("Height in inches", text: $height)
                    .keyboardType(.numberPad)
                TextField("Weight (lb)", text: $weightText)
                    .keyboardType(.decimalPad)
                TextField("Body Fat (%)", text: $bodyFatText)
                    .keyboardType(.decimalPad)
            } header: {
                Text("Measurements")
            } footer: {
                Text("Optional. Answers appear in Stats & Measurements. Weight and body fat are logged for today.")
            }
            .disabled(isSaving)
            Section {
                if !validProfile {
                    Text("Use a five-digit ZIP, a height from 36 to 96 inches, a weight from 40 to 900 lb, and a body fat percentage from 0 to 100.")
                        .foregroundStyle(Color.fwbRed)
                }
                Button(isSaving ? "Saving…" : "Save Profile") {
                    guard let goal, let experience, validProfile else { return }
                    let firstSave = store.goals?.goal == nil
                    isSaving = true
                    saveFailed = false
                    Task {
                        defer { isSaving = false }
                        do {
                            try await store.save(
                                goal: goal, experience: experience, trainingLocation: location,
                                trainingZIP: zip, height: Int(height), weight: weight, bodyFatPercent: bodyFatPercent
                            )
                            if firstSave { onFirstSave() } else { dismiss() }
                        } catch {
                            saveFailed = true
                        }
                    }
                }
                .disabled(goal == nil || experience == nil || !validProfile || !loadedFields || isSaving)
                if saveFailed {
                    Text("Couldn’t save your profile. Try again.").foregroundStyle(Color.fwbRed)
                }
            }
        }
        .fwbInlinePageTitle(Text(isSetup ? "Set Up Your GRUNTR Profile" : "Training Profile"))
        .interactiveDismissDisabled(store.needsFirstLogin || isSaving)
        .task {
            if !store.hasLoaded { await store.load() }
            guard !loadedFields else { return }
            loadedFields = true
            goal = store.goals?.goal.flatMap(ClientFitnessGoals.Goal.init(rawValue:))
            experience = store.goals?.experience.flatMap(ClientFitnessGoals.Experience.init(rawValue:))
            trainingLocation = store.goals?.trainingLocation ?? ""
            trainingZIP = store.goals?.trainingZIP ?? ""
            height = store.goals?.heightInches.map { String($0) } ?? ""
        }
    }
}
