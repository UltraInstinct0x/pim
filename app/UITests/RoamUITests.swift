import XCTest

/// Walks the app against a running Pi. The link comes from `TEST_RUNNER_ROAM_LINK`; without one it is skipped.
/// The Pi needs a project "Garden" with a session "Plan the raised beds" (see README, "Test").
final class RoamUITests: XCTestCase {
    @MainActor
    func testReadsAndWritesSessions() throws {
        continueAfterFailure = false
        guard let link = ProcessInfo.processInfo.environment["ROAM_LINK"] else { throw XCTSkip("no ROAM_LINK") }
        let app = XCUIApplication()
        app.launch()
        if !app.textFields["Sign-in link"].waitForExistence(timeout: 3) {
            app.buttons["Account"].tap()
            app.buttons["Sign out"].firstMatch.tap()
            // The dialog's button: the row of the same name is covered by it.
            XCTAssertTrue(app.staticTexts["Sign out of this Pi?"].waitForExistence(timeout: 3))
            app.buttons.matching(identifier: "Sign out").allElementsBoundByIndex.first { $0.isHittable }!.tap()
        }
        let field = app.textFields["Sign-in link"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        shot("1-sign-in")
        field.tap()
        field.typeText("https://example.com/\n")
        XCTAssertTrue(app.staticTexts["That isn’t a Pi sign-in link."].waitForExistence(timeout: 5))
        field.tap()
        field.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        field.typeText(XCUIKeyboardKey.delete.rawValue + link + "\n")

        XCTAssertTrue(app.staticTexts["All sessions"].waitForExistence(timeout: 15))
        shot("2-home")

        app.staticTexts["All sessions"].tap()
        let garden = app.buttons.matching(NSPredicate(format: "label == 'Garden'")).firstMatch
        XCTAssertTrue(garden.waitForExistence(timeout: 5))
        garden.tap()
        shot("3-sessions")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Plan the raised beds'")).firstMatch.tap()

        let composer = app.textViews["Message Pi"].exists ? app.textViews["Message Pi"] : app.textFields["Message Pi"]
        XCTAssertTrue(composer.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Order of work"].waitForExistence(timeout: 10))
        shot("4-session")
        composer.tap()
        composer.typeText("Yes, order it")
        shot("4b-ready")
        app.buttons["Send"].tap()
        allowNotifications()
        XCTAssertTrue(app.staticTexts["Yes, order it"].waitForExistence(timeout: 10))
        shot("5-sent")

        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        let ask = app.textViews["Ask Pi"].exists ? app.textViews["Ask Pi"] : app.textFields["Ask Pi"]
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        app.buttons["Model"].tap()
        let next = app.buttons["faux-thinking"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        next.tap()
        app.buttons["Done"].tap()
        shot("2b-new-model")
        ask.tap()
        ask.typeText("Draw the path")
        app.buttons["Send"].tap()
        allowNotifications()
        XCTAssertTrue(app.staticTexts["Draw the path"].firstMatch.waitForExistence(timeout: 20))
        // It runs on the model picked before it started.
        let runsOn = app.buttons.matching(NSPredicate(format: "label == 'Model' AND value == 'faux-thinking'")).firstMatch
        XCTAssertTrue(runsOn.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Order of work"].waitForExistence(timeout: 20))
        app.navigationBars.buttons.firstMatch.tap()

        // A step checked off on Today is checked in the goal's document.
        let timber = app.buttons["Order the timber"].firstMatch
        XCTAssertTrue(timber.waitForExistence(timeout: 10))
        timber.tap()
        XCTAssertTrue(app.staticTexts["Pick larch or oak"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Goals"].tap()
        shot("6-goals")
        app.staticTexts["Raised beds"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["2 of 4 done"].waitForExistence(timeout: 10))
        shot("7-goal")
        app.buttons["Order the timber"].tap()
        XCTAssertTrue(app.staticTexts["1 of 4 done"].waitForExistence(timeout: 10))
        app.buttons["Talk to Pi about this"].tap()
        XCTAssertTrue(app.textViews["Message Pi"].waitForExistence(timeout: 10) || app.textFields["Message Pi"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()

        app.tabBars.buttons["Spaces"].tap()
        XCTAssertTrue(app.staticTexts["Garden"].firstMatch.waitForExistence(timeout: 5))
        shot("8-spaces")
        app.staticTexts["Garden"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["What grows where"].waitForExistence(timeout: 5))
        shot("9-space")

        app.staticTexts["Order seeds for spring"].tap()
        app.buttons["Session"].tap()
        shot("10-menu")
        app.buttons["Rename"].tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Order seeds for spring")
        name.typeText(" and summer")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Order seeds for spring and summer"].waitForExistence(timeout: 25))
        app.buttons["Session"].tap()
        app.buttons["Pin"].tap()
        app.buttons["Session"].tap()
        XCTAssertTrue(app.buttons["Unpin"].waitForExistence(timeout: 10))
        app.buttons.matching(identifier: "Model").allElementsBoundByIndex.first { $0.isHittable }!.tap()
        XCTAssertTrue(app.navigationBars["Model"].waitForExistence(timeout: 5))
        let thinker = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'thinking'")).firstMatch
        XCTAssertTrue(thinker.waitForExistence(timeout: 10))
        thinker.tap()
        shot("11-model")
        app.buttons["Done"].tap()
        XCTAssertTrue(runsOn.waitForExistence(timeout: 10))
        shot("11b-session-model")
        app.buttons["Session"].tap()
        app.buttons["Archive"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.staticTexts["All sessions"].tap()
        app.buttons["Archived"].tap()
        XCTAssertTrue(app.staticTexts["Order seeds for spring and summer"].waitForExistence(timeout: 10))
        app.buttons["Restore"].tap()
        XCTAssertTrue(app.staticTexts["Nothing archived"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Pinned"].waitForExistence(timeout: 10))
        shot("12-pinned")
    }

    /// The system's question, asked once after the first message.
    @MainActor
    private func allowNotifications() {
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
    }

    @MainActor
    private func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
