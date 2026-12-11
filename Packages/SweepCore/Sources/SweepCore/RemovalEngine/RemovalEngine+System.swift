import Foundation

/// Root-owned work, done by the helper. It lives here because stopping daemons and moving files belong to the
/// one door that may change the disk.
extension RemovalEngine {
    public static let systemJunkRuleID = "system.junk"

    /// `launchctl bootout system/<label>`, for a label `HelperOperation` has already checked.
    static func systemDaemonStopCommand(label: String) -> HelperOperation.Command {
        HelperOperation.Command("/bin/launchctl", ["bootout", "system/" + label])
    }

    /// Moves root-owned junk to the Trash: each item must pass the system allow-list as it resolves right now, then
    /// every usual check (scope, PathGuard, unchanged since the scan).
    public func trashSystemItems(_ candidates: [CleanupCandidate], allowList: SystemPathGuard) -> [UUID: Outcome] {
        var outcomes: [UUID: Outcome] = [:]
        var allowed: [CleanupCandidate] = []
        for candidate in candidates {
            if let path = try? CanonicalPath(candidate.snapshot.path), allowList.allows(path) {
                allowed.append(candidate)
            } else {
                outcomes[candidate.id] = .skipped(.failed("Not in a folder Sweep may clear for the system."))
            }
        }
        return outcomes.merging(remove(allowed)) { $1 }
    }
}
