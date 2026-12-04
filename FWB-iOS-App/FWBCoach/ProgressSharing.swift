import SwiftUI
import UIKit
import Supabase
import UniformTypeIdentifiers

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
    var exercises: [ProgressShareExercise] = []
    var workoutTitle: String? = nil
    var gymName: String? = nil
    var workoutDate: String? = nil
    var workoutFormat: WorkoutShareFormat? = nil
    var showsExerciseSets = true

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
            caption: "\(celebration.headline) \(celebration.workoutTitle) complete with \(FWBBrand.productName)."
        )
        summary.badges = celebration.progress?.badges.filter(\.unlocked)
            .sorted { ($0.earnedOn ?? "") > ($1.earnedOn ?? "") }
            .prefix(2).map(\.title) ?? []
        summary.workoutCount = celebration.progress?.workoutCount
        summary.exercises = celebration.shareExercises
        summary.workoutTitle = celebration.workoutTitle.fwbWorkoutDisplayTitle
        summary.gymName = celebration.gymName
        summary.workoutDate = WorkoutHistoryFormat.date(celebration.entryDate)
        summary.workoutFormat = celebration.shareFormat
        return summary
    }

    static func savedWorkout(_ session: WorkoutHistorySession, exercises: [ProgressShareExercise]) -> Self {
        let title = session.workoutTitle.fwbWorkoutDisplayTitle
        var stats = [ProgressShareStat(title: "DURATION", value: session.workoutDurationLabel ?? "—")]
        if session.isCardioOnly {
            if session.totalCardioDistance > 0 {
                stats.append(.init(title: "DISTANCE", value: "\(WorkoutHistoryFormat.number(session.totalCardioDistance)) mi"))
            }
            if session.totalCardioCalories > 0 {
                stats.append(.init(title: "CALORIES", value: WorkoutHistoryFormat.number(session.totalCardioCalories)))
            }
        } else {
            stats.append(.init(title: "SETS", value: session.totalSets.formatted()))
            stats.append(.init(title: "VOLUME", value: "\(session.totalVolume.formatted(.number.precision(.fractionLength(0...1)))) lb"))
        }
        return Self(kicker: "WORKOUT LOG", headline: title, message: "",
                    stats: stats, weeklyCompleted: 0, weeklyGoal: 0, caption: "Shared with \(FWBBrand.productName).",
                    exercises: exercises, workoutTitle: title, gymName: WorkoutGym.cleaned(session.gymName),
                    workoutDate: WorkoutHistoryFormat.date(session.entryDate),
                    workoutFormat: session.isCardioOnly ? .cardio : nil)
    }

    var workoutContentOptions: [WorkoutShareContent] {
        WorkoutShareContent.allCases.filter { $0 != .gymOnly || gymName != nil }
    }

    func selectingWorkoutContent(_ content: WorkoutShareContent) -> Self {
        if content == .everything { return self }

        let headline: String
        switch content {
        case .gymOnly: headline = gymName ?? "Gym"
        case .statsOnly: headline = "Workout Stats"
        case .workoutOnly, .everything: headline = workoutTitle ?? self.headline
        }
        return Self(kicker: content == .gymOnly ? "GYM" : "", headline: headline, message: "",
                    stats: content == .statsOnly ? stats : [], weeklyCompleted: 0, weeklyGoal: 0,
                    caption: "Shared with \(FWBBrand.productName).",
                    exercises: content == .workoutOnly ? exercises : [],
                    workoutDate: content.includesWorkout ? workoutDate : nil,
                    workoutFormat: content.includesWorkout ? workoutFormat : nil,
                    showsExerciseSets: false)
    }
}

enum WorkoutShareContent: String, CaseIterable {
    case gymOnly, statsOnly, workoutOnly, everything

    var includesWorkout: Bool { self == .workoutOnly || self == .everything }

    var title: String {
        switch self {
        case .gymOnly: "Gym only"
        case .statsOnly: "Stats only"
        case .workoutOnly: "Workout only"
        case .everything: "Everything"
        }
    }
}

enum WorkoutShareFormat: CaseIterable, Hashable {
    case straightSets, superset, circuit, mobility, cardio

