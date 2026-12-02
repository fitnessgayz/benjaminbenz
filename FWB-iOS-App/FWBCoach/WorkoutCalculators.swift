import SwiftUI

enum PlateWeightUnit: String, CaseIterable, Identifiable {
    case pounds = "LB"
    case kilograms = "KG"

    var id: String { rawValue }

    var spokenName: String {
        switch self {
        case .pounds: return "pounds"
        case .kilograms: return "kilograms"
        }
    }

    var defaultBarWeight: Double {
        switch self {
        case .pounds: return 45
        case .kilograms: return 20
        }
    }

    var defaultTargetWeight: Double {
        switch self {
        case .pounds: return 135
        case .kilograms: return 60
        }
    }

    var barPresets: [WeightPreset] {
        switch self {
        case .pounds:
            return [
                WeightPreset(label: "OLYMPIC", weight: 45),
                WeightPreset(label: "WOMEN'S", weight: 35),
                WeightPreset(label: "TECHNIQUE", weight: 15)
            ]
        case .kilograms:
            return [
                WeightPreset(label: "OLYMPIC", weight: 20),
                WeightPreset(label: "WOMEN'S", weight: 15),
                WeightPreset(label: "TECHNIQUE", weight: 7)
            ]
        }
    }

    var targetPresets: [Double] {
        switch self {
        case .pounds: return [95, 135, 185, 225, 315]
        case .kilograms: return [40, 60, 80, 100, 140]
        }
    }

    var defaultInventory: [PlateInventoryItem] {
        let values: [(Double, Int)]
        switch self {
        case .pounds:
            values = [(45, 4), (35, 1), (25, 2), (10, 2), (5, 1), (2.5, 1)]
        case .kilograms:
            values = [(25, 2), (20, 4), (15, 1), (10, 2), (5, 1), (2.5, 1), (1.25, 1)]
        }
        return values.map { PlateInventoryItem(weight: $0.0, pairCount: $0.1) }
    }
}

struct WeightPreset: Equatable {
    let label: String
    let weight: Double
}

struct PlateInventoryItem: Identifiable, Equatable {
    let id: String
    let weight: Double
    var pairCount: Int

    init(weight: Double, pairCount: Int) {
        id = String(weight)
        self.weight = weight
        self.pairCount = pairCount
    }
}

struct PlateSelection: Equatable {
    let weight: Double
    let countPerSide: Int
}

struct PlateCalculation: Equatable {
    let requestedWeight: Double
    let loadedWeight: Double
    let barWeight: Double
    let platesPerSide: [PlateSelection]
    let isExact: Bool
    let feedback: String?
}

enum PlateCalculator {
    private static let scale = 100

    static func calculate(
        targetWeight: Double,
        barWeight: Double,
        inventory: [PlateInventoryItem]
    ) -> PlateCalculation {
        guard targetWeight > 0, barWeight > 0 else {
            return PlateCalculation(
                requestedWeight: targetWeight,
                loadedWeight: max(barWeight, 0),
                barWeight: max(barWeight, 0),
                platesPerSide: [],
                isExact: false,
                feedback: "Enter positive target and bar weights."
            )
        }

        guard targetWeight >= barWeight else {
            return PlateCalculation(
                requestedWeight: targetWeight,
                loadedWeight: barWeight,
                barWeight: barWeight,
                platesPerSide: [],
                isExact: false,
                feedback: "Target is lighter than the bar. Use a lighter bar or increase the target."
            )
        }

        let desiredSide = max((targetWeight - barWeight) / 2, 0)
        let states = attainableStates(inventory: inventory)
        let desiredTicks = ticks(desiredSide)

        if let counts = states[desiredTicks] {
            return result(
                requestedWeight: targetWeight,
                barWeight: barWeight,
                sideTicks: desiredTicks,
                counts: counts,
                inventory: inventory,
                isExact: true,
                feedback: nil
            )
        }

        let nearestTicks = states.keys.min { left, right in
            let leftDistance = abs(left - desiredTicks)
            let rightDistance = abs(right - desiredTicks)
            if leftDistance == rightDistance { return left < right }
            return leftDistance < rightDistance
        } ?? 0
        let nearestWeight = barWeight + 2 * value(nearestTicks)
        return result(
            requestedWeight: targetWeight,
            barWeight: barWeight,
            sideTicks: nearestTicks,
            counts: states[nearestTicks] ?? Array(repeating: 0, count: inventory.count),
            inventory: inventory,
            isExact: false,
            feedback: "That exact load is not possible with this inventory. Nearest available: \(formatted(nearestWeight))."
        )
    }

    static func closestLoad(
        atOrBelow targetWeight: Double,
        barWeight: Double,
        inventory: [PlateInventoryItem]
    ) -> Double? {
        guard barWeight > 0, targetWeight >= barWeight else { return nil }
        let desiredTicks = ticks((targetWeight - barWeight) / 2)
        guard let sideTicks = attainableStates(inventory: inventory).keys.filter({ $0 <= desiredTicks }).max() else {
            return nil
        }
        return barWeight + 2 * value(sideTicks)
    }

    static func isLoadable(
        _ targetWeight: Double,
        barWeight: Double,
        inventory: [PlateInventoryItem]
    ) -> Bool {
        calculate(targetWeight: targetWeight, barWeight: barWeight, inventory: inventory).isExact
    }

