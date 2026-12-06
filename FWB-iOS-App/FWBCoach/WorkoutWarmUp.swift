import SwiftUI

struct WorkoutWarmUpExercise: Codable, Equatable, Identifiable {
    static let exerciseCode = "WARMUP"

    var id = UUID()
    let name: String
    var sets = 0
    var reps = 0
    var minutes = 0
    var seconds = 0

    var hasLoggedMetrics: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (sets > 0 || reps > 0 || minutes > 0 || seconds > 0)
    }

    static func loggedDrafts(_ exercises: [Self]) -> [WorkoutSetDraft] {
        exercises.enumerated().compactMap { index, exercise in
            exercise.loggedSet(at: index + 1)
        }
    }

    var summary: String {
        var parts: [String] = []
        if sets > 0 { parts.append(sets == 1 ? "1 set" : "\(sets) sets") }
        if reps > 0 { parts.append(reps == 1 ? "1 rep" : "\(reps) reps") }
        let time = [minutes > 0 ? "\(minutes) min" : nil, seconds > 0 ? "\(seconds) sec" : nil]
            .compactMap { $0 }.joined(separator: " ")
        if !time.isEmpty { parts.append(time) }
        return parts.joined(separator: " · ")
    }

    func loggedSet(at position: Int) -> WorkoutSetDraft? {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let duration = Double(minutes) * 60 + Double(seconds)
        return WorkoutSetDraft(
            id: id, exercise: Exercise(code: Self.exerciseCode, name: name),
            setNumber: WorkoutSetNumber.warmUp(position), reps: reps > 0 ? String(reps) : "",
            duration: duration > 0 ? String(duration) : "", notes: summary,
            isCompleted: true, setType: .warmUp
        )
    }
}

struct WorkoutWarmUpSection: View {
    @Binding var exercises: [WorkoutWarmUpExercise]
    let canEdit: Bool
    let addExercises: () -> Void
    @State private var isExpanded = false
    @State private var editingID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                isExpanded.toggle()
                if !isExpanded { editingID = nil }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "flame")
                        .font(FWBFont.subheadline.weight(.semibold))
                        .foregroundStyle(Color.fwbGoldText)
                        .frame(width: 34, height: 34)
                        .background(Color.fwbAccentFill.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Warm-up").font(FWBFont.headline)
                        Text(exercises.count == 1 ? "1 exercise" : "\(exercises.count) exercises")
                            .font(FWBFont.caption)
                            .foregroundStyle(Color.fwbMuted)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(Color.fwbMuted)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isExpanded ? "Collapses the warm-up list" : "Expands the warm-up list")
            .accessibilityIdentifier("workout.warmUp.toggle")

            if isExpanded {
                ForEach(exercises) { exercise in
                    FWBRule()
                    row(for: exercise)
                }
                if canEdit {
                    Button(action: addExercises) {
                        Label("Add exercises", systemImage: "plus")
                            .font(FWBFont.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.fwbWorkoutAccent)
                    .accessibilityIdentifier("workout.warmUp.add")
                }
            }
        }
        .foregroundStyle(Color.fwbWarmWhite)
        .padding(.horizontal, 12)
        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
        .overlay {
            RoundedRectangle(cornerRadius: FWBLayout.controlRadius)
                .strokeBorder(Color.fwbLine)
                .allowsHitTesting(false)
        }
        .onChange(of: canEdit) { _, enabled in
            if !enabled { editingID = nil }
        }
    }

    private func row(for exercise: WorkoutWarmUpExercise) -> some View {
        let editing = editingID == exercise.id
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                editingID = editing ? nil : exercise.id
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "figure.cooldown")
                        .foregroundStyle(Color.fwbMuted)
                        .frame(width: 32, height: 32)
                        .background(Color.fwbSurfaceSoft, in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(exercise.name).font(FWBFont.subheadline.weight(.semibold))
                        Text(exercise.summary.isEmpty ? "Add sets, reps or time" : exercise.summary)
                            .font(FWBFont.caption)
                            .foregroundStyle(Color.fwbMuted)
                    }
                    Spacer(minLength: 4)
                    if canEdit {
                        Image(systemName: editing ? "chevron.up" : "chevron.right")
                            .foregroundStyle(Color.fwbWorkoutAccent)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.vertical, 4)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canEdit)
            .accessibilityIdentifier("workout.warmUp.exercise.\(exercise.name)")
            .accessibilityAction(named: "Remove warm-up exercise") {
                if canEdit { remove(exercise) }
            }
            .contextMenu {
                if canEdit {
                    Button("Remove exercise", systemImage: "trash", role: .destructive) {
                        remove(exercise)
                    }
                }
            }

            if editing, canEdit {
                WorkoutWarmUpEntryEditor(exercise: exercise, cancel: { editingID = nil }) { updated in
                    guard let index = exercises.firstIndex(where: { $0.id == updated.id }) else { return }
                    exercises[index] = updated
                    editingID = nil
                }
                .id(exercise.id)
                .padding(.bottom, 8)
            }
        }
    }

    private func remove(_ exercise: WorkoutWarmUpExercise) {
        if editingID == exercise.id { editingID = nil }
        exercises.removeAll { $0.id == exercise.id }
    }
}

