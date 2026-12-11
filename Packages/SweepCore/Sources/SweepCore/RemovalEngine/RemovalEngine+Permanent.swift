import Darwin
import Foundation

/// The two ways Sweep removes something for good, both pressed by the user and both confirmed first:
/// Delete Permanently on an item Sweep already put in the Trash or the vault, and Uninstall Sweep, which takes
/// Sweep's own support folder away (to the Trash, so even that can be undone in the Finder).
extension RemovalEngine {
    /// Deletes, for good, an item Sweep moved earlier (to the Trash, the quarantine vault or the Disabled folder).
    /// Only the very file it moved: the item there must still have the device and inode the journal recorded, and
    /// it must have come from inside this engine's scope.
    public func deletePermanently(entryID: UUID) throws {
        guard !isPreview, mode != .dryRun, let journal else { throw RestoreError.outsideScope }
        guard let entry = try journal.latest()[entryID] else { throw RestoreError.notFound }
        guard entry.status == .done, let heldPath = entry.trashPath else { throw RestoreError.notRestorable(entry.status) }
        guard let original = try? CanonicalPath(entry.snapshot.path) else { throw RestoreError.outsideScope }
        // The folder it came from may be gone; then judge the scope by the recorded path itself.
        guard isInScope(original) else { throw RestoreError.outsideScope }

        // For a clone replacement, the Trash holds the duplicate's old copy (a different inode from the snapshot,
        // which is the clone now in its place), so only the name can be checked there.
        let expected: (device: Int32, inode: UInt64)? = entry.cloneOf == nil ? (entry.snapshot.device, entry.snapshot.inode) : nil
        guard let held = try? FileSnapshot.capture(CanonicalPath(heldPath)),
              expected.map({ held.device == $0.device && held.inode == $0.inode }) ?? true else {
            throw RestoreError.trashItemChanged
        }
        do {
            try FileManager.default.removeItem(at: URL(fileURLWithPath: held.path, isDirectory: held.kind == .directory))
        } catch {
            throw RestoreError.failed(error.localizedDescription)
        }
        // A vault item lives in a folder named after its entry; that folder goes too (rmdir only removes it if empty).
        let parent = (held.path as NSString).deletingLastPathComponent
        if (parent as NSString).lastPathComponent == entry.id.uuidString { rmdir(parent) }
        try journal.append(entry.next(.deleted))
        log.notice("deleted permanently \(held.path, privacy: .private)")
    }

    /// Uninstall Sweep: moves `<home>/Library/Application Support/Sweep` (History, the vault, the Disabled folder)
    /// to the Trash. It is the one path PathGuard's "Sweep's own data" rule is set aside for, and it accepts no other.
    /// No journal entry: the journal is inside the folder that moves.
    public func removeSweepData() -> Outcome {
        guard let path = try? CanonicalPath(pathGuard.home.path + "/Library/Application Support/Sweep") else {
            return .skipped(.changedSinceScan)
        }
        guard isInScope(path) else { return .skipped(.outsideFixture) }
        guard let current = try? FileSnapshot.capture(path), current.kind == .directory else {
            return .skipped(.failed("Sweep has no data folder to remove."))
        }
        guard mode != .dryRun, !isPreview else { return .wouldMoveToTrash }
        var resulting: NSURL?
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: path.path, isDirectory: true), resultingItemURL: &resulting)
        } catch {
            return .skipped(.failed(error.localizedDescription))
        }
        log.notice("moved Sweep's data to the Trash")
        return .movedToTrash(entryID: UUID(), trashPath: resulting?.path)
    }
}
