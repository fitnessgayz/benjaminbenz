import SwiftUI
import UIKit

struct WorkoutExerciseMinimizeRequest: Equatable {
    let id = UUID()
    let exerciseCodes: Set<String>
}

/// The logger owns mutations, validation and persistence. These views render the
/// same exercise deck and set sections for every workout format.
struct WorkoutParityActions {
    var deleteExercise: (Exercise) -> Void
    var deleteDraft: (UUID) -> Void
    var changeFormat: (CustomWorkoutFormat) -> Void
    var addRound: () -> Void
    var removeRound: () -> Void
    var setWarmUpCount: (Int) -> Void
    var setWorkingSetCount: (Int) -> Void
    var logSet: (UUID) -> Void
    var estimateOneRepMax: (Int, Bool) -> Void
    var showPR: (Int) -> Void
    var showPRLoads: (UUID, WorkoutHistoryRecord) -> Void
    var showCalculators: (Exercise) -> Void
    var useNextSetWeight: (UUID, Double) -> Void
    var browseLibrary: (Exercise, String) -> Void
    var editDraft: (UUID) -> Void
    var reopenDraft: (UUID) -> Void
    var showExercise: (Exercise) -> Void
    var showHistory: (Exercise) -> Void
    var showMedia: (Exercise) -> Void
    var setRestSeconds: (Exercise, Int?) -> Void
    var reorderExercises: () -> Void
    var replaceExercise: (Exercise) -> Void
    var switchToAssisted: (Exercise, String) -> Void
    var switchWorkoutFormat: (CustomWorkoutFormat) -> Void
}

private struct WorkoutSwipeToDelete: ViewModifier {
    var isEnabled = true
    let action: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(WorkoutLeftSwipe(isEnabled: isEnabled, action: action))
        } else {
            content.simultaneousGesture(
                DragGesture(minimumDistance: 30, coordinateSpace: .global).onEnded { drag in
                    let movement = drag.translation
                    if movement.width <= -50, -movement.width > abs(movement.height) * 1.5 {
                        action()
                    }
                },
                including: isEnabled ? .all : .subviews
            )
        }
    }
}

@available(iOS 18.0, *)
private struct WorkoutLeftSwipe: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let action: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UISwipeGestureRecognizer {
        let swipe = UISwipeGestureRecognizer()
        swipe.direction = .left
        swipe.delegate = context.coordinator
        swipe.isEnabled = isEnabled
        return swipe
    }

    func updateUIGestureRecognizer(_ swipe: UISwipeGestureRecognizer, context: Context) {
        swipe.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ swipe: UISwipeGestureRecognizer, context: Context) {
        if isEnabled, swipe.state == .ended { action() }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool { true }
    }
}

private enum WorkoutParityStyle {
    static let setMarkerWidth: CGFloat = 34
    static let personalRecordWidth: CGFloat = 72
    static let repsInReserveWidth: CGFloat = 64
    static let logColumnWidth: CGFloat = 38
    static let ink = Color.fwbInk
    static let cream = Color.fwbCanvas
    static let paper = Color.fwbSurfaceRaised
    static let line = Color.fwbBorder
    static let muted = Color.fwbTextMuted
    static let lime = Color.fwbBrandPrimary
    static let emphasis = Color.fwbAttentionText
    static let buttonInk = Color.fwbBrandPrimaryInk
    static let warmUp = Color.fwbBrandPrimary.opacity(0.13)
    static let complete = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 16 / 255, green: 52 / 255, blue: 31 / 255, alpha: 1)
            : UIColor(white: 229 / 255, alpha: 1)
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