    var title: String {
        switch self {
        case .straightSets: CustomWorkoutFormat.single.title
        case .superset: CustomWorkoutFormat.superset.title
        case .circuit: CustomWorkoutFormat.circuit.title
        case .mobility: "Mobility"
        case .cardio: "Cardio"
        }
    }
}

private struct ProgressShareChoices {
    var workoutStats = false
    var weeklyGoal = false
    var badges = false
    var gymVisits = false
    var workoutCount = false
}

private enum ProgressShareBackground: String, CaseIterable {
    case transparent, charcoal, black, white

    var title: String { rawValue.capitalized }

    var fill: Color {
        switch self {
        case .transparent: .clear
        case .charcoal: .fwbCanvas
        case .black: .black
        case .white: .white
        }
    }
}

private extension View {
    @ViewBuilder
    func progressShareSection(background: ProgressShareBackground) -> some View {
        if background == .transparent {
            self
        } else {
            fwbCardSurface(cornerRadius: 14)
        }
    }
}

struct ProgressShareStat: Identifiable {
    let title: String
    let value: String

    var id: String { title }
}

struct ProgressShareExercise: Identifiable {
    let id: String
    let name: String
    let sets: Int

    var setLabel: String { sets == 1 ? "1 set" : "\(sets.formatted()) sets" }

    static func rows(from exercises: [WorkoutHistoryExercise]) -> [Self] {
        exercises.compactMap { exercise in
            let sets = exercise.records.filter { !$0.isWarmUp }.count
            return sets > 0 ? Self(id: exercise.id, name: exercise.name, sets: sets) : nil
        }
    }
}

private struct ProgressShareActivity: Identifiable {
    let id = UUID()
    let png: Data
    let caption: String

    @MainActor
    var configuration: UIActivityItemsConfiguration {
        let data = png
        let image = NSItemProvider()
        image.suggestedName = "GRUNTR Progress"
        image.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
            completion(data, nil)
            return nil
        }
        let text = NSItemProvider(object: caption as NSString)
        return UIActivityItemsConfiguration(itemProviders: [image, text])
    }
}

struct ProgressShareButton: View {
    let summary: ProgressShareSummary

    @State private var showingChoices = false

    var body: some View {
        Button { showingChoices = true } label: {
            Label("CHOOSE WHAT TO SHARE", systemImage: "square.and.arrow.up")
        }
        .buttonStyle(FWBSecondaryButtonStyle())
        .accessibilityIdentifier("progress.share")
        .sheet(isPresented: $showingChoices) { ProgressShareOptions(summary: summary) }
    }
}

struct ProgressShareOptions: View {
    let summary: ProgressShareSummary
    let isSavedWorkout: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var activity: ProgressShareActivity?
    @State private var choices = ProgressShareChoices()
    @State private var workoutContent: WorkoutShareContent = .workoutOnly
    @State private var workoutFormat: WorkoutShareFormat?
    @State private var background: ProgressShareBackground = .transparent
    @State private var textColor: Color?
    @State private var gymVisits: Int?
    @State private var isLoadingGymVisits = false
    @State private var isPreparing = false
    @State private var errorMessage = ""

    init(summary: ProgressShareSummary, isSavedWorkout: Bool = false) {
        self.summary = summary
        self.isSavedWorkout = isSavedWorkout
    }

    private var sharesWorkout: Bool { summary.workoutTitle != nil }

    private var showsProgressChoices: Bool {
        !isSavedWorkout && (!sharesWorkout || workoutContent == .everything)
    }

    private var includesGymVisits: Bool {
        showsProgressChoices && choices.gymVisits
    }

    private var selectedSummary: ProgressShareSummary {
        var selected = summary
        if sharesWorkout {
            selected = summary.selectingWorkoutContent(workoutContent)
            if workoutContent.includesWorkout {
                selected.workoutFormat = summary.workoutFormat ?? workoutFormat
            }
        } else if !choices.workoutStats {
            selected = ProgressShareSummary(kicker: "MY TRAINING", headline: "PROGRESS IN MOTION.",
                message: "Keep showing up, one day at a time.", stats: [],
                weeklyCompleted: summary.weeklyCompleted, weeklyGoal: summary.weeklyGoal,
                caption: "Building consistency with \(FWBBrand.productName).")
        }
        selected.stats.removeAll { $0.title == "WORKOUTS" }
        selected.badges = showsProgressChoices && choices.badges ? summary.badges : []
        selected.workoutCount = showsProgressChoices && choices.workoutCount ? summary.workoutCount : nil
        return selected
    }

