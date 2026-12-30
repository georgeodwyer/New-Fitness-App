import XCTest
@testable import TrainingEngine

final class GPSGapTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    /// 3 m/s north from 51.5° N (about 0.000027° of latitude per metre).
    private func fix(_ second: Double, accuracy: Double = 5) -> LocationSample {
        LocationSample(timestamp: start.addingTimeInterval(second), latitude: 51.5 + 3 * second / 111_195, longitude: -0.1,
                       horizontalAccuracy: accuracy)
    }

    func testStepCounterFillsTheStartBeforeGPSIsReady() {
        var engine = RunEngine(structure: nil)
        _ = engine.start(at: start)
        // 40 s of running before GPS settles (fixes too inaccurate to use), 3 m a second.
        for second in 1...40 {
            _ = engine.addLocation(fix(Double(second), accuracy: 60))
            _ = engine.addStepDistance(totalMeters: Double(second) * 3, at: start.addingTimeInterval(Double(second)))
        }
        XCTAssertEqual(engine.snapshot().distanceMeters, 120, accuracy: 1, "The warm-up's distance counts")
        // GPS is good from here: the step counter stops adding and GPS carries on (no double count).
        for second in 41...100 {
            _ = engine.addLocation(fix(Double(second)))
            _ = engine.addStepDistance(totalMeters: Double(second) * 3, at: start.addingTimeInterval(Double(second)))
        }
        // 120 m bridged, then 59 s of GPS steps (the first good fix starts a new line).
        XCTAssertEqual(engine.snapshot().distanceMeters, 120 + 59 * 3, accuracy: 3)
    }

    func testGoodGPSIgnoresTheStepCounter() {
        var engine = RunEngine(structure: nil)
        _ = engine.start(at: start)
        for second in 1...60 {
            _ = engine.addLocation(fix(Double(second)))
            // The step counter over-reads; it mustn't be added while GPS is fine.
            _ = engine.addStepDistance(totalMeters: Double(second) * 4, at: start.addingTimeInterval(Double(second)))
        }
        // The first second may come from the step counter before the first fix; the rest is GPS.
        XCTAssertEqual(engine.snapshot().distanceMeters, 59 * 3, accuracy: 6)
    }
}
