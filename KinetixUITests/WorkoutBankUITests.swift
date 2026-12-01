import XCTest

/// Workout → Gym → Browse the workout bank: opens the bank, a group and a workout. Runs on
/// every CI build (it crashed on opening from Gym).
final class WorkoutBankUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testBrowseTheBankFromGym() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-seed-sample"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Workout"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Workout"].tap()

        let gym = app.descendants(matching: .any).matching(identifier: "record.gym").firstMatch
        XCTAssertTrue(gym.waitForExistence(timeout: 5), "No Gym card")
        gym.tap()

        let bank = app.descendants(matching: .any).matching(identifier: "gym.bank").firstMatch
        for _ in 0..<6 where !(bank.exists && bank.isHittable) { app.swipeUp() }
        XCTAssertTrue(bank.waitForExistence(timeout: 5), "No Browse the workout bank button")
        bank.tap()
        sleep(2)
        XCTAssertEqual(app.state, .runningForeground, "App stopped opening the workout bank")
        XCTAssertTrue(app.navigationBars["Workout bank"].waitForExistence(timeout: 5), "Workout bank didn't open")

        let group = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'bank.group.'")).firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 5), "No bank groups")
        group.tap()
        sleep(1)
        XCTAssertEqual(app.state, .runningForeground, "App stopped opening a bank group")
        let workout = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'bank.workout.'")).firstMatch
        XCTAssertTrue(workout.waitForExistence(timeout: 5), "No workouts in the group")
        workout.tap()
        XCTAssertTrue(app.buttons["bank.start"].waitForExistence(timeout: 5), "Workout didn't open")
        XCTAssertEqual(app.state, .runningForeground, "App stopped opening a workout")
    }
}
