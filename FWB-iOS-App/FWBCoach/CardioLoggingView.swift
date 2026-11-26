import SwiftUI

enum HIITWorkoutLog {
    static let templateID = ContinuitySync.stableUUID(namespace: "fwb-quick-workout", name: "hiit")

    static func exercise(for summary: FWBHIITSummary) -> Exercise {
        Exercise(code: "CARDIO", name: summary.plan.workoutType.exerciseName)
    }

    static func draft(for summary: FWBHIITSummary) -> WorkoutSetDraft {
        let plan = summary.plan
        let notes = CardioLogCodec.buildNotes(
            calories: "", notes: summary.completedRounds < plan.rounds ? "Planned rounds: \(plan.rounds)" : "",
            mode: "intervals", workSeconds: String(plan.workSeconds), restSeconds: String(plan.restSeconds),
            rounds: String(summary.completedRounds), stations: plan.movements.joined(separator: "\n")
        )
        return WorkoutSetDraft(
            id: ContinuitySync.stableUUID(namespace: "gruntr-hiit-cardio-set", name: summary.id.uuidString.lowercased()),
            exercise: exercise(for: summary), setNumber: 1, weight: "", reps: "", duration: String(summary.elapsedSeconds),
            notes: notes, isCompleted: true, setType: .timed
        )
    }
}

private enum CardioLogFocus: Hashable {
    case type
    case duration
    case distance
    case calories
    case heartRate
    case notes
}

