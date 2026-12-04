import SwiftUI
import Supabase

private enum QuarterGoalLoadError: Error { case unavailable }

@MainActor
final class QuarterlyGoalStore: ObservableObject {
    @Published var plans: [QuarterlyGoals] = []
    @Published var badges: [QuarterGoalBadge] = []
    @Published var isLoading = true
    @Published var isSaving = false
    @Published var message: String?
    @Published var error: String?
    private let email: String
    private let history = WorkoutHistoryStore()
    private var workouts: [String] = [], visits: [String] = []
    private var measurements: [QuarterMeasurement] = []
    private var revision = UUID()
    private(set) var clientID: UUID?
    init(email: String) { self.email = email }
    var currentQuarter: String { QuarterGoalEngine.quarterStart(for: AchievementDisplay.today) }
    var currentPlan: QuarterlyGoals? { plans.first { $0.id == currentQuarter } }
    var newPlan: QuarterlyGoals? { clientID.map { QuarterlyGoals(clientID: $0, quarterStart: currentQuarter) } }
    private var isPreview: Bool {
#if DEBUG
        return email == "preview.client@example.com" && ProcessInfo.processInfo.arguments.contains("--ui-audit")
#else
        return false
#endif
    }
    func load() async {
        let request = UUID(); revision = request
        isLoading = true; error = nil
        defer { if revision == request { isLoading = false } }
        if isPreview {
            clientID = UUID(uuidString: "A11D17A0-0000-4000-8000-000000000001")!
            var goal = newPlan!; goal.weightTarget = 180; goal.bodyfatTarget = 18
            plans = [goal]; workouts = [currentQuarter, currentQuarter, currentQuarter]
            visits = [currentQuarter]; measurements = []
            updateBadges(); return
        }
        do {
            let client = AppConfiguration.supabase, user = try await client.auth.session.user
            guard user.email?.lowercased() == email.lowercased() else { throw QuarterGoalLoadError.unavailable }
            let saved: [QuarterlyGoals] = try await client.from("client_quarterly_goals").select()
                .eq("client_id", value: user.id.uuidString).order("quarter_start", ascending: false).execute().value
            await history.reload(email: email)
            guard history.hasCompleteHistory, history.state == .loaded else { throw QuarterGoalLoadError.unavailable }
            let from = min(saved.map(\.quarterStart).min() ?? currentQuarter, currentQuarter)
            var gym: [GymVisit] = [], gymOffset = 0
            while true {
                let page: [GymVisit] = try await client.from("client_gym_checkins").select("client_email,entry_date")
                    .eq("client_email", value: email.lowercased()).gte("entry_date", value: from).lte("entry_date", value: AchievementDisplay.today)
                    .order("entry_date", ascending: true).range(from: gymOffset, to: gymOffset + 999).execute().value
                gym.append(contentsOf: page)
                if page.count < 1000 { break }; gymOffset += 1000
            }
            // Paginate measurements so a long history never silently truncates badges.
            var entries: [QuarterMeasurement] = [], offset = 0
            while true {
                let page: [QuarterMeasurement] = try await client.from("client_progress").select("entry_date,bodyweight,bodyfat")
                    .eq("client_email", value: email.lowercased()).gte("entry_date", value: from).lte("entry_date", value: AchievementDisplay.today)
                    .order("entry_date", ascending: true).order("id", ascending: true).range(from: offset, to: offset + 999).execute().value
                entries.append(contentsOf: page)
                if page.count < 1000 { break }; offset += 1000
            }
            try Task.checkCancellation()
            guard revision == request, client.auth.currentUser?.id == user.id else { return }
            clientID = user.id; plans = saved
            workouts = ClientAchievementEngine.completedWorkoutDates(records: history.sessions.flatMap(\.records), today: AchievementDisplay.today)
            visits = gym.map(\.entryDate); measurements = entries; updateBadges()
        } catch is CancellationError { } catch {
            guard revision == request else { return }
            self.error = "Quarterly goals could not be refreshed. Connect and try again."
        }
    }
    func save(_ plan: QuarterlyGoals) async -> Bool {
        guard !isSaving, plan.isValid, plan.clientID == clientID, plan.quarterStart == currentQuarter else { return false }
        isSaving = true; message = nil
        defer { isSaving = false }
        if isPreview { plans = [plan]; updateBadges(); return true }
        do {
            let client = AppConfiguration.supabase, user = try await client.auth.session.user
            guard user.id == plan.clientID, user.email?.lowercased() == email.lowercased() else { throw QuarterGoalLoadError.unavailable }
            let saved: [QuarterlyGoals] = try await client.from("client_quarterly_goals")
                .upsert(plan, onConflict: "client_id,quarter_start").select().execute().value
            guard client.auth.currentUser?.id == user.id, let confirmed = saved.first, confirmed == plan else { throw QuarterGoalLoadError.unavailable }
            plans.removeAll { $0.id == confirmed.id }; plans.insert(confirmed, at: 0)
            updateBadges(); message = "Quarterly goals saved. Your coach can review them."
            return true
        } catch { message = "Your goals could not be saved. Your answers are still here; try again."; return false }
    }
    private func updateBadges() {
        badges = plans.flatMap { QuarterGoalEngine.evaluate($0, workouts: workouts, visits: visits, measurements: measurements, today: AchievementDisplay.today) }
    }
}

