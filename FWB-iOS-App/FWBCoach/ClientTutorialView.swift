import AVKit
import SwiftUI

struct ClientTutorialView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.clientMotionDisabled) private var clientMotionDisabled
    @State private var selectedPage = 0

    let onFinish: () -> Void

    private let pages = ClientTutorialPage.all

    init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
    }

    var body: some View {
        ZStack {
            Color.fwbBackground.ignoresSafeArea()

            VStack(spacing: 0) {
                header

                TabView(selection: $selectedPage) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, page in
                        ClientTutorialPageView(page: page)
                            .tag(index)
                            .padding(.horizontal, FWBLayout.pagePadding)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                controls
                    .padding(.horizontal, FWBLayout.pagePadding)
                    .padding(.bottom, 6)
            }
        }
        .font(FWBFont.body)
        .tint(.fwbLime)
        .navigationTitle("App Tour")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .accessibilityIdentifier("client.tutorial")
    }

    private var header: some View {
        HStack {
            Text("TOUR WITH ATARI")
                .font(FWBFont.footnote.bold())
                .tracking(1.1)
                .foregroundStyle(Color.fwbLime)

            Spacer()

            Button("Skip") { finish() }
                .font(FWBFont.subheadline.weight(.semibold))
                .foregroundStyle(Color.fwbMuted)
                .accessibilityIdentifier("client.tutorial.skip")
        }
        .padding(.horizontal, FWBLayout.pagePadding)
        .padding(.top, 6)
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(pages.indices, id: \.self) { index in
                    Capsule()
                        .fill(index == selectedPage ? Color.fwbAccentFill : Color.fwbLine)
                        .frame(width: index == selectedPage ? 20 : 6, height: 6)
                        .animation(reduceMotion || clientMotionDisabled ? nil : .easeInOut(duration: 0.2), value: selectedPage)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Page \(selectedPage + 1) of \(pages.count)")

            HStack(spacing: 10) {
                Spacer(minLength: 0)

                if selectedPage > 0 {
                    Button("Back") { move(to: selectedPage - 1) }
                        .buttonStyle(TutorialNavigationButtonStyle(primary: false))
                        .frame(maxWidth: 120)
                        .accessibilityIdentifier("client.tutorial.back")
                }

                Button(selectedPage == pages.count - 1 ? "Start Using the App" : "Next") {
                    if selectedPage == pages.count - 1 {
                        finish()
                    } else {
                        move(to: selectedPage + 1)
                    }
                }
                .buttonStyle(TutorialNavigationButtonStyle(primary: true))
                .frame(maxWidth: selectedPage == pages.count - 1 ? 190 : 120)
                .accessibilityIdentifier("client.tutorial.next")

                Spacer(minLength: 0)
            }

            Text("Replay anytime from Settings → How to use the app")
                .foregroundStyle(Color.fwbMuted)
                .font(FWBFont.caption2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func move(to page: Int) {
        selectedPage = page
    }

    private func finish() {
        onFinish()
        dismiss()
    }
}

private struct TutorialNavigationButtonStyle: ButtonStyle {
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(FWBFont.subheadline.weight(.bold))
            .foregroundStyle(primary ? Color.black : Color.fwbLime)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                primary ? Color.fwbAccentFill : Color.fwbCard,
                in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: FWBLayout.controlRadius, style: .continuous)
                    .stroke(primary ? Color.fwbAccentFill : Color.fwbLime, lineWidth: 1)
            }
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

private struct ClientTutorialPageView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedDestination: ClientTutorialDestination?
    @State private var selectedDemo: ClientTutorialDemo?
    let page: ClientTutorialPage

    var body: some View {
        ViewThatFits(in: .vertical) {
            pageContent(compact: false)
            pageContent(compact: true)
            pageContent(compact: true, inlineDemo: false)
            ScrollView {
                pageContent(compact: true, inlineDemo: false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $selectedDemo) { demo in
            NavigationStack {
                VStack {
                    ClientTutorialDemoView(demo: demo)
                    Spacer()
                }
                .padding(FWBLayout.pagePadding)
                .background(Color.fwbBackground.ignoresSafeArea())
                .navigationTitle("Example")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { selectedDemo = nil }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $selectedDestination) { destination in
            NavigationStack {
                VStack(alignment: .leading, spacing: 12) {
                    Label(destination.title, systemImage: destination.icon)
                        .font(FWBFont.title3.weight(.bold))
                        .foregroundStyle(Color.fwbLime)
                    Text(destination.detail)
                        .font(FWBFont.body)
                        .foregroundStyle(Color.fwbWarmWhite)
                    Spacer()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
                .background(Color.fwbBackground.ignoresSafeArea())
                .navigationTitle("Tour tip")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { selectedDestination = nil }
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }

    private func pageContent(compact: Bool, inlineDemo: Bool = true) -> some View {
        VStack(spacing: compact ? 10 : 18) {
            if let demo = page.demo {
                if inlineDemo {
                    ClientTutorialDemoView(demo: demo)
                } else {
                    Button {
                        selectedDemo = demo
                    } label: {
                        Label("View example", systemImage: "play.rectangle")
                            .font(FWBFont.footnote.weight(.bold))
                            .foregroundStyle(Color.fwbLime)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(spacing: compact ? 6 : 9) {
                Text(page.title)
                    .font((compact ? FWBFont.title2 : FWBFont.title).weight(.black))
                    .foregroundStyle(Color.fwbHeading)
                    .multilineTextAlignment(.center)

                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) {
                        AtariMascotView(pose: page.atariPose, width: 56, height: 60)
                        atariMessage(compact: compact)
                    }
                } else {
                    HStack(alignment: .top, spacing: compact ? 8 : 12) {
                        AtariMascotView(
                            pose: page.atariPose,
                            width: compact ? 56 : 72,
                            height: compact ? 60 : 76
                        )
                        atariMessage(compact: compact)
                    }
                }
            }

            if !page.destinations.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(page.destinations.enumerated()), id: \.offset) { index, destination in
                        if compact {
                            Button {
                                selectedDestination = destination
                            } label: {
                                TutorialDestinationRow(destination: destination, compact: true)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(destination.title). \(destination.detail)")
                            .accessibilityHint("Opens the full tip")
                        } else {
                            TutorialDestinationRow(destination: destination, compact: false)
                        }
                        if index < page.destinations.count - 1 {
                            Divider().overlay(Color.fwbLine)
                        }
                    }
                }
                .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: FWBLayout.cardRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: FWBLayout.cardRadius, style: .continuous)
                        .stroke(Color.fwbLine, lineWidth: 1)
                }
            }
        }
        .padding(.vertical, compact ? 2 : 8)
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
    }

    private func atariMessage(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("ATARI SAYS")
                .font((compact ? FWBFont.caption2 : FWBFont.caption).weight(.heavy))
                .tracking(0.7)
                .foregroundStyle(Color.fwbHeading)

            Text(page.message)
                .font(compact ? FWBFont.footnote : FWBFont.subheadline)
                .foregroundStyle(Color.fwbWarmWhite)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(compact ? 10 : 14)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.fwbLine, lineWidth: 1)
        }
    }
}

private struct TutorialDestinationRow: View {
    let destination: ClientTutorialDestination
    let compact: Bool

    var body: some View {
        HStack(alignment: .top, spacing: compact ? 9 : 14) {
            Image(systemName: destination.icon)
                .font((compact ? FWBFont.subheadline : FWBFont.headline).weight(.semibold))
                .foregroundStyle(Color.fwbLime)
                .frame(width: compact ? 22 : 28, height: compact ? 22 : 28)

            VStack(alignment: .leading, spacing: compact ? 1 : 3) {
                Text(destination.title)
                    .font((compact ? FWBFont.footnote : FWBFont.subheadline).weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                Text(destination.detail)
                    .font(compact ? FWBFont.caption2 : FWBFont.caption)
                    .foregroundStyle(Color.fwbWarmWhite.opacity(0.82))
                    .lineLimit(compact ? 1 : nil)
                    .fixedSize(horizontal: false, vertical: !compact)
            }

            Spacer(minLength: 0)

            if compact {
                Image(systemName: "chevron.right")
                    .font(FWBFont.caption2.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
            }
        }
        .padding(.horizontal, compact ? 10 : 16)
        .padding(.vertical, compact ? 7 : 16)
    }
}

private struct ClientTutorialPage {
    let icon: String
    let title: String
    let message: String
    var atariPose: AtariMascotPose = .greeting
    var demo: ClientTutorialDemo? = nil
    var destinations: [ClientTutorialDestination] = []

    static let all: [Self] = [
        Self(
            icon: "hand.tap.fill",
            title: "Welcome to \(FWBBrand.productName)",
            message: "Hi, I’m Atari! The bottom bar has Home, Workout, Social, and Profile. Open Profile for workout logs, progress, and Settings.",
            atariPose: .sitting,
            destinations: [
                .init(icon: "hand.tap", title: "Customize your navigation", detail: "Open Profile → Settings → Customize bottom tabs to reorder, hide, or reset your tabs."),
                .init(icon: "list.bullet", title: "Open your exercise list", detail: "During a workout, tap the selected Workout icon again to open your exercise list.")
            ]
        ),
        Self(
            icon: "dumbbell.fill",
            title: "Open Workout",
            message: "Open Workout in the bottom navigation. Choose a routine, open Personal Training, or create a workout with GRUNTR Trainer.",
            atariPose: .smallDumbbell,
            demo: .workoutsTab,
            destinations: [
                .init(icon: "arrow.uturn.backward", title: "Resume your workout", detail: "Tap Resume Workout in Routines to continue your current session."),
                .init(icon: "doc.on.doc", title: "Copy a previous workout", detail: "Open Previous Workout in Routines, choose a completed session, and tap Copy Workout.")
            ]
        ),
        Self(
            icon: "figure.strengthtraining.traditional",
            title: "Choose how to train",
            message: "Open Routines to start your own workout or repeat a past session. GRUNTR Trainer can build a weekly plan or a workout for today.",
            atariPose: .encouraging,
            demo: .workoutChoices
        ),
        Self(
            icon: "calendar.badge.plus",
            title: "Plan workouts on the calendar",
            message: "Open Workout calendar from Profile or Personal Training. Pick a date, add a coach workout or a saved program, and tap the planned session when you’re ready to train.",
            destinations: [
                .init(icon: "calendar", title: "Pick a day", detail: "Dates with planned or completed workouts are marked in the calendar."),
                .init(icon: "ellipsis.circle", title: "Change a plan", detail: "Use the planned workout's menu to move it to another day or remove it from the calendar.")
            ]
        ),
        Self(
            icon: "mappin.and.ellipse",
            title: "Choose gym location",
            message: "Tap Gym at the top of the logger and choose your location. Use the same gym name each time to keep its workout history together. The gear beside the workout format opens Workout Settings.",
            demo: .gymLocation
        ),
        Self(
            icon: "plus.square.fill",
            title: "Set up your custom workout",
            message: "In Routines, tap Start Workout. Choose Straight Sets, Superset, or Circuit from the format control, then tap Add Your First Exercise. Tap Add Exercise to keep building your workout.",
            atariPose: .encouraging,
            demo: .addExercise
        ),
        Self(
            icon: "rectangle.3.group.fill",
            title: "Choose the right format",
            message: "I’ll follow the format you choose. It changes the order you perform and log exercises, so pick the structure that matches your plan.",
            demo: .workoutFormats
        ),
        Self(
            icon: "number.square.fill",
            title: "Follow the workout card",
            message: "Use the Previous column to see your personal best for that exercise. Enter your weight and reps, or duration for timed sets. Supersets and circuits group related exercise cards.",
            atariPose: .encouraging,
            demo: .logWeightAndReps
        ),
        Self(
            icon: "slider.horizontal.3",
            title: "Use the card controls",
            message: "Tap the exercise name for its summary, history, and instructions. The three-dot menu lets you reorder, replace, minimize, or remove exercises. Use Rest and Note to set a timer or add a note.",
            demo: .cardControls
        ),
        Self(
            icon: "checkmark.square.fill",
            title: "Log each set",
            message: "You’ve got this! Enter the weight and reps, then tap the empty box under LOG. The box fills when that set saves. In a superset or circuit, log each exercise's set to complete the round.",
            atariPose: .encouraging,
            demo: .completeSet
        ),
        Self(
            icon: "arrow.triangle.2.circlepath",
            title: "Continue to the next set",
            message: "After you log a set, its weight and reps fill the next empty set for that exercise. You can edit those values before logging. Tap the exercise name and choose History to compare past sets.",
            atariPose: .encouraging,
            demo: .nextRound
        ),
        Self(
            icon: "flag.checkered",
            title: "Finish the entire workout",
            message: "Tap Finish to save the completed workout to Logs. Tap Finish Later to keep a draft you can resume from Routines.",
            atariPose: .celebrating,
            demo: .finishWorkout
        ),
        Self(
            icon: "figure.run",
            title: "Add cardio and mobility",
            message: "Open Add Exercise in your workout to include cardio, stretching, or mobility in the same session.",
            atariPose: .bellyUp,
            demo: .cardio,
            destinations: [
                .init(icon: "figure.run", title: "Add cardio", detail: "Choose an activity, then log its duration and any distance."),
                .init(icon: "figure.flexibility", title: "Mobility exercises", detail: "Find stretching, joint mobility, or foam rolling in the exercise library.")
            ]
        ),
        Self(
            icon: "calendar.badge.plus",
            title: "Generate a weekly plan",
            message: "Open GRUNTR Trainer in Workout and tap Start with GRUNTR Trainer, then Generate Workout Plan. Choose your preferences and review the schedule. Your plan appears under Saved FWB Workout after you save it.",
            demo: .generatePlan
        ),
        Self(
            icon: "sparkles",
            title: "Generate today’s workout",
            message: "Open GRUNTR Trainer in Workout and tap Start with GRUNTR Trainer, then Generate Today’s Workout. Choose your focus, equipment, time, and intensity, then review the workout before starting.",
            demo: .generateWorkout
        ),
        Self(
            icon: "list.bullet.clipboard",
            title: "Review your workout logs",
            message: "Open Workout logs in Profile to review your training. Open an exercise to compare saved weights and reps by gym, or pick a calendar date to review a session and correct a saved set.",
            destinations: [
                .init(icon: "calendar", title: "Find a saved workout", detail: "Tap a filled calendar date or search your training logs by exercise."),
                .init(icon: "pencil", title: "Correct a result", detail: "Open a workout and tap Edit set next to an editable entry to fix its weight or reps."),
                .init(icon: "square.and.arrow.up", title: "Import workout history", detail: "Choose a Hevy, Fitbod, or compatible CSV file. Review the workout count and weight unit before importing."),
                .init(icon: "doc.on.doc", title: "Repeat a session", detail: "Open a saved workout and use Copy Workout to start from that plan."),
                .init(icon: "heart.fill", title: "Apple Health workouts", detail: "Connected Apple Health workouts can also appear in Logs when you allow imports.")
            ]
        ),
        Self(
            icon: "chart.line.uptrend.xyaxis",
            title: "See your progress",
            message: "Profile shows your training snapshot and badges. Open Progress for strength trends, workout volume, personal bests, measurements, and progress photos.",
            atariPose: .celebrating,
            destinations: [
                .init(icon: "chart.line.uptrend.xyaxis", title: "Progress", detail: "Compare strength results and training volume over time."),
                .init(icon: "ruler.fill", title: "Stats & measurements", detail: "Record measurements and progress photos, then compare changes.")
            ]
        ),
        Self(
            icon: "person.2.fill",
            title: "Explore Social",
            message: "Open Social for the Feed, Leaderboard, and Challenges. Pick a daily challenge or invite someone in your Squad to a private challenge.",
            atariPose: .celebrating,
            demo: .community,
            destinations: [
                .init(icon: "person.badge.plus", title: "Squad", detail: "Tap a member in the Feed to open their profile and send a Squad request."),
                .init(icon: "hand.raised.fill", title: "Sharing choices", detail: "Open Sharing Choices in the Feed to choose what you share.")
            ]
        ),
        Self(
            icon: "house.fill",
            title: "Everything else",
            message: "Home is your daily snapshot. Open Settings from Profile to find Food, PAR-Q, Sessions, Stats, Apple Health, Apple Watch, and notifications.",
            destinations: [
                .init(icon: "house.fill", title: "Home", detail: "See today’s priorities, readiness prompts, check-ins, and coaching updates."),
                .init(icon: "fork.knife", title: "Food", detail: "View the daily calorie and macro targets set for your plan."),
                .init(icon: "checklist", title: "PAR-Q & Sessions", detail: "Keep your health questionnaire current and review coaching appointments.")
            ]
        ),
        Self(
            icon: "gearshape.fill",
            title: "You’re ready",
            message: "You’re ready! Open Settings from Profile to personalize the app, get help, or take this tour again.",
            atariPose: .celebrating,
            destinations: [
                .init(icon: "gearshape.fill", title: "Settings", detail: "Manage workout settings, Apple Health, notifications, privacy, support, and your account."),
                .init(icon: "questionmark.circle.fill", title: "Replay this tour", detail: "Open Settings and tap “How to use the app” at any time.")
            ]
        )
    ]
}

private enum ClientTutorialDemo: Hashable, Identifiable {
    case workoutsTab
    case workoutChoices
    case gymLocation
    case addExercise
    case workoutFormats
    case logWeightAndReps
    case cardControls
    case completeSet
    case nextRound
    case finishWorkout
    case cardio
    case generatePlan
    case generateWorkout
    case community

    var id: Self { self }
}

private struct ClientTutorialDemoView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.clientMotionDisabled) private var clientMotionDisabled
    let demo: ClientTutorialDemo
    @State private var handOffset: CGFloat = 0

    var body: some View {
        ZStack(alignment: handAlignment) {
            demoContent
                .padding(demo == .community ? 8 : 12)
                .frame(maxWidth: .infinity, minHeight: demoHeight)
                .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: FWBLayout.cardRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: FWBLayout.cardRadius, style: .continuous)
                        .stroke(Color.fwbLine, lineWidth: 1)
                }

            Image(systemName: "hand.point.up.left.fill")
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(Color.fwbWorkoutAccent)
                .shadow(color: .black.opacity(0.28), radius: 3, y: 2)
                .offset(handOffset(for: demo))
                .offset(y: handOffset)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: 620)
        .onAppear {
            guard !reduceMotion, !clientMotionDisabled else { return }
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
                handOffset = -7
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    @ViewBuilder
    private var demoContent: some View {
        switch demo {
        case .workoutsTab:
            VStack(spacing: 16) {
                demoHeading("BOTTOM NAVIGATION")
                HStack(spacing: 2) {
                    ForEach(ClientRootTab.dockTabs) { tab in
                        demoNavItem(tab, selected: tab == .workouts)
                    }
                }
                Text("During a workout, tap the selected Workout icon to open your exercise list.")
                    .font(FWBFont.caption2)
                    .foregroundStyle(Color.fwbMuted)
            }

        case .workoutChoices:
            VStack(alignment: .leading, spacing: 8) {
                demoHeading("WORKOUTS")
                demoAction("Routines", icon: "list.bullet.rectangle", highlighted: false)
                demoAction("Personal Training", icon: "person.fill", highlighted: false)
                demoAction("GRUNTR Trainer", icon: "sparkles", highlighted: true)
            }

        case .gymLocation:
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    demoField("Gym", value: "Downtown Gym", highlighted: true)
                    demoField("Format", value: "Straight Sets", highlighted: false)
                    Image(systemName: "gearshape")
                        .foregroundStyle(Color.fwbLime)
                        .frame(width: 42, height: 42)
                        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 10))
                }
                Label("Choose gym location", systemImage: "dumbbell")
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                Text("Enter today's gym, Home, or Outdoors.")
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbWarmWhite)
                Text("Downtown Gym")
                    .font(FWBFont.body)
                    .foregroundStyle(Color.fwbWarmWhite)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 12)
                    .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).stroke(Color.fwbLime, lineWidth: 2) }
                Text("Saved with this workout's exercises and results")
                    .font(FWBFont.caption2)
                    .foregroundStyle(Color.fwbMuted)
            }

        case .addExercise:
            VStack(alignment: .leading, spacing: 8) {
                demoHeading("CHOOSE A FORMAT")
                HStack(spacing: 5) {
                    formatButton("Straight sets", selected: false)
                    formatButton("Superset", selected: true)
                    formatButton("Circuit", selected: false)
                }
                demoAction("Add Your First Exercise", icon: "plus.circle.fill", highlighted: true)
                demoHeading("EXERCISE LIBRARY")
                HStack(spacing: 8) {
                    Image(systemName: "figure.strengthtraining.traditional")
                        .foregroundStyle(Color.fwbLime)
                    Text("Barbell Bench Press")
                        .font(FWBFont.caption.weight(.bold))
                    Spacer()
                    Image(systemName: "plus").foregroundStyle(Color.fwbLime)
                }
                .padding(9)
                .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 9))
            }

        case .workoutFormats:
            VStack(alignment: .leading, spacing: 7) {
                demoHeading("HOW EXERCISES FLOW")
                formatExplanation(
                    title: "Straight sets",
                    detail: "Finish every set of A before moving to B.",
                    sequence: ["A", "A", "A", "B"]
                )
                formatExplanation(
                    title: "Superset",
                    detail: "Alternate two exercises in each round.",
                    sequence: ["A1", "A2", "↻"]
                )
                formatExplanation(
                    title: "Circuit",
                    detail: "Move through 3+ exercises, then repeat.",
                    sequence: ["A1", "A2", "A3", "↻"]
                )
            }

        case .logWeightAndReps:
            VStack(alignment: .leading, spacing: 7) {
                supersetHeader(completed: "0 / 6 COMPLETE")
                demoLogCard("A1", "BENCH PRESS", previous: "135×10", weight: "135", reps: "10", logged: false)
                demoLogCard("A2", "DUMBBELL ROW", previous: "45×10", weight: "45", reps: "10", logged: false)
            }

        case .cardControls:
            VStack(alignment: .leading, spacing: 9) {
                demoLogCard("1", "BENCH PRESS", previous: "135×10", weight: "135", reps: "10", logged: false)
                demoHeading("EXERCISE MENU  •••")
                HStack {
                    Text("Reorder exercises")
                    Spacer()
                    Text("Replace exercise")
                }
                .font(FWBFont.caption2.weight(.semibold))
                .foregroundStyle(Color.fwbWarmWhite)
                Text("Minimize exercise")
                    .font(FWBFont.caption2.weight(.semibold))
                HStack {
                    Label("Rest", systemImage: "timer")
                    Spacer()
                    Label("Note", systemImage: "note.text")
                }
                .font(FWBFont.caption.weight(.bold))
                .foregroundStyle(Color.fwbLime)
            }

        case .completeSet:
            VStack(alignment: .leading, spacing: 8) {
                demoHeading("TAP THE EMPTY BOX UNDER LOG")
                demoLogCard("A1", "BENCH PRESS", previous: "135×10", weight: "155", reps: "6", logged: true)
                demoLogCard("A2", "DUMBBELL ROW", previous: "45×10", weight: "45", reps: "10", logged: false)
                Text("Log both A1 and A2 to complete the superset round.")
                    .font(FWBFont.caption2)
                    .foregroundStyle(Color.fwbMuted)
            }

        case .nextRound:
            VStack(alignment: .leading, spacing: 8) {
                demoHeading("NEXT SET FILLS AFTER LOGGING")
                demoLogCard("1", "BENCH PRESS", previous: "135×10", weight: "155", reps: "6", logged: true)
                HStack {
                    Image(systemName: "arrow.down")
                    Text("Weight and reps carry into the next empty set")
                }
                .font(FWBFont.caption2.weight(.semibold))
                .foregroundStyle(Color.fwbLime)
                demoLogCard("2", "BENCH PRESS", previous: "135×10", weight: "155", reps: "6", logged: false)
            }

        case .finishWorkout:
            VStack(alignment: .leading, spacing: 8) {
                Label("Finish Later", systemImage: "tray.and.arrow.down")
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .overlay { RoundedRectangle(cornerRadius: 10).stroke(Color.fwbLime, lineWidth: 1) }
                HStack(spacing: 8) {
                    Text("Discard Workout")
                        .font(FWBFont.caption.weight(.bold))
                        .foregroundStyle(Color.fwbRed)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
                    Label("Finish", systemImage: "checkmark")
                        .font(FWBFont.subheadline.weight(.black))
                        .foregroundStyle(Color.black)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
                }
            }

        case .cardio:
            VStack(alignment: .leading, spacing: 8) {
                demoHeading("ADD EXERCISE")
                demoAction("Add cardio", icon: "figure.run", highlighted: true)
                demoAction("Cat-Cow", icon: "figure.flexibility", highlighted: false)
            }

        case .generatePlan:
            VStack(alignment: .leading, spacing: 8) {
                demoHeading("FWB TRAINER → GENERATE WORKOUT PLAN")
                HStack(spacing: 7) {
                    demoField("Days a week", value: "3 days", highlighted: true)
                    demoField("Goal", value: "Build strength", highlighted: false)
                }
                HStack(spacing: 7) {
                    demoField("Focus", value: "Full body", highlighted: false)
                    demoField("Equipment", value: "Full gym", highlighted: false)
                }
                Text("REVIEW & SAVE WORKOUT PLAN")
                    .font(FWBFont.subheadline.weight(.black))
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: 10))
            }

        case .generateWorkout:
            VStack(alignment: .leading, spacing: 8) {
                demoHeading("FWB TRAINER")
                demoAction("Generate Workout Plan", icon: "calendar.badge.plus", highlighted: false)
                demoAction("Generate Today’s Workout", icon: "sparkles", highlighted: true)
            }

        case .community:
            VStack(alignment: .leading, spacing: 6) {
                demoHeading("SOCIAL")
                HStack(spacing: 5) {
                    communityTab("Feed", selected: false)
                    communityTab("Leaderboard", selected: false)
                    communityTab("Challenges", selected: true)
                }
                Text("Today's challenge")
                    .font(FWBFont.subheadline.weight(.bold))
                HStack(spacing: 7) {
                    formatButton("Easy day", selected: false)
                    formatButton("Workout day", selected: true)
                }
                Text("Private challenges · seven-day goals with friends")
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
            }
        }
    }

    private var handAlignment: Alignment {
        switch demo {
        case .workoutsTab: return .bottomLeading
        case .workoutChoices: return .trailing
        case .gymLocation: return .trailing
        case .addExercise: return .topTrailing
        case .workoutFormats: return .trailing
        case .logWeightAndReps: return .trailing
        case .cardControls: return .bottomTrailing
        case .completeSet: return .bottomTrailing
        case .nextRound: return .topTrailing
        case .finishWorkout: return .bottomTrailing
        case .cardio: return .bottomTrailing
        case .generatePlan: return .bottomTrailing
        case .generateWorkout: return .trailing
        case .community: return .bottomTrailing
        }
    }

    private func handOffset(for demo: ClientTutorialDemo) -> CGSize {
        switch demo {
        case .workoutsTab: return CGSize(width: 116, height: -34)
        case .workoutChoices: return CGSize(width: -8, height: -2)
        case .gymLocation: return CGSize(width: -10, height: 0)
        case .addExercise: return CGSize(width: -6, height: 38)
        case .workoutFormats: return CGSize(width: -8, height: 2)
        case .logWeightAndReps: return CGSize(width: -18, height: 4)
        case .cardControls: return CGSize(width: -18, height: -10)
        case .completeSet: return CGSize(width: -12, height: -10)
        case .nextRound: return CGSize(width: -50, height: 22)
        case .finishWorkout: return CGSize(width: -10, height: -14)
        case .cardio: return CGSize(width: -14, height: -13)
        case .generatePlan: return CGSize(width: -12, height: -13)
        case .generateWorkout: return CGSize(width: -8, height: 10)
        case .community: return CGSize(width: -12, height: -10)
        }
    }

    private var accessibilityLabel: String {
        switch demo {
        case .workoutsTab: "Workout highlighted in the bottom navigation"
        case .workoutChoices: "GRUNTR Trainer highlighted in the Workout tabs"
        case .gymLocation: "Gym, workout format, and Settings controls"
        case .addExercise: "First exercise card opens the exercise library"
        case .workoutFormats: "Straight sets, superset, and circuit formats compared"
        case .logWeightAndReps: "Compact superset exercise cards with Previous, Weight, Reps, and Log columns"
        case .cardControls: "Exercise options menu, Rest, and Note controls"
        case .completeSet: "Completed and empty LOG checkboxes on two superset exercise cards"
        case .nextRound: "The logged set's weight and reps fill the next empty set"
        case .finishWorkout: "Finish Later, Discard Workout, and Finish controls"
        case .cardio: "Add cardio and a mobility exercise in the exercise picker"
        case .generatePlan: "Weekly plan preferences and save button shown"
        case .generateWorkout: "Generate Today's Workout highlighted in GRUNTR Trainer"
        case .community: "Social Feed, Leaderboard, and Challenges tabs"
        }
    }

    private var demoHeight: CGFloat {
        switch demo {
        case .addExercise, .workoutFormats, .completeSet, .nextRound, .finishWorkout, .generatePlan:
            return 232
        case .logWeightAndReps, .cardControls:
            return 280
        case .community:
            return 228
        case .workoutChoices:
            return 246
        default:
            return 178
        }
    }

    private func demoHeading(_ text: String) -> some View {
        Text(text)
            .font(FWBFont.caption.weight(.black))
            .tracking(0.8)
            .foregroundStyle(Color.fwbLime)
    }

    private func demoNavItem(_ tab: ClientRootTab, selected: Bool) -> some View {
        VStack(spacing: 4) {
            Image(tab.iconAsset)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 20, height: 20)
                .foregroundStyle(selected ? Color.black : Color.fwbMuted)
                .frame(width: 38, height: 38)
                .background(selected ? Color.fwbAccentFill : Color.fwbSurface, in: Circle())
            Text(tab.title)
                .font(FWBFont.caption2.weight(.bold))
                .foregroundStyle(selected ? Color.fwbLime : Color.fwbMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    private func demoAction(_ title: String, icon: String, highlighted: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Color.fwbLime).frame(width: 22)
            Text(title).font(FWBFont.subheadline.weight(.bold))
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(FWBFont.caption.bold()).foregroundStyle(Color.fwbMuted)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 42)
        .background(highlighted ? Color.fwbAccentFill.opacity(0.16) : Color.fwbSurface, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(highlighted ? Color.fwbAccentFill : Color.fwbLine, lineWidth: highlighted ? 2 : 1) }
    }

    private func demoField(_ label: String, value: String, highlighted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(FWBFont.caption2.bold()).foregroundStyle(Color.fwbMuted)
            Text(value).font(FWBFont.subheadline.weight(.bold)).foregroundStyle(Color.fwbWarmWhite)
        }
        .padding(.horizontal, 11)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(highlighted ? Color.fwbAccentFill : Color.fwbLine, lineWidth: highlighted ? 2 : 1) }
    }

    private func demoMetric(_ label: String, _ value: String, highlighted: Bool) -> some View {
        VStack(spacing: 4) {
            Text(label).font(FWBFont.caption2.bold()).foregroundStyle(Color.fwbMuted)
            Text(value).font(FWBFont.caption.weight(.bold)).foregroundStyle(Color.fwbWarmWhite)
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 9))
        }
        .frame(maxWidth: .infinity)
        .padding(3)
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(highlighted ? Color.fwbAccentFill : Color.clear, lineWidth: 2) }
    }

    private func formatButton(_ label: String, selected: Bool) -> some View {
        Text(label)
            .font(FWBFont.caption2.weight(.bold))
            .foregroundStyle(selected ? Color.black : Color.fwbWarmWhite)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(selected ? Color.fwbAccentFill : Color.fwbCard, in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).stroke(Color.fwbWarmWhite, lineWidth: 1.5) }
    }

    private func communityTab(_ label: String, selected: Bool) -> some View {
        Text(label)
            .font(FWBFont.caption2.weight(.bold))
            .foregroundStyle(selected ? Color.black : Color.fwbMuted)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(selected ? Color.fwbAccentFill : Color.fwbSurface, in: RoundedRectangle(cornerRadius: 9))
    }

    private func supersetHeader(completed: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Superset").font(FWBFont.title3.weight(.black))
            Spacer()
            Text(completed).font(FWBFont.caption2.bold()).foregroundStyle(Color.fwbLime)
        }
    }

    private func demoLogCard(
        _ code: String, _ name: String, previous: String,
        weight: String, reps: String, logged: Bool
    ) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .foregroundStyle(Color.fwbLime)
                    .frame(width: 24, height: 24)
                    .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 5))
                Text(code)
                    .foregroundStyle(Color.fwbLime)
                    .padding(.horizontal, 4)
                    .overlay { RoundedRectangle(cornerRadius: 4).stroke(Color.fwbLime) }
                Text(name).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Image(systemName: "ellipsis").foregroundStyle(Color.fwbMuted)
            }
            .font(FWBFont.caption.weight(.bold))

            HStack(spacing: 4) {
                Text("SET").frame(width: 26)
                Text("PREVIOUS").frame(width: 65)
                Text("WEIGHT").frame(maxWidth: .infinity)
                Text("REPS").frame(maxWidth: .infinity)
                Text("LOG").frame(width: 26)
            }
            .font(FWBFont.sized(8).weight(.bold))
            .foregroundStyle(Color.fwbMuted)

            HStack(spacing: 4) {
                Text(code).frame(width: 26)
                Text(previous).frame(width: 65)
                    .foregroundStyle(Color.fwbMuted)
                Text(weight).frame(maxWidth: .infinity, minHeight: 26)
                    .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 5))
                Text(reps).frame(maxWidth: .infinity, minHeight: 26)
                    .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 5))
                Image(systemName: logged ? "checkmark.square.fill" : "square")
                    .foregroundStyle(logged ? Color.fwbLime : Color.fwbMuted)
                    .frame(width: 26)
            }
            .font(FWBFont.caption2.weight(.bold))
        }
        .padding(8)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).stroke(Color.fwbLine, lineWidth: 1) }
    }

    private func formatExplanation(title: String, detail: String, sequence: [String]) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(FWBFont.caption.weight(.black))
                Text(detail)
                    .font(FWBFont.caption2)
                    .foregroundStyle(Color.fwbMuted)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 3) {
                ForEach(Array(sequence.enumerated()), id: \.offset) { _, step in
                    Text(step)
                        .font(FWBFont.caption2.weight(.black))
                        .foregroundStyle(step == "↻" ? Color.fwbLime : Color.fwbWarmWhite)
                        .frame(minWidth: step == "↻" ? 18 : 25, minHeight: 25)
                        .background(step == "↻" ? Color.clear : Color.fwbSurface, in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
        .padding(.horizontal, 9)
        .frame(minHeight: 56)
        .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(Color.fwbLine, lineWidth: 1) }
    }
}

