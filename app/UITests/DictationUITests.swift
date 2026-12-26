import XCTest

/// Dictation's own screen: it needs the microphone, so it runs only where asked (`TEST_RUNNER_ROAM_DICTATION=1`), signed in.
final class DictationUITests: XCTestCase {
    @MainActor
    func testStartsAndDiscards() throws {
        guard ProcessInfo.processInfo.environment["ROAM_DICTATION"] != nil else { throw XCTSkip("no ROAM_DICTATION") }
        let app = XCUIApplication()
        app.launch()
        app.buttons["Dictate"].tap()
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<2 where board.buttons["Allow"].waitForExistence(timeout: 4) { board.buttons["Allow"].tap() }
        XCTAssertTrue(app.buttons["Keep dictation"].waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 2)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "dictation"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["Discard dictation"].tap()
        XCTAssertTrue(app.buttons["Dictate"].waitForExistence(timeout: 5))
    }
}
