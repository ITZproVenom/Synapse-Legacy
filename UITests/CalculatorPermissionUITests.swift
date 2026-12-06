import XCTest

final class CalculatorPermissionUITests: XCTestCase {
    func testCalculatorIsOffUntilOptedInAndResetsAfterSend() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-synapse-calculator-ui-fixture"]
        app.launch()

        let details = app.buttons["workspace.sendDetails"]
        XCTAssertTrue(details.waitForExistence(timeout: 10))
        details.tap()
        let permission = app.switches["workspace.calculatorPermission"]
        if !permission.isHittable { app.swipeUp() }
        XCTAssertTrue(permission.waitForExistence(timeout: 5))
        XCTAssertEqual(permission.value as? String, "0")
        // SwiftUI exposes the full labeled row; tap the trailing switch itself.
        permission.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: permission)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
        app.navigationBars["Sending details"].buttons["Done"].tap()
        XCTAssertTrue(details.label.contains("Calculator on"))

        let composer = app.descendants(matching: .any).matching(identifier: "workspace.composer").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText("Calculate this.")
        app.buttons["workspace.send"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ AND label == %@", "workspace.answer", "Fixture calculator result 42"
        )).firstMatch.waitForExistence(timeout: 10))

        details.tap()
        if !permission.isHittable { app.swipeUp() }
        XCTAssertTrue(permission.waitForExistence(timeout: 5))
        XCTAssertEqual(permission.value as? String, "0")
        app.navigationBars["Sending details"].buttons["Done"].tap()

        composer.tap()
        composer.typeText("Do not calculate.")
        app.buttons["workspace.send"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ AND label == %@", "workspace.answer", "Fixture text-only answer"
        )).firstMatch.waitForExistence(timeout: 10))
    }
}
