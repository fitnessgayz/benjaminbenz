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

    enum CodingKeys: String, CodingKey {
        case goal, experience
        case firstLoginRequired = "first_login_required"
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
                .select("goal,experience,first_login_required").eq("user_id", value: accountID)
                .limit(1).execute().value
            guard requestRevision == revision, client.auth.currentSession?.user.id == accountID,
                  !Task.isCancelled else { return }
            goals = rows.first
            hasLoaded = true
        } catch {
            // Existing builds and offline sessions can still open the dashboard.
        }
    }

    func save(goal: ClientFitnessGoals.Goal, experience: ClientFitnessGoals.Experience) async throws {
        let client = AppConfiguration.supabase
        guard client.auth.currentSession?.user.id == accountID else { throw CancellationError() }
        let values = ["goal": goal.rawValue, "experience": experience.rawValue]
        struct SavedRow: Decodable { let goal: String }
        let update = { () async throws -> [SavedRow] in
            try await client.from("client_fitness_goals").update(values)
                .eq("user_id", value: self.accountID).select("goal").execute().value
        }
        let updated = try await update()
        guard client.auth.currentSession?.user.id == accountID else { throw CancellationError() }
        if updated.isEmpty {
            do {
                try await client.from("client_fitness_goals").insert(values).execute()
            } catch let error as PostgrestError where error.code == "23505" {
                guard client.auth.currentSession?.user.id == accountID else { throw CancellationError() }
                _ = try await update()
            }
        }
        guard client.auth.currentSession?.user.id == accountID else { throw CancellationError() }
        revision += 1
        goals = ClientFitnessGoals(goal: goal.rawValue, experience: experience.rawValue, firstLoginRequired: false)
        hasLoaded = true
    }
}

private struct ClientFitnessGoalsStoreKey: EnvironmentKey {
    static let defaultValue: ClientFitnessGoalsStore? = nil
}

private struct ClientFitnessGoalsPreferenceKey: EnvironmentKey {
    static let defaultValue: ClientFitnessGoals? = nil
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
                .fwbInlinePageTitle(Text("Fitness goals"))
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
    @State private var isSaving = false
    @State private var saveFailed = false
    @State private var loadedFields = false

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
                Button(isSaving ? "Saving…" : "Save fitness goals") {
                    guard let goal, let experience else { return }
                    let firstSave = store.goals?.goal == nil
                    isSaving = true
                    saveFailed = false
                    Task {
                        defer { isSaving = false }
                        do {
                            try await store.save(goal: goal, experience: experience)
                            if firstSave { onFirstSave() } else { dismiss() }
                        } catch {
                            saveFailed = true
                        }
                    }
                }
                .disabled(goal == nil || experience == nil || isSaving)
                if saveFailed {
                    Text("Couldn’t save your fitness goals. Try again.").foregroundStyle(Color.fwbRed)
                }
            }
        }
        .fwbInlinePageTitle(Text("Fitness goals"))
        .interactiveDismissDisabled(store.needsFirstLogin || isSaving)
        .task {
            if !store.hasLoaded { await store.load() }
            guard !loadedFields else { return }
            loadedFields = true
            goal = store.goals?.goal.flatMap(ClientFitnessGoals.Goal.init(rawValue:))
            experience = store.goals?.experience.flatMap(ClientFitnessGoals.Experience.init(rawValue:))
        }
    }
}
