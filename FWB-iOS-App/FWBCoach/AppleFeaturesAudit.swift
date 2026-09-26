#if DEBUG
import SwiftUI

/// Simulator-only fixtures: no account authentication, HealthKit or network reads.
struct AppleFeaturesAuditView: View {
    private let account = SignedInAccount(id: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!, email: "fixture@example.test")
    @StateObject private var health = AppleHealthImportStore(reader: AuditHealthReader(), defaults: UserDefaults(suiteName: "fwb.apple.audit")!, repository: AuditHealthRepository())
    var body: some View {
        NavigationStack {
            List {
                Text("Apple feature preview · fixture data").font(.caption)
                NavigationLink("Apple Health") { AppleHealthImportSettingsView(account: account, store: health) }
                NavigationLink("Apple Watch & widgets") { AppleWorkoutFeaturesView() }
            }.navigationTitle("FWB Apple features")
        }.tint(Color.fwbLime)
    }
}
@MainActor
private final class AuditHealthReader: AppleHealthImportReading {
    var isAvailable: Bool { true }
    func requestAccess(to categories: Set<AppleHealthImportCategory>) async throws {}
    func read(categories: Set<AppleHealthImportCategory>, now: Date) async throws -> AppleHealthImportSnapshot {
        AppleHealthImportSnapshot(since: now.addingTimeInterval(-86400), daily: [AppleHealthDailySummary(date: AppleHealthImportRules.day(now), steps: 7000, sleepMinutes: 450, restingHeartRate: 60, hrvMS: 50, bodyWeightKG: 80)]).filtered(to: categories)
    }
    func observe(categories: Set<AppleHealthImportCategory>, changed: @escaping @MainActor () -> Void) {}
    func stopObserving() {}
}
@MainActor
private final class AuditHealthRepository: AppleHealthImportRepository {
    private var categories: Set<AppleHealthImportCategory> = []
    func sharedCategories(account: SignedInAccount) async throws -> Set<AppleHealthImportCategory> { categories }
    func setSharedCategories(_ categories: Set<AppleHealthImportCategory>, account: SignedInAccount) async throws { self.categories = categories }
    func sync(_ snapshot: AppleHealthImportSnapshot, categories: Set<AppleHealthImportCategory>, account: SignedInAccount) async throws {}
}
#endif