    private static func attainableStates(inventory: [PlateInventoryItem]) -> [Int: [Int]] {
        var states: [Int: [Int]] = [0: Array(repeating: 0, count: inventory.count)]

        for (plateIndex, plate) in inventory.enumerated() where plate.weight > 0 && plate.pairCount > 0 {
            let plateTicks = ticks(plate.weight)
            let snapshot = states
            for (existingTicks, existingCounts) in snapshot {
                for count in 1...plate.pairCount {
                    let totalTicks = existingTicks + plateTicks * count
                    var candidate = existingCounts
                    candidate[plateIndex] = count
                    if let current = states[totalTicks], current.reduce(0, +) <= candidate.reduce(0, +) {
                        continue
                    }
                    states[totalTicks] = candidate
                }
            }
        }
        return states
    }

    private static func result(
        requestedWeight: Double,
        barWeight: Double,
        sideTicks: Int,
        counts: [Int],
        inventory: [PlateInventoryItem],
        isExact: Bool,
        feedback: String?
    ) -> PlateCalculation {
        let breakdown = inventory.enumerated().compactMap { index, plate -> PlateSelection? in
            guard index < counts.count, counts[index] > 0 else { return nil }
            return PlateSelection(weight: plate.weight, countPerSide: counts[index])
        }
        .sorted { $0.weight > $1.weight }

        return PlateCalculation(
            requestedWeight: requestedWeight,
            loadedWeight: barWeight + 2 * value(sideTicks),
            barWeight: barWeight,
            platesPerSide: breakdown,
            isExact: isExact,
            feedback: feedback
        )
    }

    private static func ticks(_ value: Double) -> Int {
        Int((value * Double(scale)).rounded())
    }

    private static func value(_ ticks: Int) -> Double {
        Double(ticks) / Double(scale)
    }

    static func formatted(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.2f", value).trimmingTrailingZeros
    }
}

struct WarmUpSetPlan: Identifiable, Equatable {
    let id: UUID
    var weight: Double
    var reps: Int
    let isBarOnly: Bool

    init(
        id: UUID = UUID(),
        weight: Double,
        reps: Int,
        isBarOnly: Bool
    ) {
        self.id = id
        self.weight = weight
        self.reps = reps
        self.isBarOnly = isBarOnly
    }
}

enum WarmUpCalculator {
    private static let progression: [(percentage: Double, reps: Int)] = [
        (0, 10),
        (0.50, 8),
        (0.65, 5),
        (0.80, 3),
        (0.90, 1)
    ]

    static func loadFraction(weight: Double, workingWeight: Double) -> Double? {
        guard weight.isFinite, weight > 0, workingWeight.isFinite, workingWeight > 0 else { return nil }
        let fraction = weight / workingWeight
        return fraction.isFinite ? fraction : nil
    }

    static func generate(
        workingWeight: Double,
        barWeight: Double,
        inventory: [PlateInventoryItem]
    ) -> [WarmUpSetPlan] {
        guard workingWeight > barWeight, barWeight > 0 else { return [] }

        var usedLoads = Set<Int>()
        var sets: [WarmUpSetPlan] = []

        for step in progression {
            let desired = step.percentage == 0
                ? barWeight
                : max(barWeight, workingWeight * step.percentage)
            guard let load = PlateCalculator.closestLoad(
                atOrBelow: desired,
                barWeight: barWeight,
                inventory: inventory
            ), load < workingWeight else { continue }

            let key = Int((load * 100).rounded())
            guard usedLoads.insert(key).inserted else { continue }
            sets.append(
                WarmUpSetPlan(
                    weight: load,
                    reps: step.reps,
                    isBarOnly: abs(load - barWeight) < 0.001
                )
            )
        }

        return sets.sorted { $0.weight < $1.weight }
    }
}

struct OneRepMaxSource: Identifiable, Equatable {
    let id: String
    let exerciseName: String
    let weight: Double
    let reps: Int
    let recommendedRepRange: ClosedRange<Int>?

    init(exerciseName: String, weight: Double, reps: Int, recommendedRepRange: ClosedRange<Int>? = nil) {
        self.exerciseName = exerciseName
        self.weight = weight
        self.reps = reps
        self.recommendedRepRange = recommendedRepRange
        id = "\(exerciseName)|\(weight)|\(reps)"
    }
}

struct OneRepMaxTrainingRecommendation: Equatable {
    let repRange: ClosedRange<Int>
    let startingWeight: Double
    let workingWeightRange: ClosedRange<Double>
    let percentageRange: ClosedRange<Double>
}

enum OneRepMaxCalculator {
    static let trainingPercentages = [70, 75, 80, 85, 90]

    // NSCA load chart values through 12RM. Eleven reps is interpolated.
    private static let repetitionPercentages: [Int: Double] = [
        1: 1.00, 2: 0.95, 3: 0.93, 4: 0.90, 5: 0.87, 6: 0.85,
        7: 0.83, 8: 0.80, 9: 0.77, 10: 0.75, 11: 0.725, 12: 0.70
    ]

    static func estimate(weight: Double, reps: Int) -> Double? {
        guard weight > 0, reps > 0 else { return nil }
        if reps == 1 { return weight }
        return weight * (1 + Double(reps) / 30)
    }

    static func roundedToNearestFive(_ value: Double) -> Double {
        (value / 5).rounded() * 5
    }

    static func trainingWeight(oneRepMax: Double, percentage: Int) -> Double {
        roundedToNearestFive(oneRepMax * Double(percentage) / 100)
    }

