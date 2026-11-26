import SwiftUI

struct NutritionTargetsView: View {
    @ObservedObject var store: ClientProgramStore
    let foodLogAccountID: UUID?

    init(store: ClientProgramStore, foodLogAccountID: UUID? = nil) {
        self.store = store
        self.foodLogAccountID = foodLogAccountID
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                targets

                if let foodLogAccountID, !store.isPreview {
                    FWBRule()
                    AppleHealthFoodLogSection(accountID: foodLogAccountID)
                        .id(foodLogAccountID)
                }

                if case .loaded = store.state, let program = store.program {
                    FWBRule()
                    NutritionCalculatorSection(
                        store: store,
                        programID: program.id,
                        plan: program.nutritionPlan ?? NutritionPlan()
                    )
                }
            }
            .padding(FWBLayout.pagePadding)
        }
        .observesClientTabDockScroll()
        .scrollDismissesKeyboard(.interactively)
        .background(Color.fwbBackground.ignoresSafeArea())
        .navigationTitle("Nutrition")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.fwbBackground, for: .navigationBar)
        .refreshable {
            await store.reload()
        }
    }

    @ViewBuilder
    private var targets: some View {
        switch store.state {
        case .idle, .loading:
            NutritionTargetsPlaceholder()
        case .loaded:
            if let program = store.program {
                NutritionTargetsContent(plan: program.nutritionPlan ?? NutritionPlan())
            } else {
                FWBEmptyState(
                    icon: "chart.bar",
                    title: "Nutrition setup is on the way",
                    message: "Your calculator will appear after your active training program is available."
                )
            }
        case .failed(let message):
            FWBErrorState(message: message) {
                Task { await store.reload() }
            }
        }
    }
}

private struct NutritionTargetsContent: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let plan: NutritionPlan

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 12),
            count: dynamicTypeSize.isAccessibilitySize ? 1 : 2
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Nutrition")
                        .font(FWBFont.caption.weight(.semibold))
                        .foregroundStyle(Color.fwbMuted)

                    Text("Calories and macros")
                        .font(FWBFont.title.weight(.bold))
                        .tracking(-0.6)
                        .foregroundStyle(Color.fwbWarmWhite)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(plan.statusLabel)
                    .font(FWBFont.caption.weight(.bold))
                    .foregroundStyle(Color.fwbLime)
            }

            FWBRule()
            LazyVGrid(columns: columns, spacing: 12) {
                NutritionTargetMetric(title: "Calories", value: plan.calories)
                NutritionTargetMetric(title: "Protein", value: plan.protein)
                NutritionTargetMetric(title: "Carbs", value: plan.carbs)
                NutritionTargetMetric(title: "Fat", value: plan.fat)
            }
        }
    }
}

private struct NutritionTargetMetric: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(FWBFont.caption.weight(.semibold))
                .foregroundStyle(Color.fwbMuted)

            Text(displayValue)
                .font(FWBFont.title2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Color.fwbWarmWhite)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(displayValue)")
    }

    private var displayValue: String {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedValue.isEmpty ? "Not set" : trimmedValue
    }
}

