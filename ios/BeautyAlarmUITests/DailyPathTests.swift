import XCTest

/// Drives the real app: create a routine, tick it off, take it back.
final class DailyPathTests: XCTestCase {
    func testCreateCompleteAndUndo() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-inMemoryStore"]
        app.launch()

        app.buttons["Add a routine"].tap()
        let name = app.textFields["Routine name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        name.typeText("Evening care")
        let product = app.textFields["New product"]
        product.tap()
        product.typeText("Serum")
        app.buttons["Add Serum"].tap()
        snapshot("Editor")
        app.buttons["Save"].tap()

        let done = app.buttons["Mark Evening care done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(done.frame.height, 44)
        XCTAssertTrue(app.staticTexts["Serum"].exists)
        snapshot("Today")
        done.tap()

        let summary = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS 'All done for today'")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        XCTAssertTrue(summary.label.contains("1 day in a row"), summary.label)
        snapshot("Finished")

        app.tabBars.buttons["Progress"].tap()
        XCTAssertTrue(app.staticTexts["Tap a day for details."].waitForExistence(timeout: 10))
        snapshot("Progress")
        app.tabBars.buttons["Routines"].tap()
        XCTAssertTrue(app.buttons["Add routine"].waitForExistence(timeout: 10))
        snapshot("Routines")
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Serum"].waitForExistence(timeout: 10))
        snapshot("Settings")

        app.tabBars.buttons["Today"].tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS '1 done today'")).firstMatch.tap()
        let undo = app.buttons["Undo Evening care"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        undo.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 10))
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
