import Foundation
import Testing
@testable import SweepCore

@Suite struct PrivacyRulesTests {
    @Test func privacyRulesAreNeverPreselectedAndNameTheirBrowser() throws {
        let privacy = try CleanupRules.load().only("privacy").rules
        #expect(privacy.count == 9)
        for rule in privacy {
            #expect(rule.safety != .safe, "\(rule.id) must never be ticked for the user")
            if rule.id != "privacy-recent-items" { #expect(rule.owner?.contains(".") == true, "\(rule.id) must name its browser") }
            if rule.id.hasSuffix("cookies") {
                #expect(rule.safety == .careful)
                #expect(rule.why.contains("signs you out"))
            }
        }
    }

    @Test func cleanupLeavesPrivacyRulesOut() throws {
        let all = try CleanupRules.load()
        #expect(all.only(nil).rules.allSatisfy { $0.category == nil })
        #expect(all.only(nil).rules.count + all.only("privacy").rules.count == all.rules.count)
    }

    @Test func theFixtureFindsBrowserDataAndSkipsARunningBrowser() async throws {
        let fixture = try FixtureFactory.make()
        try FixtureFactory.addPrivacySamples(to: fixture)
        // A History file that is really a link elsewhere is never offered.
        let brave = fixture.path("Library/Application Support/BraveSoftware/Brave-Browser/Default")
        try FileManager.default.createDirectory(atPath: brave, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: brave + "/History", withDestinationPath: "/etc/hosts")
        func scan(running: Set<String>) async throws -> [CleanupItem] {
            let scanner = CleanupScanner(rules: try CleanupRules.load(), home: fixture.home, temporary: fixture.temporary,
                                         pathGuard: try fixture.pathGuard(), runningApps: { running }, category: "privacy")
            return try await scanner.findItems()
        }
        let items = try await scan(running: [])
        #expect(Set(items.map(\.rule.id)) == ["privacy-chrome-history", "privacy-chrome-cookies", "privacy-safari-history",
                                              "privacy-recent-items"])
        #expect(items.allSatisfy { !$0.isPreselected })
        let whileChromeRuns = try await scan(running: ["com.google.Chrome"])
        #expect(whileChromeRuns.filter { $0.rule.id.hasPrefix("privacy-chrome") }.allSatisfy { $0.ownerIsRunning })
    }
}