    static func percentage(forTargetReps reps: Int) -> Double? {
        guard (1...30).contains(reps) else { return nil }
        if let percentage = repetitionPercentages[reps] { return percentage }
        return 1 / (1 + Double(reps) / 30)
    }

    static func recommendation(
        oneRepMax: Double,
        repRange: ClosedRange<Int>
    ) -> OneRepMaxTrainingRecommendation? {
        guard oneRepMax > 0,
              let highRepPercentage = percentage(forTargetReps: repRange.upperBound),
              let lowRepPercentage = percentage(forTargetReps: repRange.lowerBound) else { return nil }

        let lowerPercentage = min(highRepPercentage, lowRepPercentage)
        let upperPercentage = max(highRepPercentage, lowRepPercentage)
        let lowerWeight = roundedToNearestFive(oneRepMax * lowerPercentage)
        let upperWeight = roundedToNearestFive(oneRepMax * upperPercentage)
        return OneRepMaxTrainingRecommendation(
            repRange: repRange,
            startingWeight: lowerWeight,
            workingWeightRange: min(lowerWeight, upperWeight)...max(lowerWeight, upperWeight),
            percentageRange: lowerPercentage...upperPercentage
        )
    }
}

struct WorkoutPRLoadEstimate {
    static let warmUpPercentages = [40, 50, 60]
    static let workingPercentages = OneRepMaxCalculator.trainingPercentages

    let oneRepMax: Double

    init?(exerciseName: String, record: WorkoutHistoryRecord) {
        guard record.countsTowardWorkingMetrics,
              WorkoutAssistance.kind(exerciseName) == nil,
              WorkoutAssistance.kind(record.exerciseName) == nil,
              record.weightUsed.isFinite, record.weightUsed > 0,
              let recordedReps = record.reps, let reps = Int(exactly: recordedReps),
              (1...10).contains(reps),
              let estimate = OneRepMaxCalculator.estimate(weight: record.weightUsed, reps: reps),
              estimate.isFinite else { return nil }

        oneRepMax = estimate
    }

    func weight(at percentage: Int) -> Double {
        let load = oneRepMax * (Double(percentage) / 100)
        guard load.isFinite, load > 0 else { return 0 }
        if load < 10 { return (load * 100).rounded() / 100 }
        let rounded = OneRepMaxCalculator.roundedToNearestFive(load)
        return rounded.isFinite ? rounded : load
    }
}

enum WorkoutCalculatorKind: String, Identifiable {
    case plates
    case warmUp
    case oneRepMax
    case exerciseTools

    var id: String { rawValue }
}

struct WorkoutCalculatorSheet: View {
    private enum Tool: Hashable {
        case plates, calculator, oneRepMax
    }

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTool = Tool.plates
    @State private var calculator = SimpleWorkoutCalculator()

    let kind: WorkoutCalculatorKind
    let exerciseName: String
    let suggestedWorkingWeight: Double
    var suggestedReps: Int = 0
    var oneRepMaxSources: [OneRepMaxSource] = []
    var recommendedRepRange: ClosedRange<Int>? = nil
    var onUseRecommendedWeight: ((Double, String) -> Void)? = nil
    let onInsertWarmUps: ([WarmUpSetPlan]) -> Void

