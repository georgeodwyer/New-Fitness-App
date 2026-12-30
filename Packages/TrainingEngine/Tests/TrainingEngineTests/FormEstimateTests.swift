import XCTest
@testable import TrainingEngine

final class FormEstimateTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    func testFasterRunsRaiseTheEstimate() {
        let current = PaceZones.vdot(for: RaceResult(distanceMeters: 10000, timeSeconds: 46 * 60))
        // Two recent runs with 5K efforts of 21:30 (faster than a 46:00 10K suggests).
        let runs = [
            FormEstimate.Evidence(date: now.addingTimeInterval(-3 * 86_400), bestEfforts: [.fiveK: 21.5 * 60, .oneKilometre: 250.0]),
            FormEstimate.Evidence(date: now.addingTimeInterval(-10 * 86_400), bestEfforts: [.fiveK: 21.7 * 60])
        ]
        let result = try! XCTUnwrap(FormEstimate.estimate(runs, current: current, now: now))
        XCTAssertGreaterThan(result.vdot, current)
        XCTAssertLessThanOrEqual(result.vdot, current * 1.05 + 0.0001, "Held within 5%")
        XCTAssertEqual(result.sessions, 2)
    }

    func testOldOrThinEvidenceGivesNothing() {
        let old = FormEstimate.Evidence(date: now.addingTimeInterval(-60 * 86_400), bestEfforts: [.fiveK: 20.0 * 60, .tenK: 42.0 * 60])
        XCTAssertNil(FormEstimate.estimate([old], current: 45, now: now))
        let single = FormEstimate.Evidence(date: now, bestEfforts: [.fiveK: 22.0 * 60])
        XCTAssertNil(FormEstimate.estimate([single], current: 45, now: now))
    }

    private var current: Double { PaceZones.vdot(for: RaceResult(distanceMeters: 10000, timeSeconds: 46 * 60)) }

    private func fiveKRuns(daysAgo: [Double]) -> [FormEstimate.Evidence] {
        daysAgo.map { FormEstimate.Evidence(date: now.addingTimeInterval(-$0 * 86_400), bestEfforts: [.fiveK: 22.0 * 60]) }
    }

    func testOlderEffortsCountALittleLess() {
        let fresh = try! XCTUnwrap(FormEstimate.estimate(fiveKRuns(daysAgo: [1, 2]), current: current, now: now))
        let old = try! XCTUnwrap(FormEstimate.estimate(fiveKRuns(daysAgo: [40, 41]), current: current, now: now))
        XCTAssertLessThan(old.vdot, fresh.vdot)
        // At most 2% less at six weeks old.
        XCTAssertGreaterThan(old.vdot, fresh.vdot * 0.979)
    }

    func testRunningMuchLessThanUsualEasesTheEstimate() {
        let runs = fiveKRuns(daysAgo: [3, 10])
        let normal = try! XCTUnwrap(FormEstimate.estimate(runs, current: current, now: now,
                                                           volume: FormEstimate.Volume(recentKmPerWeek: 28, usualKmPerWeek: 30)))
        XCTAssertEqual(normal.consistencyEase, 0)
        let quiet = try! XCTUnwrap(FormEstimate.estimate(runs, current: current, now: now,
                                                          volume: FormEstimate.Volume(recentKmPerWeek: 3.5, usualKmPerWeek: 30)))
        XCTAssertGreaterThan(quiet.consistencyEase, 0.015)
        XCTAssertLessThanOrEqual(quiet.consistencyEase, FormEstimate.maxConsistencyEase)
        XCTAssertLessThan(quiet.vdot, normal.vdot)
    }

    func testConsistencyEaseThresholds() {
        XCTAssertEqual(FormEstimate.consistencyEase(nil), 0)
        // Too little usual running to judge.
        XCTAssertEqual(FormEstimate.consistencyEase(FormEstimate.Volume(recentKmPerWeek: 0, usualKmPerWeek: 4)), 0)
        // Down to 70% of usual changes nothing.
        XCTAssertEqual(FormEstimate.consistencyEase(FormEstimate.Volume(recentKmPerWeek: 21, usualKmPerWeek: 30)), 0)
        // No running at all: the full 2%.
        XCTAssertEqual(FormEstimate.consistencyEase(FormEstimate.Volume(recentKmPerWeek: 0, usualKmPerWeek: 30)), 0.02, accuracy: 0.0001)
        // Half of usual: part of it.
        XCTAssertEqual(FormEstimate.consistencyEase(FormEstimate.Volume(recentKmPerWeek: 15, usualKmPerWeek: 30)), 0.2 / 0.7 * 0.02, accuracy: 0.0001)
    }

    func testBasisListsTheEffortsUsedNewestFirst() {
        let runs = [
            FormEstimate.Evidence(date: now.addingTimeInterval(-10 * 86_400), bestEfforts: [.fiveK: 22.0 * 60]),
            FormEstimate.Evidence(date: now.addingTimeInterval(-2 * 86_400), bestEfforts: [.fiveK: 21.9 * 60])
        ]
        let result = try! XCTUnwrap(FormEstimate.estimate(runs, current: current, now: now))
        XCTAssertEqual(result.basis.count, 2)
        XCTAssertEqual(result.basis.first?.date, now.addingTimeInterval(-2 * 86_400))
        if case .bestEffort(let meters, let seconds) = result.basis.first?.kind {
            XCTAssertEqual(meters, 5000)
            XCTAssertEqual(seconds, 21.9 * 60)
        } else {
            XCTFail("Expected a best effort")
        }
    }
}
