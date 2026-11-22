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
        XCTAssertEqual(store.posts(for: first).map(\.workoutDay), ["2026-11-22"])
        XCTAssertTrue(store.posts(for: second).isEmpty)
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
