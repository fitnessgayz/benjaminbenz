import Supabase
import SwiftUI
import XCTest
@testable import FWBCoach

final class WorkoutParityTests: XCTestCase {

    func testKeyboardLogUsesExactNumericDraftAndExcludesNoteOrSetName() {
        let earlier = UUID()
        let selected = UUID()
        XCTAssertEqual(WorkoutLogFocus.weight(earlier).numericDraftID, earlier)
        XCTAssertEqual(WorkoutLogFocus.reps(selected).numericDraftID, selected)
        XCTAssertEqual(WorkoutLogFocus.duration(selected).numericDraftID, selected)
        XCTAssertEqual(WorkoutLogFocus.effort(selected).numericDraftID, selected)
        XCTAssertNil(WorkoutLogFocus.note(selected).numericDraftID)
        XCTAssertNil(WorkoutLogFocus.set(selected).numericDraftID)
        XCTAssertEqual(WorkoutParityField.weight(earlier).draftID, earlier)
        XCTAssertEqual(WorkoutParityField.reps(selected).draftID, selected)
        XCTAssertEqual(WorkoutParityField.duration(selected).draftID, selected)
    }
    private let press = Exercise(code: "A1", name: "Dumbbell Press", prescription: "3 × 8–10")
    private let row = Exercise(code: "A2", name: "Dumbbell Row", prescription: "2 × 10")
    private let squat = Exercise(code: "B1", name: "Goblet Squat", prescription: "4 × 8")

    func testFirstWorkoutTourTargetsTheMatchingLayoutAndOptionalIPadEffort() {
        let working = WorkoutSetDraft(exercise: press, setNumber: 1, setType: .working)
        let exercises = [press, row]
        let phone = FirstWorkoutTourStep.steps(exercises: exercises, drafts: [working],
                                              usesDuo: false, showsRepsInReserve: false).map(\.target)
        let duo = FirstWorkoutTourStep.steps(exercises: exercises, drafts: [working],
                                             usesDuo: true, showsRepsInReserve: true).map(\.target)

        XCTAssertEqual(phone.first, .exercise(press.id))
        XCTAssertTrue(phone.contains(.exercise(row.id)))
        XCTAssertFalse(phone.contains(.repsInReserve(working.id)))
        XCTAssertEqual(duo.first, .sidebarExercise(press.id))
        XCTAssertEqual(Array(duo.suffix(2)), [.sidebarExercise(row.id), .finish])
        XCTAssertTrue(duo.contains(.repsInReserve(working.id)))
        XCTAssertEqual(FirstWorkoutTourTarget.repsInReserve(working.id).exerciseID(in: [working]), press.id)
    }

    func testEmptyDuoTourPointsToTheSidebarExercisePicker() {
        let steps = FirstWorkoutTourStep.steps(exercises: [], drafts: [], usesDuo: true, showsRepsInReserve: true)
        XCTAssertEqual(steps.map(\.target), [.sidebarAddExercise])
        XCTAssertEqual(steps.first?.target.opensExercisePicker, true)
    }

    func testNumericEntryAdvancesWeightToRepsThenEnds() {
        let id = UUID()
        XCTAssertEqual(WorkoutLogFocus.next(after: .weight(id)), .reps(id))
        XCTAssertNil(WorkoutLogFocus.next(after: .reps(id)))
    }

    func testTimedEntryAdvancesDurationToWeightThenEnds() {
        let id = UUID()
        XCTAssertEqual(WorkoutLogFocus.next(after: .duration(id)), .weight(id))
        XCTAssertNil(WorkoutLogFocus.next(after: .weight(id), isTimedSet: true))
    }

    func testParityEntryAdvancesWeightToRepsThenEnds() {
        let id = UUID()
        XCTAssertEqual(WorkoutParityField.next(after: .weight(id)), .reps(id))
        XCTAssertNil(WorkoutParityField.next(after: .reps(id)))
    }

    func testKeyboardLogSkipsCompletedRowsButFocusesWeightOfFilledNextSet() {
        let logged = WorkoutSetDraft(exercise: press, setNumber: 1, weight: "80", reps: "8", isCompleted: true)
        let completed = WorkoutSetDraft(exercise: press, setNumber: 2, isCompleted: true)
        let filled = WorkoutSetDraft(exercise: press, setNumber: 3, weight: "85", reps: "8")
        let blank = WorkoutSetDraft(exercise: press, setNumber: 4)
        let nextExercise = WorkoutSetDraft(exercise: squat, setNumber: 1)
        let groups = WorkoutParityModel.groups(exercises: [press, squat], assignments: [:])
        let drafts = [nextExercise, blank, logged, filled, completed]

        XCTAssertEqual(
            WorkoutParityModel.nextKeyboardSetField(after: logged.id, groups: groups, drafts: drafts),
            .weight(filled.id)
        )
        XCTAssertEqual(
            WorkoutParityModel.nextKeyboardSetField(
                after: logged.id, groups: groups, drafts: drafts, excluding: [filled.id, blank.id]
            ),
            .weight(nextExercise.id)
        )
        XCTAssertNil(WorkoutParityModel.nextKeyboardSetField(after: nextExercise.id, groups: groups, drafts: drafts))
    }

    func testExtraSetPromptWaitsForTheLastWorkingSetOfThatExercise() {
        let warmUp = WorkoutSetDraft(exercise: press, setNumber: 0, setType: .warmUp)
        var earlier = WorkoutSetDraft(exercise: press, setNumber: 1)
        let later = WorkoutSetDraft(exercise: press, setNumber: 2, isCompleted: true)
        let partner = WorkoutSetDraft(exercise: squat, setNumber: 1)
        let timed = WorkoutSetDraft(exercise: squat, setNumber: 2, isCompleted: true, setType: .timed)
        let drafts = [warmUp, earlier, later, partner, timed]

        XCTAssertFalse(WorkoutParityModel.canPromptForAnotherSet(after: later.id, drafts: drafts))
        var loggedWarmUp = warmUp
        loggedWarmUp.isCompleted = true
        XCTAssertFalse(WorkoutParityModel.canPromptForAnotherSet(after: loggedWarmUp.id, drafts: [loggedWarmUp, later]))
        XCTAssertFalse(WorkoutParityModel.canPromptForAnotherSet(after: timed.id, drafts: [timed]))
        earlier.isCompleted = true
        XCTAssertTrue(WorkoutParityModel.canPromptForAnotherSet(after: earlier.id, drafts: [warmUp, earlier, later, partner]))
    }

    func testKeyboardAdjustsOnlySelectedWeightOrRepsAndClampsAtZero() {
        var draft = WorkoutSetDraft(exercise: press, setNumber: 1, weight: "80.5", reps: "8")
        WorkoutParityMetric.weight.adjustKeyboardValue(in: &draft, increasing: true)
        WorkoutParityMetric.reps.adjustKeyboardValue(in: &draft, increasing: false)
        XCTAssertEqual(draft.weight, "85.5")
        XCTAssertEqual(draft.reps, "7")

        draft.weight = "2"
        draft.reps = ""
        WorkoutParityMetric.weight.adjustKeyboardValue(in: &draft, increasing: false)
        WorkoutParityMetric.reps.adjustKeyboardValue(in: &draft, increasing: true)
        XCTAssertEqual(draft.weight, "0")
        XCTAssertEqual(draft.reps, "1")

        let cardio = WorkoutSetDraft(exercise: Exercise(code: "CARDIO", name: "Running"), setNumber: 1, setType: .timed)
        XCTAssertNil(WorkoutParityField.reps(cardio.id).keyboardAdjustment(for: cardio))
        XCTAssertNil(WorkoutParityField.duration(cardio.id).keyboardAdjustment(for: cardio))
    }

    func testTimedParityEntryAdvancesWeightToDurationThenEnds() {
        let id = UUID()
        XCTAssertEqual(WorkoutParityField.next(after: .weight(id), isTimedSet: true), .duration(id))
        XCTAssertNil(WorkoutParityField.next(after: .duration(id)))
    }

    func testParityEntryAdvancesFromRepsToRIRWhenAvailable() {
        let id = UUID()
        XCTAssertEqual(WorkoutParityField.rir(id).draftID, id)
        XCTAssertEqual(WorkoutParityField.next(after: .reps(id), canEditRIR: true), .rir(id))
        XCTAssertNil(WorkoutParityField.next(after: .rir(id), canEditRIR: true))
        XCTAssertNil(WorkoutParityField.next(after: .reps(id), isTimedSet: true, canEditRIR: true))
    }

    func testOptionalRIRUsesTheExistingEffortFieldsAndValidation() {
        var draft = WorkoutSetDraft(exercise: press, setNumber: 1, weight: "30", reps: "8")
        draft.setRepsInReserve("2,5")
        XCTAssertEqual(draft.effortScale, .rir)
        XCTAssertEqual(draft.validatedEffortValue, 2.5)
        XCTAssertNil(WorkoutParityModel.validationMessage(for: draft))

        draft.setRepsInReserve("6")
        XCTAssertEqual(WorkoutParityModel.validationMessage(for: draft), "RIR must be 0 to 5.")

        draft.setRepsInReserve("")
        XCTAssertNil(draft.effortScale)
        XCTAssertNil(draft.validatedEffortValue)
        XCTAssertNil(WorkoutParityModel.validationMessage(for: draft))
    }

    func testRIRPreservesExistingRPEAndCompletedValues() {
        var draft = WorkoutSetDraft(exercise: press, setNumber: 1, effortScale: .rpe, effort: "8")
        draft.setRepsInReserve("2")
        XCTAssertEqual(draft.effortScale, .rpe)
        XCTAssertEqual(draft.effort, "8")

        draft.effortScale = .rir
        draft.effort = "1"
        draft.isCompleted = true
        draft.setRepsInReserve("3")
        XCTAssertEqual(draft.effort, "1")

        var timed = WorkoutSetDraft(exercise: press, setNumber: 1, setType: .timed)
        timed.setRepsInReserve("3")
        XCTAssertNil(timed.effortScale)
        XCTAssertTrue(timed.effort.isEmpty)
    }

    func testPRWeightIsAPlaceholderAndWarmUpsUseTheirOwnHistory() {
        XCTAssertEqual(WorkoutLogPlaceholder.weight(setType: .working, personalBest: 225, previous: 185), "225")
        XCTAssertEqual(WorkoutLogPlaceholder.weight(setType: .working, personalBest: nil, previous: 185.5), "185.5")
        XCTAssertEqual(WorkoutLogPlaceholder.weight(setType: .warmUp, personalBest: 225, previous: 45), "45")
        XCTAssertEqual(WorkoutLogPlaceholder.weight(setType: .working, personalBest: nil, previous: nil), "0")
    }

    func testAssignedAndGeneratedWorkingSetsShowPrescribedRepsWithoutHistory() {
        let assigned = press
        let generated = Exercise(code: "CW01", name: "Standing Press", prescription: "8-12 reps x 3 sets")
        for (exercise, expected) in [(assigned, "8–10"), (generated, "8–12")] {
            let draft = WorkoutSetDraft(exercise: exercise, setNumber: 1)
            let guidance = WorkoutSetFieldGuidance.make(
                for: exercise, draft: draft, drafts: [draft], previousRecords: [:]
            )
            XCTAssertEqual(guidance.weight, "0")
            XCTAssertEqual(guidance.reps, expected)
            XCTAssertEqual(guidance.planRepTarget, expected)
            XCTAssertNil(guidance.previous)
            XCTAssertFalse(draft.containsEntry)
            XCTAssertFalse(draft.isCompleted)
            XCTAssertNotNil(WorkoutParityModel.validationMessage(for: draft))
        }
    }

    func testRecentExerciseHistoryOverridesPrescriptionAndCoversExtraSets() {
        let drafts = (1...4).map { draft(press, set: $0) }
        let history = [
            1: record(press, weight: 35, reps: 10, set: 1),
            2: record(press, weight: 40, reps: 9, set: 2)
        ]
        let first = WorkoutSetFieldGuidance.make(for: press, draft: drafts[0], drafts: drafts, previousRecords: history)
        let fourth = WorkoutSetFieldGuidance.make(for: press, draft: drafts[3], drafts: drafts, previousRecords: history)
        XCTAssertEqual(first.weight, "35")
        XCTAssertEqual(first.reps, "10")
        XCTAssertNil(first.planRepTarget)
        XCTAssertEqual(fourth.weight, "40")
        XCTAssertEqual(fourth.reps, "9")
        XCTAssertNil(fourth.planRepTarget)
        XCTAssertEqual(fourth.previous?.setNumber, 2)
        XCTAssertTrue(drafts.allSatisfy { !$0.containsEntry && !$0.isCompleted })
    }

    func testTypedValuesStaySeparateFromGrayGuidanceAndWarmupsDoNotInheritIt() {
        let history = [1: record(press, weight: 40, reps: 9)]
        let entered = draft(press, set: 1, weight: "42.5", reps: "8")
        let guidance = WorkoutSetFieldGuidance.make(for: press, draft: entered, drafts: [entered], previousRecords: history)
        XCTAssertEqual(guidance.weight, "40")
        XCTAssertEqual(guidance.reps, "9")
        XCTAssertEqual(entered.weight, "42.5")
        XCTAssertEqual(entered.reps, "8")

        let warmUp = WorkoutSetDraft(exercise: press, setNumber: WorkoutSetNumber.warmUp(1), setType: .warmUp)
        let warmUpGuidance = WorkoutSetFieldGuidance.make(for: press, draft: warmUp, drafts: [warmUp], previousRecords: history)
        XCTAssertEqual(warmUpGuidance.weight, "0")
        XCTAssertEqual(warmUpGuidance.reps, "0")
        XCTAssertNil(warmUpGuidance.planRepTarget)
        XCTAssertNil(warmUpGuidance.previous)
        XCTAssertFalse(warmUp.containsEntry)
    }

    func testLoggingBlankFieldsUsesExactGraySuggestionsIncludingZeroWeight() {
        let draft = WorkoutSetDraft(exercise: row, setNumber: 1)
        let guidance = WorkoutSetFieldGuidance.make(for: row, draft: draft, drafts: [draft], previousRecords: [:])
        XCTAssertEqual(guidance.weight, "0")
        XCTAssertEqual(guidance.reps, "10")
        XCTAssertEqual(guidance.planRepTarget, "10")
        let logged = guidance.applyingToBlankFields(of: draft)
        XCTAssertEqual(logged.weight, "0")
        XCTAssertEqual(logged.reps, "10")
        XCTAssertNil(WorkoutParityModel.validationMessage(for: logged))
        XCTAssertFalse(draft.containsEntry)
    }

    func testLoggingKeepsTypedValuesAndRejectsGrayZeroOrRangeReps() {
        let draft = WorkoutSetDraft(exercise: press, setNumber: 1, weight: "45")
        let range = WorkoutSetFieldGuidance.make(for: press, draft: draft, drafts: [draft], previousRecords: [:])
        let unresolved = range.applyingToBlankFields(of: draft)
        XCTAssertEqual(unresolved.weight, "45")
        XCTAssertTrue(unresolved.reps.isEmpty)
        XCTAssertNotNil(WorkoutParityModel.validationMessage(for: unresolved))

        let noReps = WorkoutSetFieldGuidance(previous: nil, weight: "0", reps: "0")
        let zeroReps = noReps.applyingToBlankFields(of: WorkoutSetDraft(exercise: press, setNumber: 1))
        XCTAssertEqual(zeroReps.weight, "0")
        XCTAssertTrue(zeroReps.reps.isEmpty)
        XCTAssertNotNil(WorkoutParityModel.validationMessage(for: zeroReps))

        let typed = WorkoutSetDraft(exercise: press, setNumber: 1, weight: "60", reps: "8")
        let unchanged = WorkoutSetFieldGuidance(previous: nil, weight: "40", reps: "10")
            .applyingToBlankFields(of: typed)
        XCTAssertEqual(unchanged.weight, "60")
        XCTAssertEqual(unchanged.reps, "8")
    }

    func testSetSpecificPlanTargetsComeFromTheCorrectSet() {
        let exercise = Exercise(code: "A1", name: "Dumbbell Press", prescription: "3 × 12, 10, 8")
        let drafts = (1...3).map { WorkoutSetDraft(exercise: exercise, setNumber: $0) }
        let guidance = drafts.map {
            WorkoutSetFieldGuidance.make(for: exercise, draft: $0, drafts: drafts, previousRecords: [:])
        }

        XCTAssertEqual(guidance.map(\.reps), ["12", "10", "8"])
        XCTAssertEqual(guidance.compactMap(\.planRepTarget), ["12", "10", "8"])
        XCTAssertTrue(drafts.allSatisfy { $0.reps.isEmpty })
    }

    func testStraightSetsKeepEachExerciseAndStableIdentityAfterReorder() {
        let exercises = [press, row, squat]
        let groups = WorkoutParityModel.groups(exercises: exercises, assignments: [:])
        XCTAssertEqual(groups.map(\.format), [.single, .single, .single])
        XCTAssertEqual(groups.map(\.title), ["Dumbbell Press", "Dumbbell Row", "Goblet Squat"])
        XCTAssertEqual(groups.flatMap(\.exercises), exercises)
        let reordered = WorkoutParityModel.groups(exercises: [squat, press, row], assignments: [:])
        XCTAssertEqual(reordered[1].id, groups[0].id)
    }

