import SwiftUI

/// The logger owns mutations, validation and persistence. These views render the
/// same exercise deck and set sections for every workout format.
struct WorkoutParityActions {
    var rename: (Exercise, String) -> Void
    var deleteExercise: (Exercise) -> Void
    var changeFormat: (CustomWorkoutFormat) -> Void
    var addRound: () -> Void
    var removeRound: () -> Void
    var setWarmUpCount: (Int) -> Void
    var setWorkingSetCount: (Int) -> Void
    var logRound: (Int) -> Void
    var skipWarmUp: () -> Void
    var estimateOneRepMax: (Int, Bool) -> Void
    var undoCopy: (Int) -> Void
    var showPR: (Int) -> Void
    var useNextSetWeight: (UUID, Double) -> Void
    var browseLibrary: (Exercise, String) -> Void
    var editDraft: (UUID) -> Void
    var reopenDraft: (UUID) -> Void
    var showExercise: (Exercise) -> Void
    var showMedia: (Exercise) -> Void
}

private enum WorkoutParityStyle {
    static let ink = Color.fwbInk
    static let cream = Color.fwbCanvas
    static let paper = Color.fwbSurfaceRaised
    static let line = Color.fwbBorder
    static let muted = Color.fwbTextMuted
    static let lime = Color.fwbBrandPrimary
    static let green = Color.fwbFocus
    static let buttonInk = Color.fwbBrandPrimaryInk
    static let gold = Color(red: 199 / 255, green: 147 / 255, blue: 43 / 255)
    static let warmUp = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 24 / 255, green: 35 / 255, blue: 17 / 255, alpha: 1)
            : UIColor(red: 255 / 255, green: 252 / 255, blue: 241 / 255, alpha: 1)
    })
    static let complete = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 16 / 255, green: 52 / 255, blue: 31 / 255, alpha: 1)
            : UIColor(red: 230 / 255, green: 248 / 255, blue: 228 / 255, alpha: 1)
    })

    static func heading(_ size: CGFloat) -> Font { FWBFont.sized(size).weight(.heavy) }
}

struct WorkoutParityCountStepper: View {
    let label: String
    let count: Int
    var minimum: Int = 1
    let onMinus: () -> Void
    let onPlus: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            stepButton("minus", title: "Remove \(label.lowercased())", accented: false, action: onMinus)
                .disabled(count <= minimum)
            HStack(spacing: 9) {
                Text(label.uppercased())
                    .font(WorkoutParityStyle.heading(11))
                    .tracking(0.7)
                    .foregroundStyle(WorkoutParityStyle.muted)
                Text("\(count)")
                    .font(WorkoutParityStyle.heading(20))
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(WorkoutParityStyle.paper, in: RoundedRectangle(cornerRadius: 11))
            .overlay { RoundedRectangle(cornerRadius: 11).stroke(WorkoutParityStyle.line, lineWidth: 1) }
            .accessibilityElement(children: .combine)
            stepButton("plus", title: "Add \(label.lowercased())", accented: true, action: onPlus)
        }
        .foregroundStyle(WorkoutParityStyle.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(WorkoutParityStyle.cream)
    }

    private func stepButton(_ symbol: String, title: String, accented: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(FWBFont.sized(20).weight(.heavy))
                .frame(width: 46, height: 46)
        }
        .buttonStyle(WorkoutParityControlStyle(accented: accented))
        .accessibilityLabel(title)
    }
}