struct QuarterlyGoalsPanel: View {
    @StateObject private var store: QuarterlyGoalStore
    @State private var editor: QuarterlyGoals?
    var badgesOnly = false
    init(clientEmail: String, badgesOnly: Bool = false) {
        _store = StateObject(wrappedValue: QuarterlyGoalStore(email: clientEmail))
        self.badgesOnly = badgesOnly
    }
    var body: some View {
        Group {
            if badgesOnly { content.fwbCard() }
            else { content }
        }
        .task { await store.load() }
        .onReceive(NotificationCenter.default.publisher(for: .fwbForegroundRefresh)) { _ in guard editor == nil else { return }; Task { await store.load() } }
        .sheet(item: $editor) { goal in QuarterlyGoalEditor(store: store, goal: goal) }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(badgesOnly ? "Quarterly goal badges" : "Goals for the quarter", systemImage: "target")
                .font(FWBFont.sized(22).weight(.bold)).foregroundStyle(Color.fwbWarmWhite)
            Text(QuarterGoalEngine.label(store.currentQuarter)).font(FWBFont.subheadline.weight(.semibold)).foregroundStyle(Color.fwbLime)
            Text("Plan your workouts and gym visits separately. Earn badges for a week, a month, the full quarter, and optional body goals.")
                .foregroundStyle(Color.fwbMuted)
            if store.isLoading { ProgressView("Loading goals…") }
            else if let error = store.error {
                Text(error).foregroundStyle(Color.fwbMuted)
                Button("Try again") { Task { await store.load() } }.buttonStyle(FWBSecondaryButtonStyle())
            } else {
                if !badgesOnly {
                    Button(store.currentPlan == nil ? "Set quarterly goals" : "Edit quarterly goals") { editor = store.currentPlan ?? store.newPlan }
                        .buttonStyle(FWBSecondaryButtonStyle()).accessibilityIdentifier("quarterGoals.edit")
                }
                if store.plans.isEmpty { Text("Set goals in your fitness questionnaire to start earning quarterly badges.").foregroundStyle(Color.fwbMuted) }
                else {
                    ForEach(store.plans) { plan in
                        if plan.id != store.currentQuarter { Text(QuarterGoalEngine.label(plan.id)).font(FWBFont.headline).foregroundStyle(Color.fwbLime) }
                        if !badgesOnly, !plan.motivation.isEmpty { Text(plan.motivation).foregroundStyle(Color.fwbWarmWhite) }
                        ForEach(store.badges.filter { $0.id.hasPrefix(plan.id + ":") }) { badge in QuarterGoalBadgeRow(badge: badge) }
                    }
                }
                if let message = store.message { Text(message).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct QuarterGoalBadgeRow: View {
    let badge: QuarterGoalBadge
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: badge.unlocked ? "medal.fill" : badge.icon)
                .font(.system(size: 24, weight: .semibold)).foregroundStyle(badge.unlocked ? Color.fwbLime : Color.fwbLime)
                .frame(width: 48, height: 48).background(Color.fwbBackground, in: RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 5) {
                Text(badge.title).font(FWBFont.subheadline.weight(.bold)).foregroundStyle(Color.fwbWarmWhite)
                Text(badge.detail).font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                if let earned = badge.earnedOn { Text("Earned \(earned)").font(FWBFont.footnote.weight(.semibold)).foregroundStyle(Color.fwbLime) }
                else if badge.target > 1 {
                    ProgressView(value: badge.progress).tint(Color.fwbLime)
                    Text("\(Int(badge.current)) / \(Int(badge.target)) · best period this quarter").font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                } else { Text("Keep tracking in Stats & measurements").font(FWBFont.footnote).foregroundStyle(Color.fwbMuted) }
            }
        }.padding(.vertical, 8).accessibilityElement(children: .combine)
    }
}

private struct QuarterlyGoalEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: QuarterlyGoalStore
    @State var goal: QuarterlyGoals
    @State private var weight = ""
    @State private var bodyfat = ""
    @State private var validation: String?
    var body: some View {
        NavigationStack {
            Form {
                Section(QuarterGoalEngine.label(goal.id)) {
                    Text("What would you like to achieve this quarter?").foregroundStyle(Color.fwbMuted)
                    TextField("Your focus or motivation", text: $goal.motivation, axis: .vertical)
                }.listRowBackground(Color.fwbCard)
                Section("Completed workouts") {
                    Stepper("Per week: \(goal.workoutsWeek)", value: $goal.workoutsWeek, in: 1...21)
                    Stepper("Per month: \(goal.workoutsMonth)", value: $goal.workoutsMonth, in: 1...93)
                    Stepper("This quarter: \(goal.workoutsQuarter)", value: $goal.workoutsQuarter, in: 1...279)
                }.listRowBackground(Color.fwbCard)
                Section("Gym visits · counted separately") {
                    Stepper("Per week: \(goal.visitsWeek)", value: $goal.visitsWeek, in: 1...7)
                    Stepper("Per month: \(goal.visitsMonth)", value: $goal.visitsMonth, in: 1...31)
                    Stepper("This quarter: \(goal.visitsQuarter)", value: $goal.visitsQuarter, in: 1...92)
                }.listRowBackground(Color.fwbCard)
                Section("Body goals · optional") {
                    LabeledContent("Target weight (lb)") { TextField("Optional", text: $weight).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    Picker("Weight target", selection: $goal.weightDirection) {
                        Text("At or below").tag("at_or_below"); Text("At or above").tag("at_or_above")
                    }
                    LabeledContent("Target body fat (%)") { TextField("Optional", text: $bodyfat).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    Text("Leave either target blank to skip it. Badges use measurements saved in this quarter; you can choose goals with your coach.").font(FWBFont.footnote).foregroundStyle(Color.fwbMuted)
                }.listRowBackground(Color.fwbCard)
                Section {
                    if let validation { Text(validation).foregroundStyle(Color.fwbRed) }
                    if let message = store.message { Text(message).foregroundStyle(Color.fwbMuted) }
                    Button(store.isSaving ? "Saving…" : "Save quarterly goals") { Task { await save() } }
                        .disabled(store.isSaving).accessibilityIdentifier("quarterGoals.save")
                }.listRowBackground(Color.fwbCard)
            }.scrollContentBackground(.hidden).background(Color.fwbBackground)
            .foregroundStyle(Color.fwbWarmWhite).navigationTitle("Quarterly goals").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(store.isSaving) } }
            .tint(Color.fwbLime)
            .onAppear { weight = goal.weightTarget.map { String($0) } ?? ""; bodyfat = goal.bodyfatTarget.map { String($0) } ?? "" }
        }
    }
    private func save() async {
        validation = nil
        let w = weight.trimmingCharacters(in: .whitespaces), b = bodyfat.trimmingCharacters(in: .whitespaces)
        goal.weightTarget = w.isEmpty ? nil : Double(w); goal.bodyfatTarget = b.isEmpty ? nil : Double(b)
        guard (w.isEmpty || goal.weightTarget != nil), (b.isEmpty || goal.bodyfatTarget != nil), goal.isValid else {
            validation = "Enter valid positive targets. Body fat must be below 100%."; return
        }
        if await store.save(goal) { dismiss() }
    }
}
