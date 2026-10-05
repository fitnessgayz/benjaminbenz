import SwiftUI

enum ClientTutorialPreferences {
    private static let version = 2

    static func shouldPresentOnLogin(for accountID: UUID, defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: suppressionKey(for: accountID))
    }

    static func suppressOnLogin(for accountID: UUID, defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: suppressionKey(for: accountID))
    }

    private static func suppressionKey(for accountID: UUID) -> String {
        "fwb.clientTutorial.suppressOnLogin.v\(version).\(accountID.uuidString.lowercased())"
    }
}

struct ClientTutorialView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.clientMotionDisabled) private var clientMotionDisabled
    @State private var selectedPage = 0
    @State private var isConfirmingSuppression = false

    let onFinish: () -> Void
    let onDontShowAgain: () -> Void

    private let pages = ClientTutorialPage.all

    init(
        onFinish: @escaping () -> Void,
        onDontShowAgain: @escaping () -> Void = {}
    ) {
        self.onFinish = onFinish
        self.onDontShowAgain = onDontShowAgain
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
                    .padding(.bottom, 12)
            }
        }
        .font(FWBFont.body)
        .tint(.fwbLime)
        .navigationTitle("App Tour")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .accessibilityIdentifier("client.tutorial")
        .confirmationDialog(
            "Don't show the tutorial at login?",
            isPresented: $isConfirmingSuppression,
            titleVisibility: .visible
        ) {
            Button("Don't show this again", role: .destructive) {
                onDontShowAgain()
                dismiss()
            }
            Button("Keep showing at login", role: .cancel) {}
        } message: {
            Text("You can still open the tutorial anytime from Settings → How to use the app.")
        }
    }

    private var header: some View {
        HStack {
            Text("FWB APP TOUR")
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
        .padding(.top, 12)
    }

    private var controls: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                ForEach(pages.indices, id: \.self) { index in
                    Capsule()
                        .fill(index == selectedPage ? Color.fwbAccentFill : Color.fwbLine)
                        .frame(width: index == selectedPage ? 24 : 8, height: 8)
                        .animation(reduceMotion || clientMotionDisabled ? nil : .easeInOut(duration: 0.2), value: selectedPage)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Page \(selectedPage + 1) of \(pages.count)")

            HStack(spacing: 12) {
                if selectedPage > 0 {
                    Button("Back") { move(to: selectedPage - 1) }
                        .buttonStyle(FWBSecondaryButtonStyle())
                        .accessibilityIdentifier("client.tutorial.back")
                }

                Button(selectedPage == pages.count - 1 ? "Start Using the App" : "Next") {
                    if selectedPage == pages.count - 1 {
                        finish()
                    } else {
                        move(to: selectedPage + 1)
                    }
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .accessibilityIdentifier("client.tutorial.next")
            }

            VStack(spacing: 6) {
                Text("You can replay this anytime in Settings → How to use the app.")
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbMuted)
                    .multilineTextAlignment(.center)

                Button("Don't show this again") {
                    isConfirmingSuppression = true
                }
                .font(FWBFont.caption.weight(.semibold))
                .foregroundStyle(Color.fwbMuted)
                .accessibilityHint("Stops this tutorial from opening automatically when you log in")
                .accessibilityIdentifier("client.tutorial.dontShowAgain")
            }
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

private struct ClientTutorialPageView: View {
    let page: ClientTutorialPage

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 12)

                if let demo = page.demo {
                    ClientTutorialDemoView(demo: demo)
                } else {
                    ZStack {
                        Circle()
                            .fill(Color.fwbAccentFill.opacity(0.14))
                            .frame(width: 132, height: 132)

                        Image(systemName: page.icon)
                            .font(.system(size: 54, weight: .semibold))
                            .foregroundStyle(Color.fwbLime)
                    }
                    .accessibilityHidden(true)
                }

                VStack(spacing: 9) {
                    Text(page.title)
                        .font(FWBFont.title.weight(.black))
                        .foregroundStyle(Color.fwbHeading)
                        .multilineTextAlignment(.center)

                    Text(page.message)
                        .font(FWBFont.subheadline)
                        .foregroundStyle(Color.fwbWarmWhite)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !page.destinations.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(page.destinations.enumerated()), id: \.offset) { index, destination in
                            TutorialDestinationRow(destination: destination)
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

                Spacer(minLength: 12)
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
    }
}

private struct TutorialDestinationRow: View {
    let destination: ClientTutorialDestination

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: destination.icon)
                .font(FWBFont.headline.weight(.semibold))
                .foregroundStyle(Color.fwbLime)
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(destination.title)
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                Text(destination.detail)
                    .font(FWBFont.caption)
                    .foregroundStyle(Color.fwbWarmWhite.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(16)
    }
}