struct WorkoutParityStraightSetCountMenus: View {
    let warmUpCount: Int
    let workingSetCount: Int
    let onWarmUpCount: (Int) -> Void
    let onWorkingSetCount: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            countMenu("Warm-up", count: warmUpCount, values: 0...3,
                      accented: false, action: onWarmUpCount)
            countMenu("Sets", count: workingSetCount, values: 1...10,
                      accented: true, action: onWorkingSetCount)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(WorkoutParityStyle.cream)
    }

    private func countMenu(
        _ title: String,
        count: Int,
        values: ClosedRange<Int>,
        accented: Bool,
        action: @escaping (Int) -> Void
    ) -> some View {
        Menu {
            ForEach(values, id: \.self) { value in
                Button {
                    action(value)
                } label: {
                    if value == count {
                        Label("\(value)", systemImage: "checkmark")
                    } else {
                        Text("\(value)")
                    }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title.uppercased())
                    .font(WorkoutParityStyle.heading(11))
                    .tracking(0.7)
                    .foregroundStyle(WorkoutParityStyle.muted)
                HStack(spacing: 4) {
                    Text("\(count)")
                        .font(WorkoutParityStyle.heading(21))
                        .monospacedDigit()
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(FWBFont.sized(13).weight(.heavy))
                }
                .foregroundStyle(accented ? WorkoutParityStyle.buttonInk : WorkoutParityStyle.ink)
                .padding(.horizontal, 11)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(accented ? WorkoutParityStyle.lime : WorkoutParityStyle.paper,
                            in: RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(accented ? WorkoutParityStyle.buttonInk : WorkoutParityStyle.ink,
                                lineWidth: 2)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("\(title) \(count)")
        .accessibilityHint("Choose \(title.lowercased()) count")
        .accessibilityIdentifier(accented ? "workout.parity.setCount" : "workout.parity.warmUpCount")
    }
}

struct WorkoutParityFormatPicker: View {
    @Binding var selection: CustomWorkoutFormat

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose a format")
                .font(WorkoutParityStyle.heading(18))
            HStack(spacing: 7) {
                ForEach(CustomWorkoutFormat.allCases) { format in
                    Button {
                        selection = format
                    } label: {
                        Text(format == .single ? "Straight sets" : format.title)
                            .font(WorkoutParityStyle.heading(12))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(WorkoutParityControlStyle(accented: selection == format))
                    .accessibilityAddTraits(selection == format ? .isSelected : [])
                    .accessibilityIdentifier("customWorkout.format.\(format.rawValue)")
                }
            }
            Text(selection.guide)
                .font(FWBFont.sized(12))
                .foregroundStyle(WorkoutParityStyle.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(WorkoutParityStyle.ink)
        .padding(16)
        .background(WorkoutParityStyle.cream, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(WorkoutParityStyle.line, lineWidth: 1) }
    }
}

struct WorkoutParityGroupView: View {
    let group: WorkoutParityGroup
    @Binding var drafts: [WorkoutSetDraft]
    @FocusState.Binding var focusedField: WorkoutParityField?
    let labels: [String: String]
    let mediaByCode: [String: ExerciseMedia]
    let isCustom: Bool
    var canAdjustStraightSetCounts = false
    var ignoresUnusedExercises = false
    let suggestions: [String]
    let suggestionMuscleLabels: [String: String]
    let isSaving: Bool
    let isSyncing: Bool
    let validationMessage: String?
    let restTimer: RestTimerStore
    let restingRound: Int?
    let actions: WorkoutParityActions
    var canCopyPR = false
    var copiedRounds: Set<Int> = []
    var showInlineGrouping = true
    var progressionRecommendations: [String: WorkoutProgressionRecommendation] = [:]
    var applyProgression: (Exercise) -> Void = { _ in }
    var canEditProgression = false
    var editProgression: (Exercise) -> Void = { _ in }
    var personalRecordSummaries: [String: String] = [:]
    var previousRecords: [String: [Int: WorkoutHistoryRecord]] = [:]

    @State private var namesExpanded = true
    @State private var notesExpanded = false
    @State private var rirHelpPresented = false
    @State private var prHelpPresented = false

    private var groupDrafts: [WorkoutSetDraft] {
        let codes = Set(group.exercises.map(\.code))
        return drafts.filter { codes.contains($0.exerciseCode) }
    }

    private var workingDrafts: [WorkoutSetDraft] { groupDrafts.filter { !$0.isWarmUp } }
    private var warmUpDrafts: [WorkoutSetDraft] {
        WorkoutParityModel.roundDrafts(group: group, round: 0, drafts: drafts)
    }
    private var roundCount: Int { max(WorkoutParityModel.roundCount(group: group, drafts: drafts), 1) }
    private var unit: String { group.format == .single ? "Set" : "Round" }
    private var highlightedRound: Int? {
        WorkoutParityModel.nextUnloggedRound(group: group, drafts: drafts)
    }
    var body: some View {
        VStack(spacing: 14) {
            exerciseDeck
            VStack(spacing: 0) {
                groupHeading
                if isCustom && showInlineGrouping { groupingControls }
                exerciseKey
                separator
                if canAdjustStraightSetCounts && group.format == .single {
                    WorkoutParityStraightSetCountMenus(
                        warmUpCount: warmUpDrafts.count,
                        workingSetCount: roundCount,
                        onWarmUpCount: actions.setWarmUpCount,
                        onWorkingSetCount: actions.setWorkingSetCount
                    )
                } else {
                    WorkoutParityCountStepper(
                        label: group.format == .single ? "Sets" : "Rounds",
                        count: roundCount,
                        onMinus: actions.removeRound,
                        onPlus: actions.addRound
                    )
                }
                if !warmUpDrafts.isEmpty { setSection(round: 0, rows: warmUpDrafts) }
                ForEach(1...roundCount, id: \.self) { round in
                    setSection(round: round, rows: rows(in: round))
                }
                notesSection
            }
            .background(WorkoutParityStyle.paper)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).stroke(WorkoutParityStyle.line, lineWidth: 1) }
        }
        .foregroundStyle(WorkoutParityStyle.ink)
        .disabled(isSaving)
        .accessibilityIdentifier("workout.parity.group.\(group.id)")
        .alert("Reps in reserve", isPresented: $rirHelpPresented) {
            Button("Got it", role: .cancel) { }
        } message: {
            Text("RIR estimates how many more reps you could complete with good form. Enter 0 when no more reps were possible, or 1–5 for the number left. Existing RPE ratings retain their 1–10 effort scale. Effort is optional.")
        }
        .alert("Personal records", isPresented: $prHelpPresented) {
            Button("Got it", role: .cancel) { }
        } message: {
            Text(personalRecordHelp)
        }
    }

    private var exerciseDeck: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { namesExpanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Text("EXERCISES").font(WorkoutParityStyle.heading(17))
                    Spacer(minLength: 4)
                    Text("\(group.exercises.count) \(group.exercises.count == 1 ? "EXERCISE" : "EXERCISES")")
                        .font(WorkoutParityStyle.heading(11))
                        .foregroundStyle(WorkoutParityStyle.muted)
                    Image(systemName: namesExpanded ? "minus" : "plus")
                        .font(FWBFont.sized(19).weight(.heavy))
                        .frame(width: 44, height: 44)
                        .background(WorkoutParityStyle.paper, in: Circle())
                        .overlay { Circle().stroke(WorkoutParityStyle.line, lineWidth: 1) }
                }
                .padding(16)
                .background(WorkoutParityStyle.cream)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Exercises, \(namesExpanded ? "collapse" : "expand")")
            .accessibilityIdentifier("workout.parity.names.\(group.id)")
            if namesExpanded {
                separator
                VStack(spacing: 12) {
                    ForEach(group.exercises) { exercise in
                        WorkoutParityNameEditor(
                            exercise: exercise,
                            label: labels[exercise.code] ?? "\((group.exercises.firstIndex(of: exercise) ?? 0) + 1)",
                            suggestions: suggestions,
                            suggestionMuscleLabels: suggestionMuscleLabels,
                            rename: { actions.rename(exercise, $0) },
                            browseLibrary: { actions.browseLibrary(exercise, $0) },
                            delete: { actions.deleteExercise(exercise) }
                        )
                    }
                }
                .padding(12)
            }
        }
        .background(WorkoutParityStyle.paper)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).stroke(WorkoutParityStyle.line, lineWidth: 1) }
    }

    private var groupHeading: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 10) {
                groupTitle.fixedSize()
                Spacer(minLength: 0)
                groupCompletion.fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                groupTitle
                groupCompletion
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(WorkoutParityStyle.cream)
        .overlay(alignment: .bottom) { separator }
    }

    private var groupTitle: some View {
        Text(group.title)
            .font(WorkoutParityStyle.heading(25))
            .tracking(-0.65)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var groupCompletion: some View {
        Text("\(workingDrafts.filter(\.isCompleted).count) / \(workingDrafts.count) COMPLETE")
            .font(WorkoutParityStyle.heading(11))
            .tracking(0.3)
            .foregroundStyle(WorkoutParityStyle.green)
            .padding(.top, 3)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var groupingControls: some View {
        HStack(spacing: 20) {
            groupingButton(.superset)
            groupingButton(.circuit)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { separator.padding(.horizontal, 16) }
    }

    private func groupingButton(_ format: CustomWorkoutFormat) -> some View {
        Button {
            actions.changeFormat(group.format == format ? .single : format)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: group.format == format ? "checkmark.square.fill" : "square")
                    .foregroundStyle(group.format == format ? WorkoutParityStyle.green : WorkoutParityStyle.muted)
                    .font(FWBFont.sized(19))
                Text(format.title).font(WorkoutParityStyle.heading(15))
            }
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityValue(group.format == format ? "Selected" : "Not selected")
        .accessibilityIdentifier("workout.parity.grouping.\(group.id).\(format.rawValue)")
    }

    private var exerciseKey: some View {
        VStack(spacing: 0) {
            ForEach(group.exercises) { exercise in
                let media = mediaByCode[exercise.code]
                HStack(alignment: .top, spacing: 9) {
                    Text(labels[exercise.code] ?? "1")
                        .font(WorkoutParityStyle.heading(16).italic())
                        .frame(width: 26, alignment: .center)
                        .padding(.top, 3)
                    if let media, media.imageURL != nil {
                        Button { actions.showMedia(exercise) } label: {
                            ZStack(alignment: .bottomTrailing) {
                                ExerciseBrandedArtwork(
                                    urls: media.thumbnailURLs,
                                    isBranded: media.cropsThumbnailToPhotoPanels
                                )
                                    .frame(width: 112, height: media.cropsThumbnailToPhotoPanels ? 73 : 74)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                Image(systemName: "info")
                                    .font(FWBFont.sized(8).weight(.heavy))
                                    .foregroundStyle(WorkoutParityStyle.lime)
                                    .frame(width: 18, height: 18)
                                    .background(Color.fwbInkDeep, in: RoundedRectangle(cornerRadius: 5))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 5)
                                            .stroke(WorkoutParityStyle.lime.opacity(0.9), lineWidth: 0.75)
                                    }
                                    .padding(2)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("View exercise card and instructions for \(exercise.name)")
                    }
                    Button { actions.showExercise(exercise) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("EXERCISE \(labels[exercise.code] ?? "1")")
                                .font(WorkoutParityStyle.heading(13).italic())
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if let previous = previousRecords[exercise.code]?.values.sorted(by: { $0.setNumber < $1.setNumber }).first {
                                Text("Last logged: \(WorkoutParityModel.historySummary(previous))")
                                    .font(FWBFont.sized(12).weight(.semibold))
                                    .foregroundStyle(WorkoutParityStyle.green)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if !isCustom && !exercise.prescription.isEmpty {
                                Text("Target: \(exercise.prescription)")
                                    .font(FWBFont.sized(12).weight(.semibold))
                                    .foregroundStyle(WorkoutParityStyle.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if let media {
                                let metadata = [media.primaryMuscle, media.equipment]
                                    .filter { !$0.isEmpty }
                                    .joined(separator: " · ")
                                if !metadata.isEmpty {
                                    Text(metadata)
                                        .font(FWBFont.sized(11).weight(.medium))
                                        .foregroundStyle(WorkoutParityStyle.muted)
                                        .lineLimit(1)
                                }
                            }
                            if let record = personalRecordSummaries[exercise.code], !record.isEmpty {
                                Text("PR: \(record)")
                                    .font(FWBFont.sized(11).weight(.semibold))
                                    .foregroundStyle(WorkoutParityStyle.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .multilineTextAlignment(.leading)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(exercise.name.isEmpty ? "Exercise" : exercise.name), details and options")
                    if media?.imageURL == nil, let url = media?.fallbackDemoURL ?? exercise.demoURL {
                        ExerciseVideoButton(exerciseName: exercise.name, url: url) {
                            Image(systemName: "play.rectangle")
                                .font(FWBFont.sized(19).weight(.semibold))
                                .frame(width: 36, height: 44)
                        }
                        .accessibilityLabel("Watch \(exercise.name) demo")
                    }
                }
                .padding(.vertical, 7)
                if let recommendation = progressionRecommendations[exercise.code],
                   !recommendation.targets.isEmpty {
                    progressionCard(recommendation, exercise: exercise)
                }
                if canEditProgression && !exercise.name.isEmpty {
                    Button("Progression settings") { editProgression(exercise) }
                        .font(FWBFont.sized(12).weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .accessibilityIdentifier("workout.progression.settings.\(exercise.code)")
                }
                if exercise.id != group.exercises.last?.id { separator }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private func progressionCard(_ recommendation: WorkoutProgressionRecommendation, exercise: Exercise) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Suggested targets", systemImage: "chart.line.uptrend.xyaxis")
                .font(FWBFont.sized(13).weight(.bold))
            if !recommendation.targets.isEmpty {
                Text(recommendation.targets.map { "Set \($0.setNumber): \(WorkoutProgressionIntegration.number($0.weight)) lb × \($0.reps)" }.joined(separator: " · "))
                    .font(FWBFont.sized(13).weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(recommendation.reason)
                .font(FWBFont.sized(12))
                .foregroundStyle(WorkoutParityStyle.muted)
                .fixedSize(horizontal: false, vertical: true)
            if !recommendation.targets.isEmpty {
                Button { applyProgression(exercise) } label: {
                    Text("Use suggested targets")
                        .font(FWBFont.sized(13).weight(.bold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                    .buttonStyle(WorkoutParityControlStyle(accented: true))
                    .accessibilityIdentifier("workout.progression.apply.\(exercise.code)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(WorkoutParityStyle.cream, in: RoundedRectangle(cornerRadius: 12))
        .padding(.bottom, 10)
        .accessibilityIdentifier("workout.progression.\(exercise.code)")
    }

    private func setSection(round: Int, rows: [WorkoutSetDraft]) -> some View {
        let warmUp = round == 0
        let startedCodes = Set(WorkoutParityModel.finishWorkingDrafts(drafts).map(\.exerciseCode))
        let completionRows = ignoresUnusedExercises && !warmUp
            ? rows.filter { startedCodes.contains($0.exerciseCode) }
            : rows
        let completed = !completionRows.isEmpty && completionRows.allSatisfy(\.isCompleted)
        return VStack(spacing: 0) {
            sectionHeading(round: round, completed: completed)
            if copiedRounds.contains(round) {
                HStack(spacing: 8) {
                    Text("Values copied · edit any field")
                        .font(FWBFont.sized(11).weight(.semibold))
                    Spacer(minLength: 0)
                    Button("Undo") { actions.undoCopy(round) }
                        .font(FWBFont.sized(12).weight(.bold))
                        .frame(minHeight: 40)
                }
                .foregroundStyle(WorkoutParityStyle.green)
                .padding(.horizontal, 12)
            }
            VStack(spacing: 5) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, draft in
                    let exercise = group.exercises.first { $0.code == draft.exerciseCode }
                    let history = previousRecords[draft.exerciseCode] ?? [:]
                    let guidance = exercise.map {
                        WorkoutSetFieldGuidance.make(for: $0, draft: draft, drafts: drafts, previousRecords: history)
                    }
                    WorkoutParitySetRow(
                        draft: binding(for: draft),
                        code: warmUp ? "W\(index + 1)" : labels[draft.exerciseCode] ?? "\(index + 1)",
                        previous: warmUp ? nil : guidance?.previous,
                        weightPlaceholder: guidance?.weight ?? "0",
                        repsPlaceholder: guidance?.reps ?? "0",
                        nextSetAdvice: warmUp ? nil : nextSetWeightAdvice(for: draft, round: round),
                        unit: unit,
                        focus: $focusedField,
                        onEstimateWeight: { actions.estimateOneRepMax(round, false) },
                        onRIRHelp: { rirHelpPresented = true },
                        onUseNextSetWeight: { weight in actions.useNextSetWeight(draft.id, weight) },
                        onReopen: { actions.reopenDraft(draft.id) },
                        onEdit: { actions.editDraft(draft.id) }
                    )
                    .id("workout.parity.draft.\(draft.id)")
                }
            }
            .padding(.horizontal, 11)
            .padding(.bottom, 5)
            if let validationMessage, !validationMessage.isEmpty {
                Text(validationMessage)
                    .font(FWBFont.sized(12).weight(.semibold))
                    .foregroundStyle(Color.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 9)
                    .accessibilityIdentifier("workout.parity.validation.\(group.id).\(round)")
            }
            WorkoutParityRoundAction(
                restTimer: restTimer, isResting: restingRound == round,
                isSaving: isSaving || isSyncing, completed: completed, warmUp: warmUp,
                logTitle: logTitle(round: round, completed: completed),
                identifier: "workout.parity.log.\(group.id).\(round)",
                skipIdentifier: "workout.parity.skipWarmUp.\(group.id)",
                onSkipWarmUp: {
                    actions.skipWarmUp()
                    if let firstWorkingDraft = workingDrafts.first(where: { !$0.isCompleted }) {
                        focusedField = .weight(firstWorkingDraft.id)
                    } else { focusedField = nil }
                },
                onLog: {
                    focusedField = nil
                    actions.logRound(round)
                }
            )
        }
        .background(warmUp ? WorkoutParityStyle.warmUp : WorkoutParityStyle.paper)
        .overlay(alignment: .top) { separator }
        .overlay {
            if highlightedRound == round {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(WorkoutParityStyle.lime, lineWidth: 4)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityAddTraits(highlightedRound == round ? [.isSelected] : [])
    }

    private func sectionHeading(round: Int, completed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                sectionTitle(round: round).fixedSize()
                Spacer(minLength: 0)
                if round == 0 {
                    Text("OPTIONAL · NO WORKING VOLUME")
                        .font(WorkoutParityStyle.heading(9))
                        .foregroundStyle(WorkoutParityStyle.muted)
                } else {
                    Button { actions.showPR(round) } label: {
                        Text("PR")
                            .font(WorkoutParityStyle.heading(12))
                            .frame(width: 50, height: 44)
                            .contentShape(Rectangle())
                    }
                        .buttonStyle(WorkoutParitySmallStyle())
                        .accessibilityLabel("View exercise history and personal records")
                }
            }
        }
        .padding(.leading, 17)
        .padding(.trailing, 10)
        .padding(.vertical, 2)
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) { separator }
    }

    private func sectionTitle(round: Int) -> some View {
        Text(round == 0 ? "Warm-up" : "\(unit) \(round)")
            .font(WorkoutParityStyle.heading(17))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            separator
            Button { notesExpanded.toggle() } label: {
                HStack {
                    Text("Exercise notes").font(WorkoutParityStyle.heading(14))
                    Spacer()
                    if groupDrafts.contains(where: { !$0.notes.isEmpty }) {
                        Text("Added").font(FWBFont.sized(11)).foregroundStyle(WorkoutParityStyle.muted)
                    }
                    Image(systemName: notesExpanded ? "chevron.up" : "chevron.down")
                        .font(FWBFont.sized(12).weight(.bold))
                }
                .padding(14)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if notesExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(group.exercises) { exercise in
                        if let draft = groupDrafts.first(where: { $0.exerciseCode == exercise.code && !$0.isWarmUp }) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(exercise.name.isEmpty ? "Exercise \(labels[exercise.code] ?? "1")" : exercise.name)
                                    .font(FWBFont.sized(12).weight(.semibold))
                                TextField("Add an exercise note", text: noteBinding(for: draft), axis: .vertical)
                                    .font(FWBFont.sized(14))
                                    .padding(10)
                                    .frame(minHeight: 44, alignment: .topLeading)
                                    .background(WorkoutParityStyle.cream, in: RoundedRectangle(cornerRadius: 10))
                                    .overlay { RoundedRectangle(cornerRadius: 10).stroke(WorkoutParityStyle.line, lineWidth: 1) }
                                    .accessibilityLabel("Note for \(exercise.name)")
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
        }
    }

    private var separator: some View { Rectangle().fill(WorkoutParityStyle.line).frame(height: 1) }

    private var personalRecordHelp: String {
        let records = group.exercises.compactMap { exercise -> String? in
            guard let summary = personalRecordSummaries[exercise.code], !summary.isEmpty else { return nil }
            let name = exercise.name.isEmpty ? "Exercise \(labels[exercise.code] ?? "1")" : exercise.name
            return "\(name): \(summary)"
        }
        let explanation = "PR means personal record. Tap PR to review past working sets and choose values for this round. You can edit them before logging."
        return explanation + "\n\n" + (records.isEmpty
            ? "No personal records are available for these exercises yet."
            : records.joined(separator: "\n\n"))
    }

    private func rows(in round: Int) -> [WorkoutSetDraft] {
        WorkoutParityModel.roundDrafts(group: group, round: round, drafts: drafts)
    }

    private func nextSetWeightAdvice(for draft: WorkoutSetDraft, round: Int) -> WorkoutNextSetWeightAdvice? {
        guard round > 1,
              let previous = rows(in: round - 1).first(where: {
                  $0.exerciseCode == draft.exerciseCode && $0.exerciseName == draft.exerciseName
              }),
              let exercise = group.exercises.first(where: {
                  $0.code == draft.exerciseCode && $0.name == draft.exerciseName
              }) else { return nil }
        return WorkoutParityModel.nextSetWeightAdvice(
            previous: previous, next: draft,
            config: WorkoutProgressionIntegration.config(for: exercise, drafts: drafts)
        )
    }

    private func binding(for snapshot: WorkoutSetDraft) -> Binding<WorkoutSetDraft> {
        Binding(
            get: { drafts.first { $0.id == snapshot.id } ?? snapshot },
            set: { updated in
                guard let index = drafts.firstIndex(where: { $0.id == snapshot.id }) else { return }
                drafts[index] = updated
            }
        )
    }

    private func noteBinding(for snapshot: WorkoutSetDraft) -> Binding<String> {
        Binding(
            get: { drafts.first { $0.id == snapshot.id }?.notes ?? snapshot.notes },
            set: { value in
                guard let index = drafts.firstIndex(where: { $0.id == snapshot.id }) else { return }
                drafts[index].notes = value
            }
        )
    }

    private func logTitle(round: Int, completed: Bool) -> String {
        if round == 0 { return completed ? "WARM-UP LOGGED" : "LOG WARM-UP" }
        return completed ? "\(unit.uppercased()) \(round) LOGGED" : "LOG \(unit.uppercased())"
    }
}

struct WorkoutKeyboardActionBar: View {
    let showsNext: Bool
    let onNext: () -> Void
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            if showsNext {
                actionButton("Next", action: onNext)
            }
            actionButton("Done", action: onDone)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial)
        .background(WorkoutParityStyle.paper.opacity(0.82))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(WorkoutParityStyle.line.opacity(0.9))
                .frame(height: 1)
        }
        .shadow(color: .black.opacity(0.18), radius: 8, y: -2)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityIdentifier("workout.keyboard.actions")
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(FWBFont.sized(14).weight(.bold))
            .foregroundStyle(WorkoutParityStyle.buttonInk)
            .padding(.horizontal, 18)
            .frame(minHeight: 38)
            .background(WorkoutParityStyle.lime.opacity(0.92), in: Capsule())
            .overlay { Capsule().stroke(WorkoutParityStyle.line, lineWidth: 1) }
    }
}

struct WorkoutExerciseSuggestionLabel: View {
    let name: String
    let muscleLabels: [String: String]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name.fwbTitleCased)
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbInk)
            Text(muscleLabels[ExerciseNameIdentity.key(for: name)] ?? "Muscle not listed")
                .font(FWBFont.caption)
                .foregroundStyle(Color.fwbTextMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 10)
    }
}

private struct WorkoutParityNameEditor: View {
    let exercise: Exercise
    let label: String
    let suggestions: [String]
    let suggestionMuscleLabels: [String: String]
    let rename: (String) -> Void
    let browseLibrary: (String) -> Void
    let delete: () -> Void
    @FocusState private var isFocused: Bool
    @State private var pendingName: String?
    @State private var matchingSuggestions: [String] = []
    @State private var hidesSuggestionsAfterSelection = false

    private var displayedName: String { pendingName ?? exercise.name }

    private var nameBinding: Binding<String> {
        Binding(get: { displayedName }, set: {
            pendingName = $0
            matchingSuggestions = []
            hidesSuggestionsAfterSelection = false
        })
    }

    private func commitPendingName() {
        guard let pendingName else { return }
        if pendingName != exercise.name { rename(pendingName) }
        self.pendingName = nil
    }

    private func updateSuggestions() {
        let query = displayedName.trimmingCharacters(in: .whitespacesAndNewlines)
        matchingSuggestions = isFocused && !hidesSuggestionsAfterSelection && !query.isEmpty
            ? ExerciseSuggestionLibrary.matches(query: query, within: suggestions, limit: 5)
            : []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Exercise \(label)")
                .font(FWBFont.sized(13).weight(.semibold))
                .foregroundStyle(WorkoutParityStyle.muted)
            if isFocused {
                VStack(spacing: 0) {
                    ForEach(matchingSuggestions, id: \.self) { suggestion in
                        Button {
                            hidesSuggestionsAfterSelection = true
                            pendingName = nil
                            matchingSuggestions = []
                            rename(suggestion)
                            isFocused = false
                        } label: {
                            WorkoutExerciseSuggestionLabel(name: suggestion, muscleLabels: suggestionMuscleLabels)
                                .padding(.horizontal, 12)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("workout.parity.suggestion.\(suggestion)")
                        FWBRule()
                    }
                    Button {
                        let search = displayedName
                        pendingName = nil
                        isFocused = false
                        browseLibrary(search)
                    } label: {
                        HStack {
                            Text("More")
                                .font(FWBFont.sized(14).weight(.bold))
                            Spacer()
                            Image(systemName: "arrow.right")
                        }
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("More exercises, browse by muscle")
                    .accessibilityIdentifier("workout.parity.name.more.\(exercise.code)")
                }
                .background(WorkoutParityStyle.paper, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).stroke(WorkoutParityStyle.line, lineWidth: 1) }
            }
            HStack(alignment: .top, spacing: 8) {
                TextField("Input exercise name here", text: nameBinding, axis: .vertical)
                    .font(WorkoutParityStyle.heading(16))
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .focused($isFocused)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 49)
                    .background(WorkoutParityStyle.paper, in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).stroke(WorkoutParityStyle.ink, lineWidth: 1) }
                    .accessibilityLabel("Exercise \(label) name")
                    .accessibilityIdentifier("workout.parity.name.\(exercise.code)")
                Button(role: .destructive, action: delete) {
                    Image(systemName: "trash")
                        .font(FWBFont.sized(18).weight(.semibold))
                        .frame(width: 44, height: 49)
                        .background(WorkoutParityStyle.paper, in: RoundedRectangle(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).stroke(Color.red.opacity(0.25), lineWidth: 1) }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.red)
                .accessibilityLabel("Delete exercise \(label)")
            }
        }
        .task(id: "\(isFocused)|\(displayedName)") {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            updateSuggestions()
        }
        .task(id: pendingName) {
            guard pendingName != nil else { return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            commitPendingName()
        }
        .onChange(of: isFocused) { focused in
            if !focused {
                commitPendingName()
                matchingSuggestions = []
            }
        }
        .onChange(of: suggestions) { _ in updateSuggestions() }
        .onDisappear { commitPendingName() }
    }
}

enum WorkoutParityField: Hashable {
    case weight(UUID), reps(UUID), duration(UUID), rir(UUID)

    static func next(after focus: WorkoutParityField, isTimedSet: Bool = false) -> WorkoutParityField? {
        switch focus {
        case .weight(let id):
            return isTimedSet ? .duration(id) : .reps(id)
        case .reps(let id), .duration(let id):
            return .rir(id)
        case .rir:
            return nil
        }
    }
}

private struct WorkoutParitySetRow: View {
    @Binding var draft: WorkoutSetDraft
    let code: String
    let previous: WorkoutHistoryRecord?
    let weightPlaceholder: String
    let repsPlaceholder: String
    let nextSetAdvice: WorkoutNextSetWeightAdvice?
    let unit: String
    @FocusState.Binding var focus: WorkoutParityField?
    let onEstimateWeight: () -> Void
    let onRIRHelp: () -> Void
    let onUseNextSetWeight: (Double) -> Void
    let onReopen: () -> Void
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if draft.isCompleted {
                Button(action: onReopen) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(WorkoutParityStyle.green)
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reopen logged \(draft.exerciseName) set \(code)")
            }
            columnHeadings
                .contextMenu {
                    Button(action: onEdit) {
                        Label("Set options", systemImage: "slider.horizontal.3")
                    }
                    if draft.isCompleted {
                        Button(action: onReopen) {
                            Label("Reopen set", systemImage: "arrow.uturn.backward")
                        }
                    }
                }
            HStack(spacing: 7) {
                exerciseMarker
                numericField("Weight", text: $draft.weight, field: .weight(draft.id), decimal: true,
                    placeholder: weightPlaceholder)
                if draft.setType == .timed {
                    numericField("Seconds", text: $draft.duration, field: .duration(draft.id), decimal: false,
                        placeholder: previous?.durationSeconds.map(WorkoutParityModel.numberStringForDisplay) ?? "0")
                } else {
                    numericField("Reps", text: $draft.reps, field: .reps(draft.id), decimal: false,
                        placeholder: repsPlaceholder)
                }
                numericField(draft.effortScale == .rpe ? "RPE" : "RIR", text: effortBinding,
                    field: .rir(draft.id), decimal: draft.effortScale == .rpe, placeholder: "")
            }
            if let nextSetAdvice {
                if let suggestedWeight = nextSetAdvice.suggestedWeight {
                    Button {
                        onUseNextSetWeight(suggestedWeight)
                    } label: {
                        Text(nextSetAdvice.message)
                            .font(FWBFont.sized(11).weight(.semibold))
                            .foregroundStyle(WorkoutParityStyle.green)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Apply this optional weight suggestion to the next set")
                    .accessibilityIdentifier("workout.parity.nextWeight.\(draft.id)")
                } else {
                    Text(nextSetAdvice.message)
                        .font(FWBFont.sized(11).weight(.semibold))
                        .foregroundStyle(WorkoutParityStyle.muted)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                        .accessibilityIdentifier("workout.parity.nextWeightGuidance.\(draft.id)")
                }
            }
        }
        .accessibilityAction(named: "Set options", onEdit)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workout.parity.row.\(draft.id)")
    }

    private var columnHeadings: some View {
        let effortLabel = draft.effortScale == .rpe ? "RPE" : "RIR"
        return HStack(spacing: 7) {
            Color.clear.frame(width: 30, height: 28).accessibilityHidden(true)
            Button(action: onEstimateWeight) {
                HStack(spacing: 3) {
                    Text("WEIGHT")
                    Image(systemName: "gauge.with.dots.needle.67percent").font(FWBFont.sized(11))
                }
                .frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open one rep max calculator using this \(unit.lowercased())")
            Text(draft.setType == .timed ? "SECONDS" : "REPS").frame(maxWidth: .infinity)
            Button(action: onRIRHelp) {
                HStack(spacing: 3) {
                    Text(effortLabel)
                    Image(systemName: "info.circle").font(FWBFont.sized(11))
                }
                .frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("What does \(effortLabel) mean?")
        }
        .font(WorkoutParityStyle.heading(10))
        .foregroundStyle(WorkoutParityStyle.muted)
    }

    private var exerciseMarker: some View {
        Text(code)
            .font(WorkoutParityStyle.heading(11))
            .foregroundStyle(WorkoutParityStyle.green)
            .frame(width: 30, height: 44)
            .background(WorkoutParityStyle.cream, in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).stroke(WorkoutParityStyle.line, lineWidth: 1) }
            .accessibilityHidden(true) // Each input already announces the exercise name and code.
    }

    private func numericField(_ label: String, text: Binding<String>, field: WorkoutParityField, decimal: Bool, placeholder: String = "0") -> some View {
        TextField("", text: text, prompt: Text(placeholder).foregroundStyle(WorkoutParityStyle.muted.opacity(0.52)))
            .font(WorkoutParityStyle.heading(16))
            .keyboardType(decimal ? .decimalPad : .numberPad)
            .multilineTextAlignment(.center)
            .focused($focus, equals: field)
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(draft.isCompleted ? WorkoutParityStyle.complete.opacity(0.55) : WorkoutParityStyle.cream, in: RoundedRectangle(cornerRadius: 11))
            .overlay { RoundedRectangle(cornerRadius: 11).stroke(focus == field ? WorkoutParityStyle.ink : WorkoutParityStyle.line, lineWidth: 1) }
            .overlay(alignment: .top) {
                if label == "RPE" {
                    Text("RPE").font(FWBFont.sized(8).weight(.bold))
                        .foregroundStyle(WorkoutParityStyle.muted)
                        .padding(.top, 2)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel("\(label), \(draft.exerciseName), \(code)")
            .accessibilityHint(draft.isCompleted ? "Edits keep this set logged and save automatically" :
                previous.map { "Last logged \(WorkoutParityModel.historySummary($0)). This is a reference, not an entered value." } ?? "")
            .accessibilityIdentifier("workout.parity.\(label.lowercased()).\(draft.id)")
    }

    private var effortBinding: Binding<String> {
        Binding(
            get: { draft.effort },
            set: { value in
                if draft.effortScale == nil { draft.effortScale = .rir }
                draft.effort = value
            }
        )
    }
}

private struct WorkoutParityRoundAction: View {
    @ObservedObject var restTimer: RestTimerStore
    let isResting: Bool
    let isSaving: Bool
    let completed: Bool
    let warmUp: Bool
    let logTitle: String
    let identifier: String
    let skipIdentifier: String
    let onSkipWarmUp: () -> Void
    let onLog: () -> Void

    var body: some View {
        Group {
            if isResting && restTimer.isVisible {
                HStack(spacing: 6) {
                    if !warmUp {
                        Button { restTimer.adjust(seconds: -15) } label: {
                            Text("−15")
                                .frame(width: 52, height: 44)
                                .contentShape(Rectangle())
                        }
                            .accessibilityLabel("Remove 15 seconds from rest timer")
                    }
                    Button {
                        if restTimer.phase == .complete { restTimer.dismiss() }
                        else { restTimer.togglePause() }
                    } label: {
                        Text(restTimer.phase == .complete ? "Rest complete" : "Rest \(restTimer.timeLabel) · \(restTimer.phase == .paused ? "Resume" : "Pause")")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .monospacedDigit()
                    }
                    if !warmUp {
                        Button { restTimer.adjust(seconds: 15) } label: {
                            Text("+15")
                                .frame(width: 52, height: 44)
                                .contentShape(Rectangle())
                        }
                            .accessibilityLabel("Add 15 seconds to rest timer")
                    }
                }
                .font(WorkoutParityStyle.heading(11))
                .buttonStyle(WorkoutParityControlStyle(accented: false))
            } else {
                HStack(spacing: 8) {
                    if warmUp {
                        Button(action: onSkipWarmUp) {
                            Label("SKIP WARM-UP", systemImage: "forward.fill")
                                .font(WorkoutParityStyle.heading(12))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(WorkoutParityControlStyle(accented: true))
                        .disabled(isSaving || completed)
                        .accessibilityIdentifier(skipIdentifier)
                    }
                    Button(action: onLog) {
                        HStack(spacing: 5) {
                            if isSaving { ProgressView().tint(WorkoutParityStyle.buttonInk) }
                            else if completed { Image(systemName: "checkmark") }
                            Text(logTitle).font(WorkoutParityStyle.heading(warmUp ? 12 : 15))
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(WorkoutParityControlStyle(accented: true))
                    .disabled(isSaving || completed)
                    .accessibilityIdentifier(identifier)
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.bottom, 6)
    }
}

private struct WorkoutParityControlStyle: ButtonStyle {
    var accented: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(accented ? WorkoutParityStyle.buttonInk : WorkoutParityStyle.ink)
            .background(accented ? WorkoutParityStyle.lime : WorkoutParityStyle.paper, in: RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .stroke(accented ? WorkoutParityStyle.buttonInk : WorkoutParityStyle.ink, lineWidth: 2)
            }
            .opacity(isEnabled ? configuration.isPressed ? 0.7 : 1 : 0.45)
    }
}

private struct WorkoutParitySmallStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(WorkoutParityStyle.muted)
            .background(WorkoutParityStyle.cream, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).stroke(WorkoutParityStyle.line, lineWidth: 1) }
            .opacity(isEnabled ? configuration.isPressed ? 0.6 : 1 : 0.45)
    }
}