struct CardioLoggingView<WorkoutSelector: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let clientEmail: String
    let workoutSelector: WorkoutSelector

    @StateObject private var logStore = WorkoutLogStore()
    @StateObject private var achievementHistoryStore = WorkoutHistoryStore()
    @ObservedObject private var offlineSyncStore = WorkoutOfflineSyncStore.shared
    @AppStorage("workoutPraiseHapticsEnabled") private var workoutPraiseHapticsEnabled = true
    @AppStorage("weeklyWorkoutGoal") private var weeklyWorkoutGoal = 3
    @State private var entryDate = Date()
    @State private var cardioType = "Cardio"
    @State private var showsCustomCardioType = false
    @State private var duration = ""
    @State private var distance = ""
    @State private var calories = ""
    @State private var heartRate = ""
    @State private var effort = ""
    @State private var cardioMode = "steady"
    @State private var workSeconds = "40"
    @State private var restSeconds = "20"
    @State private var rounds = "6"
    @State private var stationNames = ""
    @State private var amrapCap = "20"
    @State private var amrapRounds = ""
    @State private var amrapReps = ""
    @State private var hybridSegments = ""
    @State private var hybridSplitSeconds: [Int] = []
    @State private var timerStartedAt: Date?
    @State private var timerElapsedBeforePause: TimeInterval = 0
    @State private var timerNow = Date()
    @State private var notes = ""
    @State private var sessionID = UUID()
    @State private var setID = UUID()
    @State private var baseRemoteUpdatedAt: Date?
    @State private var didLoadSession = false
    @State private var restoredPersistenceToken: String?
    @State private var isFinishing = false
    @State private var completionCelebration: WorkoutCelebration?
    @FocusState private var focusedField: CardioLogFocus?

    private let workoutTitle = "Cardio"
    private let cardioTypes = ["Walk", "Run", "Bike", "Elliptical", "Stair climber", "Rowing", "Swimming", "Air bike", "Jump rope", "HIIT", "CrossFit", "Hybrid race"]
    private let hybridPresetStations = ["SkiErg", "Sled push", "Sled pull", "Burpee broad jumps", "Rowing", "Farmers carry", "Sandbag lunges", "Wall balls"]
    private var numberColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 10),
            count: dynamicTypeSize.isAccessibilitySize ? 1 : 2
        )
    }

    init(
        clientEmail: String,
        @ViewBuilder workoutSelector: () -> WorkoutSelector
    ) {
        self.clientEmail = clientEmail
        self.workoutSelector = workoutSelector()
    }

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    workoutSelector
                        .padding(.horizontal, -20)

                    CardioHeader()
                    dateCard
                    cardioForm
                    CardioInstructionsCard()
                    statusMessage
                    actionButtons
                }
                .padding(20)
                .padding(.bottom, 22)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedField = nil }
            }
        }
        .task(id: dateString) {
            await loadSavedCardio()
        }
        .task(id: persistenceTaskID) {
            guard didLoadSession,
                  persistenceToken != restoredPersistenceToken else { return }
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }

            if hasDraftEntry {
                await offlineSyncStore.persistDraft(
                    email: clientEmail,
                    sessionID: sessionID,
                    workoutTemplateID: ContinuitySync.stableUUID(namespace: "fwb-quick-workout", name: "cardio"),
                    workoutTitle: workoutTitle,
                    entryDate: dateString,
                    exercises: [cardioExercise],
                    drafts: [cardioDraft],
                    baseRemoteUpdatedAt: baseRemoteUpdatedAt
                )
            } else {
                await offlineSyncStore.discardDraft(
                    email: clientEmail,
                    workoutTitle: workoutTitle,
                    entryDate: dateString
                )
            }
        }
        .task {
            await achievementHistoryStore.loadIfNeeded(email: clientEmail)
        }
        .task(id: timerStartedAt) {
            while timerStartedAt != nil && !Task.isCancelled {
                timerNow = Date()
                if let total = activeTimerTotalSeconds, timerElapsed >= Double(total) {
                    timerElapsedBeforePause = Double(total)
                    timerStartedAt = nil
                    if duration.isEmpty { duration = Self.minutesString(Double(total) / 60) }
                    break
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        .sheet(item: $completionCelebration) { celebration in
            WorkoutCelebrationView(celebration: celebration)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
        }
    }

    private var dateCard: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 14) {
                    cardioDatePicker
                    cardioWebSyncLabel
                }
            } else {
                HStack(spacing: 12) {
                    cardioDatePicker
                    Spacer(minLength: 8)
                    cardioWebSyncLabel
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
    }

    private var cardioDatePicker: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Date")
                .font(FWBFont.footnote.weight(.bold))
                .foregroundStyle(Color.fwbMuted)
            DatePicker("Date", selection: $entryDate, in: ...Date(), displayedComponents: .date)
                .labelsHidden()
                .tint(Color.fwbLime)
        }
    }

    private var cardioWebSyncLabel: some View {
        Label("WEB SYNC", systemImage: "arrow.triangle.2.circlepath")
            .font(FWBFont.footnote.weight(.bold))
            .foregroundStyle(Color.fwbLime)
    }

    private var cardioForm: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text("Activity")
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbLime)

                Menu {
                    ForEach(cardioTypes, id: \.self) { type in
                        Button {
                            cardioType = type
                            showsCustomCardioType = false
                            focusedField = nil
                        } label: {
                            if cardioType.caseInsensitiveCompare(type) == .orderedSame {
                                Label(displayCardioType(type), systemImage: "checkmark")
                            } else {
                                Text(displayCardioType(type))
                            }
                        }
                    }
                    Button("Other") {
                        if cardioType == "Cardio" || cardioTypes.contains(where: {
                            $0.caseInsensitiveCompare(cardioType) == .orderedSame
                        }) {
                            cardioType = ""
                        }
                        showsCustomCardioType = true
                        focusedField = .type
                    }
                } label: {
                    HStack {
                        Text(cardioType == "Cardio" ? "Choose Activity" : (cardioType.isEmpty ? "Other" : displayCardioType(cardioType)))
                        Spacer()
                        Image(systemName: "chevron.down")
                            .foregroundStyle(Color.fwbLime)
                    }
                    .font(FWBFont.headline.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(minHeight: 50)
                    .background(Color.fwbSurface, in: Rectangle())
                    .overlay { Rectangle().stroke(Color.fwbLine, lineWidth: 1) }
                }
                .accessibilityLabel("Cardio type")
                .accessibilityValue(cardioType == "Cardio" ? "Choose Activity" : cardioType)
                .accessibilityIdentifier("cardio.type")

                if showsCustomCardioType || (cardioType != "Cardio" && !cardioTypes.contains(where: {
                    $0.caseInsensitiveCompare(cardioType) == .orderedSame
                })) {
                    TextField("Enter Activity", text: $cardioType)
                        .focused($focusedField, equals: .type)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .font(FWBFont.headline.weight(.bold))
                        .foregroundStyle(Color.fwbWarmWhite)
                        .tint(Color.fwbLime)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(minHeight: 50)
                        .background(Color.fwbSurface, in: Rectangle())
                        .overlay { Rectangle().stroke(Color.fwbLine, lineWidth: 1) }
                        .accessibilityLabel("Custom cardio activity")
                        .accessibilityIdentifier("cardio.customType")
                }
            }

            CardioPreviousResultView(
                result: previousCardioResult,
                isLoading: achievementHistoryStore.state == .idle
                    || achievementHistoryStore.state == .loading
            )

            VStack(alignment: .leading, spacing: 8) {
                Text("Format")
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                Picker("Cardio format", selection: $cardioMode) {
                    Text("Steady cardio").tag("steady")
                    Text("Intervals / HIIT").tag("intervals")
                    Text("AMRAP").tag("amrap")
                    Text("Hybrid race").tag("hybrid")
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("cardio.mode")
            }
            .onChange(of: cardioMode) { _, newValue in
                resetIntervalTimer()
                if newValue != "hybrid" { resetHybridTimer() }
            }

            LazyVGrid(columns: numberColumns, alignment: .leading, spacing: 12) {
                CardioNumberField(
                    title: "DURATION",
                    value: $duration,
                    placeholder: "Minutes",
                    suffix: "min",
                    keyboardType: .decimalPad
                )
                .focused($focusedField, equals: .duration)
                .accessibilityIdentifier("cardio.duration")

                CardioNumberField(
                    title: "DISTANCE",
                    value: $distance,
                    placeholder: "Optional",
                    suffix: "mi",
                    keyboardType: .decimalPad
                )
                .focused($focusedField, equals: .distance)
                .accessibilityIdentifier("cardio.distance")

                CardioNumberField(
                    title: "CALORIES",
                    value: $calories,
                    placeholder: "Optional",
                    suffix: "cal",
                    keyboardType: .numberPad
                )
                .focused($focusedField, equals: .calories)
                .accessibilityIdentifier("cardio.calories")

                CardioNumberField(
                    title: "AVERAGE HEART RATE",
                    value: $heartRate,
                    placeholder: "Optional",
                    suffix: "bpm",
                    keyboardType: .numberPad
                )
                .focused($focusedField, equals: .heartRate)
                .accessibilityIdentifier("cardio.heartRate")
            }

            if let paceText {
                Label(paceText, systemImage: "speedometer")
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbLime)
                    .accessibilityIdentifier("cardio.pace")
            }

            Picker("Effort", selection: $effort) {
                Text("Effort · optional").tag("")
                ForEach(1...10, id: \.self) { rating in
                    Text("Effort \(rating) / 10").tag(String(rating))
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("cardio.effort")

            if cardioMode == "intervals" {
                intervalCard
            } else if cardioMode == "amrap" {
                amrapCard
            } else if cardioMode == "hybrid" {
                hybridCard
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("Notes")
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                TextField("Pace, incline, intensity, or how it felt", text: $notes, axis: .vertical)
                    .focused($focusedField, equals: .notes)
                    .lineLimit(3...6)
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbWarmWhite)
                    .tint(Color.fwbLime)
                    .padding(14)
                    .background(Color.fwbSurface, in: Rectangle())
                    .overlay { Rectangle().stroke(Color.fwbLine, lineWidth: 1) }
                    .accessibilityLabel("Cardio notes")
                    .accessibilityIdentifier("cardio.notes")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
    }

    private var intervalCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("TIMED INTERVALS")
                .font(FWBFont.footnote.weight(.bold))
                .tracking(0.8)
                .foregroundStyle(Color.fwbLime)
            VStack(alignment: .leading, spacing: 7) {
                Text("MOVEMENTS IN EACH ROUND")
                    .font(FWBFont.footnote.weight(.bold))
                    .foregroundStyle(Color.fwbMuted)
                TextField("One per line, e.g. Air bike, Burpees, Mountain climbers", text: $stationNames, axis: .vertical)
                    .lineLimit(3...6)
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbWarmWhite)
                    .tint(Color.fwbLime)
                    .padding(12)
                    .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityIdentifier("cardio.stations")
                Text("Optional. Leave blank to time the activity above. Rest starts after the last movement.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
            .onChange(of: stationNames) { _, _ in resetIntervalTimer() }
            LazyVGrid(columns: numberColumns, spacing: 10) {
                CardioNumberField(title: "WORK", value: $workSeconds, placeholder: "Seconds", suffix: "sec", keyboardType: .numberPad)
                    .accessibilityIdentifier("cardio.workSeconds")
                CardioNumberField(title: "REST", value: $restSeconds, placeholder: "Seconds", suffix: "sec", keyboardType: .numberPad)
                    .accessibilityIdentifier("cardio.restSeconds")
                CardioNumberField(title: "ROUNDS", value: $rounds, placeholder: "Rounds", suffix: "", keyboardType: .numberPad)
                    .accessibilityIdentifier("cardio.rounds")
            }
            .onChange(of: workSeconds) { _, _ in resetIntervalTimer() }
            .onChange(of: restSeconds) { _, _ in resetIntervalTimer() }
            .onChange(of: rounds) { _, _ in resetIntervalTimer() }

            if let total = intervalTotalSeconds {
                Text("Planned time: \(Self.minutesString(Double(total) / 60)) min · rest after each round except the last")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
            Text(intervalStatus)
                .font(FWBFont.subheadline.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
                .accessibilityIdentifier("cardio.intervalStatus")
            HStack(spacing: 10) {
                Button(timerStartedAt == nil
                    ? (intervalTotalSeconds.map { timerElapsedBeforePause >= Double($0) } == true
                        ? "Restart timer" : (timerElapsedBeforePause > 0 ? "Resume timer" : "Start timer"))
                    : "Pause timer") {
                    toggleIntervalTimer()
                }
                .buttonStyle(FWBSecondaryButtonStyle())
                .disabled(intervalTotalSeconds == nil)
                .accessibilityIdentifier("cardio.intervalToggle")
                Button("Reset") { resetIntervalTimer() }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    .accessibilityIdentifier("cardio.intervalReset")
            }
        }
        .padding(14)
        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 14))
    }

    private var amrapCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("AMRAP")
                .font(FWBFont.footnote.weight(.bold))
                .tracking(0.8)
                .foregroundStyle(Color.fwbLime)
            LazyVGrid(columns: numberColumns, spacing: 10) {
                CardioNumberField(title: "TIME CAP", value: $amrapCap, placeholder: "Minutes", suffix: "min", keyboardType: .numberPad)
                CardioNumberField(title: "ROUNDS COMPLETED", value: $amrapRounds, placeholder: "0", suffix: "", keyboardType: .numberPad)
                CardioNumberField(title: "EXTRA REPS", value: $amrapReps, placeholder: "Optional", suffix: "", keyboardType: .numberPad)
            }
            .onChange(of: amrapCap) { _, _ in resetIntervalTimer() }
            Text(intervalStatus)
                .font(FWBFont.subheadline.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
            HStack(spacing: 10) {
                Button(timerStartedAt == nil
                    ? (activeTimerTotalSeconds.map { timerElapsedBeforePause >= Double($0) } == true
                        ? "Restart timer" : (timerElapsedBeforePause > 0 ? "Resume timer" : "Start timer"))
                    : "Pause timer") { toggleIntervalTimer() }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    .disabled(activeTimerTotalSeconds == nil)
                Button("Reset") { resetIntervalTimer() }
                    .buttonStyle(FWBSecondaryButtonStyle())
            }
        }
        .padding(14)
        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 14))
    }

    private var hybridCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("HYBRID RACE")
                .font(FWBFont.footnote.weight(.bold))
                .tracking(0.8)
                .foregroundStyle(Color.fwbLime)
            TextField("One run or station per line", text: Binding(
                get: { hybridSegments },
                set: { hybridSegments = $0; resetHybridTimer() }
            ), axis: .vertical)
                .lineLimit(4...8)
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbWarmWhite)
                .tint(Color.fwbLime)
                .padding(12)
                .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityIdentifier("cardio.hybridSegments")
                .disabled(timerStartedAt != nil)
            Button("Use 8-run / 8-station sample") {
                resetHybridTimer()
                hybridSegments = hybridPresetStations.map { "Run 1 km\n\($0)" }.joined(separator: "\n")
            }
            .buttonStyle(FWBSecondaryButtonStyle())
            Text(hybridStatus)
                .font(FWBFont.subheadline.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
            if !hybridSplitSeconds.isEmpty {
                Text(hybridSplitSummary)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            }
            HStack(spacing: 10) {
                Button(timerStartedAt == nil ? (hybridSplitSeconds.count >= hybridSegmentList.count && !hybridSplitSeconds.isEmpty
                    ? "Restart stopwatch" : (timerElapsedBeforePause > 0 ? "Resume stopwatch" : "Start stopwatch"))
                    : "Pause stopwatch") { toggleHybridTimer() }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    .disabled(hybridSegmentList.isEmpty || hybridSegmentList.count > 20)
                Button("Complete segment") { completeHybridSegment() }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    .disabled(timerStartedAt == nil || hybridSplitSeconds.count >= hybridSegmentList.count)
                Button("Reset") { resetHybridTimer() }
                    .buttonStyle(FWBSecondaryButtonStyle())
            }
        }
        .padding(14)
        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private var statusMessage: some View {
        switch offlineSyncStore.state {
        case .restoring:
            CardioStatusBanner(text: "Checking for recovered cardio…", icon: "arrow.clockwise", color: .fwbMuted)
        case .restored:
            CardioStatusBanner(text: "Recovered your unsaved cardio from this iPhone.", icon: "clock.arrow.circlepath", color: .fwbLime)
        case .restoredFromWeb:
            CardioStatusBanner(text: "Continued your newer cardio draft from the web app.", icon: "laptopcomputer.and.iphone", color: .fwbLime)
        case .draftSaved:
            CardioStatusBanner(text: "Cardio draft saved on this iPhone.", icon: "iphone.and.arrow.forward", color: .fwbMuted)
        case .syncing:
            CardioStatusBanner(text: "Syncing cardio with the web app…", icon: "arrow.triangle.2.circlepath", color: .fwbLime)
        case .synced:
            CardioStatusBanner(
                text: "Cardio finished and synced with the web app.",
                icon: "checkmark.circle.fill",
                color: .fwbLime
            )
        case .conflictResolved(let count):
            CardioStatusBanner(
                text: count == 1
                    ? "A newer web change was kept while your cardio updates synced."
                    : "\(count) newer web changes were kept while your cardio updates synced.",
                icon: "arrow.triangle.branch",
                color: .fwbLime
            )
        case .queued(let count):
            CardioStatusBanner(
                text: count == 1
                    ? "Saved on this iPhone. It will sync when you’re back online."
                    : "Saved on this iPhone. \(count) workouts will sync when you’re back online.",
                icon: "icloud.slash",
                color: .fwbLime
            )
        case .failed(let message):
            CardioStatusBanner(text: message, icon: "exclamationmark.triangle.fill", color: .fwbRed)
        case .idle:
            switch logStore.state {
            case .loading:
                CardioStatusBanner(text: "Loading saved cardio…", icon: "arrow.clockwise", color: .fwbMuted)
            case .failed(let message):
                CardioStatusBanner(text: message, icon: "exclamationmark.triangle.fill", color: .fwbRed)
            case .idle, .ready, .saving, .saved:
                EmptyView()
            }
        }
    }

    private var actionButtons: some View {
        Button {
            finishWorkout(difficultyRating: nil)
        } label: {
            Label(
                isFinishing ? "Finishing…" : "Save & Finish Cardio",
                systemImage: "checkmark"
            )
        }
        .buttonStyle(FWBPrimaryButtonStyle())
        .disabled(!canSave || isSaving)
        .accessibilityIdentifier("cardio.finish")
    }

    private var cardioExercise: Exercise {
        Exercise(
            code: "CARDIO",
            name: normalizedCardioType,
            prescription: cardioMode == "steady" ? "Duration, distance, and cardio metrics" : "\(cardioMode.capitalized) cardio and metrics",
            instructions: [
                "Start easy and build gradually into the effort you planned.",
                "Use a pace you can control without changing your natural movement.",
                "Ease down at the end and record how the session felt."
            ]
        )
    }

    private var cardioDraft: WorkoutSetDraft {
        WorkoutSetDraft(
            id: setID,
            exercise: cardioExercise,
            setNumber: 1,
            weight: duration,
            reps: distance,
            notes: CardioLogCodec.buildNotes(calories: calories, notes: notes,
                heartRate: heartRate, effort: effort, mode: cardioMode,
                workSeconds: workSeconds, restSeconds: restSeconds, rounds: rounds,
                stations: stationNames, amrapCap: amrapCap, amrapRounds: amrapRounds, amrapReps: amrapReps,
                hybridSegments: hybridSegments, hybridSplits: hybridSplitSeconds.map(String.init).joined(separator: " | ")),
            isCompleted: canSave
        )
    }

    private var normalizedCardioType: String {
        let trimmed = cardioType.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Cardio" : trimmed
    }

    private func displayCardioType(_ type: String) -> String {
        ["HIIT", "CrossFit"].contains(type) ? type : type.capitalized
    }

    private var previousCardioResult: PreviousWorkoutResult? {
        PreviousWorkoutResults.cardio(
            named: normalizedCardioType,
            before: dateString,
            in: achievementHistoryStore.sessions
        )
    }

    private var canSave: Bool {
        guard let minutes = Double(duration), minutes > 0, minutes.isFinite,
              distance.isEmpty || (Double(distance).map { $0 >= 0 && $0.isFinite } ?? false),
              calories.isEmpty || (Double(calories).map { $0 >= 0 && $0.isFinite } ?? false),
              heartRate.isEmpty || (Int(heartRate).map { (30...250).contains($0) } ?? false),
              effort.isEmpty || (Int(effort).map { (1...10).contains($0) } ?? false) else { return false }
        let formatValid: Bool
        switch cardioMode {
        case "intervals": formatValid = intervalTotalSeconds != nil
        case "amrap":
            formatValid = (Int(amrapCap).map { (1...600).contains($0) } ?? false)
                && (amrapRounds.isEmpty || (Int(amrapRounds).map { $0 >= 0 } ?? false))
                && (amrapReps.isEmpty || (Int(amrapReps).map { $0 >= 0 } ?? false))
        case "hybrid": formatValid = !hybridSegmentList.isEmpty && hybridSegmentList.count <= 20
        default: formatValid = true
        }
        return formatValid && !isSaving
    }

    private var intervalTotalSeconds: Int? {
        CardioLogCodec.intervalTotalSeconds(work: workSeconds, rest: restSeconds, rounds: rounds,
            stationCount: stationList.count)
    }

    private var stationList: [String] {
        let names = stationNames.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return names.isEmpty ? [normalizedCardioType] : names
    }

    private var hybridSegmentList: [String] {
        hybridSegments.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private var activeTimerTotalSeconds: Int? {
        if cardioMode == "intervals" { return intervalTotalSeconds }
        if cardioMode == "amrap", let cap = Int(amrapCap), (1...600).contains(cap) { return cap * 60 }
        return nil
    }

    private var timerElapsed: TimeInterval {
        timerElapsedBeforePause + (timerStartedAt.map { timerNow.timeIntervalSince($0) } ?? 0)
    }

    private var intervalStatus: String {
        guard let total = activeTimerTotalSeconds else { return "Enter valid timer settings." }
        if timerElapsed >= Double(total) { return cardioMode == "amrap" ? "Time cap reached" : "Intervals complete" }
        if cardioMode == "amrap" {
            let remaining = max(0, Int(ceil(Double(total) - timerElapsed)))
            return "AMRAP · \(remaining / 60):\(String(format: "%02d", remaining % 60)) remaining"
        }
        guard
              let work = Int(workSeconds), let rest = Int(restSeconds), let count = Int(rounds) else {
            return "Enter work, rest, and rounds."
        }
        let roundWork = work * stationList.count
        let cycle = roundWork + rest
        let round = min(count, Int(timerElapsed) / cycle + 1)
        let elapsedInRound = timerElapsed - Double((round - 1) * cycle)
        let resting = elapsedInRound >= Double(roundWork)
        let stationIndex = min(stationList.count - 1, Int(elapsedInRound) / work)
        let remaining = max(0, Int(ceil(resting
            ? Double(cycle) - elapsedInRound
            : Double(work) - elapsedInRound.truncatingRemainder(dividingBy: Double(work)))))
        return "\(resting ? "Rest" : stationList[stationIndex]) · round \(round) of \(count) · \(remaining / 60):\(String(format: "%02d", remaining % 60))"
    }

    private var hybridStatus: String {
        guard !hybridSegmentList.isEmpty && hybridSegmentList.count <= 20 else { return "Enter 1–20 segments." }
        if hybridSplitSeconds.count >= hybridSegmentList.count { return "All segments complete" }
        let elapsed = max(0, Int(timerElapsed))
        return "Next: \(hybridSegmentList[hybridSplitSeconds.count]) · \(elapsed / 60):\(String(format: "%02d", elapsed % 60)) elapsed"
    }

    private var hybridSplitSummary: String {
        hybridSplitSeconds.enumerated().map { index, end in
            let seconds = end - (index == 0 ? 0 : hybridSplitSeconds[index - 1])
            return "\(hybridSegmentList.indices.contains(index) ? hybridSegmentList[index] : "Segment \(index + 1)"): \(seconds / 60):\(String(format: "%02d", seconds % 60))"
        }.joined(separator: " · ")
    }

    private var paceText: String? {
        guard let minutes = Double(duration), minutes > 0,
              let miles = Double(distance), miles > 0 else { return nil }
        let seconds = Int((minutes * 60 / miles).rounded())
        return "Average pace \(seconds / 60):\(String(format: "%02d", seconds % 60)) / mi"
    }

    private func toggleIntervalTimer() {
        guard let total = activeTimerTotalSeconds else { return }
        if let start = timerStartedAt {
            timerElapsedBeforePause += Date().timeIntervalSince(start)
            timerStartedAt = nil
        } else {
            if timerElapsedBeforePause >= Double(total) { timerElapsedBeforePause = 0 }
            timerNow = Date()
            timerStartedAt = timerNow
        }
    }

    private func resetIntervalTimer() {
        timerStartedAt = nil
        timerElapsedBeforePause = 0
        timerNow = Date()
    }

    private func toggleHybridTimer() {
        guard !hybridSegmentList.isEmpty && hybridSegmentList.count <= 20 else { return }
        if hybridSplitSeconds.count >= hybridSegmentList.count { resetHybridTimer() }
        if let start = timerStartedAt {
            timerElapsedBeforePause += Date().timeIntervalSince(start)
            timerStartedAt = nil
        } else {
            timerNow = Date()
            timerStartedAt = timerNow
        }
    }

    private func completeHybridSegment() {
        guard timerStartedAt != nil, hybridSplitSeconds.count < hybridSegmentList.count else { return }
        let elapsed = max((hybridSplitSeconds.last ?? 0) + 1, Int(timerElapsed.rounded()))
        hybridSplitSeconds.append(elapsed)
        if hybridSplitSeconds.count >= hybridSegmentList.count {
            timerElapsedBeforePause = Double(elapsed)
            timerStartedAt = nil
            if duration.isEmpty { duration = Self.minutesString(Double(elapsed) / 60) }
        }
    }

    private func resetHybridTimer() {
        resetIntervalTimer()
        hybridSplitSeconds = []
    }

    private static func minutesString(_ minutes: Double) -> String {
        let rounded = (minutes * 100).rounded() / 100
        return rounded.rounded() == rounded ? String(Int(rounded)) : String(rounded)
    }

    private var isSaving: Bool {
        offlineSyncStore.state == .syncing
    }

    private var hasDraftEntry: Bool {
        !duration.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !distance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !calories.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !heartRate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !effort.isEmpty
            || cardioMode != "steady"
            || !stationNames.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !amrapRounds.isEmpty || !amrapReps.isEmpty
            || !hybridSegments.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var dateString: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: entryDate)
    }

    private var persistenceTaskID: String {
        "\(didLoadSession)|\(dateString)|\(persistenceToken)"
    }

    private var persistenceToken: String {
        [normalizedCardioType, duration, distance, calories, heartRate, effort, cardioMode,
         workSeconds, restSeconds, rounds, stationNames, amrapCap, amrapRounds, amrapReps,
         hybridSegments, hybridSplitSeconds.map(String.init).joined(separator: ","), notes].joined(separator: "\u{1F}")
    }

    private func finishWorkout(difficultyRating: Int?) {
        focusedField = nil
        isFinishing = true
        let savedDate = dateString
        let savedSessionID = sessionID
        let savedDraft = cardioDraft
        let savedExercise = cardioExercise
        let savedCalories = Double(CardioLogCodec.parseNotes(savedDraft.notes).calories)
        let savedDistance = Double(savedDraft.reps)

        Task {
            let result = await offlineSyncStore.save(
                email: clientEmail,
                sessionID: savedSessionID,
                workoutTemplateID: ContinuitySync.stableUUID(namespace: "fwb-quick-workout", name: "cardio"),
                workoutTitle: workoutTitle,
                entryDate: savedDate,
                exercises: [savedExercise],
                drafts: [savedDraft],
                baseRemoteUpdatedAt: baseRemoteUpdatedAt,
                isFinished: true,
                difficultyRating: difficultyRating
            )
            isFinishing = false
            guard result == .synced || result == .queued else { return }
            var celebration = WorkoutPraiseEvaluator.cardio(
                clientEmail: clientEmail,
                cardioType: savedDraft.exerciseName,
                entryDate: savedDate,
                durationMinutes: savedDraft.weightValue,
                distanceMiles: savedDistance,
                calories: savedCalories,
                history: achievementHistoryStore.sessions,
                weeklyGoal: weeklyWorkoutGoal,
                sessionID: savedSessionID,
                historyIsComplete: achievementHistoryStore.hasCompleteHistory && offlineSyncStore.state == .synced,
                syncPending: result == .queued
            )
            celebration.analysis = WorkoutAnalysis.fromSavedDrafts(workoutTitle: savedDraft.exerciseName,
                entryDate: savedDate, sessionID: savedSessionID, drafts: [savedDraft])
            completionCelebration = celebration
            WorkoutPraiseHaptics.workoutComplete(isEnabled: workoutPraiseHapticsEnabled)

            await HealthKitWorkoutSyncStore.shared.saveCardioWorkoutIfAuthorized(
                type: normalizedCardioType,
                entryDate: entryDate,
                durationMinutes: Double(duration) ?? 0,
                distanceMiles: Double(distance),
                calories: Double(calories)
            )
        }
    }

    private func loadSavedCardio() async {
        didLoadSession = false
        restoredPersistenceToken = nil
        cardioType = "Cardio"
        duration = ""
        distance = ""
        calories = ""
        heartRate = ""
        effort = ""
        cardioMode = "steady"
        workSeconds = "40"
        restSeconds = "20"
        rounds = "6"
        stationNames = ""
        amrapCap = "20"
        amrapRounds = ""
        amrapReps = ""
        hybridSegments = ""
        hybridSplitSeconds = []
        resetIntervalTimer()
        notes = ""
        setID = UUID()

        let records = await logStore.load(
            email: clientEmail,
            workoutTitle: workoutTitle,
            entryDate: dateString
        )
        sessionID = logStore.remoteSessionID ?? UUID()
        baseRemoteUpdatedAt = logStore.baseRemoteUpdatedAt

        if let record = records.first(where: { $0.exerciseCode.uppercased() == "CARDIO" }) {
            setID = record.setID ?? setID
            apply(
                exerciseName: record.exerciseName,
                duration: Self.numberString(record.weightUsed),
                distance: record.reps.map(Self.numberString) ?? "",
                notes: record.notes
            )
        }

        if let recovered = await offlineSyncStore.restoreDraft(
            email: clientEmail,
            workoutTitle: workoutTitle,
            entryDate: dateString
        ), let set = recovered.sets.first(where: { $0.exerciseCode.uppercased() == "CARDIO" }) {
            sessionID = recovered.stableSessionID
            setID = set.stableID
            baseRemoteUpdatedAt = recovered.baseRemoteUpdatedAt ?? baseRemoteUpdatedAt
            apply(
                exerciseName: set.exerciseName,
                duration: set.weight,
                distance: set.reps,
                notes: set.notes
            )
            restoredPersistenceToken = persistenceToken
        }

        didLoadSession = true
    }

    private func apply(exerciseName: String, duration: String, distance: String, notes: String?) {
        let parsedNotes = CardioLogCodec.parseDetails(notes)
        cardioType = exerciseName.isEmpty ? "Cardio" : exerciseName
        self.duration = duration
        self.distance = distance
        calories = parsedNotes.calories
        heartRate = parsedNotes.heartRate
        effort = parsedNotes.effort
        cardioMode = parsedNotes.mode
        workSeconds = parsedNotes.workSeconds.isEmpty ? "40" : parsedNotes.workSeconds
        restSeconds = parsedNotes.restSeconds.isEmpty ? "20" : parsedNotes.restSeconds
        rounds = parsedNotes.rounds.isEmpty ? "6" : parsedNotes.rounds
        stationNames = parsedNotes.stations
        amrapCap = parsedNotes.amrapCap.isEmpty ? "20" : parsedNotes.amrapCap
        amrapRounds = parsedNotes.amrapRounds
        amrapReps = parsedNotes.amrapReps
        hybridSegments = parsedNotes.hybridSegments
        hybridSplitSeconds = parsedNotes.hybridSplits.components(separatedBy: " | ").compactMap(Int.init)
        self.notes = parsedNotes.notes
    }

    private static func numberString(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(value)
    }
}

