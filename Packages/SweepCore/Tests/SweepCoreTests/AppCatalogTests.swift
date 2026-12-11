import Foundation
import Testing
@testable import SweepCore

/// The list of installed apps: identity from Info.plist, groups and Team ID from the code signature,
/// and where each app came from.
@Suite struct AppCatalogTests {
    let fixture: Fixture
    let apps: [AppInfo]

    init() throws {
        fixture = try FixtureFactory.make()
        apps = AppCatalog.apps(in: [fixture.path("Applications")])
    }

    private func app(_ id: String) -> AppInfo? { apps.first { $0.bundleID == id } }

    @Test func readsFixtureApps() throws {
        #expect(Set(apps.map(\.bundleID)) == ["com.example.fake", "com.example.other", "com.example.cafe",
                                              "com.apple.fixture", "io.github.rharshavardhanan.Sweep"])   // Broken.app has no Info.plist
        let fake = try #require(app("com.example.fake"))
        #expect(fake.name == "Fake")
        #expect(fake.version == "1.2" && fake.build == "12")
        #expect(fake.path == fixture.path("Applications/Fake.app"))
    }

    @Test func readsGroupsFromSignature() throws {
        #expect(try #require(app("com.example.fake")).groups == ["FAKETEAM01.fake", "FAKETEAM01.shared"])
        #expect(try #require(app("com.example.other")).groups == ["FAKETEAM01.shared"])
        #expect(try #require(app("com.example.cafe")).groups.isEmpty)      // not signed at all
        #expect(try #require(app("com.example.fake")).teamID == nil)        // ad-hoc signatures have no team
    }

    @Test func appleAppIsMarked() throws {
        #expect(try #require(app("com.apple.fixture")).isApple)
        #expect(try !#require(app("com.example.fake")).isApple)
    }

    @Test func sparkleFeedIsRead() throws {
        let fake = try #require(app("com.example.fake"))
        #expect(fake.feedURL?.absoluteString == "https://example.com/fake/appcast.xml")
        #expect(fake.source == .sparkle)
        #expect(try #require(app("com.example.other")).source == .other)
    }

    @Test func appStoreReceiptMeansAppStore() throws {
        let folder = fixture.path("Applications/Store.app/Contents")
        try FileManager.default.createDirectory(atPath: folder + "/_MASReceipt", withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.store",
                                                              "SUFeedURL": "https://example.com/feed.xml"], format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: folder + "/Info.plist"))
        let store = try #require(AppCatalog.apps(in: [fixture.path("Applications")]).first { $0.bundleID == "com.example.store" })
        #expect(store.source == .appStore)   // the App Store's receipt wins over a feed
    }

    @Test func homebrewAppsAreNamedByTheirCask() throws {
        let apps = AppCatalog.apps(in: [fixture.path("Applications")], brewApps: ["Other.app": "other"])
        #expect(apps.first { $0.bundleID == "com.example.other" }?.source == .homebrew(cask: "other"))
    }

    @Test func appsInSubfoldersAreFound() throws {
        let sub = fixture.path("Applications/Utilities/Tool.app/Contents")
        try FileManager.default.createDirectory(atPath: sub, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.tool"], format: .xml, options: 0)
            .write(to: URL(fileURLWithPath: sub + "/Info.plist"))
        #expect(AppCatalog.apps(in: [fixture.path("Applications")]).contains { $0.bundleID == "com.example.tool" })
    }

    /// A real signature: Sweep's own Debug build, signed with the team in Local.xcconfig (whoever built it).
    @Test(.enabled(if: FileManager.default.fileExists(atPath: AppCatalogTests.builtSweep)))
    func readsSweepsOwnTeamID() {
        let team = AppSignature.read(path: AppCatalogTests.builtSweep).teamID
        #expect(team?.wholeMatch(of: /[A-Z0-9]{10}/) != nil)
    }

    static let builtSweep = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../../build/Build/Products/Debug/Sweep.app").standardizedFileURL.path
}
