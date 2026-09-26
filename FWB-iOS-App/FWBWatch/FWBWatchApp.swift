import SwiftUI

@main
struct FWBWatchApp: App {
    @StateObject private var store = FWBWatchStore.shared
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            FWBWatchHomeView(store: store)
                .tint(Color(red: 0.80, green: 1, blue: 0.12))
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
    @State private var showSettings = false
    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    if let timer = store.timer, timer.phase != .idle {
                        WatchRestTimerView(store: store).id("watch.rest")
                    }
                    if let workout = store.context.workout {
                        WatchSetEntryView(store: store, workout: workout).id(workout.setID)
                    } else {
                        Image(systemName: "dumbbell.fill").font(.largeTitle).foregroundStyle(.tint)
                        Text("Ready when you are").font(.headline)
                        Text(store.message).font(.footnote).foregroundStyle(.secondary)
                    }
                    if store.timer == nil || store.timer?.phase == .idle {
                        WatchRestTimerView(store: store)
                    }
                    if !store.pending.isEmpty {
                        Label("\(store.pending.count) action\(store.pending.count == 1 ? "" : "s") waiting to sync", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    VStack(spacing: 8) {
                        if let bpm = heartRate.heartRate {
                            Label("\(Int(bpm.rounded())) BPM", systemImage: "heart.fill").foregroundStyle(.red).font(.title3.bold())
                        }
                        Text(heartRate.message).font(.caption2).foregroundStyle(.secondary)
                        Button(heartRate.isRunning ? "Stop heart rate" : "Measure heart rate") {
                            if heartRate.isRunning { heartRate.stop() }
                            else { Task { await heartRate.start() } }
                        }
                        .disabled(heartRate.isWorking)
                        .accessibilityIdentifier("watch.heartRate")
                    }
                    Button("Refresh from iPhone") { store.reconnect() }
                        .font(.footnote)
                    Button { showSettings = true } label: { Label("Timer settings", systemImage: "gearshape") }
                }
                .padding(.horizontal, 4)
            }
            .onChange(of: store.timer?.id) { _, _ in
                if store.timer?.phase != .idle {
                    withAnimation { proxy.scrollTo("watch.rest", anchor: .top) }
                }
            }
            }
            .navigationTitle("FWB")
            .sheet(isPresented: $showSettings) { WatchTimerSettings(store: store) }
        }
    }
}

private struct WatchSetEntryView: View {
    @ObservedObject var store: FWBWatchStore
    let workout: FWBWatchWorkoutSnapshot
    @State private var weight: Double = 0
    @State private var count = 10
    var body: some View {
        VStack(spacing: 9) {
            Text(workout.title).font(.caption2).foregroundStyle(.secondary)
            Text(workout.exerciseName).font(.headline).multilineTextAlignment(.center)
            Text("Set \(workout.setNumber) of \(workout.totalSets)")
                .font(.caption).foregroundStyle(.secondary)
            Stepper(value: $weight, in: 0...100_000, step: workout.weightUnit == "kg" ? 0.5 : 2.5) {
                Text("\(weight.formatted(.number.precision(.fractionLength(0...2)))) \(workout.weightUnit)")
                    .monospacedDigit()
            }.accessibilityLabel("Weight in \(workout.weightUnit)")
            Stepper(value: $count, in: 1...(workout.setType == "timed" ? 86_400 : 10_000)) {
                Text("\(count) \(workout.setType == "timed" ? "seconds" : "reps")").monospacedDigit()
            }.accessibilityLabel(workout.setType == "timed" ? "Duration in seconds" : "Reps")
            Button {
                store.completeSet(weight: weight, reps: count, durationSeconds: workout.setType == "timed" ? Double(count) : nil)
            } label: {
                Label(store.pendingCurrentSet ? "Waiting to sync" : "Log set", systemImage: store.pendingCurrentSet ? "arrow.triangle.2.circlepath" : "checkmark")
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.pendingCurrentSet)
            .accessibilityIdentifier("watch.logSet")
            Text(store.message).font(.caption2).foregroundStyle(.secondary)
        }
        .onAppear {
            weight = workout.suggestedWeight ?? 0
            count = workout.setType == "timed" ? Int(workout.suggestedDurationSeconds ?? 30) : (workout.suggestedReps ?? 10)
        }
    }
}

private struct WatchRestTimerView: View {
    @ObservedObject var store: FWBWatchStore
    var body: some View {
        VStack(spacing: 8) {
            if let timer = store.timer, timer.phase != .idle {
                Text(timer.phase == .complete ? "Rest complete" : "Rest timer").font(.headline)
                Text(String(format: "%02d:%02d", store.remainingSeconds / 60, store.remainingSeconds % 60))
                    .font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.tint)
                    .accessibilityIdentifier("watch.countdown")
                Text(timer.exerciseName).font(.caption2).foregroundStyle(.secondary)
                if timer.phase == .running || timer.phase == .paused {
                    Button(timer.phase == .paused ? "Resume" : "Pause") { store.pauseOrResume() }
                        .accessibilityIdentifier("watch.pauseResume")
                }
                HStack {
                    Button("Restart") { store.restartTimer() }.accessibilityIdentifier("watch.restart")
                    Button("Clear") { store.stopTimer() }
                }.font(.footnote)
            } else {
                Text("Start a rest timer").font(.headline)
                HStack {
                    ForEach([60, 90, 120], id: \.self) { seconds in
                        Button("\(seconds)s") { store.startStandaloneTimer(seconds: seconds) }
                            .accessibilityLabel("Start \(seconds) second rest timer")
                    }
                }
            }
            if !store.alertsEnabled {
                Text("Enable timer alerts to get a wrist alert when the screen is off.")
                    .font(.caption2).foregroundStyle(.secondary)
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
                Toggle("In-app wrist taps", isOn: $store.hapticsEnabled)
                Text("Rest alerts run on your Watch, including while you use FWB on iPhone. Sound and background haptics follow your Watch notification settings.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Done") { dismiss() }
            }.navigationTitle("Timer settings")
        }
    }
}
