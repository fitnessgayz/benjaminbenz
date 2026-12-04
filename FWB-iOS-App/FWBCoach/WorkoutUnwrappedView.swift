import Charts
import CoreTransferable
import Supabase
import SwiftUI
import UniformTypeIdentifiers

private struct WorkoutUnwrappedSummary: Decodable {
    struct Sample<Value: Decodable>: Decodable {
        let key: String
        let value: Value

        init(from decoder: Decoder) throws {
            var pair = try decoder.unkeyedContainer()
            key = try pair.decode(String.self)
            value = try pair.decode(Value.self)
        }

        var date: Date? {
            try? Date(key, strategy: .iso8601.year().month().day().dateSeparator(.dash))
        }
    }

    struct Progress: Decodable {
        let name: String
        let reps: Double
        let gain: Double
        let points: [Sample<Double>]
    }

    let name: String
    let start: String
    let end: String
    let workouts: Int
    let days: Int
    let streak: Int
    let sets: Int
    let reps: Double
    let volume: Double
    let percentile: Int?
    let cohortSize: Int?
    let months: [Sample<Int>]
    let lifts: [Sample<Int>]
    let progress: Progress?

    var dateRange: String {
        [start, end].map { day in
            let date = try? Date(day, strategy: .iso8601.year().month().day().dateSeparator(.dash))
            return date?.formatted(Date.FormatStyle(timeZone: .gmt).month(.abbreviated).day().year()) ?? day
        }.joined(separator: " – ")
    }

    var streakLabel: String { streak == 1 ? "1 week" : "\(streak.formatted()) weeks" }
    var volumeLabel: String { "\(volume.formatted(.number.precision(.fractionLength(0)))) lb" }

    var volumeComparison: String? {
        guard volume > 0 else { return nil }
        let whales = volume / 330_000
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
        if whales < 0.1 { return "\((whales * 100).formatted(format))% of one blue whale" }
        if (0.95...1.05).contains(whales) { return "About 1 blue whale" }
        if whales > 1.9 && whales < 2 { return "Almost 2 blue whales" }
        return "About \(whales.formatted(format)) blue whales"
    }
}

struct WorkoutUnwrappedView: View {
    private enum LoadState {
        case loading, unavailable, failed
        case loaded(WorkoutUnwrappedSummary)
    }

    private struct RecapRow: Decodable {
        let summary: WorkoutUnwrappedSummary
    }

    let account: SignedInAccount
    @State private var state = LoadState.loading
    @State private var retry = 0

    var body: some View {
        Group {
            switch state {
            case .loading:
                SwiftUI.ProgressView("Loading your recap…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unavailable:
                FWBEmptyState(icon: "trophy", title: "Recap unavailable",
                              message: "Workout Unwrapped isn’t available for this account.")
            case .failed:
                VStack(spacing: 16) {
                    FWBEmptyState(icon: "wifi.exclamationmark", title: "Couldn’t load your recap",
                                  message: "Try again to load Workout Unwrapped.")
                    Button("Try again") { retry += 1 }
                        .buttonStyle(.borderedProminent)
                }
            case .loaded(let recap):
                WorkoutUnwrappedStory(recap: recap)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, FWBLayout.pagePadding)
        .foregroundStyle(Color.fwbInk)
        .tint(Color.fwbActionTint)
        .background(Color.fwbBackground.ignoresSafeArea())
        .fwbInlinePageTitle(Text("Workout Unwrapped"))
        .task(id: retry) { await load() }
    }

    @MainActor
    private func load() async {
        state = .loading
        let client = AppConfiguration.supabase
        guard !account.isCoach, client.auth.currentUser?.id == account.id else {
            state = .unavailable
            return
        }
        do {
            let rows: [RecapRow] = try await client.from("client_workout_unwrapped")
                .select("summary")
                .eq("campaign_id", value: "2026-12")
                .eq("user_id", value: account.id.uuidString.lowercased())
                .limit(1)
                .execute()
                .value
            try Task.checkCancellation()
            guard client.auth.currentUser?.id == account.id else {
                state = .unavailable
                return
            }
            state = rows.first.map { .loaded($0.summary) } ?? .unavailable
        } catch {
            guard !Task.isCancelled else { return }
            state = client.auth.currentUser?.id == account.id ? .failed : .unavailable
        }
    }
}

private struct WorkoutUnwrappedStory: View {
    private enum Card: Int, CaseIterable {
        case cover, volume, consistency, lifts, progress, share

        var title: String {
            switch self {
            case .cover: "Your recap"
            case .volume: "Total lifted"
            case .consistency: "Consistency"
            case .lifts: "Most-logged lifts"
            case .progress: "Progress"
            case .share: "Share recap"
            }
        }
    }

    let recap: WorkoutUnwrappedSummary
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var current = Card.cover
    @State private var answer: String?
    @AccessibilityFocusState private var headingFocused: Bool

    private var rankedMonths: [WorkoutUnwrappedSummary.Sample<Int>] {
        recap.months.sorted { $0.value > $1.value }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 5) {
                ForEach(Card.allCases, id: \.self) { card in
                    Button { show(card) } label: {
                        Capsule()
                            .fill(card == current ? Color.fwbActionTint : Color.fwbBorder)
                            .overlay {
                                if card == current { Capsule().strokeBorder(Color.fwbInk, lineWidth: 1) }
                            }
                            .frame(height: 5)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(card.title), card \(card.rawValue + 1) of \(Card.allCases.count)")
                    .accessibilityAddTraits(card == current ? .isSelected : [])
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(current.title)
                        .font(FWBFont.largeTitle.weight(.heavy))
                        .fwbPageTitleHighlight()
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($headingFocused)
                    cardContent
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
                .background(Color.fwbSurfaceRaised, in: RoundedRectangle(cornerRadius: 22))
                .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Color.fwbBorder) }
                .id(current)

                let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    if let previous = Card(rawValue: current.rawValue - 1) {
                        Button("Previous") { show(previous) }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .buttonStyle(.bordered)
                    }
                    Button(current == .cover ? "Start recap" : current == .share ? "Replay" : "Next") {
                        if current == .share { answer = nil }
                        show(Card(rawValue: current.rawValue + 1) ?? .cover)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("workoutUnwrapped.next")
                }
                .padding(.vertical, 12)
            }
            .defaultScrollAnchor(.top)
            .id(current)
            .observesClientTabDockScroll()
        }
        .onChange(of: current) { _, _ in headingFocused = true }
    }

