import XCTest
import SwiftUI
@testable import Kinetix

final class RecoveryReadingTests: XCTestCase {
    private func reading(_ label: String, _ value: String) -> RecoveryReading {
        RecoveryReading(label: label, value: value, unit: "", note: "", noteColor: .gray)
    }

    func testWhileWaitingEveryReadingShows() {
        let all = [reading("HRV", "–"), reading("Resting HR", "–"), reading("Sleep", "–")]
        XCTAssertEqual(RecoveryReading.shown(all, waiting: true).count, 3)
    }

    func testAfterDontWaitMissingReadingsAreHidden() {
        let all = [reading("HRV", "–"), reading("Resting HR", "–"), reading("Sleep", "–")]
        XCTAssertTrue(RecoveryReading.shown(all, waiting: false).isEmpty)
    }

    func testReadingsWithValuesStay() {
        let all = [reading("HRV", "48"), reading("Resting HR", "–"), reading("Sleep", "7:10")]
        XCTAssertEqual(RecoveryReading.shown(all, waiting: false).map(\.label), ["HRV", "Sleep"])
    }
}
