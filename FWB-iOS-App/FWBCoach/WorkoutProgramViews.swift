import SwiftUI

struct WorkoutProgramGeneratorView: View {
    let clientEmail: String
    var initialFitnessGoals: ClientFitnessGoals? = nil
    var suggestedExercises: [Exercise] = []
    var previewMode = false
    var onSaved: ((GeneratedWorkoutProgram) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.clientTabDockBottomClearance) private var dockBottomClearance
    @StateObject private var libraryStore = ExerciseLibraryStore()
    @State private var answers = WorkoutProgramAnswers()
    @State private var didApplyFitnessGoals = false
    @State private var step = 0
    @State private var bodyWeight = ""
    @State private var acceptedHealthTerms = false
    @State private var libraryLoaded = false
    @State private var generatedProgram: GeneratedWorkoutProgram?
    @State private var savedProgram: GeneratedWorkoutProgram?
    @State private var errorMessage: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var library: [ApprovedExercise] {
        #if DEBUG
        if previewMode { return WorkoutGeneratorAuditRootView.library }
        #endif
        return libraryStore.exercises
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                introduction
                Text("Step \(step + 1) of 4")
                    .font(FWBFont.caption.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                    .accessibilityIdentifier("workout.program.step")
                switch step {
                case 0: scheduleQuestions
                case 1: focusQuestions
                case 2: equipmentQuestions
                default: healthTerms
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbRed)
                        .accessibilityIdentifier("workout.program.error")
                }
                if libraryLoaded && library.isEmpty {
                    Text(libraryStore.errorMessage ?? "No exercises are available yet. Try again when your trainer’s exercise library is ready.")
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbMuted)
                    Button("Reload Exercises") { Task { await loadLibrary(retry: true) } }
                        .buttonStyle(FWBSecondaryButtonStyle())
                }
            }
            .padding(FWBLayout.pagePadding)
        }
        .observesClientTabDockScroll(hasPinnedBottomControls: true)
        .background(Color.fwbBackground.ignoresSafeArea())
        .foregroundStyle(Color.fwbWarmWhite)
        .navigationTitle("Generate Workout Plan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .safeAreaInset(edge: .bottom) {
            navigationButtons.padding(.bottom, dockBottomClearance)
        }
        .sheet(item: $generatedProgram, onDismiss: finishSaving) { program in
            NavigationStack {
                WorkoutProgramDetailView(
                    program: program, clientEmail: clientEmail, suggestedExercises: suggestedExercises,
                    previewMode: previewMode, initiallySaved: false,
                    onSaved: { program in
                        savedProgram = program
                        generatedProgram = nil
                    },
                    approvedExercises: library
                )
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { generatedProgram = nil }
                    }
                }
            }
            .withoutClientTabDock()
        }
        .task {
            if !didApplyFitnessGoals {
                didApplyFitnessGoals = true
                if let goal = initialFitnessGoals?.programGoal { answers.goal = goal }
                if let experience = initialFitnessGoals?.programExperience { answers.experience = experience }
            }
            await loadLibrary()
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Build Your Weekly Program")
                .font(FWBFont.title2.weight(.bold))
                .foregroundStyle(Color.fwbHeading)
            Text("Tell us how you want to train. We’ll create a repeatable week of workouts with exercises, sets, reps, and rest days tailored to your answers.")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
        }
    }

    private var scheduleQuestions: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 12) {
                question("What kind of training program?")
                ForEach(WorkoutTrainingStyle.allCases) { style in
                    choice(style.title, selected: answers.trainingStyle == style, id: "style.\(style.id)") {
                        answers.trainingStyle = style
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                question("How Many Times A Week Do You Want To Work Out?")
                choiceGrid {
                    ForEach(1...6, id: \.self) { days in
                        choice("\(days) \(days == 1 ? "Day" : "Days")", selected: answers.daysPerWeek == days,
                               id: "days.\(days)") { answers.daysPerWeek = days }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                question("What Is Your Main Goal?")
                ForEach(WorkoutProgramGoal.allCases) { goal in
                    choice(goal.title, selected: answers.goal == goal, id: "goal.\(goal.id)") { answers.goal = goal }
                }
            }
        }
    }

    private var focusQuestions: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 12) {
                question("What Would You Like To Focus On?")
                Text("Your plan keeps a balanced foundation and gives your chosen area extra attention.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                ForEach(WorkoutProgramFocus.allCases) { focus in
                    choice(focus.title, selected: answers.focus == focus, id: "focus.\(focus.id)") { answers.focus = focus }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                question("How Much Workout Experience Do You Have?")
                ForEach(WorkoutProgramExperience.allCases) { experience in
                    choice(experience.title, selected: answers.experience == experience,
                           id: "experience.\(experience.id)") { answers.experience = experience }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                question("Current weight")
                TextField("Weight in lb (optional)", text: $bodyWeight)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(FWBTextFieldStyle())
                    .accessibilityIdentifier("workout.program.bodyWeight")
                Text("For your review here. Your weight stays out of the saved plan.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
        }
    }

    private var equipmentQuestions: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 12) {
                question("How Long Can You Work Out Each Session?")
                choiceGrid {
                    ForEach(WorkoutGenerator.durations, id: \.self) { minutes in
                        choice("\(minutes) Min", selected: answers.minutes == minutes, id: "minutes.\(minutes)") {
                            answers.minutes = minutes
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                question("What Equipment Do You Have?")
                Text("Choose a full gym or select the equipment you can use. Bodyweight exercises are always included.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                choiceGrid {
                    ForEach(WorkoutGenerationEquipment.allCases) { equipment in
                        choice(equipment.title.capitalized, selected: answers.equipment.contains(equipment),
                               id: "equipment.\(equipment.id)") { toggleEquipment(equipment) }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                question("Add cardio?")
                ForEach(WorkoutProgramCardioPlacement.allCases) { placement in
                    choice(
                        placement.title, selected: answers.cardioPlacement == placement, id: "cardio.\(placement.id)"
                    ) { answers.cardioPlacement = placement }
                }
            }
            if answers.trainingStyle == .strength {
                WorkoutGenerationStructurePicker(
                    format: Binding(get: { answers.format }, set: { answers.format = $0 }),
                    warmUpCount: Binding(get: { answers.selectedWarmUpCount }, set: { answers.selectedWarmUpCount = $0 }),
                    workingSetCount: Binding(get: { answers.selectedWorkingSetCount }, set: { answers.selectedWorkingSetCount = $0 })
                )
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Your Plan Preferences").font(FWBFont.headline.weight(.bold))
                Text("\(answers.daysPerWeek) days a week · \(answers.minutes) min per session\n\(answers.trainingStyle.title) · \(answers.focus.title)\n\(answers.experience.title) · \(answers.cardioPlacement.title)"
                    + (answers.trainingStyle == .strength ? " · \(answers.format.title)\n\(answers.selectedWarmUpCount) warm-up · \(answers.selectedWorkingSetCount) sets" : ""))
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
            .overlay(alignment: .top) { FWBRule(color: Color.fwbLine.opacity(0.6)) }
        }
    }

    private var healthTerms: some View {
        VStack(alignment: .leading, spacing: 14) {
            question("Health terms and policy")
            Text("Talk with a healthcare professional before starting a new program if you have an injury or health condition. Choose activity that fits your health and fitness level.")
                .foregroundStyle(Color.fwbMuted)
            NavigationLink("Read the privacy policy") { PrivacyPolicyView() }
                .font(FWBFont.subheadline.weight(.semibold))
            if let currentWeight {
                Text("Current weight for your review · \(currentWeight.formatted()) lb")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
            Toggle("I’ve read and accept the health terms", isOn: $acceptedHealthTerms)
                .tint(Color.fwbActionTint)
                .accessibilityIdentifier("workout.program.acceptHealthTerms")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var currentWeight: Decimal? {
        let value = Decimal(string: bodyWeight.trimmingCharacters(in: .whitespacesAndNewlines), locale: .current)
        return value.flatMap { $0 > 0 ? $0 : nil }
    }

    private var navigationButtons: some View {
        VStack(spacing: 12) {
            FWBRule()
            HStack(spacing: 12) {
                if step > 0 {
                    Button("Back") { step -= 1; errorMessage = nil }
                        .buttonStyle(FWBSecondaryButtonStyle())
                        .accessibilityIdentifier("workout.program.back")
                }
                Button(step < 3 ? "Next" : "Generate Workout Plan") {
                    errorMessage = nil
                    if step < 3 { step += 1 } else { generate() }
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(step == 3 && (!acceptedHealthTerms || !libraryLoaded || library.isEmpty))
                .accessibilityIdentifier(step < 3 ? "workout.program.next" : "workout.program.generate")
            }
            .padding(.horizontal, FWBLayout.pagePadding)
            .padding(.bottom, 12)
        }
        .background(Color.fwbBackground)
    }

    private func question(_ title: String) -> some View {
        Text(title)
            .font(FWBFont.headline.weight(.bold))
            .foregroundStyle(Color.fwbHeading)
            .accessibilityAddTraits(.isHeader)
    }

    private func choiceGrid<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        LazyVGrid(columns: dynamicTypeSize.isAccessibilitySize
                  ? [GridItem(.flexible())] : [GridItem(.flexible()), GridItem(.flexible())], spacing: 8, content: content)
    }

    private func choice(_ title: String, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title).font(FWBFont.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .accessibilityHidden(true)
            }
            .foregroundStyle(selected ? Color.fwbLime : Color.fwbWarmWhite)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
            .overlay {
                RoundedRectangle(cornerRadius: FWBLayout.controlRadius)
                    .strokeBorder(selected ? Color.fwbLime : Color.fwbLine, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityValue(selected ? "Selected" : "Not Selected")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("workout.program.\(id)")
    }

    private func toggleEquipment(_ equipment: WorkoutGenerationEquipment) {
        if equipment == .fullGym {
            answers.equipment = answers.equipment.contains(.fullGym) ? [.bodyweight] : [.fullGym]
        } else {
            answers.equipment.remove(.fullGym)
            if answers.equipment.contains(equipment) { answers.equipment.remove(equipment) }
            else { answers.equipment.insert(equipment) }
            if answers.equipment.isEmpty { answers.equipment = [.bodyweight] }
        }
    }

    private func generate() {
        guard acceptedHealthTerms else { return }
        do { generatedProgram = try WorkoutProgramGenerator.generate(answers: answers, library: library) }
        catch { errorMessage = error.localizedDescription }
    }

    private func finishSaving() {
        guard let program = savedProgram else { return }
        savedProgram = nil
        if let onSaved { onSaved(program) } else { dismiss() }
    }

    private func loadLibrary(retry: Bool = false) async {
        #if DEBUG
        if previewMode { libraryLoaded = true; return }
        #endif
        libraryLoaded = false
        if retry { await libraryStore.reload() } else { await libraryStore.loadIfNeeded() }
        libraryLoaded = true
    }
}

struct WorkoutGenerationStructurePicker: View {
    @Binding var format: CustomWorkoutFormat
    @Binding var warmUpCount: Int
    @Binding var workingSetCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Workout format")
                .font(FWBFont.headline.weight(.bold))
            HStack(spacing: 8) {
                ForEach(CustomWorkoutFormat.allCases) { option in
                    Button {
                        format = option
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: option.systemImage)
                            Text(option.title)
                                .font(FWBFont.caption.weight(.bold))
                                .lineLimit(2)
                                .minimumScaleFactor(0.75)
                        }
                        .foregroundStyle(format == option ? Color.black : Color.fwbWarmWhite)
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .background(format == option ? Color.fwbAccentFill : Color.fwbSurface,
                                    in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(format == option ? .isSelected : [])
                    .accessibilityIdentifier("workout.generation.format.\(option.rawValue)")
                }
            }
            Text(format.guide)
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
            HStack(spacing: 8) {
                countMenu("Warm-up", value: $warmUpCount, options: 0...3)
                countMenu("Sets", value: $workingSetCount, options: 1...10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func countMenu(_ title: String, value: Binding<Int>, options: ClosedRange<Int>) -> some View {
        Menu {
            ForEach(options, id: \.self) { count in
                Button(count == value.wrappedValue ? "\(count) ✓" : "\(count)") {
                    value.wrappedValue = count
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(title.uppercased())
                    .font(FWBFont.caption.weight(.bold))
                    .foregroundStyle(Color.fwbMuted)
                HStack {
                    Text("\(value.wrappedValue)")
                        .font(FWBFont.title3.weight(.bold))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                }
                .foregroundStyle(title == "Sets" ? Color.black : Color.fwbWarmWhite)
                .padding(11)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(title == "Sets" ? Color.fwbAccentFill : Color.fwbSurface,
                            in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel("\(title) \(value.wrappedValue)")
        .accessibilityIdentifier(title == "Sets" ? "workout.generation.setCount" : "workout.generation.warmUpCount")
    }
}

struct WorkoutProgramDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.clientTabDockBottomClearance) private var dockBottomClearance
    let program: GeneratedWorkoutProgram
    let clientEmail: String
    var suggestedExercises: [Exercise] = []
    var previewMode = false
    let initiallySaved: Bool
    var onSaved: ((GeneratedWorkoutProgram) -> Void)? = nil
    var approvedExercises: [ApprovedExercise] = []
    @StateObject private var exerciseLibraryStore = ExerciseLibraryStore()
    @State private var expandedSessions = Set<UUID>()
    @State private var didInitializePreviews = false
    @State private var didSave = false
    @State private var confirmsDeletion = false
    @State private var deletionError: String?
    @State private var saveError: String?
    private var isSaved: Bool { initiallySaved || didSave }

    private var previewExercises: [ApprovedExercise] {
        if !approvedExercises.isEmpty { return approvedExercises }
        #if DEBUG
        if previewMode { return WorkoutGeneratorAuditRootView.library }
        #endif
        return exerciseLibraryStore.exercises
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(program.title).font(FWBFont.title2.weight(.bold))
                    Text(program.summary).font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
                    Text(program.guidance).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                    if isSaved {
                        Label("Saved to Your Account", systemImage: "checkmark.circle.fill")
                            .font(FWBFont.footnote.weight(.bold)).foregroundStyle(Color.fwbLime)
                    }
                }
                if isSaved {
                    Button(role: .destructive) {
                        confirmsDeletion = true
                    } label: {
                        Label("Delete Plan", systemImage: "trash")
                            .font(FWBFont.footnote.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                    .foregroundStyle(Color.fwbRed)
                    .accessibilityIdentifier("workout.program.delete")
                    if let deletionError {
                        Text(deletionError).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
                    }
                }
                weeklySchedule
                ForEach(program.sessions) { session in
                    sessionSection(session)
                }
            }
            .padding(FWBLayout.pagePadding)
        }
        .observesClientTabDockScroll(hasPinnedBottomControls: !isSaved)
        .background(Color.fwbBackground.ignoresSafeArea())
        .foregroundStyle(Color.fwbWarmWhite)
        .alert("Delete Workout Plan?", isPresented: $confirmsDeletion) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                do {
                    try GeneratedWorkoutProgramStore().delete(id: program.id, clientEmail: clientEmail)
                    if !previewMode { Task { try? await WorkoutCloudSync.shared.syncPlans(email: clientEmail) } }
                    dismiss()
                } catch { deletionError = error.localizedDescription }
            }
        } message: {
            Text("This removes the saved plan from your account. Your logged workouts will be kept.")
        }
        .navigationTitle("Your Workout Plan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { WorkoutMusicToolbarItem() }
        .onAppear {
            if !didInitializePreviews {
                if let first = program.sessions.first { expandedSessions.insert(first.id) }
                didInitializePreviews = true
            }
        }
        .task {
            if approvedExercises.isEmpty && !previewMode { await exerciseLibraryStore.loadIfNeeded() }
        }
        .safeAreaInset(edge: .bottom) {
            if !isSaved {
                VStack(spacing: 10) {
                    FWBRule()
                    if let saveError {
                        Text(saveError).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
                    }
                    Button("Save Workout Plan") {
                        do {
                            try GeneratedWorkoutProgramStore().save(program, clientEmail: clientEmail)
                            didSave = true
                            if !previewMode { Task { try? await WorkoutCloudSync.shared.syncPlans(email: clientEmail) } }
                            onSaved?(program)
                        } catch { saveError = error.localizedDescription }
                    }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .accessibilityIdentifier("workout.program.save")
                    Text("Find your saved plan in Routine → My Routines. You can schedule sessions from the Workout Calendar in Workout Tools.")
                        .font(FWBFont.caption).foregroundStyle(Color.fwbMuted)
                }
                .padding(FWBLayout.pagePadding)
                .background(Color.fwbBackground)
                .padding(.bottom, dockBottomClearance)
            }
        }
    }

    private var weeklySchedule: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your Weekly Schedule").font(FWBFont.headline.weight(.bold))
            ForEach(0..<7, id: \.self) { day in
                HStack(alignment: .top, spacing: 12) {
                    Text(GeneratedWorkoutProgram.Session.weekdays[day])
                        .font(FWBFont.footnote.weight(.semibold)).frame(width: 88, alignment: .leading)
                    if let session = program.sessions.first(where: { $0.weekday == day }) {
                        Text(session.launch.title).font(FWBFont.footnote).foregroundStyle(Color.fwbWarmWhite)
                    } else {
                        Text("Rest Or Easy Movement").font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 12)
        .overlay(alignment: .bottom) { Divider().overlay(Color.fwbLine.opacity(0.6)) }
        .accessibilityIdentifier("workout.program.schedule")
    }

    private func sessionSection(_ session: GeneratedWorkoutProgram.Session) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(session.dayTitle) · \(session.launch.title)").font(FWBFont.headline.weight(.bold))
            Text("\(session.launch.exercises.count) exercises · About \(session.launch.estimatedMinutes) min")
                .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
            if let warmUps = session.launch.warmUpCount, let sets = session.launch.workingSetCount {
                Text("\(session.launch.format.title) · \(warmUps) warm-up · \(sets) sets")
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbLime)
            }
            DisclosureGroup("View Exercises", isExpanded: Binding(
                get: { expandedSessions.contains(session.id) },
                set: { expanded in
                    if expanded { expandedSessions.insert(session.id) } else { expandedSessions.remove(session.id) }
                }
            )) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("EXERCISES")
                        Spacer()
                        Text("SETS × REPS")
                    }
                    .font(FWBFont.sized(10, relativeTo: .caption2).weight(.semibold))
                    .foregroundStyle(Color.fwbMuted)
                    ForEach(Array(session.launch.workout.exercises.enumerated()), id: \.offset) { _, exercise in
                        WorkoutExercisePreviewCard(
                            exercise: exercise, approvedExercises: previewExercises, showsCard: false
                        )
                        Divider().overlay(Color.fwbLine.opacity(0.6))
                    }
                }
                .padding(.top, 10)
            }
            .font(FWBFont.subheadline.weight(.semibold))
            .tint(Color.fwbLime)
            if isSaved {
                NavigationLink {
                    WorkoutLoggingView(
                        workout: session.launch.workout, clientEmail: clientEmail,
                        suggestedExercises: suggestedExercises, previewMode: previewMode,
                        previewFormat: session.launch.format, initialDate: Date(), isGeneratedWorkout: true,
                        generatedWarmUpCount: session.launch.warmUpCount,
                        generatedWorkingSetCount: session.launch.workingSetCount
                    ) { EmptyView() }
                } label: {
                    Label("Start Workout", systemImage: "play.fill")
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .accessibilityIdentifier("workout.program.start.\(session.weekday)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 12)
        .overlay(alignment: .bottom) { Divider().overlay(Color.fwbLine.opacity(0.6)) }
    }
}

struct PlannedRoutinesView: View {
    let clientEmail: String
    let suggestedExercises: [Exercise]
    let previewMode: Bool
    let trainingAccess: PersonalTrainingAccess
    let openTrainerProgram: (() -> Void)?
    @StateObject private var exerciseLibrary: ExerciseLibraryStore
    @State private var programs: [GeneratedWorkoutProgram] = []
    @State private var routines: [GeneratedWorkoutLaunch]
    @State private var recentlySavedRoutineID: UUID?
    @State private var routineOrder: [UUID] = []
    @State private var isEditingRoutines = false
    @State private var planError: String?
    @State private var routineError: String?
    @State private var syncError: String?
    @State private var programToDelete: GeneratedWorkoutProgram?
    @State private var routineToDelete: GeneratedWorkoutLaunch?

    init(clientEmail: String, suggestedExercises: [Exercise] = ExerciseLibrary.items.map(\.exercise),
         exerciseLibrary: ExerciseLibraryStore? = nil,
         previewMode: Bool, recentlySavedRoutine: GeneratedWorkoutLaunch? = nil,
         trainingAccess: PersonalTrainingAccess = .unverified, openTrainerProgram: (() -> Void)? = nil) {
        self.clientEmail = clientEmail
        self.suggestedExercises = suggestedExercises
        self.previewMode = previewMode
        self.trainingAccess = trainingAccess
        self.openTrainerProgram = openTrainerProgram
        _exerciseLibrary = StateObject(wrappedValue: exerciseLibrary ?? ExerciseLibraryStore())
        _routines = State(initialValue: recentlySavedRoutine.map { [$0] } ?? [])
        _recentlySavedRoutineID = State(initialValue: recentlySavedRoutine?.id)
    }

    var body: some View {
        Group {
            if isEditingRoutines { routineEditingList }
            else { routinesOverview }
        }
        .observesClientTabDockScroll()
        .background(Color.fwbBackground.ignoresSafeArea())
        .fwbInlinePageTitle(Text("My Routines"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(isEditingRoutines ? "Done" : "Edit") { isEditingRoutines.toggle() }
                    .disabled(!isEditingRoutines && routines.isEmpty)
                    .accessibilityIdentifier("workout.plannedRoutines.edit")
            }
        }
        .onAppear(perform: load)
        .task { await sync() }
        .task { if !previewMode { await exerciseLibrary.loadIfNeeded() } }
        .onReceive(NotificationCenter.default.publisher(for: WorkoutCloudSync.savedPlansDidChange)) { _ in load() }
        .refreshable {
            load()
            await sync()
        }
        .alert("Delete Workout Plan?", isPresented: Binding(
            get: { programToDelete != nil }, set: { if !$0 { programToDelete = nil } }
        ), presenting: programToDelete) { program in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { deletePlan(program) }
        } message: { _ in
            Text("This removes the saved plan from your account. Your logged workouts will be kept.")
        }
        .alert("Delete Routine?", isPresented: Binding(
            get: { routineToDelete != nil }, set: { if !$0 { routineToDelete = nil } }
        ), presenting: routineToDelete) { routine in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { delete(routine) }
        } message: { routine in
            Text("Remove \(routine.title) from My Routines? Your logged workouts will stay in Workout History.")
        }
    }

    private var routinesOverview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let routine = routines.first(where: { $0.id == recentlySavedRoutineID }) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Saved \(routine.title) to My Routines", systemImage: "checkmark.circle.fill")
                            .font(FWBFont.subheadline.weight(.semibold))
                            .foregroundStyle(Color.fwbSuccessText)
                        Text("Find it in Routine → My Routines.")
                            .font(FWBFont.footnote)
                            .foregroundStyle(Color.fwbMuted)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("workout.plannedRoutines.savedFromLog")
                }
                NavigationLink {
                    editor(for: nil)
                } label: {
                    Label("New Routine", systemImage: "plus")
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .accessibilityIdentifier("workout.plannedRoutines.new")

                routineShortcuts

                if let syncError {
                    Text(syncError).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
                }
                savedPlansSection
                myRoutinesSection
            }
            .padding(FWBLayout.pagePadding)
        }
    }

    private var routineShortcuts: some View {
        VStack(spacing: 8) {
            NavigationLink {
                ExploreTrainingRoutinesView(clientEmail: clientEmail, previewMode: previewMode,
                                            approvedExercises: exerciseLibrary.exercises)
            } label: {
                WorkoutTrainingChoiceRow(title: "Browse Routines", description: "Explore workouts by focus",
                                         icon: "square.grid.2x2")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("workout.exploreRoutines")

            if let openTrainerProgram {
                let available = trainingAccess == .available
                let description = switch trainingAccess {
                case .available: "Open workouts assigned by your coach."
                case .appOnly: "Requires a coaching membership."
                case .unverified: "Coaching access hasn’t been verified."
                }
                Button(action: openTrainerProgram) {
                    WorkoutTrainingChoiceRow(title: "Trainer Program", description: description,
                                             icon: available ? "list.clipboard" : "lock")
                }
                .buttonStyle(.plain)
                .disabled(!available)
                .accessibilityIdentifier("workout.trainer.program")
            }
        }
    }

    private var routineEditingList: some View {
        List {
            Section {
                if let routineError {
                    Text(routineError).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
                }
                ForEach(routines) { routine in
                    HStack(spacing: 8) {
                        Button(role: .destructive) {
                            routineToDelete = routine
                        } label: {
                            Image(systemName: "trash")
                                .font(FWBFont.body.weight(.semibold))
                                .foregroundStyle(Color.fwbRed)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Delete \(routine.title)")
                        .accessibilityIdentifier("workout.plannedRoutines.delete.\(routine.id)")
                        routineRow(routine, showsDisclosure: false)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                .onMove(perform: moveRoutines)
            } header: {
                sectionHeading("My Routines")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
    }

    private var savedPlansSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeading("Saved Plans")
            if let planError {
                Text(planError).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
                Button("Retry", action: loadPlans).buttonStyle(FWBSecondaryButtonStyle())
            } else if programs.isEmpty {
                Text("Weekly plans you save from GRUNTR Trainer will appear here.")
                    .font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
            }
            ForEach(programs) { program in
                NavigationLink {
                    WorkoutProgramDetailView(
                        program: program, clientEmail: clientEmail, suggestedExercises: suggestedExercises,
                        previewMode: previewMode, initiallySaved: true
                    )
                } label: {
                    let days = program.answers.daysPerWeek
                    WorkoutTrainingChoiceRow(
                        title: program.title,
                        description: "\(days) \(days == 1 ? "workout" : "workouts") per week · \(program.answers.focus.title)",
                        icon: "bookmark"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workout.program.saved.\(program.id)")
                .contextMenu {
                    Button("Delete Plan", systemImage: "trash", role: .destructive) { programToDelete = program }
                }
            }
        }
    }

    private var myRoutinesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeading("Saved Routines")
            if let routineError {
                Text(routineError).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
            } else if routines.isEmpty {
                Text("Choose the exercises you want to do and save them for your next gym visit.")
                    .font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
            }
            ForEach(routines) { routine in
                NavigationLink {
                    editor(for: routine)
                } label: {
                    routineRow(routine)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Delete Routine", systemImage: "trash", role: .destructive) {
                        routineToDelete = routine
                    }
                }
            }
        }
    }

    private func routineRow(_ routine: GeneratedWorkoutLaunch, showsDisclosure: Bool = true) -> some View {
        let count = routine.exercises.count
        return WorkoutTrainingChoiceRow(title: routine.title,
                                        description: "\(count) \(count == 1 ? "exercise" : "exercises") · \(routine.format.title)",
                                        icon: "list.bullet", showsDisclosure: showsDisclosure)
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(FWBFont.title3.weight(.bold))
            .foregroundStyle(Color.fwbHeading)
            .accessibilityAddTraits(.isHeader)
    }

    private func editor(for routine: GeneratedWorkoutLaunch?) -> some View {
        PlannedRoutineEditor(routine: routine, clientEmail: clientEmail, suggestedExercises: suggestedExercises,
                             exerciseLibrary: exerciseLibrary, previewMode: previewMode, onSave: save)
    }

    private func load() {
        loadPlans()
        guard !previewMode else { return }
        routineOrder = PlannedRoutineOrder.load(clientEmail: clientEmail)
        do {
            let saved = try GeneratedWorkoutLaunchStore().load(clientEmail: clientEmail)
                .filter { $0.isPlannedRoutine && !$0.isArchived }
            routines = PlannedRoutineOrder.applying(routineOrder, to: saved)
            routineError = nil
        } catch {
            routineError = "Your routines couldn’t load. Pull down to retry."
        }
    }

    private func loadPlans() {
        do {
            programs = try GeneratedWorkoutProgramStore().load(clientEmail: clientEmail)
            planError = nil
        } catch {
            planError = error.localizedDescription
        }
    }

    private func deletePlan(_ program: GeneratedWorkoutProgram) {
        do {
            try GeneratedWorkoutProgramStore().delete(id: program.id, clientEmail: clientEmail)
            loadPlans()
            if !previewMode { Task { await sync() } }
        } catch {
            planError = error.localizedDescription
        }
    }

    private func save(_ routine: GeneratedWorkoutLaunch) throws {
        if !previewMode { try GeneratedWorkoutLaunchStore().save(routine, clientEmail: clientEmail) }
        let isNewRoutine = !routines.contains { $0.id == routine.id }
        routines.removeAll { $0.id == routine.id }
        routines.append(routine)
        routines.sort { $0.createdAt > $1.createdAt }
        routines = PlannedRoutineOrder.applying(routineOrder, to: routines)
        if isNewRoutine { recentlySavedRoutineID = routine.id }
        routineError = nil
        if !previewMode { Task { await sync() } }
    }

    private func moveRoutines(from source: IndexSet, to destination: Int) {
        routines.move(fromOffsets: source, toOffset: destination)
        routineOrder = routines.map(\.id)
        if !previewMode { PlannedRoutineOrder.save(routineOrder, clientEmail: clientEmail) }
    }

    private func delete(_ routine: GeneratedWorkoutLaunch) {
        do {
            if !previewMode { _ = try GeneratedWorkoutLaunchStore().delete(id: routine.id, clientEmail: clientEmail) }
            routines.removeAll { $0.id == routine.id }
            routineError = nil
            if !previewMode { Task { await sync() } }
        } catch {
            routineError = "This routine couldn’t be deleted. Please try again."
        }
    }

    private func sync() async {
        guard !previewMode else { return }
        do {
            try await WorkoutCloudSync.shared.syncPlans(email: clientEmail)
            syncError = nil
        } catch {
            syncError = "Cloud sync is unavailable. Plans and routines saved on this device are still available."
        }
    }
}

private struct PlannedRoutineEditor: View {
    private struct ExerciseRow: Identifiable {
        let id = UUID()
        let name: String
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.activeWorkoutSessionStore) private var activeWorkoutStore
    @Environment(\.openClientWorkout) private var openClientWorkout
    @ObservedObject var exerciseLibrary: ExerciseLibraryStore
    let routine: GeneratedWorkoutLaunch?
    let clientEmail: String
    let suggestedExercises: [Exercise]
    let previewMode: Bool
    let onSave: (GeneratedWorkoutLaunch) throws -> Void

    @State private var title: String
    @State private var format: CustomWorkoutFormat
    @State private var rows: [ExerciseRow]
    @State private var draftID: UUID
    @State private var createdAt: Date
    @State private var showsPicker = false
    @State private var showsActiveWorkout = false
    @State private var errorMessage: String?
    @State private var workoutToStart: Workout?

    init(routine: GeneratedWorkoutLaunch?, clientEmail: String, suggestedExercises: [Exercise],
         exerciseLibrary: ExerciseLibraryStore, previewMode: Bool, onSave: @escaping (GeneratedWorkoutLaunch) throws -> Void) {
        self.routine = routine
        self.clientEmail = clientEmail
        self.suggestedExercises = suggestedExercises
        self.exerciseLibrary = exerciseLibrary
        self.previewMode = previewMode
        self.onSave = onSave
        _title = State(initialValue: routine?.title ?? "")
        _format = State(initialValue: routine?.format ?? .single)
        _rows = State(initialValue: routine?.exercises.map { ExerciseRow(name: $0.exercise.name) } ?? [])
        _draftID = State(initialValue: routine?.id ?? UUID())
        _createdAt = State(initialValue: routine?.createdAt ?? Date())
    }

    private var cleanedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var titleIsTooLong: Bool { cleanedTitle.unicodeScalars.count > GeneratedWorkoutLaunch.maximumRoutineTitleLength }
    private var minimumExerciseCount: Int { WorkoutSequencePlanner.requiredCustomGroupSize(for: format) }
    private var canSave: Bool {
        !cleanedTitle.isEmpty && !titleIsTooLong && rows.count >= minimumExerciseCount
    }
    private var hasChanges: Bool {
        cleanedTitle != routine?.title || format != routine?.format ||
            rows.map(\.name) != routine?.exercises.map { $0.exercise.name }
    }

    var body: some View {
        List {
            Section {
                TextField("Routine name", text: $title)
                    .textInputAutocapitalization(.words)
                    .accessibilityIdentifier("workout.plannedRoutine.name")
                if titleIsTooLong {
                    Text("Use \(GeneratedWorkoutLaunch.maximumRoutineTitleLength) characters or fewer.")
                        .font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
                }
                Picker("Workout Format", selection: $format) {
                    ForEach(CustomWorkoutFormat.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .tint(Color.fwbLime)
                .accessibilityIdentifier("workout.plannedRoutine.format")
            }

            Section {
                ForEach(rows) { row in
                    Text(row.name).accessibilityIdentifier("workout.plannedRoutine.exercise")
                }
                .onMove { rows.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { rows.remove(atOffsets: $0) }

                Button { showsPicker = true } label: {
                    Label("Add Exercises", systemImage: "plus.circle")
                }
                .accessibilityIdentifier("workout.plannedRoutine.addExercises")
            } header: {
                Text("Exercises")
            } footer: {
                if format != .single && rows.count < minimumExerciseCount {
                    Text("Add at least \(minimumExerciseCount) exercises for this format.")
                }
            }

            if let errorMessage {
                Text(errorMessage).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
            }
            if let routine, !hasChanges {
                Button { start(routine) } label: {
                    Label("Start Workout", systemImage: "play.fill")
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .accessibilityIdentifier("workout.plannedRoutine.start")
                .listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.fwbBackground.ignoresSafeArea())
        .navigationTitle(routine == nil ? "New Routine" : "Routine")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !rows.isEmpty { EditButton() }
                Button("Save", action: save)
                    .disabled(!canSave || !hasChanges)
                    .accessibilityIdentifier("workout.plannedRoutine.save")
            }
        }
        .sheet(isPresented: $showsPicker) {
            PlannedRoutineExercisePicker(suggestions: suggestedExercises, approvedExercises: exerciseLibrary.exercises) { names in
                rows.append(contentsOf: names.map { ExerciseRow(name: $0) })
            }
        }
        .alert("Workout in Progress", isPresented: $showsActiveWorkout) {
            if let session = activeWorkoutStore?.session, let openClientWorkout {
                Button("Resume Workout") { openClientWorkout(.resume(session)) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text("Finish your current workout before starting this routine.")
        }
        .navigationDestination(item: $workoutToStart) { workout in
            WorkoutLoggingView(workout: workout, clientEmail: clientEmail, suggestedExercises: suggestedExercises,
                               previewMode: previewMode, previewFormat: routine?.format, isGeneratedWorkout: true,
                               generatedWarmUpCount: routine?.warmUpCount, generatedWorkingSetCount: routine?.workingSetCount,
                               initialWorkoutTitle: routine?.title) { EmptyView() }
                .navigationTitle("Log Workout")
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func save() {
        guard let updated = GeneratedWorkoutLaunch(routineTitle: cleanedTitle, exerciseNames: rows.map(\.name),
                                                   format: format, createdAt: createdAt, id: draftID) else { return }
        do {
            try onSave(updated)
            dismiss()
        } catch {
            errorMessage = "This routine couldn’t be saved. Please try again."
        }
    }

    private func start(_ routine: GeneratedWorkoutLaunch) {
        guard activeWorkoutStore?.session == nil else {
            showsActiveWorkout = true
            return
        }
        workoutToStart = routine.newRoutineWorkout()
    }
}

/// Compact form photos match the trainer workout rows and open the exercise guide.
struct ExerciseBrandedPreview: View {
    let exercise: Exercise
    let approvedExercises: [ApprovedExercise]
    var showsName = false
    var usesCompactThumbnail = false
    @State private var guide: ExerciseMediaViewerRequest?
    private var media: ExerciseMedia { .preview(for: exercise, approvedExercises: approvedExercises) }

    var body: some View {
        Button {
            guide = ExerciseMediaViewerRequest(exerciseName: exercise.name, media: media)
        } label: {
            HStack(spacing: 6) {
                Group {
                    if usesCompactThumbnail {
                        ExerciseCompactThumbnailArtwork(exerciseName: exercise.name, media: media)
                    } else {
                        ExercisePrimaryArtwork(media: media)
                    }
                }
                .frame(width: usesCompactThumbnail ? 48 : 76, height: usesCompactThumbnail ? 48 : 50)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if !usesCompactThumbnail {
                        Image(systemName: "info")
                            .font(FWBFont.sized(7).weight(.heavy))
                            .foregroundStyle(Color.fwbBrandPrimary)
                            .frame(width: 15, height: 15)
                            .background(Color.fwbInkDeep, in: RoundedRectangle(cornerRadius: 4))
                            .overlay { RoundedRectangle(cornerRadius: 4).stroke(Color.fwbBrandPrimary.opacity(0.9), lineWidth: 0.75) }
                            .padding(2)
                    }
                }
                if showsName {
                    Text(exercise.name.fwbTitleCased)
                        .font(FWBFont.footnote.weight(.semibold))
                        .foregroundStyle(Color.fwbWarmWhite)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("View exercise card and instructions for \(exercise.name)")
        .accessibilityIdentifier("workout.preview.guide.\(exercise.code)")
        .sheet(item: $guide) { request in ExerciseMediaViewer(request: request) }
    }
}

struct ExercisePreviewPrescriptionBadge: View {
    let prescription: String
    var rest: String = ""

    private var label: String {
        let parts = prescription.components(separatedBy: " x ")
        if parts.count == 2, parts[1].hasSuffix(" sets") {
            return "\(parts[1].replacingOccurrences(of: " sets", with: "")) × \(parts[0].replacingOccurrences(of: " reps", with: ""))"
        }
        return prescription.isEmpty ? "—" : prescription.replacingOccurrences(of: " x ", with: " × ")
    }

    static func restLabel(_ configuredRest: String) -> String? {
        let rest = configuredRest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rest.isEmpty else { return nil }
        switch rest.lowercased() {
        case "off", "0", "0 sec", "0 secs", "0 seconds", "0:00":
            return "Rest off"
        default:
            return "Rest \(rest)"
        }
    }

    var body: some View {
        VStack(spacing: 3) {
            Text(label)
                .font(FWBFont.footnote.weight(.bold))
            if let restLabel = Self.restLabel(rest) {
                Text(restLabel)
                    .font(FWBFont.caption2.weight(.semibold))
                    .accessibilityIdentifier("workout.preview.rest")
            }
        }
            .accessibilityElement(children: .combine)
            .multilineTextAlignment(.center)
            .foregroundStyle(Color.fwbBrandPrimaryInk)
            .padding(.horizontal, 8).padding(.vertical, 9)
            .frame(minWidth: 64, maxWidth: 82)
            .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct WorkoutExercisePreviewCard: View {
    let exercise: Exercise
    let approvedExercises: [ApprovedExercise]
    var showsCard = true

    var body: some View {
        HStack(spacing: 6) {
            ExerciseBrandedPreview(exercise: exercise, approvedExercises: approvedExercises, showsName: true)
            ExercisePreviewPrescriptionBadge(prescription: exercise.prescription, rest: exercise.rest)
        }
        .padding(.horizontal, showsCard ? 6 : 0)
        .padding(.vertical, 6)
        .background {
            if showsCard { RoundedRectangle(cornerRadius: 10).fill(Color.fwbCard) }
        }
        .overlay {
            if showsCard { RoundedRectangle(cornerRadius: 10).stroke(Color.fwbLine.opacity(0.6), lineWidth: 1) }
        }
    }
}