    var body: some View {
        NavigationStack {
            Group {
                switch kind {
                case .plates:
                    PlateCalculatorView(initialTargetWeight: suggestedWorkingWeight)
                case .warmUp:
                    WarmUpCalculatorView(
                        initialWorkingWeight: suggestedWorkingWeight,
                        onInsert: { sets in
                            onInsertWarmUps(sets)
                            dismiss()
                        }
                    )
                case .oneRepMax:
                    oneRepMaxContent
                case .exerciseTools:
                    VStack(spacing: 0) {
                        Picker("Calculator", selection: $selectedTool) {
                            Text("Plates").tag(Tool.plates)
                            Text("Calculator").tag(Tool.calculator)
                            Text("1RM").tag(Tool.oneRepMax)
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("workout.calculator.toolPicker")
                        .padding(.horizontal, FWBLayout.pagePadding)
                        .padding(.vertical, 8)

                        TabView(selection: $selectedTool) {
                            PlateCalculatorView(initialTargetWeight: suggestedWorkingWeight)
                                .tag(Tool.plates)
                            SimpleWorkoutCalculatorView(calculator: $calculator)
                                .tag(Tool.calculator)
                            oneRepMaxContent
                                .tag(Tool.oneRepMax)
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                    }
                    .background(Color.fwbBackground)
                }
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.fwbBackground, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .accessibilityLabel("\(navigationTitle) for \(exerciseName)")
        .accessibilityIdentifier("workout.calculator.\(kind.rawValue)")
    }

    private var oneRepMaxContent: some View {
        OneRepMaxCalculatorView(
            exerciseName: exerciseName,
            initialWeight: suggestedWorkingWeight,
            initialReps: suggestedReps,
            sources: oneRepMaxSources,
            recommendedRepRange: recommendedRepRange,
            onUseRecommendedWeight: onUseRecommendedWeight.map { action in
                { weight, exerciseName in
                    action(weight, exerciseName)
                    dismiss()
                }
            }
        )
    }

    private var navigationTitle: String {
        switch kind {
        case .plates: return "Plate Calculator"
        case .warmUp: return "Warm-up Sets"
        case .oneRepMax: return "1RM Calculator"
        case .exerciseTools: return "Workout Calculators"
        }
    }
}

struct SimpleWorkoutCalculator {
    private var terms: [String] = []
    private var entry = ""
    private var result: String?

    var display: String { result ?? (entry.isEmpty ? (terms.last ?? "0") : entry) }

    var expression: String {
        if result != nil { return terms.joined(separator: " + ") }
        guard !terms.isEmpty else { return "" }
        let pending = terms.joined(separator: " + ") + " +"
        return entry.isEmpty ? pending : pending + " " + entry
    }

    mutating func digit(_ digit: Int) {
        if result != nil { self = Self() }
        guard entry.count < 16 else { return }
        if entry == "0" { entry = "" }
        entry.append(String(digit))
    }

    mutating func decimal() {
        if result != nil { self = Self() }
        guard !entry.contains("."), entry.count < 16 else { return }
        if entry.isEmpty { entry = "0" }
        entry.append(".")
    }

    mutating func add() {
        if let result {
            terms = [result]
            self.result = nil
        } else if !entry.isEmpty {
            terms.append(entry)
            entry = ""
        }
    }

    mutating func backspace() {
        guard result == nil, !entry.isEmpty else { return }
        entry.removeLast()
    }

    mutating func equals() {
        guard result == nil, !terms.isEmpty || !entry.isEmpty else { return }
        add()
        let total = terms.reduce(Decimal.zero) { partial, operand in
            let normalized = operand.hasSuffix(".") ? String(operand.dropLast()) : operand
            return partial + (Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) ?? 0)
        }
        result = NSDecimalNumber(decimal: total).stringValue
    }
}

private struct SimpleWorkoutCalculatorView: View {
    @Binding var calculator: SimpleWorkoutCalculator
    @Environment(\.locale) private var locale

    private var separator: String { locale.decimalSeparator ?? "." }

    var body: some View {
        calculatorScroll {
            VStack(alignment: .trailing, spacing: 6) {
                Text(verbatim: localized(calculator.expression))
                    .font(.title3)
                    .foregroundStyle(Color.fwbMuted)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .accessibilityHidden(true)
                Text(verbatim: localized(calculator.display))
                    .font(.system(size: 58, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.fwbInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.28)
                    .accessibilityLabel("Calculator display")
                    .accessibilityValue(localized(calculator.display))
                    .accessibilityIdentifier("workout.calculator.display")
            }
            .frame(maxWidth: .infinity, minHeight: 128, alignment: .trailing)
            .padding(.horizontal, 16)
            .background(Color.fwbCard, in: RoundedRectangle(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20).strokeBorder(Color.fwbLine)
            }

            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    digit(7)
                    digit(8)
                    digit(9)
                    key("AC", label: "Clear") { calculator = SimpleWorkoutCalculator() }
                }
                GridRow {
                    digit(4)
                    digit(5)
                    digit(6)
                    key("delete.left", label: "Delete last digit", systemImage: true) { calculator.backspace() }
                }
                GridRow {
                    digit(1)
                    digit(2)
                    digit(3)
                    key("+", label: "Plus", color: .fwbActionTint) { calculator.add() }
                }
                GridRow {
                    digit(0).gridCellColumns(2)
                    key(separator, label: "Decimal point") { calculator.decimal() }
                    key("=", label: "Equals", color: .black, fill: .fwbAccentFill) { calculator.equals() }
                }
            }
        }
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
    }

    private func localized(_ value: String) -> String {
        value.replacingOccurrences(of: ".", with: separator)
    }

    private func digit(_ value: Int) -> some View {
        key(String(value)) { calculator.digit(value) }
    }

    private func key(
        _ title: String,
        label: String? = nil,
        systemImage: Bool = false,
        color: Color = .fwbInk,
        fill: Color = .fwbSurface,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if systemImage {
                    Image(systemName: title)
                } else {
                    Text(verbatim: title)
                }
            }
            .font(.title2.weight(.semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity, minHeight: 68)
            .background(fill, in: RoundedRectangle(cornerRadius: 15))
            .contentShape(RoundedRectangle(cornerRadius: 15))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label ?? title)
    }
}

private struct OneRepMaxCalculatorView: View {
    @State private var weight: String
    @State private var reps: String
    @State private var selectedSourceID: String?

    let exerciseName: String
    let sources: [OneRepMaxSource]
    let recommendedRepRange: ClosedRange<Int>?
    let onUseRecommendedWeight: ((Double, String) -> Void)?

    init(
        exerciseName: String,
        initialWeight: Double,
        initialReps: Int,
        sources: [OneRepMaxSource],
        recommendedRepRange: ClosedRange<Int>?,
        onUseRecommendedWeight: ((Double, String) -> Void)?
    ) {
        self.exerciseName = exerciseName
        self.sources = sources
        self.recommendedRepRange = recommendedRepRange
        self.onUseRecommendedWeight = onUseRecommendedWeight
        let source = sources.first
        let startingWeight = source?.weight ?? initialWeight
        let startingReps = source?.reps ?? initialReps
        _weight = State(initialValue: startingWeight > 0 ? PlateCalculator.formatted(startingWeight) : "")
        _reps = State(initialValue: startingReps > 0 ? String(startingReps) : "")
        _selectedSourceID = State(initialValue: source?.id)
    }

