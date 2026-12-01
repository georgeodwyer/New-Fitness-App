import XCTest
@testable import TrainingEngine

final class TreadmillTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 2_000_000)

    /// 3.3 m/s from a running total for `seconds`.
    private func run(_ engine: inout RunEngine, seconds: Int, speed: Double = 3.3) -> [RunEvent] {
        var events = engine.start(at: start)
        for t in 0...seconds {
            let at = start.addingTimeInterval(Double(t))
            events += engine.addIndoorDistance(totalMeters: Double(t) * speed, at: at)
            events += engine.tick(at: at)
        }
        return events
    }

    func testIndoorDistanceGivesPaceAndSplits() {
        var engine = RunEngine(structure: nil)
        let events = run(&engine, seconds: 700)
        let summary = engine.summary()
        XCTAssertEqual(summary.distanceMeters, 2310, accuracy: 5)
        XCTAssertEqual(summary.splits.count, 2)
        XCTAssertEqual(summary.splits.first?.durationSeconds ?? 0, 303, accuracy: 2)
        XCTAssertTrue(events.contains { if case .split = $0 { return true }; return false })
        XCTAssertEqual(engine.snapshot().currentPace?.secondsPerKm ?? 0, 303, accuracy: 5)
    }

    func testCorrectedToWhatTheTreadmillSaid() {
        var engine = RunEngine(structure: nil)
        _ = run(&engine, seconds: 700)
        let corrected = engine.summary().correctedDistance(to: 2500, units: .metric)
        XCTAssertEqual(corrected.distanceMeters, 2500)
        XCTAssertEqual(corrected.splits.count, 2)
        // Faster than the step counter thought: about 280 s a kilometre.
        XCTAssertEqual(corrected.splits.first?.durationSeconds ?? 0, 280, accuracy: 3)
        XCTAssertEqual(corrected.averagePace?.secondsPerKm ?? 0, 280, accuracy: 1)
        XCTAssertEqual(TreadmillSpeed.text(kilometresPerHour: 12, units: .metric), "12.0 km/h")
        XCTAssertEqual(TreadmillSpeed.spoken(kilometresPerHour: 12.5, units: .metric), "12.5 kilometres an hour")
    }

    func testSpeedPerPartSetsEachPartsDistance() {
        // 5 min warm-up then 5 min at 4:00/km (15 km/h).
        let fast = PaceRange(fastest: Pace(secondsPerKm: 235), slowest: Pace(secondsPerKm: 245))
        let structure = RunStructure(segments: [
            RunSegment(kind: .warmUp, length: .duration(seconds: 300)),
            RunSegment(kind: .work, length: .duration(seconds: 300), targetPace: fast)
        ])
        var engine = RunEngine(structure: structure)
        _ = run(&engine, seconds: 600)
        let summary = engine.summary()
        XCTAssertEqual(summary.segments.count, 2)
        // Warm-up really at 9 km/h, the work part at 15 km/h.
        let corrected = summary.correctedSpeeds([9, 15], units: .metric)
        XCTAssertEqual(corrected.segments[0].distanceMeters, 750, accuracy: 1)
        XCTAssertEqual(corrected.segments[1].distanceMeters, 1250, accuracy: 1)
        XCTAssertEqual(corrected.distanceMeters, 2000, accuracy: 15)
        // First km: 750 m at 9 km/h (300 s), then 250 m at 15 km/h (60 s).
        XCTAssertEqual(corrected.splits.first?.durationSeconds ?? 0, 360, accuracy: 3)
        XCTAssertEqual(corrected.segments[1].secondsInTarget, corrected.segments[1].durationSeconds, accuracy: 0.1)
        // Nothing given: unchanged.
        XCTAssertEqual(summary.correctedSpeeds([nil, nil], units: .metric), summary)
    }

    func testHillRepsOnATreadmill() {
        let hill = RunSegment(kind: .work, length: .duration(seconds: 60), label: "Hill 1 of 6 · hard effort")
        XCTAssertTrue(HillOnTreadmill.isHillRep(hill))
        XCTAssertFalse(HillOnTreadmill.isHillRep(RunSegment(kind: .recovery, length: .duration(seconds: 90), label: "Jog back down")))
        XCTAssertEqual(HillOnTreadmill.inclinePercent(for: hill), 6)
        XCTAssertEqual(HillOnTreadmill.inclinePercent(for: RunSegment(kind: .work, length: .duration(seconds: 30), label: "Hill")), 8)
        // Threshold 4:30/km (270 s) + 72 s = 342 s/km ≈ 10.5 km/h.
        XCTAssertEqual(HillOnTreadmill.speedKmh(for: hill, thresholdPace: Pace(secondsPerKm: 270)), 10.5)
        XCTAssertTrue(HillOnTreadmill.hasHillReps(RunStructure(segments: [hill])))
    }
}