    private var card: ProgressSocialCard {
        ProgressSocialCard(summary: selectedSummary, showsWeeklyGoal: showsProgressChoices && choices.weeklyGoal,
                           gymVisits: includesGymVisits ? gymVisits : nil, background: background,
                           textColor: textColor)
    }

    private var textColorSelection: Binding<Color> {
        Binding(
            get: { textColor ?? (background == .white ? .black : .white) },
            set: { textColor = $0 }
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Your card is private until you share it.")
                        .font(FWBFont.subheadline).foregroundStyle(Color.fwbMuted)
                    if sharesWorkout {
                        workoutChoices
                    } else {
                        Toggle("Workout details and stats", isOn: $choices.workoutStats)
                    }
                    if showsProgressChoices { progressChoices }
                    if showsProgressChoices && !errorMessage.isEmpty {
                        Text(errorMessage).font(FWBFont.footnote).foregroundStyle(Color.fwbRed)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("BACKGROUND")
                            .font(FWBFont.footnote.weight(.black)).foregroundStyle(Color.fwbLime)
                            .accessibilityHidden(true)
                        Picker("Background", selection: $background) {
                            ForEach(ProgressShareBackground.allCases, id: \.self) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("progress.share.background")
                    }
                    HStack {
                        Text("Text color").accessibilityHidden(true)
                        Spacer()
                        ColorPicker("Text color", selection: textColorSelection, supportsOpacity: false)
                            .labelsHidden()
                            .accessibilityIdentifier("progress.share.textColor")
                    }
                    if textColor != nil {
                        Button("Reset text color") { textColor = nil }
                            .font(FWBFont.footnote)
                    }
                    Text("CARD PREVIEW")
                        .font(FWBFont.footnote.weight(.black)).foregroundStyle(Color.fwbLime)
                    ProgressSocialCardPreview(card: card)
                    Button {
                        prepareShareCard()
                    } label: {
                        if isPreparing { ProgressView() } else { Text("SHARE THIS CARD") }
                    }
                    .buttonStyle(FWBPrimaryButtonStyle())
                    .disabled(isPreparing || (includesGymVisits && gymVisits == nil))
                    .accessibilityIdentifier("progress.share.confirm")
                }
                .padding(20)
            }
            .background(Color.fwbBackground)
            .navigationTitle(sharesWorkout ? "Share workout card" : "Share options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            } }
        }
        .sheet(item: $activity) { activity in SystemShareSheet(activity: activity) }
    }

