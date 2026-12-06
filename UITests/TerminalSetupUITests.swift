import XCTest

final class TerminalSetupUITests: XCTestCase {
    func testSSHSetupChecksFormatWithoutConnecting() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        let providers = app.tabBars.buttons["Providers"]
        XCTAssertTrue(providers.waitForExistence(timeout: 10))
        providers.tap()
        let setup = app.buttons["terminal.setup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 5))
        setup.tap()

        XCTAssertTrue(app.navigationBars["SSH setup preview"].waitForExistence(timeout: 5))
        let host = app.textFields["terminal.host"]
        XCTAssertTrue(host.waitForExistence(timeout: 5))
        host.tap()
        host.typeText("DEV.example")
        // Drag the form far enough to expose the action and dismiss the keyboard.
        app.swipeUp()
        let validate = app.buttons["terminal.validate"]
        XCTAssertTrue(validate.waitForExistence(timeout: 5))
        validate.tap()
        let invalid = app.staticTexts["terminal.invalid"]
        XCTAssertTrue(invalid.waitForExistence(timeout: 5))
        XCTAssertTrue(invalid.label.contains("OpenSSH SHA256"))

        let fingerprint = app.textFields["terminal.fingerprint"]
        fingerprint.tap()
        // Public, offline Ed25519 fixture, not a real host's pin.
        fingerprint.typeText("SHA256:ZkAslGjFiUHdGf/WUL8rQvkib4PTvQatUV0OUQSncCA")
        app.swipeUp()
        validate.tap()
        XCTAssertTrue(app.staticTexts["terminal.valid"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["dev.example:22 · SHA-256 fingerprint"].exists)
        XCTAssertTrue(app.staticTexts["Nothing was saved. The server’s identity was not checked."].exists)
        XCTAssertFalse(invalid.exists)
    }
}
