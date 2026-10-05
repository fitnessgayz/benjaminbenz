import SwiftUI
import UIKit
import Supabase

struct ProgressShareSummary {
    let kicker: String
    let headline: String
    let message: String
    var stats: [ProgressShareStat]
    let weeklyCompleted: Int
    let weeklyGoal: Int
    let caption: String
    var badges: [String] = []
    var workoutCount: Int? = nil

    static func workout(_ celebration: WorkoutCelebration) -> ProgressShareSummary {
        var summary = ProgressShareSummary(
            kicker: celebration.workoutTitle.uppercased(),
            headline: celebration.headline,
            message: celebration.message,
            stats: celebration.metrics.map {
                ProgressShareStat(title: $0.title, value: $0.value)
            },
            weeklyCompleted: celebration.weeklyCompleted,
            weeklyGoal: celebration.weeklyGoal,
            caption: "\(celebration.headline) \(celebration.workoutTitle) complete with FWB Training."
        )
        summary.badges = celebration.progress?.badges.filter(\.unlocked)
            .sorted { ($0.earnedOn ?? "") > ($1.earnedOn ?? "") }
            .prefix(2).map(\.title) ?? []
        summary.workoutCount = celebration.progress?.workoutCount
        return summary
    }
}

private struct ProgressShareChoices {
    var workoutStats = false
    var weeklyGoal = false
    var badges = false
    var gymVisits = false
    var workoutCount = false
}

struct ProgressShareStat: Identifiable {
    let title: String
    let value: String

    var id: String { title }
}

private struct ProgressShareActivity: Identifiable {
    let id = UUID()
    let items: [Any]
}

struct ProgressShareButton: View {
    let summary: ProgressShareSummary

    @State private var activity: ProgressShareActivity?
    @State private var showingChoices = false
    @State private var choices = ProgressShareChoices()
    @State private var gymVisits: Int?
    @State private var isLoadingGymVisits = false
    @State private var isPreparing = false
    @State private var errorMessage = ""

    private var selectedSummary: ProgressShareSummary {
        var selected = summary
        if !choices.workoutStats {
            selected = ProgressShareSummary(kicker: "MY TRAINING", headline: "PROGRESS IN MOTION.",
                message: "Keep showing up, one day at a time.", stats: [],
                weeklyCompleted: summary.weeklyCompleted, weeklyGoal: summary.weeklyGoal,
                caption: "Building consistency with Fitness With Benjamin.")
        }
        selected.stats = choices.workoutStats ? summary.stats.filter { $0.title != "WORKOUTS" } : []
        selected.badges = choices.badges ? summary.badges : []
        selected.workoutCount = choices.workoutCount ? summary.workoutCount : nil
        return selected
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                choices = ProgressShareChoices()
                gymVisits = nil
                errorMessage = ""
                showingChoices = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "square.and.arrow.up")
                    Text("CHOOSE WHAT TO SHARE")
                }
            }
            .buttonStyle(FWBSecondaryButtonStyle())
            .accessibilityIdentifier("progress.share")

            if !errorMessage.isEmpty {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.fwbRed)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: $showingChoices) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Your card is private until you tap Share. Choose what appears in the image and caption.")
                            .font(.subheadline).foregroundStyle(Color.fwbMuted)
                        Toggle("Workout details and stats", isOn: $choices.workoutStats)
                        Toggle("Weekly goal", isOn: $choices.weeklyGoal)
                        if !summary.badges.isEmpty { Toggle("Earned badges", isOn: $choices.badges) }
                        if summary.workoutCount != nil { Toggle("Total workouts", isOn: $choices.workoutCount) }
                        Toggle("Gym visit count", isOn: $choices.gymVisits)
                            .onChange(of: choices.gymVisits) { _, enabled in
                                if enabled && gymVisits == nil { Task { await loadGymVisits() } }
                            }
                        if isLoadingGymVisits { ProgressView("Loading gym visits…") }
                        if !errorMessage.isEmpty {
                            Text(errorMessage).font(.footnote).foregroundStyle(Color.fwbRed)
                        }
                        Text("CARD PREVIEW")
                            .font(.footnote.weight(.black)).foregroundStyle(Color.fwbLime)
                        GeometryReader { geometry in
                            ProgressSocialCard(summary: selectedSummary,
                                showsWeeklyGoal: choices.weeklyGoal,
                                gymVisits: choices.gymVisits ? gymVisits : nil)
                                .frame(width: 1080, height: 1080)
                                .scaleEffect(geometry.size.width / 1080, anchor: .topLeading)
                        }
                        .aspectRatio(1, contentMode: .fit)
                        Button {
                            prepareShareCard()
                        } label: {
                            if isPreparing { ProgressView() } else { Text("SHARE THIS CARD") }
                        }
                        .buttonStyle(FWBPrimaryButtonStyle())
                        .disabled(isPreparing || isLoadingGymVisits || choices.gymVisits && gymVisits == nil)
                        .accessibilityIdentifier("progress.share.confirm")
                    }
                    .padding(20)
                }
                .background(Color.fwbBackground)
                .navigationTitle("Share options")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingChoices = false }
                } }
            }
            .sheet(item: $activity) { activity in SystemShareSheet(items: activity.items) }
        }
    }

    @MainActor
    private func loadGymVisits() async {
        guard !isLoadingGymVisits else { return }
        isLoadingGymVisits = true
        defer { isLoadingGymVisits = false }
        do {
            let client = AppConfiguration.supabase
            guard let current = client.auth.currentUser, let email = current.email else {
                throw GymCheckInError.accountChanged
            }
            let verified = try await client.auth.user()
            guard verified.id == current.id, verified.email?.lowercased() == email.lowercased() else {
                throw GymCheckInError.accountChanged
            }
            let result = try await client.from("client_gym_checkins")
                .select("entry_date", head: true, count: .exact)
                .eq("client_email", value: email.lowercased())
                .execute()
            guard client.auth.currentUser?.id == current.id else { throw GymCheckInError.accountChanged }
            guard let count = result.count else { throw GymCheckInError.notConfirmed }
            gymVisits = count
            errorMessage = ""
        } catch {
            choices.gymVisits = false
            errorMessage = "Gym visits couldn’t be loaded. Try selecting them again."
        }
    }

    @MainActor
    private func prepareShareCard() {
        guard !isPreparing else { return }
        isPreparing = true
        errorMessage = ""

        let card = ProgressSocialCard(summary: selectedSummary,
            showsWeeklyGoal: choices.weeklyGoal,
            gymVisits: choices.gymVisits ? gymVisits : nil)
            .environment(\.colorScheme, .dark)
            .frame(width: 1080, height: 1080)
        let renderer = ImageRenderer(content: card)
        renderer.proposedSize = ProposedViewSize(width: 1080, height: 1080)
        renderer.scale = 1
        renderer.isOpaque = true

        defer { isPreparing = false }
        guard let image = renderer.uiImage else {
            errorMessage = "The share card couldn’t be created. Please try again."
            return
        }

        let caption = "Shared with Fitness With Benjamin."
        activity = ProgressShareActivity(items: [image, caption])
    }
}

