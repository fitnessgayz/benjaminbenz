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
