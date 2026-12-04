import SwiftUI
import WatchKit

@MainActor
final class WatchHIITTimerStore: ObservableObject {
    enum SaveState: Equatable {
        case saving
        case saved(activeCalories: Int?)
        case failed(String)
    }

    @Published private(set) var session: FWBHIITSession?
    @Published private(set) var saveState: SaveState?
    @Published private(set) var isStarting = false
    @Published private(set) var tracksAppleWorkout = false
    @Published private(set) var appleWorkoutMessage: String?
    private var startedForAccountID: String?
    private var currentAccountID: String?
    private var didRestore = false
    private let defaults = UserDefaults.standard
    private let appleWorkout = WatchHIITHealthWorkout.shared
    let isAudit = ProcessInfo.processInfo.arguments.contains("--watch-audit")

    var homeTitle: String {
        guard let session else { return "HIIT Timer" }
        return session.progress().phase == .finished ? "View HIIT Summary" : "Resume HIIT"
    }

    var activeSessionID: UUID? {
        guard !isStarting, let session, session.endedAt == nil, !session.progress().isPaused else { return nil }
        return session.id
    }

    var finishedSessionID: UUID? {
        guard let session, session.endedAt != nil else { return nil }
        return session.id
    }

    func restore(for accountID: String?) {
        guard !didRestore || currentAccountID != accountID else {
            finalizeElapsedSession()
            return
        }
        if didRestore, let session, tracksAppleWorkout {
            appleWorkout.discard(sessionID: session.id)
            setAppleTracking(false, sessionID: session.id)
        }
        didRestore = true
        currentAccountID = accountID
        startedForAccountID = accountID
        saveState = nil
        appleWorkoutMessage = nil
        session = storedSession(for: accountID)
        if accountID != nil, session == nil, let unlinked = storedSession(for: nil) {
            startedForAccountID = nil
            session = unlinked
        }
        tracksAppleWorkout = session.map { defaults.bool(forKey: appleTrackingKey($0.id)) } ?? false
        finalizeElapsedSession()
    }

    func start(_ plan: FWBHIITPlan, withAppleWorkout: Bool, haptics: Bool) async {
        guard session == nil, !isStarting, plan.isValid else { return }
        isStarting = true
        defer { isStarting = false }
        appleWorkoutMessage = nil
        saveState = nil
        let accountID = currentAccountID
        let heartRate = WatchHeartRateStore.shared
        let shouldTrack = withAppleWorkout && !isAudit
        let authorized = shouldTrack && !heartRate.isRunning && !heartRate.isWorking
        let canTrack = authorized ? await appleWorkout.requestAuthorization() : false
        guard currentAccountID == accountID else { return }
        let newSession = FWBHIITSession(plan: plan)
        startedForAccountID = accountID
        if canTrack {
            setAppleTracking(true, sessionID: newSession.id)
        }
        replaceSession(newSession)
        if canTrack {
            let didStart = await appleWorkout.start(sessionID: newSession.id, startedAt: newSession.startedAt)
            guard session?.id == newSession.id else {
                appleWorkout.discard(sessionID: newSession.id)
                return
            }
            setAppleTracking(didStart, sessionID: newSession.id)
            if !didStart { appleWorkoutMessage = "Apple Workout tracking was unavailable." }
        } else if shouldTrack {
            appleWorkoutMessage = "Apple Workout tracking was unavailable."
        }
        if haptics { WKInterfaceDevice.current().play(.start) }
    }

    func recoverAppleWorkout() async {
        guard let session, session.endedAt == nil, tracksAppleWorkout, !isStarting else { return }
        let sessionID = session.id
        let recovered = await appleWorkout.recover(sessionID: sessionID)
        guard self.session?.id == sessionID else { return }
        if recovered, self.session?.progress().isPaused == true {
            appleWorkout.pause(sessionID: sessionID)
        }
    }

    func pauseOrResume(sessionID: UUID) {
        guard var session, session.id == sessionID, !isStarting else { return }
        if session.progress().isPaused {
            session.resume()
            if tracksAppleWorkout { appleWorkout.resume(sessionID: sessionID) }
        } else {
            session.pause()
            if tracksAppleWorkout { appleWorkout.pause(sessionID: sessionID) }
        }
        replaceSession(session)
    }

    func end(sessionID: UUID) {
        guard var session, session.id == sessionID, !isStarting else { return }
        session.end()
        replaceSession(session)
    }

