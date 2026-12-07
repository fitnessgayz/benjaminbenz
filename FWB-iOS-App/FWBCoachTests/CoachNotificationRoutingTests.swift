import XCTest
@testable import FWBCoach

final class SpotterProfessionalProfileTests: XCTestCase {
    func testInstructorDecodesAsItsOwnProfileTypeAndCanStayHidden() throws {
        var own = SpotterProfile()
        own.instructorProfile = SpotterTrainerProfile(specialties: "Cycling",
                                                      showTrainerProfile: false, profileType: .fitnessInstructor)
        let decoded = try JSONDecoder().decode(SpotterProfile.self, from: JSONEncoder().encode(own))
        XCTAssertNil(decoded.trainerProfile)
        XCTAssertEqual(decoded.professionalProfile?.kind, .fitnessInstructor)
        XCTAssertEqual(decoded.professionalProfile?.isVisible, false)
        XCTAssertEqual(decoded.professionalProfile?.specialties, "Cycling")
    }

    func testLegacyTrainerAndDiscoverySelectionRemainCompatible() throws {
        let trainer = SpotterTrainerProfile(specialties: "Strength")
        let decoded = try JSONDecoder().decode(SpotterTrainerProfile.self, from: JSONEncoder().encode(trainer))
        XCTAssertEqual(decoded.kind, .personalTrainer)
        XCTAssertTrue(decoded.isVisible)

        var filters = SpotterDiscoveryFilters(trainersOnly: true)
        XCTAssertEqual(filters.professionalKind, .personalTrainer)
        filters.professionalKind = .fitnessInstructor
        let saved = try JSONDecoder().decode(SpotterDiscoveryFilters.self, from: JSONEncoder().encode(filters))
        XCTAssertEqual(saved.professionalKind, .fitnessInstructor)
        XCTAssertNil(saved.trainersOnly)
        filters.professionalKind = nil
        XCTAssertEqual(filters, SpotterDiscoveryFilters())
    }
}

final class SquadNotificationRoutingTests: XCTestCase {
    func testOnlyTheRecipientCanRouteTheExactSquadRequestAction() {
        let account = SignedInAccount(id: UUID(), email: "client@example.invalid")
        let url = "/client-dashboard.html?tab=community&squad=1"
        func notification(kind: String = "general", path: String? = nil, owner: UUID? = nil) -> ClientNotification {
            ClientNotification(id: UUID(), userID: owner ?? account.id, kind: kind, title: "Squad request",
                               body: "Review the request", createdAt: "2026-11-22T12:00:00Z", readAt: nil,
                               webURL: path)
        }

        XCTAssertTrue(notification(path: url).opensSquadRequests(for: account))
        XCTAssertFalse(notification(path: url, owner: UUID()).opensSquadRequests(for: account))
        XCTAssertFalse(notification(kind: "achievement", path: url).opensSquadRequests(for: account))
        XCTAssertFalse(notification().opensSquadRequests(for: account))
        for path in ["https://example.invalid" + url, "//example.invalid" + url,
                     url + "&squad=0", "/client-dashboard.html?tab=community"] {
            XCTAssertFalse(notification(path: path).opensSquadRequests(for: account), path)
        }
    }

    func testPushOnlySuppliesAValidCandidateID() {
        let id = UUID()
        XCTAssertEqual(SquadNotificationTapRouter.candidateID(["kind": "general", "notification_id": id.uuidString]), id)
        XCTAssertNil(SquadNotificationTapRouter.candidateID(["kind": "general", "notification_id": "invalid"]))
        XCTAssertNil(SquadNotificationTapRouter.candidateID(["kind": "coach_reply", "notification_id": id.uuidString]))
        XCTAssertNil(SquadNotificationTapRouter.candidateID(["kind": "general", "web_url": "/client-dashboard.html?tab=community&squad=1"]))
    }
}

