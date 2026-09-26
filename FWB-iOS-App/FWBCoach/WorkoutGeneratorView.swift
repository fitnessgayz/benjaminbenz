import SwiftUI

/// Generates and previews a session without changing any workout or log.
struct WorkoutGeneratorView: View {
    let clientEmail: String
    let suggestedExercises: [Exercise]

    @StateObject private var libraryStore = ExerciseLibraryStore()
    @StateObject private var historyStore = WorkoutHistoryStore()
    @State private var preferences = WorkoutGenerationPreferences()
    @State private var plan: GeneratedWorkoutPlan?
    @State private var generationError: String?
    @State private var didLoad = false
    @State private var isReloading = false
    @State private var savedLaunches: [GeneratedWorkoutLaunch] = []
    @State private var savedLaunchError: String?
    @State private var savedLaunchesExpanded = false
    @State private var selectedLaunch: GeneratedWorkoutLaunch?
    @State private var preparedLaunch: GeneratedWorkoutLaunch?
    @State private var launchError: String?
    @State private var generationVersion = 0

    #if DEBUG
    private var previewLibrary: [ApprovedExercise]?
    private var previewHistory: [WorkoutHistorySession] = []
    #endif

    init(clientEmail: String, suggestedExercises: [Exercise] = [], initialPreferences: WorkoutGenerationPreferences = .init()) {
        self.clientEmail = clientEmail
        self.suggestedExercises = suggestedExercises
        _preferences = State(initialValue: initialPreferences)
    }

    #if DEBUG
    init(previewLibrary: [ApprovedExercise], previewHistory: [WorkoutHistorySession] = [], initialPreferences: WorkoutGenerationPreferences = .init(), clientEmail: String = "workout-generator-preview@example.com") {
        self.clientEmail = clientEmail
        suggestedExercises = []
        self.previewLibrary = previewLibrary
        self.previewHistory = previewHistory
        _preferences = State(initialValue: initialPreferences)
    }
    #endif

    private var library: [ApprovedExercise] {
        #if DEBUG
        if let previewLibrary { return previewLibrary }
        #endif
        return libraryStore.exercises
    }

    private var history: [WorkoutHistoryRecord] {
        #if DEBUG
        if previewLibrary != nil { return previewHistory.flatMap(\.records) }
        #endif
        return historyStore.sessions.flatMap(\.records)
    }