    func testDraggingWorkoutCardsMovesGroupedExercisesTogether() throws {
        let lunge = Exercise(code: "C1", name: "Lunge")
        let pair = WorkoutGroupAssignment(id: "A", kind: .superset, label: "Pair")
        let assignments = [press.id: pair, row.id: pair]
        let original = [press, row, squat, lunge]
        let cards = WorkoutParityModel.groups(exercises: original, assignments: assignments)

        let movedDown = try XCTUnwrap(WorkoutParityModel.movingGroup(
            in: original, assignments: assignments,
            from: cards[0].id, to: cards[2].id
        ))
        XCTAssertEqual(movedDown, [squat, lunge, press, row])
        XCTAssertEqual(WorkoutParityModel.groups(exercises: movedDown, assignments: assignments)
            .map(\.id), [cards[1].id, cards[2].id, cards[0].id])

        let movedUp = try XCTUnwrap(WorkoutParityModel.movingGroup(
            in: original, assignments: assignments,
            from: cards[2].id, to: cards[0].id
        ))
        XCTAssertEqual(movedUp, [lunge, press, row, squat])
        XCTAssertNil(WorkoutParityModel.movingGroup(
            in: original, assignments: assignments,
            from: cards[0].id, to: cards[0].id
        ))
    }

    func testCustomSupersetsAndCircuitsUseTheSameProjection() {
        let exercises = [press, row, squat]
        let pairs = WorkoutParityModel.groups(exercises: exercises,
            assignments: WorkoutSequencePlanner.customAssignments(for: .superset, exercises: exercises))
        XCTAssertEqual(pairs.map(\.format), [.superset, .single])
        XCTAssertEqual(pairs[0].exercises, [press, row])
        XCTAssertEqual(pairs[1].exercises, [squat])

        let circuit = WorkoutParityModel.groups(exercises: exercises,
            assignments: WorkoutSequencePlanner.customAssignments(for: .circuit, exercises: exercises))
        XCTAssertEqual(circuit.count, 1)
        XCTAssertEqual(circuit[0].format, .circuit)
        XCTAssertEqual(circuit[0].exercises, exercises)
    }

    func testRestoredCustomFormatMatchesCompleteGroupAssignments() {
        let exercises = [press, row]
        let superset = WorkoutSequencePlanner.customAssignments(for: .superset, exercises: exercises)
        XCTAssertEqual(
            WorkoutSequencePlanner.restoredCustomFormat(
                exercises: exercises, assignments: superset, fallback: .single
            ),
            .superset
        )

        let circuit = WorkoutSequencePlanner.customAssignments(for: .circuit, exercises: exercises)
        XCTAssertEqual(
            WorkoutSequencePlanner.restoredCustomFormat(
                exercises: exercises, assignments: circuit, fallback: .single
            ),
            .circuit
        )

        XCTAssertEqual(
            WorkoutSequencePlanner.restoredCustomFormat(
                exercises: [press, row, squat], assignments: superset, fallback: .single
            ),
            .single
        )
    }

    func testChangingWorkoutFormatKeepsEnteredExerciseAndCanReturnToStraightSets() {
        let loggedSet = WorkoutSetDraft(exercise: press, setNumber: 1,
                                        weight: "45", reps: "8", isCompleted: true)
        let unusedSlot = Exercise(code: "ADD02", name: "", prescription: "3 sets")
        let unusedDraft = WorkoutSetDraft(exercise: unusedSlot, setNumber: 1)
        let cleaned = WorkoutSequencePlanner.removingUnusedPlaceholders(
            exercises: [press, unusedSlot], drafts: [loggedSet, unusedDraft]
        )

        XCTAssertEqual(cleaned.exercises, [press])
        XCTAssertEqual(cleaned.drafts, [loggedSet])

        for format in [CustomWorkoutFormat.superset, .circuit] {
            let assignments = format == .circuit
                ? WorkoutRoundLayout.circuitAssignments(exercises: cleaned.exercises)
                : WorkoutSequencePlanner.customAssignments(for: format, exercises: cleaned.exercises)
            let incomplete = WorkoutSequencePlanner.firstIncompleteCustomGroup(
                for: format, exercises: cleaned.exercises, assignments: assignments
            )
            XCTAssertEqual(incomplete, assignments[press.id])

            let straightAssignments = WorkoutSequencePlanner.customAssignments(
                for: .single, exercises: cleaned.exercises
            )
            XCTAssertTrue(straightAssignments.isEmpty)
            XCTAssertEqual(cleaned.exercises[0].id, press.id)
            XCTAssertEqual(cleaned.drafts[0], loggedSet)
        }
    }

    func testChangingFormatPreservesAnUnfilledExerciseWithEnteredNotes() {
        let unnamed = Exercise(code: "ADD03", name: "", prescription: "3 sets")
        let notedSet = WorkoutSetDraft(exercise: unnamed, setNumber: 1, notes: "Use lighter weight")
        let cleaned = WorkoutSequencePlanner.removingUnusedPlaceholders(
            exercises: [press, unnamed], drafts: [WorkoutSetDraft(exercise: press, setNumber: 1), notedSet]
        )
        XCTAssertEqual(cleaned.exercises.map(\.id), [press.id, unnamed.id])
        XCTAssertTrue(cleaned.drafts.contains(notedSet))
    }

    func testReturningToStraightSetsClearsOnlyUnusedWarmUps() {
        let workingSet = WorkoutSetDraft(exercise: press, setNumber: 1, weight: "45", reps: "8", isCompleted: true)
        let emptyWarmUp = WorkoutSetDraft(exercise: press, setNumber: WorkoutSetNumber.warmUp(1), setType: .warmUp)
        let enteredWarmUp = WorkoutSetDraft(exercise: press, setNumber: WorkoutSetNumber.warmUp(2),
                                            weight: "20", reps: "10", setType: .warmUp)

        let restored = WorkoutSequencePlanner.removingUnenteredWarmUps([workingSet, emptyWarmUp, enteredWarmUp])
        XCTAssertEqual(restored, [workingSet, enteredWarmUp])
    }

    func testAllCustomWorkoutFormatsCanSwitchInEitherDirectionWithoutLosingLogs() {
        let unusedSlot = Exercise(code: "ADD04", name: "", prescription: "3 sets")
        let loggedSets = [
            WorkoutSetDraft(exercise: press, setNumber: 1, weight: "45", reps: "8", isCompleted: true),
            WorkoutSetDraft(exercise: row, setNumber: 1, weight: "35", reps: "10", notes: "Slow tempo"),
            WorkoutSetDraft(exercise: squat, setNumber: 1, weight: "0", reps: "12")
        ]
        let formats = CustomWorkoutFormat.allCases

        for startingFormat in formats {
            let starting = WorkoutSequencePlanner.transition(
                to: startingFormat,
                exercises: [press, row, squat, unusedSlot],
                drafts: loggedSets + [WorkoutSetDraft(exercise: unusedSlot, setNumber: 1)]
            )
            for nextFormat in formats where nextFormat != startingFormat {
                let switched = WorkoutSequencePlanner.transition(
                    to: nextFormat, exercises: starting.exercises, drafts: starting.drafts
                )
                XCTAssertEqual(switched.exercises.map(\.id), [press.id, row.id, squat.id])
                XCTAssertEqual(switched.drafts, loggedSets)
                if nextFormat == .single {
                    XCTAssertTrue(switched.assignments.isEmpty)
                } else {
                    let expectedKind: WorkoutGroupKind = nextFormat == .superset ? .superset : .circuit
                    XCTAssertEqual(switched.assignments.count, 3)
                    XCTAssertTrue(switched.assignments.values.allSatisfy { $0.kind == expectedKind })
                }
                let labels = WorkoutSequencePlanner.customExerciseLabels(
                    exercises: switched.exercises, assignments: switched.assignments
                )
                let expectedLabels = nextFormat == .single ? ["A1", "B1", "C1"]
                    : nextFormat == .superset ? ["A1", "A2", "B1"] : ["A1", "A2", "A3"]
                XCTAssertEqual([press, row, squat].compactMap { labels[$0.id] }, expectedLabels)

                let returned = WorkoutSequencePlanner.transition(
                    to: startingFormat, exercises: switched.exercises, drafts: switched.drafts
                )
                XCTAssertEqual(returned.exercises.map(\.id), [press.id, row.id, squat.id])
                XCTAssertEqual(returned.drafts, loggedSets)
            }
        }
    }

    func testSecondSupersetExerciseBecomesB1WhenReturningToStraightSets() {
        let logged = WorkoutSetDraft(exercise: press, setNumber: 1, weight: "50", reps: "8", isCompleted: true)
        let superset = WorkoutSequencePlanner.transition(
            to: .superset, exercises: [press, row], drafts: [logged, WorkoutSetDraft(exercise: row, setNumber: 1)]
        )
        let groupedLabels = WorkoutSequencePlanner.customExerciseLabels(
            exercises: superset.exercises, assignments: superset.assignments
        )
        XCTAssertEqual(groupedLabels[press.id], "A1")
        XCTAssertEqual(groupedLabels[row.id], "A2")

        let straight = WorkoutSequencePlanner.transition(
            to: .single, exercises: superset.exercises, drafts: superset.drafts
        )
        let straightLabels = WorkoutSequencePlanner.customExerciseLabels(
            exercises: straight.exercises, assignments: straight.assignments
        )
        XCTAssertEqual(straightLabels[press.id], "A1")
        XCTAssertEqual(straightLabels[row.id], "B1")
        XCTAssertEqual(straight.drafts.first, logged)
    }

    func testAssignedNonadjacentGroupsRetainOrderAndPrescriptions() {
        let workout = Workout(title: "Assigned", format: "superset", exercises: [press, squat, row])
        let groups = WorkoutParityModel.groups(exercises: workout.exercises,
            assignments: WorkoutSequencePlanner.inferredAssignments(for: workout))
        XCTAssertEqual(groups.map(\.format), [.superset, .single])
        XCTAssertEqual(groups[0].exercises, [press, row])
        XCTAssertEqual(groups[0].exercises.map(\.prescription), ["3 × 8–10", "2 × 10"])
        XCTAssertEqual(groups[1].exercises, [squat])
    }

    func testMixedGroupsWithMatchingIDsButDifferentKindsStaySeparate() {
        let fourth = Exercise(code: "B2", name: "Lunge")
        let pair = WorkoutGroupAssignment(id: "A", kind: .superset, label: "Pair")
        let circuit = WorkoutGroupAssignment(id: "A", kind: .circuit, label: "Circuit")
        let groups = WorkoutParityModel.groups(exercises: [press, row, squat, fourth], assignments: [
            press.id: pair, row.id: pair, squat.id: circuit, fourth.id: circuit
        ])
        XCTAssertEqual(groups.map(\.format), [.superset, .circuit])
        XCTAssertEqual(Set(groups.map(\.id)).count, 2)
    }

    func testRoundsPreserveUnequalSetCountsGapsAndSeparateWarmups() {
        let group = pairedGroup()
        let drafts = [
            draft(press, set: 1), draft(row, set: 1), draft(press, set: 3),
            draft(press, set: WorkoutSetNumber.warmUp(1)), draft(row, set: WorkoutSetNumber.warmUp(2))
        ]
        XCTAssertEqual(WorkoutParityModel.roundCount(group: group, drafts: drafts), 2)
        XCTAssertEqual(WorkoutParityModel.roundDrafts(group: group, round: 1, drafts: drafts).map(\.exerciseCode), ["A1", "A2"])
        XCTAssertEqual(WorkoutParityModel.roundDrafts(group: group, round: 2, drafts: drafts).map(\.setNumber), [3])
        XCTAssertEqual(WorkoutParityModel.roundDrafts(group: group, round: 0, drafts: drafts).map(\.setNumber), [1001, 1002])
        XCTAssertTrue(WorkoutParityModel.roundDrafts(group: group, round: 3, drafts: drafts).isEmpty)
        XCTAssertTrue(WorkoutParityModel.roundDrafts(group: group, round: -1, drafts: drafts).isEmpty)
    }

    func testChangingSupersetWorkingSetConvertsTheSameRoundWithItsValues() throws {
        let oldWarmUp = draft(press, set: WorkoutSetNumber.warmUp(1))
        let pressFirst = draft(press, set: 1)
        let pressSecond = WorkoutSetDraft(exercise: press, setNumber: 3, weight: "65", reps: "8",
                                         notes: "Keep elbows tucked", effortScale: .rir, effort: "2",
                                         isCompleted: true)
        let rowFirst = draft(row, set: 1)
        let rowSecond = WorkoutSetDraft(exercise: row, setNumber: 2, weight: "40", reps: "10")
        let rowThird = draft(row, set: 3)
        let standalone = draft(squat, set: 2)
        let original = [rowThird, pressSecond, oldWarmUp, pressFirst, rowFirst, rowSecond, standalone]

        let updated = try XCTUnwrap(WorkoutParityModel.convertingRoundToWarmUp(
            containing: pressSecond.id, in: pairedGroup(), drafts: original
        ))

        XCTAssertEqual(updated.map(\.id), original.map(\.id))
        XCTAssertEqual(updated.map(\.setNumber), [2, 1002, 1001, 1, 1, 1002, 2])
        XCTAssertEqual(updated[1].setType, .warmUp)
        XCTAssertEqual(updated[1].weight, "65")
        XCTAssertEqual(updated[1].reps, "8")
        XCTAssertEqual(updated[1].notes, "Keep elbows tucked")
        XCTAssertTrue(updated[1].isCompleted)
        XCTAssertNil(updated[1].effortScale)
        XCTAssertTrue(updated[1].effort.isEmpty)
        XCTAssertEqual(updated[2], oldWarmUp)
        XCTAssertEqual(updated[5].setType, .warmUp)
        XCTAssertEqual(updated[5].weight, "40")
        XCTAssertEqual(updated[5].reps, "10")
        XCTAssertEqual(updated[6], standalone)
    }

    func testChangingCircuitWorkingSetConvertsAllExercisesInThatRound() throws {
        let exercises = [press, row, squat]
        let group = try XCTUnwrap(WorkoutParityModel.groups(exercises: exercises,
            assignments: WorkoutSequencePlanner.customAssignments(for: .circuit, exercises: exercises)).first)
        let first = exercises.map { draft($0, set: 1) }
        let second = exercises.map { draft($0, set: 2) }
        let updated = try XCTUnwrap(WorkoutParityModel.convertingRoundToWarmUp(
            containing: second[1].id, in: group, drafts: first + second
        ))

        XCTAssertEqual(Array(updated.prefix(3)), first)
        XCTAssertEqual(updated.suffix(3).map(\.warmUpOrdinal), [1, 1, 1])
        XCTAssertTrue(updated.suffix(3).allSatisfy(\.isWarmUp))
    }

    func testChangingCircuitWorkingSetLeavesTimedAndMissingSetsAlone() throws {
        let exercises = [press, row, squat]
        let group = try XCTUnwrap(WorkoutParityModel.groups(exercises: exercises,
            assignments: WorkoutSequencePlanner.customAssignments(for: .circuit, exercises: exercises)).first)
        let first = exercises.map { draft($0, set: 1) }
        let source = draft(press, set: 2)
        let timed = WorkoutSetDraft(exercise: row, setNumber: 2, duration: "30", setType: .timed)
        let updated = try XCTUnwrap(WorkoutParityModel.convertingRoundToWarmUp(
            containing: source.id, in: group, drafts: first + [source, timed]
        ))
        XCTAssertEqual(Array(updated.prefix(3)), first)
        XCTAssertTrue(updated[3].isWarmUp)
        XCTAssertEqual(updated[4], timed)
    }

    func testGroupedLoggingAdvancesThroughSupersetAndNextRound() {
        let group = pairedGroup()
        var drafts = [draft(press, set: 1), draft(row, set: 1),
                      draft(press, set: 2), draft(row, set: 2)]
        drafts[0].isCompleted = true
        XCTAssertEqual(WorkoutParityModel.nextExerciseToLog(after: drafts[0].id,
            group: group, drafts: drafts), row)
        drafts[1].isCompleted = true
        XCTAssertEqual(WorkoutParityModel.nextExerciseToLog(after: drafts[1].id,
            group: group, drafts: drafts), press)
        drafts[2].isCompleted = true
        XCTAssertEqual(WorkoutParityModel.nextExerciseToLog(after: drafts[2].id,
            group: group, drafts: drafts), row)
        drafts[3].isCompleted = true
        XCTAssertNil(WorkoutParityModel.nextExerciseToLog(after: drafts[3].id,
            group: group, drafts: drafts))
    }

    func testCircuitLoggingSkipsAlreadyCompletedExercise() {
        let third = Exercise(code: "A3", name: "Lunge")
        let group = WorkoutParityGroup(id: "circuit", number: 1, format: .circuit,
                                       exercises: [press, row, third], title: "Circuit 1")
        var drafts = [draft(press, set: 1), draft(row, set: 1), draft(third, set: 1)]
        drafts[0].isCompleted = true
        drafts[1].isCompleted = true
        XCTAssertEqual(WorkoutParityModel.nextExerciseToLog(after: drafts[0].id,
            group: group, drafts: drafts), third)
    }

