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
        let parser = Date.ISO8601FormatStyle().year().month().day().dateSeparator(.dash)
        let short = Date.FormatStyle(timeZone: .gmt).month(.abbreviated).day()
        let full = short.year()
        let startLabel = (try? Date(start, strategy: parser))?.formatted(start.prefix(4) == end.prefix(4) ? short : full) ?? start
        let endLabel = (try? Date(end, strategy: parser))?.formatted(full) ?? end
        return "\(startLabel) – \(endLabel)"
    }

    var streakLabel: String { streak == 1 ? "1 week" : "\(streak.formatted()) weeks" }
    var volumeLabel: String { "\(volume.formatted(.number.precision(.fractionLength(0)))) lb" }

    var volumeComparison: UnwrappedWeightComparison? {
        UnwrappedWeightComparison.match(volume)
    }
}

private struct UnwrappedWeightComparison {
    let label: String
    let reference: String
    let emoji: String
    let usesBlueWhaleArt: Bool

    private struct Reference {
        let name: String
        let plural: String
        let pounds: Double
        let emoji: String
        var basis: String? = nil
    }

    // Keep the reference weights in sync with the Workout Unwrapped web recap.
    private static let blueWhale = Reference(name: "blue whale", plural: "blue whales", pounds: 330_000, emoji: "🐋")
    private static let weightReferences = [
        Reference(name: "grizzly bear", plural: "grizzly bears", pounds: 600, emoji: "🐻"),
        Reference(name: "concert grand piano", plural: "concert grand pianos", pounds: 1_064, emoji: "🎹", basis: "Steinway Model D"),
        Reference(name: "Cessna Skyhawk", plural: "Cessna Skyhawks", pounds: 1_680, emoji: "🛩️", basis: "Skyhawk empty weight"),
        Reference(name: "American bison", plural: "American bison", pounds: 2_000, emoji: "🦬"),
        Reference(name: "Toyota Corolla", plural: "Toyota Corollas", pounds: 2_955, emoji: "🚗", basis: "2025 Corolla LE curb weight"),
        Reference(name: "hippo", plural: "hippos", pounds: 3_000, emoji: "🦛"),
        Reference(name: "African elephant", plural: "African elephants", pounds: 12_000, emoji: "🐘"),
        Reference(name: "whale shark", plural: "whale sharks", pounds: 26_000, emoji: "🦈"),
        Reference(name: "excavator", plural: "excavators", pounds: 49_800, emoji: "🚧", basis: "Cat 320 operating weight"),
        Reference(name: "humpback whale", plural: "humpback whales", pounds: 80_000, emoji: "🐋"),
        Reference(name: "fin whale", plural: "fin whales", pounds: 160_000, emoji: "🐋"),
        blueWhale,
        Reference(name: "Statue of Liberty", plural: "Statues of Liberty", pounds: 560_000, emoji: "🗽", basis: "Statue weight without pedestal")
    ]