    @ViewBuilder
    private var workoutChoices: some View {
        HStack {
            Text("Include").accessibilityHidden(true)
            Spacer()
            Picker("Include", selection: $workoutContent) {
                ForEach(summary.workoutContentOptions, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .accessibilityIdentifier("progress.share.content")
        }
        if workoutContent.includesWorkout && summary.workoutFormat == nil {
            HStack {
                Text("Workout format").accessibilityHidden(true)
                Spacer()
                Picker("Workout format", selection: $workoutFormat) {
                    Text("Not set").tag(nil as WorkoutShareFormat?)
                    ForEach(WorkoutShareFormat.allCases, id: \.self) { format in
                        Text(format.title).tag(Optional(format))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .accessibilityIdentifier("progress.share.format")
            }
        }
    }

    @ViewBuilder
    private var progressChoices: some View {
        Toggle("Weekly goal", isOn: $choices.weeklyGoal)
        if !summary.badges.isEmpty { Toggle("Earned badges", isOn: $choices.badges) }
        if summary.workoutCount != nil { Toggle("Total workouts", isOn: $choices.workoutCount) }
        Toggle("Gym visit count", isOn: $choices.gymVisits)
            .onChange(of: choices.gymVisits) { _, enabled in
                if enabled && gymVisits == nil { Task { await loadGymVisits() } }
            }
        if isLoadingGymVisits { ProgressView("Loading gym visits…") }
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

        defer { isPreparing = false }
        guard let png = card.pngData() else {
            errorMessage = "The share card couldn’t be created. Please try again."
            return
        }

        let caption = "Shared with \(FWBBrand.productName)."
        activity = ProgressShareActivity(png: png, caption: caption)
    }
}

struct ProgressSharePanel: View {
    let summary: ProgressShareSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SHARE YOUR PROGRESS")
                        .font(FWBFont.footnote.weight(.black))
                        .tracking(1)
                        .foregroundStyle(Color.fwbLime)
                    Text("Celebrate the work")
                        .font(FWBFont.title3.weight(.black))
                        .foregroundStyle(Color.fwbWarmWhite)
                }

                Spacer()

                Image(systemName: "square.and.arrow.up")
                    .font(FWBFont.title2.weight(.black))
                    .foregroundStyle(Color.fwbLime)
            }

            Text(summary.workoutTitle == nil
                 ? "Choose which milestones appear on your card, then preview it before sharing."
                 : "Choose what to include in your workout card, then preview it before sharing.")
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: false, vertical: true)

            ProgressShareButton(summary: summary)

            Label("Sharing is optional. Your email, nutrition, and Apple Health data stay off the card.", systemImage: "lock.fill")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .fwbCard()
    }
}

private struct ProgressSocialCardPreview: View {
    let card: ProgressSocialCard

    private var checkerboardShade: Double {
        guard let color = card.textColor else { return 0.18 }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: nil) else { return 0.18 }
        let brightness = (red * 0.299) + (green * 0.587) + (blue * 0.114)
        return brightness < 0.5 ? 0.78 : 0.18
    }

    var body: some View {
        GeometryReader { geometry in
            card.canvas
                .scaleEffect(geometry.size.width / ProgressSocialCard.side, anchor: .topLeading)
        }
        .aspectRatio(1, contentMode: .fit)
        .background {
            if card.background == .transparent {
                Canvas { context, size in
                    let tile: CGFloat = 12
                    let rows = Int(ceil(size.height / tile))
                    let columns = Int(ceil(size.width / tile))
                    var squares = Path()
                    for row in 0..<rows {
                        for column in stride(from: row % 2, to: columns, by: 2) {
                            squares.addRect(CGRect(x: CGFloat(column) * tile, y: CGFloat(row) * tile,
                                                   width: tile, height: tile))
                        }
                    }
                    context.fill(squares, with: .color(Color(white: checkerboardShade + 0.07)))
                }
                .background(Color(white: checkerboardShade))
                .accessibilityHidden(true)
            }
        }
    }
}

private struct ProgressSocialCard: View {
    static let side: CGFloat = 1080

    let summary: ProgressShareSummary
    let showsWeeklyGoal: Bool
    let gymVisits: Int?
    let background: ProgressShareBackground
    let textColor: Color?

    private var primaryText: Color { textColor ?? .fwbInk }
    private var secondaryText: Color { textColor ?? .fwbTextMuted }
    private var accentText: Color { textColor ?? .fwbFocus }

    private var workoutMetadata: String {
        [summary.workoutDate, summary.workoutFormat?.title].compactMap { $0 }.joined(separator: " · ")
    }

    var canvas: some View {
        self
            .environment(\.dynamicTypeSize, .large)
            .frame(width: Self.side, height: Self.side)
            .background(background.fill)
            .environment(\.colorScheme, background == .white ? .light : .dark)
    }