    func testGroupedLoggingAlternatesWhenExercisesHaveUnequalSetLayouts() {
        let group = pairedGroup()
        var drafts = [draft(press, set: WorkoutSetNumber.warmUp(1)),
                      draft(press, set: 1), draft(row, set: 1),
                      draft(press, set: 2), draft(row, set: 2)]
        drafts[0].isCompleted = true
        XCTAssertEqual(WorkoutParityModel.nextExerciseToLog(after: drafts[0].id,
            group: group, drafts: drafts), row)
        drafts[2].isCompleted = true
        XCTAssertEqual(WorkoutParityModel.nextExerciseToLog(after: drafts[2].id,
            group: group, drafts: drafts), press)
        drafts[1].isCompleted = true
        XCTAssertEqual(WorkoutParityModel.nextExerciseToLog(after: drafts[1].id,
            group: group, drafts: drafts), row)
    }

    func testStraightSetMenusAddWarmUpsAndWorkingSetsWithoutChangingEnteredRows() throws {
        let first = WorkoutSetDraft(exercise: press, setNumber: 1, weight: "45", reps: "8")
        let initial = [first, draft(press, set: 2), draft(press, set: 3)]
        let withWarmUps = try XCTUnwrap(WorkoutParityModel.resizedStraightSetDrafts(
            for: press, warmUp: true, count: 3, drafts: initial
        ))
        XCTAssertEqual(withWarmUps.filter(\.isWarmUp).map(\.setNumber), [1001, 1002, 1003])
        let expanded = try XCTUnwrap(WorkoutParityModel.resizedStraightSetDrafts(
            for: press, warmUp: false, count: 10, drafts: withWarmUps
        ))
        XCTAssertEqual(expanded.filter { !$0.isWarmUp }.count, 10)
        XCTAssertEqual(expanded.first?.id, first.id)
        XCTAssertEqual(expanded.first?.weight, "45")

        let reduced = try XCTUnwrap(WorkoutParityModel.resizedStraightSetDrafts(
            for: press, warmUp: false, count: 1, drafts: expanded
        ))
        XCTAssertEqual(reduced.filter { !$0.isWarmUp }.map(\.id), [first.id])
        XCTAssertEqual(reduced.filter(\.isWarmUp).count, 3)
        XCTAssertEqual(reduced.first?.reps, "8")
    }

    func testStraightSetMenusRefuseToRemoveEnteredOrCompletedRows() throws {
        let warmUp = WorkoutSetDraft(exercise: press, setNumber: WorkoutSetNumber.warmUp(1),
                                     weight: "20", setType: .warmUp)
        var last = draft(press, set: 3)
        last.isCompleted = true
        let current = [draft(press, set: 1), draft(press, set: 2), last, warmUp]
        XCTAssertNil(WorkoutParityModel.resizedStraightSetDrafts(
            for: press, warmUp: true, count: 0, drafts: current
        ))
        XCTAssertNil(WorkoutParityModel.resizedStraightSetDrafts(
            for: press, warmUp: false, count: 2, drafts: current
        ))
        XCTAssertNil(WorkoutParityModel.resizedStraightSetDrafts(
            for: press, warmUp: false, count: 11, drafts: current
        ))
        XCTAssertNil(WorkoutParityModel.resizedStraightSetDrafts(
            for: press, warmUp: true, count: 4, drafts: current
        ))
        XCTAssertEqual(current.count, 4)
    }

    func testStraightSetMenuPreservesLegacyCountAboveNewLimit() throws {
        var legacy = (1...11).map { draft(press, set: $0) }
        legacy[10].weight = "70"
        XCTAssertNil(WorkoutParityModel.resizedStraightSetDrafts(
            for: press, warmUp: false, count: 10, drafts: legacy
        ))
        XCTAssertEqual(legacy.count, 11)
        legacy[10].weight = ""
        let reduced = try XCTUnwrap(WorkoutParityModel.resizedStraightSetDrafts(
            for: press, warmUp: false, count: 10, drafts: legacy
        ))
        XCTAssertEqual(reduced.count, 10)
        XCTAssertEqual(reduced.map(\.id), Array(legacy.prefix(10)).map(\.id))
    }

    func testSupersetAndCircuitCountMenusResizeEveryExercise() throws {
        for format in [CustomWorkoutFormat.superset, .circuit] {
            let exercises = format == .superset ? [press, row] : [press, row, squat]
            let group = WorkoutParityGroup(id: "custom:\(format.rawValue)", number: 1,
                format: format, exercises: exercises, title: format.title)
            let first = draft(press, set: 1, weight: "45", reps: "8")
            let initial = [first] + exercises.flatMap { exercise in
                (exercise.code == press.code ? 2...3 : 1...3).map { draft(exercise, set: $0) }
            } + exercises.map { draft($0, set: WorkoutSetNumber.warmUp(1)) }

            XCTAssertEqual(WorkoutParityModel.warmUpCount(group: group, drafts: initial), 1)
            let warmUps = try XCTUnwrap(WorkoutParityModel.resizedGroupSetDrafts(
                group: group, warmUp: true, count: 3, drafts: initial))
            let expanded = try XCTUnwrap(WorkoutParityModel.resizedGroupSetDrafts(
                group: group, warmUp: false, count: 10, drafts: warmUps))
            XCTAssertEqual(WorkoutParityModel.warmUpCount(group: group, drafts: expanded), 3)
            XCTAssertEqual(WorkoutParityModel.roundCount(group: group, drafts: expanded), 10)
            for exercise in exercises {
                XCTAssertEqual(expanded.filter { $0.exerciseCode == exercise.code && $0.isWarmUp }.count, 3)
                XCTAssertEqual(expanded.filter { $0.exerciseCode == exercise.code && !$0.isWarmUp }.count, 10)
            }
            XCTAssertEqual(expanded.first?.id, first.id)
            XCTAssertEqual(expanded.first?.weight, "45")

            let reduced = try XCTUnwrap(WorkoutParityModel.resizedGroupSetDrafts(
                group: group, warmUp: false, count: 1, drafts: expanded))
            XCTAssertEqual(WorkoutParityModel.roundCount(group: group, drafts: reduced), 1)
            XCTAssertEqual(reduced.first?.id, first.id)
            XCTAssertEqual(reduced.first?.reps, "8")
        }
    }

    func testGroupedCountReductionIsAtomicWhenCompanionSetHasAnEntry() {
        let group = pairedGroup()
        let initial = [draft(press, set: 1), draft(press, set: 2),
                       draft(row, set: 1), draft(row, set: 2, weight: "30")]
        XCTAssertNil(WorkoutParityModel.resizedGroupSetDrafts(
            group: group, warmUp: false, count: 1, drafts: initial))
        XCTAssertEqual(initial.count, 4)
        XCTAssertEqual(WorkoutParityModel.roundCount(group: group, drafts: initial), 2)

        let warmUps = [draft(press, set: WorkoutSetNumber.warmUp(1)),
                       draft(row, set: WorkoutSetNumber.warmUp(1), weight: "15")]
        XCTAssertNil(WorkoutParityModel.resizedGroupSetDrafts(
            group: group, warmUp: true, count: 0, drafts: warmUps))
        XCTAssertEqual(WorkoutParityModel.warmUpCount(group: group, drafts: warmUps), 1)
    }

    func testSetLayoutPersistenceDetectsRedistributionAndWarmUpAtSameTotal() {
        let baseline = (1...3).map { draft(press, set: $0) }
            + (1...3).map { draft(row, set: $0) }
        let redistributed = (1...4).map { draft(press, set: $0) }
            + (1...2).map { draft(row, set: $0) }
        let withWarmUp = (1...2).map { draft(press, set: $0) }
            + [WorkoutSetDraft(exercise: press, setNumber: WorkoutSetNumber.warmUp(1), setType: .warmUp)]
            + (1...3).map { draft(row, set: $0) }
        XCTAssertEqual(redistributed.count, baseline.count)
        XCTAssertEqual(withWarmUp.count, baseline.count)
        XCTAssertTrue(WorkoutParityModel.matchesSetLayout(baseline, baseline: baseline))
        XCTAssertFalse(WorkoutParityModel.matchesSetLayout(redistributed, baseline: baseline))
        XCTAssertFalse(WorkoutParityModel.matchesSetLayout(withWarmUp, baseline: baseline))
    }

    func testActiveOutlineAdvancesFromLastSupersetRoundToNextExercise() {
        let assignment = WorkoutGroupAssignment(id: "A", kind: .superset, label: "Superset A")
        let groups = WorkoutParityModel.groups(exercises: [press, row, squat], assignments: [
            press.id: assignment, row.id: assignment
        ])
        var drafts = [
            draft(press, set: 1), draft(row, set: 1),
            draft(press, set: 2), draft(row, set: 2),
            draft(squat, set: 1)
        ]

        XCTAssertEqual(WorkoutParityModel.nextUnloggedRound(groups: groups, drafts: drafts)?.groupID, groups[0].id)
        XCTAssertEqual(WorkoutParityModel.nextUnloggedRound(groups: groups, drafts: drafts)?.round, 1)
        for index in drafts.indices where drafts[index].setNumber == 1 && drafts[index].exerciseCode != squat.code {
            drafts[index].isCompleted = true
        }
        XCTAssertEqual(WorkoutParityModel.nextUnloggedRound(groups: groups, drafts: drafts)?.round, 2)
        for index in drafts.indices where drafts[index].setNumber == 2 { drafts[index].isCompleted = true }
        XCTAssertEqual(WorkoutParityModel.nextUnloggedRound(groups: groups, drafts: drafts)?.groupID, groups[1].id)
        XCTAssertEqual(WorkoutParityModel.nextUnloggedRound(groups: groups, drafts: drafts)?.round, 1)
        drafts[4].isCompleted = true
        XCTAssertNil(WorkoutParityModel.nextUnloggedRound(groups: groups, drafts: drafts))
    }

    func testEachWorkoutCardHighlightsItsOwnNextUnloggedRound() {
        let groups = WorkoutParityModel.groups(exercises: [press, row], assignments: [:])
        var finishedRow = draft(row, set: 1, weight: "15", reps: "12")
        finishedRow.isCompleted = true
        let drafts = [draft(press, set: 1), finishedRow, draft(row, set: 2, weight: "20", reps: "10")]

        XCTAssertEqual(WorkoutParityModel.nextUnloggedRound(groups: groups, drafts: drafts)?.groupID, groups[0].id)
        XCTAssertEqual(WorkoutParityModel.nextUnloggedRound(group: groups[0], drafts: drafts), 1)
        XCTAssertEqual(WorkoutParityModel.nextUnloggedRound(group: groups[1], drafts: drafts), 2)
    }

    func testSupersetHighlightsRoundThreeAfterTwoRoundsAreLogged() {
        let assignment = WorkoutGroupAssignment(id: "A", kind: .superset, label: "Superset A")
        let groups = WorkoutParityModel.groups(exercises: [squat, press, row], assignments: [
            press.id: assignment, row.id: assignment
        ])
        let group = groups[1]
        var drafts = [draft(squat, set: 1)] + (1...3).flatMap { round in
            [draft(press, set: round, weight: "30", reps: "12"),
             draft(row, set: round, weight: "15", reps: "15")]
        }
        for index in drafts.indices where drafts[index].setNumber < 3 && drafts[index].exerciseCode != squat.code {
            drafts[index].isCompleted = true
        }

        XCTAssertEqual(WorkoutParityModel.nextUnloggedRound(groups: groups, drafts: drafts)?.groupID, groups[0].id)
        XCTAssertEqual(WorkoutParityModel.nextUnloggedRound(group: group, drafts: drafts), 3)
        for index in drafts.indices where drafts[index].setNumber == 3 && drafts[index].exerciseCode != squat.code {
            drafts[index].isCompleted = true
        }
        XCTAssertNil(WorkoutParityModel.nextUnloggedRound(group: group, drafts: drafts))
    }

    func testOptionalWarmupAndExplicitBodyweightValidation() {
        var warmup = draft(press, set: 1001)
        warmup.notes = "Optional preparation"
        XCTAssertNil(WorkoutParityModel.validationMessage(for: warmup))
        warmup.weight = "0"
        XCTAssertNotNil(WorkoutParityModel.validationMessage(for: warmup))
        warmup.reps = "0"
        XCTAssertNil(WorkoutParityModel.validationMessage(for: warmup))

        var working = draft(press, set: 1, reps: "8")
        XCTAssertNotNil(WorkoutParityModel.validationMessage(for: working))
        working.weight = "0"
        XCTAssertNil(WorkoutParityModel.validationMessage(for: working))
        working.reps = "0"
        XCTAssertNotNil(WorkoutParityModel.validationMessage(for: working))
        working.reps = "8"
        for weight in ["-1", "nan", "inf"] {
            working.weight = weight
            XCTAssertNotNil(WorkoutParityModel.validationMessage(for: working))
        }
    }

    func testTimedDurationAndRIRValidation() {
        var timed = WorkoutSetDraft(exercise: press, setNumber: 1, setType: .timed)
        XCTAssertNotNil(WorkoutParityModel.validationMessage(for: timed))
        for value in ["0", "-3", "nan", "inf"] {
            timed.duration = value
            XCTAssertNotNil(WorkoutParityModel.validationMessage(for: timed))
        }
        timed.duration = "30"
        XCTAssertNil(WorkoutParityModel.validationMessage(for: timed))
        timed.effortScale = .rir
        for value in ["0", "5", "2.5"] {
            timed.effort = value
            XCTAssertNil(WorkoutParityModel.validationMessage(for: timed))
        }
        for value in ["-1", "6", "nan"] {
            timed.effort = value
            XCTAssertNotNil(WorkoutParityModel.validationMessage(for: timed))
        }
    }

    func testPersonalRecordIsOneActualSetExcludingWarmupAndOtherExercises() {
        let heavy = record(press, weight: 80, reps: 5)
        let history = [
            record(press, weight: 60, reps: 15), heavy,
            record(press, weight: 100, reps: 12, type: .warmUp),
            record(row, weight: 120, reps: 8),
            record(press, weight: 120, reps: 0)
        ]
        XCTAssertEqual(WorkoutParityModel.personalRecord(for: press, history: history), heavy)
        let bodyweight = record(press, weight: 0, reps: 20)
        XCTAssertEqual(WorkoutParityModel.personalRecord(for: press, history: [bodyweight]), bodyweight)
    }

    func testUnnamedCustomSlotDoesNotShowHistoryFromReusedExerciseCode() {
        let unnamed = Exercise(code: "A1", name: " \n ")
        let prior = record(press, weight: 45, reps: 10, date: "2026-10-07")
        let session = WorkoutHistorySession(entryDate: "2026-10-07", workoutTitle: "Previous workout", records: [prior])

        XCTAssertNil(WorkoutParityModel.personalRecord(for: unnamed, history: [prior]))
        XCTAssertTrue(WorkoutParityModel.recentHistory(for: unnamed, sessions: [session],
            through: "2026-10-08", excluding: nil).isEmpty)

        let reference = WorkoutEntryReferenceData.make(exercises: [unnamed], suggestedExercises: [],
            approvedExercises: [], historyNames: [], history: [session])
        XCTAssertNil(reference.personalRecord(for: unnamed, setType: .working))
        XCTAssertTrue(reference.previousRecords(for: unnamed).isEmpty)
        XCTAssertEqual(WorkoutParityModel.personalRecord(for: press, history: [prior]), prior)
    }