    static func match(_ volume: Double) -> Self? {
        guard volume.isFinite, volume > 0 else { return nil }
        var item = weightReferences[0]
        var bestScore = Double.infinity
        for candidate in weightReferences {
            guard candidate.pounds <= volume else { break }
            let count = volume / candidate.pounds
            // Prefer counts close to a whole number and small enough to picture.
            let score = abs(count - count.rounded()) + 0.012 * (count - 1)
            if score <= bestScore {
                bestScore = score
                item = candidate
            }
        }
        let count = volume / item.pounds
        let usesBlueWhaleArt = item.pounds == blueWhale.pounds
        let label: String
        if count < 1 {
            let percentage = count * 100
            let amount = percentage < 0.1
                ? "Less than 0.1" : percentage.formatted(.number.precision(.fractionLength(0...1)))
            label = "\(amount)% of one \(item.name)"
        } else if usesBlueWhaleArt, (1.95..<2).contains(count) {
            label = "Almost 2 blue whales"
        } else {
            let rounded = (count * 100).rounded() / 100
            let amount = rounded.formatted(.number.precision(.fractionLength(0...2)))
            label = "About \(amount) \(rounded == 1 ? item.name : item.plural)"
        }
        let weight = "\(item.pounds.formatted(.number.precision(.fractionLength(0)))) lb"
        let reference = item.basis.map { "\(weight) · \($0)" } ?? "\(weight) per \(item.name) as a reference"
        return Self(label: label, reference: reference, emoji: item.emoji, usesBlueWhaleArt: usesBlueWhaleArt)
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
    @Environment(\.dismiss) private var dismiss
    @State private var state = LoadState.loading
    @State private var retry = 0

    var body: some View {
        VStack(spacing: 0) {
            recapHeader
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
                            .buttonStyle(UnwrappedControlStyle(primary: true))
                    }
                case .loaded(let recap):
                    WorkoutUnwrappedStory(recap: recap)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(UnwrappedPalette.paper)
        .tint(UnwrappedPalette.blue)
        .background(UnwrappedPalette.charcoal.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .toolbar(.hidden, for: .navigationBar)
        .hidesClientTabDock()
        .task(id: retry) { await load() }
    }

    private var recapHeader: some View {
        HStack(spacing: 7) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Exit Workout Unwrapped")
            Text(FWBBrand.productName).font(.caption.weight(.heavy)).tracking(2)
            Spacer(minLength: 5)
            Text("Lifetime recap").font(.caption).foregroundStyle(UnwrappedPalette.muted)
        }
        .padding(.leading, 7)
        .padding(.trailing, 22)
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

private enum UnwrappedPalette {
    static let charcoal = color(0x15171b)
    static let blue = color(0x37a6ff)
    static let frost = color(0xa9dcff)
    static let paper = color(0xf4f3ee)
    static let muted = color(0xbdc8d8)
    static let line = color(0x3d4b5e)
    static let deep = color(0x101a29)

    static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

private struct WorkoutUnwrappedStory: View {
    private enum Card: Int, CaseIterable {
        case cover, percentile, rhythm, volume, lifts, progress

        var title: String {
            switch self {
            case .cover: "Workout Unwrapped"
            case .percentile: "Lifting percentile"
            case .rhythm: "Training rhythm"
            case .volume: "Strength volume"
            case .lifts: "Most logged lifts"
            case .progress: "Progress spotlight"
            }
        }

        var gradient: (UInt32, UnitPoint) {
            switch self {
            case .cover: (0x204d80, UnitPoint(x: 0.62, y: 0.18))
            case .percentile: (0x214b79, UnitPoint(x: 0.48, y: 0.32))
            case .rhythm: (0x1d3860, .topTrailing)
            case .volume: (0x235783, UnitPoint(x: 1, y: 0.28))
            case .lifts: (0x263856, UnitPoint(x: 0, y: 0.18))
            case .progress: (0x123d58, UnitPoint(x: 1, y: 0.3))
            }
        }
    }

    let recap: WorkoutUnwrappedSummary
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .largeTitle) private var coverSize: CGFloat = 51
    @ScaledMetric(relativeTo: .largeTitle) private var headingSize: CGFloat = 37
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 55
    @State private var current = Card.cover
    @State private var answer: String?
    @AccessibilityFocusState private var headingFocused: Bool

    private var rankedMonths: [WorkoutUnwrappedSummary.Sample<Int>] {
        recap.months.sorted { $0.value > $1.value }
    }

    var body: some View {
        VStack(spacing: 0) {
            progressIndicators
            GeometryReader { viewport in
                ScrollView {
                    cardContent
                        .padding(.horizontal, 22)
                        .padding(.vertical, 22)
                        .frame(minHeight: viewport.size.height, alignment: .topLeading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(current)
                .background {
                    let (color, center) = current.gradient
                    RadialGradient(
                        colors: [UnwrappedPalette.color(color), UnwrappedPalette.deep],
                        center: center, startRadius: 8, endRadius: max(270, viewport.size.width * 1.05)
                    )
                    .accessibilityHidden(true)
                }
                .simultaneousGesture(DragGesture(minimumDistance: 28).onEnded { gesture in
                    let movement = gesture.translation
                    guard !textSize.isAccessibilitySize, current != .rhythm || recap.months.count <= 5,
                          abs(movement.width) > 1.5 * abs(movement.height) else { return }
                    if let card = Card(rawValue: current.rawValue + (movement.width < 0 ? 1 : -1)) {
                        show(card)
                    }
                })
            }
            footer
        }
        .onChange(of: current) { _, _ in headingFocused = true }
    }

    private var progressIndicators: some View {
        HStack(spacing: 8) {
            ForEach(Card.allCases, id: \.self) { card in
                Button { show(card) } label: {
                    Capsule()
                        .fill(card == current ? UnwrappedPalette.blue :
                              card.rawValue < current.rawValue ? UnwrappedPalette.frost : UnwrappedPalette.line)
                        .frame(height: card == current ? 5 : 4)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(card.title), card \(card.rawValue + 1) of \(Card.allCases.count)")
                .accessibilityAddTraits(card == current ? .isSelected : [])
            }
        }
        .padding(.horizontal, 22)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            UnwrappedPalette.line.frame(height: 1).accessibilityHidden(true)
            HStack(spacing: 12) {
                Button("Back") {
                    if let previous = Card(rawValue: current.rawValue - 1) { show(previous) }
                }
                .buttonStyle(UnwrappedControlStyle(primary: false))
                .disabled(current == .cover)
                Spacer(minLength: 0)
                Button {
                    if current == .progress { answer = nil }
                    show(Card(rawValue: current.rawValue + 1) ?? .cover)
                } label: {
                    Label(current == .cover ? "Start recap" : current == .progress ? "Replay" : "Next",
                          systemImage: current == .progress ? "arrow.counterclockwise" : "arrow.right")
                        .labelStyle(UnwrappedTrailingIconLabelStyle())
                }
                .buttonStyle(UnwrappedControlStyle(primary: true))
                .accessibilityIdentifier("workoutUnwrapped.next")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(UnwrappedPalette.charcoal)
    }

    private func show(_ card: Card) { current = card }

    @ViewBuilder
    private var cardContent: some View {
        if current == .cover {
            cover
        } else {
            VStack(alignment: .leading, spacing: 16) {
                kicker(current == .percentile ? "Your GRUNTR rank" : current.title)
                switch current {
                case .percentile: percentile
                case .rhythm: rhythm
                case .volume: volume
                case .lifts: lifts
                case .progress: progress
                case .cover: EmptyView()
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var cover: some View {
        VStack(alignment: .leading, spacing: 12) {
            UnwrappedOrbitArt(mark: true)
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
            Spacer(minLength: 34)
            kicker(recap.name)
            VStack(alignment: .leading, spacing: -2) {
                Text("Workout").foregroundStyle(UnwrappedPalette.paper)
                Text("Unwrapped.").foregroundStyle(UnwrappedPalette.blue)
            }
            .font(.system(size: coverSize, weight: .black))
            .tracking(-coverSize * 0.047)
            .lineLimit(1)
            .minimumScaleFactor(0.48)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Workout Unwrapped")
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($headingFocused)
            Text(recap.dateRange)
                .font(.headline.weight(.bold))
                .padding(.top, 6)
            Text("Your training since your first completed GRUNTR log.")
                .font(.body)
                .foregroundStyle(UnwrappedPalette.muted)
                .frame(maxWidth: 280, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var percentile: some View {
        Group {
            UnwrappedOrbitArt(mark: false).frame(maxWidth: .infinity)
            if let rank = recap.percentile, let cohort = recap.cohortSize {
                let number = rank.formatted()
                let ordinal = NumberFormatter.localizedString(from: NSNumber(value: rank), number: .ordinal)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 9) { rankText(number: number, ordinal: ordinal) }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 3) { rankText(number: number, ordinal: ordinal) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(ordinal) percentile")
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($headingFocused)
                Text("Lifetime lifting volume among \(cohort.formatted()) GRUNTR members eligible for Unwrapped.")
                    .foregroundStyle(UnwrappedPalette.muted)
            } else {
                heading("Lifting percentile")
                Text("A percentile requires logged lifting volume and a comparison group.")
                    .foregroundStyle(UnwrappedPalette.muted)
            }
            rule
            Text("\(Text(recap.volumeLabel).fontWeight(.bold))\(Text(" logged by \(recap.name)").foregroundColor(UnwrappedPalette.muted))")
        }
    }

    @ViewBuilder
    private func rankText(number: String, ordinal: String) -> some View {
        if ordinal.hasPrefix(number), ordinal != number {
            let suffix = String(ordinal.dropFirst(number.count))
            let numeral = Text(number).font(.system(size: numberSize, weight: .black)).tracking(-numberSize * 0.04)
            let raisedSuffix = Text(suffix).font(.title3.weight(.heavy)).baselineOffset(numberSize * 0.42)
            Text("\(numeral)\(raisedSuffix)")
                .foregroundStyle(UnwrappedPalette.frost)
        } else {
            Text(ordinal)
                .font(.system(size: numberSize, weight: .black))
                .tracking(-numberSize * 0.04)
                .foregroundStyle(UnwrappedPalette.frost)
        }
        Text("percentile")
            .font(.title2.weight(.heavy))
            .foregroundStyle(UnwrappedPalette.frost)
    }

    private var rhythm: some View {
        Group {
            heading("You showed up.")
            hero(recap.workouts.formatted(), "workouts completed")
            rule
            pair("Training days", recap.days.formatted(), "Longest weekly streak", recap.streakLabel)
            rule
            if answer == nil, rankedMonths.count > 1, rankedMonths[0].value > rankedMonths[1].value {
                Text("Guess your busiest month").font(.headline.weight(.bold))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { monthOptions }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 8) { monthOptions }
                }
            } else if !recap.months.isEmpty {
                Text(answer ?? "Workouts by month")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(UnwrappedPalette.frost)
                UnwrappedBarChart(title: "Monthly workout counts", entries: recap.months.map { month in
                    .init(id: month.key, caption: month.date?.formatted(monthFormat) ?? month.key,
                          value: Double(month.value), label: month.value.formatted())
                })
            }
        }
    }

    private var monthOptions: some View {
        ForEach(rankedMonths.prefix(3).sorted { $0.key < $1.key }, id: \.key) { month in
            Button(month.date?.formatted(fullMonthFormat) ?? month.key) {
                guard let winner = rankedMonths.first else { return }
                let name = winner.date?.formatted(fullMonthFormat) ?? winner.key
                let prefix = month.key == winner.key ? "You got it. " : ""
                let result = "\(prefix)\(name) led with \(winner.value.formatted()) workouts."
                answer = result
                AccessibilityNotification.Announcement(result).post()
            }
            .buttonStyle(UnwrappedControlStyle(primary: false))
        }
    }

    private var volume: some View {
        Group {
            heading("The work adds up.")
            hero(recap.volume.formatted(.number.precision(.fractionLength(0))), "total strength volume", unit: " lb")
            if let comparison = recap.volumeComparison {
                VStack(alignment: .leading, spacing: 4) {
                    if comparison.usesBlueWhaleArt {
                        UnwrappedWhaleArt()
                    } else {
                        UnwrappedComparisonEmoji(emoji: comparison.emoji, height: 82)
                    }
                    Text(comparison.label).font(.title3.weight(.bold)).foregroundStyle(UnwrappedPalette.frost)
                    Text(comparison.reference).font(.caption).foregroundStyle(UnwrappedPalette.muted)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(UnwrappedPalette.color(0x14324a), in: RoundedRectangle(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(UnwrappedPalette.blue.opacity(0.35)) }
            }
            rule
            pair("Strength sets", recap.sets.formatted(), "Reps logged", recap.reps.formatted(decimalFormat))
            rule
            note("Volume adds up weight × reps across recorded strength sets.")
        }
    }

    private var lifts: some View {
        Group {
            if let favorite = recap.lifts.first {
                heading(favorite.key.localizedCaseInsensitiveContains("hip thrust") ? "Hip Thrust Headliner." : "In heavy rotation.")
                ForEach(recap.lifts, id: \.key) { lift in
                    let workouts = lift.value.formatted() + (lift.value == 1 ? " workout" : " workouts")
                    VStack(alignment: .leading, spacing: 7) {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(lift.key.fwbTitleCased).font(.headline.weight(.semibold))
                                Spacer(minLength: 8)
                                Text(workouts).font(.subheadline).foregroundStyle(UnwrappedPalette.frost)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(lift.key.fwbTitleCased).font(.headline.weight(.semibold))
                                Text(workouts).font(.subheadline).foregroundStyle(UnwrappedPalette.frost)
                            }
                        }
                        GeometryReader { proxy in
                            Capsule().fill(UnwrappedPalette.blue)
                                .frame(width: proxy.size.width * CGFloat(lift.value) / CGFloat(max(1, favorite.value)))
                        }
                        .frame(height: 7)
                        .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .combine)
                }
                note("Ranked by workout count, with logged sets breaking ties.")
            } else {
                heading("Every session counts.")
                note("Add working sets to see your most-logged lifts.")
            }
        }
    }

    private var progress: some View {
        Group {
            if let lift = recap.progress {
                let best = lift.points.map(\.value).max() ?? 0
                let first = lift.points.first?.value ?? 0
                let doubled = first > 0 && abs(best / first - 2) < 0.015
                let reps = lift.reps.formatted(decimalFormat)
                heading(doubled ? "Twice the weight." : "Stronger than before.")
                Text(lift.name.fwbTitleCased).font(.headline.weight(.bold))
                hero("+\(lift.gain.formatted(decimalFormat))", "from first to best at \(reps) reps", unit: " lb")
                Text("Best \(reps)-rep set on each day").font(.subheadline.weight(.bold))
                UnwrappedBarChart(title: "\(lift.name) weight over time", entries: progressEntries(lift))
                note("Same exercise, same gym.")
            } else {
                heading("You kept showing up.")
                hero(recap.streakLabel, "your longest streak of weeks with a completed workout")
            }
            Spacer(minLength: 6)
            Text(FWBBrand.promise).font(.headline.weight(.heavy)).foregroundStyle(UnwrappedPalette.frost)
            WorkoutUnwrappedShareButton(recap: recap)
        }
    }

    private func progressEntries(_ progress: WorkoutUnwrappedSummary.Progress) -> [UnwrappedBarChart.Entry] {
        let points = progress.points
        guard let bestValue = points.map(\.value).max(), let bestIndex = points.firstIndex(where: { $0.value == bestValue }) else { return [] }
        let throughBest = points[...bestIndex]
        let displayed = throughBest.count > 5 ? Array(throughBest.prefix(1)) + Array(throughBest.suffix(4)) : Array(throughBest)
        return displayed.map { point in
            let date = point.date?.formatted(Date.FormatStyle(timeZone: .gmt).month(.abbreviated).day()) ?? point.key
            return .init(id: point.key, caption: date, value: point.value, label: "\(point.value.formatted(decimalFormat)) lb")
        }
    }

    private var decimalFormat: FloatingPointFormatStyle<Double> { .number.precision(.fractionLength(0...1)) }
    private var hasMultipleYears: Bool { Set(recap.months.map { $0.key.prefix(4) }).count > 1 }
    private var monthFormat: Date.FormatStyle {
        let format = Date.FormatStyle(timeZone: .gmt).month(.abbreviated)
        return hasMultipleYears ? format.year(.twoDigits) : format
    }
    private var fullMonthFormat: Date.FormatStyle {
        let format = Date.FormatStyle(timeZone: .gmt).month(.wide)
        return hasMultipleYears ? format.year() : format
    }

    private func kicker(_ text: String) -> some View {
        Text(text.uppercased()).font(.caption.weight(.heavy)).tracking(2.0).foregroundStyle(UnwrappedPalette.frost)
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: headingSize, weight: .black))
            .tracking(-headingSize * 0.047)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($headingFocused)
    }

    private func hero(_ amount: String, _ label: String, unit: String = "") -> some View {
        let numeral = Text(amount).font(.system(size: numberSize, weight: .black)).tracking(-numberSize * 0.045)
        let unitLabel = Text(unit).font(.title2.weight(.heavy))
        return VStack(alignment: .leading, spacing: 1) {
            Text("\(numeral)\(unitLabel)")
                .lineLimit(1)
                .minimumScaleFactor(0.45)
                .foregroundStyle(UnwrappedPalette.frost)
            Text(label).foregroundStyle(UnwrappedPalette.muted)
        }
        .accessibilityElement(children: .combine)
    }

    private func pair(_ first: String, _ firstValue: String, _ second: String, _ secondValue: String) -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        return layout {
            pairValue(first, firstValue)
            pairValue(second, secondValue)
        }
    }

    private func pairValue(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.footnote).foregroundStyle(UnwrappedPalette.muted)
            Text(value).font(.title2.weight(.heavy))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var rule: some View { UnwrappedPalette.line.frame(height: 1).accessibilityHidden(true) }
    private func note(_ text: String) -> some View { Text(text).font(.footnote).foregroundStyle(UnwrappedPalette.muted) }
}

private struct UnwrappedControlStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.bold))
            .foregroundStyle(primary ? UnwrappedPalette.charcoal : UnwrappedPalette.paper)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(minHeight: 46)
            .background(primary ? UnwrappedPalette.blue : Color.clear, in: RoundedRectangle(cornerRadius: 15))
            .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(primary ? Color.clear : UnwrappedPalette.line) }
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

private struct UnwrappedTrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.title
            configuration.icon.accessibilityHidden(true)
        }
    }
}

private struct UnwrappedOrbitArt: View {
    let mark: Bool

    var body: some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width * 0.85, mark ? 290 : 235)
            ZStack {
                RadialGradient(colors: [UnwrappedPalette.blue.opacity(0.34), .clear],
                               center: .center, startRadius: 4, endRadius: width * 0.46)
                Ellipse().strokeBorder(UnwrappedPalette.frost.opacity(0.37))
                    .frame(width: width, height: width * 0.48)
                    .rotationEffect(.degrees(-21))
                Ellipse().strokeBorder(UnwrappedPalette.frost.opacity(0.31))
                    .frame(width: width, height: width * 0.45)
                    .rotationEffect(.degrees(21))
                if mark {
                    Image("WorkoutUnwrappedMark")
                        .resizable().interpolation(.high).scaledToFit()
                        .frame(width: width * 0.42)
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                        .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(UnwrappedPalette.frost.opacity(0.30)) }
                        .rotationEffect(.degrees(-9))
                        .shadow(color: UnwrappedPalette.blue.opacity(0.30), radius: 18)
                } else {
                    Image(systemName: "trophy").font(.system(size: 52, weight: .light)).foregroundStyle(UnwrappedPalette.frost)
                    Circle().fill(UnwrappedPalette.frost).frame(width: 6, height: 6).offset(x: -width * 0.43, y: 29)
                    RoundedRectangle(cornerRadius: 2).fill(UnwrappedPalette.frost).frame(width: 8, height: 8)
                        .rotationEffect(.degrees(45)).offset(x: width * 0.38, y: -33)
                    Circle().fill(UnwrappedPalette.frost).frame(width: 4, height: 4).offset(x: width * 0.28, y: 50)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: mark ? 188 : 154)
        .accessibilityHidden(true)
    }
}