    func closeSummary(sessionID: UUID) {
        guard session?.id == sessionID, finishedSessionID == sessionID else { return }
        if saveState == nil { appleWorkout.discard(sessionID: sessionID) }
        setAppleTracking(false, sessionID: sessionID)
        replaceSession(nil)
        saveState = nil
        appleWorkoutMessage = nil
        startedForAccountID = currentAccountID
    }

    func saveCompletedWorkout(sessionID: UUID, to store: FWBWatchStore) async {
        guard session?.id == sessionID else { return }
        guard let summary = session?.summary() else {
            if tracksAppleWorkout {
                appleWorkout.discard(sessionID: sessionID)
                setAppleTracking(false, sessionID: sessionID)
            }
            return
        }
        if case .saved = saveState { return }
        guard saveState != .saving else { return }
        let accountID = startedForAccountID
        saveState = .saving

        let logged = store.saveHIIT(summary, startedFor: accountID)
        let logError = store.localWorkoutMessage
        let trackWithApple = tracksAppleWorkout
        let appleResult = trackWithApple ? await appleWorkout.finish(summary) : nil
        guard session?.id == sessionID else { return }
        if trackWithApple {
            appleWorkoutMessage = appleResult == nil
                ? "Apple Workout couldn’t be saved." : "Saved to Apple Health."
        }
        guard logged else {
            saveState = .failed(logError ?? "Couldn’t save this workout. Try again.")
            return
        }
        if !isAudit { defaults.removeObject(forKey: storageKey(for: accountID)) }
        setAppleTracking(false, sessionID: sessionID)
        saveState = .saved(activeCalories: appleResult?.activeCalories)
    }

    func trackIntervals(sessionID: UUID, shouldPlay: () -> Bool) async {
        guard let startingSession = session, startingSession.id == sessionID else { return }
        var lastInterval = startingSession.progress().intervalIndex
        finalizeElapsedSession()
        while !Task.isCancelled, activeSessionID == sessionID {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let session, session.id == sessionID, session.endedAt == nil else { return }
            let progress = session.progress()
            if progress.phase == .finished {
                finalizeElapsedSession()
                if shouldPlay() { WKInterfaceDevice.current().play(.success) }
                return
            }
            if progress.intervalIndex != lastInterval {
                lastInterval = progress.intervalIndex
                if shouldPlay() { WKInterfaceDevice.current().play(progress.phase == .work ? .start : .stop) }
            }
        }
    }

    private func finalizeElapsedSession() {
        guard let session, session.endedAt == nil, session.progress().phase == .finished else { return }
        end(sessionID: session.id)
    }

    private func storedSession(for accountID: String?) -> FWBHIITSession? {
        guard !isAudit, let data = defaults.data(forKey: storageKey(for: accountID)),
              let stored = try? JSONDecoder().decode(FWBHIITSession.self, from: data), stored.plan.isValid else { return nil }
        return stored
    }

    private func replaceSession(_ value: FWBHIITSession?) {
        session = value
        guard !isAudit else { return }
        let key = storageKey(for: startedForAccountID)
        if let value, let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        } else if value == nil {
            defaults.removeObject(forKey: key)
        }
    }

    private func setAppleTracking(_ enabled: Bool, sessionID: UUID) {
        tracksAppleWorkout = enabled
        guard !isAudit else { return }
        let key = appleTrackingKey(sessionID)
        if enabled { defaults.set(true, forKey: key) }
        else { defaults.removeObject(forKey: key) }
    }

    private func appleTrackingKey(_ sessionID: UUID) -> String {
        "fwb.watch.hiit.appleWorkout." + sessionID.uuidString
    }

    private func storageKey(for accountID: String?) -> String {
        "fwb.watch.hiit.session.v1." + (accountID.map { "account.\($0)" } ?? "device")
    }
}