    func testGymLocationKeepsMachineRecordsSeparate() {
        let downtown = record(press, weight: 80, reps: 8, gym: "Downtown Gym")
        let uptown = record(press, weight: 120, reps: 8, gym: "Uptown Gym")
        let legacy = record(press, weight: 150, reps: 5)
        let history = [downtown, uptown, legacy]

        XCTAssertEqual(WorkoutParityModel.personalRecord(for: press, history: history, gymName: " downtown  gym "), downtown)
        XCTAssertEqual(WorkoutParityModel.personalRecord(for: press, history: history, gymName: "Uptown Gym"), uptown)
        XCTAssertNil(WorkoutParityModel.personalRecord(for: press, history: history, gymName: "Home"))
        XCTAssertEqual(WorkoutParityModel.personalRecord(for: press, history: history), legacy)

        let source = WorkoutHistorySession(entryDate: "2026-09-24", workoutTitle: "Previous workout", records: history)
        let snapshot = WorkoutEntryReferenceData.make(exercises: [press], suggestedExercises: [],
            approvedExercises: [], historyNames: [], history: [source], gymName: "Downtown Gym")
        XCTAssertEqual(snapshot.personalRecord(for: press, setType: .working), downtown)
        XCTAssertEqual(snapshot.displayedPersonalRecord(for: press, setType: .working, selectedGym: " downtown  gym "), downtown)
        XCTAssertNil(snapshot.displayedPersonalRecord(for: press, setType: .working, selectedGym: "Uptown Gym"))
        XCTAssertNil(snapshot.displayedPersonalRecord(for: press, setType: .working, selectedGym: nil))
        XCTAssertEqual(snapshot.historyForDisplay(selectedGym: "Downtown Gym").flatMap(\.records), [downtown])
        XCTAssertTrue(snapshot.historyForDisplay(selectedGym: "Uptown Gym").isEmpty)
        XCTAssertEqual(snapshot.displayedPreviousRecords(for: press, selectedGym: " downtown  gym ")[1], downtown)
        XCTAssertTrue(snapshot.displayedPreviousRecords(for: press, selectedGym: "Uptown Gym").isEmpty)
        XCTAssertTrue(snapshot.displayedPreviousRecords(for: press, selectedGym: nil).isEmpty)

        func displayedSnapshot(_ gym: String?) -> WorkoutEntryReferenceData {
            WorkoutEntryReferenceData.make(exercises: [press], suggestedExercises: [],
                approvedExercises: [], historyNames: [], history: [source], gymName: gym)
        }

        let moved = displayedSnapshot("Uptown Gym")
        XCTAssertEqual(moved.displayedPersonalRecord(for: press, setType: .working, selectedGym: "Uptown Gym"), uptown)
        XCTAssertNil(moved.displayedPersonalRecord(for: press, setType: .working, selectedGym: "Downtown Gym"))
        XCTAssertEqual(moved.historyForDisplay(selectedGym: "Uptown Gym").flatMap(\.records), [uptown])
        XCTAssertEqual(moved.displayedPreviousRecords(for: press, selectedGym: "Uptown Gym")[1], uptown)
        let unknown = displayedSnapshot("Unknown Gym")
        XCTAssertNil(unknown.displayedPersonalRecord(for: press, setType: .working, selectedGym: "Unknown Gym"))
        XCTAssertTrue(unknown.historyForDisplay(selectedGym: "Unknown Gym").isEmpty)
        let unset = displayedSnapshot("  ")
        XCTAssertEqual(unset.displayedPersonalRecord(for: press, setType: .working, selectedGym: nil), legacy)
        XCTAssertEqual(unset.historyForDisplay(selectedGym: nil).flatMap(\.records), history)
        let mismatchedMovement = Exercise(code: press.code, name: "Different movement")
        XCTAssertNil(moved.displayedPersonalRecord(for: mismatchedMovement, setType: .working, selectedGym: "Uptown Gym"))

        let group = WorkoutParityModel.groups(exercises: [press], assignments: [:])[0]
        let copy = WorkoutParityModel.copyPersonalRecords(group: group, round: 1,
            drafts: [draft(press, set: 1)], history: history, gymName: "Uptown Gym")
        XCTAssertEqual(copy.drafts[0].weight, "120")

        let recentOtherGym = WorkoutHistorySession(entryDate: "2026-09-25", workoutTitle: "Previous workout",
            records: [record(press, weight: 120, reps: 8, date: "2026-09-25", gym: "Uptown Gym")])
        let previous = PreviousWorkoutResults.sets(for: press, before: "2026-09-26",
            in: [source, recentOtherGym], gymName: "Downtown Gym")
        XCTAssertEqual(previous[1]?.firstValue, 80)

        let downtownSnapshot = WorkoutEntryReferenceData.make(exercises: [press], suggestedExercises: [],
            approvedExercises: [], historyNames: [], history: [source, recentOtherGym],
            gymName: "Downtown Gym", before: "2026-09-26")
        XCTAssertEqual(downtownSnapshot.previousRecord(for: press, setNumber: 1)?.weightUsed, 80)
        let uptownSnapshot = WorkoutEntryReferenceData.make(exercises: [press], suggestedExercises: [],
            approvedExercises: [], historyNames: [], history: [source, recentOtherGym],
            gymName: "Uptown Gym", before: "2026-09-26")
        XCTAssertEqual(uptownSnapshot.previousRecord(for: press, setNumber: 1)?.weightUsed, 120)
    }

    func testGymHistoryCombinesRecentChoicesAndSavedLogsWithoutDuplicates() {
        let names = WorkoutGym.history(
            recent: ["  Alex Fitness  ", "Home"],
            sessionGyms: ["alex fitness", nil, "Downtown Gym", "Home"]
        )
        XCTAssertEqual(names, ["Alex Fitness", "Home", "Downtown Gym"])
    }

    func testDefaultGymIsOptionalAndScopedToClient() {
        let suite = "WorkoutGymTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        WorkoutGym.setDefault("  Alex   Fitness  ", for: " Client@Example.com ", defaults: defaults)
        XCTAssertEqual(WorkoutGym.defaultName(for: "client@example.com", defaults: defaults), "Alex Fitness")
        XCTAssertNil(WorkoutGym.defaultName(for: "other@example.com", defaults: defaults))

        WorkoutGym.setDefault(nil, for: "client@example.com", defaults: defaults)
        XCTAssertNil(WorkoutGym.defaultName(for: "client@example.com", defaults: defaults))
    }

    func testRemovedGymStaysOutOfHistoryUntilChosenAgain() {
        let suite = "WorkoutGymTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let email = "client@example.com"
        WorkoutGym.remember("Alex Fitness", for: email, defaults: defaults)
        WorkoutGym.setDefault("Alex Fitness", for: email, defaults: defaults)

        WorkoutGym.forget("alex fitness", for: email, defaults: defaults)
        XCTAssertTrue(WorkoutGym.recent(for: email, defaults: defaults).isEmpty)
        XCTAssertNil(WorkoutGym.defaultName(for: email, defaults: defaults))
        XCTAssertTrue(WorkoutGym.history(recent: [], sessionGyms: ["Alex Fitness"],
                                         hidden: WorkoutGym.hidden(for: email, defaults: defaults)).isEmpty)

        WorkoutGym.remember("Alex Fitness", for: email, defaults: defaults)
        XCTAssertEqual(WorkoutGym.recent(for: email, defaults: defaults), ["Alex Fitness"])
        XCTAssertTrue(WorkoutGym.hidden(for: email, defaults: defaults).isEmpty)
    }

    func testUncatalogedLatPulldownUsesHighlightedLatArtwork() {
        XCTAssertEqual(ExerciseMuscleHighlight.inferredPrimaryMuscle(for: "Iso-Lateral Front Lat Pulldown"), "lats")
        XCTAssertEqual(ExerciseMuscleHighlight.assetName(for: "Iso-Lateral Front Lat Pulldown", in: []), "Muscle-lats")
        XCTAssertEqual(ExerciseMuscleHighlight.assetName(for: "Iso-Lateral Front Lat Pulldown", primaryMuscle: ""), "Muscle-lats")
    }

    func testCopyRecommendationsKeepEachGymsMostRecentWeightsSeparate() {
        let downtownOld = WorkoutHistorySession(entryDate: "2026-09-20", workoutTitle: "Custom workout",
            records: [record(press, weight: 70, reps: 10, date: "2026-09-20", gym: "Downtown Gym")])
        let downtownNew = WorkoutHistorySession(entryDate: "2026-09-24", workoutTitle: "Custom workout",
            records: [record(press, weight: 80, reps: 8, gym: " downtown  gym ")])
        let uptown = WorkoutHistorySession(entryDate: "2026-09-25", workoutTitle: "Custom workout",
            records: [record(press, weight: 120, reps: 8, date: "2026-09-25", gym: "Uptown Gym")])
        let legacy = WorkoutHistorySession(entryDate: "2026-09-26", workoutTitle: "Custom workout",
            records: [record(press, weight: 150, reps: 8, date: "2026-09-26")])
        let today = WorkoutHistorySession(entryDate: "2026-09-27", workoutTitle: "Custom workout",
            records: [record(press, weight: 200, reps: 8, date: "2026-09-27", gym: "Downtown Gym")])

        let sources = WorkoutCopyHistory.recentExercises(for: press,
            before: "2026-09-27", sessions: [downtownOld, downtownNew, uptown, legacy, today],
            currentGym: "Downtown Gym")

        XCTAssertEqual(sources.map { $0.records.first?.weightUsed }, [80])
        XCTAssertEqual(sources.map(\.gymName), ["downtown gym"])
        XCTAssertEqual(sources.first?.records.count, 1)
        XCTAssertTrue(WorkoutCopyHistory.recentExercises(for: press, before: "2026-09-27",
            sessions: [downtownOld, downtownNew, uptown, legacy, today], currentGym: "Home").isEmpty)
        XCTAssertEqual(WorkoutCopyHistory.recentExercises(for: press, before: "2026-09-27",
            sessions: [downtownOld, downtownNew, uptown, legacy, today], currentGym: nil)
            .map { $0.records.first?.weightUsed }, [150, 120, 80])
    }

    func testCopyRecommendationsDoNotMixGymWeightsWithinOneSession() {
        let session = WorkoutHistorySession(entryDate: "2026-09-24", workoutTitle: "Custom workout",
            records: [
                record(press, weight: 80, reps: 8, set: 1, gym: "Downtown Gym"),
                record(press, weight: 120, reps: 8, set: 2, gym: "Uptown Gym")
            ])
        let sources = WorkoutCopyHistory.recentExercises(for: press,
            before: "2026-09-25", sessions: [session], currentGym: nil)

        XCTAssertEqual(sources.map { $0.records.first?.weightUsed }, [80, 120])
        XCTAssertEqual(sources.map { $0.records.count }, [1, 1])
        XCTAssertEqual(sources.map(\.gymName), ["Downtown Gym", "Uptown Gym"])

        let previous = WorkoutCopyHistory.previousExercise(for: press, workoutTitle: session.workoutTitle,
            before: "2026-09-25", sessions: [session], gymName: " uptown gym ")
        XCTAssertEqual(previous?.records.map(\.weightUsed), [120])
        XCTAssertNil(WorkoutCopyHistory.previousExercise(for: press, workoutTitle: session.workoutTitle,
            before: "2026-09-25", sessions: [session], gymName: "Home"))
    }

    func testCopyRecommendationsInheritUnambiguousSessionGym() {
        let session = WorkoutHistorySession(entryDate: "2026-09-24", workoutTitle: "Custom workout",
            records: [
                record(press, weight: 80, reps: 8),
                record(row, weight: 45, reps: 10, gym: "Downtown Gym")
            ])
        let sources = WorkoutCopyHistory.recentExercises(for: press,
            before: "2026-09-25", sessions: [session], currentGym: "Downtown Gym")

        XCTAssertEqual(sources.map(\.gymName), ["Downtown Gym"])
        XCTAssertEqual(sources.first?.records.first?.weightUsed, 80)
    }

    func testCopyRecommendationsDoNotTreatReusedCustomSlotAsExerciseHistory() {
        let archer = Exercise(code: "A1", name: "Archer Push-Up", prescription: "3 × 10")
        let otherExercise = WorkoutHistorySession(entryDate: "2026-10-09", workoutTitle: "Custom workout",
            records: [record(press, weight: 205, reps: 15, date: "2026-10-09", gym: "Fitness SF Castro")])

        XCTAssertTrue(WorkoutCopyHistory.recentExercises(for: archer,
            before: "2026-10-10", sessions: [otherExercise], currentGym: nil).isEmpty)
        XCTAssertNil(WorkoutCopyHistory.previousExercise(for: archer, workoutTitle: "Custom workout",
            before: "2026-10-10", sessions: [otherExercise]))

        let actualArcher = Exercise(code: "B2", name: "Archer Push-Up", prescription: "3 × 10")
        let actualHistory = WorkoutHistorySession(entryDate: "2026-10-07", workoutTitle: "Custom workout",
            records: [record(actualArcher, weight: 0, reps: 8, date: "2026-10-07", gym: "Alex Fitness")])
        let sources = WorkoutCopyHistory.recentExercises(for: archer,
            before: "2026-10-10", sessions: [otherExercise, actualHistory], currentGym: nil)
        XCTAssertEqual(sources.map { $0.records.first?.exerciseName }, ["Archer Push-Up"])
        XCTAssertEqual(sources.first?.records.first?.weightUsed, 0)
    }

    func testCopyPRFillsEmptyFieldsWithoutOverwritingOtherMetricsOrCompletedRows() {
        var first = draft(press, set: 1, weight: "35")
        first.notes = "Keep my note"
        first.effort = "2"
        first.effortScale = .rir
        var second = draft(row, set: 1)
        second.isCompleted = true
        let copy = WorkoutParityModel.copyPersonalRecords(group: pairedGroup(), round: 1,
            drafts: [first, second], history: [record(press, weight: 80, reps: 5), record(row, weight: 50, reps: 10)])
        XCTAssertEqual(copy.drafts[0].weight, "35")
        XCTAssertEqual(copy.drafts[0].reps, "5")
        XCTAssertEqual(copy.drafts[0].notes, first.notes)
        XCTAssertEqual(copy.drafts[0].effort, first.effort)
        XCTAssertEqual(copy.drafts[1], second)
        XCTAssertEqual(copy.changes.map(\.field), [.reps])
        XCTAssertEqual(copy.copiedDraftIDs, [first.id])
    }

    func testUndoPreservesLaterEditsAndCompletedSets() {
        let original = [draft(press, set: 1), draft(row, set: 1)]
        let copy = WorkoutParityModel.copyPersonalRecords(group: pairedGroup(), round: 1,
            drafts: original, history: [record(press, weight: 80, reps: 5), record(row, weight: 50, reps: 10)])
        var edited = copy.drafts
        edited[0].weight = "85"
        edited[1].isCompleted = true
        let undone = WorkoutParityModel.undoCopy(copy, in: edited)
        XCTAssertEqual(undone[0].weight, "85")
        XCTAssertEqual(undone[0].reps, "")
        XCTAssertEqual(undone[1], edited[1])
    }

    func testCopyPreviousRoundMatchesExerciseAndFillsEachFieldIndependently() {
        let drafts = [draft(press, set: 1, weight: "0", reps: "8"),
                      draft(row, set: 1, weight: "50", reps: "10"),
                      draft(press, set: 2, reps: "12"), draft(row, set: 2, weight: "55")]
        let copy = WorkoutParityModel.copyPreviousRound(group: pairedGroup(), round: 2, drafts: drafts)
        XCTAssertEqual(copy.drafts[2].weight, "0")
        XCTAssertEqual(copy.drafts[2].reps, "12")
        XCTAssertEqual(copy.drafts[3].weight, "55")
        XCTAssertEqual(copy.drafts[3].reps, "10")
        XCTAssertEqual(WorkoutParityModel.undoCopy(copy, in: copy.drafts), drafts)
        XCTAssertTrue(WorkoutParityModel.copyPreviousRound(group: pairedGroup(), round: 1, drafts: drafts).changes.isEmpty)
    }

    func testNextRoundCopiesLoggedValuesWithoutReplacingClientEdits() {
        var logged = draft(press, set: 1, weight: "70", reps: "8")
        logged.isCompleted = true
        let planned = draft(press, set: 2, weight: "75")
        let group = WorkoutParityModel.groups(exercises: [press], assignments: [:])[0]
        let copied = WorkoutParityModel.copyPreviousRound(group: group, round: 2,
            drafts: [logged, planned])
        XCTAssertEqual(copied.drafts[1].weight, "75")
        XCTAssertEqual(copied.drafts[1].reps, "8")
        XCTAssertEqual(copied.changes.map(\.field), [.reps])
    }

    func testLoggingSetPrefillsOnlyNextUnloggedSetOfSameExercise() {
        var logged = draft(press, set: 1, weight: "70", reps: "8")
        logged.isCompleted = true
        let editedNext = draft(press, set: 2, reps: "10")
        let otherExercise = draft(row, set: 2)
        let laterSet = draft(press, set: 3)
        let copied = WorkoutParityModel.copyNextSet(after: logged.id,
            drafts: [logged, editedNext, otherExercise, laterSet])

        XCTAssertEqual(copied.drafts[1].weight, "70")
        XCTAssertEqual(copied.drafts[1].reps, "10")
        XCTAssertEqual(copied.drafts[2], otherExercise)
        XCTAssertEqual(copied.drafts[3], laterSet)
        XCTAssertEqual(copied.changes.map(\.field), [.weight])
    }

    func testLoggingWarmupPrefillsNextWarmupWithoutChangingWorkingSet() {
        var logged = draft(press, set: 1001, weight: "20", reps: "10")
        logged.isCompleted = true
        let nextWarmup = draft(press, set: 1002)
        let working = draft(press, set: 1)
        let copied = WorkoutParityModel.copyNextSet(after: logged.id,
            drafts: [logged, nextWarmup, working])

        XCTAssertEqual(copied.drafts[1].weight, "20")
        XCTAssertEqual(copied.drafts[1].reps, "10")
        XCTAssertEqual(copied.drafts[2], working)
    }

    func testHighRIROffersOptionalNextSetIncreaseWithoutChangingCopiedWeight() {
        var logged = draft(press, set: 1, weight: "70", reps: "9")
        logged.isCompleted = true
        logged.effortScale = .rir
        logged.effort = "4"
        let group = WorkoutParityModel.groups(exercises: [press], assignments: [:])[0]
        let copied = WorkoutParityModel.copyPreviousRound(group: group, round: 2,
            drafts: [logged, draft(press, set: 2)])
        let advice = WorkoutParityModel.nextSetWeightAdvice(
            previous: copied.drafts[0], next: copied.drafts[1],
            config: WorkoutProgression.defaultConfig(for: press, plannedSets: 3)
        )
        XCTAssertEqual(copied.drafts[1].weight, "70")
        XCTAssertEqual(advice?.suggestedWeight, 72.5)
        XCTAssertEqual(advice?.message, "Try 72.5 lb next set")
    }

    func testLowerRIRDoesNotSuggestMoreWeight() {
        let config = WorkoutProgression.defaultConfig(for: press, plannedSets: 3)
        var logged = draft(press, set: 1, weight: "70", reps: "9")
        logged.isCompleted = true
        logged.effortScale = .rir
        for (rir, expected) in [("0", "No increase"), ("1", "No increase"),
                                ("2", "Keep the load"), ("3", "Keep the load")] {
            logged.effort = rir
            let advice = WorkoutParityModel.nextSetWeightAdvice(
                previous: logged, next: draft(press, set: 2), config: config)
            XCTAssertNil(advice?.suggestedWeight)
            XCTAssertTrue(advice?.message.contains(expected) == true, "RIR \(rir)")
        }
    }

