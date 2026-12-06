import XCTest

final class CouncilExchangeUITests: XCTestCase {
    func testTwoProvidersExchangeDraftAndReview() {
        let app = launchAndSend("success")
        let answer = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND label == %@", "workspace.answer", "Fixture synthesis AB9")
        ).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 15), "The lead must receive the specialist’s review to synthesize.")

        expandActivity(in: app)
        assertPhase("Fixture OpenAI · Draft", reply: "Fixture lead draft A7", in: app)
        assertPhase("Fixture Anthropic · Peer review 1", reply: "Fixture specialist review B8", in: app)
        // The phase emits both a started and a completed event with the same title.
        // Its row can be offscreen; the final answer above verifies the visible synthesis.
        XCTAssertTrue(app.staticTexts["Fixture OpenAI · Synthesis"].firstMatch.waitForExistence(timeout: 5),
                      "The Activity log must attribute synthesis to the lead.")
    }

    func testUnavailableSpecialistLeavesLabeledPartialAnswer() {
        let app = launchAndSend("unavailable")
        let answer = app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@ AND label CONTAINS %@",
            "workspace.answer", "Peer review 1 was unavailable", "Fixture lead-only answer A9"
        )).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 15), "A missing review must be visible in the final answer.")
        expandActivity(in: app)
        assertPhase("Fixture OpenAI · Draft", reply: "Fixture lead draft A7", in: app)
        reveal(app.staticTexts["Fixture Anthropic · Error"], in: app)
    }

    func testStopPreservesDraftWithoutFinalAnswer() {
        let app = launchAndSend("stopped")
        expandActivity(in: app)
        assertPhase("Fixture OpenAI · Draft", reply: "Fixture lead draft A7", in: app)
        // Seeing the review heading proves the expensive successor was started before stopping.
        reveal(app.staticTexts["Fixture Anthropic · Peer review 1"], in: app)
        let stop = app.buttons["workspace.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        stop.tap()

        let stopped = app.descendants(matching: .any).matching(identifier: "workspace.stopped").firstMatch
        XCTAssertTrue(stopped.waitForExistence(timeout: 10))
        assertPhase("Fixture OpenAI · Draft", reply: "Fixture lead draft A7", in: app)
        XCTAssertFalse(app.staticTexts["workspace.answer"].exists)
        XCTAssertFalse(app.staticTexts["Fixture OpenAI · Synthesis"].exists)
    }

    private func launchAndSend(_ scenario: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-synapse-council-ui-fixture", scenario]
        app.launch()
        let collective = app.tabBars.buttons["Collective"]
        XCTAssertTrue(collective.waitForExistence(timeout: 10))
        collective.tap()
        XCTAssertTrue(app.staticTexts["Fixture OpenAI"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Fixture Anthropic"].exists)
        app.tabBars.buttons["Workspace"].tap()
        XCTAssertTrue(app.buttons["2 selected"].waitForExistence(timeout: 5))
        let composer = app.descendants(matching: .any).matching(identifier: "workspace.composer").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText("Test this exchange.")
        app.buttons["workspace.send"].tap()
        return app
    }

    private func expandActivity(in app: XCUIApplication) {
        let label = NSPredicate(format: "label BEGINSWITH %@", "Collective activity")
        let disclosure = app.buttons.matching(label).firstMatch
        if disclosure.waitForExistence(timeout: 4) {
            disclosure.tap()
        } else {
            let title = app.staticTexts.matching(label).firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 10))
            title.tap()
        }
    }

    private func assertPhase(_ heading: String, reply: String, in app: XCUIApplication) {
        reveal(app.staticTexts[heading].firstMatch, in: app)
        reveal(app.staticTexts[reply].firstMatch, in: app)
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        if element.waitForExistence(timeout: 2), element.isHittable { return }
        // The transcript is lazy and may initially be scrolled to its last row.
        let transcript = app.scrollViews.firstMatch
        for _ in 0..<2 {
            transcript.swipeDown()
            if element.exists && element.isHittable { return }
        }
        for _ in 0..<3 {
            transcript.swipeUp()
            if element.exists && element.isHittable { return }
        }
        XCTAssertTrue(element.exists && element.isHittable, "Expected visible Council transcript element: \(element)")
    }
}
