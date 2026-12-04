import SwiftUI

enum FWBWatchTheme {
    static let canvas = Color(red: 21 / 255, green: 23 / 255, blue: 27 / 255)
    static let actionSurface = Color(red: 40 / 255, green: 43 / 255, blue: 49 / 255)
    static let primary = Color(red: 55 / 255, green: 166 / 255, blue: 255 / 255)
    static let secondaryAccent = Color(red: 128 / 255, green: 204 / 255, blue: 255 / 255)
}

struct FWBWatchActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var prominent = true
    var minimumHeight: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        let usesAccent = prominent && isEnabled
        let fill = usesAccent ? FWBWatchTheme.primary : FWBWatchTheme.actionSurface
        let ink = usesAccent ? Color.black : Color(white: isEnabled ? 1 : 0.72)

        configuration.label
            .font(.footnote.weight(.semibold))
            .foregroundStyle(ink)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: minimumHeight)
            .background(fill.opacity(configuration.isPressed ? 0.8 : 1), in: Capsule())
            .contentShape(Capsule())
    }
}

@main
struct FWBWatchApp: App {
    @StateObject private var store = FWBWatchStore.shared
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            FWBWatchHomeView(store: store)
                .tint(FWBWatchTheme.primary)
                .transformEnvironment(\.dynamicTypeSize) { size in
#if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--watch-large-text-audit") { size = .accessibility3 }
#endif
                }
                .onChange(of: scenePhase) { _, phase in store.setForeground(phase == .active) }
                .onAppear {
                    store.setForeground(true)
#if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--watch-timer-audit") {
                        store.startStandaloneTimer(seconds: ProcessInfo.processInfo.arguments.contains("--watch-short-timer-audit") ? 3 : 90)
                    }
#endif
                    if !ProcessInfo.processInfo.arguments.contains("--watch-audit") {
                        WatchHeartRateStore.shared.recoverActiveSession()
                    }
                }
        }
    }
}