private struct WorkoutWarmUpEntryEditor: View {
    let exercise: WorkoutWarmUpExercise
    let cancel: () -> Void
    let save: (WorkoutWarmUpExercise) -> Void
    @State private var sets: String
    @State private var reps: String
    @State private var minutes: String
    @State private var seconds: String

    init(exercise: WorkoutWarmUpExercise, cancel: @escaping () -> Void, save: @escaping (WorkoutWarmUpExercise) -> Void) {
        self.exercise = exercise
        self.cancel = cancel
        self.save = save
        _sets = State(initialValue: Self.fieldValue(exercise.sets))
        _reps = State(initialValue: Self.fieldValue(exercise.reps))
        _minutes = State(initialValue: Self.fieldValue(exercise.minutes))
        _seconds = State(initialValue: Self.fieldValue(exercise.seconds))
    }

    private var updated: WorkoutWarmUpExercise? {
        guard let setCount = Self.nonnegativeInteger(sets),
              let repCount = Self.nonnegativeInteger(reps),
              let minuteCount = Self.nonnegativeInteger(minutes),
              let secondCount = Self.nonnegativeInteger(seconds), secondCount < 60 else { return nil }
        var result = exercise
        result.sets = setCount
        result.reps = repCount
        result.minutes = minuteCount
        result.seconds = secondCount
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    repetitionFields
                    timeFields
                }
                VStack(alignment: .leading, spacing: 8) {
                    repetitionFields
                    timeFields
                }
            }
            Text(updated == nil ? "Use whole numbers and enter 0–59 seconds." : "Enter 0 or leave unused fields blank.")
                .font(FWBFont.caption)
                .foregroundStyle(updated == nil ? Color.fwbRed : Color.fwbMuted)
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .foregroundStyle(Color.fwbWorkoutAccent)
                    .frame(minHeight: 44)
                Button {
                    if let updated { save(updated) }
                } label: {
                    Text("Save")
                        .font(FWBFont.subheadline.weight(.bold))
                        .foregroundStyle(Color.fwbBrandPrimaryInk)
                        .frame(minWidth: 72, minHeight: 44)
                        .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: 9))
                }
                .disabled(updated == nil)
                .opacity(updated == nil ? 0.55 : 1)
                .accessibilityIdentifier("workout.warmUp.save")
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(Color.fwbBackground, in: RoundedRectangle(cornerRadius: 10))
    }

    private var repetitionFields: some View {
        HStack(alignment: .top, spacing: 8) {
            numberField("Sets", value: $sets, identifier: "sets")
            numberField("Reps", value: $reps, identifier: "reps")
        }
    }

    private var timeFields: some View {
        HStack(alignment: .top, spacing: 8) {
            numberField("Min", value: $minutes, identifier: "minutes", accessibilityLabel: "Minutes")
            numberField("Sec", value: $seconds, identifier: "seconds", accessibilityLabel: "Seconds")
        }
    }

    private func numberField(_ label: String, value: Binding<String>, identifier: String, accessibilityLabel: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(FWBFont.caption.weight(.semibold)).foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityHidden(true)
            TextField("0", text: value)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(FWBFont.body.monospacedDigit())
                .frame(minWidth: 44, minHeight: 44)
                .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.fwbLine).allowsHitTesting(false) }
                .accessibilityLabel(accessibilityLabel ?? label)
                .accessibilityIdentifier("workout.warmUp.\(identifier)")
        }
    }

    private static func fieldValue(_ value: Int) -> String { value == 0 ? "" : String(value) }

    private static func nonnegativeInteger(_ text: String) -> Int? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return 0 }
        guard let number = Int(value), number >= 0 else { return nil }
        return number
    }
}