struct WorkoutParityFormatPicker: View {
    @Binding var selection: CustomWorkoutFormat
    var title = "Format"
    var showsGuide = false
    var identifier = "customWorkout.formatPicker"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(FWBFont.subheadline.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Menu {
                ForEach(CustomWorkoutFormat.allCases) { format in
                    Button {
                        selection = format
                    } label: {
                        if selection == format {
                            Label(format.title, systemImage: "checkmark")
                        } else {
                            Text(format.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(selection.title)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                }
                .font(FWBFont.body.weight(.semibold))
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(WorkoutParityStyle.paper, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).stroke(WorkoutParityStyle.line, lineWidth: 1) }
            }
            .accessibilityLabel("\(title), \(selection.title)")
            .accessibilityIdentifier(identifier)
            if showsGuide {
                Text(selection.guide)
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(WorkoutParityStyle.ink)
        .padding(.horizontal, 2)
    }
}

struct WorkoutParityGroupView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let group: WorkoutParityGroup
    @Binding var drafts: [WorkoutSetDraft]
    @FocusState.Binding var focusedField: WorkoutParityField?
    let labels: [String: String]
    let mediaByCode: [String: ExerciseMedia]
    let isCustom: Bool
    let suggestions: [String]
    let suggestionMuscleLabels: [String: String]
    let isSaving: Bool
    let validationMessage: String?
    let validationDraftID: UUID?
    let queuedLogIDs: Set<UUID>
    let requestedOpenExerciseCode: String?
    let keyboardFocusRequest: WorkoutParityField?
    let focusMountedRow: (WorkoutParityField) -> Void
    let exerciseMinimizeRequest: WorkoutExerciseMinimizeRequest?
    @ObservedObject var restTimer: RestTimerStore
    let restingRound: Int?
    let restingSetID: UUID?
    let actions: WorkoutParityActions
    var canCopyPR = false
    var showInlineGrouping = true
    var workoutFormat: CustomWorkoutFormat = .single
    var progressionRecommendations: [String: WorkoutProgressionRecommendation] = [:]
    var goalRepRanges: [String: ClosedRange<Int>] = [:]
    var applyProgression: (Exercise) -> Void = { _ in }
    var canEditProgression = false
    var editProgression: (Exercise) -> Void = { _ in }
    var personalRecordSummaries: [String: String] = [:]
    var previousRecords: [String: [Int: WorkoutHistoryRecord]] = [:]
    var restSecondsByCode: [String: Int] = [:]
    var restOverrideCodes: Set<String> = []
    var canReorder = false
    var isClientLogger = false
    var canReorderExercises = false
    var canEditExercise = false
    var showsSetSuggestions = true
    var showsRepsInReserve = false
    var selectedWideIPadExerciseID: String?
    var workingRecords: [String: WorkoutHistoryRecord] = [:]

    @State private var notesExpanded = false
    @State private var expandedExerciseNotes: Set<String> = []
    @State private var prHelpPresented = false
    @State private var expandedProgression: Set<String> = []
    @State private var exerciseExpansionOverrides: [String: Bool] = [:]
    @State private var isCollapsed = false

    private var groupDrafts: [WorkoutSetDraft] {
        let codes = Set(group.exercises.map(\.code))
        return drafts.filter { codes.contains($0.exerciseCode) }
    }

    private var workingDrafts: [WorkoutSetDraft] { groupDrafts.filter { !$0.isWarmUp } }
    private var isComplete: Bool {
        !workingDrafts.isEmpty && workingDrafts.allSatisfy(\.isCompleted)
    }
    private var roundCount: Int { max(WorkoutParityModel.roundCount(group: group, drafts: drafts), 1) }
    private var highlightedRound: Int? {
        WorkoutParityModel.nextUnloggedRound(group: group, drafts: drafts)
    }

    private var exerciseGutter: CGFloat { isClientLogger ? FWBLayout.pagePadding : 11 }
    private var setGutter: CGFloat { isClientLogger ? FWBLayout.pagePadding : 10 }

    private var restingExerciseCode: String? {
        guard isClientLogger, restTimer.isVisible, let restingSetID else { return nil }
        return groupDrafts.first { $0.id == restingSetID }?.exerciseCode
    }

    private var showsCollapsedGroup: Bool { isCollapsed && restingExerciseCode == nil }

    var body: some View {
        VStack(spacing: isClientLogger ? 0 : 14) {
            if group.exercises.count > 1 {
                coachCard(WorkoutParityStyle.cream) {
                    VStack(spacing: 0) {
                        groupHeading
                        if !showsCollapsedGroup {
                            VStack(spacing: isClientLogger ? 0 : 10) {
                                ForEach(group.exercises) { exercise in
                                    if isClientLogger && exercise.id != group.exercises.first?.id { separator }
                                    exerciseLogCard(exercise)
                                }
                            }
                            .padding(isClientLogger ? 0 : 10)
                        }
                    }
                }
            }

            if showsCollapsedGroup {
                if group.exercises.count == 1 {
                    collapsedSingleCard
                }
                if restTimer.isVisible && restingRound != nil {
                    coachCard(WorkoutParityStyle.paper) {
                        roundActionFooter.id("workout.rest.\(group.id)")
                    }
                }
            } else {
                if group.exercises.count == 1 {
                    ForEach(group.exercises) { exercise in
                        exerciseLogCard(exercise)
                    }
                }

                coachCard(WorkoutParityStyle.paper) {
                    roundActionFooter.id("workout.rest.\(group.id)")
                }
            }
            if isClientLogger { separator }
        }
        .foregroundStyle(WorkoutParityStyle.ink)
        .disabled(isSaving)
        .accessibilityIdentifier("workout.parity.group.\(group.id)")
        .onAppear {
            if !isClientLogger && isComplete { isCollapsed = true }
        }
        .onChange(of: isComplete) { _, complete in
            guard !isClientLogger else { return }
            withAnimation(.easeOut(duration: 0.18)) { isCollapsed = complete }
        }
        .onChange(of: exerciseMinimizeRequest) { _, request in
            guard isClientLogger, let request else { return }
            let codes = group.exercises.map(\.code).filter(request.exerciseCodes.contains)
            guard !codes.isEmpty else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                if group.exercises.count == 1 {
                    isCollapsed = true
                } else {
                    for code in codes { exerciseExpansionOverrides[code] = false }
                }
            }
        }
        .onChange(of: requestedOpenExerciseCode) { _, code in
            guard let code, group.exercises.contains(where: { $0.code == code }) else { return }
            exerciseExpansionOverrides[code] = true
            isCollapsed = false
        }
        .task(id: keyboardFocusRequest) {
            guard let keyboardFocusRequest,
                  let draft = groupDrafts.first(where: { $0.id == keyboardFocusRequest.draftID }) else { return }
            exerciseExpansionOverrides[draft.exerciseCode] = true
            isCollapsed = false
        }
        .alert("Personal records", isPresented: $prHelpPresented) {
            Button("Got it", role: .cancel) { }
        } message: {
            Text(personalRecordHelp)
        }
    }

    @ViewBuilder
    private func coachCard<Content: View>(_ fill: Color, @ViewBuilder content: () -> Content) -> some View {
        if isClientLogger {
            content()
        } else {
            content()
                .background(fill)
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .overlay { RoundedRectangle(cornerRadius: 20).stroke(WorkoutParityStyle.line, lineWidth: 1) }
        }
    }

    private func exerciseLogCard(_ exercise: Exercise) -> some View {
        let exerciseRows = groupDrafts
            .filter { $0.exerciseCode == exercise.code }
            .sorted { left, right in
                if left.isWarmUp != right.isWarmUp { return left.isWarmUp }
                return left.setNumber < right.setNumber
            }
        let media = mediaByCode[exercise.code]
        let workingRows = exerciseRows.filter { !$0.isWarmUp }
        let showsSets = exerciseSetsAreExpanded(exercise)
        let showsLargeArtwork = selectedWideIPadExerciseID == exercise.id && media?.hasStaticArtwork == true

        let content = VStack(spacing: 0) {
            if showsLargeArtwork, let media {
                largeExerciseArtwork(exercise, media: media)
            } else if !isClientLogger, let media, media.hasStaticArtwork {
                Button { actions.showMedia(exercise) } label: {
                    ExercisePrimaryArtwork(media: media, prefersFullSizePhoto: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("View \(exercise.name) demonstration")
                .frame(maxWidth: .infinity)
                .frame(height: 182)
                .background(WorkoutParityStyle.cream)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 11)
                .padding(.top, 11)
            }
            VStack(alignment: .leading, spacing: 6) {
                if !isClientLogger { coachExerciseActionRow(exercise, media: media) }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if isClientLogger && !showsLargeArtwork && !exercise.name.isEmpty {
                            exerciseThumbnail(exercise, media: media)
                        }
                        Text(labels[exercise.code] ?? "1")
                            .font(WorkoutParityStyle.heading(12))
                            .foregroundStyle(WorkoutParityStyle.emphasis)
                            .fixedSize(horizontal: isClientLogger, vertical: false)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .overlay { RoundedRectangle(cornerRadius: 5).stroke(WorkoutParityStyle.emphasis) }
                        exerciseTitleButton(exercise)
                            .firstWorkoutTourAnchor(.exercise(exercise.id))
                        if isClientLogger {
                            exerciseOptionsMenu(exercise)
                                .firstWorkoutTourAnchor(.options(exercise.id))
                            if !showsSets { exerciseCollapseControl(exercise, isExpanded: false) }
                        }
                    }
                    if let media {
                        Text([media.equipment, media.primaryMuscle].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(FWBFont.sized(11))
                            .foregroundStyle(WorkoutParityStyle.muted)
                            .lineLimit(1)
                    }
                    if !isCustom && !exercise.prescription.isEmpty {
                        Text("Target: \(exercise.prescription)")
                            .font(FWBFont.sized(11))
                            .foregroundStyle(WorkoutParityStyle.muted)
                            .lineLimit(1)
                    }
                    if let range = goalRepRanges[exercise.code] {
                        completionCaption(for: workingRows, goal: range)
                    } else if group.exercises.count == 1 {
                        groupCompletion
                    } else {
                        Text("\(workingRows.filter(\.isCompleted).count) / \(workingRows.count) complete")
                            .font(FWBFont.sized(11))
                            .foregroundStyle(WorkoutParityStyle.emphasis)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
            }
            .padding(.horizontal, exerciseGutter)
            .padding(.vertical, 11)

            HStack(spacing: 8) {
                if !exercise.name.isEmpty {
                    Button { focusedField = nil; actions.showMedia(exercise) } label: {
                        restNoteControlLabel("Guide", icon: "info.circle")
                    }
                    .accessibilityHint("View form photos and instructions without logging a set")
                    .accessibilityIdentifier("workout.parity.guide.\(exercise.code)")
                    .firstWorkoutTourAnchor(.guide(exercise.id))
                }
                Menu {
                    if restOverrideCodes.contains(exercise.code) {
                        Button("Use workout default") { actions.setRestSeconds(exercise, nil) }
                    }
                    Button("Off") { actions.setRestSeconds(exercise, 0) }
                    ForEach([30, 60, 90, 120, 180], id: \.self) { seconds in
                        Button(restDurationLabel(seconds)) { actions.setRestSeconds(exercise, seconds) }
                    }
                } label: {
                    restNoteControlLabel(
                        "Rest: \(restSecondsByCode[exercise.code].map(restDurationLabel) ?? "OFF")",
                        icon: "clock"
                    )
                }
                .accessibilityIdentifier("workout.parity.rest.\(exercise.code)")
                .firstWorkoutTourAnchor(.rest(exercise.id))

                Button {
                    if !expandedExerciseNotes.insert(exercise.code).inserted {
                        expandedExerciseNotes.remove(exercise.code)
                    }
                } label: {
                    restNoteControlLabel(isClientLogger ? "Notes" : "Note", icon: "note.text.badge.plus")
                }
                .accessibilityIdentifier("workout.parity.note.\(exercise.code)")
                .firstWorkoutTourAnchor(.note(exercise.id))
                if isClientLogger {
                    Button {
                        focusedField = nil
                        actions.showCalculators(exercise)
                    } label: {
                        restNoteControlLabel("Calculator", icon: "function")
                    }
                    .accessibilityLabel("Workout calculators for \(exercise.name)")
                    .accessibilityHint("Opens plate loading, simple addition, and one-rep max calculators")
                    .accessibilityIdentifier("workout.parity.calculators.\(exercise.code)")
                } else if showsSets {
                    Spacer(minLength: 0)
                    Button {
                        focusedField = nil
                        withAnimation(.easeOut(duration: 0.18)) {
                            if group.exercises.count == 1 { isCollapsed = true }
                            else { exerciseExpansionOverrides[exercise.code] = false }
                        }
                    } label: {
                        Image(systemName: "chevron.up")
                            .foregroundStyle(WorkoutParityStyle.emphasis)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(group.exercises.count == 1 ? "Collapse \(exercise.name)" : "Hide sets for \(exercise.name)")
                    .accessibilityHint("Keeps unlogged sets and leaves this workout open")
                    .accessibilityIdentifier("workout.parity.hideSets.\(exercise.code)")
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, exerciseGutter)
            .padding(.bottom, 9)

            if expandedExerciseNotes.contains(exercise.code),
               let noteDraft = exerciseRows.first(where: { !$0.isWarmUp }) {
                TextField("Add an exercise note", text: noteBinding(for: noteDraft), axis: .vertical)
                    .font(FWBFont.sized(14))
                    .padding(10)
                    .frame(minHeight: 44, alignment: .topLeading)
                    .background(WorkoutParityStyle.cream, in: RoundedRectangle(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).stroke(WorkoutParityStyle.line, lineWidth: 1) }
                    .padding(.horizontal, exerciseGutter)
                    .padding(.bottom, 10)
                    .accessibilityIdentifier("workout.parity.noteField.\(exercise.code)")
            }

            if showsSets {
                let showsRIRColumn = selectedWideIPadExerciseID != nil && exerciseRows.contains(where: \.supportsRepsInReserve)
                let showsRepSuggestions = showsSetSuggestions && WorkoutAssistance.kind(exercise.name) == nil
                let workingWeight = workingRows.first(where: {
                    $0.setType == .working && $0.weightValue.isFinite && $0.weightValue > 0
                })?.weightValue ?? progressionRecommendations[exercise.code]?.targets.first?.weight
                let history = previousRecords[exercise.code] ?? [:]
                let rows = exerciseRows.map { draft in
                    (draft: draft, guidance: WorkoutSetFieldGuidance.make(
                        for: exercise, draft: draft, drafts: drafts, previousRecords: history
                    ))
                }
                let planRepTargets = showsRepSuggestions ? rows.compactMap(\.guidance.planRepTarget) : []
                let sharedPlanRepTarget = planRepTargets.first.flatMap { first in
                    planRepTargets.allSatisfy { $0 == first } ? first : nil
                }
                if let sharedPlanRepTarget, rows.contains(where: {
                    $0.guidance.planRepTarget != nil && !$0.draft.isCompleted && $0.draft.reps.isEmpty
                }) {
                    Text("Target reps: \(sharedPlanRepTarget)")
                        .font(FWBFont.sized(11).weight(.semibold))
                        .foregroundStyle(WorkoutParityStyle.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, setGutter)
                        .padding(.bottom, 5)
                }
                separator
                if !isClientLogger || !dynamicTypeSize.isAccessibilitySize {
                    exerciseTableHeadings(for: exercise, showsRIRColumn: showsRIRColumn)
                    separator
                }

                ForEach(rows, id: \.draft.id) { draft, guidance in
                    let round = draft.isWarmUp ? 0 : draft.setNumber
                    let warmUpNumber = draft.warmUpOrdinal
                        ?? ((exerciseRows.firstIndex(where: { $0.id == draft.id }) ?? 0) + 1)
                    WorkoutParitySetRow(
                        draft: binding(for: draft),
                        code: draft.isWarmUp ? "W\(warmUpNumber)" : "\(draft.setNumber)",
                        previous: draft.isWarmUp ? nil : guidance.previous,
                        weightPlaceholder: showsSetSuggestions ? guidance.weight : "",
                        warmUpLoadFraction: isClientLogger && draft.isWarmUp && WorkoutAssistance.kind(exercise.name) == nil
                            ? workingWeight.flatMap { WarmUpCalculator.loadFraction(weight: draft.weightValue, workingWeight: $0) }
                            : nil,
                        repsPlaceholder: showsRepSuggestions ? guidance.reps : "",
                        planRepTarget: showsRepSuggestions ? guidance.planRepTarget : nil,
                        showsSetPlanTarget: sharedPlanRepTarget == nil,
                        showsPersonalRecord: isClientLogger,
                        workingRecord: workingRecords[exercise.code],
                        nextSetAdvice: draft.isWarmUp || WorkoutAssistance.kind(draft.exerciseName) != nil ? nil : nextSetWeightAdvice(for: draft, round: round),
                        focus: $focusedField,
                        showsColumnHeadings: false,
                        isQueued: queuedLogIDs.contains(draft.id),
                        showsRepsInReserve: showsRepsInReserve && draft.supportsRepsInReserve,
                        showsRIRColumn: showsRIRColumn,
                        onShowPRLoads: { actions.showPRLoads(draft.id, $0) },
                        onUseNextSetWeight: { weight in actions.useNextSetWeight(draft.id, weight) },
                        onLog: { focusedField = nil; actions.logSet(draft.id) },
                        onReopen: { actions.reopenDraft(draft.id) },
                        onEdit: { actions.editDraft(draft.id) }
                    )
                    .padding(.horizontal, setGutter)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                    .modifier(WorkoutSwipeToDelete(
                        isEnabled: isClientLogger && canEditExercise && focusedField == nil && !queuedLogIDs.contains(draft.id),
                        action: { actions.deleteDraft(draft.id) }
                    ))
                    .id("workout.parity.draft.\(draft.id)")
                    .task(id: keyboardFocusRequest?.draftID == draft.id ? keyboardFocusRequest : nil) {
                        guard let keyboardFocusRequest, keyboardFocusRequest.draftID == draft.id else { return }
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        focusMountedRow(keyboardFocusRequest)
                    }
                    if isClientLogger && restingSetID == draft.id {
                        WorkoutInlineRestTimer(store: restTimer)
                            .padding(.horizontal, setGutter)
                    }
                    if validationDraftID == draft.id, let validationMessage, !validationMessage.isEmpty {
                        Text(validationMessage)
                            .font(FWBFont.sized(12).weight(.semibold))
                            .foregroundStyle(Color.fwbRed)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .accessibilityIdentifier("workout.parity.validation.\(draft.id)")
                    }
                    if draft.id != exerciseRows.last?.id { separator }
                }

                if let recommendation = progressionRecommendations[exercise.code],
                   !recommendation.targets.isEmpty,
                   expandedProgression.contains(exercise.code) {
                    separator
                    progressionCard(recommendation, exercise: exercise)
                        .padding(10)
                }

                exerciseSetFooter(exercise)
            } else if !isClientLogger {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        exerciseExpansionOverrides[exercise.code] = true
                    }
                } label: {
                    Text("Show sets")
                        .font(FWBFont.sized(13).weight(.bold))
                        .foregroundStyle(WorkoutParityStyle.emphasis)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, isClientLogger ? FWBLayout.pagePadding : 12)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workout.parity.showSets.\(exercise.code)")
            }
        }
        return coachCard(WorkoutParityStyle.paper) { content }
            .accessibilityIdentifier("workout.parity.exerciseCard.\(exercise.code)")
            .id("workout.parity.exercise.\(exercise.id)")
    }

    private func exerciseSetFooter(_ exercise: Exercise) -> some View {
        let addTitle = group.format == .single ? "Add set" : "Add round"
        let addSet = Button { actions.addRound() } label: {
            exerciseSetFooterLabel(addTitle, icon: "plus.circle")
        }
        .accessibilityLabel(addTitle)
        .accessibilityIdentifier("workout.parity.addSet.\(exercise.code)")
        let history = Button { actions.showHistory(exercise) } label: {
            exerciseSetFooterLabel("History", icon: "clock.arrow.circlepath")
        }
        .disabled(exercise.name.isEmpty)
        .accessibilityLabel("History")
        .accessibilityIdentifier("workout.parity.exerciseHistory.\(exercise.code)")
        .firstWorkoutTourAnchor(.history(exercise.id))

        return Group {
            if isClientLogger {
                HStack(spacing: 4) {
                    addSet.frame(maxWidth: .infinity, alignment: .leading)
                    history.frame(maxWidth: .infinity)
                    exerciseCollapseControl(exercise, isExpanded: true)
                        // Align the chevron with the Log checkbox while retaining a 44-point hit area.
                        .padding(.trailing, (WorkoutParityStyle.logColumnWidth - 44) / 2)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, setGutter)
                .padding(.vertical, 2)
            } else {
                HStack {
                    addSet
                    Spacer()
                    history
                }
                .padding(12)
            }
        }
        .font(FWBFont.sized(13).weight(.bold))
        .foregroundStyle(WorkoutParityStyle.emphasis)
    }

    @ViewBuilder
    private func exerciseSetFooterLabel(_ title: String, icon: String) -> some View {
        let label = Label(title, systemImage: icon)
        if isClientLogger {
            ViewThatFits(in: .horizontal) {
                label.fixedSize()
                label.labelStyle(.titleOnly).fixedSize()
                label.labelStyle(.iconOnly)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        } else {
            label
        }
    }

    private func restDurationLabel(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds)s" : seconds % 60 == 0 ? "\(seconds / 60)m" : "\(seconds / 60)m \(seconds % 60)s"
    }

    private func restNoteControlLabel(_ title: String, icon: String) -> some View {
        let iconAndLabel = HStack(spacing: 5) {
            Image(systemName: icon).frame(width: 16)
            Text(title).lineLimit(1).minimumScaleFactor(0.8)
        }
        return Group {
            if isClientLogger {
                ViewThatFits(in: .horizontal) {
                    iconAndLabel.fixedSize(horizontal: true, vertical: false)
                    Text(title).lineLimit(1).minimumScaleFactor(0.7)
                }
            } else {
                iconAndLabel
            }
        }
        .font(FWBFont.sized(12).weight(.semibold))
        .foregroundStyle(WorkoutParityStyle.ink)
        .frame(maxWidth: .infinity, minHeight: isClientLogger ? 44 : 40)
        .padding(.horizontal, 5)
        .contentShape(Rectangle())
        .background(isClientLogger ? Color.clear : WorkoutParityStyle.cream, in: RoundedRectangle(cornerRadius: 11))
        .overlay {
            if !isClientLogger { RoundedRectangle(cornerRadius: 11).stroke(WorkoutParityStyle.line, lineWidth: 1) }
        }
    }

    private func exerciseTableHeadings(for exercise: Exercise, showsRIRColumn: Bool) -> some View {
        HStack(spacing: 7) {
            Text("SET").frame(width: WorkoutParityStyle.setMarkerWidth)
            Text(isClientLogger ? "PR" : "PREVIOUS")
                .frame(width: isClientLogger ? WorkoutParityStyle.personalRecordWidth : 78)
            Text(WorkoutAssistance.kind(exercise.name) == nil ? "WEIGHT" : "ASSIST (LB)")
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
            Text("REPS").frame(maxWidth: .infinity)
            if showsRIRColumn { Text("RIR").frame(width: WorkoutParityStyle.repsInReserveWidth) }
            Text("LOG").frame(width: WorkoutParityStyle.logColumnWidth)
        }
        .font(WorkoutParityStyle.heading(10))
        .foregroundStyle(WorkoutParityStyle.muted)
        .frame(minHeight: 34)
        .padding(.horizontal, setGutter)
    }

    private var roundActionFooter: some View {
        return VStack(spacing: 8) {
            if validationDraftID == nil, let validationMessage, !validationMessage.isEmpty {
                Text(validationMessage)
                    .font(FWBFont.sized(12).weight(.semibold))
                    .foregroundStyle(Color.fwbRed)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .accessibilityIdentifier("workout.parity.validation.\(group.id)")
            }
            if restTimer.isVisible && restingRound != nil {
                HStack(spacing: 8) {
                    Button { restTimer.adjust(seconds: -15) } label: {
                        Text("−15").frame(width: 48, height: 48)
                    }
                    Button {
                        if restTimer.phase == .complete { restTimer.dismiss() }
                        else { restTimer.togglePause() }
                    } label: {
                        Text(restTimer.phase == .complete ? "Rest complete" : "Rest \(restTimer.timeLabel) · \(restTimer.phase == .paused ? "Resume" : "Pause")")
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    Button { restTimer.adjust(seconds: 15) } label: {
                        Text("+15").frame(width: 48, height: 48)
                    }
                }
                .font(WorkoutParityStyle.heading(11))
                .buttonStyle(WorkoutParityControlStyle(accented: false))
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
        }
    }

    private var groupHeading: some View {
        VStack(alignment: .leading, spacing: 5) {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 5) {
                groupTitle.fixedSize()
                Spacer(minLength: 0)
                groupCompletion.fixedSize()
                if canReorder { reorderHandle }
                if !isClientLogger { groupOptionsMenu }
                collapseButton
            }
            VStack(alignment: .leading, spacing: 6) {
                groupTitle
                HStack {
                    groupCompletion
                    Spacer()
                    if canReorder { reorderHandle }
                    if !isClientLogger { groupOptionsMenu }
                    collapseButton
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if group.exercises.count > 1 {
            Text(isCollapsed
                ? group.exercises.map(\.name).joined(separator: " · ")
                : "\(group.exercises.count) exercises · \(roundCount) rounds")
                .font(FWBFont.sized(12))
                .foregroundStyle(WorkoutParityStyle.muted)
                .lineLimit(2)
        }
        }
        .padding(.horizontal, isClientLogger ? FWBLayout.pagePadding : 12)
        .padding(.vertical, 9)
        .background(WorkoutParityStyle.cream)
        .overlay(alignment: .bottom) { separator }
    }

    private var collapsedSingleCard: some View {
        let content = HStack(spacing: 10) {
            if isClientLogger, let exercise = group.exercises.first, !exercise.name.isEmpty {
                exerciseThumbnail(exercise, media: mediaByCode[exercise.code])
            }
            VStack(alignment: .leading, spacing: 3) {
                if isClientLogger, let exercise = group.exercises.first {
                    exerciseTitleButton(exercise)
                } else {
                    Text(group.title)
                        .font(WorkoutParityStyle.heading(17))
                        .lineLimit(2)
                }
                completionCaption(
                    for: workingDrafts,
                    goal: group.exercises.first.flatMap { goalRepRanges[$0.code] }
                )
            }
            Spacer(minLength: 4)
            if canReorder { reorderHandle }
            if isClientLogger, let exercise = group.exercises.first {
                exerciseOptionsMenu(exercise)
                exerciseCollapseControl(exercise, isExpanded: false)
            } else {
                collapseButton
            }
        }
        .padding(.horizontal, isClientLogger ? FWBLayout.pagePadding : 12)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        return coachCard(WorkoutParityStyle.paper) { content }
    }

    private var collapseButton: some View {
        Button(action: toggleCollapse) {
            Image(systemName: isCollapsed ? "chevron.down" : "chevron.up")
                .font(FWBFont.sized(14).weight(.bold))
                .frame(width: 32, height: 36)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(isCollapsed ? "Expand" : "Collapse") \(group.title)")
        .accessibilityIdentifier("workout.parity.toggleCollapse.\(group.id)")
    }

    private func toggleCollapse() {
        withAnimation(.easeOut(duration: 0.18)) { isCollapsed.toggle() }
    }

    private func exerciseSetsAreExpanded(_ exercise: Exercise) -> Bool {
        if restingExerciseCode == exercise.code { return true }
        return group.exercises.count == 1 ? !isCollapsed : exerciseExpansionOverrides[exercise.code] ?? true
    }

    private func toggleExerciseSets(_ exercise: Exercise) {
        focusedField = nil
        let expand = !exerciseSetsAreExpanded(exercise)
        withAnimation(.easeOut(duration: 0.18)) {
            if !expand, restingExerciseCode == exercise.code { restTimer.dismiss() }
            if group.exercises.count == 1 {
                isCollapsed = !expand
            } else {
                exerciseExpansionOverrides[exercise.code] = expand
            }
        }
    }

    private func exerciseCollapseControl(_ exercise: Exercise, isExpanded: Bool) -> some View {
        Button {
            toggleExerciseSets(exercise)
        } label: {
            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                .font(FWBFont.sized(14).weight(.bold))
                .foregroundStyle(WorkoutParityStyle.emphasis)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(isExpanded ? "Minimize" : "Expand") \(exercise.name)")
        .accessibilityIdentifier("workout.parity.exerciseToggleSets.\(exercise.code)")
    }

    private var reorderHandle: some View {
        Image(systemName: "line.3.horizontal")
            .font(FWBFont.sized(17).weight(.semibold))
            .foregroundStyle(WorkoutParityStyle.emphasis)
            .frame(width: 32, height: 36)
            .contentShape(Rectangle())
            .draggable(group.id)
            .accessibilityLabel("Drag to reorder \(group.title)")
            .accessibilityHint("Move this card above or below another workout card")
            .accessibilityIdentifier("workout.parity.reorderHandle.\(group.id)")
    }

    private var groupTitle: some View {
        Text(group.title)
            .font(WorkoutParityStyle.heading(19))
            .tracking(-0.65)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var groupCompletion: some View {
        completionCaption(for: workingDrafts)
    }

    private func completionCaption(for sets: [WorkoutSetDraft], goal: ClosedRange<Int>? = nil) -> some View {
        let completed = sets.filter(\.isCompleted).count
        let caption = if let goal {
            Text("\(completed)/\(sets.count) COMPLETE · GOAL TARGET \(goal.lowerBound)–\(goal.upperBound) REPS")
        } else {
            Text("\(completed) / \(sets.count) COMPLETE")
        }
        return caption
            .font(WorkoutParityStyle.heading(11))
            .tracking(0.3)
            .foregroundStyle(WorkoutParityStyle.emphasis)
            .padding(.top, 3)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var groupOptionsMenu: some View {
        Menu {
            if isCustom && showInlineGrouping {
                Button("Make superset") { actions.changeFormat(.superset) }
                Button("Make circuit") { actions.changeFormat(.circuit) }
            } else if isCustom && workoutFormat != .single {
                Button("Switch workout to Straight Sets") { actions.changeFormat(.single) }
            }
            Button("Personal records and history") {
                actions.showPR(highlightedRound ?? roundCount)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(FWBFont.sized(17).weight(.bold))
                .frame(width: 32, height: 36)
        }
        .accessibilityLabel("Workout group options")
    }

    @ViewBuilder
    private func exerciseTitleButton(_ exercise: Exercise) -> some View {
        let chooseExercise = isCustom && exercise.name.isEmpty
        let canUseTitleGestures = isClientLogger && canEditExercise && !exercise.name.isEmpty
        let title = Button {
            if chooseExercise { actions.browseLibrary(exercise, "") }
            else { actions.showExercise(exercise) }
        } label: {
            Text(exercise.name.isEmpty ? "CHOOSE EXERCISE" : exercise.name.uppercased())
                .font(WorkoutParityStyle.heading(15))
                .foregroundStyle(WorkoutParityStyle.emphasis)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: isClientLogger ? .infinity : nil, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .layoutPriority(1)
        .accessibilityLabel(chooseExercise ? "Choose exercise" : "Details for \(exercise.name)")
        .accessibilityIdentifier(chooseExercise
            ? "workout.parity.chooseExercise.\(exercise.code)"
            : "workout.parity.exerciseDetails.\(exercise.code)")

        if canUseTitleGestures {
            title
                .highPriorityGesture(LongPressGesture().onEnded { _ in actions.replaceExercise(exercise) })
                .modifier(WorkoutSwipeToDelete { actions.deleteExercise(exercise) })
                .accessibilityHint("Opens exercise details. Touch and hold to replace or swipe left to remove.")
                .accessibilityActions {
                    Button("Replace exercise") { actions.replaceExercise(exercise) }
                    Button("Remove exercise", role: .destructive) { actions.deleteExercise(exercise) }
                }
        } else {
            title.accessibilityHint(chooseExercise
                ? "Opens the exercise picker" : "Opens exercise summary, history, and instructions")
        }
    }

    private func largeExerciseArtwork(_ exercise: Exercise, media: ExerciseMedia) -> some View {
        Button {
            focusedField = nil
            actions.showMedia(exercise)
        } label: {
            ExercisePrimaryArtwork(media: media, prefersFullSizePhoto: true, showsPoseLabels: true)
                .frame(maxWidth: 400, maxHeight: 228)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("View \(exercise.name) demonstration")
        .accessibilityIdentifier("workout.parity.exerciseArtwork.\(exercise.code)")
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, exerciseGutter)
        .padding(.top, 11)
    }

    private func exerciseThumbnail(_ exercise: Exercise, media: ExerciseMedia?) -> some View {
        let size: CGFloat = 48
        return Button {
            focusedField = nil
            actions.showMedia(exercise)
        } label: {
            ExerciseCompactThumbnailArtwork(exerciseName: exercise.name, media: media)
                .frame(width: size, height: size)
                .background(WorkoutParityStyle.cream)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
                .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("View \(exercise.name) demonstration")
        .accessibilityIdentifier("workout.parity.exerciseArtwork.\(exercise.code)")
    }

    @ViewBuilder
    private func exerciseFallbackArtwork(_ exercise: Exercise, media: ExerciseMedia?, size: CGFloat) -> some View {
        if let asset = ExerciseMuscleHighlight.assetName(for: exercise.name, primaryMuscle: media?.primaryMuscle) {
            Image(asset)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .accessibilityLabel("\(exercise.name) highlighted muscles")
        } else {
            ExerciseMuscleBadge(
                target: WorkoutMuscleTarget(
                    muscle: media?.primaryMuscle ?? ExerciseLibrary.category(for: exercise.name) ?? ""
                ),
                fallbackSymbol: "figure.strengthtraining.traditional"
            )
            .frame(width: size, height: size)
            .accessibilityLabel("\(exercise.name) exercise icon")
        }
    }

    private func coachExerciseActionRow(_ exercise: Exercise, media: ExerciseMedia?) -> some View {
        HStack(spacing: 9) {
            if media?.hasStaticArtwork != true {
                exerciseFallbackArtwork(exercise, media: media, size: 54)
            }
            Spacer(minLength: 0)
            if group.exercises.count == 1, canReorder { reorderHandle }
            exerciseOptionsMenu(exercise)
            if group.exercises.count == 1 { collapseButton }
        }
    }

    private func exerciseOptionsMenu(_ exercise: Exercise) -> some View {
        Menu {
            if isClientLogger {
                Button("Reorder exercises", systemImage: "arrow.up.arrow.down", action: actions.reorderExercises)
                    .disabled(!canReorderExercises)
                Button("Replace exercise", systemImage: "arrow.left.arrow.right") { actions.replaceExercise(exercise) }
                if let assisted = WorkoutAssistance.assistedAlternative(to: exercise.name) {
                    Button("Switch to assisted", systemImage: "arrow.left.arrow.right") {
                        actions.switchToAssisted(exercise, assisted)
                    }
                    .accessibilityHint("Keeps any existing sets and creates a separate assisted exercise if needed")
                }
                if isCustom {
                    ForEach(CustomWorkoutFormat.allCases.filter { $0 != workoutFormat }) { format in
                        Button("Switch workout to \(format.title)", systemImage: format.systemImage) {
                            actions.switchWorkoutFormat(format)
                        }
                    }
                }
                let expanded = exerciseSetsAreExpanded(exercise)
                Button(expanded ? "Minimize exercise" : "Expand exercise",
                       systemImage: expanded ? "chevron.up" : "chevron.down") {
                    toggleExerciseSets(exercise)
                }
                .accessibilityIdentifier("workout.parity.menu.toggleSets.\(exercise.code)")
                Button("Remove exercise", systemImage: "trash", role: .destructive) { actions.deleteExercise(exercise) }
            } else {
                coachExerciseOptions(exercise)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(FWBFont.sized(18).weight(.bold))
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("More options for \(exercise.name)")
        .accessibilityIdentifier("workout.parity.exerciseOptions.\(exercise.code)")
    }

    @ViewBuilder
    private func coachExerciseOptions(_ exercise: Exercise) -> some View {
        Button("Exercise details") { actions.showExercise(exercise) }
        Button("Exercise history") { actions.showHistory(exercise) }
        if group.exercises.count == 1 {
            if isCustom && showInlineGrouping {
                Button("Make superset") { actions.changeFormat(.superset) }
                Button("Make circuit") { actions.changeFormat(.circuit) }
            } else if isCustom && workoutFormat != .single {
                Button("Switch workout to Straight Sets") { actions.changeFormat(.single) }
            }
            Button("Personal records and history") { actions.showPR(highlightedRound ?? roundCount) }
        }
        if isCustom {
            Button("Change exercise") { actions.browseLibrary(exercise, "") }
            Button("Remove exercise", role: .destructive) { actions.deleteExercise(exercise) }
        }
        let warmUpCount = WorkoutParityModel.warmUpCount(group: group, drafts: drafts)
        Button(group.format == .single ? "Add warm-up set" : "Add warm-up round") {
            actions.setWarmUpCount(min(warmUpCount + 1, 3))
        }
        .disabled(warmUpCount >= 3)
        Button(group.format == .single ? "Remove last warm-up set" : "Remove last warm-up round") {
            actions.setWarmUpCount(max(warmUpCount - 1, 0))
        }
        .disabled(warmUpCount == 0)
        Button(group.format == .single ? "Delete last set" : "Delete last round", action: actions.removeRound)
            .disabled(roundCount <= 1)
        if canEditProgression && !exercise.name.isEmpty {
            Button("Progression settings") { editProgression(exercise) }
        }
        if let recommendation = progressionRecommendations[exercise.code], !recommendation.targets.isEmpty {
            Button(expandedProgression.contains(exercise.code) ? "Hide suggested targets" : "Show suggested targets") {
                if !expandedProgression.insert(exercise.code).inserted { expandedProgression.remove(exercise.code) }
            }
        }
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
                    .foregroundStyle(group.format == format ? WorkoutParityStyle.emphasis : WorkoutParityStyle.muted)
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
                    if let media, media.hasStaticArtwork {
                        Button { actions.showMedia(exercise) } label: {
                            ZStack(alignment: .bottomTrailing) {
                                ExercisePrimaryArtwork(media: media)
                                    .frame(width: 112, height: 74)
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
                                    .foregroundStyle(WorkoutParityStyle.emphasis)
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
                    if !exercise.name.isEmpty {
                        Button { actions.showHistory(exercise) } label: {
                            VStack(spacing: 2) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(FWBFont.sized(17).weight(.semibold))
                                Text("History")
                                    .font(FWBFont.sized(9).weight(.bold))
                            }
                            .foregroundStyle(WorkoutParityStyle.emphasis)
                            .frame(width: 54, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Exercise history for \(exercise.name)")
                        .accessibilityIdentifier("workout.parity.exerciseHistory.\(exercise.code)")
                    }
                    if media?.hasStaticArtwork != true, let url = media?.fallbackDemoURL ?? exercise.demoURL {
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


}

private struct WorkoutKeyboardRestControls: View {
    @ObservedObject var store: RestTimerStore

    var body: some View {
        if store.isVisible {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    restAdjustment(increasing: false)
                    countdown.fixedSize(horizontal: true, vertical: false)
                    restAdjustment(increasing: true)
                }
                VStack(spacing: 4) {
                    countdown
                    HStack(spacing: 14) {
                        restAdjustment(increasing: false)
                        restAdjustment(increasing: true)
                    }
                }
            }
        }
    }

    private var countdown: some View {
        VStack(spacing: 1) {
            Label(status, systemImage: "timer")
                .font(FWBFont.caption2.weight(.bold))
                .textCase(.uppercase)
                .tracking(0.8)
                .foregroundStyle(Color.fwbHeading)
            Text(store.timeLabel)
                .font(FWBFont.sized(38, relativeTo: .largeTitle).weight(.heavy))
                .monospacedDigit()
                .foregroundStyle(WorkoutParityStyle.ink)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status)
        .accessibilityValue(store.timeLabel)
        .accessibilityIdentifier("workout.keyboard.restTimer")
    }

    private func restAdjustment(increasing: Bool) -> some View {
        Button(increasing ? "+15s" : "−15s") {
            store.adjust(seconds: increasing ? 15 : -15)
        }
        .buttonStyle(WorkoutKeyboardAdjustmentStyle(minimumWidth: 52))
        .disabled(!increasing && store.phase == .complete)
        .accessibilityLabel(increasing ? "Add 15 seconds to rest" : "Subtract 15 seconds from rest")
        .accessibilityIdentifier(increasing ? "workout.keyboard.restTimer.increase" : "workout.keyboard.restTimer.decrease")
    }

    private var status: String {
        switch store.phase {
        case .idle, .running: "Rest"
        case .paused: "Rest paused"
        case .complete: "Rest complete"
        }
    }
}

private struct WorkoutKeyboardAdjustmentStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var minimumWidth: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(FWBFont.sized(14).weight(.bold))
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(minWidth: minimumWidth, minHeight: 44)
            .foregroundStyle(Color.fwbHeading)
            .background(Color.fwbSurface, in: Capsule())
            .overlay { Capsule().strokeBorder(WorkoutParityStyle.line) }
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
    }
}

struct WorkoutKeyboardActionBar: View {
    let adjustment: WorkoutParityMetric?
    let adjust: (Bool) -> Void
    let showsNext: Bool
    let onNext: () -> Void
    let onDone: () -> Void
    let showsLog: Bool
    let canLog: Bool
    let onLog: () -> Void
    let restTimer: RestTimerStore?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 6) {
            if let restTimer { WorkoutKeyboardRestControls(store: restTimer) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    adjustmentButtons
                    Spacer(minLength: 0)
                    actionButtons
                }
                VStack(spacing: 4) {
                    adjustmentButtons.frame(maxWidth: .infinity, alignment: .leading)
                    actionButtons.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 8)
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

    @ViewBuilder
    private var adjustmentButtons: some View {
        if let adjustment, let step = adjustment.keyboardStep {
            HStack(spacing: 4) {
                adjustmentButton("−\(step)", step: step, metric: adjustment, increasing: false)
                adjustmentButton("+\(step)", step: step, metric: adjustment, increasing: true)
            }
            .fixedSize()
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 6) {
            if showsNext {
                actionButton(action: onNext) { Text("Next") }
            }
            if showsLog {
                actionButton(action: onLog) { Text("Log") }
                    .disabled(!canLog)
                    .opacity(canLog ? 1 : 0.55)
                    .accessibilityLabel("Log current set")
                    .accessibilityIdentifier("workout.keyboard.log")
            }
            actionButton(action: onDone) { Image(systemName: "xmark") }
                .accessibilityLabel("Close keyboard")
                .accessibilityIdentifier("workout.keyboard.close")
        }
        .fixedSize()
    }

    private func adjustmentButton(_ title: String, step: Int, metric: WorkoutParityMetric, increasing: Bool) -> some View {
        Button(title) { adjust(increasing) }
        .buttonStyle(WorkoutKeyboardAdjustmentStyle())
        .accessibilityLabel("\(increasing ? "Increase" : "Decrease") \(metric.rawValue) by \(step)")
        .accessibilityIdentifier(increasing ? "workout.keyboard.increase" : "workout.keyboard.decrease")
    }

    private func actionButton<Label: View>(action: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button(action: action) {
            label()
                .font(FWBFont.sized(14).weight(.bold))
                .foregroundStyle(WorkoutParityStyle.buttonInk)
                .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? 6 : 9)
                .frame(minWidth: 44, minHeight: 44)
                .background(Color.fwbAccentFill, in: Capsule())
                .overlay { Capsule().stroke(WorkoutParityStyle.line, lineWidth: 1) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

enum WorkoutParityField: Hashable {
    case weight(UUID), reps(UUID), duration(UUID), rir(UUID)

    var draftID: UUID {
        switch self {
        case .weight(let id), .reps(let id), .duration(let id), .rir(let id): id
        }
    }

    func keyboardAdjustment(for draft: WorkoutSetDraft) -> WorkoutParityMetric? {
        switch self {
        case .weight: .weight
        case .reps: draft.setType == .timed ? nil : .reps
        case .duration, .rir: nil
        }
    }

    static func next(after focus: WorkoutParityField, isTimedSet: Bool = false, canEditRIR: Bool = false) -> WorkoutParityField? {
        switch focus {
        case .weight(let id):
            return isTimedSet ? .duration(id) : .reps(id)
        case .reps(let id):
            return canEditRIR && !isTimedSet ? .rir(id) : nil
        case .duration, .rir:
            return nil
        }
    }
}

private struct WorkoutParitySetRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Binding var draft: WorkoutSetDraft
    let code: String
    let previous: WorkoutHistoryRecord?
    let weightPlaceholder: String
    let warmUpLoadFraction: Double?
    let repsPlaceholder: String
    let planRepTarget: String?
    let showsSetPlanTarget: Bool
    let showsPersonalRecord: Bool
    let workingRecord: WorkoutHistoryRecord?
    let nextSetAdvice: WorkoutNextSetWeightAdvice?
    @FocusState.Binding var focus: WorkoutParityField?
    var showsColumnHeadings = true
    var isQueued = false
    var showsRepsInReserve = false
    var showsRIRColumn = false
    let onShowPRLoads: (WorkoutHistoryRecord) -> Void
    let onUseNextSetWeight: (Double) -> Void
    let onLog: () -> Void
    let onReopen: () -> Void
    let onEdit: () -> Void

    private var isAssisted: Bool { WorkoutAssistance.kind(draft.exerciseName) != nil }
    private var isTimedCardio: Bool { draft.exerciseCode == "CARDIO" && draft.setType == .timed }
    private var usesPersonalRecord: Bool { showsPersonalRecord && !isTimedCardio }
    private var usesStackedFields: Bool { showsPersonalRecord && dynamicTypeSize.isAccessibilitySize }
    private var visiblePlanRepTarget: String? { !draft.isCompleted && draft.reps.isEmpty ? planRepTarget : nil }

    private var planRepHint: String? {
        guard let target = visiblePlanRepTarget else { return nil }
        if let exact = Double(target), exact.isFinite && exact > 0 {
            return "Plan target: \(target). Enter your reps, or use Log to accept this target."
        }
        return "Plan target: \(target). Enter the exact reps you completed."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if usesStackedFields {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        exerciseMarker
                        referenceCell
                        Spacer(minLength: 0)
                        logButton
                    }
                    HStack(alignment: .top, spacing: 8) { entryFields }
                }
            } else {
                if showsColumnHeadings { columnHeadings }
                HStack(alignment: warmUpLoadFraction == nil ? .center : .top, spacing: 7) {
                    exerciseMarker
                    referenceCell
                    entryFields
                    if showsRIRColumn {
                        Group {
                            if showsRepsInReserve {
                                effortCell
                            } else {
                                Color.clear.frame(height: 1).accessibilityHidden(true)
                            }
                        }
                        .frame(width: WorkoutParityStyle.repsInReserveWidth)
                    }
                    logButton
                }
            }
            if showsSetPlanTarget, let visiblePlanRepTarget {
                Text("Set \(code) target reps: \(visiblePlanRepTarget)")
                    .font(FWBFont.sized(11).weight(.semibold))
                    .foregroundStyle(WorkoutParityStyle.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showsRepsInReserve && (!showsRIRColumn || usesStackedFields) {
                HStack(spacing: 7) {
                    Spacer(minLength: 0)
                    Text(draft.effortScale == .rpe ? "Effort" : "RIR")
                        .font(WorkoutParityStyle.heading(11))
                        .foregroundStyle(WorkoutParityStyle.muted)
                        .accessibilityHidden(true)
                    effortCell.frame(width: WorkoutParityStyle.repsInReserveWidth)
                }
            }
            if let nextSetAdvice {
                if let suggestedWeight = nextSetAdvice.suggestedWeight {
                    Button {
                        onUseNextSetWeight(suggestedWeight)
                    } label: {
                        Text(nextSetAdvice.message)
                            .font(FWBFont.sized(11).weight(.semibold))
                            .foregroundStyle(WorkoutParityStyle.emphasis)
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
        .accessibilityAction(named: "Set options", onEdit)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workout.parity.row.\(draft.id)")
        .firstWorkoutTourAnchor(.set(draft.id))
    }

    @ViewBuilder
    private var entryFields: some View {
        if isTimedCardio {
            numericField("Distance (mi)", text: $draft.reps, field: .reps(draft.id), decimal: true, placeholder: "")
        } else {
            VStack(spacing: 2) {
                numericField(isAssisted ? "Assistance (lb)" : "Weight", text: $draft.weight, field: .weight(draft.id), decimal: true,
                    placeholder: isAssisted ? "" : weightPlaceholder)
                if let warmUpLoadFraction {
                    Text(warmUpLoadFraction, format: .percent.precision(.fractionLength(0)))
                        .font(FWBFont.sized(11).weight(.semibold))
                        .foregroundStyle(WorkoutParityStyle.emphasis)
                        .accessibilityLabel(Text("\(warmUpLoadFraction, format: .percent.precision(.fractionLength(0))) of working weight"))
                }
            }
        }
        if draft.setType == .timed {
            numericField("Seconds", text: $draft.duration, field: .duration(draft.id), decimal: false,
                placeholder: isTimedCardio || weightPlaceholder.isEmpty ? "" :
                    previous?.durationSeconds.map(WorkoutParityModel.numberStringForDisplay) ?? "0")
        } else {
            numericField("Reps", text: $draft.reps, field: .reps(draft.id), decimal: false,
                placeholder: repsPlaceholder, hint: planRepHint)
        }
    }

    private var logButton: some View {
        Button(action: draft.isCompleted ? onReopen : onLog) {
            Image(systemName: draft.isCompleted ? "checkmark.square.fill" : isQueued ? "hourglass" : "square")
                .font(FWBFont.sized(25))
                .foregroundStyle(draft.isCompleted ? Color.fwbSuccessText : isQueued ? WorkoutParityStyle.emphasis : WorkoutParityStyle.muted)
                .frame(width: WorkoutParityStyle.logColumnWidth, height: 44)
        }
        .buttonStyle(.plain)
        .disabled(isQueued)
        .accessibilityLabel(draft.isCompleted ? "Reopen \(draft.exerciseName) set \(code)" :
            isQueued ? "Queued \(draft.exerciseName) set \(code) to log" : "Log \(draft.exerciseName) set \(code)")
        .accessibilityIdentifier("workout.parity.complete.\(draft.id)")
        .firstWorkoutTourAnchor(.logSet(draft.id))
    }

    @ViewBuilder
    private var referenceCell: some View {
        if usesPersonalRecord, draft.setType != .timed, let workingRecord, workingRecord.reps != nil {
            Button { onShowPRLoads(workingRecord) } label: {
                referenceLabel.foregroundStyle(WorkoutParityStyle.emphasis)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(referenceAccessibilityLabel)
            .accessibilityHint("Shows estimated training weights for this exercise")
            .accessibilityIdentifier("workout.parity.prLoads.\(draft.id)")
        } else {
            referenceLabel
                .foregroundStyle(referenceText == "—" ? WorkoutParityStyle.muted : WorkoutParityStyle.ink)
                .accessibilityLabel(referenceAccessibilityLabel)
        }
    }

    private var referenceLabel: some View {
        Text(referenceText)
            .font(FWBFont.sized(11).weight(.semibold))
            .lineLimit(usesStackedFields ? nil : 1)
            .minimumScaleFactor(0.75)
            .frame(width: usesStackedFields ? nil : showsPersonalRecord ? WorkoutParityStyle.personalRecordWidth : 78)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }

    private var columnHeadings: some View {
        return HStack(spacing: 7) {
            Color.clear.frame(width: WorkoutParityStyle.setMarkerWidth, height: 28).accessibilityHidden(true)
            Text(usesPersonalRecord ? "PR" : "PREVIOUS")
                .frame(width: showsPersonalRecord ? WorkoutParityStyle.personalRecordWidth : 78, height: 28)
            Text(isTimedCardio ? "MI" : isAssisted ? "ASSIST (LB)" : "WEIGHT")
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 28)
            Text(draft.setType == .timed ? "SECONDS" : "REPS").frame(maxWidth: .infinity)
            if showsRIRColumn { Text("RIR").frame(width: WorkoutParityStyle.repsInReserveWidth) }
            Text("LOG").frame(width: WorkoutParityStyle.logColumnWidth)
        }
        .font(WorkoutParityStyle.heading(10))
        .foregroundStyle(WorkoutParityStyle.muted)
    }

    private var exerciseMarker: some View {
        Button(action: onEdit) {
            VStack(spacing: 0) {
                Text(markerText).font(WorkoutParityStyle.heading(13)).lineLimit(1).minimumScaleFactor(0.75)
                Image(systemName: "ellipsis")
                    .font(FWBFont.sized(8).weight(.bold))
            }
            .foregroundStyle(markerColor)
            .frame(width: WorkoutParityStyle.setMarkerWidth, height: 46)
            .background(WorkoutParityStyle.cream, in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).stroke(WorkoutParityStyle.line, lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(isAssisted ? "Assisted " : "")\(draft.setType.title) set \(code) options for \(draft.exerciseName)")
    }

    private var markerText: String {
        if isAssisted { return "A" + code }
        return switch draft.setType {
        case .drop: "D"
        case .failure: "F"
        case .timed: "T"
        case .working, .warmUp: code
        }
    }

    private var markerColor: Color {
        switch draft.setType {
        case .failure: .fwbRed
        case .timed: .fwbSetTimedText
        case .drop: .fwbSetDropText
        case .warmUp: .fwbSetWarmUpText
        case .working: WorkoutParityStyle.emphasis
        }
    }

    private var referenceText: String {
        if isTimedCardio {
            guard let seconds = previous?.durationSeconds else { return "—" }
            return "\(WorkoutParityModel.numberStringForDisplay(seconds)) sec"
        }
        if showsPersonalRecord {
            guard let workingRecord, let reps = workingRecord.reps else { return "—" }
            let weight = WorkoutParityModel.numberStringForDisplay(workingRecord.weightUsed)
            let repCount = WorkoutParityModel.numberStringForDisplay(reps)
            return "\(weight) lb × \(repCount)"
        }
        guard let previous else { return "—" }
        let weight = WorkoutParityModel.numberStringForDisplay(previous.weightUsed)
        let reps = previous.reps.map(WorkoutParityModel.numberStringForDisplay) ?? "—"
        return "\(weight) × \(reps)"
    }

    private var referenceAccessibilityLabel: String {
        let value = referenceText
        if usesPersonalRecord {
            guard value != "—" else { return "No personal record" }
            let unit = workingRecord?.reps == 1 ? "rep" : "reps"
            return "Personal record, \(value) \(unit)\(isAssisted ? ", machine assistance" : "")"
        }
        return value == "—" ? "No previous set" : "Previous set, \(value)"
    }

    @ViewBuilder
    private var effortCell: some View {
        if draft.effortScale == .rpe {
            Text("RPE \(draft.effort)")
                .font(WorkoutParityStyle.heading(11))
                .foregroundStyle(WorkoutParityStyle.muted)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityLabel("Recorded RPE, \(draft.effort), \(draft.exerciseName), set \(code)")
        } else {
            numericField("RIR", text: Binding(
                get: { draft.effort },
                set: { value in
                    var updated = draft
                    updated.setRepsInReserve(value)
                    draft = updated
                }
            ), field: .rir(draft.id), decimal: true, placeholder: "—",
            hint: draft.isCompleted
                ? "Reopen this set to edit reps in reserve."
                : "Optional. Enter 0 to 5 reps in reserve.")
            .disabled(!draft.canEditRepsInReserve || isQueued)
            .firstWorkoutTourAnchor(.repsInReserve(draft.id))
        }
    }

    @ViewBuilder
    private func numericField(_ label: String, text: Binding<String>, field: WorkoutParityField, decimal: Bool, placeholder: String = "0", hint: String? = nil) -> some View {
        let isWeight = field == .weight(draft.id)
        let isRecommendation = (isWeight || field == .reps(draft.id)) && WorkoutLogPlaceholder.isRecommendation(placeholder)
        let defaultPromptColor = isWeight ? WorkoutParityStyle.ink.opacity(0.25) : WorkoutParityStyle.muted
        let placeholderColor = isRecommendation ? WorkoutLogPlaceholder.recommendationColor : defaultPromptColor
        let input = TextField("", text: text, prompt: Text(placeholder).foregroundStyle(placeholderColor))
            .font(WorkoutParityStyle.heading(16))
            .keyboardType(decimal ? .decimalPad : .numberPad)
            .multilineTextAlignment(.center)
            .focused($focus, equals: field)
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(draft.isCompleted ? WorkoutParityStyle.complete.opacity(0.55) : WorkoutParityStyle.cream, in: RoundedRectangle(cornerRadius: 11))
            .overlay { RoundedRectangle(cornerRadius: 11).stroke(focus == field ? WorkoutParityStyle.ink : Color.fwbInputBorder, lineWidth: 1) }
            .accessibilityLabel("\(label), \(draft.exerciseName), \(code)")
            .accessibilityHint(hint ?? (draft.isCompleted ? "Edits keep this set logged and save automatically" :
                label == "Seconds" ? "Enter the duration completed." :
                isRecommendation && text.wrappedValue.isEmpty
                    ? "Suggested value: \(placeholder). Use Log to accept an exact suggestion, or enter your own value."
                    : "Enter the \(label.lowercased()) for this set."))
            .accessibilityIdentifier("workout.parity.\(label.lowercased()).\(draft.id)")

        if usesStackedFields, label != "RIR" {
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                    .font(FWBFont.caption.weight(.semibold))
                    .foregroundStyle(WorkoutParityStyle.muted)
                    .accessibilityHidden(true)
                input
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            input
        }
    }

}

private struct WorkoutParityControlStyle: ButtonStyle {
    var accented: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(accented ? WorkoutParityStyle.buttonInk : WorkoutParityStyle.ink)
            .background(accented ? Color.fwbAccentFill : WorkoutParityStyle.paper, in: RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .stroke(accented ? WorkoutParityStyle.buttonInk : WorkoutParityStyle.ink, lineWidth: 2)
            }
            .opacity(isEnabled ? configuration.isPressed ? 0.7 : 1 : 0.45)
    }
}
