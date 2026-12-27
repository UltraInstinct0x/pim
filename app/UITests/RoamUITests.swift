import XCTest

/// Walks the app against `test/demo.ts`, whose sign-in link is in `ROAM_LINK`.
final class RoamUITests: XCTestCase {
    @MainActor
    func testStartsAndTalks() throws {
        let app = try launch()
        XCTAssertTrue(app.staticTexts["What do you want to do?"].waitForExistence(timeout: 20))
        shot("1-start")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Work'")).firstMatch.tap()
        app.buttons["Garden"].firstMatch.tap()
        let box = message(app)
        box.tap()
        box.typeText("What should I plant first?")
        shot("2-writing")
        app.buttons["Send"].tap()
        allow()
        XCTAssertTrue(app.staticTexts["Order of work"].waitForExistence(timeout: 25))
        XCTAssertTrue(app.buttons["Copy"].firstMatch.waitForExistence(timeout: 10))
        shot("3-chat")
        // The steps: a line for all, each on its own, one whole.
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Ran 2 commands'")).firstMatch.tap()
        let echo = app.buttons.matching(NSPredicate(format: "label CONTAINS 'three beds'")).firstMatch
        XCTAssertTrue(echo.waitForExistence(timeout: 5))
        shot("4-steps")
        echo.tap()
        XCTAssertTrue(app.staticTexts["Input"].waitForExistence(timeout: 10))
        shot("5-step")
        app.buttons["Close"].tap()

        // The model, in the message box.
        app.buttons["Model"].firstMatch.tap()
        let other = app.buttons["faux-thinking"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 10))
        other.tap()
        shot("6-model")
        app.buttons["Done"].tap()

        // A second message in the same session, words left unsent kept.
        let again = message(app)
        again.tap()
        again.typeText("Half a thought")
        openSidebar(app)
        app.buttons["Start"].tap()
        XCTAssertTrue(app.staticTexts["What do you want to do?"].waitForExistence(timeout: 5))
        openSidebar(app)
        shot("7-sidebar")
    }

    @MainActor
    func testSidebar() throws {
        let app = try launch()
        XCTAssertTrue(app.staticTexts["What do you want to do?"].waitForExistence(timeout: 20))
        // A swipe brings it, and takes it away.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.3)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.3)))
        XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 5))
        app.buttons["Website"].tap()
        let line = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Write the launch note'")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        shot("8-open")
        line.press(forDuration: 1)
        app.buttons["Pin"].tap()
        XCTAssertTrue(app.staticTexts["Pinned"].waitForExistence(timeout: 10))
        line.press(forDuration: 1)
        app.buttons["Rename"].tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Write the launch note")
        name.typeText(" now")
        app.alerts.buttons["Save"].tap()
        shot("9-saved")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Write the launch note now'")).firstMatch.waitForExistence(timeout: 10))
        shot("9-pinned")
        app.buttons["Search"].tap()
        app.typeText("shed")
        let shed = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Should the shed'")).firstMatch
        XCTAssertTrue(shed.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Website"].exists)
        shot("10-search")
        shed.tap()
        XCTAssertTrue(app.staticTexts["Order of work"].waitForExistence(timeout: 15))
        app.buttons["Session"].tap()
        app.buttons["Archive"].tap()
        XCTAssertTrue(app.staticTexts["What do you want to do?"].waitForExistence(timeout: 5))
        openSidebar(app)
        app.buttons["End search"].tap()
        app.buttons["Archive"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Restore"].firstMatch.waitForExistence(timeout: 10))
        shot("11-archive")
        app.buttons["Restore"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Nothing is archived."].waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Sign out"].waitForExistence(timeout: 5))
        shot("12-settings")
    }

    @MainActor
    func testQuestionsAndAgents() throws {
        let app = try launch()
        XCTAssertTrue(app.staticTexts["What do you want to do?"].waitForExistence(timeout: 20))
        openSidebar(app)
        app.buttons["Inbox"].tap()
        let choice = app.buttons["Pension Nossek, 95 €"]
        XCTAssertTrue(choice.waitForExistence(timeout: 10))
        shot("13-inbox")
        choice.tap()
        XCTAssertTrue(app.staticTexts["Nothing is waiting for you."].waitForExistence(timeout: 15))
        app.buttons["Done"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Shop'")).firstMatch.tap()
        let shop = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Compare three'")).firstMatch
        XCTAssertTrue(shop.waitForExistence(timeout: 5))
        shop.tap()
        let chip = app.buttons.matching(NSPredicate(format: "label CONTAINS '3 running'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 15))
        shot("14-working")
        chip.tap()
        let prices = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Prices'")).firstMatch
        XCTAssertTrue(prices.waitForExistence(timeout: 5))
        shot("15-subagents")
        prices.tap()
        XCTAssertTrue(app.navigationBars["Prices"].waitForExistence(timeout: 5))
        shot("16-subagent")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Done"].tap()
        app.buttons["Stop"].tap()
        XCTAssertTrue(app.buttons["Send"].waitForExistence(timeout: 20))
    }

    @MainActor
    func testSignsIn() throws {
        let app = XCUIApplication()
        app.launchEnvironment["ROAM_SIGNED_OUT"] = "1"
        app.launch()
        let field = app.textFields["Sign-in link"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        shot("0-sign-in")
        field.tap()
        field.typeText("https://example.com\n")
        XCTAssertTrue(app.staticTexts["That isn’t a Pi sign-in link."].waitForExistence(timeout: 5))
    }

    @MainActor
    private func launch() throws -> XCUIApplication {
        continueAfterFailure = false
        guard let link = ProcessInfo.processInfo.environment["ROAM_LINK"] else { throw XCTSkip("no ROAM_LINK") }
        let app = XCUIApplication()
        // The link works once: a later test goes on with the sign-in it made.
        app.launchEnvironment["ROAM_LINK"] = link
        app.launchEnvironment["ROAM_FRESH"] = "1"
        app.launch()
        return app
    }

    @MainActor
    private func message(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Message'")).firstMatch
    }

    @MainActor
    private func openSidebar(_ app: XCUIApplication) {
        app.buttons["Sidebar"].tap()
        XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.4)
    }

    @MainActor
    private func allow() {
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 4) { allow.tap() }
    }

    @MainActor
    private func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
