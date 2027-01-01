import XCTest

/// Takes the README's pictures and walks through its film against `pictures/showcase.ts`.
final class PicturesUITests: XCTestCase {
    @MainActor
    func testPictures() throws {
        let app = try launch()
        shot("home")
        app.staticTexts["Speed up the photo pages"].firstMatch.tap()
        openAgents(app)
        shot("agents")
        app.buttons["Done"].tap()
        back(app)
        app.swipeUp()
        shot("spaces")
        app.tabBars.buttons["Goals"].tap()
        app.staticTexts["Raised beds"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["2 of 6 done"].waitForExistence(timeout: 10))
        shot("goal")
        back(app)
        app.tabBars.buttons["All"].tap()
        app.buttons["Select"].tap()
        app.staticTexts["Plan the raised beds"].firstMatch.tap()
        app.staticTexts["Rules for choosing books"].firstMatch.tap()
        shot("select")
        app.buttons["Done"].tap()
        app.tabBars.buttons["Home"].tap()
        askChief(app)
        shot("chief")
    }

    @MainActor
    func testFilm() throws {
        let app = try launch()
        rest(2.5)
        app.buttons["Flat in Alfama, 118 € a night"].tap()
        XCTAssertTrue(app.staticTexts[question].waitForNonExistence(timeout: 10))
        rest(1.5)
        app.staticTexts["Speed up the photo pages"].firstMatch.tap()
        rest(1)
        openAgents(app)
        rest(2)
        app.buttons["Done"].tap()
        rest(0.5)
        back(app)
        rest(0.8)
        app.swipeUp()
        rest(1.8)
        askChief(app)
        rest(3)
    }

    private let question = "Which place should I hold for four nights?"

    @MainActor
    private func launch() throws -> XCUIApplication {
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        guard environment["ROAM_PICTURES"] != nil else { throw XCTSkip("no ROAM_PICTURES") }
        let app = XCUIApplication()
        app.launchEnvironment["ROAM_LINK"] = environment["ROAM_LINK"]
        app.launch()
        XCTAssertTrue(app.staticTexts[question].waitForExistence(timeout: 25))
        return app
    }

    @MainActor
    private func openAgents(_ app: XCUIApplication) {
        let bar = app.buttons.matching(NSPredicate(format: "label CONTAINS '3 agents'")).firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        bar.tap()
    }

    @MainActor
    private func askChief(_ app: XCUIApplication) {
        // At rest the home composer is a dock named with its prompt; tapping it opens the field above the keyboard.
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Ask your chief'")).firstMatch
        if !field.waitForExistence(timeout: 2) {
            let dock = app.buttons.matching(NSPredicate(format: "label == 'Ask your chief'")).firstMatch
            if dock.waitForExistence(timeout: 5) { dock.tap() }
        }
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        rest(0.6)
        field.typeText("How is everything?")
        rest(0.7)
        app.buttons["Send"].tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        XCTAssertTrue(app.staticTexts["Three things are moving."].waitForExistence(timeout: 20))
    }

    @MainActor
    private func back(_ app: XCUIApplication) { app.navigationBars.buttons.firstMatch.tap() }

    private func rest(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    @MainActor
    private func shot(_ name: String) {
        rest(1.2)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