struct ProgressSharePanel: View {
    let summary: ProgressShareSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SHARE YOUR PROGRESS")
                        .font(.footnote.weight(.black))
                        .tracking(1)
                        .foregroundStyle(Color.fwbLime)
                    Text("Celebrate the work")
                        .font(.title3.weight(.black))
                        .fontWidth(.condensed)
                        .foregroundStyle(Color.fwbWarmWhite)
                }

                Spacer()

                Image(systemName: "square.and.arrow.up")
                    .font(.title2.weight(.black))
                    .foregroundStyle(Color.fwbLime)
            }

            Text("Choose which milestones appear on your card, then preview it before sharing.")
                .font(.subheadline)
                .foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: false, vertical: true)

            ProgressShareButton(summary: summary)

            Label("Sharing is optional. Your email, nutrition, Apple Health data, and gym location stay off the card.", systemImage: "lock.fill")
                .font(.footnote)
                .foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .fwbCard()
    }
}

private struct ProgressSocialCard: View {
    let summary: ProgressShareSummary
    let showsWeeklyGoal: Bool
    let gymVisits: Int?

    // Exported progress cards intentionally use fixed canonical brand colors so
    // shared images look the same in light and dark system appearances.
    private let background = Color(red: 8 / 255, green: 10 / 255, blue: 8 / 255)
    private let card = Color(red: 23 / 255, green: 26 / 255, blue: 23 / 255)
    private let surface = Color(red: 36 / 255, green: 40 / 255, blue: 36 / 255)
    private let lime = Color(red: 157 / 255, green: 255 / 255, blue: 50 / 255)
    private let warmWhite = Color(red: 247 / 255, green: 248 / 255, blue: 244 / 255)
    private let muted = Color(red: 220 / 255, green: 222 / 255, blue: 215 / 255)

