import XCTest

/// Takes the README's pictures of Pim on the web, and walks through its film, against `pictures/showcase.ts`.
/// Writes when the film begins and ends to the file `ROAM_TIMES`, for `pictures/make-web.sh` to cut by.
final class WebPicturesUITests: XCTestCase {
    private let question = "Which place should I hold for four nights?"

    @MainActor
    func testPictures() throws {
        let app = try open()
        picture("home")
        tapRow(app, "Speed up the photo pages")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Phone layout'")).firstMatch.waitForExistence(timeout: 10))
        picture("session")
        back(app)
        app.swipeUp()
        picture("spaces")
        tab(app, "Goals")
        tapRow(app, "Raised beds")
        XCTAssertTrue(app.staticTexts["2 of 6 done"].waitForExistence(timeout: 10))
        picture("goal")
        back(app)
        tab(app, "Home")
        askChief(app)
        picture("chief")
        back(app)
        tab(app, "All")
        app.buttons["Select"].firstMatch.tap()
        tapRow(app, "Plan the raised beds")
        tapRow(app, "Rules for choosing books")
        picture("select")
    }

    @MainActor
    func testFilm() throws {
        let app = try open()
        app.terminate()
        XCUIDevice.shared.press(.home)
        rest(2)
        mark()
        rest(1)
        XCUIApplication(bundleIdentifier: "com.apple.springboard").icons["Pim"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts[question].waitForExistence(timeout: 20))
        rest(2.2)
        app.buttons["Flat in Alfama, 118 € a night"].tap()
        XCTAssertTrue(app.staticTexts[question].waitForNonExistence(timeout: 10))
        rest(1.5)
        tapRow(app, "Speed up the photo pages")
        rest(2.5)
        back(app)
        rest(0.8)
        tab(app, "Goals")
        rest(1)
        tapRow(app, "Raised beds")
        XCTAssertTrue(app.staticTexts["2 of 6 done"].waitForExistence(timeout: 10))
        rest(1.2)
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Order the timber'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["3 of 6 done"].waitForExistence(timeout: 10))
        rest(1.5)
        back(app)
        rest(0.6)
        tab(app, "Home")
        rest(1)
        askChief(app)
        rest(3)
        mark()
    }

    @MainActor
    private func open() throws -> XCUIApplication {
        continueAfterFailure = false
        guard ProcessInfo.processInfo.environment["ROAM_WEB_PICTURES"] != nil else { throw XCTSkip("no ROAM_WEB_PICTURES") }
        let (app, _) = try putOnHomeScreen()
        XCTAssertTrue(app.staticTexts[question].waitForExistence(timeout: 20))
        return app
    }

    @MainActor
    private func tapRow(_ app: XCUIApplication, _ name: String) {
        let row = app.links.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
    }

    @MainActor
    private func tab(_ app: XCUIApplication, _ name: String) {
        app.links.matching(NSPredicate(format: "label ENDSWITH %@", name)).firstMatch.tap()
    }

    @MainActor
    private func back(_ app: XCUIApplication) {
        app.buttons["Back"].firstMatch.tap()
        rest(0.4)
    }

    @MainActor
    private func askChief(_ app: XCUIApplication) {
        let field = app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        rest(0.8)
        for letter in "How is everything?" { field.typeText(String(letter)) }
        rest(0.7)
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Three things are moving."].waitForExistence(timeout: 20))
    }

    private func rest(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    private func mark() {
        guard let path = ProcessInfo.processInfo.environment["ROAM_TIMES"] else { return }
        let before = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        try? "\(before)\(Date().timeIntervalSince1970)\n".write(toFile: path, atomically: true, encoding: .utf8)
    }

    @MainActor
    private func picture(_ name: String) {
        rest(1.2)
        snap(name)
    }
}