    @MainActor
    func pngData() -> Data? {
        let renderer = ImageRenderer(content: canvas)
        renderer.isOpaque = background != .transparent
        return renderer.uiImage?.pngData()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 25) {
            header

            VStack(alignment: .leading, spacing: 20) {
                if !summary.kicker.isEmpty {
                    Text(summary.kicker)
                        .font(FWBFont.sized(28).weight(.black))
                        .tracking(4)
                        .foregroundStyle(accentText)
                }

                Text(summary.headline)
                    .font(FWBFont.sized(74).weight(.black))
                    .foregroundStyle(primaryText)
                    .lineSpacing(-8)
                    .lineLimit(2)
                    .minimumScaleFactor(0.55)
                    .fixedSize(horizontal: false, vertical: true)

                if !workoutMetadata.isEmpty {
                    Text(workoutMetadata)
                        .font(FWBFont.sized(30).weight(.semibold))
                        .foregroundStyle(secondaryText)
                }
                if !summary.message.isEmpty {
                    Text(summary.message)
                        .font(FWBFont.sized(30).weight(.semibold))
                        .foregroundStyle(secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let gymName = summary.gymName {
                    Label(gymName, systemImage: "mappin.and.ellipse")
                        .font(FWBFont.sized(30).weight(.semibold))
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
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
                                .font(FWBFont.sized(24).weight(.black))
                                .tracking(2)
                                .foregroundStyle(secondaryText)
                            Text(stat.value)
                                .font(FWBFont.sized(40).weight(.black))
                                .foregroundStyle(primaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.65)
                        }
                        .padding(17)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
                        .progressShareSection(background: background)
                    }
                }
            }

            if !summary.exercises.isEmpty { workoutExercises }

            if showsWeeklyGoal { weeklyGoal }

            if !summary.badges.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Text("BADGES EARNED").foregroundStyle(accentText)
                        .font(FWBFont.sized(22).weight(.black)).tracking(2)
                    HStack(spacing: 12) {
                        ForEach(summary.badges, id: \.self) { badge in
                            Label(badge, systemImage: "seal.fill")
                                .font(FWBFont.sized(26).weight(.bold))
                                .foregroundStyle(primaryText)
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(20)
                .progressShareSection(background: background)
            }

            if let gymVisits {
                HStack {
                    Image(systemName: "figure.strengthtraining.traditional")
                    Text("GYM VISITS")
                    Spacer()
                    Text("\(gymVisits)")
                }
                .font(FWBFont.sized(29).weight(.black))
                .foregroundStyle(primaryText)
                .padding(20)
                .progressShareSection(background: background)
            }

            Spacer(minLength: 0)

            HStack {
                Text(FWBBrand.productName)
                    .font(FWBFont.sized(24).weight(.black))
                    .tracking(3)
                    .foregroundStyle(accentText)
                Spacer()
            }
        }
        .padding(48)
    }

    private var header: some View {
        HStack(spacing: 20) {
            FWBMark(size: 82, assetName: background == .transparent ? "LaunchPulseMark" : "BrandMark")
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("MY PROGRESS")
                    .font(FWBFont.sized(30).weight(.black))
                    .foregroundStyle(primaryText)
                Text(FWBBrand.promise.uppercased())
                    .font(FWBFont.sized(21).weight(.bold))
                    .tracking(1.4)
                    .foregroundStyle(secondaryText)
            }

            Spacer()

            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 54, weight: .black))
                .foregroundStyle(accentText)
        }
    }

    private var workoutExercises: some View {
        let milestoneRows = (showsWeeklyGoal ? 3 : 0) + (summary.badges.isEmpty ? 0 : 2) + (gymVisits == nil ? 0 : 1)
        let exerciseRows = summary.stats.isEmpty ? 12 : 6
        let displayed = summary.exercises.prefix(max(1, exerciseRows - milestoneRows))
        return VStack(alignment: .leading, spacing: 8) {
            Text("EXERCISES")
                .font(FWBFont.sized(22).weight(.black)).tracking(2)
                .foregroundStyle(accentText)
            ForEach(displayed) { exercise in
                HStack(spacing: 16) {
                    Text(exercise.name)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if summary.showsExerciseSets {
                        Text(exercise.setLabel)
                            .foregroundStyle(secondaryText)
                            .fixedSize()
                    }
                }
                .font(FWBFont.sized(26).weight(.semibold))
                .foregroundStyle(primaryText)
            }
            let remaining = summary.exercises.count - displayed.count
            if remaining > 0 {
                Text("+\(remaining.formatted()) more")
                    .font(FWBFont.sized(22).weight(.semibold)).foregroundStyle(secondaryText)
            }
        }
        .padding(20)
        .progressShareSection(background: background)
    }

    private var weeklyGoal: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("WEEKLY GOAL")
                        .font(FWBFont.sized(24).weight(.black))
                        .tracking(2)
                        .foregroundStyle(accentText)
                    Text(summary.weeklyCompleted >= max(summary.weeklyGoal, 1) ? "GOAL COMPLETE" : "KEEP BUILDING")
                        .font(FWBFont.sized(34).weight(.black))
                        .foregroundStyle(primaryText)
                }
                Spacer()
                Text("\(min(summary.weeklyCompleted, max(summary.weeklyGoal, 1)))/\(max(summary.weeklyGoal, 1))")
                    .font(FWBFont.sized(48).weight(.black))
                    .foregroundStyle(accentText)
            }

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(background == .transparent ? Color.clear : Color.fwbLine)
                    Capsule()
                        .fill(Color.fwbAccentFill)
                        .frame(width: geometry.size.width * weeklyProgress)
                }
            }
            .frame(height: 16)
        }
        .padding(28)
        .progressShareSection(background: background)
    }

    private var weeklyProgress: Double {
        min(Double(summary.weeklyCompleted) / Double(max(summary.weeklyGoal, 1)), 1)
    }
}

