import CoreServices
import Foundation
import Testing
@testable import SweepCore

/// Read-only looks at the real Mac, for a plan's evidence. They run only when asked:
/// `SWEEP_REAL_CHECK=1 swift test --filter RealMacChecks`. Nothing here changes a file.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SWEEP_REAL_CHECK"] == "1"))
struct RealMacChecks {
    static let home = NSHomeDirectory()

    @Test func catalogOfThisMac() {
        let apps = AppCatalog.apps(in: ["/Applications", Self.home + "/Applications"])
        let count = { (source: (AppInfo.Source) -> Bool) in apps.filter { source($0.source) }.count }
        print("REAL apps \(apps.count), App Store \(count { $0 == .appStore }), Sparkle feeds \(apps.filter { $0.feedURL != nil }.count),"
              + " Apple \(apps.filter(\.isApple).count), with groups \(apps.filter { !$0.groups.isEmpty }.count),"
              + " with team \(apps.filter { $0.teamID != nil }.count), never opened \(apps.filter { $0.lastUsed == nil }.count)")
    }

    @Test func orphansOfThisMac() async throws {
        let start = Date()
        let apps = AppCatalog.apps(in: ["/Applications", Self.home + "/Applications"])
        let groups = await OrphanLeftovers.find(
            home: Self.home,
            isInstalled: { LSCopyApplicationURLsForBundleIdentifier($0 as CFString, nil)?.takeRetainedValue() != nil },
            groupsInUse: Set(apps.flatMap(\.groups)), rules: try CleanupRules.load(),
            pathGuard: try PathGuard(home: Self.home, sweepBundle: "/Applications/Sweep.app", runningAppBundles: { [] }))
        let total = groups.reduce(0) { $0 + $1.bytes }
        print("REAL orphans: \(groups.count) apps, \(groups.flatMap(\.items).count) items, \(total) bytes in \(Date().timeIntervalSince(start)) s")
        for group in groups.prefix(12) {
            print("REAL   \(group.bundleID): \(group.bytes) bytes, \(group.items.map { ($0.path as NSString).deletingLastPathComponent.components(separatedBy: "/Library/").last ?? "" })")
        }
    }

    @Test func homebrewOfThisMac() async throws {
        let start = Date()
        let outdated = try #require(await BrewOutdated.run())
        let apps = AppCatalog.apps(in: ["/Applications", Self.home + "/Applications"], brewApps: BrewOutdated.installedApps())
        print("REAL brew: \(outdated.count) casks outdated in \(Date().timeIntervalSince(start)) s; "
              + "\(apps.filter { if case .homebrew = $0.source { true } else { false } }.count) apps from Homebrew")
        for item in outdated { print("REAL   \(item.token) \(item.installed) -> \(item.current)") }
    }

    @Test func extensionsOfThisMac() async {
        let found = await Extensions.list()
        let counts = ExtensionInfo.Point.allCases.map { point in "\(point) \(found.filter { $0.point == point }.count)" }
        print("REAL extensions: \(found.count) (\(counts.joined(separator: ", "))), toggleable \(found.filter(\.canToggle).count)")
        for ext in found { print("REAL   \(ext.point) \(ext.name) [\(ext.bundleID)] in \(ext.owner ?? ext.path), \(ext.election.map(\.rawValue) ?? "file")") }
    }
}
