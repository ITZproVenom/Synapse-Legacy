import XCTest

final class SynapseJourneyTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLocalConnectionPersistsAndCanLeaveTheTeam() {
        let app = XCUIApplication()
        app.launch()

        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.buttons["Providers"].waitForExistence(timeout: 10))
        tabs.buttons["Providers"].tap()

        let ollama = app.buttons["preset.ollama"]
        reveal(ollama, in: app)
        ollama.tap()

        let save = app.buttons["connection.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        XCTAssertFalse(save.isEnabled, "A connection without a model cannot be saved")
        let model = app.textFields["connection.model"]
        reveal(model, in: app)
        model.tap()
        model.typeText("synapse-ci-local")
        XCTAssertTrue(save.isEnabled, "A local Ollama connection needs no key")
        save.tap()

        let collective = tabs.buttons["Collective"]
        XCTAssertTrue(collective.waitForExistence(timeout: 8))
        collective.tap()
        XCTAssertTrue(app.staticTexts["synapse-ci-local"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["LEAD"].exists)

        app.terminate()
        app.launch()
        XCTAssertTrue(tabs.buttons["Collective"].waitForExistence(timeout: 10))
        tabs.buttons["Collective"].tap()
        XCTAssertTrue(app.staticTexts["synapse-ci-local"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["LEAD"].exists, "Selected lead should survive relaunch")
        app.buttons["collective.remove"].tap()
        XCTAssertTrue(app.staticTexts["Select specialists below or connect a provider."].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["synapse-ci-local"].exists, "Removing from the team preserves the connection")
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication,
                        file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<9 {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
        XCTAssertTrue(element.exists && element.isHittable, "Control not reachable: \(element)", file: file, line: line)
    }
}