final class SpotterNotificationRoutingTests: XCTestCase {
    func testOnlyTheClientRecipientCanOpenTheExactSpotterRequestRoute() {
        let account = SignedInAccount(id: UUID(), email: "client@example.invalid")
        let otherClient = SignedInAccount(id: UUID(), email: "other@example.invalid")
        let coach = SignedInAccount(id: account.id, email: account.email, role: .coach)
        let route = "/client-spotter.html#requests"

        func notification(kind: String = "general", url: String?) -> ClientNotification {
            ClientNotification(id: UUID(), userID: account.id, kind: kind, title: "Spotter connection request",
                               body: "Review the request", createdAt: "2026-11-28T12:00:00Z", readAt: nil,
                               webURL: url)
        }

        let request = notification(url: route)
        XCTAssertEqual(request.category, .spotterRequest)
        XCTAssertTrue(request.opensSpotterRequests(for: account))
        XCTAssertFalse(request.opensSquadRequests(for: account))
        XCTAssertFalse(request.opensSpotterRequests(for: otherClient))
        XCTAssertFalse(request.opensSpotterRequests(for: coach))
        XCTAssertFalse(notification(kind: "achievement", url: route).opensSpotterRequests(for: account))
        XCTAssertFalse(notification(kind: "spotter_request", url: route).opensSpotterRequests(for: account))
        XCTAssertFalse(notification(url: nil).opensSpotterRequests(for: account))
        for url in ["https://example.invalid" + route, "//example.invalid" + route, "/client-spotter.html",
                    "/client-spotter.html#discover", "/client-spotter.html?x=1#requests",
                    "/client-dashboard.html?tab=community&squad=1"] {
            XCTAssertFalse(notification(url: url).opensSpotterRequests(for: account), url)
        }
    }
}

final class FeedbackNotificationRoutingTests: XCTestCase {
    func testOnlyTheClientRecipientCanOpenTheExactFeedbackRoute() {
        let account = SignedInAccount(id: UUID(), email: "client@example.invalid")
        let otherClient = SignedInAccount(id: UUID(), email: "other@example.invalid")
        let coach = SignedInAccount(id: account.id, email: account.email, role: .coach)
        let route = "/client-dashboard.html?tab=profile&feedback=1"

        func notification(kind: String = "general", url: String?) -> ClientNotification {
            ClientNotification(id: UUID(), userID: account.id, kind: kind, title: "Thanks for testing GRUNTR",
                               body: "Share your feedback", createdAt: "2026-12-03T12:00:00Z", readAt: nil,
                               webURL: url)
        }

        XCTAssertTrue(notification(url: route).opensFeedback(for: account))
        XCTAssertFalse(notification(url: route).opensFeedback(for: otherClient))
        XCTAssertFalse(notification(url: route).opensFeedback(for: coach))
        XCTAssertFalse(notification(kind: "program_update", url: route).opensFeedback(for: account))
        XCTAssertFalse(notification(url: nil).opensFeedback(for: account))
        XCTAssertFalse(notification(url: "https://example.invalid" + route).opensFeedback(for: account))
    }
}

final class WorkoutUnwrappedNotificationRoutingTests: XCTestCase {
    func testOnlyTheClientRecipientCanOpenTheRecapFromItsAnnouncement() {
        let account = SignedInAccount(id: UUID(), email: "client@example.invalid")
        let otherClient = SignedInAccount(id: UUID(), email: "other@example.invalid")
        let coach = SignedInAccount(id: account.id, email: account.email, role: .coach)
        let route = "/workout-unwrapped.html"

        func notification(kind: String = "coach_reply", url: String?) -> ClientNotification {
            ClientNotification(id: UUID(), userID: account.id, kind: kind, title: "Workout Unwrapped is ready",
                               body: "View your recap", createdAt: "2026-12-04T12:00:00Z", readAt: nil,
                               webURL: url)
        }

        let recap = notification(url: route)
        XCTAssertTrue(recap.opensWorkoutUnwrapped(for: account))
        XCTAssertFalse(recap.isDirectMessageReply)
        XCTAssertFalse(recap.opensWorkoutUnwrapped(for: otherClient))
        XCTAssertFalse(recap.opensWorkoutUnwrapped(for: coach))
        XCTAssertFalse(notification(kind: "general", url: route).opensWorkoutUnwrapped(for: account))
        XCTAssertFalse(notification(url: nil).opensWorkoutUnwrapped(for: account))
        XCTAssertFalse(notification(url: "https://example.invalid" + route).opensWorkoutUnwrapped(for: account))
    }
}

final class CoachNotificationRoutingTests: XCTestCase {
    private let id = UUID(uuidString: "A1100000-0000-0000-0000-000000000001")!

