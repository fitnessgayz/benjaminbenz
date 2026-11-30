import SwiftUI

enum FirstWorkoutTourTarget: Hashable {
    case addExercise, sidebarAddExercise, sidebarExercise(String)
    case exercise(String), options(String), guide(String), note(String), history(String), rest(String)
    case set(UUID), repsInReserve(UUID), logSet(UUID), finish

    var opensExercisePicker: Bool { self == .addExercise || self == .sidebarAddExercise }

    func exerciseID(in drafts: [WorkoutSetDraft]) -> String? {
        switch self {
        case .sidebarExercise(let id), .exercise(let id), .options(let id), .guide(let id),
             .note(let id), .history(let id), .rest(let id):
            return id
        case .set(let id), .repsInReserve(let id), .logSet(let id):
            guard let draft = drafts.first(where: { $0.id == id }) else { return nil }
            return draft.exerciseCode.isEmpty ? draft.exerciseName : draft.exerciseCode
        case .addExercise, .sidebarAddExercise, .finish:
            return nil
        }
    }
}

struct FirstWorkoutTourScrollTarget: Equatable {
    let target: FirstWorkoutTourTarget
    let usesDuo: Bool
}

struct FirstWorkoutTourStep {
    let target: FirstWorkoutTourTarget
    let title: String
    let message: String

    static func steps(exercises: [Exercise], drafts: [WorkoutSetDraft], usesDuo: Bool, showsRepsInReserve: Bool) -> [Self] {
        let namedExercises = exercises.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard let first = namedExercises.first else {
            return [.init(target: usesDuo ? .sidebarAddExercise : .addExercise, title: "Start with one exercise",
                          message: "Choose an exercise from the library to add it to this workout.")]
        }

        let rows = drafts.filter { WorkoutSequencePlanner.matches($0, first) }
            .sorted { $0.setNumber < $1.setNumber }
        var steps: [Self] = [
            .init(target: usesDuo ? .sidebarExercise(first.id) : .exercise(first.id), title: "Your first exercise",
                  message: usesDuo
                      ? "Choose an exercise from this list. Its sets and exercise details open beside it."
                      : "Your sets are right below the exercise. Tap its name anytime for more details."),
            .init(target: .options(first.id), title: "Replace an exercise",
                  message: "Tap the three dots and choose Replace exercise if you need to use different equipment or a different movement."),
            .init(target: .guide(first.id), title: "Check your form",
                  message: "Open Guide for a demonstration and tips before you lift."),
            .init(target: .note(first.id), title: "Leave yourself a note",
                  message: "Use Note to remember a setup, a cue, or how the exercise felt."),
            .init(target: .history(first.id), title: "Look up previous sets",
                  message: "History shows what you logged for this exercise once you have a workout to look back on.")
        ]

        if let warmUp = rows.first(where: \.isWarmUp) {
            steps.append(.init(target: .set(warmUp.id), title: "Log a warm-up",
                               message: "W marks a warm-up set. Enter the weight and reps you actually used, then tap its box to log it."))
        }
        if let working = rows.first(where: { !$0.isWarmUp }) {
            let message: String
            if working.setType == .timed {
                message = "Enter how long you worked and fill in any other fields shown in the row."
            } else if WorkoutAssistance.kind(first.name) != nil {
                message = "Enter the reps you completed and the amount of machine assistance."
            } else {
                message = "Enter the reps you completed and the weight you used. Enter 0 for bodyweight work."
            }
            steps.append(.init(target: .set(working.id), title: "Enter a working set", message: message))
            if showsRepsInReserve && working.canEditRepsInReserve {
                steps.append(.init(target: .repsInReserve(working.id), title: "How many reps were left?",
                                   message: "Use the optional RIR field to record how many more reps you could have done. Enter 0 if you couldn’t do another."))
            }
            steps.append(.init(target: .logSet(working.id), title: "Log the set",
                               message: "Tap the box to save this set and mark it complete."))
        }

        steps.append(.init(target: .rest(first.id), title: "Set your rest time",
                           message: "Choose a duration here to start a countdown after logging a set for this exercise."))
        if let next = namedExercises.dropFirst().first {
            steps.append(.init(target: usesDuo ? .sidebarExercise(next.id) : .exercise(next.id), title: "Move to the next exercise",
                               message: usesDuo
                                   ? "Choose the next exercise in the list and log its sets the same way."
                                   : "Scroll to the next exercise and log its sets the same way."))
        }
        steps.append(.init(target: .finish, title: "Finish your workout",
                           message: "When you’re done, tap Finish Workout to save the session to Logs."))
        return steps
    }
}

private struct FirstWorkoutTourTargetKey: EnvironmentKey {
    static let defaultValue: FirstWorkoutTourTarget? = nil
}

extension EnvironmentValues {
    var firstWorkoutTourTarget: FirstWorkoutTourTarget? {
        get { self[FirstWorkoutTourTargetKey.self] }
        set { self[FirstWorkoutTourTargetKey.self] = newValue }
    }
}

struct FirstWorkoutTourAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

extension View {
    func firstWorkoutTourAnchor(_ target: FirstWorkoutTourTarget) -> some View {
        modifier(FirstWorkoutTourAnchor(target: target))
    }
}