struct WatchHIITTimerView: View {
    @ObservedObject var timer: WatchHIITTimerStore
    @ObservedObject var store: FWBWatchStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .title) private var countdownSize: CGFloat = 42
    @State private var plan = FWBHIITPlan.standard
    @State private var showMovements = false
    @AppStorage("watchHIITTrackAppleWorkout") private var trackAppleWorkout = false
    @State private var endSessionID: UUID?

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if let session = timer.session {
                    let progress = session.progress()
                    if progress.phase == .finished {
                        finishSummary(session.summary(), sessionID: session.id)
                    } else if progress.isPaused {
                        countdown(progress, session: session)
                    } else {
                        TimelineView(.periodic(from: .now, by: 0.25)) { context in
                            let progress = session.progress(at: context.date)
                            if progress.phase == .finished {
                                finishSummary(session.summary(at: context.date), sessionID: session.id)
                            } else {
                                countdown(progress, session: session)
                            }
                        }
                    }
                } else {
                    setup
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 8)
        }
        .navigationTitle("HIIT Timer")
        .sheet(isPresented: $showMovements) {
            WatchHIITMovementsView(movements: $plan.movements)
        }
        .onChange(of: store.context.accountID) { _, _ in
            plan = .standard
            showMovements = false
            endSessionID = nil
        }
        .confirmationDialog(
            "End and save this HIIT workout?",
            isPresented: Binding(
                get: { endSessionID != nil },
                set: { if !$0 { endSessionID = nil } }
            ),
            titleVisibility: .visible,
            presenting: endSessionID
        ) { sessionID in
            Button("End Workout") { timer.end(sessionID: sessionID) }
        }
    }

    private var setup: some View {
        VStack(spacing: 8) {
            Picker("Workout type", selection: $plan.workoutType) {
                ForEach(FWBHIITWorkoutType.allCases) { type in
                    Text(type.title).tag(type)
                }
            }
            .accessibilityIdentifier("watch.hiit.workoutType")
            setting("Work", value: $plan.workSeconds, range: FWBHIITPlan.workRange, unit: "s", id: "work")
            setting("Rest", value: $plan.restSeconds, range: FWBHIITPlan.restRange, unit: "s", id: "rest")
            setting("Rounds", value: $plan.rounds, range: FWBHIITPlan.roundRange, unit: nil, id: "rounds")
            Button { showMovements = true } label: {
                Label("Movements · \(plan.movements.count)", systemImage: "list.bullet").watchWrappedText()
            }
            .buttonStyle(FWBWatchActionStyle(prominent: false))
            .accessibilityIdentifier("watch.hiit.movements")

            if plan.isValid {
                Text("Total \(watchHIITDurationLabel(plan.totalSeconds))")
                    .font(.caption2).foregroundStyle(.secondary).watchWrappedText()
            } else {
                Text("Keep the total at 24 hours or less.")
                    .font(.caption2).foregroundStyle(.secondary).watchWrappedText()
            }

            if !timer.isAudit {
                Toggle(isOn: $trackAppleWorkout) {
                    Text("Track with Apple Workout").font(.caption).watchWrappedText()
                }
                if trackAppleWorkout {
                    Text("Apple Watch records active calories and saves them with the workout in Apple Health.")
                        .font(.caption2).foregroundStyle(.secondary).watchWrappedText()
                }
            }
            Button {
                Task {
                    await timer.start(plan, withAppleWorkout: trackAppleWorkout,
                                      haptics: scenePhase == .active && store.hapticsEnabled)
                }
            } label: {
                Label(timer.isStarting ? "Starting…" : "Start HIIT", systemImage: "play.fill").watchWrappedText()
            }
            .buttonStyle(FWBWatchActionStyle())
            .disabled(!plan.isValid || timer.isStarting)
            .accessibilityIdentifier("watch.hiit.start")
        }
    }

    private func setting(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, unit: String?, id: String) -> some View {
        Stepper(value: value, in: range) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption2).foregroundStyle(.secondary)
                Text(unit.map { "\(value.wrappedValue) \($0)" } ?? String(value.wrappedValue))
                    .font(.callout.weight(.semibold)).monospacedDigit()
            }
        }
        .accessibilityIdentifier("watch.hiit.setup.\(id)")
    }

    private func countdown(_ progress: FWBHIITProgress, session: FWBHIITSession) -> some View {
        VStack(spacing: 5) {
            Text(progress.phase == .work ? "Work" : "Rest")
                .font(.headline).watchWrappedText()
                .accessibilityIdentifier("watch.hiit.phase")
            if progress.isPaused {
                Text("Paused").font(.caption2).foregroundStyle(.secondary)
            }
            Text(watchHIITDurationLabel(progress.remainingSeconds))
                .font(.system(size: countdownSize, weight: .bold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity)
                .foregroundStyle(progress.phase == .rest ? FWBWatchTheme.secondaryAccent : FWBWatchTheme.primary)
                .accessibilityLabel(Text("\(progress.remainingSeconds) seconds remaining"))
                .accessibilityIdentifier("watch.hiit.countdown")
            Text("Round \(progress.round) of \(session.plan.rounds)").font(.caption).watchWrappedText()
                .accessibilityIdentifier("watch.hiit.round")
            if let movement = progress.movement {
                Text(movement).font(.caption.weight(.semibold)).watchWrappedText()
            }
            if let next = progress.nextLabel {
                Text("Next: \(next)").font(.caption2).foregroundStyle(.secondary).watchWrappedText()
                    .accessibilityIdentifier("watch.hiit.next")
            }
            Button(progress.isPaused ? "Resume" : "Pause") { timer.pauseOrResume(sessionID: session.id) }
                .buttonStyle(FWBWatchActionStyle())
                .disabled(timer.isStarting)
                .accessibilityIdentifier("watch.hiit.pauseResume")
            if let message = timer.appleWorkoutMessage {
                Text(message).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
            }
            Button("End") { endSessionID = session.id }
                .buttonStyle(FWBWatchActionStyle(prominent: false))
                .disabled(timer.isStarting)
                .accessibilityIdentifier("watch.hiit.end")
        }
    }

    private func finishSummary(_ summary: FWBHIITSummary?, sessionID: UUID) -> some View {
        VStack(spacing: 8) {
            Text("HIIT Summary").font(.headline).watchWrappedText()
                .accessibilityIdentifier("watch.hiit.summary")
            if let summary {
                Text(summary.plan.workoutType.title).font(.caption).watchWrappedText()
                    .accessibilityIdentifier("watch.hiit.summary.workoutType")
                Text(watchHIITDurationLabel(summary.elapsedSeconds))
                    .font(.system(size: countdownSize, weight: .bold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(.tint)
                    .accessibilityLabel(Text("\(summary.elapsedSeconds) seconds elapsed"))
                Text("\(summary.completedRounds) of \(summary.plan.rounds) rounds completed")
                    .font(.caption).watchWrappedText()
                switch timer.saveState {
                case .saved(let calories):
                    if let calories {
                        Text("\(calories) active kcal").font(.caption)
                    }
                    Text("Workout saved").font(.caption.weight(.semibold)).watchWrappedText()
                        .accessibilityIdentifier("watch.hiit.saved")
                    doneButton(sessionID: sessionID)
                case .failed(let message):
                    Text(message).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
                    Button("Retry Save") {
                        Task { await timer.saveCompletedWorkout(sessionID: sessionID, to: store) }
                    }
                    .buttonStyle(FWBWatchActionStyle())
                case .saving, nil:
                    ProgressView("Saving Workout…").font(.caption).watchWrappedText()
                }
                if let message = timer.appleWorkoutMessage {
                    Text(message).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
                }
            } else {
                Text("No time was logged.").font(.caption).foregroundStyle(.secondary).watchWrappedText()
                doneButton(sessionID: sessionID)
            }
        }
    }

    private func doneButton(sessionID: UUID) -> some View {
        Button("Done") {
            timer.closeSummary(sessionID: sessionID)
            dismiss()
        }
        .buttonStyle(FWBWatchActionStyle())
    }
}

func watchHIITDurationLabel(_ seconds: Int) -> String {
    if seconds >= 3600 {
        return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
    return String(format: "%02d:%02d", seconds / 60, seconds % 60)
}

private struct WatchHIITMovementsView: View {
    @Binding var movements: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var movement = ""

    private var trimmedMovement: String {
        movement.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Movements") {
                    ForEach(movements.indices, id: \.self) { index in
                        Button(role: .destructive) { movements.remove(at: index) } label: {
                            Label(movements[index], systemImage: "minus.circle")
                        }
                        .accessibilityLabel("Remove \(movements[index])")
                    }
                    if movements.count < FWBHIITPlan.maximumMovements {
                        TextField("Movement name", text: $movement)
                        Button("Add Movement") {
                            movements.append(trimmedMovement)
                            movement = ""
                        }
                        .disabled(trimmedMovement.isEmpty || trimmedMovement.count > 100)
                    }
                    Text("Each movement uses the work interval in every round.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Button("Done") { dismiss() }
            }
            .navigationTitle("HIIT Movements")
            .containerBackground(FWBWatchTheme.canvas, for: .navigation)
        }
    }
}