    var body: some View {
        calculatorScroll {
            CalculatorIntro(
                eyebrow: "ESTIMATED STRENGTH",
                title: "Turn a set into your 1RM.",
                detail: "Uses the Epley formula to estimate a one-rep max and practical training loads. This is an estimate, not a max-out target."
            )

            if sources.count > 1 { sourcePicker }

            VStack(alignment: .leading, spacing: 14) {
                CalculatorNumberField(title: "WEIGHT", unit: "LB", text: $weight)
                CalculatorNumberField(title: "REPS", unit: "REPS", text: $reps, keyboardType: .numberPad)
            }
            .fwbCard()

            resultCard

            if let recommendation {
                recommendationCard(recommendation)
            }

            if (Int(reps) ?? 0) > 10 {
                Label("Estimates become less reliable above 10 reps. Use a heavier, lower-rep set when possible.", systemImage: "exclamationmark.triangle.fill")
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbRed)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("oneRepMax.highRepWarning")
            }
        }
        .onAppear { applyFirstSourceIfAvailable() }
        .onChange(of: sources) { _, _ in applyFirstSourceIfAvailable() }
    }

    private func applyFirstSourceIfAvailable() {
        guard let source = sources.first else { return }
        selectedSourceID = source.id
        weight = PlateCalculator.formatted(source.weight)
        reps = String(source.reps)
    }

    private var sourcePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PR SOURCE").calculatorSectionHeading()
            Picker("PR source", selection: $selectedSourceID) {
                ForEach(sources) { source in
                    Text(source.exerciseName).tag(Optional(source.id))
                }
            }
            .pickerStyle(.menu)
            .tint(Color.fwbLime)
            .onChange(of: selectedSourceID) { sourceID in
                guard let source = sources.first(where: { $0.id == sourceID }) else { return }
                weight = PlateCalculator.formatted(source.weight)
                reps = String(source.reps)
            }
        }
        .fwbCard()
    }

    private var estimate: Double? {
        OneRepMaxCalculator.estimate(weight: Double(weight) ?? 0, reps: Int(reps) ?? 0)
    }

    private var selectedSource: OneRepMaxSource? {
        sources.first(where: { $0.id == selectedSourceID })
    }

    private var activeRepRange: ClosedRange<Int>? {
        selectedSource?.recommendedRepRange ?? recommendedRepRange
    }

    private var recommendation: OneRepMaxTrainingRecommendation? {
        guard let estimate, let activeRepRange else { return nil }
        return OneRepMaxCalculator.recommendation(oneRepMax: estimate, repRange: activeRepRange)
    }

    private var activeExerciseName: String {
        selectedSource?.exerciseName ?? exerciseName
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("ESTIMATED 1RM").calculatorSectionHeading()
            if let estimate {
                Text("\(PlateCalculator.formatted(OneRepMaxCalculator.roundedToNearestFive(estimate))) LB")
                    .font(FWBFont.sized(44).weight(.black))
                    .foregroundStyle(Color.fwbLime)
                    .accessibilityIdentifier("oneRepMax.result")

                FWBRule(color: Color.fwbLine.opacity(0.7))

                Text("TRAINING LOADS").calculatorSectionHeading()
                ForEach(OneRepMaxCalculator.trainingPercentages, id: \.self) { percentage in
                    HStack {
                        Text("\(percentage)%")
                            .font(FWBFont.headline.weight(.bold))
                            .foregroundStyle(Color.fwbMuted)
                        Spacer()
                        Text("\(PlateCalculator.formatted(OneRepMaxCalculator.trainingWeight(oneRepMax: estimate, percentage: percentage))) lb")
                            .font(FWBFont.headline.weight(.black))
                            .foregroundStyle(Color.fwbWarmWhite)
                    }
                }
            } else {
                Text("Enter a completed set’s weight and reps to calculate an estimate.")
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
            }
        }
        .fwbCard()
    }

    private func recommendationCard(_ recommendation: OneRepMaxTrainingRecommendation) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("PROGRAM STARTING WEIGHT").calculatorSectionHeading()

            Text("\(PlateCalculator.formatted(recommendation.startingWeight)) LB")
                .font(FWBFont.sized(40).weight(.black))
                .foregroundStyle(Color.fwbLime)
                .accessibilityIdentifier("oneRepMax.recommendedStartingWeight")

            Text("For \(recommendation.repRange.lowerBound)–\(recommendation.repRange.upperBound) reps")
                .font(FWBFont.headline.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)

            Text(
                "About \(percentage(recommendation.percentageRange.lowerBound))–\(percentage(recommendation.percentageRange.upperBound))% of estimated 1RM "
                    + "(\(PlateCalculator.formatted(recommendation.workingWeightRange.lowerBound))–\(PlateCalculator.formatted(recommendation.workingWeightRange.upperBound)) lb). "
                    + "Start at the lighter end, follow the program’s effort target, and adjust gradually while keeping good form."
            )
            .font(FWBFont.subheadline)
            .foregroundStyle(Color.fwbMuted)
            .fixedSize(horizontal: false, vertical: true)

            if let onUseRecommendedWeight {
                Button {
                    onUseRecommendedWeight(recommendation.startingWeight, activeExerciseName)
                } label: {
                    Text("USE \(PlateCalculator.formatted(recommendation.startingWeight)) LB FOR EMPTY SETS")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .accessibilityHint("Fills incomplete working sets without changing completed sets")
                .accessibilityIdentifier("oneRepMax.useRecommendedWeight")
            }

            Text("Estimate only. Exercise choice, equipment, fatigue, technique, and training experience can change the appropriate load. Stop if form breaks down or you feel pain.")
                .font(FWBFont.caption)
                .foregroundStyle(Color.fwbMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .fwbCard()
    }

    private func percentage(_ value: Double) -> String {
        String(Int((value * 100).rounded()))
    }
}

