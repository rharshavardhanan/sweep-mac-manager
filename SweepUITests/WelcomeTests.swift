import XCTest

/// The first-run welcome, step by step with the keyboard, ending where it promises: a Smart Care scan, of a fixture
/// home. Needs an unlocked screen.
final class WelcomeTests: XCTestCase {
    @MainActor func testWelcomeRunsToSmartCare() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SweepWelcome", "hello", "-SweepFixtureHome", "YES"]
        app.launch()

        XCTAssert(app.buttons["Get Started"].waitForExistence(timeout: 15), "the welcome didn't open")
        app.typeKey(.return, modifierFlags: [])
        XCTAssert(app.buttons["Continue"].waitForExistence(timeout: 5), "Your Mac didn't follow Hello")
        app.typeKey(.return, modifierFlags: [])
        // Full Disk Access shows only while access is off; with it on, the welcome goes straight to the card.
        if app.buttons["Not Now"].waitForExistence(timeout: 3) {
            app.buttons["Not Now"].click()
        }
        XCTAssert(app.buttons["Run Smart Care"].waitForExistence(timeout: 5), "the Ready card didn't appear")
        XCTAssert(app.buttons["Explore on My Own"].exists)
        app.typeKey(.return, modifierFlags: [])

        XCTAssert(app.windows.firstMatch.staticTexts["Smart Care"].waitForExistence(timeout: 10)
                  || app.windows.firstMatch.title == "Smart Care", "Run Smart Care didn't open Smart Care")
        XCTAssertFalse(app.buttons["Get Started"].exists, "the welcome is still showing")
        app.terminate()
    }
}