private struct ClientTutorialPage {
    let icon: String
    let title: String
    let message: String
    var demo: ClientTutorialDemo? = nil
    var destinations: [ClientTutorialDestination] = []

    static let all: [Self] = [
        Self(
            icon: "hand.tap.fill",
            title: "Welcome to FWB Training",
            message: "Home, Workouts, Logs, Progress, Community, and Settings are all visible in the navigation bar at the bottom. Tap an icon to open its section.",
            destinations: [
                .init(icon: "hand.tap", title: "Tap To Explore", detail: "All six tabs fit on screen. Find stats, food, and other tools in Settings."),
                .init(icon: "chevron.down", title: "Tap Twice To Minimize", detail: "Tap the selected icon twice to minimize the navigation bar. Tap the round icon to expand it again. During a workout, Workouts opens your exercise list.")
            ]
        ),
        Self(
            icon: "dumbbell.fill",
            title: "Open Workouts",
            message: "Tap Workouts in the bottom navigation. Start an assigned or saved program, log your own workout, generate a plan, or choose cardio and mobility here.",
            demo: .workoutsTab,
            destinations: [
                .init(icon: "arrow.uturn.backward", title: "Resume Your Workout", detail: "Use Resume workout on Home or Logs. Your workout opens in Workouts with logged sets preserved."),
                .init(icon: "doc.on.doc", title: "Copy A Past Workout", detail: "Open a completed session in Logs and tap Copy Workout. The new workout opens in Workouts.")
            ]
        ),
        Self(
            icon: "figure.strengthtraining.traditional",
            title: "Choose how to train",
            message: "Choose an assigned or saved program, log your own workout, generate a plan, or start cardio or mobility directly from Workouts.",
            demo: .workoutChoices
        ),
        Self(
            icon: "mappin.and.ellipse",
            title: "Choose gym location",
            message: "Before starting a trainer, generated, or custom workout, enter the gym you're using. If you train at different gyms, use a consistent name for each so machine weights and past results stay tied to the right place. Enter Home or Outdoors for those sessions. One location applies to the whole workout.",
            demo: .gymLocation
        ),
        Self(
            icon: "plus.square.fill",
            title: "Set up your custom workout",
            message: "Pick Straight sets, Superset, or Circuit. Use plus and minus to set the exercise count and select each exercise.",
            demo: .addExercise
        ),
        Self(
            icon: "rectangle.3.group.fill",
            title: "Choose the right format",
            message: "The format changes the order you perform and log exercises. Pick the structure that matches how you plan to train.",
            demo: .workoutFormats
        ),
        Self(
            icon: "number.square.fill",
            title: "Follow the workout card",
            message: "A Superset card groups exercises as A1 and A2. Each round contains a weight, reps, and optional RIR entry for both exercises.",
            demo: .logWeightAndReps
        ),
        Self(
            icon: "checkmark.square.fill",
            title: "Log the whole round",
            message: "Enter results for every exercise in that round, then tap Log Round. The button changes to Round logged and the completion count updates.",
            demo: .completeSet
        ),
        Self(
            icon: "arrow.triangle.2.circlepath",
            title: "Continue through every round",
            message: "Use Copy last round or Copy PR when helpful, edit the values, and tap Log Round again. A row showing 0 is not completed until you enter results and log it.",
            demo: .nextRound
        ),
        Self(
            icon: "flag.checkered",
            title: "Finish the entire workout",
            message: "Autosave protects your draft, but it does not complete the session. Scroll to the bottom and tap Save & finish workout so the workout appears as completed in Logs and Progress.",
            demo: .finishWorkout
        ),
        Self(
            icon: "figure.run",
            title: "Log cardio",
            message: "In Workouts, choose Cardio. Select the activity, enter duration and any distance or calories, then tap Save & finish cardio.",
            demo: .cardio
        ),
        Self(
            icon: "sparkles",
            title: "Generate today’s workout",
            message: "In Workouts, tap Generate today’s workout. Choose your focus, available equipment, time, and intensity, then review the plan before starting it.",
            demo: .generateWorkout
        ),
        Self(
            icon: "chart.line.uptrend.xyaxis",
            title: "See your progress",
            message: "Use your training results and body measurements to see how your work adds up over time.",
            destinations: [
                .init(icon: "chart.line.uptrend.xyaxis", title: "Progress", detail: "Track personal records, trends, and completed training activity."),
                .init(icon: "person.2", title: "Community", detail: "Open Your XP & Badges to see your level and earned achievements."),
                .init(icon: "ruler.fill", title: "Stats", detail: "Record measurements and progress photos, then compare changes over time.")
            ]
        ),
        Self(
            icon: "house.fill",
            title: "Everything else",
            message: "Home is your daily snapshot. Logs, Progress, and Community are in the bottom navigation. Find Food, PAR-Q, Sessions, and Stats in Settings.",
            destinations: [
                .init(icon: "house.fill", title: "Home", detail: "See today’s priorities, readiness prompts, check-ins, and coaching updates."),
                .init(icon: "fork.knife", title: "Food", detail: "View the daily calorie and macro targets set for your plan."),
                .init(icon: "checklist", title: "PAR-Q & Sessions", detail: "Keep your health questionnaire current and review coaching appointments.")
            ]
        ),
        Self(
            icon: "gearshape.fill",
            title: "You’re ready",
            message: "Settings is where you personalize the app, get help, and return to this tour whenever you want a refresher.",
            destinations: [
                .init(icon: "gearshape.fill", title: "Settings", detail: "Manage workout settings, Apple Health, notifications, privacy, support, and your account."),
                .init(icon: "questionmark.circle.fill", title: "Replay this tour", detail: "Open Settings and tap “How to use the app” at any time.")
            ]
        )
    ]
}