private struct ClientTutorialDestination: Identifiable {
    let icon: String
    let title: String
    let detail: String

    var id: String { title }
}

#Preview {
    NavigationStack {
        ClientTutorialView(onFinish: {})
    }
}


enum GRUNTRReleaseTutorial {
    static let version = "1356"

    static func dismissalKey(accountID: UUID, version: String = version) -> String {
        "gruntr.releaseTutorial.\(version).\(accountID.uuidString.lowercased()).dismissed"
    }

    enum Episode: String, CaseIterable, Identifiable {
        case logs, trainer, social

        var id: Self { self }
        var title: String {
            switch self {
            case .logs: "Workout Logs"
            case .trainer: "GRUNTR Trainer"
            case .social: "Social"
            }
        }

        var assetName: String {
            switch self {
            case .logs: "GRUNTR-Workout-Logs"
            case .trainer: "GRUNTR-Trainer"
            case .social: "GRUNTR-Social"
            }
        }

        var icon: String {
            switch self {
            case .logs: "list.bullet.rectangle"
            case .trainer: "sparkles"
            case .social: "person.2"
            }
        }

        var assetURL: URL? { Bundle.main.url(forResource: assetName, withExtension: "mp4") }
    }

    static var availableEpisodes: [Episode] { Episode.allCases.filter { $0.assetURL != nil } }
}

