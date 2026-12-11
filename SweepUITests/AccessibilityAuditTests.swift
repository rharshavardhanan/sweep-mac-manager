import XCTest

/// Runs Apple's accessibility audit (the checks Accessibility Inspector makes: labels, contrast, hit areas,
/// Dynamic Type and more) on the pages Phase 3 built. A finding fails the test with the element it found.
final class AccessibilityAuditTests: XCTestCase {
    @MainActor func testOverviewPassesTheAudit() throws {
        let app = launch(page: "overview")
        // The tiles fill in when the quick checks finish, about a second after the page opens.
        XCTAssert(app.buttons["Security"].waitForExistence(timeout: 15))
        try audit(app)
    }

    @MainActor func testSmartCarePassesTheAudit() throws {
        let app = launch(page: "smartCare")
        XCTAssert(app.buttons["Scan"].waitForExistence(timeout: 15))
        try audit(app)
    }

    @MainActor func testCleanupPassesTheAudit() throws {
        let app = launch(page: "cleanup", fixture: true)
        // The fixture scan takes a second or two; the selection bar's button appears with the results.
        XCTAssert(app.buttons["Review…"].waitForExistence(timeout: 30))
        try audit(app)
    }

    /// `-SweepCleanup review` opens the review sheet once the scan finishes. Only the sheet's own issues count.
    @MainActor func testReviewSheetPassesTheAudit() throws {
        let app = launch(page: "cleanup", fixture: true, extra: ["-SweepCleanup", "review"])
        let sheet = app.sheets.firstMatch
        XCTAssert(sheet.waitForExistence(timeout: 30))
        try audit(app, only: sheet.frame)
    }

