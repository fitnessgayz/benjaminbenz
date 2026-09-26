import Supabase
import XCTest
@testable import FWBCoach

@MainActor
final class SessionStoreTests: XCTestCase {
    func testSavedExpiredSessionRestoresWhileOffline() async {
        let session = makeSession(expired: true)
        let auth = SessionAuthenticationStub(session: session)
        auth.validSessionResult = .failure(URLError(.notConnectedToInternet))
        let store = SessionStore(authentication: auth)

        await store.restoreSession()

        XCTAssertEqual(store.state, signedIn(session))
        XCTAssertEqual(auth.currentSession, session)
        XCTAssertNil(store.message)
        XCTAssertEqual(auth.signOutCalls, 0)
    }

    func testStoredAccountAppearsBeforeTokenRefreshFinishes() async {
        let session = makeSession(expired: true)
        let auth = SessionAuthenticationStub(session: session)
        var continuation: CheckedContinuation<Session, Error>?
        auth.validSessionOperation = {
            try await withCheckedThrowingContinuation { continuation = $0 }
        }
        let store = SessionStore(authentication: auth)
        let restore = Task { await store.restoreSession() }
        await waitUntil { continuation != nil }

        XCTAssertEqual(store.state, signedIn(session))
        continuation?.resume(throwing: URLError(.timedOut))
        await restore.value
        XCTAssertEqual(store.state, signedIn(session))
    }

    func testFreshInstallStaysSignedOutWithoutRequestingCredentialsFromNetwork() async {
        let auth = SessionAuthenticationStub(session: nil)
        let store = SessionStore(authentication: auth)

        await store.restoreSession()

        XCTAssertEqual(store.state, .signedOut)
        XCTAssertEqual(auth.validSessionCalls, 0)
    }

    func testRestoreRunsOnlyOnceAndForegroundUsesValidSessionAccessor() async {
        let auth = SessionAuthenticationStub(session: makeSession())
        let store = SessionStore(authentication: auth)

        await store.restoreSession()
        await store.restoreSession()
        XCTAssertEqual(auth.validSessionCalls, 1)
        await store.refreshSession()
        XCTAssertEqual(auth.validSessionCalls, 2)
    }

    func testForegroundNetworkFailureKeepsClientSignedIn() async {
        let session = makeSession()
        let auth = SessionAuthenticationStub(session: session)
        let store = SessionStore(authentication: auth)
        await store.restoreSession()
        auth.validSessionResult = .failure(URLError(.networkConnectionLost))

        await store.refreshSession()

        XCTAssertEqual(store.state, signedIn(session))
        XCTAssertEqual(auth.signOutCalls, 0)
    }

    func testConfirmedRevocationReturnsToSignInAndClearsLocalSession() async {
        let auth = SessionAuthenticationStub(session: makeSession())
        auth.validSessionResult = .failure(AuthError.sessionMissing)
        let store = SessionStore(authentication: auth)

        await store.restoreSession()

        XCTAssertEqual(store.state, .signedOut)
        XCTAssertNil(auth.currentSession)
        XCTAssertEqual(auth.signOutCalls, 1)
        XCTAssertEqual(store.message, "Please sign in again to continue.")
    }

    func testSDKRevocationEventSignsOutAnOpenApp() async {
        let auth = SessionAuthenticationStub(session: makeSession())
        let store = SessionStore(authentication: auth)
        await store.restoreSession()

        auth.currentSession = nil
        auth.send(.signedOut)
        await waitUntil { store.state == .signedOut }

        XCTAssertEqual(store.message, "Please sign in again to continue.")
    }

    func testTokenRefreshUsesLatestStoredIdentityNotBufferedEventValue() async {
        let original = makeSession()
        let updated = makeSession(email: "updated@example.com", id: original.user.id)
        let auth = SessionAuthenticationStub(session: original)
        let store = SessionStore(authentication: auth)
        await store.restoreSession()

        auth.currentSession = updated
        auth.send(.tokenRefreshed, session: original)
        await waitUntil { store.state == self.signedIn(updated) }

        XCTAssertEqual(store.state, signedIn(updated))
    }

    func testDelayedInitialSessionCannotUndoExplicitSignOut() async {
        let session = makeSession()
        let auth = SessionAuthenticationStub(session: session)
        let store = SessionStore(authentication: auth)
        await store.restoreSession()
        await store.signOut()

        auth.send(.initialSession, session: session)
        await settleEvents()

        XCTAssertEqual(store.state, .signedOut)
        XCTAssertNil(auth.currentSession)
    }

