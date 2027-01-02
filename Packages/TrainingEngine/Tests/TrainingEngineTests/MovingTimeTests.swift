import XCTest
@testable import TrainingEngine

final class MovingTimeTests: XCTestCase {
    /// `speeds[i]` metres a second during second i, heading north.
    private func route(_ speeds: [Double]) -> [RoutePoint] {
        var meters = 0.0
        var points = [RoutePoint(latitude: 51.5, longitude: -0.1, elapsed: 0)]
        for (second, speed) in speeds.enumerated() {
            meters += speed
            points.append(RoutePoint(latitude: 51.5 + meters / 111_195, longitude: -0.1, elapsed: Double(second + 1)))
        }
        return points
    }

    func testAStopIsLeftOutOfTheSplit() {
        // 500 m at 3 m/s, 60 s stood at a crossing (GPS drifting a little), then 700 m at 3 m/s.
        let speeds = Array(repeating: 3.0, count: 167) + Array(repeating: 0.2, count: 60) + Array(repeating: 3.0, count: 233)
        let result = RunAnalysis.movingSplits(route: route(speeds), unitMeters: 1000)!
        XCTAssertEqual(result.splits.count, 1)
        XCTAssertEqual(result.splits[0], 333, accuracy: 3, "1 km at 3 m/s, without the minute stood still")
        XCTAssertEqual(result.stoppedSeconds, 60, accuracy: 1)
        XCTAssertEqual(result.finalFraction, 0.2, accuracy: 0.02)
        XCTAssertEqual(result.finalSeconds, 67, accuracy: 3)
    }

    func testNoStopsMatchesTheClock() {
        let result = RunAnalysis.movingSplits(route: route(Array(repeating: 4.0, count: 600)), unitMeters: 1000)!
        XCTAssertEqual(result.splits.count, 2)
        XCTAssertEqual(result.splits[0], 250, accuracy: 1)
        XCTAssertEqual(result.splits[1], 250, accuracy: 1)
        XCTAssertEqual(result.stoppedSeconds, 0)
    }

    func testRouteIsScaledToTheRunsDistance() {
        // The route has 1,900 m, but the run (with step-counter stretches) measured 2,100 m.
        let result = RunAnalysis.movingSplits(route: route(Array(repeating: 3.8, count: 500)), unitMeters: 1000, totalMeters: 2100)!
        XCTAssertEqual(result.splits.count, 2)
        XCTAssertEqual(result.splits.reduce(0, +), 500 * 2000 / 2100, accuracy: 2)
        XCTAssertEqual(result.finalFraction, 0.1, accuracy: 0.01)
    }
}