private struct SystemShareSheet: UIViewControllerRepresentable {
    let activity: ProgressShareActivity

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItemsConfiguration: activity.configuration)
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

    private var isSavedWorkout: Bool {
        ProcessInfo.processInfo.arguments.contains("--saved-workout-share-audit")
    }

    private var card: ProgressSocialCard {
        let arguments = ProcessInfo.processInfo.arguments
        let background = ProgressShareBackground.allCases.first { arguments.contains("--share-background-\($0.rawValue)") }
            ?? .transparent
        let textColor: Color? = arguments.contains("--share-text-black") ? .black : nil
        guard isSavedWorkout else {
            return ProgressSocialCard(summary: summary, showsWeeklyGoal: true, gymVisits: 24,
                                      background: background, textColor: textColor)
        }
        let title = "Full Body Workout"
        let day = "2026-12-01"
        let gymName = arguments.contains("--share-no-gym") ? nil : "Club Studio"
        let names = ["Hack Squat (45-Degree Lean Forward)", "Glute Drive Machine", "Seated Leg Curl",
                     "Leg Extension", "Hip Adduction Machine", "Standing Calf Raise", "Push-Up"]
        let records = names.enumerated().flatMap { index, name in
            (1...3).map { set in
                WorkoutHistoryRecord(entryDate: day, workoutTitle: title, exerciseCode: "A\(index)",
                    exerciseName: name, gymName: gymName, exerciseOrder: index, setNumber: set, weightUsed: 100,
                    reps: 10, notes: nil, setType: .working, workoutDurationSeconds: 3290)
            }
        }
        let session = WorkoutHistorySession(entryDate: day, workoutTitle: title, records: records)
        return ProgressSocialCard(summary: .savedWorkout(session, exercises: ProgressShareExercise.rows(from: session.exercises)),
                                  showsWeeklyGoal: false, gymVisits: nil, background: background, textColor: textColor)
    }

    @ViewBuilder
    var body: some View {
        if ProcessInfo.processInfo.arguments.contains("--share-options-audit") {
            ProgressShareOptions(summary: card.summary, isSavedWorkout: isSavedWorkout)
        } else {
            ScrollView {
                ProgressSocialCardPreview(card: card).padding(12)
            }
            .background(Color.fwbBackground)
            .task {
                guard ProcessInfo.processInfo.arguments.contains("--export-progress-share-audit"),
                      let png = card.pngData() else { return }
                let provider = ProgressShareActivity(png: png, caption: "").configuration.itemProvidersForActivityItemsConfiguration[0]
                _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { data, _ in
                    assert(data == png)
                    let destination = URL.temporaryDirectory.appending(path: "GRUNTR-Share-Audit.png")
                    try? data?.write(to: destination, options: .atomic)
                }
            }
        }
    }
}
#endif
