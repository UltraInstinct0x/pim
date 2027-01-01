import XCTest

/// Sends a picture from the photo library, in a session and with a new one. Needs a Pi and a sign-in as `RoamUITests`,
/// and a picture in the library (`xcrun simctl addmedia`).
final class AttachmentUITests: XCTestCase {
    @MainActor
    func testSendsPictures() throws {
        continueAfterFailure = false
        guard let link = ProcessInfo.processInfo.environment["ROAM_LINK"] else { throw XCTSkip("no ROAM_LINK") }
        let app = XCUIApplication()
        app.launchEnvironment["ROAM_LINK"] = link
        app.launch()
        XCTAssertTrue(app.staticTexts["Spaces"].waitForExistence(timeout: 20))
        pickPicture(app)
        shot("a1-picked")
        // A picture at rest opens the editor; its field is ready for the words.
        let ask = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue IN %@", ["Ask Pi", "Ask your chief"])).firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 10))
        ask.tap()
        ask.typeText("This card is cut off")
        let send = app.buttons["Send"]
        XCTAssertTrue(send.waitForExistence(timeout: 10))
        send.tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        let sent = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Picture Photo'"))
        XCTAssertTrue(sent.firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["This card is cut off"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Order of work"].waitForExistence(timeout: 20))
        shot("a2-sent")
        XCTAssertTrue(app.navigationBars["This card is cut off"].exists)
        sent.firstMatch.tap()
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 5))
        shot("a3-open")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Close"].waitForNonExistence(timeout: 5))

        // A picture alone is a message too.
        pickPicture(app)
        XCTAssertTrue(app.buttons["Send"].waitForExistence(timeout: 10))
        app.buttons["Send"].tap()
        let both = NSPredicate(format: "count >= 2")
        wait(for: [XCTNSPredicateExpectation(predicate: both, object: sent)], timeout: 20)
        XCTAssertFalse(app.staticTexts["Pi couldn’t open this file."].exists)
        shot("a4-second")
    }

    @MainActor
    private func pickPicture(_ app: XCUIApplication) {
        app.buttons["Attach"].tap()
        app.buttons["Photos"].tap()
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo,' OR label BEGINSWITH 'Screenshot,'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 1)
        // The picker runs outside the app, its pictures not hittable: tapped where they are.
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        for name in ["Add", "Done"] where app.buttons[name].waitForExistence(timeout: 2) { app.buttons[name].tap(); break }
        let picked = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove Photo'")).firstMatch
        XCTAssertTrue(picked.waitForExistence(timeout: 15))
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