    func testNextSetWeightAdviceRespectsTargetsAndClientEntries() {
        let config = WorkoutProgression.defaultConfig(for: press, plannedSets: 3)
        var logged = draft(press, set: 1, weight: "70", reps: "7")
        logged.isCompleted = true
        logged.effortScale = .rir
        logged.effort = "5"
        XCTAssertNil(WorkoutParityModel.nextSetWeightAdvice(
            previous: logged, next: draft(press, set: 2), config: config)?.suggestedWeight)
        logged.reps = "10"
        let manuallyRaised = draft(press, set: 2, weight: "75")
        XCTAssertNil(WorkoutParityModel.nextSetWeightAdvice(
            previous: logged, next: manuallyRaised, config: config))
        let manuallyLowered = draft(press, set: 2, weight: "65")
        XCTAssertEqual(WorkoutParityModel.nextSetWeightAdvice(
            previous: logged, next: manuallyLowered, config: config)?.suggestedWeight, 72.5)
        XCTAssertEqual(manuallyLowered.weight, "65")
        XCTAssertNil(WorkoutParityModel.nextSetWeightAdvice(
            previous: logged, next: draft(press, set: 2, weight: "70"), config: nil)?.suggestedWeight)
    }

    func testNextSetWeightAdviceSkipsWarmUpsUnloggedAndTimedSets() {
        let config = WorkoutProgression.defaultConfig(for: press, plannedSets: 3)
        var logged = draft(press, set: 1, weight: "70", reps: "10")
        logged.effortScale = .rir
        logged.effort = "5"
        let next = draft(press, set: 2)
        XCTAssertNil(WorkoutParityModel.nextSetWeightAdvice(previous: logged, next: next, config: config))
        logged.isCompleted = true
        logged.setType = .warmUp
        XCTAssertNil(WorkoutParityModel.nextSetWeightAdvice(previous: logged, next: next, config: config))
        logged.setType = .working
        var timed = next
        timed.setType = .timed
        XCTAssertNil(WorkoutParityModel.nextSetWeightAdvice(previous: logged, next: timed, config: config))
    }

    func testRecentHistoryIncludesSameDayWorkoutAndExcludesActiveSession() {
        let activeID = UUID()
        let active = WorkoutHistoryRecord(sessionID: activeID, entryDate: "2026-10-06", workoutTitle: "Today",
            exerciseCode: press.code, exerciseName: press.name, setNumber: 1,
            weightUsed: 90, reps: 8, notes: nil)
        let prior = record(press, weight: 80, reps: 10, date: "2026-10-06")
        let warmup = record(press, weight: 100, reps: 10, type: .warmUp, date: "2026-10-06")
        let history = [
            WorkoutHistorySession(entryDate: "2026-10-06", workoutTitle: "Today", records: [active]),
            WorkoutHistorySession(entryDate: "2026-10-06", workoutTitle: "Prior", records: [prior, warmup])
        ]
        let recent = WorkoutParityModel.recentHistory(for: press, sessions: history,
            through: "2026-10-06", excluding: activeID)
        XCTAssertEqual(recent, [prior])
        let reference = WorkoutEntryReferenceData.make(exercises: [press], suggestedExercises: [],
            approvedExercises: [], historyNames: [], history: history,
            before: "2026-10-06", excluding: activeID)
        XCTAssertEqual(reference.previousRecord(for: press, setNumber: 1), prior)
    }

    func testChoosingHistoryReplacesAutoCopiedValuesAndUndoRestoresThem() {
        let target = draft(press, set: 2, weight: "70", reps: "8")
        let selected = record(press, weight: 80, reps: 6)
        let result = WorkoutParityModel.copyHistoryRecord(selected, to: target.id, drafts: [target])
        XCTAssertEqual(result.drafts[0].weight, "80")
        XCTAssertEqual(result.drafts[0].reps, "6")
        XCTAssertEqual(WorkoutParityModel.undoCopy(result, in: result.drafts), [target])
    }

    func testTimedPersonalRecordCopiesOnlyDurationFromTimedHistory() {
        let group = WorkoutParityModel.groups(exercises: [press], assignments: [:])[0]
        let target = WorkoutSetDraft(exercise: press, setNumber: 1, weight: "10", setType: .timed)
        let copy = WorkoutParityModel.copyPersonalRecords(group: group, round: 1, drafts: [target], history: [
            record(press, weight: 80, reps: 5),
            record(press, weight: 0, reps: nil, type: .timed, duration: 45),
            record(press, weight: 0, reps: nil, type: .timed, duration: 30)
        ])
        XCTAssertEqual(copy.drafts[0].duration, "45")
        XCTAssertEqual(copy.drafts[0].weight, "10")
        XCTAssertEqual(copy.drafts[0].reps, "")
        XCTAssertEqual(copy.changes.map(\.field), [.duration])
    }

    func testWorkingRoundLogsValidWarmupsAndIgnoresPartialOrNotesOnlyWarmups() {
        let working = draft(press, set: 1, weight: "35", reps: "8")
        var alreadyLogged = draft(row, set: 1, weight: "40", reps: "10")
        alreadyLogged.isCompleted = true
        let validWarmup = draft(press, set: 1001, weight: "15", reps: "10")
        let partialWarmup = draft(row, set: 1001, weight: "20")
        var notesOnlyWarmup = draft(press, set: 1002)
        notesOnlyWarmup.notes = "May do an extra warm-up"
        var loggedWarmup = draft(row, set: 1002, weight: "10", reps: "8")
        loggedWarmup.isCompleted = true

        let selected = WorkoutParityModel.rowsToLog(group: pairedGroup(), round: 1,
            drafts: [working, alreadyLogged, validWarmup, partialWarmup, notesOnlyWarmup, loggedWarmup])

        XCTAssertEqual(selected.map(\.id), [working.id, validWarmup.id])
        XCTAssertFalse(partialWarmup.isCompleted)
        XCTAssertFalse(notesOnlyWarmup.isCompleted)
    }

    func testExplicitWarmupReturnsEnteredInvalidRowsForValidation() {
        let invalid = draft(press, set: 1001, weight: "20")
        var notesOnly = draft(row, set: 1001)
        notesOnly.notes = "Optional"
        let blank = draft(press, set: 1002)

        let selected = WorkoutParityModel.rowsToLog(group: pairedGroup(), round: 0,
            drafts: [invalid, notesOnly, blank])

        XCTAssertEqual(selected.map(\.id), [invalid.id])
        XCTAssertNotNil(WorkoutParityModel.validationMessage(for: selected[0]))
        XCTAssertTrue(WorkoutParityModel.rowsToLog(group: pairedGroup(), round: -1, drafts: [invalid]).isEmpty)
    }

    func testCoachFinishStillRejectsEmptyAndWarmUpOnlyWorkouts() {
        XCTAssertNotNil(WorkoutParityModel.finishValidationMessage(drafts: []))
        let blankExercise = Exercise(code: "CW1", name: "  ")
        let blankSlot = draft(blankExercise, set: 1)
        var warmup = draft(press, set: 1001, weight: "20", reps: "10")
        warmup.isCompleted = true
        XCTAssertNotNil(WorkoutParityModel.finishValidationMessage(drafts: [blankSlot, warmup]))
    }

    func testClientFinishAcceptsWarmUpOrCardioWithUnusedExerciseCards() throws {
        let blank = draft(press, set: 1)
        let warmUp = WorkoutWarmUpExercise(name: "Open Book", sets: 2)
        let selectedOnly = WorkoutWarmUpExercise(name: "Stationary Bike")
        let entry = try XCTUnwrap(WorkoutInlineCardioEntry(activity: "Walk", minutes: "12", seconds: "0"))
        var cardio = try XCTUnwrap(entry.draft(distance: "", calories: ""))
        XCTAssertNotNil(WorkoutParityModel.finishValidationMessage(drafts: [blank, cardio],
            warmUpExercises: [warmUp], allowsWarmUpOnly: true), "Don't silently discard unlogged cardio.")
        cardio.isCompleted = true

        XCTAssertNil(WorkoutParityModel.finishValidationMessage(drafts: [],
            warmUpExercises: [warmUp], allowsWarmUpOnly: true))
        XCTAssertNil(WorkoutParityModel.finishValidationMessage(drafts: [blank, cardio], allowsWarmUpOnly: true))
        XCTAssertNil(WorkoutParityModel.finishValidationMessage(drafts: [blank, cardio],
            warmUpExercises: [warmUp], allowsWarmUpOnly: true))
        XCTAssertNotNil(WorkoutParityModel.finishValidationMessage(drafts: [blank],
            warmUpExercises: [selectedOnly], allowsWarmUpOnly: true))

        var exerciseWarmUp = draft(press, set: WorkoutSetNumber.warmUp(1), weight: "0", reps: "8")
        exerciseWarmUp.isCompleted = true
        XCTAssertNil(WorkoutParityModel.finishValidationMessage(drafts: [blank, exerciseWarmUp], allowsWarmUpOnly: true))
        let partialStrength = draft(press, set: 1, weight: "20")
        XCTAssertNotNil(WorkoutParityModel.finishValidationMessage(drafts: [partialStrength, cardio],
            warmUpExercises: [warmUp], allowsWarmUpOnly: true), "Don't silently discard a started strength set.")
    }

    func testCustomGroupedRoundsCanLogAndFinishWithUnusedExerciseCards() {
        let blank = Exercise(code: "CW3", name: " \n ")
        let layouts: [(CustomWorkoutFormat, [Exercise])] = [
            (.superset, [press, row]),
            (.superset, [press, blank]),
            (.circuit, [press, row, blank])
        ]
        for (format, exercises) in layouts {
            let group = WorkoutParityGroup(id: "custom:\(format.rawValue)", number: 1,
                format: format, exercises: exercises, title: "Custom group")
            var drafts = [draft(press, set: 1, weight: "35", reps: "8"),
                          draft(press, set: 2, weight: "35", reps: "8")]
            drafts += exercises.dropFirst().flatMap { exercise in
                [draft(exercise, set: 1), draft(exercise, set: 2)]
            }

            for round in 1...2 {
                let selected = WorkoutParityModel.rowsToLog(
                    group: group, round: round, drafts: drafts, ignoresUnusedExercises: true)
                XCTAssertEqual(selected.map(\.exerciseCode), [press.code])
                XCTAssertEqual(selected.map(\.setNumber), [round])
                XCTAssertTrue(selected.allSatisfy { WorkoutParityModel.validationMessage(for: $0) == nil })
                let loggedIDs = Set(selected.map(\.id))
                for index in drafts.indices where loggedIDs.contains(drafts[index].id) {
                    drafts[index].isCompleted = true
                }
            }

            XCTAssertNil(WorkoutParityModel.finishValidationMessage(drafts: drafts))
            XCTAssertTrue(drafts.filter { $0.exerciseCode != press.code }.allSatisfy { !$0.isCompleted && !$0.containsEntry })
        }
    }

    func testSkippingUnusedCustomCardsRetainsBlankSetsOnAStartedExercise() {
        var completed = draft(press, set: 1, weight: "35", reps: "8")
        completed.isCompleted = true
        let pending = draft(press, set: 2)
        let unused = draft(row, set: 2)
        let drafts = [completed, pending, unused]

        let selected = WorkoutParityModel.rowsToLog(
            group: pairedGroup(), round: 2, drafts: drafts, ignoresUnusedExercises: true)

        XCTAssertEqual(selected.map(\.id), [pending.id])
        XCTAssertNotNil(WorkoutParityModel.validationMessage(for: pending))
        XCTAssertNotNil(WorkoutParityModel.finishValidationMessage(drafts: drafts))
    }

    func testSkippingUnusedCustomCardsKeepsPartiallyEnteredUnnamedExercisesForValidation() {
        let unnamed = Exercise(code: "CW3", name: " \n ")
        let group = WorkoutParityGroup(id: "custom:pair", number: 1,
            format: .superset, exercises: [press, unnamed], title: "Custom pair")
        let working = draft(press, set: 1, weight: "35", reps: "8")
        var notesOnly = draft(unnamed, set: 1)
        notesOnly.notes = "Keep this exercise entry"

        for entered in [draft(unnamed, set: 1, weight: "20"), notesOnly] {
            let drafts = [working, entered]
            let selected = WorkoutParityModel.rowsToLog(
                group: group, round: 1, drafts: drafts, ignoresUnusedExercises: true)
            XCTAssertEqual(selected.map(\.id), [working.id, entered.id])
            XCTAssertEqual(WorkoutParityModel.finishValidationMessage(drafts: drafts),
                "Name each exercise before finishing.")
        }
        var completedUnnamed = draft(unnamed, set: 1, weight: "20", reps: "8")
        completedUnnamed.isCompleted = true
        XCTAssertEqual(WorkoutParityModel.finishWorkingDrafts([completedUnnamed]).map(\.id), [completedUnnamed.id])
        XCTAssertEqual(WorkoutParityModel.finishValidationMessage(drafts: [completedUnnamed]),
            "Name each exercise before finishing.")
    }

    func testAssignedRoundLoggingStillRequiresUntouchedCompanionCardsByDefault() {
        let working = draft(press, set: 1, weight: "35", reps: "8")
        let companion = draft(row, set: 1)

        let selected = WorkoutParityModel.rowsToLog(
            group: pairedGroup(), round: 1, drafts: [working, companion])

        XCTAssertEqual(selected.map(\.id), [working.id, companion.id])
        XCTAssertNotNil(WorkoutParityModel.validationMessage(for: companion))
    }

    func testSkippingUnusedCustomWorkingCardsDoesNotChangeOptionalWarmupLogging() {
        let working = draft(press, set: 1, weight: "35", reps: "8")
        let validWarmup = draft(press, set: 1001, weight: "15", reps: "10")
        let partialWarmup = draft(row, set: 1001, weight: "20")
        let drafts = [working, validWarmup, partialWarmup]

        XCTAssertEqual(WorkoutParityModel.rowsToLog(group: pairedGroup(), round: 0, drafts: drafts, ignoresUnusedExercises: true),
            WorkoutParityModel.rowsToLog(group: pairedGroup(), round: 0, drafts: drafts))
        XCTAssertEqual(WorkoutParityModel.rowsToLog(group: pairedGroup(), round: 1, drafts: drafts, ignoresUnusedExercises: true).map(\.id),
            [working.id, validWarmup.id])
    }

    func testFinishIgnoresUnusedNamedCardsButKeepsBlankSetsOnStartedExercises() {
        var completed = draft(press, set: 1, weight: "35", reps: "8")
        completed.isCompleted = true
        let unused = [draft(row, set: 1), draft(row, set: 2), draft(squat, set: 1)]
        XCTAssertNil(WorkoutParityModel.finishValidationMessage(drafts: [completed] + unused))
        XCTAssertNotNil(WorkoutParityModel.finishValidationMessage(drafts: unused))
        let pendingSet = draft(press, set: 2)
        XCTAssertNotNil(WorkoutParityModel.finishValidationMessage(drafts: [completed, pendingSet] + unused))
    }

    func testFinishRejectsPartiallyLoggedWorkout() {
        var completed = draft(press, set: 1, weight: "35", reps: "8")
        completed.isCompleted = true
        let pending = draft(press, set: 2, weight: "35", reps: "8")
        XCTAssertNotNil(WorkoutParityModel.finishValidationMessage(drafts: [completed, pending]))
    }

    func testFinishRejectsInvalidWorkingRowsEvenWhenMarkedComplete() {
        var invalid = draft(press, set: 1, weight: "35")
        XCTAssertNotNil(WorkoutParityModel.finishValidationMessage(drafts: [invalid]))
        invalid.isCompleted = true
        XCTAssertNotNil(WorkoutParityModel.finishValidationMessage(drafts: [invalid]))
        invalid.reps = "8"
        invalid.effortScale = .rir
        invalid.effort = "6"
        XCTAssertNotNil(WorkoutParityModel.finishValidationMessage(drafts: [invalid]))
    }

    func testFinishRejectsMissingExerciseNameEvenWhenMetricsAreCompleted() {
        let unnamed = Exercise(code: "CW1", name: " \n ")
        var completed = draft(unnamed, set: 1, weight: "35", reps: "8")
        completed.isCompleted = true
        XCTAssertEqual(WorkoutParityModel.finishValidationMessage(drafts: [completed]),
            "Name each exercise before finishing.")
    }

    func testFinishAllowsValidCompletedSetsAndIgnoresOptionalWarmupsAndBlankSlots() {
        var bodyweight = draft(press, set: 1, weight: "0", reps: "8")
        bodyweight.isCompleted = true
        var timed = WorkoutSetDraft(exercise: row, setNumber: 1, duration: "45", setType: .timed)
        timed.isCompleted = true
        let partialWarmup = draft(press, set: 1001, weight: "10")
        let blankSlot = draft(Exercise(code: "CW3", name: ""), set: 1)

        XCTAssertNil(WorkoutParityModel.finishValidationMessage(
            drafts: [bodyweight, timed, partialWarmup, blankSlot]))
    }