    private var isPreview: Bool {
        #if DEBUG
        return previewLibrary != nil
        #else
        return false
        #endif
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    introduction
                    savedWorkouts

                    if !didLoad || isReloading {
                        loadingCard
                    } else if library.isEmpty {
                        unavailableCard
                    } else {
                        preferencesCard
                        equipmentCard
                        historyStatus

                        if let generationError {
                            Label(generationError, systemImage: "exclamationmark.circle")
                                .font(FWBFont.subheadline)
                                .foregroundStyle(Color.fwbRed)
                                .accessibilityIdentifier("workout.generator.error")
                        }

                        Button {
                            generate()
                        } label: {
                            Label(plan == nil ? "Generate workout" : "Generate another workout", systemImage: "sparkles")
                        }
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .accessibilityIdentifier("workout.generator.generate")

                        if let plan {
                            preview(plan)
                                .id("workout.generator.preview")
                        }
                    }
                }
                .padding(FWBLayout.pagePadding)
            }
            .onChange(of: generationVersion) { _ in
                withAnimation {
                    scrollProxy.scrollTo("workout.generator.preview", anchor: .top)
                }
            }
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .foregroundStyle(Color.fwbWarmWhite)
        .navigationTitle("Generate workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .safeAreaInset(edge: .bottom) {
            if plan != nil {
                VStack(spacing: 0) {
                    FWBRule()
                    VStack(spacing: 10) {
                        if let launchError {
                            Text(launchError)
                                .font(FWBFont.footnote)
                                .foregroundStyle(Color.fwbRed)
                                .accessibilityIdentifier("workout.generator.saveError")
                        }
                        Button("Use this workout", action: useWorkout)
                            .buttonStyle(FWBPrimaryButtonStyle())
                            .disabled(selectedLaunch != nil)
                            .accessibilityIdentifier("workout.generator.use")
                    }
                    .padding(FWBLayout.pagePadding)
                }
                .background(Color.fwbBackground)
            }
        }
        .navigationDestination(isPresented: Binding(
            get: { selectedLaunch != nil },
            set: { if !$0 { selectedLaunch = nil } }
        )) {
            if let launch = selectedLaunch {
                WorkoutLoggingView(
                    workout: launch.workout,
                    clientEmail: clientEmail,
                    suggestedExercises: suggestedExercises,
                    previewMode: isPreview,
                    previewFormat: .single,
                    initialDate: launch.createdAt,
                    isGeneratedWorkout: true
                ) {
                    EmptyView()
                }
            }
        }
        .task { await load() }
        .onChange(of: preferences) { _ in
            plan = nil
            preparedLaunch = nil
            generationError = nil
            launchError = nil
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What do you want to train?")
                .font(FWBFont.title2.weight(.bold))
            Text("Choose your focus, time, and equipment. Review a workout from your coach’s exercise library, then make it your own.")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
        }
    }

    private var loadingCard: some View {
        HStack(spacing: 12) {
            ProgressView().tint(Color.fwbLime)
            Text("Loading exercises and recent workouts…")
                .font(FWBFont.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
        .accessibilityIdentifier("workout.generator.loading")
    }

    private var unavailableCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(libraryStore.errorMessage == nil ? "No approved exercises yet" : "Exercises couldn’t load", systemImage: "dumbbell")
                .font(FWBFont.headline.weight(.bold))
            Text(libraryStore.errorMessage ?? "Your coach can add approved exercises to the library. Try again once they’re available.")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
            Button("Retry") { Task { await load(retry: true) } }
                .buttonStyle(FWBSecondaryButtonStyle())
                .accessibilityIdentifier("workout.generator.retry")
        }
        .fwbCard()
        .accessibilityIdentifier("workout.generator.empty")
    }

    @ViewBuilder
    private var savedWorkouts: some View {
        if let savedLaunchError {
            VStack(alignment: .leading, spacing: 8) {
                Label(savedLaunchError, systemImage: "exclamationmark.circle")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbRed)
                Button("Retry saved workouts", action: loadSavedWorkouts)
                    .font(FWBFont.footnote.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                    .accessibilityIdentifier("workout.generator.retrySaved")
            }
            .fwbCard()
        }
        if !savedLaunches.isEmpty {
            DisclosureGroup(isExpanded: $savedLaunchesExpanded) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(savedLaunches) { launch in
                        Button {
                            selectedLaunch = launch
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(launch.title)
                                        .font(FWBFont.subheadline.weight(.bold))
                                        .foregroundStyle(Color.fwbWarmWhite)
                                    Text(launch.createdAt, style: .date)
                                        .font(FWBFont.caption)
                                        .foregroundStyle(Color.fwbMuted)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(FWBFont.caption.weight(.bold))
                            }
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Open \(launch.title), \(launch.createdAt.formatted(date: .abbreviated, time: .omitted))")
                        .accessibilityIdentifier("workout.generator.saved.\(launch.id.uuidString)")
                    }
                }
                .padding(.top, 8)
            } label: {
                Label("Saved generated workouts (\(savedLaunches.count))", systemImage: "clock.arrow.circlepath")
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
            }
            .tint(Color.fwbLime)
            .fwbCard()
            .accessibilityIdentifier("workout.generator.saved")
        }
    }

    private var preferencesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Today’s session")
                .font(FWBFont.headline.weight(.bold))
            HStack {
                Text("Focus")
                Spacer(minLength: 8)
                Picker("Focus", selection: $preferences.focus) {
                    ForEach(WorkoutGenerationFocus.allCases) { focus in
                        Text(focus.title).tag(focus)
                    }
                }
                .labelsHidden()
                .accessibilityIdentifier("workout.generator.focus")
            }
            FWBRule()
            HStack {
                Text("Time available")
                Spacer(minLength: 8)
                Picker("Time available", selection: $preferences.minutes) {
                    ForEach(WorkoutGenerator.durations, id: \.self) { minutes in
                        Text("\(minutes) minutes").tag(minutes)
                    }
                }
                .labelsHidden()
                .accessibilityIdentifier("workout.generator.minutes")
            }
            FWBRule()
            HStack {
                Text("Intensity")
                Spacer(minLength: 8)
                Picker("Intensity", selection: $preferences.intensity) {
                    ForEach(WorkoutGenerationIntensity.allCases) { intensity in
                        Text(intensity.title).tag(intensity)
                    }
                }
                .labelsHidden()
                .accessibilityIdentifier("workout.generator.intensity")
            }
        }
        .font(FWBFont.body)
        .pickerStyle(.menu)
        .tint(Color.fwbLime)
        .fwbCard()
    }

    private var equipmentCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Available equipment")
                .font(FWBFont.headline.weight(.bold))
            Text("Select what you have. Bodyweight moves may also be included.")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                ForEach(WorkoutGenerationEquipment.allCases) { equipment in
                    let selected = preferences.equipment.contains(equipment)
                    Button {
                        toggleEquipment(equipment)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            Text(equipment.title)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .font(FWBFont.subheadline.weight(.semibold))
                        .foregroundStyle(selected ? Color.fwbLime : Color.fwbWarmWhite)
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
                        .overlay {
                            RoundedRectangle(cornerRadius: FWBLayout.controlRadius)
                                .stroke(selected ? Color.fwbLime : Color.fwbLine, lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(equipment.title)
                    .accessibilityValue(selected ? "Selected" : "Not selected")
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                    .accessibilityIdentifier("workout.generator.equipment.\(equipment.rawValue)")
                }
            }
        }
        .fwbCard()
    }

    @ViewBuilder
    private var historyStatus: some View {
        if !isPreview, case .failed = historyStore.state {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent history is unavailable. You can still generate a workout from the exercise library.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                Button("Retry workout history") {
                    Task { await historyStore.reload(email: clientEmail) }
                }
                .font(FWBFont.footnote.weight(.bold))
                .foregroundStyle(Color.fwbLime)
                .accessibilityIdentifier("workout.generator.retryHistory")
            }
        }
    }

    private func preview(_ currentPlan: GeneratedWorkoutPlan) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Your workout")
                    .font(FWBFont.caption.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                Text(currentPlan.title)
                    .font(FWBFont.title2.weight(.bold))
                Text("\(currentPlan.exercises.count) exercises · About \(currentPlan.estimatedMinutes) min")
                    .font(FWBFont.subheadline.weight(.semibold))
                Text("Review the targets and swap any exercise before you start.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("workout.generator.summary")

            ForEach(Array(currentPlan.exercises.enumerated()), id: \.element.id) { index, exercise in
                exerciseCard(exercise, number: index + 1, in: currentPlan)
            }

            ForEach(Array(currentPlan.notes.enumerated()), id: \.offset) { _, note in
                Text(note)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
        }
    }

    private func exerciseCard(
        _ generated: GeneratedWorkoutExercise,
        number: Int,
        in currentPlan: GeneratedWorkoutPlan
    ) -> some View {
        let alternatives = WorkoutGenerator.alternatives(
            for: generated,
            in: currentPlan,
            library: library,
            history: history,
            now: Date()
        )
        let exercise = generated.exercise(code: "preview-\(generated.id.uuidString)")
        // Generated exercises contain only the engine's validated demo URLs.
        let demoURL = exercise.video.isEmpty ? exercise.demoURL : URL(string: exercise.video)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(number)")
                    .font(FWBFont.caption.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                Text(generated.source.name.fwbTitleCased)
                    .font(FWBFont.headline.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(generated.prescription)
                .font(FWBFont.body.weight(.semibold))
            Text("Rest \(generated.rest) between sets")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)

            HStack(spacing: 16) {
                if let url = demoURL {
                    Link(destination: url) {
                        Label("Watch demo", systemImage: "play.rectangle")
                            .font(FWBFont.footnote.weight(.bold))
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("workout.generator.demo.\(number)")
                }
                Spacer(minLength: 0)
                if alternatives.isEmpty {
                    Text("No swaps available")
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbMuted)
                } else {
                    Menu {
                        ForEach(alternatives) { replacement in
                            Button(replacement.source.name.fwbTitleCased) {
                                replace(generated, with: replacement)
                            }
                        }
                    } label: {
                        Label("Swap", systemImage: "arrow.triangle.2.circlepath")
                            .font(FWBFont.footnote.weight(.bold))
                            .frame(minHeight: 44)
                    }
                    .accessibilityLabel("Swap \(generated.source.name)")
                    .accessibilityIdentifier("workout.generator.swap.\(number)")
                }
            }
            .foregroundStyle(Color.fwbLime)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
        .accessibilityIdentifier("workout.generator.exercise.\(number)")
    }

    private func toggleEquipment(_ equipment: WorkoutGenerationEquipment) {
        if equipment == .fullGym {
            preferences.equipment = [.fullGym]
        } else {
            var selected = preferences.equipment
            selected.remove(.fullGym)
            if selected.contains(equipment) {
                selected.remove(equipment)
            } else {
                selected.insert(equipment)
            }
            preferences.equipment = selected.isEmpty ? [.bodyweight] : selected
        }
    }

    private func generate() {
        generationError = nil
        launchError = nil
        preparedLaunch = nil
        do {
            plan = try WorkoutGenerator.generate(
                library: library,
                history: history,
                preferences: preferences,
                seed: UInt64.random(in: .min ... .max),
                now: Date()
            )
            generationVersion += 1
        } catch {
            plan = nil
            generationError = error.localizedDescription
        }
    }

    private func replace(_ exercise: GeneratedWorkoutExercise, with replacement: GeneratedWorkoutExercise) {
        guard let currentPlan = plan,
              let index = currentPlan.exercises.firstIndex(where: { $0.id == exercise.id }) else { return }
        do {
            plan = try WorkoutGenerator.replacing(at: index, with: replacement, in: currentPlan)
            preparedLaunch = nil
            generationError = nil
        } catch {
            generationError = error.localizedDescription
        }
    }

    private func useWorkout() {
        guard selectedLaunch == nil, let plan else { return }
        launchError = nil
        if let preparedLaunch {
            selectedLaunch = preparedLaunch
            return
        }
        let launch = GeneratedWorkoutLaunch(plan: plan)
        do {
            if !isPreview {
                try GeneratedWorkoutLaunchStore().save(launch, clientEmail: clientEmail)
            }
            savedLaunches.insert(launch, at: 0)
            savedLaunchError = nil
            preparedLaunch = launch
            selectedLaunch = launch
        } catch {
            launchError = "This workout couldn’t be saved for later. Please try again."
        }
    }

    private func loadSavedWorkouts() {
        guard !isPreview else { return }
        do {
            savedLaunches = try GeneratedWorkoutLaunchStore().load(clientEmail: clientEmail)
                .sorted { $0.createdAt > $1.createdAt }
            savedLaunchError = nil
        } catch {
            savedLaunchError = "Saved generated workouts couldn’t load. Please try again."
        }
    }

    @MainActor
    private func load(retry: Bool = false) async {
        guard retry || !didLoad else { return }
        if isPreview {
            didLoad = true
            return
        }
        loadSavedWorkouts()
        isReloading = true
        defer { isReloading = false }
        if retry {
            await libraryStore.reload()
        } else {
            await libraryStore.loadIfNeeded()
        }
        guard !Task.isCancelled else { return }
        if retry {
            await historyStore.reload(email: clientEmail)
        } else {
            await historyStore.loadIfNeeded(email: clientEmail)
        }
        guard !Task.isCancelled else { return }
        didLoad = true
    }
}