private struct CardioPreviousResultView: View {
    let result: PreviousWorkoutResult?
    let isLoading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Text("Previous")
                    .font(FWBFont.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(Color.fwbLime)

                if let result {
                    Text(result.exerciseName.fwbTitleCased)
                        .font(FWBFont.caption2.weight(.bold))
                        .foregroundStyle(Color.fwbWarmWhite)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(Self.date(result.entryDate))
                        .font(FWBFont.caption2.weight(.bold))
                        .foregroundStyle(Color.fwbMuted)
                        .lineLimit(1)
                }
            }

            if let result {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        metrics(for: result)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        metrics(for: result)
                    }
                }
            } else {
                Text(isLoading ? "Checking cardio history…" : "No previous cardio of this type")
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.fwbSurface.opacity(0.72), in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(Color.fwbLine, lineWidth: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder
    private func metrics(for result: PreviousWorkoutResult) -> some View {
        CardioPreviousMetric(value: Self.number(result.firstValue), suffix: "min")
        CardioPreviousMetric(value: Self.optionalNumber(result.secondValue), suffix: "mi")
        CardioPreviousMetric(value: Self.optionalNumber(result.calories), suffix: "cal")
    }

    private var accessibilityText: String {
        guard let result else {
            return isLoading ? "Checking previous cardio history" : "No previous cardio of this type"
        }
        return "Previous \(result.exerciseName), \(Self.number(result.firstValue)) minutes, "
            + "\(Self.spoken(result.secondValue, unit: "miles")), "
            + "\(Self.spoken(result.calories, unit: "calories")), "
            + Self.date(result.entryDate)
    }

    private static func number(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    private static func optionalNumber(_ value: Double?) -> String {
        guard let value, value > 0 else { return "—" }
        return number(value)
    }

    private static func spoken(_ value: Double?, unit: String) -> String {
        guard let value, value > 0 else { return "\(unit) not logged" }
        return "\(number(value)) \(unit)"
    }

    private static func date(_ value: String) -> String {
        guard let date = databaseDate.date(from: value) else { return value }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    private static let databaseDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

private struct CardioPreviousMetric: View {
    let value: String
    let suffix: String

    var body: some View {
        Text("\(value) \(suffix)")
            .font(FWBFont.footnote.weight(.bold))
            .foregroundStyle(Color.fwbWarmWhite)
            .lineLimit(1)
    }
}

private struct CardioHeader: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Log Cardio")
                .font(FWBFont.title3.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
            Text("Track duration, distance, pace, heart rate, effort, or timed HIIT rounds.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CardioNumberField: View {
    let title: String
    @Binding var value: String
    let placeholder: String
    let suffix: String
    let keyboardType: UIKeyboardType

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.capitalized)
                .font(FWBFont.footnote.weight(.bold))
                .tracking(0.6)
                .foregroundStyle(Color.fwbMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            HStack(spacing: 4) {
                TextField(placeholder, text: $value)
                    .keyboardType(keyboardType)
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .tint(Color.fwbLime)
                    .accessibilityLabel("\(title.capitalized), \(suffix)")
                if !value.isEmpty {
                    Text(suffix)
                        .font(FWBFont.footnote.weight(.bold))
                        .foregroundStyle(Color.fwbMuted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 48)
            .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).stroke(Color.fwbLine, lineWidth: 1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CardioInstructionsCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("CARDIO GUIDANCE", systemImage: "heart.circle.fill")
                .font(FWBFont.footnote.weight(.bold))
                .tracking(0.8)
                .foregroundStyle(Color.fwbLime)

            Text("Start gradually, use a sustainable pace, and cool down before stopping. If you feel chest pain, dizziness, unusual shortness of breath, or concerning symptoms, stop and seek qualified medical help.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbWarmWhite)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fwbCard()
    }
}

private struct CardioStatusBanner: View {
    let text: String
    let icon: String
    let color: Color

    var body: some View {
        Label(text, systemImage: icon)
            .font(FWBFont.footnote.weight(.semibold))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.fwbSurface, in: Rectangle())
            .overlay { Rectangle().stroke(color.opacity(0.55), lineWidth: 1) }
    }
}