struct WorkoutInlineCardioEntry: Identifiable {
    static let hiitActivity = "HIIT"
    static let customActivity = "Other"
    static let activities = ["Walk", "Treadmill walk", "Indoor run", "Outdoor run", "Bike",
                             "Elliptical", "Rowing", "Cardio", hiitActivity, customActivity]

    let id = UUID()
    let activity: String
    let seconds: Int
    let hiitPlan: FWBHIITPlan?

    init?(activity: String, minutes: String, seconds: String, customName: String = "") {
        guard activity != Self.hiitActivity, Self.activities.contains(activity) || activity == "Run",
              let minutes = Int(minutes.isEmpty ? "0" : minutes), (0...1440).contains(minutes),
              let seconds = Int(seconds.isEmpty ? "0" : seconds), (0...59).contains(seconds),
              minutes > 0 || seconds > 0 else { return nil }
        let name = activity == Self.customActivity
            ? customName.trimmingCharacters(in: .whitespacesAndNewlines) : activity
        guard !name.isEmpty else { return nil }
        self.activity = name
        self.seconds = minutes * 60 + seconds
        hiitPlan = nil
    }

    init?(completedHIIT summary: FWBHIITSummary) {
        guard summary.isValid, summary.elapsedSeconds == summary.plan.totalSeconds else { return nil }
        activity = Self.hiitActivity
        seconds = summary.elapsedSeconds
        hiitPlan = summary.plan
    }

    var durationLabel: String {
        [seconds >= 60 ? "\(seconds / 60) min" : nil, seconds % 60 > 0 ? "\(seconds % 60) sec" : nil]
            .compactMap { $0 }.joined(separator: " ")
    }

    var exercise: Exercise { Exercise(code: "CARDIO", name: activity) }
    var supportsDistance: Bool { hiitPlan == nil }

    func draft(distance: String, calories: String) -> WorkoutSetDraft? {
        guard let distance = supportsDistance ? Self.optionalNumber(distance) : "",
              let calories = Self.optionalNumber(calories)
        else { return nil }
        let notes = if let hiitPlan {
            CardioLogCodec.buildNotes(calories: calories, notes: "", mode: "intervals",
                workSeconds: String(hiitPlan.workSeconds), restSeconds: String(hiitPlan.restSeconds),
                rounds: String(hiitPlan.rounds))
        } else {
            CardioLogCodec.buildNotes(calories: calories, notes: "")
        }
        return WorkoutSetDraft(
            id: id, exercise: exercise, setNumber: 1, reps: distance, duration: String(seconds),
            notes: notes, setType: .timed
        )
    }

    // The existing cardio notes format expects a plain decimal, not a locale-
    // specific separator or scientific notation.
    static func optionalNumber(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard !value.isEmpty else { return "" }
        guard value.range(of: #"^(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)$"#, options: .regularExpression) != nil,
              let number = Double(value), number.isFinite else { return nil }
        let normalized = value.hasPrefix(".") ? "0" + value : value
        return normalized.hasSuffix(".") ? String(normalized.dropLast()) : normalized
    }
}

struct WorkoutInlineCardioSection<LoggedContent: View>: View {
    private enum HIITField: String {
        case work, rest, sets
    }

