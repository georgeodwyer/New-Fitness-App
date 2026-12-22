import XCTest
import TrainingEngine
@testable import Kinetix

@MainActor
final class WorkoutBuilderTests: XCTestCase {
    func testProgressionBlockCarriesOnThePaceTrend() {
        let steps = [375.0, 360, 345].map {
            WorkoutStep(kind: .steady, length: .distance(meters: 1000), target: .single(Pace(secondsPerKm: $0)))
        }
        var block = RunBlock(steps: steps)
        for _ in 0..<3 { block.steps.append(WorkoutBuilderView.nextStep(in: block)) }
        XCTAssertEqual(block.steps.count, 6)
        let paces = block.steps.compactMap { step -> Double? in
            if case .single(let pace) = step.target { return pace.secondsPerKm }
            return nil
        }
        XCTAssertEqual(paces, [375, 360, 345, 330, 315, 300])
        XCTAssertEqual(Set(block.steps.map(\.id)).count, 6)
    }

    func testRepeatBlockStillAddsARecovery() {
        let block = RunBlock(repeats: 4, steps: [WorkoutStep(kind: .work, length: .duration(seconds: 180))])
        XCTAssertEqual(WorkoutBuilderView.nextStep(in: block).kind, .recovery)
    }
}