struct FWBWatchHomeView: View {
    @ObservedObject var store: FWBWatchStore
    @StateObject private var heartRate = WatchHeartRateStore.shared
    @StateObject private var hiitTimer = WatchHIITTimerStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var confirmAccountSync = false
    @State private var phoneSessionToFinish: String?
    @State private var selectedRoutine: FWBWatchRoutine?
    @State private var path: [WatchWorkoutDestination] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 10) {
                    if store.hasSharedPhoneWorkout { phoneWorkoutActions }
                    workoutActions

                    NavigationLink(value: WatchWorkoutDestination.restTimer) {
                        Label("Rest Timer", systemImage: "timer").watchWrappedText()
                    }
                    .buttonStyle(FWBWatchActionStyle(prominent: false))
                    .accessibilityIdentifier("watch.homeRestTimer")

                    if !store.hasSharedPhoneWorkout, store.context.workout != nil {
                        phoneWorkoutActions
                    }
                    if !store.pending.isEmpty {
                        Label("\(store.pending.count) iPhone actions waiting to sync", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption2).foregroundStyle(.secondary).watchWrappedText()
                    }
                    connectedActions
                }
                .font(.footnote)
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 4)
                .padding(.bottom, 8)
            }
            .navigationTitle("GRUNTR")
            .containerBackground(FWBWatchTheme.canvas, for: .navigation)
            .navigationDestination(for: WatchWorkoutDestination.self) { route in
                destination(route)
                    .containerBackground(FWBWatchTheme.canvas, for: .navigation)
            }
            .sheet(isPresented: $showSettings) { WatchTimerSettings(store: store) }
            .confirmationDialog("Sync these workouts to the linked account?", isPresented: $confirmAccountSync, titleVisibility: .visible) {
                Button("Sync Workouts") { store.linkLocalWorkouts() }
            }
        }
        .onAppear { hiitTimer.restore(for: store.context.accountID) }
        .onChange(of: store.context.accountID) { _, accountID in hiitTimer.restore(for: accountID) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { hiitTimer.restore(for: store.context.accountID) }
        }
        .task(id: scenePhase == .active && hiitTimer.tracksAppleWorkout ? hiitTimer.session?.id : nil) {
            if scenePhase == .active { await hiitTimer.recoverAppleWorkout() }
        }
        .task(id: scenePhase == .active || hiitTimer.tracksAppleWorkout ? hiitTimer.activeSessionID : nil) {
            guard scenePhase == .active || hiitTimer.tracksAppleWorkout, let sessionID = hiitTimer.activeSessionID else { return }
            await hiitTimer.trackIntervals(sessionID: sessionID) {
                (scenePhase == .active || hiitTimer.tracksAppleWorkout) && store.hapticsEnabled
            }
        }
        .task(id: hiitTimer.finishedSessionID) {
            guard let sessionID = hiitTimer.finishedSessionID else { return }
            await hiitTimer.saveCompletedWorkout(sessionID: sessionID, to: store)
        }
    }

    @ViewBuilder
    private var phoneWorkoutActions: some View {
        if let workout = store.phoneWorkoutSet {
            Text("iPhone Workout").font(.headline).watchWrappedText()
            WatchSetEntryView(store: store, workout: workout)
                .id("\(workout.accountID)/\(workout.sessionID)/\(workout.exerciseID)/\(workout.setID)/\(workout.setType)")
        } else if store.hasSharedPhoneWorkout {
            Text(store.context.activeWorkoutTitle ?? "iPhone Workout")
                .font(.headline).watchWrappedText()
            Text(store.message).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
        }
        if let sessionID = store.context.activeSessionID {
            Button(store.pendingPhoneFinish ? "Finish waiting to sync" : "Finish Workout") {
                phoneSessionToFinish = sessionID
            }
            .buttonStyle(FWBWatchActionStyle())
            .disabled(store.pendingPhoneFinish)
            .accessibilityIdentifier("watch.finishPhoneWorkout")
            .confirmationDialog(
                "Finish this workout?",
                isPresented: Binding(
                    get: { phoneSessionToFinish != nil },
                    set: { if !$0 { phoneSessionToFinish = nil } }
                ),
                titleVisibility: .visible,
                presenting: phoneSessionToFinish
            ) { confirmedSessionID in
                Button("Finish Workout") { store.finishPhoneWorkout(expectedSessionID: confirmedSessionID) }
            }
        }
    }

    private var workoutActions: some View {
        VStack(spacing: 8) {
            if store.localWorkout != nil {
                NavigationLink(value: WatchWorkoutDestination.workout) {
                    Label("Resume Workout", systemImage: "play.fill").watchWrappedText()
                }
                .buttonStyle(FWBWatchActionStyle())
                .accessibilityIdentifier("watch.resumeWorkout")
            } else if !store.hasSharedPhoneWorkout {
                Button { openSetup(for: nil) } label: {
                    Label("Start Workout", systemImage: "plus").watchWrappedText()
                }
                .buttonStyle(FWBWatchActionStyle())
                .accessibilityIdentifier("watch.startWorkout")
            }

            NavigationLink(value: WatchWorkoutDestination.hiitTimer) {
                Label(hiitTimer.homeTitle, systemImage: "timer").watchWrappedText()
            }
            .buttonStyle(FWBWatchActionStyle(prominent: hiitTimer.session != nil))
            .accessibilityIdentifier("watch.hiit.open")

            NavigationLink(value: WatchWorkoutDestination.explore) {
                Label("Explore Routines", systemImage: "square.grid.2x2").watchWrappedText()
            }
            .buttonStyle(FWBWatchActionStyle(prominent: false))
            .accessibilityIdentifier("watch.exploreRoutines")

            NavigationLink(value: WatchWorkoutDestination.trainer) {
                Label("Trainer Program", systemImage: "calendar").watchWrappedText()
            }
            .buttonStyle(FWBWatchActionStyle(prominent: false))
            .accessibilityIdentifier("watch.trainerProgram")

            if !store.recentLocalWorkouts.isEmpty {
                NavigationLink("Saved Workouts", value: WatchWorkoutDestination.savedWorkouts)
                    .buttonStyle(FWBWatchActionStyle(prominent: false))
                    .accessibilityIdentifier("watch.savedWorkouts")
            }

            if let message = store.localWorkoutMessage {
                Text(message).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
            }
            if store.unsyncedWorkoutCount > 0 {
                Label("\(store.unsyncedWorkoutCount) workouts waiting to sync", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption2).foregroundStyle(.secondary).watchWrappedText()
                    .accessibilityIdentifier("watch.pendingWorkouts")
            }
            if store.canLinkLocalWorkouts {
                Button("Sync Saved Workouts") { confirmAccountSync = true }
            }
        }
    }

    private var connectedActions: some View {
        VStack(spacing: 8) {
            if let bpm = heartRate.heartRate {
                Label("\(Int(bpm.rounded())) BPM", systemImage: "heart.fill")
                    .foregroundStyle(.red).font(.body.bold()).watchWrappedText()
            }
            Text(heartRate.message).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
            Button(heartRate.isRunning ? "Stop heart rate" : "Measure heart rate") {
                if heartRate.isRunning { heartRate.stop() }
                else { Task { await heartRate.start() } }
            }
            .disabled(heartRate.isWorking)
            .accessibilityIdentifier("watch.heartRate")

            Button("Refresh from iPhone") { store.reconnect() }
        }
    }

    private func openSetup(for routine: FWBWatchRoutine?) {
        selectedRoutine = routine
        path.append(.setup)
    }

    @ViewBuilder private func destination(_ route: WatchWorkoutDestination) -> some View {
        switch route {
        case .setup:
            WatchWorkoutSetup(store: store, routine: selectedRoutine) {
                path = store.localWorkout?.exercises.isEmpty == true ? [.workout, .exercisePicker] : [.workout]
            }
        case .explore:
            WatchRoutineList(title: "Explore Routines", routines: store.exploreRoutines,
                             emptyMessage: "Routines will appear here when available.",
                             hasDraft: store.localWorkout != nil || store.hasSharedPhoneWorkout, choose: openSetup)
        case .trainer:
            WatchRoutineList(title: "Trainer Program", routines: store.trainerWorkouts,
                             emptyMessage: "Open GRUNTR on iPhone to sync your trainer program.",
                             hasDraft: store.localWorkout != nil || store.hasSharedPhoneWorkout, choose: openSetup)
        case .workout:
            WatchLocalWorkoutView(store: store) { path.removeAll() }
        case .exercisePicker:
            WatchLocalExercisePicker(store: store) { name in
                let previousID = store.localWorkout?.exercises.last?.id
                store.addLocalExercise(name: name)
                if let id = store.localWorkout?.exercises.last?.id, id != previousID {
                    path = [.workout, .exercise(id)]
                }
            }
        case .exercise(let id):
            WatchLocalExerciseView(store: store, exerciseID: id) { setID in
                path.append(.set(exerciseID: id, setID: setID))
            }
        case .set(let exerciseID, let setID), .guidedSet(let exerciseID, let setID):
            if let workout = store.localWorkout,
               let exercise = workout.exercises.first(where: { $0.id == exerciseID }),
               let index = exercise.sets.firstIndex(where: { $0.id == setID }) {
                let set = exercise.sets[index]
                let lastLogged = exercise.sets.prefix(index).last(where: \.isLogged)
                WatchLocalSetEntryView(name: exercise.name, number: index + 1,
                                       weight: set.isLogged ? set.weight : lastLogged?.weight ?? set.weight,
                                       reps: set.isLogged ? set.reps : lastLogged?.reps ?? set.reps,
                                       duration: set.durationSeconds, message: store.localWorkoutMessage,
                                       groupPosition: watchGroupPosition(in: workout, exercise: exercise, round: index + 1),
                                       onSkip: set.isLogged ? nil : {
                    guard store.setLocalExerciseSkipped(exerciseID, skipped: true) else { return }
                    path = [.workout]
                    if let next = store.localWorkout?.nextSet {
                        path.append(.guidedSet(exerciseID: next.exercise.id, setID: next.set.id))
                    }
                }) { weight, reps, duration in
                    if store.logLocalSet(exerciseID: exerciseID, setID: setID, weight: weight, reps: reps, durationSeconds: duration) {
                        if workout.format != .straight, let next = store.localWorkout?.nextSet {
                            path = [.workout, .guidedSet(exerciseID: next.exercise.id, setID: next.set.id)]
                        } else if !path.isEmpty {
                            path.removeLast()
                        }
                    }
                }
                .id(setID)
            }
        case .savedWorkouts:
            WatchSavedWorkouts(store: store)
        case .savedWorkout(let id):
            if let workout = store.recentLocalWorkouts.first(where: { $0.id == id }) {
                WatchSavedWorkoutDetail(workout: workout)
            }
        case .restTimer:
            ScrollView {
                VStack(spacing: 8) {
                    WatchRestTimerView(store: store)
                    Button { showSettings = true } label: {
                        Label("Timer settings", systemImage: "gearshape").watchWrappedText()
                    }
                    .accessibilityIdentifier("watch.settings")
                }
                .padding(.horizontal, 4)
            }
            .navigationTitle("Rest Timer")
        case .hiitTimer:
            WatchHIITTimerView(timer: hiitTimer, store: store)
        }
    }
}

