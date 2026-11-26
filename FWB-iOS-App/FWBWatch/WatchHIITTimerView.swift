import SwiftUI
import WatchKit

@MainActor
final class WatchHIITTimerStore: ObservableObject {
    @Published private(set) var session: FWBHIITSession?
    private(set) var startedForAccountID: String?
    private var currentAccountID: String?
    private var didRestore = false
    private let defaults = UserDefaults.standard
    private let isAudit = ProcessInfo.processInfo.arguments.contains("--watch-audit")

    var homeTitle: String {
        guard let session else { return "HIIT Timer" }
        return session.progress().phase == .finished ? "Save HIIT Workout" : "Resume HIIT"
    }

    var activeSessionID: UUID? {
        guard let session, session.endedAt == nil, !session.progress().isPaused else { return nil }
        return session.id
    }

    func restore(for accountID: String?) {
        guard !didRestore || currentAccountID != accountID else {
            finalizeElapsedSession()
            return
        }
        didRestore = true
        currentAccountID = accountID
        startedForAccountID = accountID
        session = storedSession(for: accountID)
        if accountID != nil, session == nil, let unlinked = storedSession(for: nil) {
            startedForAccountID = nil
            session = unlinked
        }
        finalizeElapsedSession()
    }

    func start(_ plan: FWBHIITPlan, haptics: Bool) {
        guard session == nil, plan.isValid else { return }
        startedForAccountID = currentAccountID
        replaceSession(FWBHIITSession(plan: plan))
        if haptics { WKInterfaceDevice.current().play(.start) }
    }

    func pauseOrResume(sessionID: UUID) {
        guard var session, session.id == sessionID else { return }
        if session.progress().isPaused { session.resume() }
        else { session.pause() }
        replaceSession(session)
    }

    func end(sessionID: UUID) {
        guard var session, session.id == sessionID else { return }
        session.end()
        replaceSession(session)
    }

    func clear(sessionID: UUID) {
        guard session?.id == sessionID else { return }
        replaceSession(nil)
        startedForAccountID = currentAccountID
    }

    func trackIntervals(sessionID: UUID, shouldPlay: () -> Bool) async {
        guard let startingSession = session, startingSession.id == sessionID else { return }
        var lastInterval = startingSession.progress().intervalIndex
        // When the app returns to the foreground, restore the current interval
        // without replaying cues that occurred while the screen was inactive.
        finalizeElapsedSession()
        while !Task.isCancelled, activeSessionID == sessionID {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let session, session.id == sessionID, session.endedAt == nil else { return }
            let progress = session.progress()
            if progress.phase == .finished {
                finalizeElapsedSession()
                if shouldPlay() { WKInterfaceDevice.current().play(.success) }
                return
            }
            if progress.intervalIndex != lastInterval {
                lastInterval = progress.intervalIndex
                if !progress.isPaused, shouldPlay() {
                    WKInterfaceDevice.current().play(progress.phase == .work ? .start : .stop)
                }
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
    @State private var discardSessionID: UUID?
    @State private var saveError: String?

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
            discardSessionID = nil
            saveError = nil
        }
        .confirmationDialog(
            "Discard this HIIT workout?",
            isPresented: Binding(
                get: { discardSessionID != nil },
                set: { if !$0 { discardSessionID = nil } }
            ),
            titleVisibility: .visible,
            presenting: discardSessionID
        ) { sessionID in
            Button("Discard HIIT Workout", role: .destructive) {
                timer.clear(sessionID: sessionID)
                dismiss()
            }
        }
    }

    private var setup: some View {
        VStack(spacing: 8) {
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

            Button {
                saveError = nil
                timer.start(plan, haptics: scenePhase == .active && store.hapticsEnabled)
            } label: {
                Label("Start HIIT", systemImage: "play.fill").watchWrappedText()
            }
            .buttonStyle(FWBWatchActionStyle())
            .disabled(!plan.isValid)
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
                .foregroundStyle(progress.phase == .rest ? Color.cyan : Color.accentColor)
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
                .accessibilityIdentifier("watch.hiit.pauseResume")
            Button("End") { timer.end(sessionID: session.id) }
                .buttonStyle(FWBWatchActionStyle(prominent: false))
                .accessibilityIdentifier("watch.hiit.end")
        }
    }

    private func finishSummary(_ summary: FWBHIITSummary?, sessionID: UUID) -> some View {
        VStack(spacing: 8) {
            Text("HIIT Summary").font(.headline).watchWrappedText()
                .accessibilityIdentifier("watch.hiit.summary")
            if let summary {
                Text(watchHIITDurationLabel(summary.elapsedSeconds))
                    .font(.system(size: countdownSize, weight: .bold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(.tint)
                    .accessibilityLabel(Text("\(summary.elapsedSeconds) seconds elapsed"))
                Text("\(summary.completedRounds) of \(summary.plan.rounds) rounds completed")
                    .font(.caption).watchWrappedText()
                Button("Save Workout") {
                    guard timer.session?.id == sessionID else { return }
                    if store.saveHIIT(summary, startedFor: timer.startedForAccountID) {
                        timer.clear(sessionID: sessionID)
                        dismiss()
                    } else {
                        saveError = store.localWorkoutMessage ?? "Couldn’t save this workout. Try again."
                    }
                }
                .buttonStyle(FWBWatchActionStyle())
                .accessibilityIdentifier("watch.hiit.save")
                Button("Discard") { discardSessionID = sessionID }
                    .buttonStyle(FWBWatchActionStyle(prominent: false))
                if let saveError {
                    Text(saveError).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
                }
            } else {
                Text("No time was logged.").font(.caption).foregroundStyle(.secondary).watchWrappedText()
                Button("Done") {
                    timer.clear(sessionID: sessionID)
                    dismiss()
                }
                .buttonStyle(FWBWatchActionStyle())
            }
        }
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
        }
    }
}
