import XCTest
@testable import TrainingEngine

final class SplitHeartRateTests: XCTestCase {
    private func split(_ index: Int, seconds: Double, bpm: Double?) -> Split {
        Split(index: index, durationSeconds: seconds, pace: Pace(secondsPerKm: seconds), averagePace: Pace(secondsPerKm: seconds), averageHeartRate: bpm)
    }

    func testFillsOnlySplitsWithoutHeartRate() {
        let splits = [split(1, seconds: 240, bpm: 170), split(2, seconds: 250, bpm: nil)]
        let samples = [HeartRateSample(elapsed: 100, bpm: 150), HeartRateSample(elapsed: 300, bpm: 176), HeartRateSample(elapsed: 480, bpm: 180)]
        let filled = Split.fillingHeartRates(splits, samples: samples)
        XCTAssertEqual(filled[0].averageHeartRate, 170, "Already had one: unchanged")
        XCTAssertEqual(filled[1].averageHeartRate ?? 0, 178, accuracy: 0.01, "Samples from 240 s to 490 s")
    }

    func testSplitWithNoSamplesStaysEmpty() {
        let splits = [split(1, seconds: 240, bpm: nil)]
        XCTAssertNil(Split.fillingHeartRates(splits, samples: [HeartRateSample(elapsed: 600, bpm: 160)])[0].averageHeartRate)
        XCTAssertEqual(Split.fillingHeartRates(splits, samples: []), splits)
    }
}
