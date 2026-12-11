import Darwin
import Foundation
import os

/// The one door. The only code in Sweep that may move a user's file anywhere.
///
/// For each candidate it repeats every safety check right before acting, and
/// any failed check skips the item with a reason. It writes a journal entry to
/// disk before moving anything, moves only to the Trash (so everything can be
/// put back), and can restore what it moved.
public actor RemovalEngine {
    public enum Scope: Sendable {
        /// Only items inside this `/private/tmp/SweepFixture-<uuid>` folder.
        case fixture(root: CanonicalPath)
        #if !DEBUG
        /// The real disk. Does not exist in Debug builds, so it can't be used there by mistake.
        case realDisk
        #endif
    }

    /// `deletePermanently` is the off-by-default Settings choice (README, Safety model): same checks, same journal-first
    /// order, but the item is removed instead of moved to the Trash, so it can't be restored.
    public enum Mode: Sendable { case dryRun, moveToTrash, deletePermanently }

    public enum SkipReason: Sendable, Equatable {
        case outsideFixture
        case denied(PathGuard.Reason)
        case changedSinceScan
        case ownerAppRunning(String)
        case hardLinkOutsideSelection
        case protectedItemInside(PathGuard.Reason)
        case crossesDevice
        /// Replace with clone: the two files no longer have the same bytes.
        case contentsDiffer
        case failed(String)
    }

    public enum Outcome: Sendable, Equatable {
        case movedToTrash(entryID: UUID, trashPath: String?)
        case wouldMoveToTrash
        /// The duplicate is now a clone of the kept copy; its old copy is in the Trash.
        case replacedWithClone(entryID: UUID, backupTrashPath: String?)
        case wouldReplaceWithClone
        /// Moved into one of Sweep's holding folders: the quarantine vault, with every permission removed (Malware
        /// Check), or the Disabled folder, permissions kept (Performance › Login Items).
        case quarantined(entryID: UUID, vaultPath: String)
        case wouldQuarantine
        /// Removed for good (removal mode Permanent).
        case deleted(entryID: UUID)
        case skipped(SkipReason)
    }

    public enum RestoreError: Error, Sendable, Equatable {
        case notFound
        case notRestorable(JournalEntry.Status)
        case outsideScope
        case originalOccupied
        case trashItemChanged
        /// The file at the original place isn't the clone Sweep left there any more.
        case originalChanged
        case failed(String)
    }

    /// Which file on which disk: two names with the same FileID are hard links.
    private struct FileID: Hashable {
        let device: Int32, inode: UInt64
        init(_ snapshot: FileSnapshot) { device = snapshot.device; inode = snapshot.inode }
    }

    /// Nil only for the preview engine.
    let scope: Scope?
    let mode: Mode
    let pathGuard: PathGuard
    /// Nil only for the preview engine, which never writes anything.
    let journal: Journal?
    let isPreview: Bool
    private let isAppRunning: @Sendable (String) -> Bool
    let log = Logger(subsystem: "io.github.rharshavardhanan.Sweep", category: "RemovalEngine")

    public init(scope: Scope, mode: Mode, pathGuard: PathGuard, journal: Journal,
                isAppRunning: @escaping @Sendable (String) -> Bool = { _ in false }) {
        self.scope = scope
        self.mode = mode
        self.pathGuard = pathGuard
        self.journal = journal
        self.isPreview = false
        self.isAppRunning = isAppRunning
    }

    /// An engine that may look at any path, in any build, and can change none.
    ///
    /// It runs every check up to the dry-run stop and reports what it would
    /// do. It has no mode to switch, no journal to write, and refuses to
    /// restore, so it is how Sweep previews a cleanup of the real Mac.
    public static func preview(pathGuard: PathGuard,
                               isAppRunning: @escaping @Sendable (String) -> Bool = { _ in false }) -> RemovalEngine {
        RemovalEngine(previewing: pathGuard, isAppRunning: isAppRunning)
    }

    private init(previewing pathGuard: PathGuard, isAppRunning: @escaping @Sendable (String) -> Bool) {
        scope = nil
        mode = .dryRun
        self.pathGuard = pathGuard
        journal = nil
        isPreview = true
        self.isAppRunning = isAppRunning
    }

    /// Runs the full pipeline for each candidate, one at a time.
    public func remove(_ candidates: [CleanupCandidate]) -> [UUID: Outcome] {
        // How many names of each hard-linked file are in this selection.
        var selectedNames: [FileID: Int] = [:]
        for candidate in candidates where candidate.snapshot.kind == .file {
            selectedNames[FileID(candidate.snapshot), default: 0] += 1
        }
        var outcomes: [UUID: Outcome] = [:]
        for candidate in candidates {
            let outcome = removeOne(candidate, selectedNames: selectedNames)
            log.notice("\(candidate.snapshot.path, privacy: .private): \(String(describing: outcome), privacy: .public)")
            outcomes[candidate.id] = outcome
        }
        return outcomes
    }

    /// Steps 1–3 for any action: in scope, not denied, and still the same file it was at scan time.
    func recheck(_ candidate: CleanupCandidate) -> Result<(path: CanonicalPath, current: FileSnapshot), Refusal> {
        let scanned = candidate.snapshot

        // 1. Scope (in Debug builds: the fixture only).
        guard let path = try? CanonicalPath(scanned.path) else { return .failure(Refusal(reason: .changedSinceScan)) }
        guard isInScope(path) else { return .failure(Refusal(reason: .outsideFixture)) }

        // 2. The deny list, again, on the path as it resolves right now.
        if case .denied(let reason) = pathGuard.check(path) { return .failure(Refusal(reason: .denied(reason))) }

        // 3. The five facts, re-read without following links.
        guard let current = try? FileSnapshot.capture(path), current.sameFile(as: scanned) else {
            return .failure(Refusal(reason: .changedSinceScan))
        }
        return .success((path, current))
    }

    private func removeOne(_ candidate: CleanupCandidate, selectedNames: [FileID: Int]) -> Outcome {
        let path: CanonicalPath, current: FileSnapshot
        switch recheck(candidate) {
        case .success(let checked): (path, current) = checked
        case .failure(let refusal): return .skipped(refusal.reason)
        }

        // 4. The owning app must not be running.
        if let owner = candidate.ownerBundleID, isAppRunning(owner) { return .skipped(.ownerAppRunning(owner)) }

        // 5. A hard-linked file moves only if every one of its names is selected.
        if current.kind == .file, current.linkCount > 1,
           selectedNames[FileID(current), default: 0] < Int(current.linkCount) {
            return .skipped(.hardLinkOutsideSelection)
        }

        // 6. A folder moves only if nothing inside it is protected or on another disk.
        var bytes = current.allocatedBytes
        if current.kind == .directory {
            switch inspectFolder(path, device: current.device) {
            case .success(let inside): bytes += inside
            case .failure(let reason): return .skipped(reason.reason)
            }
        }

        // 7. Dry run stops before writing or moving anything. The preview engine
        // always stops here, and has no journal to go further with anyway.
        guard mode != .dryRun, !isPreview, let journal else { return .wouldMoveToTrash }

        // 8. The journal entry is on disk before anything moves.
        let pending = JournalEntry(id: UUID(), status: .pending, timestamp: Date(), snapshot: current, bytes: bytes,
                                   ruleID: candidate.ruleID, trashPath: nil,
                                   sha256: current.kind == .file ? Journal.sha256(ofFileAt: path.path) : nil, note: nil)
        do { try journal.append(pending) } catch {
            return .skipped(.failed("Couldn't write the journal: \(error.localizedDescription)"))
        }

        // 9. Move to the Trash. The URL says outright whether this is a folder:
        // a symlink never gets a trailing "/", which would make macOS follow it.
        let url = URL(fileURLWithPath: path.path, isDirectory: current.kind == .directory)
        if mode == .deletePermanently {
            // removeItem acts on a symlink itself, never on what it points to.
            do { try FileManager.default.removeItem(at: url) } catch {
                try? journal.append(pending.next(.failed, note: error.localizedDescription))
                return .skipped(.failed(error.localizedDescription))
            }
            do { try journal.append(pending.next(.deleted)) } catch {
                log.error("Deleted, but couldn't journal it: \(error.localizedDescription, privacy: .public)")
            }
            return .deleted(entryID: pending.id)
        }
        var resulting: NSURL?
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        } catch {
            try? journal.append(pending.next(.failed, note: error.localizedDescription))
            return .skipped(.failed(error.localizedDescription))
        }

        // 10. Record where it went. If this write fails, launch-time reconcile reports it.
        let trashPath = resulting?.path
        do { try journal.append(pending.next(.done, trashPath: trashPath)) } catch {
            log.error("Moved, but couldn't journal it: \(error.localizedDescription, privacy: .public)")
        }
        return .movedToTrash(entryID: pending.id, trashPath: trashPath)
    }

    /// Puts a moved item back where it was, if that place is still free and
    /// the item in the Trash is still the same file.
    public func restore(entryID: UUID) throws {
        guard !isPreview, let journal else { throw RestoreError.outsideScope }
        guard let entry = try journal.latest()[entryID] else { throw RestoreError.notFound }
        guard entry.status == .done, let trashPath = entry.trashPath else {
            throw RestoreError.notRestorable(entry.status)
        }
        guard let original = try? CanonicalPath(entry.snapshot.path) else {
            throw RestoreError.failed("The folder it came from no longer exists.")
        }
        guard isInScope(original) else { throw RestoreError.outsideScope }
        if entry.cloneOf != nil { return try restoreReplaced(entry, at: original, backup: trashPath, journal: journal) }
        var info = stat()
        guard lstat(original.path, &info) != 0, errno == ENOENT else { throw RestoreError.originalOccupied }
        guard let inTrash = try? FileSnapshot.capture(CanonicalPath(trashPath)),
              inTrash.device == entry.snapshot.device, inTrash.inode == entry.snapshot.inode else {
            throw RestoreError.trashItemChanged
        }
        do {
            try FileManager.default.moveItem(atPath: inTrash.path, toPath: original.path)
        } catch {
            throw RestoreError.failed(error.localizedDescription)
        }
        // A quarantined file gets its permissions back, and its now-empty vault folder goes.
        if let mode = entry.posixMode {
            chmod(original.path, mode_t(mode))
            rmdir((inTrash.path as NSString).deletingLastPathComponent)
        }
        try journal.append(entry.next(.restored))
    }

    /// Finds actions that were started but never finished (the app quit or
    /// crashed in between), records each as interrupted, and returns them so
    /// the user can be told where each item actually is. Each is reported once.
    public func reconcileInterrupted() throws -> [JournalEntry] {
        guard let journal else { return [] }
        var reported: [JournalEntry] = []
        for entry in try journal.latest().values where entry.status == .pending {
            let now = try? FileSnapshot.capture(CanonicalPath(entry.snapshot.path))
            let stillThere = now?.device == entry.snapshot.device && now?.inode == entry.snapshot.inode
            let note = stillThere
                ? "Still at its original location. It was not moved."
                : entry.cloneOf != nil
                    ? "Not at its original location. Look for \((entry.note.map { ($0 as NSString).lastPathComponent }) ?? "a hidden .sweep-backup file") next to it, or in the Trash."
                    : "Not at its original location. Look for it in the Trash."
            let event = entry.next(.interrupted, note: note)
            try journal.append(event)
            reported.append(event)
        }
        return reported.sorted { $0.snapshot.path < $1.snapshot.path }
    }

    /// Swaps a duplicate for an APFS clone of the copy being kept, so the two share their blocks.
    /// The spec's eight steps, in order; any failure puts the original back. Its old copy goes to the
    /// Trash, so Restore (or the Finder) can bring it back.
    public func replaceWithClone(keep: CleanupCandidate, duplicate: CleanupCandidate) -> Outcome {
        let outcome = replaceOne(keep: keep, duplicate: duplicate)
        log.notice("\(duplicate.snapshot.path, privacy: .private): \(String(describing: outcome), privacy: .public)")
        return outcome
    }

    private func replaceOne(keep: CleanupCandidate, duplicate: CleanupCandidate) -> Outcome {
        // 1. Both pass scope, PathGuard and the five-fact re-read; both are plain files on one disk;
        // the duplicate has no other name (a hard link would keep the old blocks alive anyway).
        let kept: (path: CanonicalPath, current: FileSnapshot), dup: (path: CanonicalPath, current: FileSnapshot)
        switch (recheck(keep), recheck(duplicate)) {
        case (.success(let k), .success(let d)): (kept, dup) = (k, d)
        case (.failure(let refusal), _), (_, .failure(let refusal)): return .skipped(refusal.reason)
        }
        guard kept.current.kind == .file, dup.current.kind == .file else {
            return .skipped(.failed("Only files can be replaced with clones."))
        }
        guard kept.current.device == dup.current.device else { return .skipped(.crossesDevice) }
        guard dup.current.linkCount == 1, kept.current.inode != dup.current.inode else {
            return .skipped(.hardLinkOutsideSelection)
        }

        // 2. The same bytes, compared again in full.
        guard FileHasher.sameBytes(kept.path.path, dup.path.path) else { return .skipped(.contentsDiffer) }
        guard mode != .dryRun, !isPreview, let journal else { return .wouldReplaceWithClone }

        let original = dup.path.path, folder = (original as NSString).deletingLastPathComponent
        let tag = UUID().uuidString
        let clone = folder + "/.sweep-clone-" + tag, backup = folder + "/.sweep-backup-" + tag

        // 3. The clone, made next to the duplicate (same folder, same disk).
        guard clonefile(kept.path.path, clone, UInt32(CLONE_NOFOLLOW)) == 0 else {
            return .skipped(.failed("Couldn't make the clone: \(String(cString: strerror(errno)))."))
        }

        // 4. The duplicate's own metadata onto the clone: tags and other extended attributes, ACL,
        // permissions, flags, modification and access dates, then the creation date.
        guard copyfile(original, clone, nil, copyfile_flags_t(COPYFILE_METADATA | COPYFILE_STAT)) == 0,
              Self.copyCreationDate(from: original, to: clone) else {
            return .skipped(.failed("Couldn't copy its dates, tags and permissions. \(discard(clone))"))
        }

        // 5. The journal entry is on disk before anything is renamed. Its note names the backup,
        // so an interrupted swap can say where the original was set aside.
        guard let sha256 = FileHasher.sha256(of: original) else {
            return .skipped(.failed("Couldn't read it. \(discard(clone))"))
        }
        let pending = JournalEntry(id: UUID(), status: .pending, timestamp: Date(), snapshot: dup.current,
                                   bytes: dup.current.allocatedBytes, ruleID: "clone-replace", trashPath: nil,
                                   sha256: sha256, note: backup, cloneOf: kept.path.path)
        do { try journal.append(pending) } catch {
            return .skipped(.failed("Couldn't write the journal: \(error.localizedDescription) \(discard(clone))"))
        }
        func fail(_ message: String) -> Outcome {
            try? journal.append(pending.next(.failed, note: message))
            return .skipped(.failed(message))
        }

        // 6. Set the duplicate aside (and check it's still the file that was compared), then put the clone in its place.
        guard rename(original, backup) == 0 else {
            return fail("Couldn't set the original aside: \(String(cString: strerror(errno))). \(discard(clone))")
        }
        guard let setAside = try? FileSnapshot.capture(CanonicalPath(trusted: backup)),
              setAside.device == dup.current.device, setAside.inode == dup.current.inode,
              setAside.size == dup.current.size, setAside.modifiedSeconds == dup.current.modifiedSeconds,
              setAside.modifiedNanoseconds == dup.current.modifiedNanoseconds else {
            return fail(putBack(backup, at: original, clone: clone, cloneInPlace: false, reason: "It changed during the swap"))
        }
        guard rename(clone, original) == 0 else {
            return fail(putBack(backup, at: original, clone: clone, cloneInPlace: false, reason: "Couldn't move the clone in"))
        }

        // 7. The file now at the original place must have exactly the duplicate's bytes.
        guard FileHasher.sha256(of: original) == sha256 else {
            return fail(putBack(backup, at: original, clone: clone, cloneInPlace: true, reason: "The clone didn't match"))
        }

        // 8. The old copy goes to the Trash, recoverable.
        var resulting: NSURL?
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: backup, isDirectory: false), resultingItemURL: &resulting)
        } catch {
            return fail(putBack(backup, at: original, clone: clone, cloneInPlace: true,
                                reason: "Couldn't move the old copy to the Trash (\(error.localizedDescription))"))
        }
        let trashPath = resulting?.path
        do { try journal.append(pending.next(.done, trashPath: trashPath)) } catch {
            log.error("Replaced, but couldn't journal it: \(error.localizedDescription, privacy: .public)")
        }
        return .replacedWithClone(entryID: pending.id, backupTrashPath: trashPath)
    }

    /// Undoes a half-done swap: the clone (if it's in place) steps aside, the original returns, the clone is discarded.
    private func putBack(_ backup: String, at original: String, clone: String, cloneInPlace: Bool, reason: String) -> String {
        if cloneInPlace, rename(original, clone) != 0 {
            return "\(reason). The original is safe as \((backup as NSString).lastPathComponent) next to it."
        }
        guard rename(backup, original) == 0 else {
            return "\(reason). The original is safe as \((backup as NSString).lastPathComponent) next to it."
        }
        return "\(reason), so the original was put back. \(discard(clone))"
    }

    /// Sweep's own temporary clone goes to the Trash like everything else. Says where it is if that fails.
    private func discard(_ clone: String) -> String {
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: clone, isDirectory: false), resultingItemURL: nil)
            return ""
        } catch {
            return "A temporary file, \((clone as NSString).lastPathComponent), was left next to it."
        }
    }

    /// `copyfile` copies every date but creation; this copies that one, never through a link.
    private static func copyCreationDate(from source: String, to destination: String) -> Bool {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_CRTIME)
        var buffer = [UInt8](repeating: 0, count: 4 + MemoryLayout<timespec>.size)
        guard getattrlist(source, &request, &buffer, buffer.count, UInt32(FSOPT_NOFOLLOW)) == 0 else { return false }
        var created = buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: timespec.self) }
        return setattrlist(destination, &request, &created, MemoryLayout<timespec>.size, UInt32(FSOPT_NOFOLLOW)) == 0
    }

    /// Restore for a clone swap: the clone (still exactly as Sweep left it) goes to the Trash,
    /// and the original comes back from the Trash to its place.
    private func restoreReplaced(_ entry: JournalEntry, at original: CanonicalPath, backup: String, journal: Journal) throws {
        guard FileHasher.sha256(of: original.path) == entry.sha256 else { throw RestoreError.originalChanged }
        guard let inTrash = try? FileSnapshot.capture(CanonicalPath(backup)),
              inTrash.device == entry.snapshot.device, inTrash.inode == entry.snapshot.inode else {
            throw RestoreError.trashItemChanged
        }
        var trashedClone: NSURL?
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: original.path, isDirectory: false),
                                              resultingItemURL: &trashedClone)
        } catch {
            throw RestoreError.failed(error.localizedDescription)
        }
        do {
            try FileManager.default.moveItem(atPath: inTrash.path, toPath: original.path)
        } catch {
            if let clone = trashedClone?.path { try? FileManager.default.moveItem(atPath: clone, toPath: original.path) }
            throw RestoreError.failed(error.localizedDescription)
        }
        try journal.append(entry.next(.restored))
    }

    func isInScope(_ path: CanonicalPath) -> Bool {
        // The preview may look anywhere: it stops at the dry-run step and can't restore.
        guard let scope else { return isPreview }
        switch scope {
        case .fixture(let root):
            let names = root.key.split(separator: "/")
            let isSweepFixture = names.count == 3 && names[0] == "private" && names[1] == "tmp"
                && names[2].hasPrefix("sweepfixture-")
            return isSweepFixture && path.isAtOrUnder(root) && path.key != root.key
        #if !DEBUG
        case .realDisk:
            return true
        #endif
        }
    }

    struct Refusal: Error { let reason: SkipReason }

    /// Walks everything inside a folder without following links. Fails on the
    /// first protected item or anything on another disk; otherwise returns the
    /// disk space the contents use. Items "inside an app" are fine here,
    /// because an app inside the folder moves whole along with it.
    private func inspectFolder(_ folder: CanonicalPath, device: Int32) -> Result<Int64, Refusal> {
        var total: Int64 = 0
        var toVisit = [folder]
        while let current = toVisit.popLast() {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: current.path) else {
                return .failure(Refusal(reason: .failed("Couldn't look inside \(current.path).")))
            }
            for name in names {
                let child = CanonicalPath(trusted: current.path + "/" + name)
                if case .denied(let reason) = pathGuard.check(child), reason != .insideAppBundle {
                    return .failure(Refusal(reason: .protectedItemInside(reason)))
                }
                guard let info = try? FileSnapshot.capture(child) else {
                    return .failure(Refusal(reason: .changedSinceScan))
                }
                guard info.device == device else { return .failure(Refusal(reason: .crossesDevice)) }
                total += info.allocatedBytes
                if info.kind == .directory { toVisit.append(child) }
            }
        }
        return .success(total)
    }
}
