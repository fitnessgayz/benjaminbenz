import SwiftUI
import UIKit

struct HIITTimerView: View {
    let clientEmail: String
    var previewMode = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.clientNavigationTabIsSelected) private var isSelectedTab
    @AppStorage("restTimerHapticsEnabled") private var hapticsEnabled = true
    @AppStorage("workoutKeepScreenAwake") private var keepScreenAwake = false
    @State private var work = FWBHIITPlan.standard.workSeconds
    @State private var rest = FWBHIITPlan.standard.restSeconds
    @State private var rounds = FWBHIITPlan.standard.rounds
    @State private var movementNames = ""
    @State private var session: FWBHIITSession?
    @State private var now = Date()
    @State private var isLoaded = false
    @State private var isConfirmingEnd = false
    @State private var isConfirmingDiscard = false
    @State private var isSaving = false
    @State private var saveStatus: String?
    @State private var saveError: String?
    @State private var screenAwakeOwner = UUID()
    @FocusState private var isEditing: Bool

    private var plan: FWBHIITPlan {
        let movements = movementNames.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return FWBHIITPlan(workSeconds: work, restSeconds: rest, rounds: rounds, movements: movements)
    }

    private var progress: FWBHIITProgress? { session?.progress(at: now) }
    private var shouldTick: Bool {
        guard let progress else { return false }
        return scenePhase == .active && isSelectedTab && progress.phase != .finished && !progress.isPaused
    }

    private var persistenceKey: String {
        let email = clientEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let account = ContinuitySync.stableUUID(namespace: "gruntr-hiit-timer", name: email)
        return "gruntr.hiit.\(account.uuidString.lowercased())"
    }

    var body: some View {
        GeometryReader { geometry in
            let useColumns = geometry.size.width >= 650 && !dynamicTypeSize.isAccessibilitySize
            ScrollView {
                Group {
                    if !isLoaded {
                        ProgressView("Loading timer")
                            .frame(maxWidth: .infinity, minHeight: 100)
                    } else if let saveStatus {
                        savedView(saveStatus)
                    } else if let session, let progress {
                        if progress.phase == .finished {
                            if let summary = session.summary(at: now) {
                                summaryView(summary)
                            } else {
                                emptySessionView
                            }
                        } else if useColumns {
                            HStack(alignment: .top, spacing: 22) {
                                timerFace(progress, plan: session.plan)
                                    .frame(maxWidth: .infinity)
                                timerDetails(progress, plan: session.plan)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } else {
                            VStack(spacing: 20) {
                                timerFace(progress, plan: session.plan)
                                timerDetails(progress, plan: session.plan)
                            }
                        }
                    } else if useColumns {
                        HStack(alignment: .top, spacing: 22) {
                            setupFields.frame(maxWidth: .infinity)
                            setupLaunch.frame(maxWidth: .infinity)
                        }
                    } else {
                        VStack(spacing: 18) {
                            setupFields
                            setupLaunch
                        }
                    }
                }
                .frame(maxWidth: 900)
                .padding(FWBLayout.pagePadding)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .observesClientTabDockScroll()
        }
        .foregroundStyle(Color.fwbWarmWhite)
        .background(Color.fwbBackground.ignoresSafeArea())
        .navigationTitle("HIIT Timer")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isSaving)
        .task { restore() }
        .task(id: shouldTick) {
            guard shouldTick else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                tick()
                if !shouldTick { return }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = Date() }
        }
        .onChange(of: isSelectedTab) { _, selected in
            if selected { now = Date() }
        }
        .onChange(of: shouldTick && keepScreenAwake, initial: true) { _, active in
            WorkoutScreenAwake.update(for: screenAwakeOwner, isActive: active)
        }
        .onDisappear {
            WorkoutScreenAwake.update(for: screenAwakeOwner, isActive: false)
        }
        .onChange(of: plan) { _, value in
            if isLoaded && value.isValid { persist(value, suffix: "plan") }
        }
        .confirmationDialog("End this HIIT workout?", isPresented: $isConfirmingEnd, titleVisibility: .visible) {
            Button("End Workout", role: .destructive) { update { $0.end(at: $1) } }
        } message: {
            Text("You can save the time and rounds you completed.")
        }
        .confirmationDialog("Discard this workout?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
            Button("Discard Workout", role: .destructive) { clearSession() }
        } message: {
            Text("This workout will be removed from the timer.")
        }
    }

    private var setupFields: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Set up your intervals").font(FWBFont.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            numberField("Work", value: $work, range: FWBHIITPlan.workRange, step: 5, unit: "sec", identifier: "hiit.workSeconds")
            numberField("Rest", value: $rest, range: FWBHIITPlan.restRange, step: 5, unit: "sec", identifier: "hiit.restSeconds")
            numberField("Rounds", value: $rounds, range: FWBHIITPlan.roundRange, step: 1, identifier: "hiit.rounds")
            FWBRule()
            Text("Movements (optional)").font(FWBFont.subheadline.weight(.bold))
            TextField("One movement per line", text: $movementNames, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(2...5)
                .padding(12)
                .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 12))
                .focused($isEditing)
                .accessibilityLabel("Movements, one per line")
                .accessibilityIdentifier("hiit.movements")
            Text("Each movement gets a work interval before the round’s rest.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
        }
    }

    private var setupLaunch: some View {
        VStack(alignment: .leading, spacing: 12) {
            if plan.isValid {
                LabeledContent("Total time", value: Self.clock(plan.totalSeconds))
                    .font(FWBFont.subheadline.weight(.semibold))
                    .monospacedDigit()
            } else {
                Text("Use 1–600 work seconds, 0–600 rest seconds, and 1–99 rounds. Use up to 12 short movement names and a total time of 24 hours or less.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbRed)
            }
            Button {
                isEditing = false
                let start = Date()
                now = start
                session = FWBHIITSession(plan: plan, startedAt: start)
                persist(session, suffix: "active")
            } label: {
                Label("Start Timer", systemImage: "play.fill")
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(!plan.isValid)
            .accessibilityIdentifier("hiit.start")
        }
        .padding(16)
        .background(Color.fwbCard.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
    }

    private func numberField(
        _ title: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int,
        unit: String? = nil, identifier: String
    ) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Text(title)
                .font(FWBFont.subheadline.weight(.semibold))
                .accessibilityHidden(true)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            HStack(spacing: 6) {
                TextField(title, value: value, format: .number.grouping(.never))
                    .font(FWBFont.body.weight(.bold))
                    .monospacedDigit()
                    .keyboardType(.numberPad)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.trailing)
                    .frame(minWidth: 40, idealWidth: 44, maxWidth: 90, minHeight: 44)
                    .focused($isEditing)
                    .accessibilityLabel(unit == nil ? title : "\(title) in seconds")
                    .accessibilityIdentifier(identifier)
                if let unit {
                    Text(unit).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted).accessibilityHidden(true)
                }
                Stepper(
                    "Adjust \(title.lowercased())",
                    onIncrement: {
                        let current = min(range.upperBound, max(range.lowerBound, value.wrappedValue))
                        value.wrappedValue = min(range.upperBound, current + step)
                    },
                    onDecrement: {
                        let current = min(range.upperBound, max(range.lowerBound, value.wrappedValue))
                        value.wrappedValue = max(range.lowerBound, current - step)
                    }
                )
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    private func timerFace(_ progress: FWBHIITProgress, plan: FWBHIITPlan) -> some View {
        let isRest = progress.phase == .rest
        let tint = isRest ? Color.fwbLime : Color.fwbGoldText
        let interval = isRest ? plan.restSeconds : plan.workSeconds
        return VStack(spacing: 12) {
            Text(isRest ? "REST" : "WORK")
                .font(FWBFont.headline.weight(.bold))
                .tracking(3)
                .foregroundStyle(tint)
                .accessibilityIdentifier("hiit.phase")
            Text(Self.clock(progress.remainingSeconds))
                .font(.system(size: 76, weight: .bold, design: .rounded).monospacedDigit())
                .minimumScaleFactor(0.55)
                .lineLimit(1)
                .accessibilityLabel(Self.spokenTime(progress.remainingSeconds))
                .accessibilityIdentifier("hiit.countdown")
            ProgressView(value: Double(progress.remainingSeconds), total: Double(max(1, interval)))
                .tint(tint)
                .accessibilityHidden(true)
            if progress.isPaused {
                Label("Paused", systemImage: "pause.fill")
                    .font(FWBFont.subheadline.weight(.semibold))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 21))
    }

    private func timerDetails(_ progress: FWBHIITProgress, plan: FWBHIITPlan) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Round \(progress.round) of \(plan.rounds)")
                .font(FWBFont.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("hiit.currentRound")
            if let movement = progress.movement, progress.phase == .work {
                Text(movement)
                    .font(FWBFont.headline)
                    .accessibilityIdentifier("hiit.currentMovement")
            }
            if let next = progress.nextLabel {
                LabeledContent("Up next", value: next)
                    .font(FWBFont.subheadline)
                    .accessibilityIdentifier("hiit.upNext")
            }
            Button {
                if progress.isPaused {
                    update { $0.resume(at: $1) }
                } else {
                    update { $0.pause(at: $1) }
                }
            } label: {
                Label(progress.isPaused ? "Resume" : "Pause", systemImage: progress.isPaused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .accessibilityIdentifier("hiit.pauseResume")
            Button("End Workout") { isConfirmingEnd = true }
                .buttonStyle(FWBSecondaryButtonStyle())
                .accessibilityIdentifier("hiit.end")
        }
    }

    private func summaryView(_ summary: FWBHIITSummary) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Label(summary.completedRounds == summary.plan.rounds ? "Workout Complete" : "Workout Ended",
                  systemImage: "checkmark.circle")
                .font(FWBFont.title2.weight(.bold))
                .foregroundStyle(Color.fwbGoldText)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("hiit.summary")
            LabeledContent("Elapsed time", value: Self.clock(summary.elapsedSeconds)).monospacedDigit()
            LabeledContent("Rounds completed", value: "\(summary.completedRounds) of \(summary.plan.rounds)")
            if let saveError {
                Text(saveError).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
            }
            Button { save(summary) } label: {
                Label(isSaving ? "Saving…" : "Save to Logs", systemImage: "checkmark")
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(isSaving)
            .accessibilityIdentifier("hiit.save")
            Button("Discard Workout", role: .destructive) { isConfirmingDiscard = true }
                .buttonStyle(FWBSecondaryButtonStyle())
                .disabled(isSaving)
        }
        .frame(maxWidth: 480)
    }

    private var emptySessionView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("No time was recorded.").font(FWBFont.headline)
            Button("Back to Timer Setup") { clearSession() }
                .buttonStyle(FWBPrimaryButtonStyle())
        }
    }

    private func savedView(_ status: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(status, systemImage: "checkmark.circle.fill")
                .font(FWBFont.headline)
                .foregroundStyle(Color.fwbGoldText)
                .accessibilityIdentifier("hiit.saved")
            Button("Done") { dismiss() }
                .buttonStyle(FWBPrimaryButtonStyle())
        }
        .frame(maxWidth: 480)
    }

    private func tick() {
        let previous = progress
        now = Date()
        if let previous, let progress, hapticsEnabled, scenePhase == .active,
           previous.intervalIndex != progress.intervalIndex || previous.phase != progress.phase {
            switch progress.phase {
            case .work: UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            case .rest: UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            case .finished: UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
    }

    private func update(_ change: (inout FWBHIITSession, Date) -> Void) {
        guard var session else { return }
        let date = Date()
        change(&session, date)
        self.session = session
        now = date
        persist(session, suffix: "active")
    }

    private func restore() {
        guard !isLoaded else { return }
        if !previewMode {
            let defaults = UserDefaults.standard
            if let data = defaults.data(forKey: "\(persistenceKey).plan"),
               let saved = try? JSONDecoder().decode(FWBHIITPlan.self, from: data), saved.isValid {
                work = saved.workSeconds
                rest = saved.restSeconds
                rounds = saved.rounds
                movementNames = saved.movements.joined(separator: "\n")
            }
            if let data = defaults.data(forKey: "\(persistenceKey).active"),
               let saved = try? JSONDecoder().decode(FWBHIITSession.self, from: data), saved.plan.isValid {
                session = saved
            }
        }
        now = Date()
        isLoaded = true
    }

    private func persist<T: Encodable>(_ value: T?, suffix: String) {
        guard !previewMode else { return }
        let key = "\(persistenceKey).\(suffix)"
        if let value, let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        } else if value == nil {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    private func clearSession() {
        session = nil
        saveError = nil
        persist(session, suffix: "active")
    }

    private func save(_ summary: FWBHIITSummary) {
        guard !isSaving, summary.id == session?.id else { return }
        if previewMode {
            clearSession()
            saveStatus = "Workout saved in preview."
            return
        }
        isSaving = true
        saveError = nil
        let dayFormat = DateFormatter()
        dayFormat.locale = Locale(identifier: "en_US_POSIX")
        dayFormat.calendar = Calendar(identifier: .gregorian)
        dayFormat.dateFormat = "yyyy-MM-dd"
        let entryDate = dayFormat.string(from: summary.startedAt)
        Task {
            let result = await WorkoutOfflineSyncStore.shared.save(
                email: clientEmail, sessionID: summary.id,
                workoutTemplateID: HIITWorkoutLog.templateID, workoutTitle: HIITWorkoutLog.title,
                entryDate: entryDate, exercises: [HIITWorkoutLog.exercise], drafts: [HIITWorkoutLog.draft(for: summary)],
                baseRemoteUpdatedAt: nil, isFinished: true, workoutDurationSeconds: summary.elapsedSeconds,
                loggedSetsOnly: true
            )
            isSaving = false
            switch result {
            case .synced, .queued:
                clearSession()
                saveStatus = result == .queued ? "Workout saved on this device. It will sync when you’re back online." : "Workout saved to Logs."
                NotificationCenter.default.post(name: .fwbWorkoutHistoryDidChange, object: nil)
            case .invalid(let message):
                saveError = message
            }
        }
    }

    private static func clock(_ seconds: Int) -> String {
        if seconds >= 3_600 {
            return String(format: "%d:%02d:%02d", seconds / 3_600, seconds % 3_600 / 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private static func spokenTime(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}