private struct PlateCalculatorView: View {
    @State private var unit: PlateWeightUnit
    @State private var targetWeight: String
    @State private var barWeight: String
    @State private var inventory: [PlateInventoryItem]

    init(initialTargetWeight: Double) {
        let unit = PlateWeightUnit.pounds
        _unit = State(initialValue: unit)
        _targetWeight = State(initialValue: PlateCalculator.formatted(initialTargetWeight > 0 ? initialTargetWeight : unit.defaultTargetWeight))
        _barWeight = State(initialValue: PlateCalculator.formatted(unit.defaultBarWeight))
        _inventory = State(initialValue: unit.defaultInventory)
    }

    var body: some View {
        calculatorScroll {
            CalculatorIntro(
                eyebrow: "LOAD THE BAR",
                title: "Exact plates, each side.",
                detail: "Set your bar and available pairs. The result never assumes plates you do not have."
            )

            unitPicker
            weightInputs
            commonTargets
            resultCard
            inventoryCard
        }
        .onChange(of: unit) { newUnit in
            targetWeight = PlateCalculator.formatted(newUnit.defaultTargetWeight)
            barWeight = PlateCalculator.formatted(newUnit.defaultBarWeight)
            inventory = newUnit.defaultInventory
        }
    }

    private var calculation: PlateCalculation {
        PlateCalculator.calculate(
            targetWeight: Double(targetWeight) ?? 0,
            barWeight: Double(barWeight) ?? 0,
            inventory: inventory
        )
    }

    private var unitPicker: some View {
        Picker("Weight unit", selection: $unit) {
            ForEach(PlateWeightUnit.allCases) { unit in
                Text(unit.rawValue).tag(unit)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("plate.unit")
    }

    private var weightInputs: some View {
        VStack(alignment: .leading, spacing: 14) {
            CalculatorNumberField(title: "TARGET WEIGHT", unit: unit.rawValue, text: $targetWeight)
            CalculatorNumberField(title: "BAR WEIGHT", unit: unit.rawValue, text: $barWeight)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(unit.barPresets, id: \.label) { preset in
                        Button("\(preset.label) · \(PlateCalculator.formatted(preset.weight))") {
                            barWeight = PlateCalculator.formatted(preset.weight)
                        }
                        .buttonStyle(CalculatorChipButtonStyle(isSelected: Double(barWeight) == preset.weight))
                    }
                }
            }
        }
        .fwbCard()
    }

    private var commonTargets: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("COMMON LOADS")
                .calculatorSectionHeading()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(unit.targetPresets, id: \.self) { weight in
                        Button("\(PlateCalculator.formatted(weight)) \(unit.rawValue.lowercased())") {
                            targetWeight = PlateCalculator.formatted(weight)
                        }
                        .buttonStyle(CalculatorChipButtonStyle(isSelected: Double(targetWeight) == weight))
                    }
                }
            }
        }
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(calculation.isExact ? "PER SIDE" : "NEAREST LOAD")
                    .calculatorSectionHeading()
                Spacer()
                Text("\(PlateCalculator.formatted(calculation.loadedWeight)) \(unit.rawValue.lowercased())")
                    .font(FWBFont.headline.weight(.black))
                    .foregroundStyle(calculation.isExact ? Color.fwbLime : Color.fwbRed)
            }

            if calculation.platesPerSide.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "minus")
                    Text(calculation.loadedWeight == calculation.barWeight ? "Bar only" : "No plate combination")
                        .font(FWBFont.headline.weight(.bold))
                }
                .foregroundStyle(Color.fwbWarmWhite)
            } else {
                AdaptivePlateBreakdown(selections: calculation.platesPerSide, unit: unit)
            }

            if let feedback = calculation.feedback {
                Label(feedback, systemImage: "exclamationmark.triangle.fill")
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbRed)
                    .accessibilityIdentifier("plate.feedback")
            } else {
                Label("Exact load with the selected inventory.", systemImage: "checkmark.circle.fill")
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbLime)
            }
        }
        .fwbCard()
        .accessibilityElement(children: .contain)
    }

    private var inventoryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("AVAILABLE PLATE PAIRS")
                .calculatorSectionHeading()
            Text("Counts are pairs, so one pair means one plate for each side.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)

            ForEach($inventory) { $plate in
                Stepper(value: $plate.pairCount, in: 0...8) {
                    HStack {
                        Text("\(PlateCalculator.formatted(plate.weight)) \(unit.rawValue.lowercased())")
                            .font(FWBFont.body.weight(.bold))
                            .foregroundStyle(Color.fwbWarmWhite)
                        Spacer()
                        Text("\(plate.pairCount) pair\(plate.pairCount == 1 ? "" : "s")")
                            .font(FWBFont.footnote.weight(.semibold))
                            .foregroundStyle(Color.fwbMuted)
                    }
                }
                .tint(Color.fwbLime)

                if plate.id != inventory.last?.id {
                    FWBRule(color: Color.fwbLine.opacity(0.6))
                }
            }
        }
        .fwbCard()
    }
}