private struct FirstWorkoutTourAnchor: ViewModifier {
    @Environment(\.firstWorkoutTourTarget) private var activeTarget
    let target: FirstWorkoutTourTarget

    func body(content: Content) -> some View {
        content.background {
            if activeTarget == target {
                Color.clear.anchorPreference(key: FirstWorkoutTourAnchorKey.self, value: .bounds) { $0 }
            }
        }
        .id(target)
    }
}

struct FirstWorkoutTourOverlay: View {
    let step: FirstWorkoutTourStep
    let number: Int
    let total: Int
    let anchor: Anchor<CGRect>?
    let onBack: () -> Void
    let onNext: () -> Void
    let onSkip: () -> Void

    @AccessibilityFocusState private var titleFocused: Bool

    private var nextTitle: String {
        if step.target.opensExercisePicker { return "Choose exercise" }
        return number == total ? "Got it" : "Next"
    }

    var body: some View {
        GeometryReader { geometry in
            let viewport = CGRect(origin: .zero, size: geometry.size)
            let highlight = anchor.map {
                geometry[$0].insetBy(dx: -5, dy: -4).intersection(viewport.insetBy(dx: 6, dy: 4))
            }.flatMap { $0.isEmpty ? nil : $0 }

            ZStack(alignment: .topLeading) {
                Path { path in
                    path.addRect(viewport)
                    if let highlight { path.addRoundedRect(in: highlight, cornerSize: CGSize(width: 12, height: 12)) }
                }
                .fill(.black.opacity(0.68), style: FillStyle(eoFill: true))
                .accessibilityHidden(true)

                if let highlight {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.fwbAccentFill, lineWidth: 2)
                        .frame(width: highlight.width, height: highlight.height)
                        .position(x: highlight.midX, y: highlight.midY)
                        .accessibilityHidden(true)
                }

                FirstWorkoutTourCardLayout(highlight: highlight) {
                    ViewThatFits(in: .vertical) {
                        card.fixedSize(horizontal: false, vertical: true)
                        ScrollView { card }
                            .scrollBounceBehavior(.basedOnSize)
                            .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 22))
                    }
                }
            }
            .frame(width: viewport.width, height: viewport.height)
            .contentShape(Rectangle())
            .onTapGesture { }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workout.firstTour")
        .accessibilityAction(.escape, onSkip)
        .task(id: step.target) { titleFocused = true }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if !step.target.opensExercisePicker {
                    Text("\(number) of \(total)")
                        .font(FWBFont.footnote.weight(.semibold))
                        .foregroundStyle(Color.fwbLime)
                        .accessibilityLabel("Step \(number) of \(total)")
                }
                Spacer(minLength: 8)
                Button("Skip tour", action: onSkip)
                    .buttonStyle(.plain)
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbMuted)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("workout.firstTour.skip")
            }

            Text(step.title)
                .font(FWBFont.title3.bold())
                .foregroundStyle(Color.fwbWarmWhite)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($titleFocused)
                .accessibilityIdentifier("workout.firstTour.title")

            Text(step.message)
                .font(FWBFont.body)
                .foregroundStyle(Color.fwbMuted)

            if !step.target.opensExercisePicker {
                ProgressView(value: Double(number), total: Double(total))
                    .tint(Color.fwbActionTint)
                    .accessibilityHidden(true)
            }

            HStack(spacing: 10) {
                if number > 1 {
                    Button("Back", action: onBack)
                        .buttonStyle(FWBSecondaryButtonStyle())
                        .accessibilityIdentifier("workout.firstTour.back")
                }
                Button(nextTitle, action: onNext)
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .accessibilityIdentifier("workout.firstTour.next")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Color.fwbLine, lineWidth: 1).allowsHitTesting(false) }
    }
}

private struct FirstWorkoutTourCardLayout: Layout {
    let highlight: CGRect?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let card = subviews.first else { return }
        let inset: CGFloat = 14
        let gap: CGFloat = 12
        let width = max(1, min(356, bounds.width - inset * 2))
        let height = card.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        let available = max(1, bounds.height - inset * 2)
        if bounds.width >= 700, let highlight {
            let left = highlight.minX - gap - inset
            let right = bounds.width - highlight.maxX - gap - inset
            if max(left, right) >= width {
                let x = right >= width ? highlight.maxX + gap : highlight.minX - gap - width
                let fittedHeight = min(height, available)
                let y = max(inset, min(highlight.midY - fittedHeight / 2, bounds.height - inset - fittedHeight))
                card.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading,
                           proposal: ProposedViewSize(width: width, height: fittedHeight))
                return
            }
        }
        let above = (highlight?.minY ?? 0) - gap - inset
        let below = bounds.height - (highlight?.maxY ?? bounds.height) - gap - inset
        let fitsBesideHighlight = max(above, below) >= height

        let top: CGFloat
        if fitsBesideHighlight, let highlight {
            top = below >= height ? highlight.maxY + gap : highlight.minY - gap - height
        } else {
            top = (bounds.height - min(height, available)) / 2
        }

        card.place(at: CGPoint(x: bounds.midX, y: bounds.minY + top), anchor: .top,
                   proposal: ProposedViewSize(width: width, height: min(height, available)))
    }
}