struct GRUNTRReleaseTutorialView: View {
    enum Mode { case home, replay }

    let mode: Mode
    @AppStorage private var dismissed: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.clientNavigationTabIsSelected) private var isTabSelected
    @State private var selectedEpisode: GRUNTRReleaseTutorial.Episode?
    @State private var player: AVPlayer?
    @State private var videoAspectRatio: CGFloat = 16 / 9
    @State private var failed = false

    init(accountID: UUID, mode: Mode) {
        self.mode = mode
        _dismissed = AppStorage(wrappedValue: false, GRUNTRReleaseTutorial.dismissalKey(accountID: accountID))
    }

    var body: some View {
        Group {
            switch mode {
            case .home:
                if !dismissed, !GRUNTRReleaseTutorial.availableEpisodes.isEmpty {
                    tutorialContent.fwbCard()
                }
            case .replay:
                ScrollView {
                    tutorialContent.padding(FWBLayout.pagePadding)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.fwbBackground.ignoresSafeArea())
                .navigationTitle("Video Tutorials")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.visible, for: .navigationBar)
                .toolbarBackground(Color.fwbBackground, for: .navigationBar)
            }
        }
        .task(id: selectedEpisode) {
            if let selectedEpisode { await preparePlayer(for: selectedEpisode) }
        }
        .onDisappear { player?.pause() }
        .onChange(of: isTabSelected) { _, selected in
            if !selected { player?.pause() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { player?.pause() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime)) { notification in
            guard let item = notification.object as? AVPlayerItem, item === player?.currentItem else { return }
            player?.pause()
            player = nil
            failed = true
        }
    }

    private var tutorialContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("GRUNTR Video Tutorials", systemImage: "play.rectangle")
                .font(.headline.weight(.semibold))
                .foregroundStyle(Color.fwbHeading)
                .accessibilityAddTraits(.isHeader)

            if let episode = selectedEpisode {
                Text(episode.title)
                    .font(.headline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if let player {
                    VideoPlayer(player: player)
                        .aspectRatio(videoAspectRatio, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .accessibilityLabel("\(episode.title) tutorial video")
                } else if failed {
                    Text("This tutorial couldn’t play. Choose it again to retry.")
                        .font(.footnote)
                        .foregroundStyle(Color.fwbMuted)
                } else {
                    ProgressView("Preparing \(episode.title) tutorial")
                }
                Button("Back to tutorials", systemImage: "chevron.left") { stopPlayback() }
                    .buttonStyle(FWBSecondaryButtonStyle())
            } else if GRUNTRReleaseTutorial.availableEpisodes.isEmpty {
                Text("The videos aren’t available. You can still open the App Tour in Settings.")
                    .font(.footnote)
                    .foregroundStyle(Color.fwbMuted)
            } else {
                Text("Short narrated videos with captions. Pick one to play.")
                    .font(.footnote)
                    .foregroundStyle(Color.fwbMuted)
                ForEach(GRUNTRReleaseTutorial.availableEpisodes) { episode in
                    Button {
                        failed = false
                        selectedEpisode = episode
                    } label: {
                        Label(episode.title, systemImage: episode.icon)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(FWBSecondaryButtonStyle())
                    .accessibilityLabel("Play \(episode.title) tutorial")
                    .accessibilityIdentifier("releaseTutorial.play.\(episode.rawValue)")
                }
            }

            if mode == .home {
                Button(selectedEpisode == nil ? "Skip" : "Dismiss videos") {
                    stopPlayback()
                    dismissed = true
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .accessibilityIdentifier("releaseTutorial.dismiss")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("releaseTutorial.1356")
    }

    private func stopPlayback() {
        player?.pause()
        player = nil
        selectedEpisode = nil
        failed = false
    }

    private func preparePlayer(for episode: GRUNTRReleaseTutorial.Episode) async {
        guard let url = episode.assetURL else { failed = true; return }
        do {
            let asset = AVURLAsset(url: url)
            guard try await asset.load(.isPlayable) else {
                if !Task.isCancelled, selectedEpisode == episode { failed = true }
                return
            }
            if let track = try await asset.loadTracks(withMediaType: .video).first {
                let size = try await track.load(.naturalSize)
                let transform = try await track.load(.preferredTransform)
                let oriented = size.applying(transform)
                let ratio = abs(oriented.width / oriented.height)
                if ratio.isFinite && ratio > 0, !Task.isCancelled, selectedEpisode == episode {
                    videoAspectRatio = ratio
                }
            }
            guard !Task.isCancelled, selectedEpisode == episode, mode == .replay || !dismissed else { return }
            let nextPlayer = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            player = nextPlayer
            if isTabSelected, scenePhase == .active { nextPlayer.play() }
        } catch {
            if !Task.isCancelled, selectedEpisode == episode { failed = true }
        }
    }
}