    func testReferenceSuggestionsPreserveCanonicalPrecedenceAndOriginalOrdering() {
        let approved = [
            approvedExercise("Coach Press", aliases: ["DB bench press", "shared alias"]),
            approvedExercise("Dumbbell Bench Press", aliases: ["shared alias"]),
            approvedExercise("Élevated Reach", aliases: ["reach & rotate"])
        ]
        let exercises = [Exercise(code: "CW1", name: "db bench press"), Exercise(code: "CW2", name: " ")]
        let suggested = [Exercise(code: "S1", name: "shared alias"), Exercise(code: "S2", name: "custom TRX move")]
        let historyNames = ["reach and rotate", "élevated reach", "  custom TRX move  "]
        let snapshot = WorkoutEntryReferenceData.make(exercises: exercises, suggestedExercises: suggested,
            approvedExercises: approved, historyNames: historyNames, history: [])
        let originalRawNames = [ExerciseSuggestionLibrary.merged([approved.map(\.name)]), ExerciseLibrary.names,
            suggested.map(\.name), exercises.map(\.name), historyNames].flatMap { $0 }.map {
                ExerciseNameIdentity.canonicalName(for: $0, approvedExercises: approved)
            }

        let originalNames = ExerciseSuggestionLibrary.merged([originalRawNames])
        XCTAssertEqual(snapshot.suggestionNames.filter { $0 != "Assisted Pull-Up" }, originalNames)
        XCTAssertEqual(snapshot.suggestionNames, ExerciseSuggestionLibrary.merged([originalNames, ["Assisted Pull-Up"]]))
        XCTAssertEqual(snapshot.suggestionNames.filter { $0 == "Assisted Dip" }.count, 1)
        XCTAssertEqual(snapshot.suggestionNames.filter { $0 == "Assisted Pull-Up" }.count, 1)
        XCTAssertTrue(snapshot.suggestionNames.contains("Coach Press"))
        XCTAssertFalse(snapshot.suggestionNames.contains("Dumbbell Bench Press"))
        XCTAssertFalse(snapshot.suggestionNames.contains("Shared Alias"))
        XCTAssertTrue(snapshot.suggestionNames.contains("Custom TRX Move"))
        XCTAssertTrue(snapshot.suggestionNames.contains("Exercise"))
    }

    func testReferenceSnapshotRefreshAfterRenameKeepsRecordsBoundToExerciseName() {
        let original = Exercise(code: "CW1", name: "Custom Reach")
        let renamed = Exercise(code: "CW1", name: "Custom Pull")
        let reachRecord = record(original, weight: 20, reps: 10)
        let pullRecord = record(renamed, weight: 50, reps: 8)
        let history = [WorkoutHistorySession(entryDate: "2026-09-24", workoutTitle: "Previous workout",
            records: [reachRecord, pullRecord])]
        let before = WorkoutEntryReferenceData.make(exercises: [original], suggestedExercises: [],
            approvedExercises: [], historyNames: [], history: history)
        let after = WorkoutEntryReferenceData.make(exercises: [renamed], suggestedExercises: [],
            approvedExercises: [], historyNames: [], history: history)

        XCTAssertEqual(before.personalRecord(for: original, setType: .working), reachRecord)
        XCTAssertNil(before.personalRecord(for: renamed, setType: .working))
        XCTAssertEqual(after.personalRecord(for: renamed, setType: .working), pullRecord)
        XCTAssertTrue(after.suggestionNames.contains("Custom Pull"))
        XCTAssertFalse(after.suggestionNames.contains("Custom Reach"))
        XCTAssertTrue(before.suggestionNames.contains("Custom Reach"))
    }

    func testReferenceSuggestionsRefreshWhenCatalogAliasesOrSuggestionSourcesLoad() {
        let exercise = Exercise(code: "CW1", name: "Anchor Reach")
        let before = WorkoutEntryReferenceData.make(exercises: [exercise], suggestedExercises: [],
            approvedExercises: [approvedExercise("Coach Stretch")], historyNames: [], history: [])
        let after = WorkoutEntryReferenceData.make(exercises: [exercise],
            suggestedExercises: [Exercise(code: "S1", name: "Suggested Balance")],
            approvedExercises: [approvedExercise("Coach Stretch", aliases: ["Anchor Reach"])],
            historyNames: ["Historical Rotation"], history: [])

        XCTAssertTrue(before.suggestionNames.contains("Anchor Reach"))
        XCTAssertFalse(after.suggestionNames.contains("Anchor Reach"))
        XCTAssertTrue(after.suggestionNames.contains("Coach Stretch"))
        XCTAssertTrue(after.suggestionNames.contains("Suggested Balance"))
        XCTAssertTrue(after.suggestionNames.contains("Historical Rotation"))
    }

    func testReferencePersonalRecordsRefreshWhenHistoryArrivesWithoutMutatingOldSnapshot() {
        let before = WorkoutEntryReferenceData.make(exercises: [press], suggestedExercises: [],
            approvedExercises: [], historyNames: [], history: [])
        let result = record(press, weight: 80, reps: 5)
        let after = WorkoutEntryReferenceData.make(exercises: [press], suggestedExercises: [],
            approvedExercises: [], historyNames: [], history: [
                WorkoutHistorySession(entryDate: result.entryDate, workoutTitle: result.workoutTitle, records: [result])
            ])

        XCTAssertNil(WorkoutEntryReferenceData.empty.personalRecord(for: press, setType: .working))
        XCTAssertTrue(WorkoutEntryReferenceData.empty.suggestionNames.isEmpty)
        XCTAssertNil(before.personalRecord(for: press, setType: .working))
        XCTAssertEqual(after.personalRecord(for: press, setType: .working), result)
    }

    func testReferencePersonalRecordsSupportTypeChangesAndPreserveOriginalTieBreaks() {
        let earliest = record(press, weight: 80, reps: 5, date: "2026-08-01", set: 1)
        let timed = record(press, weight: 0, reps: nil, type: .timed, duration: 60)
        let records = [
            record(press, weight: 80, reps: 5, date: "2026-09-01"),
            record(press, weight: 80, reps: 5, date: "2026-08-01", set: 2),
            earliest, timed,
            record(press, weight: 100, reps: 5, type: .warmUp),
            record(press, weight: 0, reps: nil, type: .timed, duration: 45),
            record(row, weight: 200, reps: 5)
        ]
        let snapshot = WorkoutEntryReferenceData.make(exercises: [press], suggestedExercises: [],
            approvedExercises: [], historyNames: [], history: [
                WorkoutHistorySession(entryDate: "2026-09-24", workoutTitle: "History", records: records)
            ])

        for setType in WorkoutSetType.allCases {
            XCTAssertEqual(snapshot.personalRecord(for: press, setType: setType),
                WorkoutParityModel.personalRecord(for: press, history: records, setType: setType))
        }
        XCTAssertEqual(snapshot.personalRecord(for: press, setType: .working), earliest)
        XCTAssertEqual(snapshot.personalRecord(for: press, setType: .timed), timed)
    }

    func testSuggestionMusclesUseCatalogLabelsAndAliasesWithoutDuplicates() {
        let approved = approvedExercise("Cable Chest Fly", aliases: ["Standing Cable Chest Fly"],
            primaryMuscle: "chest", secondaryMuscles: ["front_delts", "Chest"])
        let snapshot = WorkoutEntryReferenceData.make(exercises: [], suggestedExercises: [],
            approvedExercises: [approved], historyNames: [], history: [])
        XCTAssertEqual(snapshot.suggestionMuscleLabels["cable chest fly"], "Chest · Front Delts")
        XCTAssertEqual(snapshot.suggestionMuscleLabels["standing cable chest fly"], "Chest · Front Delts")
        XCTAssertNil(snapshot.suggestionMuscleLabels["unlisted exercise"])
    }

    func testExerciseLibraryBrowseGroupsAndFiltersApprovedMuscles() {
        let catalog = WorkoutExerciseBrowseCatalog(
            names: ["Incline Press", "DB Incline", "Leg Curl"],
            approvedExercises: [
                approvedExercise("Incline Press", aliases: ["DB Incline"],
                    primaryMuscle: "chest", secondaryMuscles: ["triceps", "shoulders"]),
                approvedExercise("Leg Curl", primaryMuscle: "hamstrings")
            ])

        XCTAssertEqual(catalog.muscleGroups, ["Chest", "Hamstrings"])
        XCTAssertEqual(catalog.visible(query: "incline", category: "All", muscle: "Triceps")
            .map(\.name), [])
        XCTAssertEqual(catalog.visible(query: "", category: "All", muscle: "Hamstrings")
            .map(\.name), ["Leg Curl"])
        XCTAssertEqual(catalog.sections(for: catalog.entries).map(\.muscle), ["Chest", "Hamstrings"])
        let shoulderMatches = catalog.visible(query: "", category: "All", muscle: "Shoulders")
        XCTAssertTrue(shoulderMatches.isEmpty)
        XCTAssertTrue(catalog.sections(for: shoulderMatches, selectedMuscle: "Shoulders").isEmpty)
    }

    func testExerciseLibraryIconsUsePrimaryMuscleAndRetainCategoryFallback() {
        let catalog = WorkoutExerciseBrowseCatalog(
            names: ["Triceps Kickback", "Glute Kickback", "Unknown Stretch"],
            approvedExercises: [
                approvedExercise("Triceps Kickback", primaryMuscle: "triceps", secondaryMuscles: ["core"]),
                approvedExercise("Glute Kickback", primaryMuscle: "glutes")
            ])

        XCTAssertEqual(catalog.entries[0].muscleTarget, .triceps)
        XCTAssertEqual(catalog.entries[1].muscleTarget, .glutes)
        XCTAssertNil(WorkoutMuscleTarget(muscle: "Other"))
        XCTAssertEqual(WorkoutMuscleTarget(muscle: "Front Delts"), .shoulders)
        XCTAssertEqual(WorkoutExerciseBrowseCatalog.fallbackIconSymbol(for: "Stretching"), "figure.flexibility")
    }

    func testExerciseLibrarySearchesAliasesAndFiltersRecentEquipment() {
        let catalog = WorkoutExerciseBrowseCatalog(names: ["Romanian Deadlift", "Cable Curl", "Goblet Squat"],
            approvedExercises: [
                approvedExercise("Romanian Deadlift", aliases: ["RDL"], primaryMuscle: "hamstrings",
                    equipment: "barbell", substitutionGroup: "hip_hinge"),
                approvedExercise("Cable Curl", primaryMuscle: "biceps", equipment: "cable"),
                approvedExercise("Goblet Squat", primaryMuscle: "quads", equipment: "dumbbell")
            ], recentNames: ["RDL", "Cable Curl", "RDL"])
        XCTAssertEqual(catalog.visible(query: "rdl", category: "All", muscle: nil).map(\.name), ["Romanian Deadlift"])
        XCTAssertEqual(catalog.visible(query: "", category: "All", muscle: nil,
            equipment: "barbell", recentOnly: true).map(\.name), ["Romanian Deadlift"])
        XCTAssertEqual(catalog.visible(query: "", category: "All", muscle: nil,
            equipment: "dumbbell", recentOnly: true).count, 0)
        XCTAssertEqual(catalog.entries.first?.recentRank, 0)
        XCTAssertEqual(catalog.entries.first?.substitutionGroup, "hip_hinge")
    }

    func testExerciseLibrarySimplifiesDisplayNamesAcrossEquipmentPositions() {
        let examples = [
            "Machine Chest Press": "Chest Press (Machine)",
            "Hip Thrust Smith Machine": "Hip Thrust (Smith Machine)",
            "Incline Machine Chest Press": "Incline Chest Press (Machine)",
            "Incline Dumbbell Press": "Incline Bench Press (Dumbbell)",
            "Decline Dumbbell Chest Press": "Decline Bench Press (Dumbbell)",
            "Barbell Back Squat": "Squat (Barbell)",
            "Trap-Bar Deadlift": "Deadlift (Trap Bar)",
            "EZ-Bar Skull Crusher": "Skull Crusher (EZ Bar)",
            "Goblet Squat": "Goblet Squat",
            "Bench Press (Dumbbell)": "Bench Press (Dumbbell)"
        ]
        for (name, label) in examples {
            XCTAssertEqual(WorkoutExerciseBrowseCatalog.displayName(for: name), label)
        }
    }

    func testInclineBarbellBenchAliasesUseOnePickerEntryAndKeepEquipmentVariants() throws {
        let old = approvedExercise("Incline bench press", primaryMuscle: "chest", equipment: "bench")
        let barbell = approvedExercise("Incline Barbell Bench Press", primaryMuscle: "chest", equipment: "barbell")
        let dumbbell = approvedExercise("Incline Dumbbell Press", primaryMuscle: "chest", equipment: "dumbbell")
        let machine = approvedExercise("Incline Machine Chest Press", primaryMuscle: "chest", equipment: "machine")
        let smith = approvedExercise("Smith Machine Incline Bench Press", primaryMuscle: "chest", equipment: "smith")
        let ambiguous = approvedExercise("Incline Chest Press", primaryMuscle: "chest", equipment: "bench")
        let alternate = "Incline Bench Press (Barbell)"
        let catalog = WorkoutExerciseBrowseCatalog(
            names: [old.name, alternate, barbell.name, dumbbell.name, machine.name, smith.name, ambiguous.name],
            approvedExercises: [old, barbell, dumbbell, machine, smith, ambiguous],
            recentNames: [old.name, barbell.name, alternate, dumbbell.name]
        )

        XCTAssertEqual(catalog.entries.count, 5)
        let entry = try XCTUnwrap(catalog.exactMatch(for: old.name))
        XCTAssertEqual(entry.canonicalName, barbell.name)
        XCTAssertEqual(entry.displayName, alternate)
        XCTAssertEqual(entry.equipment, "barbell")
        XCTAssertEqual(entry.recentRank, 0)
        XCTAssertEqual(entry.useCount, 3)
        XCTAssertEqual(catalog.exactMatch(for: alternate)?.id, entry.id)
        XCTAssertEqual(catalog.exactMatch(for: "Barbell Incline Bench Press")?.id, entry.id)
        XCTAssertEqual(catalog.visible(query: "BB incline bench", category: "All", muscle: nil).map(\.id), [entry.id])
        XCTAssertEqual(catalog.exactMatch(for: ambiguous.name)?.id, ambiguous.name)
        XCTAssertEqual(catalog.visible(query: "incline bench press", category: "All", muscle: "Chest",
            equipment: "barbell").map(\.id), [entry.id])
        let offline = WorkoutExerciseBrowseCatalog(names: [old.name, alternate], approvedExercises: [old])
        XCTAssertEqual(offline.entries.map(\.displayName), [alternate])
        XCTAssertEqual(offline.entries.first?.equipment, "barbell")
    }

    func testExactDuplicatesAndApprovedAliasesShareOnePickerEntry() {
        let curl = approvedExercise("Dumbbell Curl", aliases: ["Dumbbell Biceps Curl"],
            primaryMuscle: "biceps", equipment: "dumbbell")
        let catalog = WorkoutExerciseBrowseCatalog(
            names: ["DB Curl", "Dumbbell-Curl", "Dumbbell Curl", "Dumbbell Biceps Curl", "Cable Curl", "Cable Curl"],
            approvedExercises: [curl],
            recentNames: ["DB Curl", "Dumbbell Biceps Curl", "Cable Curl"]
        )

        XCTAssertEqual(catalog.entries.map(\.name), ["Dumbbell Curl", "Cable Curl"])
        XCTAssertEqual(catalog.exactMatch(for: "Dumbbell Biceps Curl")?.useCount, 2)
        XCTAssertEqual(catalog.visible(query: "biceps curl", category: "All", muscle: nil).map(\.name), [curl.name])
    }

    func testInclineBarbellBenchKeepsCanonicalMediaAndLegacyRecord() throws {
        var retired = approvedExercise("Incline bench press", primaryMuscle: "chest", equipment: "bench")
        retired.imageURL = "https://example.com/old.webp"
        var barbell = approvedExercise("Incline Barbell Bench Press", primaryMuscle: "chest", equipment: "barbell")
        let origin = AppConfiguration.supabaseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        barbell.imageURL = origin + "/storage/v1/object/public/exercise-images/anatomy/2026-11-23/incline-barbell-bench-press.webp"
        barbell.motionURL = origin + "/storage/v1/object/public/exercise-images/approved/2026-11-21/motion-webp/incline-barbell-bench-press.webp"
        let savedExercise = Exercise(code: "A3", name: retired.name)
        let oldRecord = record(savedExercise, weight: 145, reps: 6)
        let selected = Exercise(code: "A1", name: barbell.name)
        let dumbbellRecord = record(Exercise(code: "A1", name: "Incline Dumbbell Press"), weight: 160, reps: 6)

        XCTAssertEqual(ExerciseMedia.approvedMatch(for: retired.name, in: [retired, barbell])?.id, barbell.id)
        XCTAssertEqual(ExerciseMedia.approvedMatch(for: retired.name, in: [retired])?.id, retired.id)
        let media = ExerciseMedia.preview(for: savedExercise, approvedExercises: [retired, barbell])
        XCTAssertEqual(media.primaryStaticArtwork, .catalogIllustration(try XCTUnwrap(URL(string: barbell.imageURL ?? ""))))
        XCTAssertEqual(media.motionURL?.absoluteString, barbell.motionURL)
        let personalRecord = try XCTUnwrap(WorkoutParityModel.personalRecord(for: selected, history: [oldRecord, dumbbellRecord]))
        XCTAssertEqual(personalRecord, oldRecord)
        XCTAssertEqual(personalRecord.exerciseName, retired.name)
        XCTAssertEqual(personalRecord.exerciseCode, savedExercise.code)
        let session = WorkoutHistorySession(entryDate: oldRecord.entryDate, workoutTitle: oldRecord.workoutTitle,
            records: [oldRecord, dumbbellRecord])
        let previous = PreviousWorkoutResults.sets(for: selected, before: "9999-12-31", in: [session])
        XCTAssertEqual(previous[oldRecord.setNumber], PreviousWorkoutResult(record: oldRecord))
    }

