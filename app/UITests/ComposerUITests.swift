import XCTest

/// The composer on Home, in a space and in a session: one docked in the tab bar at rest, one above the keyboard
/// while writing, the session's own in a chat, and every session's draft kept when leaving and coming back.
final class ComposerUITests: XCTestCase {
    @MainActor
    func testComposerPlacesAndDrafts() throws {
        continueAfterFailure = false
        guard let link = ProcessInfo.processInfo.environment["ROAM_LINK"] else { throw XCTSkip("no ROAM_LINK") }
        let app = XCUIApplication()
        app.launchEnvironment["ROAM_LINK"] = link
        app.launch()

        // Other hosts may be signed in on this simulator: pick ours on the Hosts tab, scrolling to it.
        let port = URL(string: link)?.port.map(String.init) ?? ""
        if !app.buttons["Ask Pi"].waitForExistence(timeout: 10) {
            let hostsTab = app.tabBars.buttons["Hosts"]
            if hostsTab.waitForExistence(timeout: 15) {
                hostsTab.tap()
                let hostRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", port)).firstMatch
                for _ in 0..<5 where !hostRow.exists { app.swipeUp() }
                if hostRow.exists { hostRow.tap() }
            }
        }

        // Home, at rest: the dock in the tab bar.
        let dock = app.buttons["Ask Pi"]
        XCTAssertTrue(dock.waitForExistence(timeout: 60))
        shot("01-home-dock")

        // Scrolling down collapses the tab bar; the dock goes beside the one tab left.
        app.swipeUp()
        shot("02-home-scrolled")
        app.swipeDown()

        // The editor opens above the keyboard; sending starts a session.
        dock.tap()
        let ask = field(app, "Ask Pi")
        XCTAssertTrue(ask.waitForExistence(timeout: 10))
        ask.typeText("Hello from the dock")
        shot("03-home-editor")
        // The keyboard goes with a scroll; the editor keeps what is written.
        app.swipeDown()
        shot("03b-editor-no-keyboard")
        app.buttons["Send"].tap()
        XCTAssertTrue(app.navigationBars["Hello from the dock"].waitForExistence(timeout: 60))
        shot("04-new-session")
        back(app)
        XCTAssertTrue(dock.waitForExistence(timeout: 15))
        shot("05-home-after-back")

        // A session from Home: its composer is there to write in at once, and its draft stays when leaving.
        let session = app.staticTexts["Compare three shop systems"]
        XCTAssertTrue(session.waitForExistence(timeout: 15))
        session.tap()
        let message = field(app, "Message Pi")
        XCTAssertTrue(message.waitForExistence(timeout: 15))
        shot("05b-session-rest")
        message.tap()
        message.typeText("A draft for later")
        shot("06-session-typed")
        back(app)
        XCTAssertTrue(session.waitForExistence(timeout: 15))
        session.tap()
        // With words kept the field shows them instead of its prompt.
        let again = app.textFields.matching(NSPredicate(format: "value == %@", "A draft for later")).firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 15))
        shot("07-session-reentered")
        back(app)

        // A space: its own dock, its editor, and a session started from it.
        let garden = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Garden, '")).firstMatch
        for _ in 0..<4 where !garden.exists { app.swipeUp() }
        XCTAssertTrue(garden.waitForExistence(timeout: 10))
        garden.tap()
        let inGarden = app.buttons["Ask Pi in Garden"]
        XCTAssertTrue(inGarden.waitForExistence(timeout: 10))
        shot("08-space-dock")
        inGarden.tap()
        let gardenField = field(app, "Ask Pi in Garden")
        XCTAssertTrue(gardenField.waitForExistence(timeout: 10))
        gardenField.typeText("Draw the path")
        shot("09-space-editor")
        app.buttons["Send"].tap()
        XCTAssertTrue(app.navigationBars["Draw the path"].waitForExistence(timeout: 60))
        back(app)
        XCTAssertTrue(inGarden.waitForExistence(timeout: 15))
        shot("10-space-after-back")
        back(app)
    }

    @MainActor
    private func field(_ app: XCUIApplication, _ prompt: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == %@", prompt)).firstMatch
    }

    @MainActor
    private func back(_ app: XCUIApplication) {
        let button = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
    }

    /// Saves each state beside the test results and in the runner's documents, for a look on this machine.
    @MainActor
    private func shot(_ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let screen = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screen)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? screen.pngRepresentation.write(to: dir.appendingPathComponent("\(name).png"))
    }
}