    func testRelativeAndTrustedAbsoluteLinksResolveUUIDAndTab() throws {
        for base in ["", "https://benjaminbenz.com"] {
            let route = try XCTUnwrap(CoachNotificationRoute.parse(webURL: "\(base)/coach-admin.html?tab=logs&client=\(id.uuidString)"))
            XCTAssertEqual(route.programID, id)
            XCTAssertEqual(route.section, .logs)
            XCTAssertNil(route.clientEmail)
        }
    }

    func testMissingClientPreservesSectionForNativeClientPicker() throws {
        let route = try XCTUnwrap(CoachNotificationRoute.parse(webURL: "/coach-admin.html?tab=progress"))
        XCTAssertEqual(route.section, .progress)
        XCTAssertNil(route.programID)
        XCTAssertNil(route.clientEmail)
    }

    func testLegacyEmailNormalizesWithoutInventingAClient() throws {
        let route = try XCTUnwrap(CoachNotificationRoute.parse(webURL: "/coach-admin.html?tab=nutrition&client_email=ALICE%40EXAMPLE.COM"))
        XCTAssertEqual(route.section, .food)
        XCTAssertEqual(route.clientEmail, "alice@example.com")
        XCTAssertNil(route.programID)
    }

    func testExternalSchemesHostsPathsCredentialsAndAmbiguousIdentitiesAreRejected() {
        let invalid = [
            "javascript:alert(1)", "http://benjaminbenz.com/coach-admin.html",
            "https://benjaminbenz.com.evil.example/coach-admin.html", "//evil.example/coach-admin.html",
            "https://user@benjaminbenz.com/coach-admin.html", "https://benjaminbenz.com:8443/coach-admin.html",
            "https://benjaminbenz.com/client-dashboard.html?tab=logs", "/coach-admin.html?client=not-a-uuid",
            "/coach-admin.html?tab=logs&tab=progress", "/coach-admin.html?client=\(id)&client=\(UUID())",
            "/coach-admin.html?client_email=not-an-email", "/coach-admin.html?tab=unknown", "/coach-admin.html#https://evil.example"
        ]
        for input in invalid { XCTAssertNil(CoachNotificationRoute.parse(webURL: input), input) }
    }

    func testExistingCachedNotificationsStillDecodeWithoutWebURL() throws {
        let data = try JSONSerialization.data(withJSONObject: ["id": id.uuidString, "user_id": UUID().uuidString, "kind": "workout_completed", "title": "Workout", "body": "Saved", "created_at": "2026-09-25T12:00:00Z"])
        let notification = try JSONDecoder().decode(ClientNotification.self, from: data)
        XCTAssertNil(notification.webURL)
        XCTAssertNil(notification.readAt)
    }

    func testWebURLRoundTripsAndExistingMemberInitializerRemainsCompatible() throws {
        let url = "/coach-admin.html?tab=sessions&client=\(id.uuidString)"
        let notification = ClientNotification(id: UUID(), userID: id, kind: "session_balance", title: "Sessions", body: "Review package", createdAt: "2026-09-25T12:00:00Z", readAt: nil, webURL: url)
        let decoded = try JSONDecoder().decode(ClientNotification.self, from: JSONEncoder().encode(notification))
        XCTAssertEqual(decoded.webURL, url)
        let oldCall = ClientNotification(id: UUID(), userID: id, kind: "general", title: "Update", body: "Info", createdAt: "2026-09-25T12:00:00Z", readAt: nil)
        XCTAssertNil(oldCall.webURL)
    }

    @MainActor
    func testLinkedProgramNeverFallsBackToAnotherClient() throws {
        let alice = CoachClientProgram(raw: ["id": .string(id.uuidString), "client_email": .string("alice@example.com"), "client_name": .string("Alice")])
        let store = CoachWorkspaceStore(previewPrograms: [alice])
        let missing = try XCTUnwrap(CoachNotificationRoute.parse(webURL: "/coach-admin.html?client=\(UUID())&client_email=alice%40example.com"))
        XCTAssertNil(missing.client(in: store))
        let linked = try XCTUnwrap(CoachNotificationRoute.parse(webURL: "/coach-admin.html?client=\(id)"))
        XCTAssertEqual(linked.client(in: store)?.id, id)
    }
}