    func testLateRefreshCannotRestoreSessionAfterExplicitSignOut() async {
        let session = makeSession(expired: true)
        let auth = SessionAuthenticationStub(session: session)
        var continuation: CheckedContinuation<Session, Error>?
        auth.validSessionOperation = {
            try await withCheckedThrowingContinuation { continuation = $0 }
        }
        let store = SessionStore(authentication: auth)
        let restore = Task { await store.restoreSession() }
        await waitUntil { continuation != nil }
        await store.signOut()

        // Match the SDK: an in-flight refresh can save tokens and emit an event
        // before its awaiting call resumes, even after a local sign-out.
        auth.currentSession = session
        auth.send(.tokenRefreshed, session: session)
        continuation?.resume(returning: session)
        await restore.value
        await waitUntil { auth.currentSession == nil }

        XCTAssertEqual(store.state, .signedOut)
        XCTAssertNil(auth.currentSession)
        XCTAssertEqual(auth.signOutCalls, 2)
    }

    func testCancelledRestoreDoesNotReplaceTheStoredAccount() async {
        let session = makeSession()
        let auth = SessionAuthenticationStub(session: session)
        var continuation: CheckedContinuation<Session, Error>?
        auth.validSessionOperation = {
            try await withCheckedThrowingContinuation { continuation = $0 }
        }
        let store = SessionStore(authentication: auth)
        let restore = Task { await store.restoreSession() }
        await waitUntil { continuation != nil }
        restore.cancel()
        continuation?.resume(returning: makeSession(email: "stale@example.com"))
        await restore.value

        XCTAssertEqual(store.state, signedIn(session))
    }

    func testSignOutCompletesWhenServerLogoutFails() async {
        let auth = SessionAuthenticationStub(session: makeSession())
        auth.signOutError = URLError(.notConnectedToInternet)
        var prepared = false
        let store = SessionStore(authentication: auth, prepareForSignOut: { prepared = true })
        await store.restoreSession()

        await store.signOut()

        XCTAssertTrue(prepared)
        XCTAssertEqual(store.state, .signedOut)
        XCTAssertNil(auth.currentSession)
        XCTAssertFalse(store.isSubmitting)
    }

    func testSignInNormalizesEmailAndKeepsPasswordOnlyInAuthCall() async {
        let session = makeSession()
        let auth = SessionAuthenticationStub(session: nil)
        auth.signInResult = .success(session)
        let store = SessionStore(authentication: auth)
        await store.restoreSession()

        await store.signIn(email: "  CLIENT@EXAMPLE.COM\n", password: "synthetic-password")

        XCTAssertEqual(auth.signedInEmail, "client@example.com")
        XCTAssertEqual(auth.signInCalls, 1)
        XCTAssertEqual(store.state, signedIn(session))
        XCTAssertFalse(store.isSubmitting)
    }

    func testProfileCannotSignInWithoutPassword() async {
        let auth = SessionAuthenticationStub(session: nil)
        let store = SessionStore(authentication: auth)
        await store.restoreSession()

        await store.signIn(email: "client@example.com", password: "")

        XCTAssertEqual(auth.signInCalls, 0)
        XCTAssertEqual(store.state, .signedOut)
        XCTAssertEqual(store.message, "Enter your email and password.")
    }

    func testCoachAccountStillCannotEnterClientApp() async {
        let auth = SessionAuthenticationStub(session: makeSession(email: AppConfiguration.coachEmail))
        let store = SessionStore(authentication: auth)

        await store.restoreSession()

        XCTAssertEqual(store.state, .signedOut)
        XCTAssertEqual(auth.validSessionCalls, 0)
        XCTAssertEqual(store.message, "Coach administration is available on the website. Sign in here with a client account.")
    }

    func testAuthObservationDoesNotRetainSessionStore() async {
        let auth = SessionAuthenticationStub(session: makeSession())
        var store: SessionStore? = SessionStore(authentication: auth)
        weak var weakStore = store
        await store?.restoreSession()
        await settleEvents()

        store = nil
        await waitUntil { weakStore == nil }

        XCTAssertNil(weakStore)
    }

