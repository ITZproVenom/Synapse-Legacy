import XCTest

final class CouncilExchangeUITests: XCTestCase {
    func testSendingDetailsListsActualRecipientsWithoutSending() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-synapse-council-ui-fixture", "success"]
        app.launch()

        let details = app.buttons["workspace.sendDetails"]
        XCTAssertTrue(details.waitForExistence(timeout: 10))
        details.tap()
        let sheet = app.navigationBars["Sending details"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))

        // SwiftUI combines each recipient row for accessibility.
        func visibleText(_ text: String) -> XCUIElement {
            app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@", text)
            ).firstMatch
        }
        let leadName = visibleText("Fixture OpenAI")
        let leadHost = visibleText("lead.invalid")
        let specialistName = visibleText("Fixture Anthropic")
        let specialistHost = visibleText("specialist.invalid")
        XCTAssertTrue(leadHost.waitForExistence(timeout: 5))
        XCTAssertTrue(specialistHost.waitForExistence(timeout: 5))
        XCTAssertTrue(leadName.exists)
        XCTAssertTrue(specialistName.exists)

        sheet.buttons["Done"].tap()
        let mode = app.buttons["Mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        mode.tap()
        let solo = app.buttons["Solo"]
        XCTAssertTrue(solo.waitForExistence(timeout: 5))
        solo.tap()
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        details.tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(leadHost.waitForExistence(timeout: 5))
        XCTAssertTrue(leadName.exists)
        XCTAssertFalse(specialistName.exists)
        XCTAssertFalse(specialistHost.exists)
        XCTAssertFalse(app.staticTexts["workspace.answer"].exists)
    }

    func testWorkspaceCanSendWithKeyboardOpenAndDismissesItAfterward() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-synapse-council-ui-fixture", "success"]
        app.launch()

        let details = app.buttons["workspace.sendDetails"]
        XCTAssertTrue(details.waitForExistence(timeout: 10))
        XCTAssertTrue(details.isHittable)
        details.tap()
        let sheet = app.navigationBars["Sending details"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        sheet.buttons["Done"].tap()

        let composer = app.descendants(matching: .any).matching(identifier: "workspace.composer").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        XCTAssertTrue(composer.isHittable)
        composer.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "This check requires the simulator software keyboard.")
        let prompt = "Test keyboard reachability."
        composer.typeText(prompt)
        let send = app.buttons["workspace.send"]
        XCTAssertTrue(send.isEnabled)
        XCTAssertTrue(send.isHittable, "Send must remain reachable while the keyboard is open.")
        capture("Workspace composer with keyboard open", in: app)
        send.tap()

        let submitted = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND label == %@", "workspace.prompt", prompt)
        ).firstMatch
        XCTAssertTrue(submitted.waitForExistence(timeout: 10))
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: keyboard)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
    }

    func testTwoProvidersExchangeDraftAndReview() {
        let app = launchAndSend("success", captureAppearance: true)
        let answer = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND label == %@", "workspace.answer", "Fixture synthesis AB9")
        ).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 15), "The lead must receive the specialist’s review to synthesize.")

        XCTAssertTrue(app.buttons["workspace.copyAnswer"].exists, "The synthesized reply offers an accessible copy action")
        capture("Workspace after synthesis", in: app)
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

    private func capture(_ name: String, in app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func launchAndSend(_ scenario: String, captureAppearance: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-synapse-council-ui-fixture", scenario]
        app.launch()
        let collective = app.tabBars.buttons["Collective"]
        XCTAssertTrue(collective.waitForExistence(timeout: 10))
        collective.tap()
        XCTAssertTrue(app.staticTexts["Fixture OpenAI"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Fixture Anthropic"].exists)
        if captureAppearance { capture("Collective with two models", in: app) }
        app.tabBars.buttons["Workspace"].tap()
        XCTAssertTrue(app.buttons["2 selected"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Start a task"].exists)
        XCTAssertFalse(app.buttons["Choose models"].exists)
        let plannedLead = app.descendants(matching: .any).matching(identifier: "workspace.teamMember.0").firstMatch
        let plannedSpecialist = app.descendants(matching: .any).matching(identifier: "workspace.teamMember.1").firstMatch
        XCTAssertTrue(plannedLead.waitForExistence(timeout: 5))
        XCTAssertTrue(plannedLead.label.contains("Fixture OpenAI"))
        XCTAssertTrue(plannedSpecialist.waitForExistence(timeout: 5))
        XCTAssertTrue(plannedSpecialist.label.contains("Fixture Anthropic"))
        if captureAppearance { capture("Workspace ready for a task", in: app) }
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
