import Supabase
import XCTest
@testable import FWBCoach

@MainActor
final class WorkoutHistoryDeletionTests: XCTestCase {
    private let firstID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let secondID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!

    func testModernTargetUsesOnlyTheSelectedSessionNotSameDateOrTitle() throws {
        let first = record(sessionID: firstID)
        let second = record(sessionID: secondID)
        let target = try XCTUnwrap(WorkoutHistoryDeletionTarget(session([first])))
        XCTAssertEqual(target, .session(firstID))
        XCTAssertTrue(target.includes(first))
        XCTAssertFalse(target.includes(second))
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(target)) as? [String: Any])
        XCTAssertEqual(body.keys.sorted(), ["p_session_id"])
        XCTAssertEqual((body["p_session_id"] as? String)?.lowercased(), firstID.uuidString.lowercased())
    }

    func testLegacyTargetUsesEveryExactRowIDAndNeverDateOrTitlePredicates() throws {
        let first = record(rowID: firstID, sessionID: nil)
        let second = record(rowID: secondID, sessionID: nil, setNumber: 2)
        let target = try XCTUnwrap(WorkoutHistoryDeletionTarget(session([first, second])))
        XCTAssertEqual(target, .rows([firstID, secondID]))
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(target)) as? [String: Any])
        XCTAssertEqual(body.keys.sorted(), ["p_log_ids"])
        XCTAssertEqual((body["p_log_ids"] as? [String])?.count, 2)
    }

    func testMixedUnknownEmptyOrDuplicateIdentityIsRejected() {
        XCTAssertNil(WorkoutHistoryDeletionTarget(session([])))
        XCTAssertNil(WorkoutHistoryDeletionTarget(session([record(sessionID: firstID), record(sessionID: secondID)])))
        XCTAssertNil(WorkoutHistoryDeletionTarget(session([record(sessionID: firstID), record(sessionID: nil)])))
        XCTAssertNil(WorkoutHistoryDeletionTarget(session([record(sessionID: firstID, known: false)])))
        XCTAssertNil(WorkoutHistoryDeletionTarget(session([record(sessionID: nil)])))
        XCTAssertNil(WorkoutHistoryDeletionTarget(session([record(rowID: firstID, sessionID: nil), record(rowID: firstID, sessionID: nil)])))
    }

    func testMissingServerIdentityStaysUnknownAfterCacheRoundTrip() throws {
        let json = """
        {"id":"11111111-1111-4111-8111-111111111111","entry_date":"2026-09-26","workout_title":"Workout A","exercise_code":"A1","exercise_name":"Chest Press","set_number":1,"weight_used":50}
        """
        let decoded = try JSONDecoder().decode(WorkoutHistoryRecord.self, from: Data(json.utf8))
        XCTAssertFalse(decoded.hasSessionIdentity)
        XCTAssertNil(WorkoutHistoryDeletionTarget(session([decoded])))
        let cached = try JSONDecoder().decode(WorkoutHistoryRecord.self, from: JSONEncoder().encode(decoded))
        XCTAssertFalse(cached.hasSessionIdentity)
        XCTAssertNil(WorkoutHistoryDeletionTarget(session([cached])))
    }

    func testDeletingSessionPurgesItsPendingQueueAndDraftButPreservesAnotherSameDaySession() async throws {
        let repository = OfflineWorkoutRepository(inMemory: true)
        let first = offlineSession(id: firstID)
        let second = offlineSession(id: secondID)
        try await repository.enqueue(first)
        try await repository.enqueue(second)
        try await repository.markDeleted(sessionID: firstID, email: " CLIENT@EXAMPLE.COM ")
        let queue = await repository.queuedSessions()
        let draft = await repository.draft(id: second.id)
        XCTAssertEqual(queue.map(\.stableSessionID), [secondID])
        XCTAssertEqual(draft?.stableSessionID, secondID)
        do { try await repository.enqueue(first); XCTFail("A deleted session must not return to the outbox") }
        catch is DeletedWorkoutSessionError { }
        do { try await repository.saveDraft(first); XCTFail("A deleted session must not return to recovery") }
        catch is DeletedWorkoutSessionError { }
    }

    func testDeletionTombstonePersistsAcrossRestartAndIsBoundToItsOwner() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("history-delete-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let first = OfflineWorkoutRepository(fileURL: file)
        try await first.enqueue(offlineSession(id: firstID))
        try await first.markDeleted(sessionID: firstID, email: "client@example.com")
        let restored = OfflineWorkoutRepository(fileURL: file)
        let deleted = await restored.isDeleted(sessionID: firstID, email: "CLIENT@example.com")
        let anotherOwner = await restored.isDeleted(sessionID: firstID, email: "other@example.com")
        let queue = await restored.queuedSessions()
        XCTAssertTrue(deleted)
        XCTAssertFalse(anotherOwner)
        XCTAssertTrue(queue.isEmpty)
        try await restored.enqueue(offlineSession(id: firstID, email: "other@example.com"))
    }

    func testOldRecoveryFileWithoutTombstonesRemainsReadable() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("history-delete-legacy-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("{\"schemaVersion\":3,\"drafts\":{},\"queue\":{}}".utf8).write(to: file)
        let repository = OfflineWorkoutRepository(fileURL: file)
        try await repository.enqueue(offlineSession(id: firstID))
        let count = await repository.pendingCount()
        XCTAssertEqual(count, 1)
    }

    func testServiceVerifiesTheSignedInOwnerBeforeCallingTheServer() async throws {
        let fixture = HistoryDeletionHTTPFixture()
        defer { fixture.close() }
        let service = SupabaseWorkoutHistoryDeletionService(client: fixture.client, accountEmail: { "other@example.com" })
        do {
            _ = try await service.delete(.session(firstID), email: "client@example.com")
            XCTFail("Wrong account must be rejected")
        } catch WorkoutHistoryDeletionError.differentAccount { }
        XCTAssertEqual(fixture.transport.requests.count, 0)
    }

    func testServiceUsesAtomicSessionRPCAndVerifiesReturnedSession() async throws {
        let fixture = HistoryDeletionHTTPFixture()
        defer { fixture.close() }
        let service = SupabaseWorkoutHistoryDeletionService(client: fixture.client, accountEmail: { "client@example.com" })
        fixture.transport.responseSessionID = firstID
        let result = try await service.delete(.session(firstID), email: " CLIENT@example.com ")
        XCTAssertEqual(result.sessionID, firstID)
        let request = try XCTUnwrap(fixture.transport.requests.first)
        XCTAssertEqual(request.url?.path, "/rest/v1/rpc/delete_client_workout_session")
        XCTAssertEqual(request.httpMethod, "POST")
        let body = try fixture.transport.jsonBody(request)
        XCTAssertEqual(body.keys.sorted(), ["p_session_id"])
        fixture.transport.responseSessionID = secondID
        do { _ = try await service.delete(.session(firstID), email: "client@example.com"); XCTFail("Wrong result must fail") }
        catch WorkoutHistoryDeletionError.unconfirmed { }
    }

    func testStoreDeletesOnlyConfirmedSessionAndRemovesItsOfflineRecovery() async throws {
        let fixture = HistoryDeletionHTTPFixture()
        defer { fixture.close() }
        fixture.transport.rows = [record(sessionID: firstID), record(sessionID: secondID)]
        fixture.transport.responseSessionID = firstID
        let repository = OfflineWorkoutRepository(inMemory: true)
        try await repository.enqueue(offlineSession(id: firstID))
        try await repository.enqueue(offlineSession(id: secondID))
        let cache = temporaryCache()
        defer { try? FileManager.default.removeItem(at: cache) }
        let store = makeStore(fixture, repository: repository, cache: cache)
        await store.reload(email: "client@example.com")
        XCTAssertEqual(store.sessions.count, 2)
        let target = try XCTUnwrap(store.sessions.first { $0.sessionID == firstID })
        let didDelete = await store.delete(target, email: "client@example.com")
        XCTAssertTrue(didDelete)
        XCTAssertEqual(store.sessions.compactMap(\.sessionID), [secondID])
        let queued = await repository.queuedSessions()
        XCTAssertEqual(queued.map(\.stableSessionID), [secondID])
        XCTAssertNil(store.deletionError)
        XCTAssertNil(store.deletingSessionID)
        XCTAssertEqual(store.deletionNotice, "Workout deleted from your logs.")
        // An old/in-flight server snapshot must not put locally deleted data back.
        await store.reload(email: "client@example.com")
        XCTAssertEqual(store.sessions.compactMap(\.sessionID), [secondID])
    }

    func testFailedDeleteKeepsHistoryAndPendingEditsAndCanRetry() async throws {
        let fixture = HistoryDeletionHTTPFixture()
        defer { fixture.close() }
        fixture.transport.rows = [record(sessionID: firstID)]
        fixture.transport.responseSessionID = firstID
        fixture.transport.failDeletion = true
        let repository = OfflineWorkoutRepository(inMemory: true)
        try await repository.enqueue(offlineSession(id: firstID))
        let cache = temporaryCache()
        defer { try? FileManager.default.removeItem(at: cache) }
        let store = makeStore(fixture, repository: repository, cache: cache)
        await store.reload(email: "client@example.com")
        let target = try XCTUnwrap(store.sessions.first)
        let failed = await store.delete(target, email: "client@example.com")
        let count = await repository.pendingCount()
        XCTAssertFalse(failed)
        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertEqual(count, 1)
        XCTAssertNotNil(store.deletionError)
        XCTAssertNil(store.deletionNotice)
        fixture.transport.failDeletion = false
        let retried = await store.delete(target, email: "client@example.com")
        XCTAssertTrue(retried)
        XCTAssertTrue(store.sessions.isEmpty)
        XCTAssertNil(store.deletionError)
    }

    func testGeneratedSavedNameShowsTheHumanTitleWithCaseInsensitiveWrapperAndUUID() {
        let suffix = "e5b179d1-d9b9-4347-9bf9-7cdbb1e5c7b5"
        for raw in ["Custom workout · Full body workout · " + suffix,
                    "  CUSTOM WORKOUT · Full body workout · " + suffix.uppercased() + "  ",
                    "Custom Workout·Full body workout·" + suffix] {
            XCTAssertEqual(raw.fwbWorkoutDisplayTitle.fwbTitleCased, "Full Body Workout")
        }
    }

    func testReadableNamesPreserveMeaningfulAssignedNamesAcronymsAndNonUUIDSuffixes() {
        for (raw, expected) in [
            ("Workout A · RDL + TRX", "Workout A · RDL + TRX"),
            ("Benjamin’s Friday strength", "Benjamin’s Friday Strength"),
            ("Custom workout · Lower body · Week 2", "Lower Body · Week 2"),
            ("Workout A · deadbeef", "Workout A · Deadbeef"),
            ("Workout A · e5b179d1-d9b9-4347-9bf9-not-a-real-uuid", "Workout A · E5b179d1-D9b9-4347-9bf9-Not-A-Real-Uuid"),
            ("Custom workout", "Custom Workout")
        ] {
            XCTAssertEqual(raw.fwbWorkoutDisplayTitle.fwbTitleCased, expected)
        }
    }

    func testCopyAndCSVUseReadableNamesWithoutChangingTheOriginalIdentity() throws {
        let raw = "Custom workout · Full body workout · e5b179d1-d9b9-4347-9bf9-7cdbb1e5c7b5"
        let record = WorkoutHistoryRecord(sessionID: firstID, entryDate: "2026-09-26", workoutTitle: raw,
            exerciseCode: "A1", exerciseName: "Chest Press", setNumber: 1, weightUsed: 50, reps: 10, notes: nil)
        let log = WorkoutHistorySession(entryDate: record.entryDate, workoutTitle: raw, records: [record])
        let copy = WorkoutHistoryCopyPlan(session: log)
        XCTAssertEqual(copy.workout.title.fwbWorkoutDisplayTitle.fwbTitleCased, "Copy Of Full Body Workout")
        XCTAssertEqual(log.workoutTitle, raw)
        XCTAssertEqual(log.sessionID, firstID)
        XCTAssertEqual(WorkoutHistoryDeletionTarget(log), .session(firstID))
        let csv = try XCTUnwrap(String(data: WorkoutHistoryCSVDocument(sessions: [log]).data, encoding: .utf8))
        XCTAssertTrue(csv.contains("Full Body Workout"))
        XCTAssertFalse(csv.contains("Custom workout"))
        XCTAssertFalse(csv.contains("e5b179d1"))
        let oldCopy = "Copy of " + raw + " · abc123ef"
        XCTAssertEqual(oldCopy.fwbWorkoutDisplayTitle.fwbTitleCased, "Copy Of Full Body Workout")
    }

    private func makeStore(_ fixture: HistoryDeletionHTTPFixture, repository: OfflineWorkoutRepository, cache: URL) -> WorkoutHistoryStore {
        WorkoutHistoryStore(client: fixture.client,
            deletionService: SupabaseWorkoutHistoryDeletionService(client: fixture.client, accountEmail: { "client@example.com" }),
            offlineRepository: repository, cacheURL: cache, refreshPending: {})
    }
    private func temporaryCache() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("history-delete-cache-\(UUID()).json")
    }
    private func record(rowID: UUID? = nil, sessionID: UUID?, known: Bool = true, setNumber: Int = 1) -> WorkoutHistoryRecord {
        WorkoutHistoryRecord(rowID: rowID, hasSessionIdentity: known, sessionID: sessionID,
            entryDate: "2026-09-26", workoutTitle: "Workout A", exerciseCode: "A1", exerciseName: "Chest Press",
            setNumber: setNumber, weightUsed: 50, reps: 10, notes: nil)
    }
    private func session(_ records: [WorkoutHistoryRecord]) -> WorkoutHistorySession {
        WorkoutHistorySession(entryDate: "2026-09-26", workoutTitle: "Workout A", records: records)
    }
    private func offlineSession(id: UUID, email: String = "client@example.com") -> OfflineWorkoutSession {
        OfflineWorkoutSession(clientEmail: email, sessionID: id, entryDate: "2026-09-26",
                              workoutTitle: "Workout A", exercises: [], drafts: [])
    }
}

