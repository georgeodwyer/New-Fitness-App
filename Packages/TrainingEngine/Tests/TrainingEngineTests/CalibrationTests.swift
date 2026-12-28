import XCTest
@testable import TrainingEngine

final class CalibrationTests: XCTestCase {
    func testNoteCountsUpAndStopsAtTheTarget() {
        XCTAssertEqual(Calibration.note(have: 3, need: 7, unit: "nights"), "Calibrating · 3 of 7 nights")
        XCTAssertEqual(Calibration.note(have: 9, need: 7, unit: "nights"), "Calibrating · 7 of 7 nights")
        XCTAssertEqual(Calibration.note(have: -1, need: 5, unit: "days"), "Calibrating · 0 of 5 days")
    }

    func testTrendSaysCalibratingUntilFiveEarlierReadings() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        func day(_ d: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: d))! }
        let three = (1...4).map { HealthDay(date: day($0), value: 50) }
        let early = HealthTrend.make(metric: .hrv, days: three, calendar: calendar)
        XCTAssertNil(early?.usual)
        XCTAssertEqual(early?.calibrationText, "Calibrating · 3 of 5 days")
        let six = (1...6).map { HealthDay(date: day($0), value: 50) }
        let later = HealthTrend.make(metric: .hrv, days: six, calendar: calendar)
        XCTAssertNotNil(later?.usual)
        XCTAssertNil(later?.calibrationText)
    }
}