    var body: some View {
        ZStack {
            background

            VStack(alignment: .leading, spacing: 25) {
                header

                VStack(alignment: .leading, spacing: 20) {
                    Text(summary.kicker)
                        .font(.system(size: 28, weight: .black))
                        .tracking(4)
                        .foregroundStyle(lime)

                    Text(summary.headline)
                        .font(.system(size: 74, weight: .black))
                        .fontWidth(.condensed)
                        .foregroundStyle(warmWhite)
                        .lineSpacing(-8)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(summary.message)
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                let displayedStats = Array(summary.stats.prefix(3)) + (
                    summary.stats.contains(where: { $0.title == "WORKOUTS" }) ? [] :
                    (summary.workoutCount.map { [ProgressShareStat(title: "WORKOUTS", value: "\($0)")] } ?? [])
                )
                if !displayedStats.isEmpty {
                    HStack(spacing: 12) {
                    ForEach(displayedStats) { stat in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(stat.title)
                                .font(.system(size: 24, weight: .black))
                                .tracking(2)
                                .foregroundStyle(muted)
                            Text(stat.value)
                                .font(.system(size: 40, weight: .black))
                                .fontWidth(.condensed)
                                .foregroundStyle(warmWhite)
                                .lineLimit(1)
                                .minimumScaleFactor(0.65)
                        }
                        .padding(17)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
                        .background(surface)
                        .overlay { Rectangle().stroke(muted.opacity(0.38), lineWidth: 2) }
                    }
                    }
                }

                if showsWeeklyGoal { weeklyGoal }

                if !summary.badges.isEmpty {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("BADGES EARNED").foregroundStyle(lime)
                            .font(.system(size: 22, weight: .black)).tracking(2)
                        HStack(spacing: 12) {
                            ForEach(summary.badges, id: \.self) { badge in
                                Label(badge, systemImage: "seal.fill")
                                    .font(.system(size: 26, weight: .bold))
                                    .foregroundStyle(warmWhite)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(20).background(card)
                }

                if let gymVisits {
                    HStack {
                        Image(systemName: "figure.strengthtraining.traditional")
                        Text("GYM VISITS")
                        Spacer()
                        Text("\(gymVisits)")
                    }
                    .font(.system(size: 29, weight: .black))
                    .foregroundStyle(warmWhite)
                    .padding(20).background(card)
                }

                Spacer(minLength: 0)

                HStack {
                    Text("FITNESS WITH BENJAMIN")
                        .font(.system(size: 24, weight: .black))
                        .tracking(3)
                        .foregroundStyle(warmWhite)
                    Spacer()
                    Text("FWB TRAINING")
                        .font(.system(size: 24, weight: .black))
                        .foregroundStyle(lime)
                }
            }
            .padding(48)
        }
    }

    private var header: some View {
        HStack(spacing: 20) {
            ZStack {
                Circle().fill(lime)
                Text("FWB")
                    .font(.system(size: 28, weight: .black))
                    .fontWidth(.condensed)
                    .foregroundStyle(Color.black)
            }
            .frame(width: 82, height: 82)

            VStack(alignment: .leading, spacing: 4) {
                Text("MY PROGRESS")
                    .font(.system(size: 30, weight: .black))
                    .foregroundStyle(warmWhite)
                Text("BUILT ONE WORKOUT AT A TIME")
                    .font(.system(size: 21, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(muted)
            }

            Spacer()

            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 54, weight: .black))
                .foregroundStyle(lime)
        }
    }

    private var weeklyGoal: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("WEEKLY GOAL")
                        .font(.system(size: 24, weight: .black))
                        .tracking(2)
                        .foregroundStyle(lime)
                    Text(summary.weeklyCompleted >= max(summary.weeklyGoal, 1) ? "GOAL COMPLETE" : "KEEP BUILDING")
                        .font(.system(size: 34, weight: .black))
                        .fontWidth(.condensed)
                        .foregroundStyle(warmWhite)
                }
                Spacer()
                Text("\(min(summary.weeklyCompleted, max(summary.weeklyGoal, 1)))/\(max(summary.weeklyGoal, 1))")
                    .font(.system(size: 48, weight: .black))
                    .foregroundStyle(lime)
            }

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Rectangle().fill(surface)
                    Rectangle()
                        .fill(lime)
                        .frame(width: geometry.size.width * weeklyProgress)
                }
            }
            .frame(height: 16)
        }
        .padding(28)
        .background(card)
        .overlay { Rectangle().stroke(muted.opacity(0.38), lineWidth: 2) }
    }

    private var weeklyProgress: Double {
        min(Double(summary.weeklyCompleted) / Double(max(summary.weeklyGoal, 1)), 1)
    }
}

private struct SystemShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

#if DEBUG
struct ProgressShareAuditView: View {
    private let summary: ProgressShareSummary = {
        var value = ProgressShareSummary(
            kicker: "CUSTOM WORKOUT", headline: "LOOK AT YOU GO!",
            message: "Another step forward. Celebrate your effort, then recover well.",
            stats: [ProgressShareStat(title: "TIME", value: "84 min"),
                    ProgressShareStat(title: "SETS", value: "23"),
                    ProgressShareStat(title: "VOLUME", value: "35825 lb")],
            weeklyCompleted: 1, weeklyGoal: 3, caption: "")
        value.badges = ["First workout", "10 workouts"]
        value.workoutCount = 10
        return value
    }()

    var body: some View {
        ScrollView {
            GeometryReader { geometry in
                ProgressSocialCard(summary: summary, showsWeeklyGoal: true, gymVisits: 24)
                    .frame(width: 1080, height: 1080)
                    .scaleEffect(geometry.size.width / 1080, anchor: .topLeading)
            }
            .aspectRatio(1, contentMode: .fit)
            .padding(12)
        }
        .background(Color.fwbBackground)
    }
}
#endif
