import Foundation
import Testing
@testable import SweepCore

/// One app's leftovers: exact bundle-ID matches are ticked; name-only matches, shared groups and places that
/// need the helper are listed but never ticked; look-alike IDs and Apple's data are never listed.
@Suite struct AppLeftoversTests {
    let fixture: Fixture
    let apps: [AppInfo]

    init() throws {
        fixture = try FixtureFactory.make()
        apps = AppCatalog.apps(in: [fixture.path("Applications")])
    }

    private func leftovers(of id: String) async throws -> [AppLeftover] {
        let app = try #require(apps.first { $0.bundleID == id })
        return await AppLeftovers.find(for: app, installed: apps, home: fixture.home,
                                       systemLibrary: fixture.path("System Library"),
                                       rules: try CleanupRules.load(), pathGuard: try fixture.pathGuard())
    }

    private func relative(_ item: AppLeftover) -> String { String(item.item.path.dropFirst(fixture.home.count + 1)) }

    @Test func findsExactlyTheExpectedLeftovers() async throws {
        let found = try await leftovers(of: "com.example.fake")
        let ticked = Set(found.filter(\.ticked).map(relative))
        #expect(ticked == Set(FixtureFactory.fakeAppLeftovers.filter { $0.hasPrefix("Library/") }))
        #expect(found.allSatisfy { $0.item.bytes > 0 })
        #expect(found.filter(\.ticked).allSatisfy { $0.item.rule.id == "app-leftover" })
    }

    @Test func longerBundleIDIsNotMatched() async throws {
        let paths = try await leftovers(of: "com.example.fake").map(relative)
        #expect(!paths.contains { $0.contains("fakeplus") || $0.contains("fake.helper") })
    }

    @Test func sharedGroupIsListedButNotTicked() async throws {
        let shared = try #require(try await leftovers(of: "com.example.fake").first { relative($0).hasSuffix("FAKETEAM01.shared") })
        #expect(shared.match == .sharedGroup(with: "Other"))
        #expect(!shared.ticked)
    }

    @Test func nameOnlyIsListedButNotTicked() async throws {
        let named = try #require(try await leftovers(of: "com.example.fake").first { relative($0) == "Library/Application Support/Fake" })
        #expect(named.match == .nameOnly)
        #expect(named.item.rule.id == "app-maybe-leftover")
        #expect(!named.ticked)
    }

    @Test func launchAgentByProgramPath() async throws {
        let agent = try #require(try await leftovers(of: "com.example.fake").first { relative($0).hasSuffix("org.thirdparty.fakehelper.plist") })
        #expect(agent.ticked)
    }

    @Test func daemonNeedsTheHelper() async throws {
        let daemon = try #require(try await leftovers(of: "com.example.fake").first { relative($0).hasSuffix("com.example.fake.daemon.plist") })
        #expect(daemon.match == .needsHelper)
        #expect(!daemon.ticked)
    }

    @Test func appleAppGetsNothing() async throws {
        #expect(try await leftovers(of: "com.apple.fixture").isEmpty)
    }

    @Test func otherAppsGroupIsSharedToo() async throws {
        let found = try await leftovers(of: "com.example.other")
        #expect(found.filter(\.ticked).isEmpty)                         // its only group is shared with Fake
        #expect(found.map(relative) == ["Library/Group Containers/FAKETEAM01.shared"])
    }

    @Test func caseDiffersStillMatches() async throws {
        // The fixture's disk ignores case, so this is a new folder only because Other.app has no caches yet.
        try FileManager.default.createDirectory(atPath: fixture.path("Library/Caches/COM.EXAMPLE.OTHER"), withIntermediateDirectories: true)
        try Data("x\n".utf8).write(to: URL(fileURLWithPath: fixture.path("Library/Caches/COM.EXAMPLE.OTHER/x")))
        try Data("x\n".utf8).write(to: URL(fileURLWithPath: fixture.path("Library/Caches/com.example.other-not")))
        let paths = Set(try await leftovers(of: "com.example.other").filter(\.ticked).map(relative))
        #expect(paths == ["Library/Caches/COM.EXAMPLE.OTHER"])
    }
}