private struct UnwrappedComparisonEmoji: View {
    let emoji: String
    let height: CGFloat

    var body: some View {
        Text(emoji)
            .font(.system(size: 56))
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .accessibilityHidden(true)
    }
}

private struct UnwrappedWhaleArt: View {
    var body: some View {
        GeometryReader { proxy in
            let width = min(260, proxy.size.width)
            ZStack {
                whale(width: width * 0.8, rotation: -7).offset(x: width * 0.12, y: -15)
                whale(width: width * 0.78, rotation: -5).offset(x: -width * 0.12, y: 16).opacity(0.8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .blendMode(.screen)
        }
        .frame(height: 96)
        .accessibilityHidden(true)
    }

    private func whale(width: CGFloat, rotation: Double) -> some View {
        Image("WorkoutUnwrappedWhale").resizable().scaledToFit().frame(width: width)
            .grayscale(1).colorInvert().colorMultiply(UnwrappedPalette.frost)
            .rotationEffect(.degrees(rotation))
    }
}

private struct UnwrappedWaves: View {
    var body: some View {
        Canvas { context, size in
            for (crest, opacity) in [(0.33, 0.20), (0.55, 0.37), (0.76, 0.48)] {
                let line = wave(in: size, crest: crest)
                var band = line
                band.addLine(to: CGPoint(x: size.width, y: size.height))
                band.addLine(to: CGPoint(x: 0, y: size.height))
                band.closeSubpath()
                context.fill(band, with: .linearGradient(
                    Gradient(colors: [UnwrappedPalette.blue.opacity(opacity), UnwrappedPalette.deep.opacity(0.2)]),
                    startPoint: CGPoint(x: size.width, y: crest * size.height),
                    endPoint: CGPoint(x: size.width, y: size.height)
                ))
                context.stroke(line, with: .color(UnwrappedPalette.frost.opacity(opacity + 0.10)), lineWidth: 1)
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func wave(in size: CGSize, crest: CGFloat) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: size.width * x, y: size.height * (crest + y))
        }
        return Path { path in
            path.move(to: point(0, 0.09))
            path.addCurve(to: point(0.49, 0.15), control1: point(0.20, -0.21), control2: point(0.28, 0.37))
            path.addCurve(to: point(1, -0.05), control1: point(0.67, -0.04), control2: point(0.84, -0.32))
        }
    }
}

private struct UnwrappedStoryWhaleArt: View {
    var body: some View {
        GeometryReader { proxy in
            let width = min(330, proxy.size.width)
            ZStack {
                UnwrappedWaves()
                Image("WorkoutUnwrappedWhale")
                    .resizable().interpolation(.high).scaledToFit()
                    .frame(width: width * 0.82)
                    .grayscale(1).colorInvert()
                    .colorMultiply(UnwrappedPalette.frost)
                    .blendMode(.screen)
                    .rotationEffect(.degrees(-8))
                    .offset(x: width * 0.015, y: -proxy.size.height * 0.09)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RadialGradient(colors: [UnwrappedPalette.color(0x275d86), UnwrappedPalette.color(0x10263c)],
                               center: .topTrailing, startRadius: 8, endRadius: width * 0.9)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityHidden(true)
    }
}

private struct UnwrappedBarChart: View {
    struct Entry: Identifiable {
        let id: String
        let caption: String
        let value: Double
        let label: String
    }

    let title: String
    let entries: [Entry]
    @Environment(\.dynamicTypeSize) private var textSize
    private var peak: Double { max(1, entries.map(\.value).max() ?? 0) }

    var body: some View {
        if !entries.isEmpty {
            let shouldScroll = entries.count > 5 || textSize.isAccessibilitySize
            Group {
                if shouldScroll {
                    ScrollView(.horizontal) { columns(minWidth: 64) }
                } else {
                    columns(minWidth: 0)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
        }
    }

    private func columns(minWidth: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 7) {
            ForEach(entries) { entry in
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(entry.value == peak ? UnwrappedPalette.blue : UnwrappedPalette.blue.opacity(0.57))
                        .frame(height: max(1, 92 * entry.value / peak))
                        .frame(height: 92, alignment: .bottom)
                        .overlay(alignment: .bottom) { UnwrappedPalette.line.frame(height: 1) }
                        .accessibilityHidden(true)
                    Text(entry.label).font(.caption.weight(.bold))
                    Text(entry.caption).font(.caption2).foregroundStyle(UnwrappedPalette.muted)
                }
                .frame(minWidth: minWidth, maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(entry.caption), \(entry.label)")
            }
        }
    }
}

#Preview("Workout Unwrapped story") {
    WorkoutUnwrappedStory(recap: .init(
        name: "GRUNTR member", start: "2026-01-05", end: "2026-12-04",
        workouts: 96, days: 93, streak: 12, sets: 1340, reps: 12500, volume: 545900,
        percentile: 72, cohortSize: 100, months: [], lifts: [], progress: nil
    ))
    .foregroundStyle(UnwrappedPalette.paper)
    .background(UnwrappedPalette.charcoal)
}


private struct WorkoutUnwrappedShareButton: View {
    private struct ShareImage: Transferable {
        let png: Data

        static var transferRepresentation: some TransferRepresentation {
            DataRepresentation(exportedContentType: .png) { $0.png }
                .suggestedFileName("gruntr-workout-unwrapped-story.png")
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
                .buttonStyle(UnwrappedControlStyle(primary: false))
            } else {
                Button("Prepare share image") { renderImage() }.buttonStyle(UnwrappedControlStyle(primary: false))
            }
        }
        .task { renderImage() }
    }

    @MainActor
    private func renderImage() {
        guard bytes == nil else { return }
        let renderer = ImageRenderer(content: shareCard)
        renderer.scale = 3
        renderer.isOpaque = true
        bytes = renderer.uiImage?.pngData()
    }

    private var shareCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(FWBBrand.productName).font(.system(size: 15, weight: .black)).tracking(1.5)
                Spacer(minLength: 0)
                Image("WorkoutUnwrappedMark").resizable().scaledToFit()
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: -4) {
                Text("Workout").foregroundStyle(UnwrappedPalette.paper)
                Text("Unwrapped.").foregroundStyle(UnwrappedPalette.blue)
            }
            .font(.system(size: 48, weight: .black))
            .tracking(-2)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            Text(recap.dateRange).font(.system(size: 12, weight: .semibold)).foregroundStyle(UnwrappedPalette.muted)

            liftingHighlight

            HStack(spacing: 6) {
                shareStat("Workouts", recap.workouts.formatted())
                shareStat("Best streak", recap.streakLabel)
                if let percentile = recap.percentile {
                    let ordinal = NumberFormatter.localizedString(from: NSNumber(value: percentile), number: .ordinal)
                    shareStat("Lifting percentile", ordinal)
                }
            }
            Spacer(minLength: 0)
            HStack {
                Text(FWBBrand.promise).font(.system(size: 13, weight: .heavy))
                Spacer(minLength: 8)
                Text("GRUNTR.APP").font(.system(size: 10, weight: .heavy)).tracking(0.8)
                    .foregroundStyle(UnwrappedPalette.frost)
            }
        }
        .padding(.leading, 29)
        .padding(.trailing, 39)
        .padding(.top, 96)
        .padding(.bottom, 91)
        .frame(width: 360, height: 640, alignment: .top)
        .foregroundStyle(UnwrappedPalette.paper)
        .background {
            ZStack(alignment: .bottom) {
                RadialGradient(colors: [UnwrappedPalette.color(0x1c456c), UnwrappedPalette.charcoal],
                               center: UnitPoint(x: 0.83, y: 0.27), startRadius: 10, endRadius: 420)
                UnwrappedWaves()
                    .frame(height: 158)
                    .mask { LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .bottom) }
                    .opacity(0.65)
            }
        }
        .environment(\.colorScheme, .dark)
        .environment(\.dynamicTypeSize, .large)
    }

    private var liftingHighlight: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("TOTAL LIFTED").font(.system(size: 9, weight: .heavy)).tracking(1.3)
                .foregroundStyle(UnwrappedPalette.frost)
            Text(recap.volumeLabel).font(.system(size: 28, weight: .black)).tracking(-0.9)
                .lineLimit(1).minimumScaleFactor(0.6)
            if let comparison = recap.volumeComparison {
                if comparison.usesBlueWhaleArt {
                    UnwrappedStoryWhaleArt().frame(height: 98)
                } else {
                    UnwrappedComparisonEmoji(emoji: comparison.emoji, height: 98)
                }
                Text(comparison.label).font(.system(size: 18, weight: .heavy))
                    .foregroundStyle(UnwrappedPalette.frost)
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .padding(.top, 1)
                Text(comparison.reference).font(.system(size: 9, weight: .medium))
                    .foregroundStyle(UnwrappedPalette.muted)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UnwrappedPalette.color(0x142f48), in: RoundedRectangle(cornerRadius: 17))
        .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(UnwrappedPalette.blue.opacity(0.35)) }
    }

    private func shareStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.system(size: 8, weight: .heavy)).tracking(0.4)
                .foregroundStyle(UnwrappedPalette.muted)
            Text(value).font(.system(size: 18, weight: .heavy)).foregroundStyle(UnwrappedPalette.frost)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.62)
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(UnwrappedPalette.frost.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }
}