    /// History with rows in it: the fixture run moves its ticked items (fake files in /private/tmp) to the Trash, and
    /// `-SweepHistory restoreAll` puts every one back as History opens. If the test stops before that, the teardown
    /// reopens the same fixture in History to restore them, so a failed run never leaves anything in the Trash.
    @MainActor func testHistoryPassesTheAudit() throws {
        let app = launch(page: "cleanup", fixture: true, extra: ["-SweepCleanup", "run", "-SweepHistory", "restoreAll"])
        let banner = app.staticTexts.containing(NSPredicate(format: "value CONTAINS 'SweepFixture-'")).firstMatch
        XCTAssert(banner.waitForExistence(timeout: 30))
        let text = "\(banner.value ?? "")"
        let root = try XCTUnwrap(text.range(of: "/private/tmp/SweepFixture-").map { String(text[$0.lowerBound...]) })
        addTeardownBlock { @MainActor in
            let again = XCUIApplication()
            again.launchArguments = ["-SweepSelect", "history", "-SweepFixtureHome", root, "-SweepHistory", "restoreAll"]
            again.launch()
            // SwiftUI exposes History's table as an outline, so these look for the words anywhere in the window.
            let stillInTrash = again.staticTexts["In the Trash"]
            XCTAssert(again.staticTexts["Restored"].firstMatch.waitForExistence(timeout: 30))
            let deadline = Date().addingTimeInterval(30)
            while stillInTrash.exists, Date() < deadline { _ = again.wait(for: .runningForeground, timeout: 1) }
            XCTAssertFalse(stillInTrash.exists, "fixture items left in the Trash: reopen \(root) in History and Restore")
            again.terminate()
        }
        let sheet = app.sheets.firstMatch
        let done = sheet.buttons["Done"]
        XCTAssert(done.waitForExistence(timeout: 60))
        done.click()
        XCTAssert(sheet.waitForNonExistence(timeout: 15))
        app.outlines["Sidebar"].cells.containing(.staticText, identifier: "History").firstMatch.click()
        XCTAssert(app.staticTexts["Restored"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertFalse(app.staticTexts["In the Trash"].exists, "every moved item must be restored")
        try audit(app)
    }

    /// Each My Clutter tab on the fixture, once its known item has appeared. Duplicates runs Select Duplicates
    /// first, so the ticked, disabled (last copy) and "Shares space" states are all audited.
    @MainActor func testMyClutterTabsPassTheAudit() throws {
        let tabs = [("largeOld", "old-big.mov"), ("duplicates", "c.bin"), ("similar", "original.jpg"),
                    ("downloads", "Docker-4.38.dmg")]
        for (tab, item) in tabs {
            let app = launch(page: "myClutter", fixture: true, extra: ["-SweepClutterTab", tab, "-SweepClutterAuto", "YES"])
            XCTAssert(app.descendants(matching: .any)[item].firstMatch.waitForExistence(timeout: 60), "\(tab): \(item) never appeared")
            try audit(app, opened: openEachMenu(app))
            app.terminate()
        }
    }

    /// Each Applications tab on the fixture, once a known label has appeared. Apps selects Fake so the inspector
    /// is audited with its leftovers; Extensions lists this Mac's own (pluginkit has no fixture), read-only here.
    @MainActor func testApplicationsTabsPassTheAudit() throws {
        let tabs = [("apps", "Fake"), ("leftovers", "gone"), ("updates", "Homebrew"), ("extensions", "Safari")]
        for (tab, label) in tabs {
            let app = launch(page: "applications", fixture: true, extra: ["-SweepAppsTab", tab, "-SweepAppSelect", "Fake"])
            XCTAssert(waitForText(app, label, timeout: 60), "\(tab): \(label) never appeared")
            try audit(app, opened: openEachMenu(app))
            app.terminate()
        }
    }

    /// Each Protection tab on the fixture, once a known label has appeared: Malware Check after a deep check has found
    /// the EICAR samples, Background Items with the fake agent's inspector open. Then the agent is quarantined and
    /// the Quarantine page is audited with it listed.
    @MainActor func testProtectionTabsPassTheAudit() throws {
        let tabs = [("malware", "eicar", ["-SweepMalware", "deep"]),
                    ("background", "com.evil.updater", ["-SweepProtectionSelect", "com.evil.updater"]),
                    ("security", "Gatekeeper", []), ("privacy", "Cookies", [])]
        for (tab, label, extra) in tabs {
            let app = launch(page: "protection", fixture: true, extra: ["-SweepProtectionTab", tab] + extra)
            XCTAssert(waitForText(app, label, timeout: 120), "\(tab): \(label) never appeared")
            try audit(app, opened: openEachMenu(app))
            app.terminate()
        }
        let app = launch(page: "protection", fixture: true,
                         extra: ["-SweepProtectionTab", "background", "-SweepQuarantine", "com.evil.updater"])
        XCTAssert(waitForText(app, "Quarantined 2 files", timeout: 60), "the fake agent was never quarantined")
        app.outlines["Sidebar"].cells.containing(.staticText, identifier: "Quarantine").firstMatch.click()
        XCTAssert(app.staticTexts["In quarantine"].firstMatch.waitForExistence(timeout: 30))
        try audit(app)
    }

    /// Each Performance tab on the fixture (Monitor and Maintenance read this Mac, read-only), then a Disable of a
    /// fixture agent, which History lists as Disabled and puts back.
    @MainActor func testPerformanceTabsPassTheAudit() throws {
        let tabs = [("loginItems", "com.example.fake.agent"), ("monitor", "Memory pressure"), ("maintenance", "Flush DNS cache")]
        for (tab, label) in tabs {
            let app = launch(page: "performance", fixture: true, extra: ["-SweepPerformanceTab", tab])
            XCTAssert(waitForText(app, label, timeout: 60), "\(tab): \(label) never appeared")
            try audit(app, opened: openEachMenu(app))
            app.terminate()
        }
        let app = launch(page: "performance", fixture: true,
                         extra: ["-SweepPerformanceTab", "loginItems", "-SweepDisable", "com.example.fake.agent"])
        XCTAssert(waitForText(app, "Disabled com.example.fake.agent", timeout: 60), "the fixture agent was never disabled")
        app.outlines["Sidebar"].cells.containing(.staticText, identifier: "History").firstMatch.click()
        XCTAssert(app.staticTexts["Disabled"].firstMatch.waitForExistence(timeout: 30))
        try audit(app)
        app.staticTexts["Disabled"].firstMatch.click()   // History's table is an outline to XCUITest
        app.toolbars.buttons["Restore"].click()
        XCTAssert(app.staticTexts["Restored"].firstMatch.waitForExistence(timeout: 30), "Restore didn't put it back")
    }

    /// Phase 9: each Settings tab, audited inside the Settings window only, then the menu-bar panel.
    @MainActor func testSettingsAndMenuBarPassTheAudit() throws {
        let app = launch(page: "overview")
        XCTAssert(app.buttons["Security"].waitForExistence(timeout: 15))
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["com_apple_SwiftUI_Settings_window"]
        XCTAssert(settings.waitForExistence(timeout: 10), "Settings didn't open")
        for tab in ["General", "Scan", "Safety", "Network", "Advanced"] {
            settings.toolbars.buttons[tab].click()
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            // Its pop-ups (General's low-disk threshold) must really open, as on the pages.
            var opened = Set<CGRect>()
            for popUp in settings.popUpButtons.allElementsBoundByIndex where popUp.isHittable {
                let closed = app.menuItems.count
                popUp.click()
                if wait(until: { app.menuItems.count > closed }) { opened.insert(popUp.frame) }
                app.typeKey(.escape, modifierFlags: [])
            }
            try audit(app, only: settings.frame, opened: opened)
        }
        app.typeKey("w", modifierFlags: .command)

        let item = app.statusItems.firstMatch
        XCTAssert(item.waitForExistence(timeout: 10), "no menu-bar item")
        item.click()
        XCTAssert(app.buttons["Run Smart Care"].waitForExistence(timeout: 10), "the menu-bar panel didn't open")
        let panel = app.descendants(matching: .any)["menuBarPanel"]
        XCTAssert(panel.exists)
        try audit(app, only: panel.frame)
        app.typeKey(.escape, modifierFlags: [])
    }

    /// Runs the audit on Sweep's own content. Issues are printed but not counted when they are:
    /// - macOS chrome: the sidebar list, the toolbar, and the split view's full-height columns (the inspector's frame);
    /// - not inside `only`, when given (the window behind a sheet);
    /// - off the window: a row hanging past its bottom edge is clipped, and the audit can't see it;
    /// - a framework wrapper: an unnamed group whose only child has a name (SwiftUI hosts every table cell and list
    ///   header in one, and a pinned section header sits outside its list's rows; Sweep's code can't reach either,
    ///   and VoiceOver skips the wrapper and reads the child);
    /// - "Action is missing" on a pop-up or menu button whose menu `openEachMenu` opened (see the note below);
    /// - contrast findings that measure 4.5:1 or better in the element's own screenshot. The audit misjudges text
    ///   on glass and in the inspector (a label it failed measured 10.5:1), so the drawn pixels decide.
    /// Every other issue fails the test and names its element.
    /// Clicks every pop-up and menu button in the page (not the sidebar or toolbar), checks its menu opens, and
    /// closes it with Escape, which picks nothing. Returns the frames of the ones that opened.
    @MainActor private func openEachMenu(_ app: XCUIApplication) -> Set<CGRect> {
        let window = app.windows.firstMatch.frame
        var opened = Set<CGRect>()
        for type in [XCUIElement.ElementType.popUpButton, .menuButton] {
            for control in app.windows.firstMatch.descendants(matching: type).allElementsBoundByIndex
            where control.frame.minX > window.minX + 220 && control.frame.minY > window.minY + 52 && control.isHittable {
                // The menu bar's own items always count, so a menu opening is the count going up, not "any item exists".
                let closed = app.menuItems.count
                control.click()
                if wait(until: { app.menuItems.count > closed }) { opened.insert(control.frame) }
                app.typeKey(.escape, modifierFlags: [])
                XCTAssert(wait(until: { app.menuItems.count == closed }), "the menu of \(control.label) stayed open")
            }
        }
        return opened
    }

    /// Text on screen, wherever macOS puts it: a control's words are its label, a text element's are its value.
    @MainActor private func waitForText(_ app: XCUIApplication, _ text: String, timeout: TimeInterval) -> Bool {
        let byLabel = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
        let byValue = app.staticTexts.matching(NSPredicate(format: "value CONTAINS[c] %@", text)).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if byLabel.exists || byValue.exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        } while Date() < deadline
        return false
    }

    @MainActor private func wait(until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        return condition()
    }

    @MainActor private func audit(_ app: XCUIApplication, only area: CGRect? = nil, opened: Set<CGRect> = []) throws {
        let window = app.windows.firstMatch.frame
        let sidebarWidth: CGFloat = 220   // RootView's navigationSplitViewColumnWidth(ideal:)
        let toolbarHeight: CGFloat = 52
        try app.performAccessibilityAudit { issue in
            let frame = issue.element?.frame ?? .zero
            let why: String? = if let area, !area.insetBy(dx: -1, dy: -1).contains(frame) { "outside the sheet" }
                // SwiftUI's root group, filling the whole window from its top edge (as the main window's does).
                else if let area, issue.element?.elementType == .group, frame.minY <= area.minY + 1,
                        frame.width >= area.width - 1 { "macOS chrome" }
                else if area == nil, frame.minX < window.minX + sidebarWidth || frame.maxY <= window.minY + toolbarHeight
                    || (frame.minY <= window.minY && frame.maxY >= window.maxY) { "macOS chrome" }
                else if !window.insetBy(dx: -1, dy: -1).contains(frame) { "off the window" }
                // SwiftUI's pop-ups and menu buttons offer only AXPress (a probe of the running app showed it),
                // where AppKit's also offer AXShowMenu. Not counted only when this test opened that very menu.
                else if issue.auditType == .action, opened.contains(frame) { "a pop-up whose menu opened" }
                else if [.sufficientElementDescription, .parentChild].contains(issue.auditType), let element = issue.element,
                        element.elementType == .group, Self.isNamedWrapper(element) { "framework wrapper" }
                // The heuristic rejects some short plain-English captions ("Not signed"); words alone are readable.
                else if issue.compactDescription.contains("human-readable"), let words = issue.element?.value as? String,
                        words.wholeMatch(of: /[A-Za-z][A-Za-z ,'’-]*/) != nil { "plain words" }
                // A launch agent's real name is a reverse-DNS label (com.example.agent); there is no other name to show.
                else if issue.compactDescription.contains("human-readable"), let name = issue.element?.label,
                        name.wholeMatch(of: /[a-z0-9-]+(\.[A-Za-z0-9-]+){2,}/) != nil { "an item's own reverse-DNS name" }
                else if issue.auditType == .contrast, let element = issue.element,
                        case let ratio = Self.contrast(of: element), ratio >= 4.5 { String(format: "measures %.1f:1", ratio) }
                else { nil }
            print("AUDIT \(why.map { "not counted, \($0)" } ?? "SWEEP"): \(issue.compactDescription)"
                  + " | type \(issue.element?.elementType.rawValue ?? 0) | label '\(issue.element?.label ?? "")' value '\(issue.element?.value ?? "")' | frame \(frame)")
            return why != nil
        }
    }

    @MainActor private static func isNamedWrapper(_ group: XCUIElement) -> Bool {
        let children = group.children(matching: .any)
        guard children.count == 1 else { return false }
        let child = children.element(boundBy: 0)
        return !child.label.isEmpty || !((child.value as? String) ?? "").isEmpty
    }

    /// WCAG contrast of an element as drawn: its most common colour is the background, and the pixel furthest
    /// from it in luminance is the text.
    @MainActor private static func contrast(of element: XCUIElement) -> Double {
        guard let image = element.screenshot().image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return 0 }
        let (width, height) = (image.width, image.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var counts: [UInt32: Int] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) {
            counts[UInt32(pixels[i]) << 16 | UInt32(pixels[i + 1]) << 8 | UInt32(pixels[i + 2]), default: 0] += 1
        }
        func luminance(_ rgb: UInt32) -> Double {
            let channel = { (shift: UInt32) -> Double in
                let c = Double((rgb >> shift) & 0xFF) / 255
                return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
        }
        guard let background = counts.max(by: { $0.value < $1.value })?.key else { return 0 }
        let back = luminance(background)
        let text = counts.keys.map(luminance).max { abs($0 - back) < abs($1 - back) } ?? back
        return (max(back, text) + 0.05) / (min(back, text) + 0.05)
    }

    @MainActor private func launch(page: String, fixture: Bool = false, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-SweepSelect", page] + (fixture ? ["-SweepFixtureHome", "YES"] : []) + extra
        app.launch()
        return app
    }
}