    let hasCardio: Bool
    let canEdit: Bool
    var summary: String? = nil
    var showsDisclosure = true
    let onLog: (WorkoutInlineCardioEntry) -> Void
    @ViewBuilder let loggedContent: () -> LoggedContent
    @State private var expanded = false
    @State private var activity = "Walk"
    @State private var customName = ""
    @State private var minutes = ""
    @State private var seconds = ""
    @State private var work = "40"
    @State private var rest = "20"
    @State private var sets = "8"
    @State private var hiitSession: FWBHIITSession?
    @State private var hiitProgress: FWBHIITProgress?
    @State private var cuePlayer = HIITCuePlayer()
    @AppStorage("hiitTimerCueVolume") private var cueVolume = 1.0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var focusedHIITField: HIITField?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsDisclosure {
                disclosureToggle
            }
            if expanded || !showsDisclosure {
                if showsDisclosure { FWBRule() }
                if hasCardio {
                    loggedContent().padding(.vertical, 8)
                } else {
                    entryFields
                        .padding(.vertical, 8)
                        .disabled(!canEdit)
                }
            }
        }
        .foregroundStyle(Color.fwbWarmWhite)
        .padding(.horizontal, 12)
        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
        .overlay {
            RoundedRectangle(cornerRadius: FWBLayout.controlRadius)
                .strokeBorder(Color.fwbLine)
                .allowsHitTesting(false)
        }
        .task(id: hiitSession) {
            guard let hiitSession else { return }
            await updateHIIT(hiitSession)
        }
        .onDisappear { cuePlayer.stop() }
        .onChange(of: canEdit) { _, editable in
            if !editable, hiitSession != nil { stopHIIT() }
        }
        .onChange(of: hasCardio) { _, logged in
            if logged {
                customName = ""
                minutes = ""
                seconds = ""
            }
        }
    }

    private var disclosureToggle: some View {
        Button {
            expanded.toggle()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "figure.walk")
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbWorkoutAccent)
                    .frame(width: 34, height: 34)
                    .background(Color.fwbActionSurface, in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cardio").font(FWBFont.headline)
                    if let summary {
                        Text(summary)
                            .font(FWBFont.caption)
                            .foregroundStyle(Color.fwbMuted)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .foregroundStyle(Color.fwbMuted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(expanded ? "Collapses the cardio card" : "Expands the cardio card")
        .accessibilityIdentifier("workout.inlineCardio.toggle")
    }

    private var entryFields: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Activity").font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
                Spacer()
                Picker("Activity", selection: $activity) {
                    ForEach(WorkoutInlineCardioEntry.activities, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .tint(Color.fwbWorkoutAccent)
                .disabled(hiitSession != nil)
                .accessibilityIdentifier("workout.inlineCardio.activity")
            }
            if let hiitProgress, let hiitSession {
                activeHIITProgress(hiitProgress, sets: hiitSession.plan.rounds)
            } else if activity == WorkoutInlineCardioEntry.hiitActivity {
                hiitSetup
            } else {
                manualEntry
            }
        }
    }

    private var manualEntry: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        let entry = WorkoutInlineCardioEntry(activity: activity, minutes: minutes, seconds: seconds,
                                            customName: customName)
        return VStack(spacing: 8) {
            if activity == WorkoutInlineCardioEntry.customActivity {
                TextField("Activity name", text: $customName)
                    .textInputAutocapitalization(.sentences)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 44)
                    .background(Color.fwbBackground, in: RoundedRectangle(cornerRadius: 9))
                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.fwbLine).allowsHitTesting(false) }
                    .accessibilityIdentifier("workout.inlineCardio.customName")
            }
            layout {
                durationField("min", label: "Minutes", value: $minutes, placeholder: "0")
                durationField("sec", label: "Seconds", value: $seconds, placeholder: "00")
                primaryAction("Continue", id: "log", enabled: entry != nil) {
                    if let entry { onLog(entry) }
                }
            }
        }
    }

    private var hiitPlan: FWBHIITPlan? {
        guard let work = Int(work), let rest = Int(rest), let sets = Int(sets) else { return nil }
        let plan = FWBHIITPlan(workSeconds: work, restSeconds: rest, rounds: sets)
        return plan.isValid ? plan : nil
    }

    private var hiitSetup: some View {
        let plan = hiitPlan
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 8))
        return VStack(alignment: .leading, spacing: 8) {
            layout {
                intervalField("Work (s)", accessibilityLabel: "Work in seconds", value: $work, field: .work)
                intervalField("Rest (s)", accessibilityLabel: "Rest in seconds", value: $rest, field: .rest)
                intervalField("Sets", accessibilityLabel: "Sets", value: $sets, field: .sets)
                primaryAction("Start", id: "start", enabled: plan != nil) {
                    guard let plan, hiitSession == nil else { return }
                    focusedHIITField = nil
                    let session = FWBHIITSession(plan: plan)
                    hiitProgress = session.progress(at: session.startedAt)
                    hiitSession = session
                    cuePlayer.playSoftGong(volume: cueVolume)
                }
            }
            if let plan {
                let total = Duration.seconds(plan.totalSeconds).formatted(.time(pattern: .minuteSecond))
                Text("Total \(total)").font(FWBFont.caption).foregroundStyle(Color.fwbMuted)
            }
        }
    }

    private func intervalField(_ title: String, accessibilityLabel: String, value: Binding<String>, field: HIITField) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(FWBFont.caption).foregroundStyle(Color.fwbMuted).accessibilityHidden(true)
            TextField("0", text: value)
                .keyboardType(.numberPad)
                .focused($focusedHIITField, equals: field)
                .font(FWBFont.subheadline.weight(.semibold))
                .monospacedDigit()
                .padding(.horizontal, 8)
                .frame(minHeight: 44)
                .background(Color.fwbBackground, in: RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.fwbLine).allowsHitTesting(false) }
                .accessibilityLabel(accessibilityLabel)
                .accessibilityIdentifier("workout.inlineCardio.\(field.rawValue)")
        }
    }

    private func activeHIITProgress(_ progress: FWBHIITProgress, sets: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(progress.phase == .rest ? "Rest" : "Work")
                    .font(FWBFont.headline)
                    .foregroundStyle(Color.fwbWorkoutAccent)
                Spacer()
                Text("Set \(progress.round) of \(sets)")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
            }
            Text(Duration.seconds(progress.remainingSeconds).formatted(.time(pattern: .minuteSecond)))
                .font(FWBFont.largeTitle.weight(.bold))
                .monospacedDigit()
                .accessibilityLabel("Time remaining")
                .accessibilityValue("\(progress.remainingSeconds) seconds")
            HStack(spacing: 16) {
                primaryAction(progress.isPaused ? "Resume" : "Pause", id: "pause") {
                    guard var session = hiitSession else { return }
                    let now = Date()
                    if progress.isPaused { session.resume(at: now) } else { session.pause(at: now) }
                    hiitSession = session
                }
                Button("Stop", action: stopHIIT)
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbRed)
                    .frame(minWidth: 44, minHeight: 44)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("workout.inlineCardio.stop")
            }
        }
    }

    private func primaryAction(_ title: String, id: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(FWBFont.subheadline.weight(.semibold))
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(Color.fwbBrandPrimaryInk)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
        .accessibilityIdentifier("workout.inlineCardio.\(id)")
    }

    private func updateHIIT(_ session: FWBHIITSession) async {
        while !Task.isCancelled, hiitSession == session {
            let now = Date()
            let progress = session.progress(at: now)
            if progress.phase == .finished {
                hiitSession = nil
                hiitProgress = nil
                if let summary = session.summary(at: now), let entry = WorkoutInlineCardioEntry(completedHIIT: summary) {
                    cuePlayer.playSoftGong(volume: cueVolume)
                    onLog(entry)
                }
                return
            }
            if let last = hiitProgress, progress.intervalIndex != last.intervalIndex {
                cuePlayer.playSoftGong(volume: cueVolume)
            }
            hiitProgress = progress
            guard let next = session.nextSecond(after: now) else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
            } catch {
                return
            }
        }
    }

    private func stopHIIT() {
        hiitSession = nil
        hiitProgress = nil
        cuePlayer.stop()
    }

    private func durationField(_ unit: String, label: String, value: Binding<String>, placeholder: String) -> some View {
        HStack(spacing: 4) {
            TextField(placeholder, text: value)
                .keyboardType(.numberPad)
                .accessibilityLabel(label)
                .accessibilityIdentifier("workout.inlineCardio.\(unit)")
            Text(unit).font(FWBFont.caption).foregroundStyle(Color.fwbMuted).accessibilityHidden(true)
        }
        .font(FWBFont.subheadline.weight(.semibold))
        .monospacedDigit()
        .padding(.horizontal, 8)
        .frame(minHeight: 44)
        .background(Color.fwbBackground, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.fwbLine).allowsHitTesting(false) }
    }
}

