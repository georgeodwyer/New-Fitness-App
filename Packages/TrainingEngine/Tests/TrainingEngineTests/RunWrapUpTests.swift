import XCTest
@testable import TrainingEngine

final class RunWrapUpTests: XCTestCase {
    private func result(_ kind: SegmentKind, target: Double? = nil, pace: Double?, seconds: Double = 300) -> SegmentResult {
        let range = target.map { PaceRange(fastest: Pace(secondsPerKm: $0 - 5), slowest: Pace(secondsPerKm: $0 + 5)) }
        return SegmentResult(index: 0, segment: RunSegment(kind: kind, length: .duration(seconds: seconds), targetPace: range),
                             durationSeconds: seconds, distanceMeters: 1000, averagePace: pace.map { Pace(secondsPerKm: $0) },
                             secondsInTarget: 0, secondsMeasured: 0)
    }

    func testRepsAreNumberedAndRecoveriesLeftOut() {
        let parts = RunWrapUp.parts([
            result(.warmUp, pace: 380),
            result(.work, target: 240, pace: 238), result(.recovery, pace: 420),
            result(.work, target: 240, pace: 225), result(.recovery, pace: 420),
            result(.work, target: 240, pace: 260),
            result(.coolDown, pace: 390),
            result(.steady, pace: 330, seconds: 0)
        ])
        XCTAssertEqual(parts.map(\.title), ["Warm-up", "Rep 1", "Rep 2", "Rep 3", "Cool-down"])
        XCTAssertEqual(parts.map(\.position), [nil, .onTarget, .tooFast, .tooSlow, nil])
    }

    func testProgressionKeepsEveryPart() {
        let parts = RunWrapUp.parts([result(.steady, target: 375, pace: 372), result(.steady, target: 360, pace: 358),
                                     result(.steady, target: 345, pace: 339), result(.steady, pace: 322)])
        XCTAssertEqual(parts.map(\.title), ["Steady", "Steady", "Steady", "Steady"])
        XCTAssertEqual(parts.map(\.position), [.onTarget, .onTarget, .onTarget, nil])
    }

    func testOutlineFitsAUnitSquareAndTravelsInOneMessage() {
        let route = (0..<2000).map { i -> RoutePoint in
            let a = Double(i) / 2000 * 2 * .pi
            return RoutePoint(latitude: 51.5 + 0.01 * sin(a), longitude: -0.16 + 0.02 * cos(a), elapsed: Double(i))
        }
        let summary = RunSummary(durationSeconds: 2650, distanceMeters: 8020, averagePace: Pace(secondsPerKm: 330), route: route)
        let wrapUp = RunWrapUp(runId: UUID(), title: "Progression run", units: .metric, summary: summary)
        XCTAssertLessThanOrEqual(wrapUp.outline.count, 82)
        XCTAssertTrue(wrapUp.outline.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        let data = MirrorMessage.wrapUp(wrapUp).encoded()
        XCTAssertLessThan(data.count, 60_000)
        XCTAssertEqual(MirrorMessage.decode(data), .wrapUp(wrapUp))
    }
}

final class ElevationChartTests: XCTestCase {
    func testElevationSeriesAveragesEachWindow() {
        let route = (0..<120).map { RoutePoint(latitude: 51.5, longitude: -0.1, elapsed: Double($0), altitude: Double($0 / 60) * 10 + 20) }
        let series = RunAnalysis.elevationSeries(route: route)
        XCTAssertEqual(series.count, 4)
        XCTAssertEqual(series.first?.value ?? 0, 20, accuracy: 0.001)
        XCTAssertEqual(series.last?.value ?? 0, 30, accuracy: 0.001)
        XCTAssertTrue(RunAnalysis.elevationSeries(route: route.map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude, elapsed: $0.elapsed) }).isEmpty)
    }

    func testOverlayScaleRoundTripsAndPutsFasterHigher() {
        let pace = OverlayScale(values: [300, 360, 420], flipped: true)
        XCTAssertEqual(pace.position(300), 1, accuracy: 0.0001)
        XCTAssertEqual(pace.position(420), 0, accuracy: 0.0001)
        XCTAssertEqual(pace.value(at: 0.5), 360, accuracy: 0.0001)
        let flat = OverlayScale(values: [50, 52], minimumSpan: 20)
        XCTAssertEqual(flat.position(51), 0.5, accuracy: 0.0001)
        XCTAssertEqual(flat.high - flat.low, 20, accuracy: 0.0001)
    }
}

final class ElevationAccuracyTests: XCTestCase {
    /// 75 minutes over three 22 m hills (66 m of real climbing) with GPS-style height
    /// wobble: smoothing keeps the climb close to the real figure.
    func testSmoothingStopsGPSWobbleAddingClimb() {
        var seed: UInt64 = 42
        func random() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53) - 0.5
        }
        let n = 4500
        var wobble = 0.0
        let route = (0..<n).map { i -> RoutePoint in
            let real = 20 - 11 * cos(Double(i) / Double(n) * 2 * .pi * 3)
            wobble = 0.9 * wobble + random() * 2.4
            return RoutePoint(latitude: 51.5, longitude: -0.1, elapsed: Double(i), altitude: real + wobble)
        }
        let raw = RunAnalysis.elevationGain(route: route, smoothingSeconds: 0) ?? 0
        let smoothed = RunAnalysis.elevationGain(route: route) ?? 0
        XCTAssertGreaterThan(raw, 75)
        XCTAssertEqual(smoothed, 66, accuracy: 10)
    }

    func testBarometerGivesTheShapeAndGPSTheLevel() {
        var fuser = AltitudeFuser(correction: 0.01)
        XCTAssertEqual(fuser.fuse(gps: 30), 30, "no barometer yet: GPS as it is")
        fuser.barometer(0)
        XCTAssertEqual(fuser.fuse(gps: 34) ?? 0, 34, accuracy: 0.001, "first reading sets the level")
        fuser.barometer(5)
        // GPS wobbles 6 m; the barometer says +5 m: the height follows the barometer.
        XCTAssertEqual(fuser.fuse(gps: 45) ?? 0, 39.06, accuracy: 0.01)
        // Over many readings the level settles where GPS averages.
        for i in 0..<2000 { _ = fuser.fuse(gps: i.isMultiple(of: 2) ? 33 : 37) }
        XCTAssertEqual(fuser.fuse(gps: 35) ?? 0, 35, accuracy: 0.3)
    }
}
