import Foundation
import Testing
@testable import SweepCore

/// What's directly inside Downloads, by age, with installers for apps already installed called out.
@Suite("Downloads")
struct DownloadsScannerTests {
    let fixture: Fixture
    let items: [DownloadItem]

    init() async throws {
        fixture = try FixtureFactory.make()
        items = await DownloadsScanner.scan(home: fixture.home, installedApps: ["Docker.app", "Safari.app"], now: .now,
                                            rules: try CleanupRules.load(), pathGuard: try fixture.pathGuard())
    }

    private func item(_ name: String) throws -> DownloadItem { try #require(items.first { $0.item.name == name }) }

    @Test func downloadsGroupByAge() throws {
        #expect(Set(items.map(\.item.name)) == ["Docker-4.38.dmg", "notes.txt", "big.iso"])
        #expect(try item("notes.txt").age == .olderThanAYear)
        #expect(try item("Docker-4.38.dmg").age == .thisWeek)
        let now = Date.now
        let ages = [6, 20, 60, 200, 400].map { DownloadsScanner.age(modified: now.addingTimeInterval(-Double($0) * 86_400), now: now) }
        #expect(ages == [.thisWeek, .thisMonth, .oneToThreeMonths, .threeToTwelveMonths, .olderThanAYear])
        #expect(try item("big.iso").kind == .diskImage)
    }

    @Test func dockerDmgLooksInstalled() throws {
        #expect(try item("Docker-4.38.dmg").looksInstalled == "Docker")
        #expect(try item("notes.txt").looksInstalled == nil)
        #expect(try item("big.iso").looksInstalled == nil, "only .dmg, .pkg and .zip are installers")
    }

    @Test func installerStemDropsVersions() {
        #expect(DownloadsScanner.installerStem("Docker-4.38.dmg") == "docker")
        #expect(DownloadsScanner.installerStem("Firefox 128.0.3.dmg") == "firefox")
        #expect(DownloadsScanner.installerStem("Visual-Studio-Code_v1.95.pkg") == "visualstudiocode")
        #expect(DownloadsScanner.installerStem("Docker.app") == "docker")
        #expect(DownloadsScanner.installerStem("Docker Desktop.dmg") != DownloadsScanner.installerStem("Docker.app"),
                "a different name is a different app: no fuzzy matching")
    }

    @Test func nothingIsPreselected() {
        #expect(!items.isEmpty && items.allSatisfy { !$0.item.isPreselected && $0.item.rule.id == "download" })
    }
}
