import Foundation

/// Health reads and account sharing have separate, initially empty selections.
@MainActor
final class AppleHealthImportStore: ObservableObject {
    static let shared = AppleHealthImportStore()
    @Published private(set) var account: SignedInAccount?
    @Published private(set) var selectedCategories: Set<AppleHealthImportCategory> = []
    @Published private(set) var snapshot: AppleHealthImportSnapshot?
    @Published private(set) var isWorking = false
    @Published private(set) var refreshedAt: Date?
    @Published private(set) var sharedCategories: Set<AppleHealthImportCategory> = []
    @Published private(set) var sharingLoaded = false
    @Published private(set) var isUpdatingSharing = false
    @Published private(set) var sharingMessage = "Sharing is off until you choose categories below."
    @Published private(set) var message = "Choose the information you want to view, then allow access in Apple Health."
    private let reader: any AppleHealthImportReading
    private let defaults: UserDefaults
    private let repository: (any AppleHealthImportRepository)?
    private var generation = 0
    private var sharingRevision = 0
    private var observerTask: Task<Void, Never>?
    private var lastAttempt: Date?
    var isAvailable: Bool { reader.isAvailable }

    init(reader: (any AppleHealthImportReading)? = nil, defaults: UserDefaults = .standard,
         repository: (any AppleHealthImportRepository)? = nil) {
        self.reader = reader ?? AppleHealthImportReader()
        self.defaults = defaults
        // Injected readers used by previews/tests never reach a real backend.
        self.repository = repository ?? (reader == nil ? SupabaseAppleHealthImportRepository() : nil)
    }

    /// Call with nil on sign-out and the signed-in account on authentication changes.
    /// Only category choices are stored; readable health values stay in memory.
    func configure(account: SignedInAccount?) {
        guard self.account != account else { return }
        generation += 1
        observerTask?.cancel()
        reader.stopObserving()
        self.account = account
        snapshot = nil; refreshedAt = nil; lastAttempt = nil; isWorking = false
        sharedCategories = []; sharingLoaded = false; isUpdatingSharing = false
        sharingMessage = "Choose which categories to share with your FWB account and coach."
        selectedCategories = Set((account.flatMap { defaults.stringArray(forKey: key($0)) } ?? []).compactMap(AppleHealthImportCategory.init(rawValue:)))
        message = "Choose the information you want to view, then allow access in Apple Health."
        observe()
    }

    func select(_ category: AppleHealthImportCategory, enabled: Bool) {
        guard let account, !isWorking, !isUpdatingSharing else { return }
        if enabled { selectedCategories.insert(category) } else { selectedCategories.remove(category) }
        defaults.set(selectedCategories.map(\.rawValue), forKey: key(account))
        snapshot = snapshot?.filtered(to: selectedCategories)
        observe()
    }

    func requestAccess() async {
        guard !selectedCategories.isEmpty, !isWorking, account != nil else { return }
        let token = generation
        isWorking = true
        do {
            try await reader.requestAccess(to: selectedCategories)
            guard token == generation else { return }
            // Prompt completion does not reveal whether read access was granted.
            message = "Health permission choices saved. Checking for available information…"
            isWorking = false
            await refresh(force: true)
        } catch {
            guard token == generation else { return }
            isWorking = false
            message = "Apple Health could not be opened. Try again on your iPhone."
        }
    }

    func refresh(force: Bool = false, now: Date = Date()) async {
        guard account != nil, !selectedCategories.isEmpty, !isWorking else { return }
        guard force || lastAttempt == nil || now.timeIntervalSince(lastAttempt!) > 180 else { return }
        let token = generation
        lastAttempt = now; isWorking = true
        defer { if token == generation { isWorking = false } }
        do {
            let result = try await reader.read(categories: selectedCategories, now: now)
            guard token == generation, !Task.isCancelled else { return }
            snapshot = result; refreshedAt = now
            message = result.workouts.isEmpty && result.daily.isEmpty
                ? "No readable information in the last 30 days. You may have no records, or Apple Health access may be off."
                : "Available information refreshed. Missing values mean no readable data; they are not zero."
            if !sharingLoaded { await loadSharing() }
            guard token == generation, !Task.isCancelled else { return }
            let consented = sharedCategories.intersection(selectedCategories)
            if let repository, sharingLoaded, !consented.isEmpty, let account {
                do {
                    try await repository.sync(result, categories: consented, account: account)
                    guard token == generation else { return }
                    sharingMessage = "Selected information synced to your FWB account and coach."
                } catch {
                    guard token == generation else { return }
                    sharingMessage = "Device readings refreshed, but sharing could not finish. Refresh to retry."
                }
            }
        } catch {
            guard token == generation else { return }
            message = "The refresh did not finish. Previously loaded information is still shown. Try again."
        }
    }

    func clearLocalData() {
        generation += 1
        observerTask?.cancel()
        reader.stopObserving()
        if let account { defaults.removeObject(forKey: key(account)) }
        selectedCategories = []; snapshot = nil; refreshedAt = nil; lastAttempt = nil; isWorking = false
        message = "Apple Health viewing is off and the local preview was cleared. Your records in Apple Health are unchanged."
    }

    func loadSharing() async {
        guard let account, let repository, !isUpdatingSharing else { return }
        let token = generation
        let revision = sharingRevision
        do {
            let categories = try await repository.sharedCategories(account: account)
            guard token == generation, revision == sharingRevision, !Task.isCancelled else { return }
            sharedCategories = categories; sharingLoaded = true
            sharingMessage = categories.isEmpty ? "Sharing is off." : "Only selected categories are shared. Turn off a category to delete its imported FWB data."
        } catch {
            guard token == generation, revision == sharingRevision else { return }
            sharingLoaded = false
            sharingMessage = "Sharing is unavailable. Your device readings remain available. Try again later."
        }
    }

    /// Called only after the user confirms the category and FWB/coach destination.
    func setSharing(_ categories: Set<AppleHealthImportCategory>) async {
        guard let account, let repository, sharingLoaded, !isUpdatingSharing, !isWorking,
              categories.subtracting(sharedCategories).isSubset(of: selectedCategories) else { return }
        let token = generation
        sharingRevision += 1
        isUpdatingSharing = true
        do {
            try await repository.setSharedCategories(categories, account: account)
            guard token == generation else { return }
            sharedCategories = categories
            sharingMessage = categories.isEmpty ? "Sharing stopped and imported FWB data deleted. Apple Health and manual logs are unchanged." : "Sharing choices saved. Refreshing selected information…"
            isUpdatingSharing = false
            if !categories.isEmpty { await refresh(force: true) }
        } catch {
            guard token == generation else { return }
            isUpdatingSharing = false
            // A lost response can hide a successful revoke. Reconcile with the server.
            await loadSharing()
            guard token == generation else { return }
            sharingMessage = "Could not confirm the change. The switches show the latest confirmed sharing choices; try again."
        }
    }

    private func key(_ account: SignedInAccount) -> String { "appleHealthReadCategories.\(account.id.uuidString.lowercased())" }
    private func observe() {
        reader.observe(categories: selectedCategories) { [weak self] in
            guard let self else { return }
            observerTask?.cancel()
            observerTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                await self?.refresh(force: true)
            }
        }
    }
}
