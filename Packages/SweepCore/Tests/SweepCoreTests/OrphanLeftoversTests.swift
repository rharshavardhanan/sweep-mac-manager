import Foundation
import Testing
@testable import SweepCore

/// Leftovers of apps that are no longer installed: named like a bundle ID, owned by no installed app (nor by one
/// whose ID is a shorter prefix), never Apple's, never an app group still in use. Listed, never ticked.
@Suite struct OrphanLeftoversTests {
    let fixture: Fixture
    let groups: [OrphanGroup]

    init() async throws {
        fixture = try FixtureFactory.make()
        let apps = AppCatalog.apps(in: [fixture.path("Applications")])
        let installed = Set(apps.map { $0.bundleID.lowercased() })
        groups = await OrphanLeftovers.find(home: fixture.home, isInstalled: { installed.contains($0.lowercased()) },
                                            groupsInUse: Set(apps.flatMap(\.groups)), rules: try CleanupRules.load(),
                                            pathGuard: try fixture.pathGuard())
    }

    private func group(_ id: String) -> OrphanGroup? { groups.first { $0.bundleID == id } }
    private func names(_ id: String) -> Set<String> {
        Set(group(id)?.items.map { String($0.path.dropFirst(fixture.home.count + 1)) } ?? [])
    }

    @Test func findsGoneApp() {
        #expect(names("com.example.gone") == ["Library/Caches/com.example.gone", "Library/Application Support/com.example.gone",
                                              "Library/Preferences/com.example.gone.plist"])
    }

    @Test func aLookAlikeIDWithNoAppIsAnOrphan() {
        #expect(group("com.example.fakeplus") != nil)
    }

    @Test func installedAppIsNotOrphan() {
        #expect(group("com.example.fake") == nil)
        #expect(group("com.example.other") == nil)
    }

    @Test func helperPrefixIsOwned() {
        #expect(group("com.example.fake.helper") == nil)   // com.example.fake is installed
        #expect(!groups.flatMap(\.items).contains { $0.path.contains("com.example.fake.agent") })
    }

    @Test func appleIsNeverOrphan() {
        #expect(!groups.contains { $0.bundleID.lowercased().contains("com.apple") })
    }

    @Test func groupInUseIsNotOrphan() {
        #expect(!groups.flatMap(\.items).contains { $0.path.contains("FAKETEAM01") })
    }

    @Test func plainNamesAreNotBundleIDs() {
        #expect(!groups.flatMap(\.items).contains { ["Google", "SomeApp", "Fake"].contains($0.name) })
    }

    @Test func nothingIsTicked() {
        #expect(!groups.isEmpty)
        #expect(groups.flatMap(\.items).allSatisfy { $0.rule.id == "orphan-leftover" && !$0.isPreselected })
    }
}
