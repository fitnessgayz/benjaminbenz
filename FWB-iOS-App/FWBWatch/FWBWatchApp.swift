import SwiftUI

private enum FWBWatchTheme {
    static let primary = Color(red: 214 / 255, green: 255 / 255, blue: 53 / 255)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var store: FWBWatchStore
    @StateObject private var heartRate = WatchHeartRateStore.shared
    @State private var showSettings = false
    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 12) {
                    if let timer = store.timer, timer.phase != .idle {
                        WatchRestTimerView(store: store).id("watch.rest")
                    }
                    if let workout = store.context.workout {
                        WatchSetEntryView(store: store, workout: workout).id(workout.setID)
                    } else {
                        Image(systemName: "dumbbell.fill").font(.title3).foregroundStyle(.tint)
                        Text("Ready when you are").font(.footnote.weight(.semibold)).watchWrappedText()
                        Text(store.message).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
                    }
                    if store.timer == nil || store.timer?.phase == .idle {
                        WatchRestTimerView(store: store)
                    }
                    if !store.pending.isEmpty {
                        Label("\(store.pending.count) action\(store.pending.count == 1 ? "" : "s") waiting to sync", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption2).foregroundStyle(.secondary).watchWrappedText()
                    }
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
                        .font(.footnote)
                        .disabled(heartRate.isWorking)
                        .accessibilityIdentifier("watch.heartRate")
                    }
                    Button("Refresh from iPhone") { store.reconnect() }
                        .font(.footnote)
                    Button { showSettings = true } label: {
                        Label("Timer settings", systemImage: "gearshape").watchWrappedText()
                    }
                    .accessibilityIdentifier("watch.settings")
                }
                .font(.footnote)
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 4)
                .padding(.bottom, 8)
            }
            .onChange(of: store.timer?.id) { _, _ in
                if store.timer?.phase != .idle {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        proxy.scrollTo("watch.rest", anchor: .top)
                    }
                }
            }
            }
            .navigationTitle("FWB Training")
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
            Text(workout.title).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
            Text(workout.exerciseName).font(.footnote.weight(.semibold)).watchWrappedText()
            Text("Set \(workout.setNumber) of \(workout.totalSets)")
                .font(.caption2).foregroundStyle(.secondary).watchWrappedText()
            WatchValueStepper(
                title: "Weight", value: "\(weight.formatted(.number.precision(.fractionLength(0...2)))) \(workout.weightUnit)",
                identifier: "weight", canDecrease: weight > 0, canIncrease: weight < 100_000,
                decrease: { weight = max(0, weight - weightStep) },
                increase: { weight = min(100_000, weight + weightStep) }
            )
            WatchValueStepper(
                title: workout.setType == "timed" ? "Duration" : "Reps",
                value: "\(count) \(workout.setType == "timed" ? "sec" : "reps")",
                identifier: "count", canDecrease: count > 1, canIncrease: count < maximumCount,
                decrease: { count = max(1, count - 1) }, increase: { count = min(maximumCount, count + 1) }
            )
            Button {
                store.completeSet(weight: weight, reps: count, durationSeconds: workout.setType == "timed" ? Double(count) : nil)
            } label: {
                Label(store.pendingCurrentSet ? "Waiting to sync" : "Log set", systemImage: store.pendingCurrentSet ? "arrow.triangle.2.circlepath" : "checkmark")
                    .watchWrappedText()
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.pendingCurrentSet)
            .accessibilityIdentifier("watch.logSet")
            Text(store.message).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
        }
        .onAppear {
            weight = workout.suggestedWeight ?? 0
            count = workout.setType == "timed" ? Int(workout.suggestedDurationSeconds ?? 30) : (workout.suggestedReps ?? 10)
        }
    }

    private var weightStep: Double { workout.weightUnit == "kg" ? 0.5 : 2.5 }
    private var maximumCount: Int { workout.setType == "timed" ? 86_400 : 10_000 }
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

    var body: some View {
        VStack(spacing: 4) {
            Text(title).font(.caption2).foregroundStyle(.secondary).watchWrappedText()
            Text(value)
                .font(.body.weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("watch.\(identifier).value")
            HStack(spacing: 8) {
                adjustmentButton("minus", label: "Decrease \(title.lowercased())", enabled: canDecrease, action: decrease)
                adjustmentButton("plus", label: "Increase \(title.lowercased())", enabled: canIncrease, action: increase)
            }
        }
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

private extension View {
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
                Text("Rest alerts run on your Watch, including while you use FWB on iPhone. Sound and background haptics follow your Watch notification settings.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Done") { dismiss() }
            }
            .font(.footnote)
            .navigationTitle("Timer")
        }
    }
}
