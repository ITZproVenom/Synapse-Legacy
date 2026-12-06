import XCTest

final class SetupNavigationUITests: XCTestCase {
    func testEmptyWorkspaceAndCollectiveLeadToProviders() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-synapse-onboarding-ui-fixture"]
        app.launch()

        let workspaceSetup = app.buttons["workspace.onboarding.setup"]
        XCTAssertTrue(workspaceSetup.waitForExistence(timeout: 8))
        workspaceSetup.tap()

        let providerBar = app.navigationBars["Providers"]
        let providerHeading = app.staticTexts["Connect your first model"]
        XCTAssertTrue(providerBar.waitForExistence(timeout: 5))
        XCTAssertTrue(providerHeading.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["providers.connect"].exists)

        let collective = app.tabBars.buttons["Collective"]
        XCTAssertTrue(collective.waitForExistence(timeout: 5))
        collective.tap()
        XCTAssertTrue(app.navigationBars["Collective"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Build your team"].waitForExistence(timeout: 5))

        let connectFromCollective = app.buttons["Connect a provider"]
        if !connectFromCollective.isHittable { app.swipeUp() }
        XCTAssertTrue(connectFromCollective.isHittable)
        connectFromCollective.tap()
        XCTAssertTrue(providerBar.waitForExistence(timeout: 5))
        XCTAssertTrue(providerHeading.waitForExistence(timeout: 5))
    }
}