private enum WatchWorkoutDestination: Hashable {
    case setup, explore, trainer, workout, exercisePicker, savedWorkouts, restTimer, hiitTimer
    case exercise(UUID), set(exerciseID: UUID, setID: UUID), guidedSet(exerciseID: UUID, setID: UUID), savedWorkout(UUID)
}

private struct WatchWorkoutSetup: View {
    @ObservedObject var store: FWBWatchStore
    let routine: FWBWatchRoutine?
    let onStart: () -> Void
    @State private var location: Gym = .skip
    @State private var customGym = ""
    @State private var format: FWBWatchWorkoutFormat

    private enum Gym: Hashable { case skip, saved(String), custom }

    init(store: FWBWatchStore, routine: FWBWatchRoutine?, onStart: @escaping () -> Void) {
        self.store = store
        self.routine = routine
        self.onStart = onStart
        _format = State(initialValue: routine?.format ?? .straight)
    }

    private var gymName: String {
        switch location {
        case .skip: ""
        case .saved(let name): name
        case .custom: customGym.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    var body: some View {
        Form {
            if let routine { Text(routine.title).font(.headline) }

            Section("Gym") {
                Picker("Location", selection: $location) {
                    Text("Skip").tag(Gym.skip)
                    ForEach(store.gymNames, id: \.self) { name in Text(name).tag(Gym.saved(name)) }
                    Text("Enter a gym").tag(Gym.custom)
                }
                if location == .custom {
                    TextField("Gym name", text: $customGym)
                        .accessibilityIdentifier("watch.customGym")
                }
            }

            if let routine {
                LabeledContent("Workout type", value: routine.format.title)
            } else {
                Picker("Workout type", selection: $format) {
                    ForEach(FWBWatchWorkoutFormat.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .accessibilityIdentifier("watch.workoutFormat")
            }

            Button("Continue") {
                if store.startLocalWorkout(format: format, gym: gymName, routine: routine) { onStart() }
            }
            .buttonStyle(FWBWatchActionStyle())
            .disabled(store.hasSharedPhoneWorkout || (location == .custom && gymName.isEmpty))
            .listRowBackground(Color.clear)
            .accessibilityIdentifier("watch.workoutSetupContinue")

            if let message = store.localWorkoutMessage {
                Text(message).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Workout Setup")
    }
}

private struct WatchRoutineList: View {
    let title: String
    let routines: [FWBWatchRoutine]
    let emptyMessage: String
    let hasDraft: Bool
    let choose: (FWBWatchRoutine) -> Void

    var body: some View {
        List {
            if routines.isEmpty {
                Text(emptyMessage).font(.footnote).foregroundStyle(.secondary)
            } else {
                if hasDraft {
                    Text("Finish your current workout to start a routine.").font(.caption2).foregroundStyle(.secondary)
                }
                ForEach(routines, id: \.id) { routine in
                    Button { choose(routine) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(routine.title).font(.footnote.weight(.semibold))
                            Text("\(routine.category) · \(routine.exercises.count) exercises")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(hasDraft)
                }
            }
        }
        .navigationTitle(title)
    }
}

private struct WatchLocalWorkoutView: View {
    @ObservedObject var store: FWBWatchStore
    let onClose: () -> Void
    @State private var confirmDiscard = false

    var body: some View {
        List {
            if let workout = store.localWorkout {
                Text(workout.gym.isEmpty ? workout.format.title : "\(workout.format.title) · \(workout.gym)")
                    .font(.caption2).foregroundStyle(.secondary)
                if let message = store.localWorkoutMessage {
                    Text(message).font(.caption2).foregroundStyle(.secondary)
                }
                if store.isLocalWorkoutHandingOff {
                    Label("Waiting for iPhone", systemImage: "arrow.triangle.2.circlepath")
                    Text("Open GRUNTR on your paired iPhone to resume.")
                        .font(.caption2).foregroundStyle(.secondary)
                } else {
                    workoutActions(workout)
                }
            }
        }
        .navigationTitle(store.localWorkout?.title ?? "Workout")
        .onChange(of: store.localWorkout?.id) { _, id in
            if id == nil { onClose() }
        }
        .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard Workout", role: .destructive) { store.discardLocalWorkout() }
        }
    }

    @ViewBuilder
    private func workoutActions(_ workout: FWBWatchLocalWorkout) -> some View {
        if let next = workout.nextSet, let index = next.exercise.sets.firstIndex(where: { $0.id == next.set.id }) {
            NavigationLink(value: WatchWorkoutDestination.guidedSet(exerciseID: next.exercise.id, setID: next.set.id)) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Log Next Set", systemImage: "checkmark")
                    Text(next.exercise.name).font(.caption2).foregroundStyle(.secondary)
                    if let position = watchGroupPosition(in: workout, exercise: next.exercise, round: index + 1) {
                        Text(position).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityIdentifier("watch.guidedNextSet")
        }

        Button {
            store.continueWorkoutOnPhone()
        } label: {
            Label("Continue on iPhone", systemImage: "iphone")
        }
        .accessibilityIdentifier("watch.continueOnPhone")

        NavigationLink(value: WatchWorkoutDestination.exercisePicker) {
            Label("Add Exercise", systemImage: "plus")
        }
        .accessibilityIdentifier("watch.addExercise")

        ForEach(workout.exercises, id: \.id) { exercise in
            NavigationLink(value: WatchWorkoutDestination.exercise(exercise.id)) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(exercise.name).font(.footnote.weight(.semibold))
                    if workout.format != .straight && exercise.groupIndex > 0 {
                        Text("\(workout.format.title) \(exercise.groupIndex)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    if exercise.isSkipped == true {
                        Text("Skipped").font(.caption2).foregroundStyle(.secondary)
                    }
                    Text("\(exercise.sets.filter(\.isLogged).count) / \(exercise.sets.count) sets logged")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }

        Button("Finish Workout") {
            if store.finishLocalWorkout() { onClose() }
        }
        .buttonStyle(FWBWatchActionStyle())
        .disabled(workout.loggedSetCount == 0)
        .listRowBackground(Color.clear)
        .accessibilityIdentifier("watch.finishWorkout")

        NavigationLink("Rest Timer", value: WatchWorkoutDestination.restTimer)

        Button("Discard Workout", role: .destructive) { confirmDiscard = true }
    }
}

private func watchGroupPosition(in workout: FWBWatchLocalWorkout, exercise: FWBWatchLogExercise, round: Int) -> String? {
    guard workout.format != .straight, exercise.groupIndex > 0 else { return nil }
    let group = workout.exercises.filter { $0.groupIndex == exercise.groupIndex && $0.isSkipped != true }
    guard let index = group.firstIndex(where: { $0.id == exercise.id }),
          let totalRounds = group.map(\.sets.count).max() else { return nil }
    return "\(workout.format.title) · Round \(round) of \(totalRounds)\nExercise \(index + 1) of \(group.count)"
}

private struct WatchLocalExercisePicker: View {
    @ObservedObject var store: FWBWatchStore
    let choose: (String) -> Void
    @State private var text = ""

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var matches: [String] {
        let query = self.query
        return Array(store.exerciseNames.lazy.filter { query.isEmpty || $0.localizedStandardContains(query) }.prefix(30))
    }

    var body: some View {
        List {
            TextField("Search or enter a name", text: $text)
                .accessibilityIdentifier("watch.exerciseSearch")
            if let message = store.localWorkoutMessage {
                Text(message).font(.caption2).foregroundStyle(.secondary)
            }
            if !query.isEmpty && !matches.contains(where: { $0.localizedCaseInsensitiveCompare(query) == .orderedSame }) {
                Button { choose(query) } label: { Label("Add \(query)", systemImage: "plus") }
                    .accessibilityIdentifier("watch.addCustomExercise")
            }
            if let message = store.localWorkoutMessage {
                Text(message).font(.caption2).foregroundStyle(.secondary)
            }
            ForEach(matches, id: \.self) { name in
                Button(name) { choose(name) }
                    .font(.footnote)
            }
        }
        .navigationTitle("Exercises")
    }
}

private struct WatchLocalExerciseView: View {
    @ObservedObject var store: FWBWatchStore
    let exerciseID: UUID
    let openSet: (UUID) -> Void

    var body: some View {
        List {
            if let workout = store.localWorkout,
               let exercise = workout.exercises.first(where: { $0.id == exerciseID }) {
                Text(exercise.name).font(.headline)
                if exercise.isSkipped == true {
                    Button("Resume Exercise") { store.setLocalExerciseSkipped(exerciseID, skipped: false) }
                        .accessibilityIdentifier("watch.resumeExercise")
                } else if let next = exercise.sets.first(where: { !$0.isLogged }) {
                    Button("Log Next Set") { openSet(next.id) }
                        .buttonStyle(FWBWatchActionStyle())
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("watch.logNextSet")
                    Button("Skip Exercise") { store.setLocalExerciseSkipped(exerciseID, skipped: true) }
                        .accessibilityIdentifier("watch.skipExercise")
                }
                Button {
                    let previousID = exercise.sets.last?.id
                    store.addLocalSet(exerciseID: exerciseID)
                    if let id = store.localWorkout?.exercises.first(where: { $0.id == exerciseID })?.sets.last?.id,
                       id != previousID {
                        openSet(id)
                    }
                } label: {
                    Label("Add Set", systemImage: "plus")
                }
                .accessibilityIdentifier("watch.addSet")
                .disabled(exercise.isSkipped == true)

                if let message = store.localWorkoutMessage {
                    Text(message).font(.caption2).foregroundStyle(.secondary)
                }

                Section("Sets") {
                    ForEach(exercise.sets.indices, id: \.self) { index in
                        let set = exercise.sets[index]
                        NavigationLink(value: WatchWorkoutDestination.set(exerciseID: exerciseID, setID: set.id)) {
                            VStack(alignment: .leading, spacing: 4) {
                                Label("Set \(index + 1)", systemImage: set.isLogged ? "checkmark.circle.fill" : "circle")
                                if set.isLogged {
                                    Text(watchSetSummary(weight: set.weight, reps: set.reps, duration: set.durationSeconds))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(exercise.isSkipped == true)
                    }
                }
            }
        }
        .navigationTitle("Exercise")
    }
}

private struct WatchLocalSetEntryView: View {
    let name: String
    let number: Int
    let isTimed: Bool
    let message: String?
    let groupPosition: String?
    let onSkip: (() -> Void)?
    let onLog: (Double, Int, Double?) -> Void
    @State private var weight: Double
    @State private var count: Int

    init(name: String, number: Int, weight: Double, reps: Int, duration: Double?, message: String?, groupPosition: String?,
         onSkip: (() -> Void)? = nil,
         onLog: @escaping (Double, Int, Double?) -> Void) {
        self.name = name
        self.number = number
        self.isTimed = duration != nil
        self.message = message
        self.groupPosition = groupPosition
        self.onSkip = onSkip
        self.onLog = onLog
        _weight = State(initialValue: weight)
        _count = State(initialValue: duration.map { Int(min(86_400, max(1, $0.rounded()))) } ?? max(1, reps))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text(name).font(.footnote.weight(.semibold)).watchWrappedText()
                if let groupPosition {
                    Text(groupPosition).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
                }
                WatchWeightEntry(weight: $weight, unit: "lb", step: 2.5, identifier: "local.weight")
                WatchValueStepper(title: isTimed ? "Duration" : "Reps", value: "\(count) \(isTimed ? "sec" : "reps")",
                                  identifier: "local.count", canDecrease: count > 1, canIncrease: count < maxCount,
                                  decrease: { count = max(1, count - 1) }, increase: { count = min(maxCount, count + 1) })
                Button {
                    onLog(weight, isTimed ? 0 : count, isTimed ? Double(count) : nil)
                } label: {
                    Label("Log Set", systemImage: "checkmark").watchWrappedText()
                }
                .buttonStyle(FWBWatchActionStyle())
                .accessibilityIdentifier("watch.logLocalSet")

                if let onSkip {
                    Button("Skip Exercise", action: onSkip)
                        .buttonStyle(FWBWatchActionStyle(prominent: false))
                        .accessibilityIdentifier("watch.skipCurrentExercise")
                }

                if let message {
                    Text(message).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
                }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle(groupPosition == nil ? "Set \(number)" : "Round \(number)")
    }

    private var maxCount: Int { isTimed ? 86_400 : 10_000 }
}

private struct WatchSavedWorkouts: View {
    @ObservedObject var store: FWBWatchStore

    var body: some View {
        List(store.recentLocalWorkouts, id: \.id) { workout in
            NavigationLink(value: WatchWorkoutDestination.savedWorkout(workout.id)) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(workout.title).font(.footnote.weight(.semibold))
                    Text((workout.finishedAt ?? workout.startedAt).formatted(date: .abbreviated, time: .omitted))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Saved Workouts")
    }
}

private struct WatchSavedWorkoutDetail: View {
    let workout: FWBWatchLocalWorkout

    var body: some View {
        List {
            if let result = workout.hiit {
                Section("HIIT Summary") {
                    Text(watchHIITDurationLabel(result.elapsedSeconds))
                        .font(.title3.weight(.semibold)).monospacedDigit()
                    Text("\(result.completedRounds) of \(result.plan.rounds) rounds completed")
                        .font(.footnote)
                    Text("\(result.plan.workSeconds)s work · \(result.plan.restSeconds)s rest")
                        .font(.caption2).foregroundStyle(.secondary)
                    if !result.plan.movements.isEmpty {
                        Text(result.plan.movements.joined(separator: ", "))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            } else {
                ForEach(workout.exercises, id: \.id) { exercise in
                    let logged = exercise.sets.filter(\.isLogged)
                    if !logged.isEmpty {
                        Section(exercise.name) {
                            ForEach(logged, id: \.id) { set in
                                Text(watchSetSummary(weight: set.weight, reps: set.reps, duration: set.durationSeconds))
                                    .font(.footnote)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(workout.title)
    }
}

private func watchSetSummary(weight: Double, reps: Int, duration: Double?) -> String {
    let load = weight.formatted(.number.precision(.fractionLength(0...2)))
    let count = duration.map { "\($0.formatted(.number.precision(.fractionLength(0...2)))) sec" } ?? "\(reps) reps"
    return "\(load) lb · \(count)"
}

private struct WatchSetEntryView: View {
    @ObservedObject var store: FWBWatchStore
    let workout: FWBWatchWorkoutSnapshot
    @State private var weight: Double = 0
    @State private var count = 10
    var body: some View {
        VStack(spacing: 9) {
            Text(workout.title).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
            Text(workout.exerciseName).font(.footnote.weight(.semibold)).watchWrappedText()
            if let round = workout.round {
                Text("\(round.title) · Round \(round.number) of \(round.total)")
                    .font(.caption2).foregroundStyle(.secondary).watchWrappedText()
                Text("Exercise \(round.exercisePosition) of \(round.exerciseCount)")
                    .font(.caption2).foregroundStyle(.secondary).watchWrappedText()
            } else {
                Text("Set \(workout.setNumber) of \(workout.totalSets)")
                    .font(.caption2).foregroundStyle(.secondary).watchWrappedText()
            }
            WatchWeightEntry(weight: $weight, unit: workout.weightUnit, step: weightStep, identifier: "weight")
            WatchValueStepper(
                title: workout.setType == "timed" ? "Duration" : "Reps",
                value: "\(count) \(workout.setType == "timed" ? "sec" : "reps")",
                identifier: "count", canDecrease: count > 1, canIncrease: count < maximumCount,
                decrease: { count = max(1, count - 1) }, increase: { count = min(maximumCount, count + 1) }
            )
            Button {
                store.completeSet(for: workout, weight: weight, reps: count,
                                  durationSeconds: workout.setType == "timed" ? Double(count) : nil)
            } label: {
                Label("Log Set", systemImage: "checkmark").watchWrappedText()
            }
            .buttonStyle(FWBWatchActionStyle())
            .disabled(store.pendingPhoneFinish)
            .accessibilityIdentifier("watch.logSet")
            Text(store.message).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
        }
        .onAppear {
            weight = workout.suggestedWeight ?? 0
            count = suggestedCount
        }
        .onChange(of: workout.suggestedWeight) { oldValue, newValue in
            if weight == (oldValue ?? 0) { weight = newValue ?? 0 }
        }
        .onChange(of: suggestedCount) { oldValue, newValue in
            if count == oldValue { count = newValue }
        }
    }

    private var suggestedCount: Int {
        workout.setType == "timed" ? Int(workout.suggestedDurationSeconds ?? 30) : (workout.suggestedReps ?? 10)
    }

    private var weightStep: Double { workout.weightUnit == "kg" ? 0.5 : 2.5 }
    private var maximumCount: Int { workout.setType == "timed" ? 86_400 : 10_000 }
}

private struct WatchWeightEntry: View {
    static let maximum: Double = 100_000

    @Binding var weight: Double
    let unit: String
    let step: Double
    let identifier: String
    @State private var isEditing = false

    var body: some View {
        WatchValueStepper(
            title: "Weight", value: "\(weight.formatted(.number.precision(.fractionLength(0...2)))) \(unit)",
            identifier: identifier, canDecrease: weight > 0, canIncrease: weight < Self.maximum,
            decrease: { weight = max(0, weight - step) },
            increase: { weight = min(Self.maximum, weight + step) },
            edit: { isEditing = true }
        )
        .sheet(isPresented: $isEditing) {
            WatchWeightKeypad(weight: $weight, unit: unit)
        }
    }
}

private struct WatchWeightKeypad: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Binding var weight: Double
    let unit: String
    @State private var entry = ""

    private var separator: String { locale.decimalSeparator ?? "." }
    private var enteredWeight: Double? { Double(entry) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 4) {
                    let displayedEntry = entry.isEmpty ? "—" : entry.replacingOccurrences(of: ".", with: separator)
                    Text("\(displayedEntry) \(unit)")
                        .font(.title3.weight(.semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .accessibilityLabel(entry.isEmpty ? "Enter weight in \(unit)" : "\(displayedEntry) \(unit)")
                        .accessibilityIdentifier("watch.weightEntry.value")

                    Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                        ForEach(0..<3) { row in
                            GridRow {
                                ForEach(1...3, id: \.self) { column in
                                    digitKey(row * 3 + column)
                                }
                            }
                        }
                        GridRow {
                            key(label: "Decimal separator", identifier: "decimal", enabled: !entry.contains(".")) {
                                entry += entry.isEmpty ? "0." : "."
                            } content: {
                                Text(separator)
                            }
                            digitKey(0)
                            key(label: "Delete digit", identifier: "delete", enabled: !entry.isEmpty) {
                                entry.removeLast()
                            } content: {
                                Image(systemName: "delete.left")
                            }
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
            .navigationTitle("Weight")
            .containerBackground(FWBWatchTheme.canvas, for: .navigation)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        guard let enteredWeight else { return }
                        weight = enteredWeight
                        dismiss()
                    }
                    .disabled(enteredWeight == nil)
                    .accessibilityIdentifier("watch.weightEntry.done")
                }
            }
        }
        .tint(FWBWatchTheme.actionSurface)
    }

    private func digitKey(_ digit: Int) -> some View {
        let digitText = String(digit)
        let candidate = entry == "0" ? digitText : entry + digitText
        let fractionCount = candidate.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0
        let fits = fractionCount <= 2 && Double(candidate).map { $0 <= WatchWeightEntry.maximum } == true
        return key(label: digitText, identifier: digitText, enabled: fits) {
            entry = candidate
        } content: {
            Text(digitText).monospacedDigit()
        }
    }

    private func key<Content: View>(label: String, identifier: String, enabled: Bool,
                                    action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        Button(action: action, label: content)
            .buttonStyle(FWBWatchActionStyle(prominent: false, minimumHeight: 36))
            .disabled(!enabled)
            .accessibilityLabel(label)
            .accessibilityIdentifier("watch.weightEntry.\(identifier)")
    }
}

/// Keep the value out of the native Watch stepper's oversized, narrow label slot.
private struct WatchValueStepper: View {
    let title: String
    let value: String
    let identifier: String
    let canDecrease: Bool
    let canIncrease: Bool
    let decrease: () -> Void
    let increase: () -> Void
    var edit: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 4) {
            Text(title).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
            if let edit {
                Button(action: edit) {
                    HStack(spacing: 6) {
                        valueText
                        Image(systemName: "pencil").accessibilityHidden(true)
                    }
                }
                .buttonStyle(FWBWatchActionStyle(prominent: false))
                .accessibilityLabel("Edit \(title.lowercased())")
                .accessibilityValue(value)
                .accessibilityIdentifier("watch.\(identifier).edit")
            } else {
                valueText.frame(maxWidth: .infinity)
                    .accessibilityIdentifier("watch.\(identifier).value")
            }
            HStack(spacing: 8) {
                adjustmentButton("minus", label: "Decrease \(title.lowercased())", enabled: canDecrease, action: decrease)
                adjustmentButton("plus", label: "Increase \(title.lowercased())", enabled: canIncrease, action: increase)
            }
        }
    }

    private var valueText: some View {
        Text(value)
            .font(.body.weight(.semibold)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
    }

    private func adjustmentButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered).controlSize(.small)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityIdentifier("watch.\(identifier).\(symbol)")
    }
}

/// Button rows become vertical before their labels would be compressed or clipped.
private struct WatchAdaptiveActions<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6, content: content).fixedSize(horizontal: true, vertical: false)
            VStack(spacing: 6, content: content)
        }
        .font(.footnote)
        .controlSize(.small)
    }
}

extension View {
    func watchWrappedText() -> some View {
        multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }
}

private struct WatchRestTimerView: View {
    @ObservedObject var store: FWBWatchStore
    @ScaledMetric(relativeTo: .title3) private var countdownSize: CGFloat = 30
    var body: some View {
        VStack(spacing: 8) {
            if let timer = store.timer, timer.phase != .idle {
                Text(timer.phase == .complete ? "Rest complete" : "Rest timer")
                    .font(.footnote.weight(.semibold)).watchWrappedText()
                Text(String(format: "%02d:%02d", store.remainingSeconds / 60, store.remainingSeconds % 60))
                    .font(.system(size: countdownSize, weight: .bold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(.tint)
                    .accessibilityIdentifier("watch.countdown")
                Text(timer.exerciseName).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
                if timer.phase == .running || timer.phase == .paused {
                    Button(timer.phase == .paused ? "Resume" : "Pause") { store.pauseOrResume() }
                        .accessibilityIdentifier("watch.pauseResume")
                }
                WatchAdaptiveActions {
                    Button("Restart") { store.restartTimer() }.accessibilityIdentifier("watch.restart")
                    Button("Clear") { store.stopTimer() }.accessibilityIdentifier("watch.clear")
                }.font(.footnote)
            } else {
                Text("Start a rest timer").font(.footnote.weight(.semibold)).watchWrappedText()
                WatchAdaptiveActions {
                    ForEach([60, 90, 120], id: \.self) { seconds in
                        Button("\(seconds)s") { store.startStandaloneTimer(seconds: seconds) }
                            .accessibilityLabel("Start \(seconds) second rest timer")
                    }
                }
            }
            if !store.alertsEnabled {
                Text("Enable timer alerts to get a wrist alert when the screen is off.")
                    .font(.caption2).foregroundStyle(.secondary).watchWrappedText()
                Button("Enable timer alerts") { Task { await store.setAlertsEnabled(true) } }
                    .font(.footnote)
            }
        }
        .padding(.vertical, 8)
    }
}

private struct WatchTimerSettings: View {
    @ObservedObject var store: FWBWatchStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Toggle("Rest alerts", isOn: Binding(get: { store.alertsEnabled }, set: { enabled in Task { await store.setAlertsEnabled(enabled) } }))
                Toggle("Wrist taps", isOn: $store.hapticsEnabled)
                    .accessibilityLabel("In-app wrist taps")
                Text("Rest alerts run on your Watch, including while you use GRUNTR on iPhone. Sound and background haptics follow your Watch notification settings.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Done") { dismiss() }
            }
            .font(.footnote)
            .navigationTitle("Timer")
            .containerBackground(FWBWatchTheme.canvas, for: .navigation)
        }
    }
}
