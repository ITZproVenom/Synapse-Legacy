import XCTest

final class WorkspaceOnboardingUITests: XCTestCase {
    func testStarterFillsDraftWithoutSending() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-synapse-calculator-ui-fixture"]
        app.launch()

        let starter = app.buttons["workspace.starter.plan"]
        XCTAssertTrue(starter.waitForExistence(timeout: 8))
        if !starter.isHittable { app.swipeUp() }
        starter.tap()

        let composer = app.descendants(matching: .any).matching(identifier: "workspace.composer").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        XCTAssertTrue((composer.value as? String)?.contains("Make a practical plan") == true)
        XCTAssertFalse(app.staticTexts["workspace.prompt"].exists)
    }

    func testExploreCouncilBeforeConnectingAProvider() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-synapse-onboarding-ui-fixture"]
        app.launch()

        XCTAssertTrue(app.staticTexts["workspace.onboarding.intro"].waitForExistence(timeout: 5))
        let setup = app.buttons["workspace.onboarding.setup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 8))
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "workspace.composer").firstMatch.exists)
        let start = XCTAttachment(screenshot: app.screenshot())
        start.name = "Synapse-first-run"
        start.lifetime = .keepAlways
        add(start)

        let demo = app.descendants(matching: .any).matching(identifier: "workspace.onboarding.demo").firstMatch
        XCTAssertTrue(demo.waitForExistence(timeout: 5))
        if !demo.isHittable { app.swipeUp() }
        demo.tap()
        XCTAssertTrue(app.staticTexts["Offline demo"].waitForExistence(timeout: 5))

        let next = app.buttons["workspace.demo.next"]
        for title in ["Critique", "Synthesis"] {
            XCTAssertTrue(next.waitForExistence(timeout: 5))
            if !next.isHittable { app.swipeUp() }
            next.tap()
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5))
        }
        let reset = app.buttons["workspace.demo.reset"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        if !reset.isHittable { app.swipeUp() }
        reset.tap()
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertTrue(next.label.contains("Critique"))
    }
}
