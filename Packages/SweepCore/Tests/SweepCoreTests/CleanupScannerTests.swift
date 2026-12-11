import Darwin
import Foundation
import Synchronization
import Testing
@testable import SweepCore

@Suite("Cleanup scanner")
struct CleanupScannerTests {
    let fixture: Fixture
    let rules: CleanupRules

    init() throws {
        fixture = try FixtureFactory.make()
        rules = try CleanupRules.load()
    }

    func scan(running: Set<String> = []) async throws -> CleanupScanResult {
        try await CleanupScanner(rules: rules, home: fixture.home, temporary: fixture.temporary,
                                 pathGuard: fixture.pathGuard(), runningApps: { running }).scan()
    }

    @Test func eachRuleFindsItsSamples() async throws {
        let result = try await scan()
        let found = Dictionary(grouping: result.items, by: \.rule.id).mapValues { Set($0.map(\.name)) }
        let expected: [String: Set<String>] = [
            // Phase 6's test app adds caches named after Fake.app, a look-alike ID, a helper and a deleted app.
            "user-caches": ["com.example.cache", "com.apple.fixture", "Google", "unicode", "links", "com.example.fake",
                            "com.example.fakeplus", "com.example.fake.helper", "com.example.gone"],
            "playwright-browsers": ["chromium-1"],
            "swiftpm-cache": ["repositories"],
            "user-logs": ["old.log", "com.example.writer", "com.example.fake"],
            "diagnostic-reports": ["Old.ips"],
            "xcode-derived-data": ["App-abc"],
            "xcode-archives": ["2026-12-01"],
            "xcode-device-support": ["iPhone15,2 18.0"],
            "gradle-caches": ["modules-2", "gradle-8.10-bin"],
            "android-avd": ["Pixel_8.avd"],
            "mail-downloads": ["ABC"],
            "torch-hub": ["checkpoints"],
            "huggingface-hub": ["models--org--name"],
            "keras-downloads": ["model.keras"],
            "old-temp-files": ["old-item.tmp"],
            "old-node-modules": ["node_modules"],
            "old-pycache": ["__pycache__"],
            "old-virtualenv": [".venv"],
        ]
        #expect(found == expected)
        #expect(result.items.allSatisfy { $0.path.hasPrefix(fixture.root.path + "/") }, "nothing outside the fixture")
    }

    @Test func claimedFoldersAppearOnce() async throws {
        let names = try await scan().items.map(\.name)
        for claimed in ["ms-playwright", "org.swift.swiftpm", "Homebrew", "DiagnosticReports"] {
            #expect(!names.contains(claimed), "\(claimed) belongs to a more specific rule")
        }
        #expect(names.filter { $0 == "chromium-1" }.count == 1)
    }

    @Test func ageFiltersKeepOnlyOldItems() async throws {
        let names = Set(try await scan().items.map(\.name))
        #expect(names.contains("Old.ips") && !names.contains("New.ips"))
        #expect(names.contains("old-item.tmp") && !names.contains("new-item.tmp"))
    }

    @Test func emptyItemsAreNotListed() async throws {
        // An empty cache folder frees nothing; listing it is only noise.
        try FileManager.default.createDirectory(atPath: fixture.home + "/Library/Caches/com.example.empty",
                                                withIntermediateDirectories: true)
        let items = try await scan().items
        #expect(!items.contains { $0.name == "com.example.empty" })
        #expect(items.allSatisfy { $0.bytes > 0 })
    }

    @Test func itemsHoldingSomethingProtectedAreNotTicked() async throws {
        // Like an app's cache holding a downloaded update: the engine would refuse it, so it isn't ticked.
        let git = fixture.home + "/Library/Caches/com.example.cache/.git"
        try FileManager.default.createDirectory(atPath: git, withIntermediateDirectories: true)
        try Data("ref: refs/heads/main\n".utf8).write(to: URL(fileURLWithPath: git + "/HEAD"))
        let item = try #require(try await scan().items.first { $0.name == "com.example.cache" })
        #expect(item.protectedInside == .versionControl)
        #expect(item.safety == .safe && !item.ownerIsRunning && !item.isPreselected)
    }

