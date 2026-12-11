import Foundation

/// Quarantine, for Malware Check: suspicious files are isolated, never deleted. Each one moves into a folder of its
/// own in Sweep's vault and loses every permission, so nothing can run or read it, and the journal keeps its old
/// permissions so Restore can put it back exactly as it was.
extension RemovalEngine {
    public static let quarantineRuleID = "protection.quarantine"

    /// Quarantines each file, after the same checks as a removal (scope, deny list, unchanged since the scan).
    /// A launch agent of the user's is unloaded first, so launchd doesn't restart it while its files move. Only on
    /// the real Mac: a fixture's agents were never loaded.
    /// - Parameters:
    ///   - vault: Sweep's quarantine folder; on the same disk as the files, so each move is a rename.
    ///   - label: what the user saw, such as the launch agent's label; shown on the Quarantine page.
    public func quarantine(_ candidates: [CleanupCandidate], vault: String, label: String) -> [UUID: Outcome] {
        var outcomes: [UUID: Outcome] = [:]
        for candidate in candidates {
            let outcome = isolate(candidate, in: vault, label: label, ruleID: Self.quarantineRuleID, lock: true)
            log.notice("quarantine \(candidate.snapshot.path, privacy: .private): \(String(describing: outcome), privacy: .public)")
            outcomes[candidate.id] = outcome
        }
        return outcomes
    }

    public static let disableRuleID = "performance.disable"

    /// Turns off a launch agent the reversible way: unloaded (Release, real disk), then its plist moves into Sweep's
    /// Disabled folder, journaled, keeping its permissions. Restore puts it back; it loads again at the next login.
    public func disable(_ candidates: [CleanupCandidate], folder: String, label: String) -> [UUID: Outcome] {
        var outcomes: [UUID: Outcome] = [:]
        for candidate in candidates {
            let outcome = isolate(candidate, in: folder, label: label, ruleID: Self.disableRuleID, lock: false)
            log.notice("disable \(candidate.snapshot.path, privacy: .private): \(String(describing: outcome), privacy: .public)")
            outcomes[candidate.id] = outcome
        }
        return outcomes
    }

    /// Moves one file into `<vault>/<entry id>/`. `lock` (quarantine) also removes every permission.
    private func isolate(_ candidate: CleanupCandidate, in vault: String, label: String, ruleID: String,
                         lock: Bool) -> Outcome {
        let path: CanonicalPath, current: FileSnapshot
        switch recheck(candidate) {
        case .success(let checked): (path, current) = checked
        case .failure(let refusal): return .skipped(refusal.reason)
        }
        guard current.kind == .file else { return .skipped(.failed("Only single files are quarantined, not folders.")) }
        guard current.linkCount <= 1 else { return .skipped(.hardLinkOutsideSelection) }
        guard mode != .dryRun, !isPreview, let journal else { return .wouldQuarantine }

        var info = stat()
        guard lstat(path.path, &info) == 0 else { return .skipped(.changedSinceScan) }
        let pending = JournalEntry(id: UUID(), status: .pending, timestamp: Date(), snapshot: current,
                                   bytes: current.allocatedBytes, ruleID: ruleID, trashPath: nil,
                                   sha256: Journal.sha256(ofFileAt: path.path), note: label,
                                   posixMode: UInt16(info.st_mode & 0o7777))
        do { try journal.append(pending) } catch {
            return .skipped(.failed("Couldn't write the journal: \(error.localizedDescription)"))
        }

        #if !DEBUG   // Debug builds have no real-disk scope at all
        if case .realDisk? = scope, path.path.hasPrefix(NSHomeDirectory() + "/Library/LaunchAgents/") {
            // Fails harmlessly when the agent isn't loaded.
            _ = ExternalCommand.output("/bin/launchctl", ["bootout", "gui/\(getuid())", path.path])
        }
        #endif

        let folder = vault + "/" + pending.id.uuidString
        let destination = folder + "/" + (path.path as NSString).lastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            try? journal.append(pending.next(.failed, note: error.localizedDescription))
            return .skipped(.failed(error.localizedDescription))
        }
        // rename(2): one atomic step on the same disk; it refuses (rather than copies) across disks.
        guard rename(path.path, destination) == 0 else {
            let reason = errno == EXDEV ? "It's on another disk from Sweep's quarantine." : String(cString: strerror(errno))
            try? journal.append(pending.next(.failed, note: reason))
            return .skipped(errno == EXDEV ? .crossesDevice : .failed(reason))
        }
        if lock { chmod(destination, 0) }
        do { try journal.append(pending.next(.done, trashPath: destination, note: label)) } catch {
            log.error("Quarantined, but couldn't journal it: \(error.localizedDescription, privacy: .public)")
        }
        return .quarantined(entryID: pending.id, vaultPath: destination)
    }
}
