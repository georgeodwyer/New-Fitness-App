import XCTest
@testable import TrainingEngine

final class PlanComparisonTests: XCTestCase {
    private let plan = [
        ExercisePrescription(exerciseId: "barbell-bench-press", name: "Barbell Bench Press", role: .main, sets: 3,
                             repRange: RepRange(6, 8), weightKg: 60, restSeconds: 120),
        ExercisePrescription(exerciseId: "dumbbell-row", name: "One-Arm Dumbbell Row", role: .accessory, sets: 3,
                             repRange: RepRange(8, 12), weightKg: 20, restSeconds: 90),
        ExercisePrescription(exerciseId: "plank", name: "Plank", role: .accessory, sets: 2,
                             repRange: RepRange(30, 45), weightKg: nil, restSeconds: 60)
    ]

    private func sets(_ order: Int, _ name: String, weight: Double?, reps: [Int]) -> [DoneSet] {
        reps.map { DoneSet(exerciseOrder: order, name: name, weightKg: weight, reps: $0, completed: true) }
    }

    func testComparesEachExercise() {
        let done = sets(0, "Barbell Bench Press", weight: 62.5, reps: [8, 8, 7])
            + sets(1, "Seated Cable Row", weight: 40, reps: [10, 10])
            + sets(3, "Cable Fly", weight: 15, reps: [12, 12])
        let result = StrengthPlanComparison.compare(planned: plan, done: done)
        XCTAssertEqual(result.rows.map(\.status), [.beyond, .short, .skipped, .added])
        // A swap shows what was planned in its place.
        XCTAssertEqual(result.rows[1].plannedName, "One-Arm Dumbbell Row")
        XCTAssertEqual(result.plannedSets, 8)
        XCTAssertEqual(result.setsDone, 5)
        XCTAssertEqual(result.share, 5.0 / 8.0, accuracy: 0.001)
    }

    func testEverySetAsPlanned() {
        let done = sets(0, "Barbell Bench Press", weight: 60, reps: [8, 7, 6])
            + sets(1, "One-Arm Dumbbell Row", weight: 20, reps: [12, 10, 9])
            + sets(2, "Plank", weight: nil, reps: [40, 35])
        let result = StrengthPlanComparison.compare(planned: plan, done: done)
        XCTAssertEqual(result.rows.map(\.status), [.asPlanned, .asPlanned, .asPlanned])
        XCTAssertEqual(result.setsDone, result.plannedSets)
    }
}