private struct WarmUpCalculatorView: View {
    let onInsert: ([WarmUpSetPlan]) -> Void

    @State private var workingWeight: String
    @State private var barWeight = "45"
    @State private var inventory = PlateWeightUnit.pounds.defaultInventory
    @State private var sets: [WarmUpSetPlan] = []

    init(initialWorkingWeight: Double, onInsert: @escaping ([WarmUpSetPlan]) -> Void) {
        self.onInsert = onInsert
        _workingWeight = State(initialValue: PlateCalculator.formatted(initialWorkingWeight > 45 ? initialWorkingWeight : 135))
    }

    var body: some View {
        calculatorScroll {
            CalculatorIntro(
                eyebrow: "ARRIVE READY",
                title: "Build to your working weight.",
                detail: "Progressive, loadable sets start with the empty bar and stay out of your working-set totals and PRs."
            )

            VStack(alignment: .leading, spacing: 14) {
                CalculatorNumberField(title: "WORKING WEIGHT", unit: "LB", text: $workingWeight)
                CalculatorNumberField(title: "BAR WEIGHT", unit: "LB", text: $barWeight)

                Button {
                    regenerate()
                } label: {
                    Label("REGENERATE SETS", systemImage: "arrow.clockwise")
                }
                .buttonStyle(FWBSecondaryButtonStyle())
            }
            .fwbCard()

            warmUpSetsCard

            Button {
                onInsert(validatedSets)
            } label: {
                Label("INSERT \(validatedSets.count) WARM-UP SET\(validatedSets.count == 1 ? "" : "S")", systemImage: "plus")
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(validationMessage != nil || validatedSets.isEmpty)
            .accessibilityIdentifier("warmup.insert")
        }
        .onAppear {
            if sets.isEmpty { regenerate() }
        }
    }

    private var warmUpSetsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("WARM-UP SETS")
                    .calculatorSectionHeading()
                Spacer()
                Text("% OF WORKING WEIGHT")
                    .font(FWBFont.caption2.bold())
                    .tracking(0.6)
                    .foregroundStyle(Color.fwbMuted)
            }

            if sets.isEmpty {
                Text(emptyMessage)
                    .font(FWBFont.subheadline)
                    .foregroundStyle(Color.fwbMuted)
                    .padding(.vertical, 8)
            }

            ForEach($sets) { $set in
                WarmUpEditorRow(set: $set, workingWeight: Double(workingWeight), barWeight: Double(barWeight)) {
                    sets.removeAll { $0.id == set.id }
                }
            }

            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(FWBFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.fwbRed)
                    .accessibilityIdentifier("warmup.feedback")
            }
        }
        .fwbCard()
    }

    private var validatedSets: [WarmUpSetPlan] {
        sets.sorted { $0.weight < $1.weight }
    }

    private var validationMessage: String? {
        guard let working = Double(workingWeight), let bar = Double(barWeight), working > bar else {
            return "Working weight must be heavier than the bar. Bar-only work does not need ramp-up sets."
        }
        guard !sets.isEmpty else { return nil }

        var seen = Set<Int>()
        for set in sets {
            guard set.weight >= bar, set.weight < working, set.reps > 0 else {
                return "Each warm-up must be at least the bar, below the working weight, and include reps."
            }
            guard PlateCalculator.isLoadable(set.weight, barWeight: bar, inventory: inventory) else {
                return "\(PlateCalculator.formatted(set.weight)) lb cannot be loaded with the available plates. Regenerate or edit it."
            }
            let key = Int((set.weight * 100).rounded())
            guard seen.insert(key).inserted else {
                return "Duplicate warm-up weights are not inserted. Edit or remove one of them."
            }
        }
        return nil
    }

    private var emptyMessage: String {
        guard let working = Double(workingWeight), let bar = Double(barWeight), working > bar else {
            return "A bar-only working weight does not need additional warm-up loads."
        }
        return "No progressive loads fit below this working weight with the current bar."
    }

    private func regenerate() {
        sets = WarmUpCalculator.generate(
            workingWeight: Double(workingWeight) ?? 0,
            barWeight: Double(barWeight) ?? 0,
            inventory: inventory
        )
    }
}