private struct AppleHealthFoodLogSection: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.clientNavigationTabIsSelected) private var isSelectedTab
    @StateObject private var nutrition: AppleHealthNutritionStore

    @MainActor init(accountID: UUID) {
        _nutrition = StateObject(wrappedValue: AppleHealthNutritionStore(accountID: accountID))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Food Log", systemImage: "fork.knife")
                .font(FWBFont.title3.weight(.bold))
                .accessibilityAddTraits(.isHeader)

            Text("See calories and macros from a food logger that shares with Apple Health. GRUNTR displays these totals on this device.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)

            if case .unavailable = nutrition.status {
                Text("Food Log requires Apple Health on a supported device.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
            } else if nutrition.isConnected {
                connectedFoodLog
            } else {
                Button {
                    Task { await nutrition.requestAccessAndLoad() }
                } label: {
                    Label("Connect Food Logger", systemImage: "heart.text.square")
                }
                .buttonStyle(FWBPrimaryButtonStyle())
                .disabled(isLoading)
                .accessibilityIdentifier("nutrition.foodLog.connect")
                statusMessage
            }

            setupGuides
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nutrition.foodLog")
        .task(id: isSelectedTab && scenePhase == .active) {
            guard isSelectedTab, scenePhase == .active, nutrition.isConnected else { return }
            await nutrition.refresh()
        }
    }

    @ViewBuilder
    private var connectedFoodLog: some View {
        if !nutrition.sources.isEmpty {
            Picker("Food logger", selection: Binding(
                get: { nutrition.selectedSourceID },
                set: { id in
                    if let id { nutrition.selectSource(id) }
                }
            )) {
                if nutrition.selectedSourceID == nil {
                    Text("Choose a source").tag(Optional<String>.none)
                }
                ForEach(nutrition.sources, id: \.id) { source in
                    Text(source.name).tag(Optional(source.id))
                }
            }
            .pickerStyle(.menu)
            .tint(Color.fwbLime)
            .disabled(isLoading)
            .accessibilityIdentifier("nutrition.foodLog.source")
        }

        statusMessage

        if let today = nutrition.days.first {
            AppleHealthFoodLogDayView(day: today, isToday: true)
            DisclosureGroup("Previous 6 days") {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(nutrition.days.dropFirst(), id: \.id) { day in
                        FWBRule()
                        AppleHealthFoodLogDayView(day: day)
                    }
                }
                .padding(.top, 8)
            }
            .accessibilityIdentifier("nutrition.foodLog.history")
        }

        connectionControls
    }

    @ViewBuilder
    private var statusMessage: some View {
        switch nutrition.status {
        case .requestingAccess, .loading:
            ProgressView(nutrition.isConnected ? "Refreshing Food Log…" : "Connecting to Apple Health…")
                .font(FWBFont.footnote)
        case .ready where nutrition.sources.isEmpty:
            Text("No recent food entries are available. Check nutrition sharing in your food logger and allow calories, protein, carbs, and fat for GRUNTR in Apple Health. Then refresh.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
        case .ready where nutrition.selectedSourceID == nil:
            Text("Choose one source to see daily totals from that food logger.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
        case .failed:
            Text("Couldn’t read Food Log entries. Check Apple Health permissions and try again.")
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)
        case .idle, .ready, .unavailable:
            EmptyView()
        }
    }

    private var connectionControls: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 20))

        return layout {
            Button {
                Task { await nutrition.refresh() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
                    .frame(minHeight: 44)
            }
            .disabled(isLoading)
            .accessibilityLabel("Refresh Food Log")
            .accessibilityIdentifier("nutrition.foodLog.refresh")

            Button(role: .destructive) {
                nutrition.disconnect()
            } label: {
                Text("Disconnect")
                    .frame(minHeight: 44)
            }
            .accessibilityLabel("Disconnect Food Log")
            .accessibilityHint("Stops showing Apple Health nutrition in GRUNTR")
            .accessibilityIdentifier("nutrition.foodLog.disconnect")
        }
        .font(FWBFont.subheadline.weight(.semibold))
        .tint(Color.fwbLime)
    }

    private var setupGuides: some View {
        DisclosureGroup("Set up a food logger") {
            VStack(alignment: .leading, spacing: 4) {
                Text("Turn on nutrition sharing in your food logger. After a meal appears in Apple Health, connect here and select that app.")
                    .font(FWBFont.footnote)
                    .foregroundStyle(Color.fwbMuted)
                    .padding(.bottom, 4)

                setupLink("MyFitnessPal", "https://support.myfitnesspal.com/hc/en-us/articles/360032271092-Apple-Health-connection-and-syncing")
                setupLink("MacroFactor", "https://help.macrofactorapp.com/en/articles/65-connect-health-connect-or-apple-health")
                setupLink("Lose It!", "https://loseit.zendesk.com/hc/en-us/articles/47773580085140-Using-Apple-Health-With-Lose-It")
                setupLink("Lifesum", "https://help.lifesum.com/en/article/how-to-connect-to-and-sync-with-apple-health-ios-eagtau/")
            }
            .padding(.top, 8)
        }
        .tint(Color.fwbLime)
        .accessibilityIdentifier("nutrition.foodLog.setup")
    }

    @ViewBuilder
    private func setupLink(_ app: String, _ address: String) -> some View {
        if let destination = URL(string: address) {
            Link(destination: destination) {
                Label(app, systemImage: "arrow.up.right")
                    .frame(minHeight: 44)
            }
            .accessibilityLabel("\(app) Apple Health setup")
        }
    }

    private var isLoading: Bool {
        switch nutrition.status {
        case .requestingAccess, .loading: true
        default: false
        }
    }
}

private struct AppleHealthFoodLogDayView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let day: AppleHealthNutritionDay
    var isToday = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isToday {
                Text("Today")
                    .font(FWBFont.headline.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
            }
            Text(day.date, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                .font(FWBFont.footnote)
                .foregroundStyle(Color.fwbMuted)

            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                nutrient("Calories", value: day.calories, unit: "kcal", fractionalDigits: 0)
                nutrient("Protein", value: day.proteinGrams, unit: "g")
                nutrient("Carbs", value: day.carbohydrateGrams, unit: "g")
                nutrient("Fat", value: day.fatGrams, unit: "g")
            }
        }
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading),
              count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
    }

    private func nutrient(_ title: String, value: Double?, unit: String, fractionalDigits: Int = 1) -> some View {
        let formatted = value.map { $0.formatted(.number.precision(.fractionLength(0...fractionalDigits))) + " " + unit }

        return VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(FWBFont.caption.weight(.semibold))
                .foregroundStyle(Color.fwbMuted)
            Text(formatted ?? "—")
                .font(FWBFont.subheadline.weight(.bold))
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(formatted ?? "no data")")
    }
}