private final class HistoryDeletionHTTPTransport: @unchecked Sendable {
    private let lock = NSLock()
    var rows: [WorkoutHistoryRecord] = []
    var responseSessionID: UUID?
    var failDeletion = false
    private(set) var requests: [URLRequest] = []
    func response(_ request: URLRequest) throws -> (Int, Data) {
        lock.lock(); defer { lock.unlock() }
        requests.append(request)
        if request.url?.path == "/rest/v1/client_workout_logs" {
            return (200, try JSONEncoder().encode(rows))
        }
        if request.url?.path == "/rest/v1/rpc/delete_client_workout_session" {
            if failDeletion { return (503, Data("{\"message\":\"Synthetic failure\",\"code\":\"test\"}".utf8)) }
            return (200, try JSONSerialization.data(withJSONObject: [
                "deleted_count": 1, "session_id": responseSessionID?.uuidString ?? ""
            ]))
        }
        throw URLError(.unsupportedURL)
    }
    func jsonBody(_ request: URLRequest) throws -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&bytes, maxLength: bytes.count)
                if count <= 0 { break }
                data.append(contentsOf: bytes.prefix(count))
            }
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

@MainActor
private final class HistoryDeletionHTTPFixture {
    let transport = HistoryDeletionHTTPTransport()
    let session: URLSession
    let client: SupabaseClient
    init() {
        HistoryDeletionURLProtocol.transport = transport
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HistoryDeletionURLProtocol.self]
        session = URLSession(configuration: configuration)
        client = SupabaseClient(supabaseURL: URL(string: "https://history-tests.example.com")!, supabaseKey: "test-key",
            options: .init(auth: .init(storage: HistoryDeletionAuthStorage(), autoRefreshToken: false, accessToken: { nil }),
                           global: .init(session: session)))
    }
    func close() { session.invalidateAndCancel(); HistoryDeletionURLProtocol.transport = nil }
}
private struct HistoryDeletionAuthStorage: AuthLocalStorage {
    func store(key: String, value: Data) throws {}
    func retrieve(key: String) throws -> Data? { nil }
    func remove(key: String) throws {}
}
private final class HistoryDeletionURLProtocol: URLProtocol {
    nonisolated(unsafe) static var transport: HistoryDeletionHTTPTransport?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let transport = Self.transport else { throw URLError(.cancelled) }
            let (status, data) = try transport.response(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