struct WorkoutOptionsCardioView: View {
    let canEdit: Bool
    let save: (WorkoutInlineCardioEntry, WorkoutSetDraft) -> Bool
    @State private var entry: WorkoutInlineCardioEntry?

    var body: some View {
        Group {
            if let entry {
                WorkoutInlineCardioDetailsSheet(entry: entry) { save(entry, $0) }
            } else {
                ScrollView {
                    WorkoutInlineCardioSection(hasCardio: false, canEdit: canEdit,
                                               showsDisclosure: false, onLog: { entry = $0 }) {
                        EmptyView()
                    }
                    .padding(FWBLayout.pagePadding)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .fwbInlinePageTitle(Text("Add Cardio"))
        .toolbar {
            if entry != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit Activity") { entry = nil }
                }
            }
        }
    }
}

struct WorkoutInlineCardioDetailsSheet: View {
    let entry: WorkoutInlineCardioEntry
    let save: (WorkoutSetDraft) -> Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var distance = ""
    @State private var calories = ""
    @State private var saveFailed = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 4) {
                    Text("Cardio details")
                        .font(FWBFont.title2.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    Text("\(entry.activity) · \(entry.durationLabel)")
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbMuted)
                }
                .multilineTextAlignment(.center)

                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                layout {
                    if entry.supportsDistance {
                        field("Distance (mi)", placeholder: "0.0", value: $distance, id: "distance")
                    }
                    field("Calories burned", placeholder: "0", value: $calories, id: "calories")
                }
                Text(entry.supportsDistance ? "Both fields are optional." : "Calories are optional.")
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if saveFailed {
                    Text("Cardio couldn’t be logged yet. Try again when the workout is ready.")
                        .font(FWBFont.caption)
                        .foregroundStyle(Color.fwbRed)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button("Save Cardio") { commit(distance: distance, calories: calories) }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .disabled(entry.draft(distance: distance, calories: calories) == nil)
                    .accessibilityIdentifier("workout.inlineCardio.save")
                Button("Skip details") { commit(distance: "", calories: "") }
                    .font(FWBFont.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fwbWorkoutAccent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("workout.inlineCardio.skip")
            }
            .foregroundStyle(Color.fwbWarmWhite)
            .padding(FWBLayout.pagePadding)
            .padding(.top, 8)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.fwbBackground.ignoresSafeArea())
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func field(_ label: String, placeholder: String, value: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(FWBFont.subheadline.weight(.semibold)).accessibilityHidden(true)
            TextField(placeholder, text: value)
                .keyboardType(.decimalPad)
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Color.fwbLine).allowsHitTesting(false) }
                .accessibilityLabel(label)
                .accessibilityIdentifier("workout.inlineCardio.\(id)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func commit(distance: String, calories: String) {
        guard let draft = entry.draft(distance: distance, calories: calories) else { return }
        saveFailed = !save(draft)
    }
}