    func testSignInWaitsForOldRefreshBeforeSwitchingAccounts() async {
        let oldSession = makeSession(expired: true)
        let auth = SessionAuthenticationStub(session: oldSession)
        var continuation: CheckedContinuation<Session, Error>?
        auth.validSessionOperation = {
            try await withCheckedThrowingContinuation { continuation = $0 }
        }
        let store = SessionStore(authentication: auth)
        let restore = Task { await store.restoreSession() }
        await waitUntil { continuation != nil }
        await store.signOut()
        auth.signInResult = .success(makeSession(email: "second@example.com"))

        await store.signIn(email: "second@example.com", password: "synthetic-password")
        XCTAssertEqual(auth.signInCalls, 0)
        XCTAssertEqual(store.state, .signedOut)

        continuation?.resume(throwing: URLError(.cancelled))
        await restore.value
        await store.signIn(email: "second@example.com", password: "synthetic-password")
        XCTAssertEqual(auth.signInCalls, 1)
        if case .signedIn(let account) = store.state {
            XCTAssertEqual(account.email, "second@example.com")
        } else { XCTFail("The new client should be signed in after the old refresh ends.") }
    }

    func testUnexpectedAccountRefreshCannotSwitchOpenClient() async {
        let auth = SessionAuthenticationStub(session: makeSession())
        let store = SessionStore(authentication: auth)
        await store.restoreSession()
        auth.currentSession = makeSession(email: "previous@example.com")
        auth.send(.tokenRefreshed)
        await waitUntil { store.state == .signedOut && auth.currentSession == nil }
        XCTAssertEqual(store.state, .signedOut)
        XCTAssertNil(auth.currentSession)
    }

    private func signedIn(_ session: Session) -> SessionStore.State {
        .signedIn(SignedInAccount(id: session.user.id, email: session.user.email!))
    }

    private func makeSession(
        email: String = "client@example.com", id: UUID = UUID(), expired: Bool = false
    ) -> Session {
        let now = Date()
        return Session(
            accessToken: "synthetic-access-token", tokenType: "bearer", expiresIn: 3_600,
            expiresAt: now.addingTimeInterval(expired ? -3_600 : 3_600).timeIntervalSince1970,
            refreshToken: "synthetic-refresh-token",
            user: User(id: id, appMetadata: [:], userMetadata: [:], aud: "authenticated",
                       email: email, createdAt: now, updatedAt: now)
        )
    }

    private func waitUntil(
        file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool
    ) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertTrue(condition(), "Timed out waiting for the auth transition.", file: file, line: line)
    }

    private func settleEvents() async {
        for _ in 0..<10 { await Task.yield() }
    }
}

@MainActor
private final class SessionAuthenticationStub: SessionAuthenticating {
    var currentSession: Session?
    let authStateChanges: AsyncStream<(event: AuthChangeEvent, session: Session?)>
    private let continuation: AsyncStream<(event: AuthChangeEvent, session: Session?)>.Continuation
    var validSessionOperation: (() async throws -> Session)?
    var validSessionResult: Result<Session, Error>?
    var signInResult: Result<Session, Error>?
    var signOutError: Error?
    private(set) var validSessionCalls = 0
    private(set) var signInCalls = 0
    private(set) var signOutCalls = 0
    private(set) var signedInEmail: String?

    init(session: Session?) {
        currentSession = session
        let events = AsyncStream<(event: AuthChangeEvent, session: Session?)>.makeStream()
        authStateChanges = events.stream
        continuation = events.continuation
    }

    func validSession() async throws -> Session {
        validSessionCalls += 1
        if let validSessionOperation { return try await validSessionOperation() }
        if let validSessionResult { return try validSessionResult.get() }
        guard let currentSession else { throw AuthError.sessionMissing }
        return currentSession
    }

    func signIn(email: String, password: String) async throws -> Session {
        signInCalls += 1
        signedInEmail = email
        guard let signInResult else { throw AuthError.sessionMissing }
        let session = try signInResult.get()
        currentSession = session
        send(.signedIn, session: session)
        return session
    }

    func resetPassword(email: String) async throws {}

    func signOut() async throws {
        signOutCalls += 1
        currentSession = nil
        send(.signedOut)
        if let signOutError { throw signOutError }
    }

    func send(_ event: AuthChangeEvent, session: Session? = nil) {
        continuation.yield((event, session))
    }
}
