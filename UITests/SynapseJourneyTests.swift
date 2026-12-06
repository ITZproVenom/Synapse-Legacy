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

        // SwiftUI exposes the saved model with its role, and may combine that label with its row.
        let savedModel = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Specialist · synapse-ci-local")).firstMatch
        let collective = tabs.buttons["Collective"]
        XCTAssertTrue(collective.waitForExistence(timeout: 8))
        collective.tap()
        XCTAssertTrue(savedModel.waitForExistence(timeout: 8))
        let lead = app.descendants(matching: .any).matching(identifier: "collective.lead").firstMatch
        XCTAssertTrue(lead.waitForExistence(timeout: 8))
        XCTAssertTrue(lead.label.contains("synapse-ci-local"), "The saved model should be the lead")

        app.terminate()
        app.launch()
        XCTAssertTrue(tabs.buttons["Collective"].waitForExistence(timeout: 10))
        tabs.buttons["Collective"].tap()
        XCTAssertTrue(savedModel.waitForExistence(timeout: 8))
        XCTAssertTrue(lead.waitForExistence(timeout: 8), "Selected lead should survive relaunch")
        XCTAssertTrue(lead.label.contains("synapse-ci-local"), "The same model should still be the lead")
        app.buttons["collective.remove"].tap()
        XCTAssertTrue(app.staticTexts["Build your team"].waitForExistence(timeout: 8))
        XCTAssertFalse(lead.exists, "The team should have no lead after removal")
        XCTAssertTrue(savedModel.exists, "Removing from the team preserves the connection")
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
