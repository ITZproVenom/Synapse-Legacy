import XCTest

final class HistoryPermissionUITests: XCTestCase {
    func testHistoryReachesOnlyTheExplicitlyApprovedTask() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-synapse-calculator-ui-fixture"]
        app.launch()
        send("Private history fixture marker.", expecting: "Fixture text-only answer", in: app)
        checkPermission(in: app, turnOn: true)
        send("Check history.", expecting: "Fixture prior prompt received", in: app)
        checkPermission(in: app, turnOn: false)
        send("Check history.", expecting: "Fixture no prior history", in: app)
    }

    func testChangingModeRevokesPendingHistoryPermission() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-synapse-calculator-ui-fixture"]
        app.launch()
        send("Private history fixture marker.", expecting: "Fixture text-only answer", in: app)
        checkPermission(in: app, turnOn: true)

        let mode = app.buttons["Mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        mode.tap()
        let council = app.buttons["Council"]
        XCTAssertTrue(council.waitForExistence(timeout: 5))
        council.tap()

        checkPermission(in: app, turnOn: false)
    }

    private func checkPermission(in app: XCUIApplication, turnOn: Bool) {
        let details = app.buttons["workspace.sendDetails"]
        XCTAssertTrue(details.waitForExistence(timeout: 10))
        details.tap()
        let permission = app.buttons["workspace.historyPermission"]
        if !permission.isHittable { app.swipeUp() }
        XCTAssertTrue(permission.waitForExistence(timeout: 5))
        XCTAssertEqual(permission.value as? String, "Off")
        if turnOn {
            permission.tap()
            let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "On"), object: permission)
            XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
        }
        app.navigationBars["Sending details"].buttons["Done"].tap()
        let updated = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: turnOn ? "value == %@" : "value != %@", "Recent history included"),
            object: details
        )
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed)
    }

    private func send(_ prompt: String, expecting answer: String, in app: XCUIApplication) {
        let composer = app.descendants(matching: .any).matching(identifier: "workspace.composer").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText(prompt)
        app.buttons["workspace.send"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ AND label == %@", "workspace.answer", answer
        )).firstMatch.waitForExistence(timeout: 10))
    }
}