    private func show(_ card: Card) { current = card }

    @ViewBuilder
    private var cardContent: some View {
        switch current {
        case .cover:
            Image("LaunchPulseMark")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 64, height: 64)
                .foregroundStyle(Color.fwbActionTint)
                .accessibilityHidden(true)
            stat(recap.name, "Your lifetime training on GRUNTR")
            Text(recap.dateRange).foregroundStyle(Color.fwbTextMuted)
        case .volume:
            stat(recap.volumeLabel, "Total lifetime lifting volume")
            if let comparison = recap.volumeComparison { Text(comparison) }
            if let percentile = recap.percentile, let cohort = recap.cohortSize {
                stat(percentile.formatted(.number), "Percentile among \(cohort.formatted()) eligible GRUNTR members")
            } else {
                Text("A percentile requires logged lifting volume and a comparison group.")
                    .foregroundStyle(Color.fwbTextMuted)
            }
        case .consistency:
            stat(recap.streakLabel, "Longest weekly workout streak")
            LabeledContent("Workouts", value: recap.workouts.formatted())
            LabeledContent("Training days", value: recap.days.formatted())
            monthlyActivity
        case .lifts:
            LabeledContent("Strength sets", value: recap.sets.formatted())
            LabeledContent("Reps", value: recap.reps.formatted(.number.precision(.fractionLength(0...1))))
            ForEach(recap.lifts, id: \.key) { lift in
                VStack(alignment: .leading, spacing: 5) {
                    LabeledContent(lift.key.fwbTitleCased, value: lift.value == 1 ? "1 workout" : "\(lift.value.formatted()) workouts")
                    SwiftUI.ProgressView(value: Double(lift.value), total: Double(max(1, recap.lifts.first?.value ?? 0)))
                        .accessibilityHidden(true)
                }
            }
            if recap.lifts.isEmpty { Text("Add working sets to see your most-logged lifts.") }
        case .progress:
            if let progress = recap.progress {
                let reps = progress.reps.formatted(.number.precision(.fractionLength(0...1)))
                stat("+\(progress.gain.formatted(.number.precision(.fractionLength(0...1)))) lb",
                     "From first to best at \(reps) reps")
                Text(progress.name.fwbTitleCased).font(FWBFont.headline.weight(.bold))
                Chart {
                    ForEach(progress.points, id: \.key) { point in
                        if let date = point.date {
                            LineMark(x: .value("Date", date), y: .value("Pounds", point.value))
                                .foregroundStyle(Color.fwbActionTint)
                            PointMark(x: .value("Date", date), y: .value("Pounds", point.value))
                                .foregroundStyle(Color.fwbActionTint)
                        }
                    }
                }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                .environment(\.timeZone, .gmt)
                .frame(minHeight: 160)
                .accessibilityLabel("Lifting progress in pounds")
            } else {
                stat(recap.streakLabel, "You kept showing up. This was your longest streak of weeks with a completed workout.")
            }
        case .share:
            Text(FWBBrand.promise).font(FWBFont.title2.weight(.bold))
            Text("Create an image of your training highlights to share from your iPhone.")
                .foregroundStyle(Color.fwbTextMuted)
            WorkoutUnwrappedShareButton(recap: recap)
        }
    }

    @ViewBuilder
    private var monthlyActivity: some View {
        if answer == nil, rankedMonths.count > 1, rankedMonths[0].value > rankedMonths[1].value {
            Text("Which month had the most workouts?").font(FWBFont.headline.weight(.bold))
            ForEach(rankedMonths.prefix(3).sorted { $0.key < $1.key }, id: \.key) { month in
                Button(monthLabel(month)) {
                    guard let winner = rankedMonths.first else { return }
                    let prefix = month.key == winner.key ? "You got it. " : ""
                    answer = "\(prefix)\(monthLabel(winner)) led with \(winner.value.formatted()) workouts."
                    if let answer { AccessibilityNotification.Announcement(answer).post() }
                }
                .buttonStyle(.bordered)
            }
        } else if !recap.months.isEmpty {
            Text(answer ?? "Workouts by month").font(FWBFont.headline.weight(.bold))
            Chart {
                ForEach(recap.months, id: \.key) { month in
                    if let date = month.date {
                        BarMark(x: .value("Month", date, unit: .month), y: .value("Workouts", month.value))
                            .foregroundStyle(Color.fwbActionTint)
                    }
                }
            }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
            .environment(\.timeZone, .gmt)
            .frame(minHeight: 160)
            .accessibilityLabel("Workouts by month")
        }
    }

    private func monthLabel(_ month: WorkoutUnwrappedSummary.Sample<Int>) -> String {
        month.date?.formatted(Date.FormatStyle(timeZone: .gmt).month(.wide).year()) ?? month.key
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(FWBFont.title.weight(.heavy))
                .foregroundStyle(Color.fwbActionTint)
            Text(label).font(FWBFont.body).foregroundStyle(Color.fwbTextMuted)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview("Lifetime recap") {
    WorkoutUnwrappedStory(recap: .init(
        name: "GRUNTR member", start: "2026-01-05", end: "2026-12-04",
        workouts: 96, days: 93, streak: 12, sets: 1340, reps: 12500, volume: 545900,
        percentile: 72, cohortSize: 100, months: [], lifts: [], progress: nil
    ))
    .padding(.horizontal, FWBLayout.pagePadding)
    .background(Color.fwbBackground)
}

private struct WorkoutUnwrappedShareButton: View {
    private struct ShareImage: Transferable {
        let png: Data

        static var transferRepresentation: some TransferRepresentation {
            DataRepresentation(exportedContentType: .png) { $0.png }
                .suggestedFileName("gruntr-workout-unwrapped.png")
        }
    }

    let recap: WorkoutUnwrappedSummary
    @State private var bytes: Data?

    var body: some View {
        Group {
            if let bytes {
                ShareLink(item: ShareImage(png: bytes), preview: SharePreview("GRUNTR Workout Unwrapped")) {
                    Label("Share recap", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("Prepare share image") { renderImage() }.buttonStyle(.bordered)
            }
        }
        .task { renderImage() }
    }

    @MainActor
    private func renderImage() {
        guard bytes == nil else { return }
        let canvas = VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center) {
                Text(FWBBrand.productName).font(.system(.headline, design: .default).weight(.black))
                Spacer(minLength: 0)
                Image("LaunchPulseMark").renderingMode(.template).resizable().scaledToFit()
                    .frame(width: 42, height: 42).foregroundStyle(Color.fwbBrandPrimary)
            }
            Text("Workout\nUnwrapped")
                .font(.system(size: 53, weight: .black))
                .foregroundStyle(Color.fwbBrandPrimary)
            Text(recap.dateRange).font(.subheadline)
            VStack(alignment: .leading, spacing: 12) {
                LabeledContent("Workouts", value: recap.workouts.formatted())
                LabeledContent("Longest streak", value: recap.streakLabel)
                LabeledContent("Total lifted", value: recap.volumeLabel)
                if let percentile = recap.percentile {
                    LabeledContent("Lifting percentile", value: percentile.formatted())
                }
            }
            .font(.headline.monospacedDigit())
            Spacer(minLength: 0)
            Text(FWBBrand.promise).font(.subheadline.weight(.bold))
        }
        .padding(26)
        .frame(width: 360, height: 450)
        .foregroundStyle(Color.fwbInk)
        .background(Color.fwbCanvas.gradient)
        .environment(\.colorScheme, .dark)
        .environment(\.dynamicTypeSize, .large)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 3
        renderer.isOpaque = true
        bytes = renderer.uiImage?.pngData()
    }
}