    func testApprovedAliasesShareHistorySuggestionsPersonalRecordsAndCopy() throws {
        let canonical = approvedExercise("Seated Dumbbell Shoulder Press", aliases: ["DB Shoulder Press"],
            equipment: "dumbbell")
        let selected = Exercise(code: "A1", name: canonical.name)
        let legacy = record(Exercise(code: "C2", name: "DB Shoulder Press"), weight: 65, reps: 8, gym: "Downtown")
        let second = record(selected, weight: 60, reps: 10, set: 2, gym: "Downtown")
        let standing = record(Exercise(code: "A1", name: "Standing Dumbbell Shoulder Press"),
            weight: 85, reps: 8, gym: "Downtown")
        let otherGym = record(Exercise(code: "B1", name: "DB Shoulder Press"),
            weight: 80, reps: 8, gym: "Uptown")
        let session = WorkoutHistorySession(entryDate: legacy.entryDate, workoutTitle: legacy.workoutTitle,
            records: [legacy, second, standing, otherGym])
        let reference = WorkoutEntryReferenceData.make(exercises: [selected], suggestedExercises: [],
            approvedExercises: [canonical], historyNames: [], history: [session], gymName: "Downtown",
            before: "2026-09-25")
        let identity = reference.exerciseIdentity
        let grouped = try XCTUnwrap(session.exercises(using: identity).first { $0.name == canonical.name })

        XCTAssertEqual(grouped.records.count, 3)
        XCTAssertTrue(grouped.records.contains(legacy))
        XCTAssertFalse(grouped.records.contains(standing))
        XCTAssertEqual(reference.previousRecord(for: selected, setNumber: 1), legacy)
        XCTAssertEqual(reference.previousRecord(for: selected, setNumber: 2), second)
        XCTAssertEqual(reference.personalRecord(for: selected, setType: .working), legacy)
        XCTAssertEqual(PreviousWorkoutResults.sets(for: selected, before: "2026-09-25", in: [session],
            gymName: "Downtown", exerciseIdentity: identity)[1]?.firstValue, 65)

        let target = draft(selected, set: 1)
        let copied = WorkoutParityModel.copyHistoryRecord(legacy, to: target.id, drafts: [target],
            exerciseIdentity: identity)
        XCTAssertEqual(copied.drafts.first?.weight, "65")
        XCTAssertTrue(WorkoutParityModel.copyHistoryRecord(standing, to: target.id, drafts: [target],
            exerciseIdentity: identity).changes.isEmpty)
    }

    func testBootyBuilderStepUpHistoryMatchesWebWithOrWithoutTheCatalog() throws {
        let canonical = approvedExercise("Machine Step-Up", aliases: ["Booty Builder Step-Up Machine"],
            equipment: "machine")
        let branded = approvedExercise("Step-Up Machine (BootyBuilder)", equipment: "machine")
        let selected = Exercise(code: "A1", name: canonical.name)
        let legacy = record(Exercise(code: "C2", name: branded.name), weight: 110, reps: 6, gym: "Club Studio")
        let dumbbell = record(Exercise(code: "A1", name: "Dumbbell Step-Up"), weight: 55, reps: 10, gym: "Club Studio")
        let session = WorkoutHistorySession(entryDate: legacy.entryDate, workoutTitle: legacy.workoutTitle,
            records: [legacy, dumbbell])

        for catalog in [[], [branded, canonical]] {
            let identity = ExerciseHistoryIdentity(approvedExercises: catalog)
            XCTAssertTrue(identity.matches(canonical.name, branded.name))
            XCTAssertTrue(identity.matches(canonical.name, "Booty Builder Selectorized Step-Up"))
            XCTAssertFalse(identity.matches(canonical.name, dumbbell.exerciseName))
            XCTAssertEqual(identity.canonicalName(for: branded.name), canonical.name)

            let grouped = try XCTUnwrap(session.exercises(using: identity).first { $0.name == canonical.name })
            XCTAssertEqual(grouped.records, [legacy])
            XCTAssertEqual(PreviousWorkoutResults.sets(for: selected, before: "9999-12-31", in: [session],
                gymName: "Club Studio", exerciseIdentity: identity)[1]?.firstValue, 110)
        }

        let catalogEntries = ExerciseNameIdentity.catalogEntriesByName([branded, canonical])
        XCTAssertEqual(catalogEntries[ExerciseNameIdentity.key(for: branded.name)]?.id, canonical.id)
    }

    func testApprovedHistoryAliasesRespectCanonicalNamesAndAmbiguity() {
        let narrow = approvedExercise("Narrow-Grip Seated Cable Row", aliases: ["Seated Neutral Grip Row", "Seated Row"])
        let wide = approvedExercise("Wide-Grip Seated Cable Row", aliases: ["Seated Row", narrow.name])
        let identity = ExerciseHistoryIdentity(approvedExercises: [wide, narrow])

        XCTAssertTrue(identity.matches(narrow.name, "Seated Neutral Grip Row"))
        XCTAssertTrue(identity.searchLabels(for: narrow.name).contains("seated neutral grip row"))
        XCTAssertFalse(identity.matches(narrow.name, wide.name))
        XCTAssertFalse(identity.matches(narrow.name, "Seated Row"))
        XCTAssertFalse(identity.matches(wide.name, "Seated Row"))
        XCTAssertFalse(identity.matches("", ""))
    }

    func testReadableExerciseSearchAndExactSelectionKeepCatalogIdentity() {
        let names = ["Incline Dumbbell Press", "Dumbbell Bench Press", "Bench Press", "Barbell Deadlift"]
        let catalog = WorkoutExerciseBrowseCatalog(names: names, approvedExercises: [
            approvedExercise("Incline Dumbbell Press", aliases: ["Incline DB Press"], primaryMuscle: "chest", equipment: "dumbbell"),
            approvedExercise("Barbell Deadlift", primaryMuscle: "quads", equipment: "barbell")
        ])

        let visible = catalog.visible(query: "Incline Bench Press (Dumbbell)", category: "All", muscle: "Chest", equipment: "dumbbell")
        XCTAssertEqual(visible.map(\.displayName), ["Incline Bench Press (Dumbbell)"])
        XCTAssertEqual(visible.map(\.canonicalName), ["Incline Dumbbell Press"])
        XCTAssertEqual(catalog.exactMatch(for: "incline bench press (dumbbell)")?.canonicalName, "Incline Dumbbell Press")
        XCTAssertEqual(catalog.exactMatch(for: "Incline DB Press")?.canonicalName, "Incline Dumbbell Press")
        XCTAssertNil(catalog.exactMatch(for: "Incline Bench Press"))
        XCTAssertEqual(catalog.visible(query: "Bench Press", category: "All", muscle: nil).map(\.name),
            ["Bench Press", "Dumbbell Bench Press", "Incline Dumbbell Press"])
        XCTAssertTrue(catalog.muscles(for: catalog.entries).contains("Full Body"))
    }

    func testCardioIntervalsAndMetricsSurviveTheSharedWorkoutNotes() {
        XCTAssertEqual(CardioLogCodec.intervalTotalSeconds(work: "40", rest: "20", rounds: "6"), 340)
        XCTAssertEqual(CardioLogCodec.intervalTotalSeconds(work: "40", rest: "20", rounds: "1"), 40)
        XCTAssertEqual(CardioLogCodec.intervalTotalSeconds(work: "40", rest: "20", rounds: "2", stationCount: 3), 260)
        XCTAssertNil(CardioLogCodec.intervalTotalSeconds(work: "0", rest: "20", rounds: "6"))

        let saved = CardioLogCodec.buildNotes(calories: "185", notes: "Felt strong", heartRate: "147",
            effort: "8", mode: "intervals", workSeconds: "40", restSeconds: "20", rounds: "6",
            stations: "Air bike\nBurpees\nMountain climbers")
        let details = CardioLogCodec.parseDetails(saved)
        XCTAssertEqual(details.calories, "185")
        XCTAssertEqual(details.heartRate, "147")
        XCTAssertEqual(details.effort, "8")
        XCTAssertEqual(details.mode, "intervals")
        XCTAssertEqual(details.workSeconds, "40")
        XCTAssertEqual(details.restSeconds, "20")
        XCTAssertEqual(details.rounds, "6")
        XCTAssertEqual(details.stations, "Air bike\nBurpees\nMountain climbers")
        XCTAssertEqual(details.notes, "Felt strong")
        XCTAssertEqual(CardioLogCodec.parseNotes("Calories: 90\nEasy run").notes, "Easy run")

        let amrap = CardioLogCodec.parseDetails(CardioLogCodec.buildNotes(calories: "", notes: "Hard effort",
            mode: "amrap", amrapCap: "20", amrapRounds: "5", amrapReps: "12"))
        XCTAssertEqual(amrap.mode, "amrap")
        XCTAssertEqual(amrap.amrapCap, "20")
        XCTAssertEqual(amrap.amrapRounds, "5")
        XCTAssertEqual(amrap.amrapReps, "12")

        let hybrid = CardioLogCodec.parseDetails(CardioLogCodec.buildNotes(calories: "", notes: "",
            mode: "hybrid", hybridSegments: "Run 1 km\nSkiErg", hybridSplits: "300 | 540"))
        XCTAssertEqual(hybrid.mode, "hybrid")
        XCTAssertEqual(hybrid.hybridSegments, "Run 1 km\nSkiErg")
        XCTAssertEqual(hybrid.hybridSplits, "300 | 540")
    }

    func testExerciseLibraryGroupsVariantsSearchesSynonymsAndRanksRecentUse() {
        let catalog = WorkoutExerciseBrowseCatalog(names: [
            "Lat Pulldown", "Wide Grip Cable Lat Pulldown", "Single Arm Machine Lat Pulldown",
            "Single Leg Dumbbell Romanian Deadlift", "Kettlebell Swing"
        ], approvedExercises: [
            approvedExercise("Lat Pulldown", primaryMuscle: "back"),
            approvedExercise("Wide Grip Cable Lat Pulldown", primaryMuscle: "back"),
            approvedExercise("Single Arm Machine Lat Pulldown", primaryMuscle: "back"),
            approvedExercise("Single Leg Dumbbell Romanian Deadlift", primaryMuscle: "hamstrings"),
            approvedExercise("Kettlebell Swing", primaryMuscle: "glutes")
        ], recentNames: ["Lat Pulldown", "Single Arm Machine Lat Pulldown",
            "Single Arm Machine Lat Pulldown", "Kettlebell Swing"])

        let back = catalog.visible(query: "", category: "All", muscle: "Back")
        XCTAssertEqual(catalog.families(for: back).first?.entries.count, 3)
        XCTAssertEqual(catalog.visible(query: "one arm", category: "All", muscle: nil).map(\.name),
            ["Single Arm Machine Lat Pulldown"])
        XCTAssertEqual(catalog.visible(query: "one leg db", category: "All", muscle: nil).map(\.name),
            ["Single Leg Dumbbell Romanian Deadlift"])
        XCTAssertEqual(catalog.visible(query: "dumbell", category: "All", muscle: nil).map(\.name),
            ["Single Leg Dumbbell Romanian Deadlift"])
        XCTAssertEqual(catalog.visible(query: "kb", category: "All", muscle: nil).map(\.name),
            ["Kettlebell Swing"])
        XCTAssertEqual(catalog.families(for: back, byUsage: true).first?.entries.first?.name,
            "Single Arm Machine Lat Pulldown")
    }

    func testExerciseFamiliesKeepDistinctMovementsAndGroupUsefulVariations() {
        let names = [
            "Barbell Bench Press", "Incline Dumbbell Chest Press", "Machine Chest Press",
            "Cable Chest Fly", "High-to-Low Cable Fly", "Low-to-High Cable Fly",
            "Hip Thrust", "Single Leg Hip Thrust", "Hip Thrust Machine", "Glute Bridge with Pause"
        ]
        let approved = names.map { name in
            approvedExercise(name, primaryMuscle: name.contains("Hip Thrust") || name.contains("Glute Bridge")
                ? "glutes" : "chest")
        }
        let catalog = WorkoutExerciseBrowseCatalog(names: names, approvedExercises: approved)
        let chest = catalog.visible(query: "", category: "All", muscle: "Chest")
        let chestFamilies = catalog.families(for: chest)
        XCTAssertEqual(chestFamilies.first(where: { $0.title == "Chest Press" })?.entries.count, 3)
        XCTAssertEqual(chestFamilies.first(where: { $0.title == "Chest Fly" })?.entries.count, 3)

        let glutes = catalog.visible(query: "", category: "All", muscle: "Glutes")
        let gluteFamilies = catalog.families(for: glutes)
        XCTAssertEqual(gluteFamilies.first(where: { $0.title == "Hip Thrust" })?.entries.count, 3)
        XCTAssertEqual(gluteFamilies.first(where: { $0.title == "Glute Bridge" })?.entries.count, 1)
    }

    func testChestPressFamilyListsBasicThenEquipmentAngleAndGripVariations() {
        let names = ["Underhand Grip Chest Press", "Incline Dumbbell Chest Press",
            "Neutral Grip Chest Press", "Chest Press", "Single Arm Chest Press",
            "Decline Dumbbell Chest Press", "Dumbbell Chest Press", "Incline Dumbbell Press"]
        let approved = names.map { approvedExercise($0, primaryMuscle: "chest") }
        let catalog = WorkoutExerciseBrowseCatalog(names: names, approvedExercises: approved)
        let family = catalog.families(for: catalog.entries).first { $0.title == "Chest Press" }
        XCTAssertEqual(family?.entries.map(\.name), ["Chest Press", "Dumbbell Chest Press",
            "Incline Dumbbell Chest Press", "Incline Dumbbell Press",
            "Decline Dumbbell Chest Press", "Single Arm Chest Press",
            "Neutral Grip Chest Press", "Underhand Grip Chest Press"])
    }

    func testDeadliftSquatAndLatPulldownFamiliesUseBasicMovementHeadings() {
        let namesAndMuscles = [
            ("Barbell Deadlift", "quads"), ("Dumbbell Romanian Deadlift", "hamstrings"),
            ("Sumo Deadlift", "glutes"), ("Trap-Bar Deadlift", "full_body"),
            ("Barbell Back Squat", "quads"), ("Goblet Squat", "quads"),
            ("Glute Squat Machine", "glutes"), ("Hack Squat", "quads"),
            ("Squat Jump", "full_body"), ("Lat Pulldown", "lats"),
            ("Lat Pulldown Machine", "back"), ("Close-Grip Lat Pulldown", "lats")
        ]
        let approved = namesAndMuscles.map { approvedExercise($0.0, primaryMuscle: $0.1) }
        let catalog = WorkoutExerciseBrowseCatalog(names: namesAndMuscles.map { $0.0 }, approvedExercises: approved)
        let families = catalog.families(for: catalog.entries)
        XCTAssertEqual(families.first(where: { $0.title == "Deadlift" })?.entries.map(\.name),
            ["Barbell Deadlift", "Trap-Bar Deadlift", "Dumbbell Romanian Deadlift", "Sumo Deadlift"])
        XCTAssertEqual(families.first(where: { $0.title == "Squat" })?.entries.count, 4)
        XCTAssertEqual(families.first(where: { $0.title == "Lat Pulldown" })?.entries.map(\.name),
            ["Lat Pulldown", "Lat Pulldown Machine", "Close-Grip Lat Pulldown"])
        XCTAssertFalse(families.first(where: { $0.title == "Squat" })?.entries.contains(where: { $0.name == "Squat Jump" }) ?? false)
        let sections = catalog.sections(for: catalog.entries)
        XCTAssertTrue(sections.first(where: { $0.muscle == "Full Body" })?.entries.contains(where: { $0.name == "Barbell Deadlift" }) == true)
    }

    func testBicepsAndTricepsFamiliesKeepDistinctMovements() {
        let namesAndMuscles = [
            ("Dumbbell Curl", "biceps"), ("Barbell Curl", "biceps"),
            ("Hammer Curl", "biceps"), ("Incline Dumbbell Curl", "biceps"),
            ("Cable Triceps Pushdown", "triceps"), ("Rope Triceps Pressdown", "triceps"),
            ("Overhead Cable Triceps Extension", "triceps"), ("Single Arm Triceps Ext", "triceps"),
            ("Bench Dip", "triceps"), ("Assisted Dip", "triceps"),
            ("Dumbbell Skull Crusher", "triceps"), ("EZ-Bar Skull Crusher", "triceps"),
            ("JM Press", "triceps"), ("Close-Grip Barbell Bench Press", "triceps")
        ]
        let approved = namesAndMuscles.map { approvedExercise($0.0, primaryMuscle: $0.1) }
        let catalog = WorkoutExerciseBrowseCatalog(names: namesAndMuscles.map { $0.0 }, approvedExercises: approved)
        let families = catalog.families(for: catalog.entries)
        XCTAssertEqual(families.first(where: { $0.title == "Biceps Curl" })?.entries.map(\.name),
            ["Dumbbell Curl", "Barbell Curl", "Hammer Curl", "Incline Dumbbell Curl"])
        for title in ["Triceps Pushdown", "Triceps Extension", "Triceps Dip", "Skull Crusher", "Triceps Press"] {
            XCTAssertEqual(families.first(where: { $0.title == title })?.entries.count, 2, title)
        }
    }

