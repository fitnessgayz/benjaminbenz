import SwiftUI
import Supabase

struct WorkoutPlanHelpView: View {
    let clientEmail: String
    @ObservedObject var programStore: ClientProgramStore
    var firstLoginMode = false
    var onFirstLoginComplete: (() -> Void)? = nil
    @StateObject private var libraryStore = ExerciseLibraryStore()
    @State private var name = ""
    @State private var requestedMembership = "app_access_only"
    @State private var firstIntakeSaved = false
    @State private var goal = WorkoutProgramGoal.muscle
    @State private var goalDetails = ""
    @State private var daysPerWeek = 3
    @State private var experience = WorkoutProgramExperience.beginner
    @State private var focus = WorkoutProgramFocus.balanced
    @State private var minutes = 30
    @State private var equipment = WorkoutGenerationEquipment.fullGym
    @State private var injuries = ""
    @State private var avoidMovements = ""
    @State private var weaknesses = ""
    @State private var nutritionGoal = NutritionGoal.recomposition
    @State private var age = ""
    @State private var sex: NutritionSex?
    @State private var heightFeet = ""
    @State private var heightInches = ""
    @State private var currentWeight = ""
    @State private var dailyMovement = DailyMovement.mixed
    @State private var trainingIntensity = TrainingIntensity.moderate
    @State private var isWorking = false
    @State private var status: String?
    @State private var isError = false
    @State private var savedProgram: GeneratedWorkoutProgram?

    private struct Submission: Encodable {
        let submission_id: String
        let email: String
        let name: String
        let answers: [String: String]
    }

    private struct SubmissionResponse: Decodable {
        let error: String?
        let firstLoginQuestionnaireCompletedAt: String?

        enum CodingKeys: String, CodingKey {
            case error
            case firstLoginQuestionnaireCompletedAt = "first_login_questionnaire_completed_at"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Need Help With a Workout Plan?")
                        .font(FWBFont.title2.weight(.bold))
                        .foregroundStyle(Color.fwbWorkoutAccent)
                    Text("Tell us how you want to train and find your starting macro targets. Eligible coaching clients can send everything to Benjamin; app access can generate a plan and macros.")
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbMuted)
                }

