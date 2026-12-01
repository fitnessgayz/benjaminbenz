import AVFAudio
import SwiftUI
import UIKit

struct HIITTimerView: View {
    private enum SaveState: Equatable {
        case pending
        case saving
        case saved(String)
        case failed(String)
    }

    private struct SaveFailure: Codable {
        let sessionID: UUID
        let message: String
    }

    let clientEmail: String
    var previewMode = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.clientNavigationTabIsSelected) private var isSelectedTab
    @AppStorage("restTimerHapticsEnabled") private var hapticsEnabled = true
    @AppStorage("hiitTimerSoundsEnabled") private var soundsEnabled = false
    @AppStorage("hiitTimerWorkCue") private var workCue = HIITTimerCue.workBeep
    @AppStorage("hiitTimerRestCue") private var restCue = HIITTimerCue.restBeep
    @AppStorage("hiitTimerCueVolume") private var cueVolume = 1.0
    @State private var workoutType = FWBHIITPlan.standard.workoutType
    @State private var work = FWBHIITPlan.standard.workSeconds
    @State private var rest = FWBHIITPlan.standard.restSeconds
    @State private var rounds = FWBHIITPlan.standard.rounds
    @State private var movementNames = ""
    @State private var startCountdown: Int?
    @State private var session: FWBHIITSession?
    @State private var now = Date()
    @State private var isLoaded = false
    @State private var isConfirmingEnd = false
    @State private var isConfirmingDiscard = false
    @State private var saveState = SaveState.pending
    @State private var isVisible = false
    @State private var screenAwakeOwner = UUID()
    @State private var cuePlayer = HIITCuePlayer()
    @FocusState private var isEditing: Bool

    private var plan: FWBHIITPlan {
        let movements = movementNames.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return FWBHIITPlan(workSeconds: work, restSeconds: rest, rounds: rounds, movements: movements,
                           workoutType: workoutType)
    }

    private var progress: FWBHIITProgress? { session?.progress(at: now) }
    private var shouldTick: Bool {
        guard let progress else { return false }
        return scenePhase == .active && isVisible && isSelectedTab && progress.phase != .finished && !progress.isPaused
    }

    private var completedSummary: FWBHIITSummary? {
        guard isLoaded, progress?.phase == .finished else { return nil }
        return session?.summary(at: now)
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
                    } else if let session, let progress {
                        if progress.phase == .finished {
                            if let summary = completedSummary {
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
        .toolbar { WorkoutMusicToolbarItem() }
        .navigationBarBackButtonHidden(saveState == .saving)
        .task { restore() }
        .onAppear {
            isVisible = true
            now = Date()
        }
        .task(id: shouldTick) {
            guard shouldTick else { return }
            while let deadline = session?.nextSecond(after: now) {
                do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) } catch { return }
                guard !Task.isCancelled, shouldTick else { return }
                tick()
            }
        }
        .task(id: startCountdown != nil) { await prepareToStart() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                now = Date()
            } else {
                cancelCountdownAndSound()
            }
        }
        .onChange(of: isSelectedTab) { _, selected in
            if selected {
                now = Date()
            } else {
                cancelCountdownAndSound()
            }
        }
        .onChange(of: completedSummary?.id, initial: true) { _, _ in
            guard saveState == .pending, let summary = completedSummary else { return }
            save(summary)
        }
        .onChange(of: shouldTick, initial: true) { _, active in
            WorkoutScreenAwake.update(for: screenAwakeOwner, isActive: active)
        }
        .onChange(of: soundsEnabled) { _, enabled in
            if !enabled { cancelCountdownAndSound() }
        }
        .onDisappear {
            isVisible = false
            cancelCountdownAndSound()
            WorkoutScreenAwake.update(for: screenAwakeOwner, isActive: false)
        }
        .onChange(of: plan) { _, value in
            if isLoaded && value.isValid { persist(value, suffix: "plan") }
        }
        .confirmationDialog("End this HIIT workout?", isPresented: $isConfirmingEnd, titleVisibility: .visible) {
            Button("End Workout", role: .destructive) { update { $0.end(at: $1) } }
        } message: {
            Text("The time and rounds you completed will be saved to Logs.")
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
            LabeledContent {
                Picker("Workout type", selection: $workoutType) {
                    ForEach(FWBHIITWorkoutType.allCases) { type in
                        Text(type.title).tag(type)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .accessibilityIdentifier("hiit.workoutType")
            } label: {
                Text("Workout type").font(FWBFont.subheadline.weight(.semibold))
            }
            .frame(minHeight: 44)
            numberField("Work", value: $work, range: FWBHIITPlan.workRange, step: 5, unit: "sec", identifier: "hiit.workSeconds")
            numberField("Rest", value: $rest, range: FWBHIITPlan.restRange, step: 5, unit: "sec", identifier: "hiit.restSeconds")
            numberField("Rounds", value: $rounds, range: FWBHIITPlan.roundRange, step: 1, identifier: "hiit.rounds")
            soundSettings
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
        .disabled(startCountdown != nil)
    }

    private var soundSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Timer sounds", isOn: $soundsEnabled)
                .font(FWBFont.subheadline.weight(.semibold))
                .tint(Color.fwbLime)
                .accessibilityIdentifier("hiit.timerSounds")
            if soundsEnabled {
                VStack(alignment: .leading, spacing: 8) {
                    soundPicker("Work sound", selection: $workCue,
                                options: [.workBeep, .threeBeeps, .chime, .softGong, .boxingBell, .voiceCountdown, .muted],
                                phase: .work, identifier: "hiit.workSound")
                    FWBRule()
                    soundPicker("Rest sound", selection: $restCue,
                                options: [.restBeep, .whistle, .chime, .softGong, .boxingBell, .voiceCountdown, .muted],
                                phase: .rest, identifier: "hiit.restSound")
                    FWBRule()
                    LabeledContent("Cue volume", value: cueVolume.formatted(.percent.precision(.fractionLength(0))))
                        .font(FWBFont.subheadline.weight(.semibold))
                        .accessibilityHidden(true)
                    Slider(value: $cueVolume, in: 0...1, step: 0.05) {
                        Text("Cue volume")
                    }
                    .tint(Color.fwbLime)
                    .accessibilityValue(cueVolume.formatted(.percent.precision(.fractionLength(0))))
                    .accessibilityIdentifier("hiit.soundVolume")
                }
                .padding(12)
                .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    @ViewBuilder
    private func soundPicker(_ title: String, selection: Binding<HIITTimerCue>,
                             options: [HIITTimerCue], phase: FWBHIITProgress.Phase, identifier: String) -> some View {
        let label = Text(title)
            .font(FWBFont.subheadline.weight(.semibold))
            .accessibilityHidden(true)
        let controls = HStack(spacing: 0) {
            Picker(title, selection: selection) {
                ForEach(options) { cue in Text(cue.title).tag(cue) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(title)
            .accessibilityValue(selection.wrappedValue.title)
            .accessibilityIdentifier(identifier)
            Button("Preview \(title.lowercased())", systemImage: "play.circle") {
                if selection.wrappedValue == .voiceCountdown {
                    cuePlayer.speak("Three, two, one, \(phase.voiceTransition).", volume: cueVolume)
                } else {
                    cuePlayer.play(selection.wrappedValue, volume: cueVolume)
                }
            }
            .labelStyle(.iconOnly)
            .font(FWBFont.body.weight(.semibold))
            .foregroundStyle(Color.fwbHeading)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .buttonStyle(.plain)
            .disabled(selection.wrappedValue == .muted || cueVolume == 0)
            .accessibilityIdentifier("\(identifier).preview")
        }
        let stacked = VStack(alignment: .leading, spacing: 2) {
            label
            controls
        }
        if dynamicTypeSize.isAccessibilitySize {
            stacked
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    label.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 6)
                    controls
                }
                stacked
            }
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
                if canPlaySound && workCue == .voiceCountdown {
                    startCountdown = HIITTimerCue.countdownLength
                } else {
                    startTimer()
                }
            } label: {
                if let startCountdown {
                    Text("Starting in \(startCountdown)…").monospacedDigit()
                } else {
                    Label("Start Timer", systemImage: "play.fill")
                }
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(!plan.isValid || startCountdown != nil)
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
            LabeledContent("Workout type", value: summary.plan.workoutType.title)
            LabeledContent("Elapsed time", value: Self.clock(summary.elapsedSeconds)).monospacedDigit()
            LabeledContent("Rounds completed", value: "\(summary.completedRounds) of \(summary.plan.rounds)")
            switch saveState {
            case .pending, .saving:
                ProgressView("Saving workout…")
                    .accessibilityIdentifier("hiit.saving")
            case .saved(let status):
                Label(status, systemImage: "checkmark.circle.fill")
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbGoldText)
                    .accessibilityIdentifier("hiit.saved")
                Button("Done") { dismiss() }
                    .buttonStyle(FWBPrimaryButtonStyle())
            case .failed(let message):
                Text(message).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
                Button("Retry Save") { save(summary) }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .accessibilityIdentifier("hiit.retrySave")
                Button("Discard Workout", role: .destructive) { isConfirmingDiscard = true }
                    .buttonStyle(FWBSecondaryButtonStyle())
            }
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

    private func tick() {
        let previous = progress
        now = Date()
        guard let previous, let progress else { return }
        guard previous.intervalIndex != progress.intervalIndex || previous.phase != progress.phase else {
            if canPlaySound, previous.remainingSeconds != progress.remainingSeconds,
               let nextPhase = progress.nextPhase, cue(for: nextPhase) == .voiceCountdown,
               let word = HIITTimerCue.countdownWord(progress.remainingSeconds) {
                cuePlayer.speak(word, volume: cueVolume, queued: true)
            }
            return
        }
        playCue(for: progress.phase)
        guard hapticsEnabled else { return }
        switch progress.phase {
        case .work: UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        case .rest: UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        case .finished: UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    private func prepareToStart() async {
        guard startCountdown != nil else { return }
        let deadline = Date().addingTimeInterval(Double(HIITTimerCue.countdownLength))
        for count in (1...HIITTimerCue.countdownLength).reversed() {
            guard !Task.isCancelled, startCountdown != nil else { return }
            startCountdown = count
            if let word = HIITTimerCue.countdownWord(count) {
                cuePlayer.speak(word, volume: cueVolume, queued: true)
            }
            let next = deadline.addingTimeInterval(Double(1 - count))
            do { try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow))) } catch { return }
        }
        guard !Task.isCancelled, startCountdown != nil else { return }
        startCountdown = nil
        startTimer()
    }

    private func startTimer() {
        let start = Date()
        now = start
        session = FWBHIITSession(plan: plan, startedAt: start)
        persist(session, suffix: "active")
        playCue(for: .work)
    }

    private func cancelCountdownAndSound() {
        startCountdown = nil
        cuePlayer.stop()
    }

    private var canPlaySound: Bool { soundsEnabled && cueVolume > 0 }

    private func cue(for phase: FWBHIITProgress.Phase) -> HIITTimerCue {
        switch phase {
        case .work: workCue
        case .rest: restCue
        case .finished: .finished
        }
    }

    private func playCue(for phase: FWBHIITProgress.Phase) {
        guard canPlaySound else { return }
        let cue = cue(for: phase)
        if cue == .voiceCountdown {
            cuePlayer.speak(phase.voiceTransition, volume: cueVolume)
        } else {
            cuePlayer.play(cue, volume: cueVolume)
        }
    }

    private func update(_ change: (inout FWBHIITSession, Date) -> Void) {
        guard var session else { return }
        let date = Date()
        change(&session, date)
        self.session = session
        now = date
        if session.progress(at: date).isPaused || session.endedAt != nil { cuePlayer.stop() }
        persist(session, suffix: "active")
    }

    private func restore() {
        guard !isLoaded else { return }
        if !previewMode {
            let defaults = UserDefaults.standard
            if let data = defaults.data(forKey: "\(persistenceKey).plan"),
               let saved = try? JSONDecoder().decode(FWBHIITPlan.self, from: data), saved.isValid {
                workoutType = saved.workoutType
                work = saved.workSeconds
                rest = saved.restSeconds
                rounds = saved.rounds
                movementNames = saved.movements.joined(separator: "\n")
            }
            if let data = defaults.data(forKey: "\(persistenceKey).active"),
               let saved = try? JSONDecoder().decode(FWBHIITSession.self, from: data), saved.plan.isValid {
                session = saved
                if let data = defaults.data(forKey: "\(persistenceKey).saveFailure"),
                   let failure = try? JSONDecoder().decode(SaveFailure.self, from: data), failure.sessionID == saved.id {
                    saveState = .failed(failure.message)
                }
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
        if let session { removePersistedSession(session.id) }
        session = nil
        saveState = .pending
    }

    private func removePersistedSession(_ id: UUID) {
        guard !previewMode,
              let data = UserDefaults.standard.data(forKey: "\(persistenceKey).active"),
              let saved = try? JSONDecoder().decode(FWBHIITSession.self, from: data), saved.id == id else { return }
        persist(nil as FWBHIITSession?, suffix: "active")
        persist(nil as SaveFailure?, suffix: "saveFailure")
    }

    private func save(_ summary: FWBHIITSummary) {
        guard var session, summary.id == session.id else { return }
        switch saveState {
        case .pending, .failed: break
        case .saving, .saved: return
        }
        if previewMode {
            saveState = .saved("Workout completed in preview.")
            return
        }
        saveState = .saving
        if session.endedAt == nil {
            session.end(at: now)
            self.session = session
            persist(session, suffix: "active")
        }
        let dayFormat = DateFormatter()
        dayFormat.locale = Locale(identifier: "en_US_POSIX")
        dayFormat.calendar = Calendar(identifier: .gregorian)
        dayFormat.dateFormat = "yyyy-MM-dd"
        let entryDate = dayFormat.string(from: summary.startedAt)
        let title = summary.plan.workoutType.workoutTitle
        Task {
            let result = await WorkoutOfflineSyncStore.shared.save(
                email: clientEmail, sessionID: summary.id,
                workoutTemplateID: HIITWorkoutLog.templateID, workoutTitle: title,
                entryDate: entryDate, exercises: [HIITWorkoutLog.exercise(for: summary)], drafts: [HIITWorkoutLog.draft(for: summary)],
                baseRemoteUpdatedAt: nil, isFinished: true, workoutDurationSeconds: summary.elapsedSeconds,
                loggedSetsOnly: true
            )
            switch result {
            case .synced, .queued:
                removePersistedSession(summary.id)
                saveState = .saved(result == .queued
                    ? "Workout saved on this device. It will sync when you’re back online."
                    : "Workout saved to Logs.")
                NotificationCenter.default.post(name: .fwbWorkoutHistoryDidChange, object: nil)
                await HealthKitWorkoutSyncStore.shared.saveHIITWorkoutIfAuthorized(summary, title: title)
            case .invalid(let message):
                persist(SaveFailure(sessionID: summary.id, message: message), suffix: "saveFailure")
                saveState = .failed(message)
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


private enum HIITTimerCue: String, Identifiable {
    case workBeep = "work"
    case restBeep = "rest"
    case threeBeeps = "three-beeps"
    case chime
    case whistle
    case softGong = "soft-gong"
    case boxingBell = "boxing-bell"
    case voiceCountdown = "voice-countdown"
    case muted
    case finished

    var id: String { rawValue }

    var title: String {
        switch self {
        case .workBeep, .restBeep: "Beep"
        case .threeBeeps: "3 Beeps"
        case .chime: "Chime"
        case .whistle: "Whistle"
        case .softGong: "Soft Gong"
        case .boxingBell: "Boxing Bell"
        case .voiceCountdown: "Voice Countdown"
        case .muted: "None"
        case .finished: "Finished"
        }
    }

    static let countdownLength = 3

    static func countdownWord(_ seconds: Int) -> String? {
        switch seconds {
        case 3: "Three"
        case 2: "Two"
        case 1: "One"
        default: nil
        }
    }
}

private extension FWBHIITProgress.Phase {
    var voiceTransition: String {
        switch self {
        case .work: "Go"
        case .rest: "Rest"
        case .finished: "Finished"
        }
    }
}

@MainActor
final class HIITCuePlayer: NSObject, AVSpeechSynthesizerDelegate {
    private let audioSession = AVAudioSession.sharedInstance()
    private lazy var speaker: AVSpeechSynthesizer = {
        let speaker = AVSpeechSynthesizer()
        speaker.delegate = self
        return speaker
    }()
    private var currentUtterance: AVSpeechUtterance?
    private var player: AVAudioPlayer?
    private var cleanup: Task<Void, Never>?
    private var previousSession: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?

    func playSoftGong(volume: Double) {
        play(.softGong, volume: volume)
    }

    fileprivate func play(_ sound: HIITTimerCue, volume: Double) {
        stop()
        guard sound != .muted, volume.isFinite, volume > 0,
              let url = Bundle.main.url(forResource: sound.rawValue, withExtension: "wav", subdirectory: "HIITCues"),
              let cue = try? AVAudioPlayer(contentsOf: url), configureSession() else { return }
        cue.volume = Float(min(1, volume))
        player = cue
        guard cue.play() else {
            stop()
            return
        }
        let duration = cue.duration
        cleanup = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            self?.stop()
        }
    }

    func speak(_ text: String, volume: Double, queued: Bool = false) {
        guard volume.isFinite, volume > 0 else {
            stop()
            return
        }
        // Keep adjacent numbers in order if the speech engine takes time to start.
        // A phase announcement uses the default so it can play on the transition.
        if !queued || currentUtterance == nil {
            stop()
            guard configureSession() else { return }
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        utterance.volume = Float(min(1, volume))
        currentUtterance = utterance
        speaker.speak(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finishSpeech(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finishSpeech(utterance)
    }

    private nonisolated func finishSpeech(_ utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, let currentUtterance, ObjectIdentifier(currentUtterance) == id else { return }
            self.currentUtterance = nil
            self.stop()
        }
    }

    private func configureSession() -> Bool {
        // Ambient audio mixes with music and follows the device's silent switch.
        let previous = (audioSession.category, audioSession.mode, audioSession.categoryOptions)
        do {
            try audioSession.setCategory(.ambient, mode: .default)
            previousSession = previous
            return true
        } catch {
            return false
        }
    }

    func stop() {
        cleanup?.cancel()
        cleanup = nil
        player?.stop()
        player = nil
        if currentUtterance != nil {
            currentUtterance = nil
            speaker.stopSpeaking(at: .immediate)
        }
        guard let (category, mode, options) = previousSession else { return }
        previousSession = nil
        try? audioSession.setActive(false, options: .notifyOthersOnDeactivation)
        try? audioSession.setCategory(category, mode: mode, options: options)
    }
}
