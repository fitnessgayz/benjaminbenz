import XCTest
@testable import FWBCoach

final class WatchCompanionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testWatchLogsStandaloneFormatsInSetOrRoundOrder() throws {
        for format in FWBWatchWorkoutFormat.allCases {
            var workout = FWBWatchLocalWorkout.start(accountID: nil, gym: "Test Gym", format: format, at: now)
            for name in ["Press", "Row", "Squat"] {
                XCTAssertTrue(workout.addExercise(name: name))
                XCTAssertTrue(workout.addSet(exerciseID: try XCTUnwrap(workout.exercises.last).id))
            }
            let groups = workout.exercises.map(\.groupIndex)
            switch format {
            case .straight: XCTAssertEqual(groups, [0, 0, 0])
            case .superset: XCTAssertEqual(groups, [1, 1, 2])
            case .circuit: XCTAssertEqual(groups, [1, 1, 1])
            }
            var sequence: [String] = []
            while let next = workout.nextSet {
                sequence.append(next.exercise.name)
                guard workout.logSet(exerciseID: next.exercise.id, setID: next.set.id,
                                     weight: 25, reps: 8, durationSeconds: nil) else {
                    XCTFail("Valid Watch set could not be logged.")
                    break
                }
            }
            switch format {
            case .straight: XCTAssertEqual(sequence, ["Press", "Press", "Row", "Row", "Squat", "Squat"])
            case .superset: XCTAssertEqual(sequence, ["Press", "Row", "Press", "Row", "Squat", "Squat"])
            case .circuit: XCTAssertEqual(sequence, ["Press", "Row", "Squat", "Press", "Row", "Squat"])
            }
        }
    }

    func testWatchPresetPreservesSkippedSetPositionsAndTimedTargets() throws {
        let plan = FWBWatchRoutine(id: "test", title: "Core", category: "Explore", format: .circuit, exercises: [
            .init(name: "Plank", sets: 2, reps: 0, groupIndex: 1, durationSeconds: 30),
            .init(name: "Press", sets: 1, reps: 10, groupIndex: 1)
        ])
        var workout = FWBWatchLocalWorkout.start(accountID: nil, gym: "", format: .straight, routine: plan, at: now)
        XCTAssertNil(workout.finishedWorkout(at: now))
        let plank = try XCTUnwrap(workout.exercises.first)
        let set = plank.sets[1]
        XCTAssertEqual(set.durationSeconds, 30)
        XCTAssertFalse(workout.logSet(exerciseID: plank.id, setID: set.id, weight: 0, reps: 5, durationSeconds: 30))
        XCTAssertTrue(workout.logSet(exerciseID: plank.id, setID: set.id, weight: 0, reps: 0, durationSeconds: 44))
        let finished = try XCTUnwrap(workout.finishedWorkout(at: now.addingTimeInterval(100)))
        XCTAssertEqual(finished.format, .circuit)
        XCTAssertEqual(finished.exercises.map(\.name), ["Plank"])
        XCTAssertEqual(finished.exercises[0].sets.map(\.isLogged), [false, true])
        XCTAssertEqual(finished.exercises[0].sets[1].id, set.id)
    }

    func testSkipExercisePersistsAndKeepsAlreadyLoggedSets() throws {
        let plan = FWBWatchRoutine(id: "trainer", title: "Strength", category: "Trainer", format: .circuit, exercises: [
            .init(name: "Press", sets: 2, reps: 8, groupIndex: 1),
            .init(name: "Row", sets: 2, reps: 8, groupIndex: 1),
            .init(name: "Squat", sets: 2, reps: 8, groupIndex: 1)
        ])
        var draft = FWBWatchLocalWorkout.start(accountID: "client-a", gym: "", format: .straight, routine: plan, at: now)
        let press = draft.exercises[0]
        XCTAssertTrue(draft.logSet(exerciseID: press.id, setID: press.sets[0].id, weight: 30, reps: 8, durationSeconds: nil))
        XCTAssertTrue(draft.setExerciseSkipped(id: press.id, skipped: true))
        XCTAssertTrue(draft.setExerciseSkipped(id: draft.exercises[1].id, skipped: true))
        XCTAssertEqual(draft.nextSet?.exercise.name, "Squat")
        XCTAssertFalse(draft.logSet(exerciseID: press.id, setID: press.sets[1].id, weight: 35, reps: 8, durationSeconds: nil))

        let stored = try JSONEncoder().encode(draft)
        var restored = try JSONDecoder().decode(FWBWatchLocalWorkout.self, from: stored)
        XCTAssertEqual(restored.nextSet?.exercise.name, "Squat")
        let finished = try XCTUnwrap(restored.finishedWorkout(at: now.addingTimeInterval(100)))
        XCTAssertEqual(finished.exercises.map(\.name), ["Press"])
        XCTAssertEqual(finished.loggedSetCount, 1)
        XCTAssertTrue(restored.setExerciseSkipped(id: press.id, skipped: false))
        XCTAssertEqual(restored.nextSet?.exercise.name, "Squat")
        let squat = restored.exercises[2]
        XCTAssertTrue(restored.logSet(exerciseID: squat.id, setID: squat.sets[0].id, weight: 50, reps: 8, durationSeconds: nil))
        XCTAssertEqual(restored.nextSet?.set.id, press.sets[1].id)
    }

    func testWatchAdvancesThroughQueuedSetsWithoutWaitingForPhone() throws {
        var first = workout()
        var second = first
        var third = first
        second.setID = "set-2"
        third.setID = "set-3"
        first.upcomingSets = [second, third]
        let stored = try JSONEncoder().encode(first)
        let restored = try JSONDecoder().decode(FWBWatchWorkoutSnapshot.self, from: stored)
        XCTAssertEqual(restored.nextSet(excluding: [])?.setID, "set-1")
        XCTAssertEqual(restored.nextSet(excluding: ["set-1"])?.setID, "set-2")
        XCTAssertEqual(restored.nextSet(excluding: ["set-1", "set-2"])?.setID, "set-3")
        XCTAssertNil(restored.nextSet(excluding: ["set-1", "set-2", "set-3"]))
        XCTAssertNil(workout().nextSet(excluding: ["set-1"]))
    }

    func testWatchSendsSetsAndFinishInOrder() {
        let first = command()
        var second = command()
        second.setID = "set-2"
        var finish = command()
        finish.kind = .finishWorkout
        var rest = command()
        rest.kind = .pauseRest
        var otherWorkout = command()
        otherWorkout.sessionID = "session-b"
        XCTAssertEqual(FWBWatchCommand.deliverable(from: [first, second, finish, rest, otherWorkout]), [first, rest, otherWorkout])
        XCTAssertEqual(FWBWatchCommand.deliverable(from: [second, finish]), [second])
        XCTAssertEqual(FWBWatchCommand.deliverable(from: [finish]), [finish])
    }

    func testWatchLibraryRoundTripsCompressedAccountSnapshot() throws {
        let library = FWBWatchLibrary(accountID: "client-a", exercises: ["Press"], gyms: ["Gym"],
                                     routines: [], trainerWorkouts: [])
        let data = try XCTUnwrap(FWBWatchWire.encodeLibrary(library))
        XCTAssertEqual(FWBWatchWire.decodeLibrary(from: data), library)
        XCTAssertNil(FWBWatchWire.decodeLibrary(from: Data(repeating: 0, count: 48_001)))
    }

    private func workout() -> FWBWatchWorkoutSnapshot {
        FWBWatchWorkoutSnapshot(accountID: "client-a", sessionID: "session-a", title: "Workout", exerciseID: "press", exerciseName: "Press", setID: "set-1", setNumber: 1, totalSets: 3, suggestedWeight: 25, suggestedReps: 10, weightUnit: "lb")
    }
    private func command() -> FWBWatchCommand {
        FWBWatchCommand(kind: .completeSet, accountID: "client-a", sessionID: "session-a", exerciseID: "press", setID: "set-1", weight: 25, reps: 10, createdAt: now)
    }
    private func timer() -> FWBWatchRestSnapshot {
        FWBWatchRestSnapshot(accountID: "client-a", sessionID: "session-a", exerciseName: "Press", durationSeconds: 90, deadline: now.addingTimeInterval(90), pausedRemainingSeconds: 90, phase: .running, updatedAt: now)
    }

    func testCountdownUsesDeadlineAndNeverGoesNegative() {
        let timer = timer()
        XCTAssertEqual(timer.remainingSeconds(at: now.addingTimeInterval(0.5)), 90)
        XCTAssertEqual(timer.remainingSeconds(at: now.addingTimeInterval(65)), 25)
        XCTAssertEqual(timer.remainingSeconds(at: now.addingTimeInterval(500)), 0)
    }

    func testCorruptedFarFutureDeadlineCannotOverflowIntegerConversion() {
        var timer = timer()
        timer.deadline = Date(timeIntervalSince1970: Double.greatestFiniteMagnitude)
        XCTAssertEqual(timer.remainingSeconds(at: now), 86_400)
    }

    func testPauseResumePreservesRemainingTimeAcrossLongSuspension() {
        var timer = timer()
        timer.pause(at: now.addingTimeInterval(20))
        XCTAssertEqual(timer.phase, .paused)
        XCTAssertEqual(timer.remainingSeconds(at: now.addingTimeInterval(5_000)), 70)
        timer.resume(at: now.addingTimeInterval(5_000))
        XCTAssertEqual(timer.deadline, now.addingTimeInterval(5_070))
    }

    func testRestartCreatesNewCompletionIdentity() {
        var timer = timer()
        let originalID = timer.id
        timer.restart(at: now.addingTimeInterval(50))
        XCTAssertNotEqual(timer.id, originalID)
        XCTAssertEqual(timer.deadline, now.addingTimeInterval(140))
    }

    func testPauseAfterDeadlineCompletesWithoutResuming() {
        var timer = timer()
        timer.pause(at: now.addingTimeInterval(100))
        timer.resume(at: now.addingTimeInterval(110))
        XCTAssertEqual(timer.phase, .complete)
        XCTAssertNil(timer.deadline)
    }

    func testWrongAccountAndStaleSetAreRejected() {
        let command = command()
        XCTAssertNotNil(command.rejectionReason(accountID: "client-b", workout: workout(), rest: nil, now: now))
        var nextSet = workout()
        nextSet.setID = "set-2"
        XCTAssertNotNil(command.rejectionReason(accountID: "client-a", workout: nextSet, rest: nil, now: now))
    }

    func testExpiredAndFutureCommandsAreRejected() {
        XCTAssertNotNil(command().rejectionReason(accountID: "client-a", workout: workout(), rest: nil, now: now.addingTimeInterval(86_401)))
        XCTAssertNotNil(command().rejectionReason(accountID: "client-a", workout: workout(), rest: nil, now: now.addingTimeInterval(-301)))
    }

    func testInvalidMeasurementsAreRejected() {
        var command = command()
        command.weight = .infinity
        XCTAssertNotNil(command.rejectionReason(accountID: "client-a", workout: workout(), rest: nil, now: now))
        command.weight = 0
        command.reps = 0
        XCTAssertNotNil(command.rejectionReason(accountID: "client-a", workout: workout(), rest: nil, now: now))
    }

    func testTimedSetRequiresDurationRatherThanReps() {
        var workout = workout()
        workout.setType = "timed"
        var command = command()
        XCTAssertNotNil(command.rejectionReason(accountID: "client-a", workout: workout, rest: nil, now: now))
        command.durationSeconds = 45
        command.reps = nil
        XCTAssertNil(command.rejectionReason(accountID: "client-a", workout: workout, rest: nil, now: now))
    }

    func testStaleTimerAndWrongPhaseAreRejected() {
        let current = timer()
        var paused = current
        paused.pause(at: now.addingTimeInterval(20))
        var command = FWBWatchCommand(kind: .pauseRest, accountID: "client-a", sessionID: "session-a", rest: paused, createdAt: now.addingTimeInterval(20))
        XCTAssertNil(command.rejectionReason(accountID: "client-a", workout: nil, rest: current, now: now.addingTimeInterval(20)))
        command.rest?.phase = .running
        XCTAssertNotNil(command.rejectionReason(accountID: "client-a", workout: nil, rest: current, now: now.addingTimeInterval(20)))
        command.rest = paused
        command.rest?.id = UUID()
        XCTAssertNotNil(command.rejectionReason(accountID: "client-a", workout: nil, rest: current, now: now.addingTimeInterval(20)))
    }

    func testWireRejectsOversizeDataAndRoundTripsPendingCommand() throws {
        let command = command()
        XCTAssertEqual(FWBWatchWire.decode(FWBWatchCommand.self, from: FWBWatchWire.encode(command)), command)
        XCTAssertNil(FWBWatchWire.decode(FWBWatchContext.self, from: Data(repeating: 0, count: 128_001)))
    }

    func testFinishCommandDoesNotRequireAnotherSetOrRestTimer() {
        let command = FWBWatchCommand(kind: .finishWorkout, accountID: "client-a",
            sessionID: UUID().uuidString, createdAt: now)
        XCTAssertFalse(command.kind.isTimerControl)
        XCTAssertNil(command.rejectionReason(accountID: "client-a", workout: nil, rest: nil, now: now))
        XCTAssertNotNil(command.rejectionReason(accountID: "client-b", workout: nil, rest: nil, now: now))
        var malformed = command
        malformed.sessionID = "not-a-session"
        XCTAssertNotNil(malformed.rejectionReason(accountID: "client-a", workout: nil, rest: nil, now: now))
    }

    func testWatchHandoffRoundTripsAndOlderContextStillDecodes() throws {
        let legacy = Data("{\"accountID\":\"client-a\",\"receipts\":[],\"updatedAt\":0}".utf8)
        let context = try XCTUnwrap(FWBWatchWire.decode(FWBWatchContext.self, from: legacy))
        XCTAssertNil(context.activeSessionID)
        XCTAssertNil(context.supportsActiveWorkoutHandoff)
        var workout = finishedWorkout(accountID: "client-a")
        workout.finishedAt = nil
        let offer = FWBWatchActiveWorkoutHandoff(workout: workout, requestedAt: now)
        XCTAssertEqual(FWBWatchWire.decode(FWBWatchActiveWorkoutHandoff.self, from: FWBWatchWire.encode(offer)), offer)
        let receipt = FWBWatchFinishedWorkoutReceipt(workoutID: workout.id, accountID: "client-a",
                                                     outcome: .accepted, requestedAt: offer.requestedAt)
        XCTAssertEqual(FWBWatchWire.decode(FWBWatchFinishedWorkoutReceipt.self, from: FWBWatchWire.encode(receipt)), receipt)
    }

    func testRestartCannotReplaceANewerPhoneTimerInTheSameSession() {
        let previous = timer()
        var restarted = previous
        restarted.restart(at: now.addingTimeInterval(20))
        let command = FWBWatchCommand(kind: .restartRest, accountID: "client-a", sessionID: "session-a",
            baseRestID: previous.id, rest: restarted, createdAt: now.addingTimeInterval(20))
        XCTAssertNil(command.rejectionReason(accountID: "client-a", workout: nil, rest: previous, now: now.addingTimeInterval(20)))
        let newerPhoneTimer = timer()
        XCTAssertNotNil(command.rejectionReason(accountID: "client-a", workout: nil, rest: newerPhoneTimer, now: now.addingTimeInterval(20)))
    }

    func testQueuedRestartThenPauseKeepsTheOriginalPhoneTimerIdentity() {
        let previous = timer()
        var restarted = previous
        restarted.restart(at: now.addingTimeInterval(20))
        restarted.pause(at: now.addingTimeInterval(25))
        let command = FWBWatchCommand(kind: .pauseRest, accountID: "client-a", sessionID: "session-a",
            baseRestID: previous.id, rest: restarted, createdAt: now.addingTimeInterval(25))
        XCTAssertNil(command.rejectionReason(accountID: "client-a", workout: nil, rest: previous, now: now.addingTimeInterval(25)))
        XCTAssertEqual(restarted.remainingSeconds(at: now.addingTimeInterval(100)), 85)
    }

    private func finishedWorkout(accountID: String) -> FWBWatchLocalWorkout {
        let startedAt = now.addingTimeInterval(-300)
        return FWBWatchLocalWorkout(accountID: accountID, title: "Strength", gym: "Home", format: .superset,
            startedAt: startedAt, entryDate: FWBWatchLocalWorkout.localDate(for: startedAt), finishedAt: now,
            exercises: [
                .init(name: "Press", groupIndex: 1, sets: [
                    .init(), .init(weight: 25, reps: 10, isLogged: true)
                ]),
                .init(name: "Plank", groupIndex: 1, sets: [
                    .init(reps: 0, isLogged: true, durationSeconds: 45)
                ])
            ])
    }

    @MainActor
    func testFinishedWatchWorkoutDoesNotNeedActivePhoneLoggerAndRespectsAccount() async throws {
        let suite = "WatchCompanionTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bridge = WatchCompanionBridge(defaults: defaults, session: nil)
        let workout = finishedWorkout(accountID: "client-a")
        let message = [FWBWatchWire.finishedWorkoutKey: try XCTUnwrap(FWBWatchWire.encode(workout))]
        var importedCount = 0
        bridge.onFinishedWorkout = { imported in
            XCTAssertEqual(imported, workout)
            importedCount += 1
            return .accepted
        }

        let signedOut = await bridge.receive(message)
        XCTAssertEqual(FWBWatchWire.decode(FWBWatchFinishedWorkoutReceipt.self,
            from: signedOut[FWBWatchWire.finishedWorkoutReceiptKey])?.outcome.status, .deferred)
        bridge.activate(accountID: "client-b")
        let wrongAccount = await bridge.receive(message)
        XCTAssertEqual(FWBWatchWire.decode(FWBWatchFinishedWorkoutReceipt.self,
            from: wrongAccount[FWBWatchWire.finishedWorkoutReceiptKey])?.outcome.status, .deferred)
        XCTAssertEqual(importedCount, 0)
        bridge.activate(accountID: "client-a")
        let success = await bridge.receive(message)
        let receipt = FWBWatchWire.decode(FWBWatchFinishedWorkoutReceipt.self,
            from: success[FWBWatchWire.finishedWorkoutReceiptKey])
        XCTAssertEqual(receipt, .init(workoutID: workout.id, accountID: "client-a", outcome: .accepted))
        XCTAssertEqual(importedCount, 1)
    }

    @MainActor
    func testFinishedWatchWorkoutKeepsLoggedRowsAndOriginalSessionIdentity() throws {
        let account = SignedInAccount(id: UUID(), email: "client@example.invalid")
        var workout = finishedWorkout(accountID: account.id.uuidString.lowercased())
        let snapshot = try XCTUnwrap(AppleCompanionCoordinator.finishedWorkoutSnapshot(workout, account: account, now: now))
        XCTAssertEqual(snapshot.sessionID, workout.id)
        XCTAssertEqual(snapshot.clientEmail, account.email)
        XCTAssertEqual(snapshot.workoutDurationSeconds, 300)
        XCTAssertEqual(snapshot.updatedAt, workout.finishedAt)
        XCTAssertEqual(snapshot.loggableSets.map(\.stableID), [workout.exercises[0].sets[1].id, workout.exercises[1].sets[0].id])
        XCTAssertEqual(snapshot.loggableSets.map(\.setNumber), [2, 1])
        XCTAssertEqual(snapshot.loggableSets.map(\.setType), [.working, .timed])
        XCTAssertEqual(snapshot.loggableSets.last?.duration, "45.0")
        XCTAssertEqual(Set(snapshot.restoredGroupAssignments.values.map(\.kind)), [.superset])
        XCTAssertEqual(Set(snapshot.restoredGroupAssignments.values.map(\.label)), ["Superset 1"])

        workout.exercises[1].groupIndex = 0
        let mixed = try XCTUnwrap(AppleCompanionCoordinator.finishedWorkoutSnapshot(workout, account: account, now: now))
        XCTAssertEqual(mixed.exercises.last?.groupID, nil)

        workout.exercises[1].sets[0].durationSeconds = 0
        XCTAssertNil(AppleCompanionCoordinator.finishedWorkoutSnapshot(workout, account: account, now: now))
    }

    @MainActor
    func testPhonePersistsWatchImportIdentityBeforeAcknowledgingAndNeverRequeuesIt() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = directory.appendingPathComponent("offline-workouts.json")
        defer { try? FileManager.default.removeItem(at: directory) }
        let account = SignedInAccount(id: UUID(), email: "client@example.invalid")
        let workout = finishedWorkout(accountID: account.id.uuidString.lowercased())
        let snapshot = try XCTUnwrap(AppleCompanionCoordinator.finishedWorkoutSnapshot(workout, account: account, now: now))
        let repository = OfflineWorkoutRepository(fileURL: file)
        try await repository.enqueue(snapshot)
        try await repository.removeQueuedSession(sessionID: snapshot.stableSessionID, clearDraft: true)

        let reopened = OfflineWorkoutRepository(fileURL: file)
        try await reopened.enqueue(snapshot)
        let queued = await reopened.queuedSessions()
        XCTAssertTrue(queued.isEmpty)
    }

    @MainActor
    func testPhoneDeduplicatesSuccessfulCommandAcrossBridgeRecreation() async throws {
        let suite = "WatchCompanionTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var command = command()
        command.createdAt = Date()
        let bridge = WatchCompanionBridge(defaults: defaults, session: nil)
        bridge.activate(accountID: "client-a")
        command.connectionID = bridge.connectionID
        let message = [FWBWatchWire.commandKey: try XCTUnwrap(FWBWatchWire.encode(command))]
        bridge.publish(workout: workout())
        var saveCount = 0
        bridge.onCommand = { _ in saveCount += 1; return .accepted }
        _ = await bridge.receive(message)
        _ = await bridge.receive(message)
        XCTAssertEqual(saveCount, 1)
        let restored = WatchCompanionBridge(defaults: defaults, session: nil)
        restored.activate(accountID: "client-a")
        restored.publish(workout: workout())
        restored.onCommand = { _ in saveCount += 1; return .accepted }
        let reply = await restored.receive(message)
        XCTAssertEqual(saveCount, 1)
        XCTAssertEqual(FWBWatchWire.decode(FWBWatchReceipt.self, from: reply[FWBWatchWire.receiptKey])?.outcome.status, .accepted)
    }

    @MainActor
    func testAccountSwitchRejectsOldSetWithoutCallingMutation() async throws {
        let suite = "WatchCompanionTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bridge = WatchCompanionBridge(defaults: defaults, session: nil)
        bridge.activate(accountID: "client-b")
        var count = 0
        bridge.onCommand = { _ in count += 1; return .accepted }
        let reply = await bridge.receive([FWBWatchWire.commandKey: try XCTUnwrap(FWBWatchWire.encode(command()))])
        XCTAssertEqual(count, 0)
        XCTAssertEqual(FWBWatchWire.decode(FWBWatchReceipt.self, from: reply[FWBWatchWire.receiptKey])?.outcome.status, .rejected)
    }

    @MainActor
    func testLogoutAndBackInRejectsOldConnectionCommands() async throws {
        let suite = "WatchCompanionTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bridge = WatchCompanionBridge(defaults: defaults, session: nil)
        bridge.activate(accountID: "client-a")
        var command = command()
        command.createdAt = Date()
        command.connectionID = bridge.connectionID
        bridge.clearAccount()
        bridge.activate(accountID: "client-a")
        bridge.publish(workout: workout())
        var count = 0
        bridge.onCommand = { _ in count += 1; return .accepted }
        let reply = await bridge.receive([FWBWatchWire.commandKey: try XCTUnwrap(FWBWatchWire.encode(command))])
        XCTAssertEqual(count, 0)
        XCTAssertEqual(FWBWatchWire.decode(FWBWatchReceipt.self, from: reply[FWBWatchWire.receiptKey])?.outcome.status, .rejected)
    }

    @MainActor
    func testDeferredSetRemainsDurableAndRetriesWhenLoggerPublishes() async throws {
        let suite = "WatchCompanionTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bridge = WatchCompanionBridge(defaults: defaults, session: nil)
        bridge.activate(accountID: "client-a")
        bridge.publish(workout: workout())
        var command = command()
        command.createdAt = Date()
        command.connectionID = bridge.connectionID
        let message = [FWBWatchWire.commandKey: try XCTUnwrap(FWBWatchWire.encode(command))]
        bridge.onCommand = { _ in .deferred() }
        let reply = await bridge.receive(message)
        XCTAssertEqual(FWBWatchWire.decode(FWBWatchReceipt.self, from: reply[FWBWatchWire.receiptKey])?.outcome.status, .deferred)
        let restored = WatchCompanionBridge(defaults: defaults, session: nil)
        restored.activate(accountID: "client-a")
        restored.publish(workout: workout())
        let saved = expectation(description: "queued set saved after restart")
        restored.onCommand = { _ in saved.fulfill(); return .accepted }
        await fulfillment(of: [saved], timeout: 2)
    }
}
