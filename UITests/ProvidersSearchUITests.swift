import XCTest

final class ProvidersSearchUITests: XCTestCase {
    func testSearchMatchesPresetThenRestoresCatalogWhenCleared() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let providers = app.tabBars.buttons["Providers"]
        XCTAssertTrue(providers.waitForExistence(timeout: 8))
        providers.tap()

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        if !search.isHittable { app.swipeDown() }
        search.tap()

        let match = "Ollama"
        let unmatchedSuffix = "zzzfixture"
        search.typeText(match)
        let ollama = app.buttons["preset.ollama"]
        XCTAssertTrue(ollama.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["preset.copilot"].exists)

        search.typeText(unmatchedSuffix)
        let empty = app.descendants(matching: .any).matching(identifier: "providers.noSearchResults").firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        XCTAssertFalse(ollama.exists)

        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (match + unmatchedSuffix).count))
        let connect = app.buttons["providers.connect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        XCTAssertFalse(empty.exists)
    }
}
