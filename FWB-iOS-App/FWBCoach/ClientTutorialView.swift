import SwiftUI

enum ClientTutorialPreferences {
    private static let version = 2

    static func shouldPresentOnLogin(for accountID: UUID, defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: suppressionKey(for: accountID))
    }

    static func markSeen(for accountID: UUID, defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: suppressionKey(for: accountID))
    }

    // Keep the existing key so clients who opted out before this change stay opted out.
    private static func suppressionKey(for accountID: UUID) -> String {
        "fwb.clientTutorial.suppressOnLogin.v\(version).\(accountID.uuidString.lowercased())"
    }
}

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
                .foregroundStyle(Color(red: 0.46, green: 0.75, blue: 0.96))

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
            title: "Welcome to FWB Training",
            message: "Hi, I’m Atari! I’ll show you around. Home, Workouts, Logs, Progress, and Settings start in the bottom bar. You can reorder or hide tabs in Settings; Settings always stays visible. Find Community below your weekly planner on Home.",
            atariPose: .sitting,
            destinations: [
                .init(icon: "hand.tap", title: "Tap To Explore", detail: "Use the arrows to reveal tabs when needed. Open Settings → Customize bottom tabs to reorder, hide, or reset the bar."),
                .init(icon: "list.bullet", title: "Open your exercise list", detail: "During a workout, tap the selected Workouts icon again to open your exercise list.")
            ]
        ),
        Self(
            icon: "dumbbell.fill",
            title: "Open Workouts",
            message: "Let’s start in Workouts. Tap it in the bottom navigation to choose a trainer program, log a custom workout, generate a workout, or open Cardio & Mobility.",
            atariPose: .smallDumbbell,
            demo: .workoutsTab,
            destinations: [
                .init(icon: "arrow.uturn.backward", title: "Resume Your Workout", detail: "Use Resume workout on Home or Logs. Your workout opens in Workouts with logged sets preserved."),
                .init(icon: "doc.on.doc", title: "Copy A Past Workout", detail: "Open a completed session in Logs and tap Copy Workout. The new workout opens in Workouts.")
            ]
        ),
        Self(
            icon: "figure.strengthtraining.traditional",
            title: "Choose how to train",
            message: "Want a plan or just today’s session? The Generate Workout card offers both. Cardio & Mobility opens either type of session from one place.",
            atariPose: .encouraging,
            demo: .workoutChoices
        ),
        Self(
            icon: "calendar.badge.plus",
            title: "Plan workouts on the calendar",
            message: "I’ll help you plan ahead. In Workouts, open Workout calendar, pick a date, and tap Add workout to this day. Choose a coach workout or a saved program; tap the planned card when you're ready to train.",
            destinations: [
                .init(icon: "calendar", title: "Pick a day", detail: "Dates with planned or completed workouts are marked in the calendar."),
                .init(icon: "ellipsis.circle", title: "Change a plan", detail: "Use the planned workout's menu to move it to another day or remove it from the calendar."),
                .init(icon: "mappin.and.ellipse", title: "Find a gym", detail: "Gym search is at the bottom of Choose Your Workout.")
            ]
        ),
        Self(
            icon: "mappin.and.ellipse",
            title: "Choose gym location",
            message: "Before we start, enter the gym you're using. Keep each gym's name consistent so machine weights and past results stay tied to the right place. Enter Home or Outdoors for those sessions. One location applies to the whole workout.",
            demo: .gymLocation
        ),
        Self(
            icon: "plus.square.fill",
            title: "Set up your custom workout",
            message: "Let’s build your workout. Pick Straight sets, Superset, or Circuit, then tap Add a new exercise on the 1st Exercise card to choose from the library. Once you have a move, use Add exercise or Organize and add exercise for more.",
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
            message: "Each exercise has one compact card with its image or muscle icon. Read the Previous column for reference, then enter today's Weight and Reps. Supersets and circuits show an A1/A2 group heading above their exercise cards.",
            atariPose: .encouraging,
            demo: .logWeightAndReps
        ),
        Self(
            icon: "slider.horizontal.3",
            title: "Use the card controls",
            message: "Need to adjust a move? Tap its ••• menu to change the exercise, add or remove warm-ups, or delete the last set. Tap Add set below the rows for another set. Warm-ups are optional and do not count toward working volume; History and Exercise notes are below the rows.",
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
            message: "After you log a set, its weight and reps fill the next empty set for that exercise. You can change them before logging; values you already entered stay put. Gray Previous values are only references. Tap History below the card to compare past sets by gym.",
            atariPose: .encouraging,
            demo: .nextRound
        ),
        Self(
            icon: "flag.checkered",
            title: "Finish the entire workout",
            message: "Nice work! Autosave protects your draft, but it does not complete the session. Scroll to the bottom and tap Save & finish workout so it appears as completed in Logs and Progress.",
            atariPose: .celebrating,
            demo: .finishWorkout
        ),
        Self(
            icon: "figure.run",
            title: "Cardio & mobility",
            message: "Taking a different path today? In Workouts, tap Cardio & Mobility. Choose Cardio to log an activity, or Mobility for stretching and recovery.",
            atariPose: .bellyUp,
            demo: .cardio,
            destinations: [
                .init(icon: "figure.run", title: "Cardio", detail: "Choose an activity, enter duration and any distance or calories, then save and finish."),
                .init(icon: "figure.flexibility", title: "Mobility", detail: "Start a session with stretching, joint mobility, or foam rolling.")
            ]
        ),
        Self(
            icon: "calendar.badge.plus",
            title: "Generate a weekly plan",
            message: "Let’s make a weekly plan. Tap Generate Workout, then Generate Workout Plan. Choose your training days, goal, focus, experience, time, and equipment. Review the schedule and save it to Log Custom Workout → Saved Workout Program.",
            demo: .generatePlan
        ),
        Self(
            icon: "sparkles",
            title: "Generate today’s workout",
            message: "Only need today’s session? Tap Generate Workout, then Generate Today’s Workout. Choose your focus, equipment, time, and intensity, then review it before starting.",
            demo: .generateWorkout
        ),
        Self(
            icon: "list.bullet.clipboard",
            title: "Review your workout logs",
            message: "Let’s look back at your training. Open Logs to see recent exercise histories and the Saved logs calendar. Open an exercise to compare saved weights and reps by gym, or tap a date to review a session and correct a saved set.",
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
            message: "Look how far you’ve come! Progress shows your strength trends, workout volume, and personal bests. Record measurements and progress photos in Stats, which you can open from Settings.",
            atariPose: .celebrating,
            destinations: [
                .init(icon: "chart.line.uptrend.xyaxis", title: "Progress", detail: "Compare strength results and training volume over time."),
                .init(icon: "ruler.fill", title: "Stats & measurements", detail: "Record measurements and progress photos, then compare changes.")
            ]
        ),
        Self(
            icon: "person.2.fill",
            title: "Explore Community",
            message: "Let’s celebrate together! Community has Your XP & Badges, shared progress, Connections, and Challenges. Pick Easy day or Workout day for a daily challenge; logged workouts and gym check-ins can complete eligible challenges automatically.",
            atariPose: .celebrating,
            demo: .community,
            destinations: [
                .init(icon: "person.badge.plus", title: "Connections", detail: "Join with a nickname and avatar, exchange invite codes, and accept friends before sending props or private seven-day challenges."),
                .init(icon: "hand.raised.fill", title: "Community & sharing", detail: "Set your profile and sharing choices in Settings. Sharing starts off; workout logs and health records stay private.")
            ]
        ),
        Self(
            icon: "house.fill",
            title: "Everything else",
            message: "I’ll help you find the rest. Home is your daily snapshot. Food, PAR-Q, Sessions, Stats, Apple Health imports, Apple Watch, and notifications are in Settings.",
            destinations: [
                .init(icon: "house.fill", title: "Home", detail: "See today’s priorities, readiness prompts, check-ins, and coaching updates."),
                .init(icon: "fork.knife", title: "Food", detail: "View the daily calorie and macro targets set for your plan."),
                .init(icon: "checklist", title: "PAR-Q & Sessions", detail: "Keep your health questionnaire current and review coaching appointments.")
            ]
        ),
        Self(
            icon: "gearshape.fill",
            title: "You’re ready",
            message: "You’re ready! I’ll be here when you want a refresher. Open Settings to personalize the app, get help, or take this tour again.",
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
                .foregroundStyle(Color.fwbAccentFill)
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
                    demoNavItem("Home", icon: "house", selected: false)
                    demoNavItem("Workouts", icon: "dumbbell.fill", selected: true)
                    demoNavItem("Logs", icon: "list.bullet.clipboard", selected: false)
                    demoNavItem("Progress", icon: "chart.line.uptrend.xyaxis", selected: false)
                    demoNavItem("Settings", icon: "gearshape", selected: false)
                }
                Text("During a workout, tap the selected Workouts icon to open your exercise list.")
                    .font(FWBFont.caption2)
                    .foregroundStyle(Color.fwbMuted)
            }

        case .workoutChoices:
            VStack(alignment: .leading, spacing: 8) {
                demoHeading("WORKOUTS")
                demoAction("Trainer Prescribed Workouts", icon: "list.bullet.rectangle", highlighted: false)
                demoAction("Log Custom Workout", icon: "plus", highlighted: false)
                demoAction("Generate Workout", icon: "sparkles", highlighted: true)
                demoAction("Cardio & Mobility", icon: "figure.mixed.cardio", highlighted: false)
            }

        case .gymLocation:
            VStack(alignment: .leading, spacing: 10) {
                Label("Choose gym location", systemImage: "mappin.and.ellipse")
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
                Text("1st Exercise")
                    .font(FWBFont.subheadline.weight(.bold))
                demoAction("Add a new exercise", icon: "plus.circle.fill", highlighted: true)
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
                    Text("Add warm-up set")
                    Spacer()
                    Text("Remove last warm-up set")
                }
                .font(FWBFont.caption2.weight(.semibold))
                .foregroundStyle(Color.fwbWarmWhite)
                Text("Delete last set")
                    .font(FWBFont.caption2.weight(.semibold))
                HStack {
                    Label("Add set", systemImage: "plus.circle")
                    Spacer()
                    Label("History", systemImage: "clock.arrow.circlepath")
                }
                .font(FWBFont.caption.weight(.bold))
                .foregroundStyle(Color.fwbLime)
                HStack {
                    Text("Exercise notes").font(FWBFont.caption.weight(.bold))
                    Spacer()
                    Image(systemName: "chevron.down").font(FWBFont.caption.bold())
                }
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
                demoHeading("WORKOUT SUMMARY")
                Text("Keep the session moving.").font(FWBFont.subheadline.weight(.bold))
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    demoSummary("EXERCISES", "2")
                    demoSummary("SETS", "6/6")
                    demoSummary("REPS", "48")
                    demoSummary("VOLUME", "4,500 lb")
                }
                Label("Finish Later", systemImage: "tray.and.arrow.down")
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .overlay { RoundedRectangle(cornerRadius: 10).stroke(Color.fwbLime, lineWidth: 1) }
                Label("Save & finish workout", systemImage: "checkmark")
                    .font(FWBFont.subheadline.weight(.black))
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: FWBLayout.controlRadius))
                    .overlay { RoundedRectangle(cornerRadius: FWBLayout.controlRadius).stroke(Color.fwbAccentFill, lineWidth: 3) }
            }

        case .cardio:
            VStack(alignment: .leading, spacing: 8) {
                demoHeading("CARDIO & MOBILITY")
                demoAction("Cardio", icon: "figure.run", highlighted: true)
                demoAction("Mobility", icon: "figure.flexibility", highlighted: false)
            }

        case .generatePlan:
            VStack(alignment: .leading, spacing: 8) {
                demoHeading("GENERATE WORKOUT → WORKOUT PLAN")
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
                demoHeading("GENERATE WORKOUT")
                demoAction("Generate Workout Plan", icon: "calendar.badge.plus", highlighted: false)
                demoAction("Generate Today’s Workout", icon: "sparkles", highlighted: true)
            }

        case .community:
            VStack(alignment: .leading, spacing: 6) {
                demoHeading("COMMUNITY")
                demoAction("Your XP & Badges", icon: "medal", highlighted: false)
                Text("Shared progress")
                    .font(FWBFont.subheadline.weight(.bold))
                HStack(spacing: 5) {
                    communityTab("Leaderboard", selected: false)
                    communityTab("Connections", selected: false)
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
        case .workoutsTab: "Workouts highlighted in the bottom navigation"
        case .workoutChoices: "Generate Workout highlighted among four workout choices"
        case .gymLocation: "Gym location field highlighted with an example gym name"
        case .addExercise: "First exercise card opens the exercise library"
        case .workoutFormats: "Straight sets, superset, and circuit formats compared"
        case .logWeightAndReps: "Compact superset exercise cards with Previous, Weight, Reps, and Log columns"
        case .cardControls: "Exercise options menu, add set, history, and exercise notes controls"
        case .completeSet: "Completed and empty LOG checkboxes on two superset exercise cards"
        case .nextRound: "The logged set's weight and reps fill the next empty set"
        case .finishWorkout: "Save and finish workout button highlighted"
        case .cardio: "Cardio highlighted in the Cardio and Mobility choices"
        case .generatePlan: "Weekly plan preferences and save button shown"
        case .generateWorkout: "Generate Today's Workout highlighted in the Generate Workout choices"
        case .community: "Community achievements, sections, and daily challenge choices"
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

    private func demoNavItem(_ title: String, icon: String, selected: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(FWBFont.headline)
                .foregroundStyle(selected ? Color.black : Color.fwbMuted)
                .frame(width: 38, height: 38)
                .background(selected ? Color.fwbAccentFill : Color.fwbSurface, in: Circle())
            Text(title)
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

    private func demoSummary(_ label: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(label).font(FWBFont.caption2.bold()).foregroundStyle(Color.fwbMuted)
            Text(value).font(FWBFont.headline.bold()).foregroundStyle(Color.fwbWarmWhite)
        }
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 10))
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
