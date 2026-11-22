import XCTest
@testable import FWBCoach

final class CommunityAvatarTests: XCTestCase {
    func testCustomEmojiRoundTripsAcrossCommunityDisplays() {
        for emoji in ["🔥", "👩🏽‍💻", "🇺🇸", "❤️", "1️⃣"] {
            let id = CommunityAvatar.customID(for: emoji)
            XCTAssertNotNil(id, "Expected \(emoji) to be accepted")
            XCTAssertTrue(CommunityAvatar.isValidID(id ?? ""))
            XCTAssertEqual(CommunityAvatar.emoji(for: id ?? ""), emoji)
        }
        XCTAssertEqual(CommunityAvatar.emoji(for: "runner"), "🏃")
    }

    func testInvalidCustomAvatarsCannotBeSavedOrRendered() {
        for value in ["", "hello", "A", "🔥🔥", "🔥 text", String(repeating: "🔥", count: 20)] {
            XCTAssertNil(CommunityAvatar.customID(for: value))
        }
        XCTAssertFalse(CommunityAvatar.isValidID("emoji:<script>"))
        XCTAssertEqual(CommunityAvatar.emoji(for: "emoji:<script>"), "💪")
    }
}

@MainActor
final class AutoWorkoutSharingTests: XCTestCase {
    private let first = UUID()
    private let second = UUID()

    func testFirstVisitChoiceIsExplicitAndNotNowDoesNotReappear() async {
        let fixture = Fixture()
        let store = AutoWorkoutSharingStore(repository: fixture)
        XCTAssertFalse(store.shouldPrompt(for: first))
        XCTAssertTrue(fixture.writes.isEmpty)
        await store.load(for: first)
        XCTAssertTrue(store.shouldPrompt(for: first))
        XCTAssertTrue(fixture.writes.isEmpty)

        let confirmed = await store.choose(false, for: first)
        XCTAssertTrue(confirmed)
        XCTAssertEqual(fixture.writes.map(\.enabled), [false])
        let reopened = AutoWorkoutSharingStore(repository: fixture)
        await reopened.load(for: first)
        XCTAssertFalse(reopened.shouldPrompt(for: first))
        XCTAssertEqual(reopened.record(for: first)?.enabled, false)
    }

    func testConfirmationFailureDoesNotClaimEnabledAndOtherAccountIsPrivate() async {
        let fixture = Fixture()
        let store = AutoWorkoutSharingStore(repository: fixture)
        await store.load(for: first)
        fixture.rejectWrites = true
        let rejected = await store.choose(true, for: first)
        XCTAssertFalse(rejected)
        XCTAssertEqual(store.record(for: first)?.enabled, false)
        XCTAssertNotNil(store.saveError(for: first))

        fixture.rejectWrites = false
        let confirmed = await store.choose(true, for: first)
        XCTAssertTrue(confirmed)
        XCTAssertEqual(store.record(for: first)?.enabled, true)
        await store.load(for: second)
        XCTAssertTrue(store.shouldPrompt(for: second))
        XCTAssertNil(store.record(for: first))
        let staleAccount = await store.choose(false, for: first)
        XCTAssertFalse(staleAccount)
        XCTAssertEqual(fixture.writes.map(\.enabled), [true])
    }

    func testUnavailablePreferenceAndFeedRemainSafe() async {
        let fixture = Fixture()
        fixture.unavailable = true
        let store = AutoWorkoutSharingStore(repository: fixture)
        await store.load(for: first)
        XCTAssertFalse(store.shouldPrompt(for: first))
        XCTAssertNil(store.record(for: first))
        XCTAssertTrue(store.posts(for: first).isEmpty)
        let rejected = await store.choose(true, for: first)
        XCTAssertFalse(rejected)
        XCTAssertTrue(fixture.writes.isEmpty)
        fixture.unavailable = false
        await store.load(for: first)
        XCTAssertEqual(store.posts(for: first).map(\.activityDay), ["2026-11-22"])
        XCTAssertTrue(store.posts(for: second).isEmpty)
    }

    func testFirstVisitSavesOnlySelectionsAndNeverEnablesUnsupportedAchievements() async {
        let fixture = ActivityFixture()
        let store = AutoWorkoutSharingStore(repository: fixture)
        await store.load(for: first)
        XCTAssertEqual(store.promptChoices(for: first), [.workouts, .checkIns])
        XCTAssertEqual(store.unavailableChoices(for: first), [.achievements])
        XCTAssertTrue(fixture.decisions.isEmpty)
        let rejected = await store.chooseFromPrompt([.achievements], for: first)
        XCTAssertFalse(rejected)
        XCTAssertTrue(fixture.decisions.isEmpty)
        let accepted = await store.chooseFromPrompt([.checkIns], for: first)
        XCTAssertTrue(accepted)
        XCTAssertEqual(fixture.decisions, [[.workouts: false, .checkIns: true]])
        XCTAssertEqual(store.record(for: first, category: .workouts)?.enabled, false)
        XCTAssertEqual(store.record(for: first, category: .checkIns)?.enabled, true)
        XCTAssertNil(store.record(for: first, category: .achievements))
        XCTAssertFalse(store.shouldPrompt(for: first))
        XCTAssertEqual(store.posts(for: first).map(\.category), [.checkIns])
    }