    @Test func crashReportsAreFilesOnly() async throws {
        // macOS keeps its own empty "Retired" folder here; it is not a crash report.
        let retired = fixture.home + "/Library/Logs/DiagnosticReports/Retired"
        try FileManager.default.createDirectory(atPath: retired, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60 * 86_400)],
                                              ofItemAtPath: retired)
        let names = try await scan().items.filter { $0.rule.id == "diagnostic-reports" }.map(\.name)
        #expect(names == ["Old.ips"])
    }

    @Test func settingsAndProtectedPathsAreNeverItems() async throws {
        let paths = try await scan().items.map(\.path)
        #expect(!paths.contains { $0.hasSuffix("/keras.json") })
        #expect(!paths.contains { $0.hasSuffix("/id_backup") }, "a credential name is refused by PathGuard")
    }

    @Test func linksAreNotFollowed() async throws {
        // traps holds only links. Counted as links they take no space, so it isn't listed;
        // followed, they would count all of /System and ~/.ssh.
        #expect(try await !scan().items.contains { $0.name == "traps" })
    }

    @Test func ownersDecideSafetyAndTicks() async throws {
        let items = try await scan(running: ["com.google.Chrome", "com.example.writer"]).items
        func item(_ name: String) throws -> CleanupItem { try #require(items.first { $0.name == name }) }

        let ours = try item("com.example.cache")
        #expect(ours.owner == "com.example.cache" && ours.safety == .safe && ours.isPreselected)

        let apple = try item("com.apple.fixture")
        #expect(apple.safety == .review && !apple.isPreselected)

        let unknown = try item("unicode")
        #expect(unknown.owner == nil && unknown.safety == .review && !unknown.isPreselected)

        let chrome = try item("Google")
        #expect(chrome.owner == "com.google.Chrome" && chrome.safety == .safe)
        #expect(chrome.ownerIsRunning && !chrome.isPreselected, "Chrome is open")
        #expect(chrome.candidate.ownerBundleID == "com.google.Chrome", "the engine checks again before moving")

        let log = try item("com.example.writer")
        #expect(log.ownerIsRunning && !log.isPreselected)
        let plainLog = try item("old.log")
        #expect(plainLog.safety == .safe && plainLog.isPreselected, "logs don't need a known owner")

        #expect(try item("checkpoints").safety == .review)
    }

    @Test func sizesAreAllocatedBytes() async throws {
        let items = try await scan().items
        let log = try #require(items.first { $0.name == "old.log" })
        var info = stat()
        #expect(lstat(log.path, &info) == 0)
        #expect(log.bytes == Int64(info.st_blocks) * 512)

        let cache = try #require(items.first { $0.name == "com.example.cache" })
        #expect(lstat(cache.path + "/cache.db", &info) == 0)
        #expect(cache.bytes >= Int64(info.st_blocks) * 512 && cache.bytes > 0)
    }

    @Test func progressCountsUpToTheTotal() async throws {
        let calls = Mutex<[(done: Int, total: Int)]>([])
        let items = try await CleanupScanner(rules: rules, home: fixture.home, temporary: fixture.temporary,
                                             pathGuard: fixture.pathGuard(), runningApps: { [] })
            .findItems { done, total, _ in calls.withLock { $0.append((done, total)) } }
        let seen = calls.withLock { $0 }
        let last = try #require(seen.last)
        #expect(last.done == last.total && last.total >= items.count, "ends at the total")
        #expect(zip(seen, seen.dropFirst()).allSatisfy { $0.done < $1.done }, "only ever counts up")
        #expect(Set(seen.map(\.total)).count == 1, "the total is known before measuring starts")
    }

    @Test func toolRulesAreMeasuredOnly() async throws {
        let result = try await scan()
        #expect(Set(result.tools.map(\.rule.id)) == ["homebrew", "uv"], "absent tools aren't listed")
        #expect(result.tools.allSatisfy { $0.bytes > 0 })
        #expect(!result.items.contains { $0.path.contains("/Homebrew") || $0.path.contains("/.cache/uv") })
    }
}
