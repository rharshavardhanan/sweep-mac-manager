import XCTest

/// Pictures of the real Settings window (every tab) and the real menu-bar panel, light and dark, as macOS draws them
/// on screen, title bar and tab strip included. Each is kept as a test attachment; export them with
/// `xcrun xcresulttool export attachments --path <result bundle> --output-path <folder>`. Needs an unlocked screen.
final class WindowShotTests: XCTestCase {
    @MainActor func testSettingsAndMenuBarWindows() throws {
        for style in ["Light", "Dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-SweepSelect", "overview", "-SweepAppearance", style.lowercased()]
            app.launch()
            XCTAssert(app.buttons["Security"].waitForExistence(timeout: 15))

            app.typeKey(",", modifierFlags: .command)
            let settings = app.windows["com_apple_SwiftUI_Settings_window"]
            XCTAssert(settings.waitForExistence(timeout: 10), "Settings didn't open")
            for tab in ["General", "Scan", "Safety", "Network", "Advanced"] {
                settings.toolbars.buttons[tab].click()
                RunLoop.current.run(until: Date().addingTimeInterval(1.5))
                keep(settings.screenshot(), "p9-settings-\(tab.lowercased())-\(style.lowercased())")
            }
            app.typeKey("w", modifierFlags: .command)

            let item = app.statusItems.firstMatch
            XCTAssert(item.waitForExistence(timeout: 10), "no menu-bar item")
            item.click()
            XCTAssert(app.buttons["Run Smart Care"].waitForExistence(timeout: 10), "the menu-bar panel didn't open")
            RunLoop.current.run(until: Date().addingTimeInterval(4))   // a second sample fills CPU and network
            keep(app.descendants(matching: .any)["menuBarPanel"].screenshot(), "p9-menubar-\(style.lowercased())")
            app.typeKey(.escape, modifierFlags: [])
            app.terminate()
        }
    }

    @MainActor private func keep(_ shot: XCUIScreenshot, _ name: String) {
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
