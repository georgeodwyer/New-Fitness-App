import XCTest
@testable import TrainingEngine

final class MilestonesTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func day(_ n: Double) -> Date { start.addingTimeInterval(n * 86_400) }

    private func run(_ dayNumber: Double, km: Double, minutes: Double, efforts: [BestEffortDistance: Double] = [:]) -> Milestones.Run {
        Milestones.Run(id: UUID(), date: day(dayNumber), meters: km * 1000, seconds: minutes * 60, bestEfforts: efforts)
    }

    func testFirstDistancesAreEarnedOnTheRightDay() {
        let history = Milestones.History(runs: [run(1, km: 5.02, minutes: 28), run(8, km: 7, minutes: 40), run(15, km: 9.98, minutes: 55)])
        let result = Milestones.evaluate(history, units: .metric)
        let ids = result.earned.map(\.milestone.id)
        XCTAssertTrue(ids.contains("first.5000"))
        // 9.98 km is within GPS wobble of 10 km.
        XCTAssertEqual(result.earned.first { $0.milestone.id == "first.10000" }?.date, day(15))
        XCTAssertFalse(ids.contains("first.21097"))
        let nextFirst = result.next.first { $0.milestone.group == "first" }
        XCTAssertEqual(nextFirst?.milestone.id, "first.21097")
        XCTAssertEqual(nextFirst?.progress, "Longest: 10.0 km")
    }

    func testTimeBarriersUseBestEffortsWithinLongerRuns() {
        let history = Milestones.History(runs: [run(1, km: 8, minutes: 44, efforts: [.fiveK: 24.5 * 60])])
        let result = Milestones.evaluate(history, units: .metric)
        let ids = Set(result.earned.map(\.milestone.id))
        XCTAssertTrue(ids.contains("sub.5000.30"))
        XCTAssertTrue(ids.contains("sub.5000.25"))
        XCTAssertFalse(ids.contains("sub.5000.20"))
        // Only the next barrier is offered.
        let next5k = result.next.filter { $0.milestone.group == "sub.5000" }
        XCTAssertEqual(next5k.map(\.milestone.id), ["sub.5000.20"])
        XCTAssertEqual(next5k.first?.progress, "Best: 24:30")
    }

    func testLiftAndTrainingMilestones() {
        let lifts = [
            Milestones.LiftSet(date: day(1), exerciseId: "barbell-back-squat", exerciseName: "Back Squat", weightKg: 80, reps: 5),
            Milestones.LiftSet(date: day(9), exerciseId: "barbell-back-squat", exerciseName: "Back Squat", weightKg: 100, reps: 2)
        ]
        let runs = (0..<100).map { run(Double($0), km: 10.5, minutes: 60) }
        let history = Milestones.History(runs: runs, lifts: lifts, hyroxDates: [day(50)])
        let result = Milestones.evaluate(history, units: .metric)
        let earned = Dictionary(uniqueKeysWithValues: result.earned.map { ($0.milestone.id, $0) })
        XCTAssertEqual(earned["lift.barbell-back-squat.60"]?.date, day(1))
        XCTAssertEqual(earned["lift.barbell-back-squat.100"]?.detail, "100 kg × 2")
        XCTAssertNil(earned["lift.barbell-back-squat.140"])
        XCTAssertEqual(earned["training.runs.100"]?.date, day(99))
        // 1,000 km is crossed on the 96th run (95 × 10.5 = 997.5, 96 × 10.5 = 1,008).
        XCTAssertEqual(earned["training.km.1000"]?.date, day(95))
        XCTAssertEqual(earned["training.hyrox"]?.date, day(50))
        XCTAssertNil(earned["training.plan"])
    }

    func testPersonalBestsOnlyCountWhenBeaten() {
        let runs = [
            run(1, km: 5, minutes: 25, efforts: [.fiveK: 25 * 60]),
            run(5, km: 5, minutes: 25, efforts: [.fiveK: 24.99 * 60]),   // under a second: not a best
            run(9, km: 6, minutes: 30, efforts: [.fiveK: 23.7 * 60])
        ]
        let events = PersonalBests.history(Milestones.History(runs: runs))
        let fiveK = events.filter { $0.kind == .distance(.fiveK) }
        XCTAssertEqual(fiveK.count, 1)
        XCTAssertEqual(fiveK.first?.date, day(9))
        XCTAssertEqual(fiveK.first?.improvementText(units: .metric), "▼ 1:18")
        // Longest run: 5 → 6 km.
        let longest = events.filter { $0.kind == .longestRun }
        XCTAssertEqual(longest.count, 1)
        XCTAssertEqual(longest.first?.improvementText(units: .metric), "+1.0 km")
    }

    func testLiftBestsAndCurrentBests() {
        let lifts = [
            Milestones.LiftSet(date: day(1), exerciseId: "bench", exerciseName: "Bench Press", weightKg: 60, reps: 5),
            Milestones.LiftSet(date: day(8), exerciseId: "bench", exerciseName: "Bench Press", weightKg: 62.5, reps: 5),
            Milestones.LiftSet(date: day(8), exerciseId: "bench", exerciseName: "Bench Press", weightKg: 60, reps: 8)
        ]
        let history = Milestones.History(lifts: lifts)
        let events = PersonalBests.history(history)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.valueText(units: .metric), "62.5 kg × 5")
        XCTAssertEqual(events.first?.improvementText(units: .metric), "+2.5 kg")
        let current = PersonalBests.current(history)
        XCTAssertEqual(current.first?.value, 62.5)
        XCTAssertEqual(current.first?.previous, 60)
    }

    func testCatalogueIdsAreUnique() {
        let ids = Milestones.catalogue.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }
}