    func testNotNowKeepsExistingWorkoutConsentAndNewCategoryCanChangeLater() async {
        let fixture = ActivityFixture()
        fixture.values[.workouts] = true
        let store = AutoWorkoutSharingStore(repository: fixture)
        await store.load(for: first)
        XCTAssertEqual(store.promptChoices(for: first), [.checkIns])
        let declined = await store.chooseFromPrompt([], for: first)
        XCTAssertTrue(declined)
        XCTAssertEqual(fixture.decisions, [[.checkIns: false]])
        XCTAssertEqual(store.record(for: first)?.enabled, true)
        let enabled = await store.choose(true, category: .checkIns, for: first)
        XCTAssertTrue(enabled)
        let disabled = await store.choose(false, category: .checkIns, for: first)
        XCTAssertTrue(disabled)
        XCTAssertEqual(store.record(for: first)?.enabled, true)
        XCTAssertEqual(store.record(for: first, category: .checkIns)?.enabled, false)
        XCTAssertEqual(fixture.firstVisits, [true, false, false])
    }

    private final class ActivityFixture: AutoWorkoutSharingRepository {
        var values: [AutoShareCategory: Bool] = [:]
        var decisions: [[AutoShareCategory: Bool]] = []
        var firstVisits: [Bool] = []
        func read(owner: UUID) async throws -> AutoWorkoutSharingRecord { record(.workouts) }
        func write(_ enabled: Bool, owner: UUID) async throws -> AutoWorkoutSharingRecord {
            XCTFail("Multi-category fixture should never use legacy setter")
            return record(.workouts)
        }
        func readChoices(owner: UUID) async throws -> AutoActivitySharingChoices { snapshot }
        func writeChoices(_ choices: [AutoShareCategory: Bool], owner: UUID,
                          firstVisit: Bool) async throws -> AutoActivitySharingChoices {
            decisions.append(choices)
            firstVisits.append(firstVisit)
            values.merge(choices) { _, next in next }
            return snapshot
        }
        func feed(owner: UUID) async throws -> [AnonymousWorkoutCompletion] {
            try JSONDecoder().decode([AnonymousWorkoutCompletion].self, from: Data("""
              [{"post_id":"1E85AB37-F46E-4378-8080-35ACADBBE428","activity_day":"2026-11-22","kind":"check_ins","headline":"Ignored"},
               {"post_id":"5EC1FA9C-5B10-4926-999B-7241323C2E41","activity_day":"2026-11-22","kind":"achievements","headline":"Unavailable"}]
              """.utf8))
        }
        private var snapshot: AutoActivitySharingChoices {
            .init(workouts: record(.workouts), checkIns: record(.checkIns), achievements: record(.achievements))
        }
        private func record(_ category: AutoShareCategory) -> AutoWorkoutSharingRecord {
            .init(enabled: values[category] == true,
                  decidedAt: values[category].map { _ in "2026-11-22T00:00:00Z" },
                  capability: category != .achievements)
        }
    }

    private final class Fixture: AutoWorkoutSharingRepository {
        var records: [UUID: AutoWorkoutSharingRecord] = [:]
        var writes: [(owner: UUID, enabled: Bool)] = []
        var rejectWrites = false
        var unavailable = false

        func read(owner: UUID) async throws -> AutoWorkoutSharingRecord {
            if unavailable { throw FixtureError.unavailable }
            if let record = records[owner] { return record }
            return try JSONDecoder().decode(AutoWorkoutSharingRecord.self,
                from: Data(#"{"enabled":false,"decided_at":null}"#.utf8))
        }

        func write(_ enabled: Bool, owner: UUID) async throws -> AutoWorkoutSharingRecord {
            if rejectWrites { throw FixtureError.unavailable }
            writes.append((owner, enabled))
            let record = try JSONDecoder().decode(AutoWorkoutSharingRecord.self,
                from: Data(#"{"enabled":\#(enabled),"decided_at":"2026-11-22T00:00:00Z"}"#.utf8))
            records[owner] = record
            return record
        }

        func feed(owner: UUID) async throws -> [AnonymousWorkoutCompletion] {
            if unavailable { throw FixtureError.unavailable }
            return try JSONDecoder().decode([AnonymousWorkoutCompletion].self,
                from: Data(#"[{"post_id":"1E85AB37-F46E-4378-8080-35ACADBBE428","workout_day":"2026-11-22","headline":"Completed a workout"}]"#.utf8))
        }

        private enum FixtureError: Error { case unavailable }
    }
}

@MainActor
final class SocialProfilePromptTests: XCTestCase {
    func testUnknownAndExistingProfilesNeverClaimThenConfirmedAbsenceOffersOnce() throws {
        let id = UUID()
        let suite = "SocialProfilePromptTests.\(id)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertFalse(SocialProfilePromptGate.claimIfNeeded(accountID: id, hasProfile: nil, defaults: defaults))
        XCTAssertFalse(SocialProfilePromptGate.claimIfNeeded(accountID: id, hasProfile: true, defaults: defaults))
        XCTAssertTrue(SocialProfilePromptGate.claimIfNeeded(accountID: id, hasProfile: false, defaults: defaults))
        let reopenedDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertFalse(SocialProfilePromptGate.claimIfNeeded(accountID: id, hasProfile: false, defaults: reopenedDefaults))
        XCTAssertTrue(SocialProfilePromptGate.claimIfNeeded(accountID: UUID(), hasProfile: false, defaults: defaults))
    }
}

final class SharedSquadBadgeCatalogTests: XCTestCase {
    struct Entry: Equatable { let id: String }
    func testOnlyReturnedKnownBadgeIDsAppearWithoutDuplicates() {
        let catalog = [Entry(id: "one"), Entry(id: "two"), Entry(id: "three")]
        XCTAssertEqual(SharedSquadBadgeCatalog.match(ids: ["three", "unknown", "one", "one"], catalog: catalog, id: \.id),
                       [catalog[0], catalog[2]])
        XCTAssertEqual(SharedSquadBadgeCatalog.match(ids: [], catalog: catalog, id: \.id), [])
    }
}