                if firstLoginMode {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Your membership").font(FWBFont.title3.weight(.bold))
                        Text("Choose your current access. Benjamin confirms personal and online training before coach review is unlocked.")
                            .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                        Picker("Membership", selection: $requestedMembership) {
                            if !isBetaTester {
                                Text("Personal training").tag("personal_training")
                                Text("Online training").tag("online_training")
                            }
                            Text("App access only").tag("app_access_only")
                        }
                        .tint(Color.fwbWorkoutAccent)
                        if isBetaTester {
                            Text("Beta testers currently have app access only.")
                                .font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                        }
                    }
                    .fwbCard()
                }

                VStack(alignment: .leading, spacing: 14) {
                    Text("Goals and schedule").font(FWBFont.title3.weight(.bold))
                    field("Name", text: $name, prompt: "Your name")
                    Picker("Main goal", selection: $goal) {
                        ForEach(WorkoutProgramGoal.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Workouts per week", selection: $daysPerWeek) {
                        ForEach(2...6, id: \.self) { Text("\($0) days").tag($0) }
                    }
                    Picker("Training experience", selection: $experience) {
                        ForEach(WorkoutProgramExperience.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Area to focus on", selection: $focus) {
                        ForEach(WorkoutProgramFocus.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Time per workout", selection: $minutes) {
                        ForEach(WorkoutGenerator.durations, id: \.self) { Text("\($0) minutes").tag($0) }
                    }
                    Picker("Available equipment", selection: $equipment) {
                        Text("Full gym").tag(WorkoutGenerationEquipment.fullGym)
                        Text("Dumbbells and bench").tag(WorkoutGenerationEquipment.dumbbell)
                        Text("Bodyweight").tag(WorkoutGenerationEquipment.bodyweight)
                    }
                    field("What would you like to achieve?", text: $goalDetails,
                          prompt: "Your goals and what matters most", multiline: true)
                }
                .tint(Color.fwbWorkoutAccent)
                .fwbCard()

                VStack(alignment: .leading, spacing: 14) {
                    Text("Movement needs").font(FWBFont.title3.weight(.bold))
                    field("Current pain or injuries", text: $injuries, prompt: "Describe any pain or injury", multiline: true)
                    field("Movements to avoid", text: $avoidMovements,
                          prompt: "Separate exercise or movement names with commas", multiline: true)
                    field("Weak areas to strengthen", text: $weaknesses,
                          prompt: "For example: core, glutes, shoulders", multiline: true)
                    Text("A current injury needs individual review before following an app-generated workout plan.")
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                }
                .fwbCard()

                VStack(alignment: .leading, spacing: 14) {
                    Text("Find your macro target").font(FWBFont.title3.weight(.bold))
                    Text("Answer these questions to estimate a starting calorie and macro target.")
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                    Text("Goal").font(FWBFont.subheadline.weight(.semibold))
                    Picker("Goal", selection: $nutritionGoal) {
                        ForEach(NutritionGoal.allCases) { Text($0.title).tag($0) }
                    }
                    numberField("Age", text: $age, prompt: "Age")
                    Text("Sex").font(FWBFont.subheadline.weight(.semibold))
                    Picker("Sex", selection: $sex) {
                        Text("Select").tag(NutritionSex?.none)
                        ForEach(NutritionSex.allCases) { Text($0.title).tag(Optional($0)) }
                    }
                    HStack(spacing: 10) {
                        numberField("Height · ft", text: $heightFeet, prompt: "ft")
                        numberField("Height · in", text: $heightInches, prompt: "in")
                    }
                    numberField("Current weight · lb", text: $currentWeight, prompt: "lb", decimal: true)
                    HStack {
                        Text("Workouts per week").font(FWBFont.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(daysPerWeek) days").foregroundStyle(Color.fwbWorkoutAccent)
                    }
                    Text("Daily movement").font(FWBFont.subheadline.weight(.semibold))
                    Picker("Daily movement", selection: $dailyMovement) {
                        ForEach(DailyMovement.allCases) { Text($0.title).tag($0) }
                    }
                    Text("Training intensity").font(FWBFont.subheadline.weight(.semibold))
                    Picker("Training intensity", selection: $trainingIntensity) {
                        ForEach(TrainingIntensity.allCases) { Text($0.title).tag($0) }
                    }
                    if let macroPlan {
                        Text("Starting target · \(macroPlan.calories) · \(macroPlan.protein) protein · \(macroPlan.carbs) carbs · \(macroPlan.fat) fat")
                            .font(FWBFont.footnote.weight(.semibold))
                            .foregroundStyle(Color.fwbWorkoutAccent)
                            .accessibilityIdentifier("workout.planHelp.macroPreview")
                    }
                }
                .tint(Color.fwbWorkoutAccent)
                .fwbCard()

                if let status {
                    Text(status)
                        .font(FWBFont.subheadline)
                        .foregroundStyle(isError ? Color.fwbRed : Color.fwbWorkoutAccent)
                        .accessibilityIdentifier("workout.planHelp.status")
                }
                Button {
                    Task { await sendToCoach() }
                } label: {
                    Label("1:1 and online training clients only: submit for Benjamin to review", systemImage: "paperplane")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(FWBSecondaryButtonStyle(accent: .fwbWorkoutAccent))
                .disabled(isWorking || !canSubmitForReview)
                .accessibilityIdentifier("workout.planHelp.coach")

                if !canSubmitForReview {
                    Text("Coach review is available only for 1:1 and online training clients.")
                        .font(FWBFont.footnote)
                        .foregroundStyle(Color.fwbMuted)
                }

                Button {
                    Task { await generatePlan() }
                } label: {
                    Label("App access: generate plan and macros", systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(FWBPrimaryButtonStyle(fill: .fwbWorkoutAccent, ink: .fwbWorkoutAccentInk))
                .disabled(isWorking)
                .accessibilityIdentifier("workout.planHelp.generate")

                if firstLoginMode && firstIntakeSaved {
                    Button("Continue to app") { onFirstLoginComplete?() }
                        .buttonStyle(FWBSecondaryButtonStyle(accent: .fwbWorkoutAccent))
                }

                if let savedProgram {
                    NavigationLink {
                        WorkoutProgramDetailView(
                            program: savedProgram, clientEmail: clientEmail,
                            initiallySaved: true, approvedExercises: allowedExercises
                        )
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(savedProgram.title).font(FWBFont.headline.weight(.bold))
                                Text("Saved workout plan · \(savedProgram.sessions.count) sessions")
                                    .font(FWBFont.footnote)
                                    .foregroundStyle(Color.fwbMuted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundStyle(Color.fwbWorkoutAccent)
                        }
                        .fwbCard()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("workout.planHelp.result")
                }
            }
            .padding(FWBLayout.pagePadding)
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .navigationTitle("Workout plan help")
        .navigationBarTitleDisplayMode(.inline)
        .task { await libraryStore.loadIfNeeded() }
        .task(id: programStore.program?.id) {
            if name.isEmpty { name = programStore.program?.clientName == "Client" ? "" : programStore.program?.clientName ?? "" }
            if isBetaTester { requestedMembership = "app_access_only" }
        }
    }

    private func field(_ label: String, text: Binding<String>, prompt: String, multiline: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(FWBFont.subheadline.weight(.semibold))
            TextField(prompt, text: text, axis: multiline ? .vertical : .horizontal)
                .lineLimit(multiline ? 2...5 : 1...1)
                .textFieldStyle(FWBTextFieldStyle())
        }
    }

    private func numberField(_ label: String, text: Binding<String>, prompt: String, decimal: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(FWBFont.subheadline.weight(.semibold))
            TextField(prompt, text: text)
                .keyboardType(decimal ? .decimalPad : .numberPad)
                .textFieldStyle(FWBTextFieldStyle())
        }
    }

    private var canSubmitForReview: Bool {
        if firstLoginMode { return !isBetaTester && requestedMembership != "app_access_only" }
        guard let program = programStore.program,
              program.clientEmail.caseInsensitiveCompare(clientEmail) == .orderedSame else { return false }
        return program.accountType == "client"
            && ["personal_training", "online_training"].contains(program.membershipType)
    }

    private var isBetaTester: Bool { programStore.program?.accountType == "beta_tester" }

    private var heightInput: String {
        "\(heightFeet.trimmingCharacters(in: .whitespacesAndNewlines))'\(heightInches.trimmingCharacters(in: .whitespacesAndNewlines))\""
    }

    private var macroPlan: NutritionPlan? {
        try? NutritionCalculator.calculate(NutritionCalculatorInput(
            goal: nutritionGoal, age: age, sex: sex, height: heightInput,
            currentWeight: currentWeight, workoutsPerWeek: daysPerWeek,
            dailyMovement: dailyMovement, trainingIntensity: trainingIntensity
        ))
    }

    private func intakeAnswers(for macroPlan: NutritionPlan) -> [String: String] {
        let equipmentKey = equipment == .fullGym ? "full_gym" : equipment == .bodyweight ? "bodyweight" : "dumbbell"
        let fields = [
            "fitness_goals": "\(goal.title): \(goalDetails.trimmingCharacters(in: .whitespacesAndNewlines))",
            "training_frequency": String(daysPerWeek),
            "training_experience": experience.rawValue,
            "training_minutes": String(minutes),
            "training_equipment": equipmentKey,
            "pain_or_injuries": injuries,
            "avoid_movements": avoidMovements,
            "strengthen_weaknesses": weaknesses,
            "nutrition_goal": nutritionGoal.rawValue,
            "nutrition_age": age,
            "nutrition_sex": sex?.rawValue ?? "",
            "nutrition_height": macroPlan.height,
            "nutrition_weight": macroPlan.currentWeight,
            "nutrition_movement": dailyMovement.rawValue,
            "nutrition_intensity": trainingIntensity.rawValue,
            "macro_calories": macroPlan.calories.components(separatedBy: " ").first ?? "",
            "macro_protein": macroPlan.protein.replacingOccurrences(of: "g", with: ""),
            "macro_carbs": macroPlan.carbs.replacingOccurrences(of: "g", with: ""),
            "macro_fat": macroPlan.fat.replacingOccurrences(of: "g", with: "")
        ]
        return fields.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.value.isEmpty }
    }

    private var allowedExercises: [ApprovedExercise] {
        let blockedTerms = avoidMovements.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { $0.count >= 3 }
        return libraryStore.exercises.filter { exercise in
            let searchable = "\(exercise.name) \(exercise.movementPattern)".lowercased()
            return !blockedTerms.contains { searchable.contains($0) }
        }
    }

    private func validationMessage() -> String? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, trimmedName.utf16.count <= 200 else { return "Enter your name (up to 200 characters)." }
        if firstLoginMode {
            guard let feet = Int(heightFeet), let inches = Int(heightInches),
                  (0...11).contains(inches), (48...96).contains(feet * 12 + inches) else {
                return "Enter a height from 4 ft 0 in to 8 ft 0 in."
            }
        }
        guard !goalDetails.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Tell us what you would like to achieve."
        }
        for (value, limit) in [(goalDetails, 3900), (injuries, 4000),
                               (avoidMovements, 2000), (weaknesses, 2000)] {
            if value.utf16.count > limit { return "Please shorten one of your answers." }
        }
        return nil
    }

    @MainActor
    private func sendToCoach() async {
        guard canSubmitForReview else { setStatus("Coach review is available only for 1:1 and online training clients.", error: true); return }
        if let error = validationMessage() { setStatus(error, error: true); return }
        guard let macroPlan else { setStatus("Complete the macro target questions before submitting.", error: true); return }
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        setStatus("Sending your answers to Benjamin…")
        do {
            if firstLoginMode {
                try await submitFirstLoginIntake(macroPlan: macroPlan)
                setStatus("Your answers were sent to Benjamin. Coaching access is pending his confirmation.")
                onFirstLoginComplete?()
                return
            }
            let client = AppConfiguration.supabase
            let session = try await client.auth.session
            guard session.user.email?.lowercased() == clientEmail.lowercased() else { throw IntakeError.accountChanged }
            var answers = intakeAnswers(for: macroPlan)
            answers["service_interest"] = "Online coaching"
            answers["request_type"] = "workout_plan_review"
            let response: SubmissionResponse = try await client.functions.invoke(
                "submit-fitness-questionnaire",
                options: FunctionInvokeOptions(body: Submission(
                    submission_id: UUID().uuidString,
                    email: clientEmail.lowercased(),
                    name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                    answers: answers
                ))
            )
            if let error = response.error { setStatus(error, error: true); return }
            setStatus("Your answers were sent to Benjamin for review.")
        } catch {
            setStatus("Your answers could not be sent. Check your connection and try again.", error: true)
        }
    }

    @MainActor
    private func generatePlan() async {
        if let error = validationMessage() { setStatus(error, error: true); return }
        guard let macroPlan else { setStatus("Complete the macro target questions before generating.", error: true); return }
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        setStatus("Building your weekly plan…")
        if firstLoginMode && !firstIntakeSaved {
            guard requestedMembership == "app_access_only" else {
                setStatus("Choose app access to generate a plan, or send your answers for coaching review.", error: true)
                return
            }
            do {
                try await submitFirstLoginIntake(macroPlan: macroPlan)
            } catch {
                setStatus("Your questionnaire could not be saved. Check your connection and try again.", error: true)
                return
            }
        }
        guard injuries.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if firstLoginMode {
                guard let program = programStore.program,
                      await programStore.saveNutritionPlan(programID: program.id, plan: macroPlan) else {
                    setStatus("Your answers are saved, but your macro target could not be saved. Retry from Nutrition.", error: true)
                    return
                }
                setStatus("Your answers and macro target are saved. Ask Benjamin to review your injury before following a generated plan.")
            } else {
                setStatus("For current pain or injury, send your answers to Benjamin for review.", error: true)
            }
            return
        }
        await libraryStore.loadIfNeeded()
        let approved = allowedExercises
        guard !approved.isEmpty else {
            setStatus("Approved exercises are unavailable. Try again after the library loads.", error: true)
            return
        }
        do {
            var answers = WorkoutProgramAnswers()
            answers.daysPerWeek = daysPerWeek
            answers.goal = goal
            answers.focus = focus
            answers.experience = experience
            answers.minutes = minutes
            answers.equipment = equipment == .dumbbell ? [.dumbbell, .bench] : [equipment]
            answers.goalDetails = goalDetails.trimmingCharacters(in: .whitespacesAndNewlines)
            answers.avoidMovements = avoidMovements.trimmingCharacters(in: .whitespacesAndNewlines)
            answers.strengthenWeaknesses = weaknesses.trimmingCharacters(in: .whitespacesAndNewlines)
            answers.macroCalories = Int(macroPlan.calories.components(separatedBy: " ").first ?? "")
            answers.macroProtein = Int(macroPlan.protein.replacingOccurrences(of: "g", with: ""))
            answers.macroCarbs = Int(macroPlan.carbs.replacingOccurrences(of: "g", with: ""))
            answers.macroFat = Int(macroPlan.fat.replacingOccurrences(of: "g", with: ""))
            let program = try WorkoutProgramGenerator.generate(answers: answers, library: approved)
            guard let activeProgram = programStore.program,
                  activeProgram.clientEmail.caseInsensitiveCompare(clientEmail) == .orderedSame else {
                setStatus("Your active client program is unavailable. Refresh Workouts and try again.", error: true)
                return
            }
            guard await programStore.saveNutritionPlan(programID: activeProgram.id, plan: macroPlan) else {
                setStatus("Your macro targets could not be saved. Refresh and try again.", error: true)
                return
            }
            try GeneratedWorkoutProgramStore().save(program, clientEmail: clientEmail)
            try? await WorkoutCloudSync.shared.syncPlans(email: clientEmail)
            savedProgram = program
            setStatus("Your weekly workout plan and macro targets are ready and saved.")
            if firstLoginMode { onFirstLoginComplete?() }
        } catch {
            setStatus(error.localizedDescription, error: true)
        }
    }

    @MainActor
    private func submitFirstLoginIntake(macroPlan: NutritionPlan) async throws {
        guard let program = programStore.program,
              program.clientEmail.caseInsensitiveCompare(clientEmail) == .orderedSame else {
            throw IntakeError.accountChanged
        }
        let session = try await AppConfiguration.supabase.auth.session
        guard session.user.email?.caseInsensitiveCompare(clientEmail) == .orderedSame else {
            throw IntakeError.accountChanged
        }
        var answers = intakeAnswers(for: macroPlan)
        answers["request_type"] = "first_login_intake"
        answers["membership_requested_type"] = isBetaTester ? "app_access_only" : requestedMembership
        answers["service_interest"] = requestedMembership == "app_access_only"
            ? "App access only" : "Training membership confirmation"
        let response: SubmissionResponse = try await AppConfiguration.supabase.functions.invoke(
            "submit-fitness-questionnaire",
            options: FunctionInvokeOptions(body: Submission(
                submission_id: UUID().uuidString,
                email: clientEmail.lowercased(),
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                answers: answers
            ))
        )
        if response.error != nil || response.firstLoginQuestionnaireCompletedAt == nil {
            throw IntakeError.saveFailed
        }
        firstIntakeSaved = true
    }

    private func setStatus(_ value: String, error: Bool = false) {
        status = value
        isError = error
    }

    private enum IntakeError: Error { case accountChanged, saveFailed }
}
