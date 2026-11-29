import AVKit
import SwiftUI

struct ClientTutorialVideoView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.clientTabDockBottomClearance) private var dockBottomClearance
    @State private var player: AVPlayer?
    @State private var hasStartedVideo = false
    @State private var showsTranscript = false
    @State private var videoUnavailable = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("The GRUNTR walkthrough")
                    .font(FWBFont.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Start a workout, log sets, review your progress, and find workout partners.")
                    .foregroundStyle(Color.fwbMuted)

                if let player {
                    VideoPlayer(player: player)
                        .aspectRatio(9.0 / 16.0, contentMode: .fit)
                        .clipShape(.rect(cornerRadius: FWBLayout.cardRadius))
                        .accessibilityLabel("GRUNTR app walkthrough video")
                        .accessibilityIdentifier("client.tutorial.video")
                        .overlay {
                            if !hasStartedVideo {
                                Button { player.play() } label: {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 22, weight: .semibold))
                                        .foregroundStyle(Color.fwbBrandPrimaryInk)
                                        .frame(width: 60, height: 60)
                                        .background(Color.fwbBrandPrimary, in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Play GRUNTR walkthrough")
                                .accessibilityIdentifier("client.tutorial.play")
                            }
                        }
                        .containerRelativeFrame(.vertical) { height, _ in
                            min(710, max(220, height - 150 - dockBottomClearance))
                        }
                        .frame(maxWidth: .infinity)
                        .onReceive(player.publisher(for: \.timeControlStatus).receive(on: RunLoop.main)) {
                            if $0 == .playing { hasStartedVideo = true }
                        }
                } else if videoUnavailable {
                    Text("The video is unavailable. You can read the walkthrough below.")
                        .foregroundStyle(Color.fwbMuted)
                }

                DisclosureGroup("Read the walkthrough", isExpanded: $showsTranscript) {
                    VStack(alignment: .leading, spacing: 12) {
                        walkthroughStep("Home", "Start your next workout, check in at your gym, or reopen your last workout.")
                        walkthroughStep("Workout", "Start a workout from scratch, open Planned Routines, or browse Explore Routines.")
                        walkthroughStep("Log Workout", "Enter your weight and reps, check off each set, then tap Finish Workout to save the session.")
                        walkthroughStep("Workout history", "From Profile, open Logs and select a past workout. Tap Analyze Workout for next-session suggestions.")
                        walkthroughStep("Social", "Browse shared workouts, see the leaderboard, and join community challenges.")
                        walkthroughStep("Spotter", "Swipe up or down in Discover to browse workout partners. Open Groups to find clubs in your city.")
                    }
                    .padding(.vertical, 10)
                }
                .font(FWBFont.subheadline)
                .padding(FWBLayout.pagePadding)
                .background(Color.fwbCard, in: .rect(cornerRadius: FWBLayout.cardRadius))
                .accessibilityIdentifier("client.tutorial.transcript")
            }
            .frame(maxWidth: 440, alignment: .leading)
            .padding(FWBLayout.pagePadding)
            .padding(.bottom, dockBottomClearance)
            .frame(maxWidth: .infinity)
        }
        .background(Color.fwbBackground.ignoresSafeArea())
        .font(FWBFont.body)
        .navigationTitle("How to use the app")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .task {
            guard player == nil else { return }
            if let url = Bundle.main.url(forResource: "GRUNTR-App-Tour", withExtension: "mp4") {
                player = AVPlayer(url: url)
            } else {
                videoUnavailable = true
            }
        }
        .onDisappear { player?.pause() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { player?.pause() }
        }
    }

    private func walkthroughStep(_ title: String, _ instructions: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)
            Text(instructions)
                .foregroundStyle(Color.fwbMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ClientTutorialView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.clientMotionDisabled) private var clientMotionDisabled
    @Environment(\.clientTabDockBottomClearance) private var dockBottomClearance
    @State private var selectedPage = 0
    @State private var showsLoggingGuide = false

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

                Button {
                    showsLoggingGuide = true
                } label: {
                    Label("How to Log a Workout", systemImage: "checklist")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.fwbLime)
                .accessibilityIdentifier("client.tutorial.workoutLoggingGuide")

                TabView(selection: $selectedPage) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, page in
                        ClientTutorialPageView(page: page, isSelected: index == selectedPage)
                            .tag(index)
                            .padding(.horizontal, FWBLayout.pagePadding)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                controls
                    .padding(.horizontal, FWBLayout.pagePadding)
                    .padding(.bottom, 6 + dockBottomClearance)
            }
        }
        .font(FWBFont.body)
        .tint(.fwbLime)
        .navigationTitle("App Tour")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .accessibilityIdentifier("client.tutorial")
        .sheet(isPresented: $showsLoggingGuide) {
            NavigationStack {
                HowToLogWorkoutView()
                    .withoutClientTabDock()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showsLoggingGuide = false }
                        }
                    }
            }
        }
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
                .frame(minHeight: 44)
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
    let page: ClientTutorialPage
    let isSelected: Bool

    var body: some View {
        ViewThatFits(in: .vertical) {
            pageContent(compact: false)
            pageContent(compact: true)
            ScrollView {
                pageContent(compact: true)
            }
            .observesClientTabDockScroll(isEnabled: isSelected, hasPinnedBottomControls: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private func pageContent(compact: Bool) -> some View {
        VStack(spacing: compact ? 10 : 18) {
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
        .padding(.vertical, compact ? 6 : 10)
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
    var destinations: [ClientTutorialDestination] = []

    static let all: [Self] = [
        Self(
            icon: "hand.tap.fill",
            title: "Welcome to \(FWBBrand.productName)",
            message: "Hi, I’m Atari! Use the bottom tabs to switch between Home, Workout, Social, and Profile. Open Profile for Logs, Progress, and Settings.",
            atariPose: .sitting,
            destinations: [
                .init(icon: "hand.tap", title: "Customize your navigation", detail: "Open Profile → Settings → Customize bottom tabs to reorder, hide, or reset your tabs."),
                .init(icon: "list.bullet", title: "Open your exercise list", detail: "During a workout, tap the selected Workout icon again to open your exercise list.")
            ]
        ),
        Self(
            icon: "dumbbell.fill",
            title: "Open Workout",
            message: "Start Workout on Home opens your next workout. If your membership includes coaching, find assigned workouts in Workout → GRUNTR Trainer → Trainer Program.",
            atariPose: .smallDumbbell,
            destinations: [
                .init(icon: "arrow.uturn.backward", title: "Resume your workout", detail: "Tap Resume workout from Home or Resume Workout in Routines to continue your saved draft."),
                .init(icon: "arrow.clockwise", title: "Repeat a previous workout", detail: "Open Previous Workout in Routines, choose a session, and tap Repeat Workout to start it again.")
            ]
        ),
        Self(
            icon: "figure.strengthtraining.traditional",
            title: "Choose how to train",
            message: "Open Routines to start your own workout or repeat a past session. GRUNTR Trainer can build a weekly plan or a workout for today.",
            atariPose: .encouraging
        ),
        Self(
            icon: "calendar.badge.plus",
            title: "Plan workouts on the calendar",
            message: "Open Workout Calendar in GRUNTR Trainer or from Profile. Pick a date and add a workout. Coach-assigned choices appear when your membership includes coaching.",
            destinations: [
                .init(icon: "calendar", title: "Pick a day", detail: "Dates with planned or completed workouts are marked in the calendar."),
                .init(icon: "ellipsis.circle", title: "Change a plan", detail: "Use the planned workout's menu to move it to another day or remove it from the calendar.")
            ]
        ),
        Self(
            icon: "mappin.and.ellipse",
            title: "Choose gym location",
            message: "Tap Gym at the top of the logger and choose your location. Use the same gym name each time to keep its workout history together. The gear beside the workout format opens Workout Settings."
        ),
        Self(
            icon: "plus.square.fill",
            title: "Set up your custom workout",
            message: "In Routines, tap Start Workout. Choose Straight Sets, Superset, or Circuit from the format control, then tap Add Your First Exercise. Tap Add Exercise to keep building your workout.",
            atariPose: .encouraging
        ),
        Self(
            icon: "rectangle.3.group.fill",
            title: "Choose the right format",
            message: "I’ll follow the format you choose. It changes the order you perform and log exercises, so pick the structure that matches your plan."
        ),
        Self(
            icon: "number.square.fill",
            title: "Follow the workout",
            message: "Use Previous as a reference for what you logged before. Enter weight and reps, or duration for timed sets. Supersets and circuits group exercises into rounds.",
            atariPose: .encouraging
        ),
        Self(
            icon: "slider.horizontal.3",
            title: "Use the card controls",
            message: "Tap an exercise name for its guide or history without logging a set. Use Rest to change that exercise’s timer and Note to add a note."
        ),
        Self(
            icon: "checkmark.square.fill",
            title: "Log each set",
            message: "Enter your result, then tap the checkmark control to log the set. In a superset or circuit, log each exercise’s set to complete the round.",
            atariPose: .encouraging
        ),
        Self(
            icon: "arrow.triangle.2.circlepath",
            title: "Continue to the next set",
            message: "When your last result fills the next empty set, review it and make changes before you log it. Tap the exercise name and choose History to compare past sets.",
            atariPose: .encouraging
        ),
        Self(
            icon: "flag.checkered",
            title: "Finish the entire workout",
            message: "Tap Finish Workout to save the completed session to Logs. Use Finish Later to keep a draft or Back → Save and leave to leave without finishing.",
            atariPose: .celebrating
        ),
        Self(
            icon: "figure.run",
            title: "Add cardio and mobility",
            message: "Open Add Exercise in your workout to include cardio, stretching, or mobility in the same session.",
            atariPose: .bellyUp,
            destinations: [
                .init(icon: "figure.run", title: "Add cardio", detail: "Choose an activity, then log its duration and any distance."),
                .init(icon: "figure.flexibility", title: "Mobility exercises", detail: "Find stretching, joint mobility, or foam rolling in the exercise library.")
            ]
        ),
        Self(
            icon: "calendar.badge.plus",
            title: "Generate a weekly plan",
            message: "Open GRUNTR Trainer in Workouts and tap Start with GRUNTR Trainer, then Generate Workout Plan. Choose your preferences and review the schedule. Find your saved plan under Workouts → Routines → Planned Routines."
        ),
        Self(
            icon: "sparkles",
            title: "Generate today’s workout",
            message: "Open GRUNTR Trainer in Workout and tap Start with GRUNTR Trainer, then Generate Today’s Workout. Choose your focus, equipment, time, and intensity, then review the workout before starting."
        ),
        Self(
            icon: "list.bullet.clipboard",
            title: "Review your workout logs",
            message: "Open Profile → Logs. Pick a workout from the calendar or list to see the session, or open an exercise to compare past results.",
            destinations: [
                .init(icon: "calendar", title: "Find a saved workout", detail: "Tap a filled calendar date or search your training logs by exercise."),
                .init(icon: "pencil", title: "Correct a result", detail: "On your own completed workout, tap the pencil next to an editable set to correct it."),
                .init(icon: "square.and.arrow.up", title: "Import workout history", detail: "Choose a Hevy, Fitbod, or compatible CSV file. Review the workout count and weight unit before importing."),
                .init(icon: "arrow.clockwise", title: "Repeat a session", detail: "Tap Repeat Workout on a saved workout to start a fresh session now."),
                .init(icon: "bookmark", title: "Save a routine for later", detail: "Tap Save as Routine in a workout log. Find it under Workouts → Routines → Planned Routines."),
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
            message: "Open Social for Feed, Leaderboard, Squad, and Challenges. Setting up a Social profile is optional. You can browse without joining.",
            atariPose: .celebrating,
            destinations: [
                .init(icon: "person.badge.plus", title: "Squad", detail: "Tap Add to Squad beside an eligible Feed author or on their profile. They need to approve your request."),
                .init(icon: "hand.raised.fill", title: "Sharing options", detail: "Open Sharing options near the top of Social. Review each choice before sharing.")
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


struct WorkoutLoggingGuideStep: Identifiable, Equatable {
    enum Kind: String, CaseIterable { case start, setup, log, rest, finish, review }

    let id: Kind
    let title: String
    let instruction: String
    let icon: String

    static let all: [Self] = [
        .init(id: .start, title: "Start in Workout",
              instruction: "Open Workout → Routines → Start Workout to build your own. Or use Start workout on Home to open the tab for your next workout.",
              icon: "play.circle"),
        .init(id: .setup, title: "Set up your exercises",
              instruction: "Choose Straight Sets, Superset, or Circuit. Tap Add Your First Exercise, or Add Exercise if you already have a list. Tap Start Workout when you’re ready.",
              icon: "plus.circle"),
        .init(id: .log, title: "Record each set",
              instruction: "Enter weight and reps, or duration for a timed set, then tap the set’s checkmark. Review any prefilled values before logging the next set.",
              icon: "checkmark.circle"),
        .init(id: .rest, title: "Set your rest timer",
              instruction: "Use Rest on the exercise to change its timer. The gear beside the workout format opens Workout Settings for your default rest timer.",
              icon: "timer"),
        .init(id: .finish, title: "Finish or save for later",
              instruction: "Tap Finish Workout to save the completed session. If you’re not done, tap Finish Later, or use Back → Save and leave. Choose Resume Workout when you return.",
              icon: "flag.checkered"),
        .init(id: .review, title: "Find it in Logs",
              instruction: "Open Profile → Logs and choose your workout. Tap a set’s pencil to correct it, Repeat Workout to start it again, or Save as Routine to find it later in Planned Routines.",
              icon: "list.bullet.clipboard")
    ]
}

struct HowToLogWorkoutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Six steps from your first set to a saved workout.")
                    .font(.subheadline)
                    .foregroundStyle(Color.fwbMuted)
                ForEach(Array(WorkoutLoggingGuideStep.all.enumerated()), id: \.element.id) { index, step in
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Label("\(index + 1). \(step.title)", systemImage: step.icon)
                            .font(.headline)
                            .foregroundStyle(Color.fwbHeading)
                            .accessibilityAddTraits(.isHeader)
                        Text(step.instruction)
                            .font(.subheadline)
                            .foregroundStyle(Color.fwbWarmWhite)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("workoutLoggingGuide.\(step.id.rawValue)")
                }
            }
            .padding(FWBLayout.pagePadding)
        }
        .observesClientTabDockScroll()
        .background(Color.fwbBackground.ignoresSafeArea())
        .navigationTitle("How to Log a Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .accessibilityIdentifier("client.workoutLoggingGuide")
    }
}
