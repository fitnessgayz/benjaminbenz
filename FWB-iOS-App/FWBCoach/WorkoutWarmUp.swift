import SwiftUI

struct WorkoutWarmUpExercise: Codable, Equatable, Identifiable {
    static let exerciseCode = "WARMUP"

    var id = UUID()
    let name: String
    var sets = 0
    var reps = 0
    var minutes = 0
    var seconds = 0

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
    @State private var isExpanded = true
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