    func testSecondaryMusclesStayInDetailsWithoutCrossListingCompounds() {
        let approved = [
            approvedExercise("Barbell Row", primaryMuscle: "back", secondaryMuscles: ["biceps"]),
            approvedExercise("Barbell Bench Press", primaryMuscle: "chest", secondaryMuscles: ["triceps"])
        ]
        let catalog = WorkoutExerciseBrowseCatalog(names: approved.map(\.name), approvedExercises: approved)
        let sections = catalog.sections(for: catalog.entries)
        XCTAssertEqual(sections.first(where: { $0.muscle == "Back" })?.entries.map(\.name), ["Barbell Row"])
        XCTAssertNil(sections.first(where: { $0.muscle == "Biceps" }))
        XCTAssertEqual(sections.first(where: { $0.muscle == "Chest" })?.entries.map(\.name), ["Barbell Bench Press"])
        XCTAssertNil(sections.first(where: { $0.muscle == "Triceps" }))
        XCTAssertTrue(catalog.visible(query: "", category: "All", muscle: "Biceps").isEmpty)
        XCTAssertTrue(catalog.visible(query: "", category: "All", muscle: "Triceps").isEmpty)
        XCTAssertEqual(sections.reduce(0) { $0 + $1.entries.count }, 2)
    }

    func testExerciseLibrarySearchMatchesPluralExerciseNames() {
        let catalog = WorkoutExerciseBrowseCatalog(names: [
            "Seated Dip", "Incline Dumbbell Curl", "Dumbbell Lateral Raise", "Bench Press", "Dumbbell Fly"
        ], approvedExercises: [])
        XCTAssertEqual(catalog.visible(query: "seated dips", category: "All", muscle: nil).map(\.name), ["Seated Dip"])
        XCTAssertEqual(catalog.visible(query: "incline dumbbell curls", category: "All", muscle: nil).map(\.name), ["Incline Dumbbell Curl"])
        XCTAssertEqual(catalog.visible(query: "dumbbell lateral raises", category: "All", muscle: nil).map(\.name), ["Dumbbell Lateral Raise"])
        XCTAssertEqual(catalog.visible(query: "bench presses", category: "All", muscle: nil).map(\.name), ["Bench Press"])
        XCTAssertEqual(catalog.visible(query: "dumbbell flies", category: "All", muscle: nil).map(\.name), ["Dumbbell Fly"])
    }

    @MainActor
    func testMuscleBadgesRenderDistinctHighlightsForEveryTarget() throws {
        let size = 128
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        var highlights = Set<Data>()
        for target in WorkoutMuscleTarget.allCases {
            // Draw the same clipped highlight as the badge with a software bitmap.
            let context = try XCTUnwrap(CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ))
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(bounds)
            context.addPath(ExerciseMuscleBadge.silhouette.cgPath)
            context.clip()
            context.setFillColor(gray: 1, alpha: 1)
            context.addPath(ExerciseMuscleBadge.highlight(for: target).cgPath)
            context.fillPath()

            let pixels = Data(bytes: try XCTUnwrap(context.data), count: size * size)
            XCTAssertTrue(pixels.contains { $0 > 0 }, "\(target.rawValue) has no visible highlight")
            XCTAssertTrue(highlights.insert(pixels).inserted, "\(target.rawValue) repeats another highlight")
        }
    }

    private func approvedExercise(_ name: String, aliases: [String] = [], primaryMuscle: String = "", secondaryMuscles: [String] = [],
                                  equipment: String = "", substitutionGroup: String = "") -> ApprovedExercise {
        ApprovedExercise(id: UUID(), name: name, aliases: aliases, primaryMuscle: primaryMuscle, secondaryMuscles: secondaryMuscles,
            equipment: equipment, difficulty: "", movementPattern: "", defaultSets: 3, defaultReps: "8",
            defaultRestSeconds: 60, substitutionGroup: substitutionGroup, demoURL: nil, instructions: "")
    }

    private func pairedGroup() -> WorkoutParityGroup {
        let assignment = WorkoutGroupAssignment(id: "A", kind: .superset, label: "Superset A")
        return WorkoutParityModel.groups(exercises: [press, row], assignments: [press.id: assignment, row.id: assignment])[0]
    }

    private func draft(_ exercise: Exercise, set: Int, weight: String = "", reps: String = "") -> WorkoutSetDraft {
        WorkoutSetDraft(exercise: exercise, setNumber: set, weight: weight, reps: reps)
    }

    private func record(
        _ exercise: Exercise, weight: Double, reps: Double?,
        type: WorkoutSetType = .working, duration: Double? = nil,
        date: String = "2026-09-24", set: Int = 1, gym: String? = nil
    ) -> WorkoutHistoryRecord {
        WorkoutHistoryRecord(entryDate: date, workoutTitle: "Previous workout",
            exerciseCode: exercise.code, exerciseName: exercise.name, gymName: gym, setNumber: set,
            weightUsed: weight, reps: reps, notes: nil, setType: type, durationSeconds: duration)
    }
}

@MainActor
final class ExerciseLibraryStoreTests: XCTestCase {
    func testRecoveryCatalogOptInLoadsApprovedExercisesWithoutChangingOtherRequests() async throws {
        let transport = ExerciseLibraryHTTPStub()
        ExerciseLibraryURLProtocol.transport = transport
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ExerciseLibraryURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer {
            session.invalidateAndCancel()
            ExerciseLibraryURLProtocol.transport = nil
        }
        let client = SupabaseClient(
            supabaseURL: URL(string: "https://exercise-library-tests.example.com")!,
            supabaseKey: "test-key",
            options: .init(
                auth: .init(storage: ExerciseLibraryAuthStorage(), autoRefreshToken: false, accessToken: { nil }),
                global: .init(session: session)
            )
        )
        let cacheDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("exercise-library-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: cacheDirectory) }
        let cacheURL = cacheDirectory.appendingPathComponent("catalog.json")
        let store = ExerciseLibraryStore(client: client, cacheURL: cacheURL)

        await store.loadIfNeeded()

        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.isLoading)
        XCTAssertEqual(store.exercises.map(\.name), ["Standing Chest Opener"])
        XCTAssertEqual(store.exercises.first?.movementPattern, "mobility")
        XCTAssertEqual(store.exercises.first?.defaultReps, "30 seconds")

        // Using the same client for another query must not opt it into the catalog.
        try await client.from("workout_programs").select("id").execute()

        let requests = transport.requests
        XCTAssertEqual(requests.count, 2)
        let libraryRequest = try XCTUnwrap(requests.first)
        XCTAssertEqual(libraryRequest.httpMethod, "GET")
        XCTAssertEqual(libraryRequest.url?.path, "/rest/v1/exercise_library")
        XCTAssertEqual(libraryRequest.value(forHTTPHeaderField: "x-fwb-recovery-catalog"), "1")
        let url = try XCTUnwrap(libraryRequest.url)
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let filters = Dictionary(uniqueKeysWithValues: (query.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(filters["is_active"], "eq.true")
        XCTAssertEqual(filters["is_approved"], "eq.true")
        XCTAssertEqual(filters["order"], "sort_order.asc.nullslast,name.asc.nullslast")
        let otherRequest = try XCTUnwrap(requests.last)
        XCTAssertEqual(otherRequest.url?.path, "/rest/v1/workout_programs")
        XCTAssertNil(otherRequest.value(forHTTPHeaderField: "x-fwb-recovery-catalog"))

        transport.failLibraryRequests = true
        let offlineStore = ExerciseLibraryStore(client: client, cacheURL: cacheURL)
        await offlineStore.loadIfNeeded()
        XCTAssertEqual(offlineStore.exercises.map(\.name), ["Standing Chest Opener"])
        XCTAssertNil(offlineStore.errorMessage)
    }
}

private struct ExerciseLibraryAuthStorage: AuthLocalStorage {
    func store(key: String, value: Data) throws {}
    func retrieve(key: String) throws -> Data? { nil }
    func remove(key: String) throws {}
}

private final class ExerciseLibraryHTTPStub: @unchecked Sendable {
    private let lock = NSLock()
    private var capturedRequests: [URLRequest] = []
    private var shouldFailLibraryRequests = false

    var failLibraryRequests: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return shouldFailLibraryRequests
        }
        set {
            lock.lock()
            shouldFailLibraryRequests = newValue
            lock.unlock()
        }
    }

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return capturedRequests
    }

    func response(for request: URLRequest) -> Data {
        lock.lock()
        capturedRequests.append(request)
        lock.unlock()
        guard request.url?.path == "/rest/v1/exercise_library",
              request.value(forHTTPHeaderField: "x-fwb-recovery-catalog") == "1" else {
            return Data("[]".utf8)
        }
        return Data("""
        [{
            "id": "11111111-1111-4111-8111-111111111111",
            "name": "Standing Chest Opener", "aliases": [],
            "primary_muscle": "chest", "secondary_muscles": ["shoulders"],
            "equipment": "bodyweight", "difficulty": "beginner", "movement_pattern": "mobility",
            "default_sets": 1, "default_reps": "30 seconds", "default_rest_seconds": 15,
            "substitution_group": "upper_body_recovery", "demo_url": null,
            "instructions": "Move gently through a comfortable range.",
            "is_active": true, "is_approved": true
        }]
        """.utf8)
    }
}

private final class ExerciseLibraryURLProtocol: URLProtocol {
    nonisolated(unsafe) static var transport: ExerciseLibraryHTTPStub?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if Self.transport?.failLibraryRequests == true,
           request.url?.path == "/rest/v1/exercise_library" {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        guard let transport = Self.transport, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                             headerFields: ["Content-Type": "application/json"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: transport.response(for: request))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension WorkoutParityTests {
    func testAssistedExerciseRecognitionIsExplicit() {
        XCTAssertEqual(WorkoutAssistance.kind("Machine Assisted Dip"), .dip)
        XCTAssertEqual(WorkoutAssistance.kind("Assisted Pull-Up"), .pullUp)
        XCTAssertNil(WorkoutAssistance.kind("Weighted Dip"))
        XCTAssertNil(WorkoutAssistance.kind("Pull-Up"))
        XCTAssertNil(WorkoutAssistance.kind("Band-Assisted Pull-Up"))
        XCTAssertNil(WorkoutAssistance.kind("Assisted Chin-Up"))
    }

    func testAssistanceRecordsKeepComparableSameGymCompletedBaseline() {
        func saved(_ date: String, _ name: String, _ load: Double, _ reps: Double,
                   gym: String = "Downtown", completed: Bool = true) -> WorkoutHistoryRecord {
            WorkoutHistoryRecord(entryDate: date, workoutTitle: "Training", exerciseCode: "A1",
                                 exerciseName: name, gymName: gym, setNumber: 1, weightUsed: load, reps: reps,
                                 notes: nil, completedAt: completed ? Date(timeIntervalSince1970: 1) : nil, setType: .working)
        }
        let first = saved("2026-11-01", "Assisted Pull-Up", 60, 8)
        let less = saved("2026-11-03", "Assisted Pull-Ups", 50, 8)
        let more = saved("2026-11-05", "Machine Assisted Pull-Up", 50, 9)
        let incomparable = saved("2026-11-07", "Assisted Pull-Up", 55, 12)
        let rows = [incomparable, less, first, more,
                    saved("2026-11-02", "Pull-Up", 0, 20),
                    saved("2026-11-04", "Assisted Dip", 0, 20),
                    saved("2026-11-08", "Assisted Pull-Up", 0, 20, gym: "Uptown"),
                    saved("2026-11-09", "Assisted Pull-Up", 0, 20, completed: false)]
        XCTAssertEqual(WorkoutAssistance.record(for: .pullUp, in: rows, gym: "downtown"), more)
        XCTAssertNil(WorkoutAssistance.record(for: .pullUp, in: rows, gym: nil))
        XCTAssertTrue(WorkoutAssistance.improves(assistance: 0, reps: 9, over: more))
        XCTAssertTrue(WorkoutAssistance.improves(assistance: 50, reps: 10, over: more))
        XCTAssertFalse(WorkoutAssistance.improves(assistance: 51, reps: 9, over: more))
        XCTAssertFalse(WorkoutAssistance.improves(assistance: 51, reps: 10, over: more))
        XCTAssertFalse(WorkoutAssistance.improves(assistance: 50, reps: 9, over: more))
        XCTAssertFalse(WorkoutAssistance.improves(assistance: -1, reps: 20, over: more))
        XCTAssertEqual(more.volume, 0)
        XCTAssertGreaterThan(saved("2026-11-02", "Weighted Pull-Up", 25, 10).volume, 0)
    }
}

extension WorkoutParityTests {
    func testAssistedHomePRNeverPromotesHigherAssistance() {
        func row(_ id: UUID, day: String, name: String = "Assisted Dip", assistance: Double,
                 source: String = ContinuitySync.source, gym: String = "Downtown") -> WorkoutHistoryRecord {
            WorkoutHistoryRecord(sessionID: id, setID: UUID(), entryDate: day, workoutTitle: "Training",
                                 exerciseCode: "A1", exerciseName: name, gymName: gym, setNumber: 1,
                                 weightUsed: assistance, reps: 8, notes: nil, source: source,
                                 sourceVersion: ContinuitySync.sourceVersion, completedAt: .now, setType: .working)
        }
        let betterID = UUID()
        let rows = [
            row(UUID(), day: "2026-11-01", assistance: 0, source: "legacy"),
            row(UUID(), day: "2026-11-02", assistance: 40),
            row(betterID, day: "2026-11-03", name: "Assisted Dips", assistance: 35),
            row(UUID(), day: "2026-11-04", assistance: 45),
            row(UUID(), day: "2026-11-05", assistance: 20, gym: "Uptown"),
            row(UUID(), day: "2026-11-06", name: "Dip", assistance: 0)
        ]
        let events = ClientAchievementEngine.evaluate(records: rows, today: "2026-11-07")
            .events.filter { $0.kind == .pr }
        XCTAssertEqual(events.count, 1)
        XCTAssertTrue(events.first?.detail.contains("35 lb assistance") == true)
        XCTAssertFalse(WorkoutAssistance.canUse(rows[0]))
        XCTAssertTrue(WorkoutAssistance.canUse(row(UUID(), day: "2026-11-07", assistance: 0)))
    }
}

extension WorkoutParityTests {
    func testSwitchToAssistedCannotReinterpretExistingLoads() {
        XCTAssertEqual(WorkoutAssistance.assistedAlternative(to: "Weighted Dip"), "Assisted Dip")
        XCTAssertEqual(WorkoutAssistance.assistedAlternative(to: "Pull-Up"), "Assisted Pull-Up")
        XCTAssertNil(WorkoutAssistance.assistedAlternative(to: "Unassisted Chin-Up"))
        XCTAssertNil(WorkoutAssistance.kind("Unassisted Pull-Up"))
        XCTAssertNil(WorkoutAssistance.kind("Assisted"))
        XCTAssertEqual(WorkoutAssistance.switchDisposition(from: "Dip", to: "Assisted Dip", hasExistingValues: false), .replaceBlank)
        XCTAssertEqual(WorkoutAssistance.switchDisposition(from: "Dip", to: "Assisted Dip", hasExistingValues: true), .keepOriginal)
        XCTAssertEqual(WorkoutAssistance.switchDisposition(from: "Assisted Dip", to: "Weighted Dip", hasExistingValues: true), .keepOriginal)
        XCTAssertEqual(WorkoutAssistance.switchDisposition(from: "Assisted Dip", to: "Assisted Dips", hasExistingValues: true), .unchangedMode)
        XCTAssertEqual(WorkoutAssistance.switchDisposition(from: "Bench Press", to: "Dumbbell Press", hasExistingValues: true), .unchangedMode)
    }
}

extension WorkoutParityTests {
    func testSeatedDipMachineIsSelectableWithoutAssistanceSemantics() {
        XCTAssertEqual(ExerciseLibrary.items.filter { $0.exercise.name == "Seated Dip Machine" }.map(\.exercise.code),
                       ["LIB-SEATED-DIP-MACHINE"])
        XCTAssertEqual(ExerciseLibrary.items.first { $0.exercise.name == "Assisted Dip" }?.exercise.code,
                       "LIB-ASSISTED-DIP")
        XCTAssertEqual(ExerciseLibrary.items.first { $0.exercise.name == "Pull-Up" }?.exercise.code,
                       "LIB-PULL-UP")
        XCTAssertNil(WorkoutAssistance.kind("Seated Dip Machine"))
        XCTAssertNil(WorkoutAssistance.kind("Seated Dip"))
        XCTAssertEqual(WorkoutAssistance.kind("Assisted Dip"), .dip)
    }
}
