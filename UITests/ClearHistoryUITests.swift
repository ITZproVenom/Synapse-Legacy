import XCTest

final class ClearHistoryUITests: XCTestCase {
    func testCancelKeepsConversationAndConfirmClearsIt() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-synapse-calculator-ui-fixture"]
        app.launch()

        let marker = "Clear conversation fixture marker."
        let composer = app.descendants(matching: .any).matching(identifier: "workspace.composer").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText(marker)
        app.buttons["workspace.send"].tap()

        let prompt = app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ AND label == %@", "workspace.prompt", marker
        )).firstMatch
        let reply = app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ AND label == %@", "workspace.answer", "Fixture text-only answer"
        )).firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 10))
        XCTAssertTrue(prompt.exists)

        let clear = app.buttons["workspace.clearConversation"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: clear)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        clear.tap()

        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()
        XCTAssertTrue(prompt.exists)
        XCTAssertTrue(reply.exists)

        clear.tap()
        let confirm = app.buttons.matching(NSPredicate(
            format: "label == %@ AND identifier != %@", "Clear conversation", "workspace.clearConversation"
        )).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()

        XCTAssertTrue(app.staticTexts["Start a task"].waitForExistence(timeout: 5))
        XCTAssertFalse(prompt.exists)
        XCTAssertFalse(reply.exists)
        XCTAssertFalse(clear.isEnabled)
    }
}
