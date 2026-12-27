import XCTest

/// Pim on the web in the iPhone's own Safari, and on the home screen: put there, signed in with the copied link, used.
final class WebUITests: XCTestCase {
    @MainActor
    func testHomeScreen() throws {
        continueAfterFailure = false
        let (web, icon) = try putOnHomeScreen()
        snap("w7-app")
        let field = web.textViews.firstMatch
        field.tap()
        Thread.sleep(forTimeInterval: 2)
        snap("w8-keyboard")
        field.typeText("What is next?")
        web.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(web.staticTexts["Order of work"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1)
        snap("w9-session")
        web.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(web.staticTexts["Spaces"].waitForExistence(timeout: 5))
        web.terminate()
        icon.tap()
        XCTAssertTrue(web.staticTexts["Spaces"].waitForExistence(timeout: 15))
        snap("w10-again")
    }
}

extension XCTestCase {
    /// Opens Pim in Safari, puts it on the home screen, and signs in there with the copied link.
    @MainActor
    func putOnHomeScreen() throws -> (app: XCUIApplication, icon: XCUIElement) {
        guard let link = ProcessInfo.processInfo.environment["ROAM_LINK"], let origin = link.components(separatedBy: "/_pi-roam").first else { throw XCTSkip("no ROAM_LINK") }
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        safari.launch()
        for name in ["Continue", "Not Now", "Skip"] where safari.buttons[name].waitForExistence(timeout: 1) { safari.buttons[name].tap() }
        visit(safari, link)
        Thread.sleep(forTimeInterval: 5)
        visit(safari, "\(origin)/?app=khosla.ios.app")
        XCTAssertTrue(safari.webViews.staticTexts["Needs you"].waitForExistence(timeout: 30))
        snap("w1-safari")
        visit(safari, "\(origin)/x/khosla.ios/phone")
        let copy = safari.webViews.buttons["Copy sign-in"]
        XCTAssertTrue(copy.waitForExistence(timeout: 15))
        copy.tap()
        XCTAssertTrue(safari.webViews.staticTexts["Copied. Now add Pim to your home screen."].waitForExistence(timeout: 10))
        snap("w2-phone-page")
        // Share, Add to Home Screen, Add.
        if !safari.buttons["ShareButton"].exists, safari.buttons["MoreMenuButton"].exists { safari.buttons["MoreMenuButton"].tap() }
        let share = safari.buttons.matching(NSPredicate(format: "identifier == 'ShareButton' OR label == 'Share'")).firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 5)); share.tap()
        Thread.sleep(forTimeInterval: 2)
        let add = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'Add to Home Screen'")).firstMatch
        for _ in 0..<5 where !add.isHittable { 
            let more = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'View More'")).firstMatch
            if more.exists, more.isHittable { more.tap() } else { safari.swipeUp() }
            Thread.sleep(forTimeInterval: 1)
        }
        snap("w3-share")
        add.tap()
        // Tapped where it is, through the home screen: asked for through Safari, the test sometimes waits for its sheet
        // to settle for good.
        Thread.sleep(forTimeInterval: 7)
        snap("w4-add")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.115)).tap()
        Thread.sleep(forTimeInterval: 2)
        let icon = springboard.icons["Pim"].firstMatch
        if !icon.waitForExistence(timeout: 5) { XCUIDevice.shared.press(.home); _ = icon.waitForExistence(timeout: 5) }
        snap("w5-home-screen")
        icon.tap()
        let web = XCUIApplication(bundleIdentifier: "com.apple.webapp")
        let paste = web.buttons["Paste sign-in"]
        XCTAssertTrue(paste.waitForExistence(timeout: 15))
        snap("w6-first")
        paste.tap()
        // The system's own bubble asks once more.
        for app in [web, springboard] { let ok = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Paste'")).firstMatch; if ok.waitForExistence(timeout: 3) { ok.tap(); break } }
        XCTAssertTrue(web.staticTexts["Needs you"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1)
        return (web, icon)
    }

    @MainActor
    func visit(_ safari: XCUIApplication, _ address: String) {
        safari.open(URL(string: address)!)
        Thread.sleep(forTimeInterval: 1)
    }

    @MainActor
    func snap(_ name: String) {
        let it = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        it.name = name
        it.lifetime = .keepAlways
        add(it)
    }
}
