import XCTest
@testable import FWBCoach

final class WorkoutCSVImportTests: XCTestCase {
    func testHevyKilogramsWarmupsAndQuotedDates() throws {
        let csv = """
        title,start_time,exercise_title,set_index,set_type,weight_kg,reps,rpe
        Push Day,"5 Jan 2026, 17:00",Bench Press,0,warmup,20,10,
        Push Day,"5 Jan 2026, 17:00",Bench Press,1,normal,60,8,8
        """
        let preview = try WorkoutCSVParser.parse(csv)
        XCTAssertEqual(preview.source, "Hevy")
        XCTAssertEqual(preview.workoutCount, 1)
        XCTAssertEqual(preview.sets.map(\.setNumber), [1, 2])
        XCTAssertEqual(preview.sets.map(\.setType), ["warm_up", "working"])
        XCTAssertEqual(preview.sets.last?.weight, 132.28)
        XCTAssertEqual(preview.sets.last?.rpe, 8)
    }

    func testFitbodSkipsInvalidDateAndKeepsExerciseOrder() throws {
        let csv = """
        Date,Exercise,Reps,Weight(kg),isWarmup,Note
        2026-03-02 10:30,Squat,10,40,true,Easy
        2026-03-02 10:30,Squat,8,80,false,
        2026-03-02 10:30,"Press, dumbbell",12,20,false,
        not-a-date,Squat,8,80,false,
        """
        let preview = try WorkoutCSVParser.parse(csv)
        XCTAssertEqual(preview.source, "Fitbod")
        XCTAssertEqual(preview.sets.count, 3)
        XCTAssertEqual(preview.sets.map(\.exerciseCode), ["1", "1", "2"])
        XCTAssertEqual(preview.skipped, 1)
    }

    func testFitbodZeroDurationDoesNotViolateSavedSetConstraint() throws {
        let csv = """
        Date,Exercise,Reps,Weight(kg),Duration(s),isWarmup
        2026-03-02 10:30,Squat,8,80,0,false
        2026-03-02 10:30,Plank,,,0.0,false
        2026-03-02 10:30,Plank,,,45,false
        2026-03-02 10:30,Running,0,0.0,0.0,false
        2026-03-02 10:30,Running,0,0.0,60,false
        """
        let preview = try WorkoutCSVParser.parse(csv)
        XCTAssertEqual(preview.sets.count, 3)
        XCTAssertEqual(preview.skipped, 2)
        XCTAssertEqual(preview.sets.map(\.setType), ["working", "timed", "timed"])
        XCTAssertNil(preview.sets[0].duration)
        XCTAssertEqual(preview.sets[1].duration, 45)
        XCTAssertEqual(preview.sets[2].duration, 60)
        XCTAssertTrue(preview.sets.allSatisfy { $0.duration == nil || $0.duration! > 0 })
    }

    func testCompatibleCSVRequiresWeightUnitReviewAndPreservesSource() throws {
        let csv = """
        Date,Workout Name,Exercise Name,Set Order,Weight,Reps,Notes
        2026-04-02 09:15,Pull Day,Lat Pulldown,1,100,10,First set
        2026-04-02 09:15,Pull Day,Lat Pulldown,2,110,8,
        """
        let preview = try WorkoutCSVParser.parse(csv, weightUnit: .pounds)
        XCTAssertEqual(preview.source, "CSV")
        XCTAssertTrue(preview.usesSelectedWeightUnit)
        XCTAssertEqual(preview.workoutCount, 1)
        XCTAssertEqual(preview.sets.map(\.weight), [100, 110])
        XCTAssertEqual(preview.sets.map(\.setNumber), [1, 2])
        XCTAssertEqual(preview.sets.first?.source, "csv_import")
    }

    func testCompatibleCSVWithExplicitKilogramsConvertsWithoutUnitReview() throws {
        let csv = """
        Workout Date,Workout Title,Exercise Name,Weight (kg),Repetitions
        2026-04-03,Leg Day,Squat,50,8
        """
        let preview = try WorkoutCSVParser.parse(csv, weightUnit: .pounds)
        XCTAssertFalse(preview.usesSelectedWeightUnit)
        XCTAssertEqual(preview.sets.first?.weight, 110.23)
    }

    func testUnrecognizedCSVIsRejected() {
        XCTAssertThrowsError(try WorkoutCSVParser.parse("name,value\nbench,100"))
    }
}
