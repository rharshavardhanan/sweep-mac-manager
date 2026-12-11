import Darwin
import Foundation

/// The helper's own allow-list for root-owned junk (Addendum A): items inside `/Library/Caches` and `/Library/Logs`,
/// and rotated (not live) logs in `/private/var/log`. Narrower than `PathGuard`, and checked as well as it, never
/// instead of it. Paths are resolved first, so a link can't lead out of these folders.
public struct SystemPathGuard: Sendable {
    private let folders: [CanonicalPath]
    private let logs: CanonicalPath

    /// The real folders by default; tests point them into a fixture.
    public init(folders: [String] = ["/Library/Caches", "/Library/Logs"], logs: String = "/private/var/log") {
        self.folders = folders.compactMap { try? CanonicalPath.resolvingAll($0) }
        self.logs = (try? CanonicalPath.resolvingAll(logs)) ?? CanonicalPath(trusted: logs)
    }

    public func allows(_ path: CanonicalPath) -> Bool {
        if folders.contains(where: { path.isAtOrUnder($0) && path.key != $0.key }) { return true }
        // Rotated logs only: system.log.0.gz, install.log.1, wifi.log.bz2. Never the log being written.
        let parent = CanonicalPath.comparisonKey((path.path as NSString).deletingLastPathComponent)
        guard parent == logs.key else { return false }
        let name = (path.path as NSString).lastPathComponent
        return name.hasSuffix(".gz") || name.hasSuffix(".bz2") || name.wholeMatch(of: /.+\.\d+/) != nil
    }
}
