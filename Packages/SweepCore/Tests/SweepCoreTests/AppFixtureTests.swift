import Foundation
import Testing
@testable import SweepCore

/// Phase 6's test app: Fake.app is really signed with its group entitlements, every leftover the uninstaller
/// must find exists, and so does every trap it must leave alone.
@Suite struct AppFixtureTests {
    let fixture: Fixture

    init() throws { fixture = try FixtureFactory.make() }

    @Test func fakeAppIsSignedWithGroups() throws {
        let entitlements = String(decoding: try ExternalCommand.run(
            "/usr/bin/codesign", ["-d", "--entitlements", "-", "--xml", fixture.path("Applications/Fake.app")]), as: UTF8.self)
        #expect(entitlements.contains("FAKETEAM01.fake"))
        #expect(entitlements.contains("FAKETEAM01.shared"))
        _ = try ExternalCommand.run("/usr/bin/codesign", ["--verify", fixture.path("Applications/Fake.app")])
    }

    @Test func everyExpectedLeftoverExists() {
        #expect(FixtureFactory.fakeAppLeftovers.count == 15)   // the app and 14 leftovers
        for path in FixtureFactory.fakeAppLeftovers {
            #expect(FileManager.default.fileExists(atPath: fixture.path(path)), "missing \(path)")
        }
    }

    @Test func everyTrapExists() {
        #expect(!FixtureFactory.fakeAppTraps.isEmpty)
        for path in FixtureFactory.fakeAppTraps {
            #expect(FileManager.default.fileExists(atPath: fixture.path(path)), "missing \(path)")
        }
        // No path is both: a trap that is also "expected to leave" would make the uninstall test vacuous.
        #expect(Set(FixtureFactory.fakeAppLeftovers).isDisjoint(with: FixtureFactory.fakeAppTraps))
    }
}
