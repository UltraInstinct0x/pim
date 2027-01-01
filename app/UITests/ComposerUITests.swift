import XCTest

/// The composer on Home, in a space and in a session: one docked in the tab bar at rest, one above the keyboard
/// while writing, the session's own in a chat, and every session's draft kept when leaving and coming back, and
/// across a start of the app.
final class ComposerUITests: XCTestCase {
    /// Home's prompt: the chief's where one is made, Pi's where none is yet.
    private let homePrompts = ["Ask Pi", "Ask your chief"]

    @MainActor
    func testComposerPlacesAndDrafts() throws {
        continueAfterFailure = false
        guard let link = ProcessInfo.processInfo.environment["ROAM_LINK"] else { throw XCTSkip("no ROAM_LINK") }
        let app = launch(link)
        let homeDock = reachHome(app, link)
        shot("01-home-dock")

        // Scrolling down collapses the tab bar; the dock goes beside the one tab left.
        app.swipeUp()
        shot("02-home-scrolled")
        app.swipeDown()

        // The editor opens above the keyboard; sending starts a session (or writes to the chief).
        homeDock.tap()
        let ask = field(app, homePrompts)
        ask.tap()
        ask.typeText("Hello from the dock")
        shot("03-home-editor")
        // The keyboard goes with a scroll; the editor keeps what is written.
        app.swipeDown()
        shot("03b-editor-no-keyboard")
        app.buttons["Send"].tap()
        let sent = app.navigationBars.matching(NSPredicate(format: "identifier IN %@", ["Hello from the dock", "Chief"])).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 60))
        shot("04-new-session")
        back(app)
        _ = dock(app, homePrompts, timeout: 15)
        shot("05-home-after-back")

        // A session from Home: its composer is there to write in at once, and its draft stays when leaving.
        let session = app.staticTexts["Compare three shop systems"]
        XCTAssertTrue(session.waitForExistence(timeout: 15))
        session.tap()
        let message = field(app, ["Message Pi"], timeout: 15)
        shot("05b-session-rest")
        message.tap()
        clear(message)
        message.typeText("A draft for later")
        shot("06-session-typed")
        back(app)
        XCTAssertTrue(session.waitForExistence(timeout: 15))
        session.tap()
        // With words kept the field shows them instead of its prompt.
        let again = value(app, "A draft for later")
        XCTAssertTrue(again.waitForExistence(timeout: 15))
        shot("07-session-reentered")
        back(app)

        // A space: its own dock, its editor, and a session started from it.
        let garden = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Garden, '")).firstMatch
        for _ in 0..<4 where !garden.exists { app.swipeUp() }
        XCTAssertTrue(garden.waitForExistence(timeout: 10))
        garden.tap()
        let inGarden = dock(app, ["Ask Pi in Garden"], timeout: 10)
        shot("08-space-dock")
        inGarden.tap()
        let gardenField = field(app, ["Ask Pi in Garden"])
        gardenField.tap()
        gardenField.typeText("Draw the path")
        shot("09-space-editor")
        app.buttons["Send"].tap()
        XCTAssertTrue(app.navigationBars["Draw the path"].waitForExistence(timeout: 60))
        back(app)
        _ = dock(app, ["Ask Pi in Garden"], timeout: 15)
        shot("10-space-after-back")
        back(app)

        // Left in the background and started again: the draft comes back from the disk.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 0.5)
        app.terminate()
        let restarted = launch(link)
        _ = reachHome(restarted, link)
        let kept = restarted.staticTexts["Compare three shop systems"]
        XCTAssertTrue(kept.waitForExistence(timeout: 15))
        kept.tap()
        let restored = value(restarted, "A draft for later")
        XCTAssertTrue(restored.waitForExistence(timeout: 15))
        shot("11-draft-restored")
        // Clean up so the next run starts with a fresh session composer.
        restored.tap()
        restored.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        restored.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "A draft for later".count))
        back(restarted)
        XCUIDevice.shared.press(.home)
    }

    @MainActor
    private func launch(_ link: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["ROAM_LINK"] = link
        app.launch()
        return app
    }

    /// Other hosts may be signed in on this simulator: pick ours on the Hosts tab, scrolling to it, and return Home.
    @MainActor
    private func reachHome(_ app: XCUIApplication, _ link: String) -> XCUIElement {
        let port = URL(string: link)?.port.map(String.init) ?? ""
        if !buttons(app, homePrompts).waitForExistence(timeout: 10) {
            let hostsTab = app.tabBars.buttons["Hosts"]
            if hostsTab.waitForExistence(timeout: 15) {
                hostsTab.tap()
                let hostRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", port)).firstMatch
                for _ in 0..<5 where !hostRow.exists { app.swipeUp() }
                if hostRow.exists { hostRow.tap() }
            }
        }
        // Home, at rest: the dock in the tab bar.
        return dock(app, homePrompts, timeout: 60)
    }

    @MainActor
    private func buttons(_ app: XCUIApplication, _ labels: [String]) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
    }

    /// The dock at rest, named for its prompt: a button rather than a field.
    @MainActor
    private func dock(_ app: XCUIApplication, _ labels: [String], timeout: TimeInterval = 10) -> XCUIElement {
        let button = buttons(app, labels)
        XCTAssertTrue(button.waitForExistence(timeout: timeout), "no dock for \(labels)")
        return button
    }

    /// The field in the open composer, by its prompt; a vertical field is a text view on iOS, so any element.
    @MainActor
    private func field(_ app: XCUIApplication, _ prompts: [String], timeout: TimeInterval = 10) -> XCUIElement {
        let text = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue IN %@", prompts)).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: timeout), "no field for \(prompts)")
        return text
    }

    @MainActor
    private func value(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "value == %@", text)).firstMatch
    }

    /// Empties what an interrupted run may have left in a session's composer.
    @MainActor
    private func clear(_ field: XCUIElement) {
        guard let current = field.value as? String, current != "Message Pi", !current.isEmpty else { return }
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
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