private enum ClientTutorialDemo {
    case workoutsTab
    case workoutChoices
    case gymLocation
    case addExercise
    case workoutFormats
    case logWeightAndReps
    case completeSet
    case nextRound
    case finishWorkout
    case cardio
    case generateWorkout
}

private struct ClientTutorialDemoView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.clientMotionDisabled) private var clientMotionDisabled
    let demo: ClientTutorialDemo
    @State private var handOffset: CGFloat = 0

    var body: some View {
        ZStack(alignment: handAlignment) {
            demoContent
                .padding(12)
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
                    demoNavItem("Community", icon: "person.2", selected: false)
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
                demoAction("Saved Workout Program", icon: "list.bullet.rectangle", highlighted: false)
                demoAction("Log Workout", icon: "plus", highlighted: true)
                demoAction("Generate Workout Plan", icon: "calendar.badge.plus", highlighted: false)
                demoAction("Generate today’s workout", icon: "sparkles", highlighted: false)
                demoAction("Cardio", icon: "figure.run", highlighted: false)
                demoAction("Mobility", icon: "figure.flexibility", highlighted: false)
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
                HStack(spacing: 8) {
                    countButton("minus")
                    HStack(spacing: 7) {
                        Text("EXERCISES").font(FWBFont.caption2.bold()).foregroundStyle(Color.fwbMuted)
                        Text("2").font(FWBFont.headline.bold())
                    }
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 9))
                    countButton("plus")
                }
                HStack {
                    demoHeading("EXERCISES")
                    Spacer()
                    Text("2 EXERCISES").font(FWBFont.caption2.bold()).foregroundStyle(Color.fwbMuted)
                }
                compactExerciseField("A1", "Barbell Bench Press")
                compactExerciseField("A2", "Chest-Supported Dumbbell Row")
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
                exerciseIdentity("A1", "BARBELL BENCH PRESS", detail: "chest · barbell")
                exerciseIdentity("A2", "CHEST-SUPPORTED DUMBBELL ROW", detail: "back · dumbbell")
                Divider().overlay(Color.fwbLine)
                Text("Round 1").font(FWBFont.subheadline.weight(.black))
                roundColumns()
                roundValues(first: ("A1", "135", "10"), second: ("A2", "45", "10"), highlighted: true)
            }

        case .completeSet:
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Round 2").font(FWBFont.title3.weight(.black))
                    Spacer()
                    tinyAction("Copy last round")
                    tinyAction("Copy PR")
                }
                roundColumns()
                roundValues(first: ("A1", "155", "6"), second: ("A2", "45", "10"), highlighted: false)
                Text("LOG ROUND")
                    .font(FWBFont.subheadline.weight(.black))
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).stroke(Color.black, lineWidth: 2) }
            }

        case .nextRound:
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Round 3").font(FWBFont.title3.weight(.black))
                    Spacer()
                    tinyAction("Copy last round")
                    tinyAction("Copy PR")
                }
                roundColumns()
                roundValues(first: ("A1", "0", "0"), second: ("A2", "0", "0"), highlighted: false)
                    .opacity(0.62)
                Text("LOG ROUND")
                    .font(FWBFont.subheadline.weight(.black))
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).stroke(Color.black, lineWidth: 2) }
                HStack {
                    Text("Exercise notes").font(FWBFont.caption.weight(.bold))
                    Spacer()
                    Image(systemName: "chevron.down").font(FWBFont.caption.bold())
                }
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
            VStack(alignment: .leading, spacing: 9) {
                demoHeading("LOG YOUR CARDIO")
                HStack {
                    Text("Run")
                        .font(FWBFont.subheadline.weight(.bold))
                        .foregroundStyle(Color.fwbWarmWhite)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .foregroundStyle(Color.fwbLime)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 42)
                .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).stroke(Color.fwbLine, lineWidth: 1) }
                HStack(spacing: 7) {
                    demoField("Duration", value: "30 min", highlighted: true)
                    demoField("Distance", value: "3.1 mi", highlighted: false)
                }
                Text("SAVE & FINISH CARDIO")
                    .font(FWBFont.subheadline.weight(.black))
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: 10))
            }

        case .generateWorkout:
            VStack(alignment: .leading, spacing: 12) {
                demoHeading("WORKOUTS")
                HStack(spacing: 14) {
                    Image(systemName: "sparkles")
                        .font(FWBFont.title2.weight(.black))
                        .foregroundStyle(Color.black)
                        .frame(width: 62, height: 62)
                        .background(Color.fwbAccentFill, in: RoundedRectangle(cornerRadius: 16))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Generate today’s workout")
                            .font(FWBFont.headline.weight(.black))
                            .foregroundStyle(Color.fwbWarmWhite)
                        Text("Get a workout based on your focus, equipment, time, and intensity.")
                            .font(FWBFont.caption)
                            .foregroundStyle(Color.fwbMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.right")
                        .font(FWBFont.headline.bold())
                        .foregroundStyle(Color.fwbMuted)
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 116)
                .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).stroke(Color.fwbAccentFill, lineWidth: 2) }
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
        case .completeSet: return .bottomTrailing
        case .nextRound: return .topTrailing
        case .finishWorkout: return .bottomTrailing
        case .cardio: return .bottomTrailing
        case .generateWorkout: return .trailing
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
        case .completeSet: return CGSize(width: -12, height: -10)
        case .nextRound: return CGSize(width: -50, height: 22)
        case .finishWorkout: return CGSize(width: -10, height: -14)
        case .cardio: return CGSize(width: -14, height: -13)
        case .generateWorkout: return CGSize(width: -8, height: 10)
        }
    }

    private var accessibilityLabel: String {
        switch demo {
        case .workoutsTab: "Workouts highlighted in the bottom navigation"
        case .workoutChoices: "Log Workout highlighted among the workout choices"
        case .gymLocation: "Gym location field highlighted with an example gym name"
        case .addExercise: "Two exercise name fields in a superset"
        case .workoutFormats: "Straight sets, superset, and circuit formats compared"
        case .logWeightAndReps: "Weight and reps fields highlighted for set one"
        case .completeSet: "Log Round button highlighted"
        case .nextRound: "Copy last round and the next incomplete round are shown"
        case .finishWorkout: "Save and finish workout button highlighted"
        case .cardio: "Cardio duration and save controls highlighted"
        case .generateWorkout: "Generate today's workout highlighted in Workouts"
        }
    }

    private var demoHeight: CGFloat {
        switch demo {
        case .addExercise, .workoutFormats, .logWeightAndReps, .completeSet, .nextRound, .finishWorkout:
            return 232
        case .workoutChoices:
            return 360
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

    private func countButton(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(FWBFont.subheadline.bold())
            .foregroundStyle(systemName == "plus" ? Color.black : Color.fwbWarmWhite)
            .frame(width: 42, height: 40)
            .background(systemName == "plus" ? Color.fwbAccentFill : Color.fwbCard, in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).stroke(Color.fwbWarmWhite, lineWidth: 1.5) }
    }

    private func compactExerciseField(_ code: String, _ name: String) -> some View {
        HStack(spacing: 8) {
            Text(code).font(FWBFont.caption.weight(.bold)).foregroundStyle(Color.fwbMuted).frame(width: 24)
            Text(name).font(FWBFont.caption.weight(.bold)).lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 2)
            Image(systemName: "trash").font(FWBFont.caption).foregroundStyle(Color.fwbRed)
        }
        .padding(.horizontal, 9)
        .frame(minHeight: 34)
        .overlay { RoundedRectangle(cornerRadius: 9).stroke(Color.fwbLine, lineWidth: 1) }
    }

    private func supersetHeader(completed: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Superset").font(FWBFont.title3.weight(.black))
            Spacer()
            Text(completed).font(FWBFont.caption2.bold()).foregroundStyle(Color.fwbLime)
        }
    }

    private func exerciseIdentity(_ code: String, _ name: String, detail: String) -> some View {
        HStack(spacing: 8) {
            Text(code).font(FWBFont.subheadline.weight(.black)).frame(width: 24)
            RoundedRectangle(cornerRadius: 7)
                .fill(Color.fwbSurface)
                .frame(width: 48, height: 40)
                .overlay { Image(systemName: "figure.strengthtraining.traditional").foregroundStyle(Color.fwbLime) }
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(FWBFont.caption.weight(.black)).lineLimit(1).minimumScaleFactor(0.72)
                Text(detail).font(FWBFont.caption2).foregroundStyle(Color.fwbMuted)
            }
            Spacer(minLength: 0)
        }
    }

    private func roundColumns() -> some View {
        HStack(spacing: 5) {
            Text("").frame(width: 34)
            Text("WEIGHT").frame(maxWidth: .infinity)
            Text("REPS").frame(maxWidth: .infinity)
            Text("RIR").frame(maxWidth: .infinity)
        }
        .font(FWBFont.caption2.bold())
        .foregroundStyle(Color.fwbMuted)
    }

    private func roundValues(
        first: (String, String, String),
        second: (String, String, String),
        highlighted: Bool
    ) -> some View {
        VStack(spacing: 5) {
            compactRoundRow(first, highlighted: highlighted)
            compactRoundRow(second, highlighted: highlighted)
        }
    }

    private func compactRoundRow(_ values: (String, String, String), highlighted: Bool) -> some View {
        HStack(spacing: 5) {
            Text(values.0)
                .foregroundStyle(Color.fwbLime)
                .frame(width: 34)
                .frame(minHeight: 34)
                .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 8))
            roundValue(values.1, highlighted: highlighted)
            roundValue(values.2, highlighted: highlighted)
            roundValue("", highlighted: false)
        }
        .font(FWBFont.caption.weight(.bold))
    }

    private func roundValue(_ value: String, highlighted: Bool) -> some View {
        Text(value)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).stroke(highlighted ? Color.fwbAccentFill : Color.fwbLine, lineWidth: highlighted ? 2 : 1) }
    }

    private func tinyAction(_ title: String) -> some View {
        Text(title)
            .font(FWBFont.caption2.weight(.semibold))
            .foregroundStyle(Color.fwbMuted)
            .padding(.horizontal, 7)
            .frame(minHeight: 30)
            .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 8))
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

private struct ClientTutorialDestination {
    let icon: String
    let title: String
    let detail: String
}

#Preview {
    NavigationStack {
        ClientTutorialView(onFinish: {})
    }
}