private struct CalculatorIntro: View {
    let eyebrow: String
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(eyebrow)
                .font(FWBFont.footnote.bold())
                .tracking(1.1)
                .foregroundStyle(Color.fwbLime)
            Text(title)
                .font(FWBFont.largeTitle.weight(.black))
                .foregroundStyle(Color.fwbWarmWhite)
            Text(detail)
                .font(FWBFont.subheadline)
                .foregroundStyle(Color.fwbMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CalculatorNumberField: View {
    let title: String
    let unit: String
    @Binding var text: String
    var keyboardType: UIKeyboardType = .decimalPad

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .calculatorSectionHeading()
            HStack(spacing: 8) {
                TextField("0", text: $text)
                    .keyboardType(keyboardType)
                    .font(FWBFont.title2.weight(.black))
                    .foregroundStyle(Color.fwbWarmWhite)
                Text(unit)
                    .font(FWBFont.footnote.bold())
                    .foregroundStyle(Color.fwbMuted)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(Color.fwbSurface, in: Rectangle())
            .overlay { Rectangle().stroke(Color.fwbLine, lineWidth: 1) }
        }
    }
}

private struct EditableWarmUpNumber: View {
    let title: String
    let suffix: String
    @Binding var value: Double
    var workingWeightFraction: Double?

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack(spacing: 4) {
                Text(title)
                if let workingWeightFraction {
                    Text(workingWeightFraction, format: .percent.precision(.fractionLength(0)))
                        .foregroundStyle(Color.fwbWorkoutAccent)
                        .accessibilityLabel(Text("\(workingWeightFraction, format: .percent.precision(.fractionLength(0))) of working weight"))
                }
            }
            .font(FWBFont.caption2.bold())
            .foregroundStyle(Color.fwbMuted)
            HStack(spacing: 3) {
                TextField("0", value: $value, format: .number.precision(.fractionLength(0...2)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .font(FWBFont.headline.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                Text(suffix)
                    .font(FWBFont.caption.bold())
                    .foregroundStyle(Color.fwbMuted)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(Color.fwbSurface, in: Rectangle())
        .overlay { Rectangle().stroke(Color.fwbLine, lineWidth: 1) }
    }
}

private struct EditableWarmUpReps: View {
    @Binding var value: Int

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text("REPS")
                .font(FWBFont.caption2.bold())
                .foregroundStyle(Color.fwbMuted)
            TextField("0", value: $value, format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .font(FWBFont.headline.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
        }
        .padding(.horizontal, 8)
        .frame(width: 58, height: 48)
        .background(Color.fwbSurface, in: Rectangle())
        .overlay { Rectangle().stroke(Color.fwbLine, lineWidth: 1) }
    }
}

private struct WarmUpEditorRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var set: WarmUpSetPlan
    let workingWeight: Double?
    let barWeight: Double?
    let onDelete: () -> Void

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    header
                    HStack(spacing: 8) {
                        weightField
                        EditableWarmUpReps(value: $set.reps)
                        deleteButton
                    }
                }
            } else {
                HStack(spacing: 10) {
                    header.frame(width: 54, alignment: .leading)
                    weightField
                    Text("×")
                        .font(FWBFont.headline.bold())
                        .foregroundStyle(Color.fwbMuted)
                    EditableWarmUpReps(value: $set.reps)
                    deleteButton
                }
            }
        }
    }

    private var header: some View {
        let barOnly = barWeight.map { abs(set.weight - $0) < 0.001 } ?? set.isBarOnly
        return Text(barOnly ? "BAR" : "WARM-UP")
            .font(FWBFont.caption2.bold())
            .foregroundStyle(Color.fwbMuted)
    }

    private var weightField: some View {
        let fraction = workingWeight.flatMap {
            WarmUpCalculator.loadFraction(weight: set.weight, workingWeight: $0)
        }
        return EditableWarmUpNumber(
            title: "WEIGHT",
            suffix: "lb",
            value: $set.weight,
            workingWeightFraction: fraction
        )
    }

    private var deleteButton: some View {
        Button(role: .destructive, action: onDelete) {
            Image(systemName: "trash")
                .frame(width: 34, height: 44)
        }
        .foregroundStyle(Color.fwbRed)
        .accessibilityLabel("Delete warm-up set")
    }
}

private struct AdaptivePlateBreakdown: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let selections: [PlateSelection]
    let unit: PlateWeightUnit

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) { plateRows }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) { plateRows }
        }
    }

    @ViewBuilder
    private var plateRows: some View {
        ForEach(selections, id: \.weight) { selection in
            HStack(spacing: 7) {
                Text("\(selection.countPerSide)×")
                    .foregroundStyle(Color.fwbLime)
                Text("\(PlateCalculator.formatted(selection.weight)) \(unit.rawValue.lowercased())")
                    .foregroundStyle(Color.fwbWarmWhite)
            }
            .font(FWBFont.headline.weight(.black))
            .padding(.horizontal, 10)
            .frame(minHeight: 42)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.fwbSurface, in: Rectangle())
        }
    }
}

private struct CalculatorChipButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(FWBFont.caption.weight(.black))
            .foregroundStyle(isSelected ? Color.black : Color.fwbWarmWhite)
            .padding(.horizontal, 11)
            .frame(minHeight: 38)
            .background(isSelected ? Color.fwbAccentFill : Color.fwbSurface, in: Rectangle())
            .overlay { Rectangle().stroke(isSelected ? Color.fwbAccentFill : Color.fwbLine, lineWidth: 1) }
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

private func calculatorScroll<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    ZStack {
        Color.fwbBackground.ignoresSafeArea()
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                content()
            }
            .padding(20)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

private extension View {
    func calculatorSectionHeading() -> some View {
        font(.footnote.bold())
            .tracking(0.8)
            .foregroundStyle(Color.fwbMuted)
    }
}

private extension String {
    var trimmingTrailingZeros: String {
        var value = self
        while value.last == "0" { value.removeLast() }
        if value.last == "." { value.removeLast() }
        return value
    }
}

extension Exercise {
    var supportsBarbellCalculators: Bool {
        let normalized = name.lowercased()
        let exclusions = ["dumbbell", "kettlebell", "cable", "machine", "bodyweight", "band"]
        guard !exclusions.contains(where: normalized.contains) else { return false }

        let barbellMovements = [
            "barbell", "bench press", "squat", "deadlift", "overhead press", "shoulder press",
            "push press", "hip thrust", "clean", "snatch", "good morning", "landmine"
        ]
        return barbellMovements.contains(where: normalized.contains)
    }
}