private struct NutritionCalculatorSection: View {
    private enum Field: Hashable {
        case age
        case heightFeet
        case heightInches
        case currentWeight
    }

    @ObservedObject var store: ClientProgramStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let programID: UUID

    @State private var goal: NutritionGoal
    @State private var age: String
    @State private var sex: NutritionSex?
    @State private var heightFeet: String
    @State private var heightInches: String
    @State private var currentWeight: String
    @State private var workoutsPerWeek: Int
    @State private var dailyMovement: DailyMovement
    @State private var trainingIntensity: TrainingIntensity
    @State private var validationMessage: String?
    @FocusState private var focusedField: Field?

    init(store: ClientProgramStore, programID: UUID, plan: NutritionPlan) {
        self.store = store
        self.programID = programID
        _goal = State(initialValue: NutritionGoal(rawValue: plan.goal) ?? .fatLoss)
        _age = State(initialValue: plan.age)
        _sex = State(initialValue: NutritionSex(rawValue: plan.sex))
        if let totalInches = NutritionCalculator.parseHeightInches(plan.height) {
            let feet = Int(totalInches / 12)
            let inches = totalInches - (Double(feet) * 12)
            _heightFeet = State(initialValue: String(feet))
            _heightInches = State(initialValue: Self.heightComponentText(inches))
        } else {
            _heightFeet = State(initialValue: "")
            _heightInches = State(initialValue: "")
        }
        _currentWeight = State(initialValue: plan.currentWeight)
        _workoutsPerWeek = State(initialValue: min(max(Int(plan.workoutsPerWeek) ?? 3, 0), 7))
        _dailyMovement = State(initialValue: DailyMovement(rawValue: plan.dailyMovement) ?? .mixed)
        _trainingIntensity = State(initialValue: TrainingIntensity(rawValue: plan.trainingIntensity) ?? .moderate)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Setup")
                    .font(FWBFont.caption.weight(.semibold))
                    .foregroundStyle(Color.fwbMuted)

                Text("Find your starting target")
                    .font(FWBFont.title3.weight(.bold))
                    .tracking(-0.3)
                    .foregroundStyle(Color.fwbWarmWhite)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                NutritionFormField(title: "Goal") {
                    NutritionGoalMenu(selection: $goal)
                }

                NutritionFormField(title: "Age") {
                    TextField("42", text: $age)
                        .keyboardType(.numberPad)
                        .focused($focusedField, equals: .age)
                        .nutritionInputSurface()
                        .accessibilityIdentifier("nutrition.age")
                }

                NutritionFormField(title: "Sex") {
                    Picker("Sex", selection: $sex) {
                        Text("Select").tag(NutritionSex?.none)
                        ForEach(NutritionSex.allCases) { option in
                            Text(option.title).tag(Optional(option))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(Color.fwbWarmWhite)
                    .nutritionInputSurface()
                }

                NutritionFormField(title: "Height") {
                    HStack(spacing: 7) {
                        TextField("5", text: $heightFeet)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focusedField, equals: .heightFeet)
                            .accessibilityLabel("Height in feet")
                            .accessibilityIdentifier("nutrition.height.feet")

                        Text("ft")
                            .foregroundStyle(Color.fwbMuted)

                        TextField("11", text: $heightInches)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focusedField, equals: .heightInches)
                            .accessibilityLabel("Additional inches")
                            .accessibilityIdentifier("nutrition.height.inches")

                        Text("in")
                            .foregroundStyle(Color.fwbMuted)
                    }
                    .nutritionInputSurface()
                    .accessibilityIdentifier("nutrition.height")
                }

                NutritionFormField(title: "Current weight") {
                    TextField("180", text: $currentWeight)
                        .keyboardType(.decimalPad)
                        .focused($focusedField, equals: .currentWeight)
                        .nutritionInputSurface()
                        .accessibilityIdentifier("nutrition.weight")
                }

                NutritionFormField(title: "Workouts per week") {
                    Picker("Workouts per week", selection: $workoutsPerWeek) {
                        ForEach(0...7, id: \.self) { count in
                            Text(count == 7 ? "7+" : String(count)).tag(count)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(Color.fwbWarmWhite)
                    .nutritionInputSurface()
                }

                NutritionFormField(title: "Daily movement") {
                    Picker("Daily movement", selection: $dailyMovement) {
                        ForEach(DailyMovement.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(Color.fwbWarmWhite)
                    .nutritionInputSurface()
                }

                NutritionFormField(title: "Training intensity") {
                    Picker("Training intensity", selection: $trainingIntensity) {
                        ForEach(TrainingIntensity.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(Color.fwbWarmWhite)
                    .nutritionInputSurface()
                }
            }

            Button {
                Task { await saveTargets() }
            } label: {
                if store.nutritionSaveState == .saving {
                    HStack(spacing: 10) {
                        ProgressView()
                            .tint(.black)
                        Text("Saving…")
                    }
                } else {
                    Text("Save calories and macros")
                }
            }
            .buttonStyle(FWBPrimaryButtonStyle())
            .disabled(store.nutritionSaveState == .saving)
            .accessibilityIdentifier("nutrition.save")

            saveStatus
                .font(FWBFont.footnote)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 12),
            count: dynamicTypeSize.isAccessibilitySize ? 1 : 2
        )
    }

    @ViewBuilder
    private var saveStatus: some View {
        if let validationMessage {
            Text(validationMessage)
                .foregroundStyle(Color.fwbRed)
        } else {
            switch store.nutritionSaveState {
            case .failed(let message):
                Text(message)
                    .foregroundStyle(Color.fwbRed)
            case .saved:
                Text("Saved. Your targets are synced with the website.")
                    .foregroundStyle(Color.fwbLime)
            case .queued:
                Text("Saved on this iPhone. Your targets will sync when you’re back online.")
                    .foregroundStyle(Color.fwbLime)
            case .conflict(let message):
                Text(message)
                    .foregroundStyle(Color.fwbRed)
            case .idle, .saving:
                Text("Estimated targets are a starting point. Review them with Benjamin.")
                    .foregroundStyle(Color.fwbMuted)
            }
        }
    }

    private func saveTargets() async {
        validationMessage = nil

        do {
            let plan = try NutritionCalculator.calculate(
                NutritionCalculatorInput(
                    goal: goal,
                    age: age,
                    sex: sex,
                    height: heightInput,
                    currentWeight: currentWeight,
                    workoutsPerWeek: workoutsPerWeek,
                    dailyMovement: dailyMovement,
                    trainingIntensity: trainingIntensity
                )
            )
            focusedField = nil
            _ = await store.saveNutritionPlan(programID: programID, plan: plan)
        } catch {
            validationMessage = error.localizedDescription
        }
    }

    private var heightInput: String {
        let feet = heightFeet.trimmingCharacters(in: .whitespacesAndNewlines)
        let inches = heightInches.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !feet.isEmpty || !inches.isEmpty else { return "" }
        return "\(feet)'\(inches)\""
    }

    private static func heightComponentText(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%g", value)
    }
}

private struct NutritionGoalMenu: View {
    @Binding var selection: NutritionGoal

    var body: some View {
        Menu {
            ForEach(NutritionGoal.allCases) { option in
                Button {
                    selection = option
                } label: {
                    if selection == option {
                        Label(option.title, systemImage: "checkmark")
                    } else {
                        Text(option.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(selection.title)
                    .font(FWBFont.subheadline.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .lineLimit(2)
                    .minimumScaleFactor(0.9)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 2)

                Image(systemName: "chevron.up.chevron.down")
                    .font(FWBFont.footnote.weight(.bold))
                    .foregroundStyle(Color.fwbWarmWhite)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .nutritionInputSurface()
        .accessibilityLabel("Goal")
        .accessibilityValue(selection.title)
        .accessibilityIdentifier("nutrition.goal")
    }
}

private struct NutritionFormField<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(FWBFont.footnote.weight(.bold))
                .foregroundStyle(Color.fwbWarmWhite)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)

            content
        }
    }
}

private struct NutritionInputSurfaceModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(FWBFont.subheadline.weight(.bold))
            .foregroundStyle(Color.fwbWarmWhite)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .frame(minHeight: 48)
            .background(Color.fwbSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.fwbLine, lineWidth: 1)
            }
    }
}

private extension View {
    func nutritionInputSurface() -> some View {
        modifier(NutritionInputSurfaceModifier())
    }
}

private struct NutritionTargetsPlaceholder: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Nutrition")
                Text("Calories and macros")
                    .font(FWBFont.title.weight(.bold))
            }

            FWBRule()
            LazyVGrid(columns: columns, spacing: 12) {
                NutritionTargetMetric(title: "Calories", value: "0 kcal")
                NutritionTargetMetric(title: "Protein", value: "0 g")
                NutritionTargetMetric(title: "Carbs", value: "0 g")
                NutritionTargetMetric(title: "Fat", value: "0 g")
            }
        }
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading nutrition targets")
    }
}

#if DEBUG
#Preview("Calories and macros") {
    NavigationStack {
        NutritionTargetsView(store: ClientProgramStore(previewProgram: .preview))
    }
    .preferredColorScheme(.light)
}
#endif
