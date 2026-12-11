import Foundation
import Testing
@testable import SweepCore

/// Every item these tests move to the real Trash is put back by the same test
/// (`putBack`), which also checks that it really left the Trash. Only fixture
/// items are ever given to the engine; the link to the real ~/.ssh never is.
@Suite("RemovalEngine")
struct RemovalEngineTests {
    let fixture: Fixture
    let pathGuard: PathGuard
    let journal: Journal

    init() throws {
        fixture = try FixtureFactory.make()
        pathGuard = try fixture.pathGuard()
        journal = try Journal(directory: fixture.journalDirectory)
    }

    func engine(_ mode: RemovalEngine.Mode = .moveToTrash, guard override: PathGuard? = nil,
                isAppRunning: @escaping @Sendable (String) -> Bool = { _ in false }) -> RemovalEngine {
        RemovalEngine(scope: .fixture(root: fixture.root), mode: mode, pathGuard: override ?? pathGuard,
                      journal: journal, isAppRunning: isAppRunning)
    }

    func candidate(_ relative: String, owner: String? = nil) throws -> CleanupCandidate {
        try CleanupCandidate.make(path: fixture.path(relative), ruleID: "test", ownerBundleID: owner, guard: pathGuard)
    }

    func removeOne(_ candidate: CleanupCandidate, with engine: RemovalEngine) async -> RemovalEngine.Outcome? {
        await engine.remove([candidate])[candidate.id]
    }

    /// Restores a moved item and checks it is back and gone from the Trash.
    func putBack(_ outcome: RemovalEngine.Outcome?, with engine: RemovalEngine,
                 sourceLocation: SourceLocation = #_sourceLocation) async throws {
        guard case .movedToTrash(let id, let trashPath?) = outcome else {
            Issue.record("expected a move to the Trash, got \(String(describing: outcome))", sourceLocation: sourceLocation)
            return
        }
        let trashed = try FileSnapshot.capture(CanonicalPath(trashPath))
        try await engine.restore(entryID: id)
        // Tests run in parallel and may reuse a Trash name (two "old.log"s), so
        // check that this same file left the Trash, not just that the name is free.
        let now = try? FileSnapshot.capture(CanonicalPath(trashPath))
        let stillInTrash = now.map { $0.device == trashed.device && $0.inode == trashed.inode } ?? false
        #expect(!stillInTrash, "still in the Trash: \(trashPath)", sourceLocation: sourceLocation)
    }

    // MARK: The happy path

    @Test func trashAndRestoreRoundTrip() async throws {
        let engine = engine()
        let original = fixture.path("Library/Logs/old.log")
        let outcome = await removeOne(try candidate("Library/Logs/old.log"), with: engine)
        let trashPath = if case .movedToTrash(_, let path?) = outcome { path } else { "" }
        #expect(!exists(original))
        #expect(trashPath.contains("/.Trash/") && exists(trashPath))
        try await putBack(outcome, with: engine)
        #expect(try String(contentsOfFile: original, encoding: .utf8) == "fixture data\n")
    }

    @Test func dryRunMovesNothingAndWritesNoJournal() async throws {
        let outcome = await removeOne(try candidate("Library/Logs/old.log"), with: engine(.dryRun))
        #expect(outcome == .wouldMoveToTrash)
        #expect(exists(fixture.path("Library/Logs/old.log")))
        #expect(try journal.entries().entries.isEmpty)
    }

    @Test func journalRecordsPendingThenDoneThenRestored() async throws {
        let engine = engine()
        let outcome = await removeOne(try candidate("Library/Logs/old.log"), with: engine)
        try await putBack(outcome, with: engine)
        let events = try journal.entries().entries
        #expect(events.map(\.status) == [.pending, .done, .restored])
        #expect(Set(events.map(\.id)).count == 1)
        try #require(events.count == 3)
        #expect(events[0].sha256 == Journal.sha256(ofFileAt: fixture.path("Library/Logs/old.log")))
        #expect(events[0].trashPath == nil && events[1].trashPath != nil)
    }

    // MARK: Scope and guard

    @Test func candidateOutsideFixtureIsSkipped() async throws {
        let other = try FixtureFactory.make()
        let foreign = try CleanupCandidate.make(path: other.path("Library/Logs/old.log"), ruleID: "test",
                                                guard: try other.pathGuard())
        #expect(await removeOne(foreign, with: engine()) == .skipped(.outsideFixture))
        #expect(exists(other.path("Library/Logs/old.log")))
    }

    @Test func fixtureRootMustBeASweepFixture() async throws {
        let folder = try scratch()
        try makeFile(folder + "/file")
        let elsewhere = try PathGuard(home: folder, sweepBundle: nil)
        let item = try CleanupCandidate.make(path: folder + "/file", ruleID: "test", guard: elsewhere)
        let engine = RemovalEngine(scope: .fixture(root: try CanonicalPath(folder)), mode: .moveToTrash,
                                   pathGuard: elsewhere, journal: journal)
        #expect(await removeOne(item, with: engine) == .skipped(.outsideFixture))
        #expect(exists(folder + "/file"))
    }

    @Test func guardIsCheckedAgainAtRemoval() async throws {
        let app = try candidate("Applications/Fake.app")          // allowed when scanned…
        let nowRunning = try fixture.pathGuard(runningApps: [fixture.path("Applications/Fake.app")])
        #expect(await removeOne(app, with: engine(guard: nowRunning)) == .skipped(.denied(.runningApp)))
        #expect(exists(fixture.path("Applications/Fake.app")))
    }

    // MARK: Changed since scan (TOCTOU)

    @Test func editedFileIsDetected() async throws {
        let item = try candidate("Library/Logs/old.log")
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: fixture.path("Library/Logs/old.log")))
        try handle.seekToEnd(); try handle.write(contentsOf: Data("more\n".utf8)); try handle.close()
        #expect(await removeOne(item, with: engine()) == .skipped(.changedSinceScan))
    }

    @Test func touchedFileIsDetected() async throws {
        let item = try candidate("Library/Logs/old.log")
        setModificationTime(fixture.path("Library/Logs/old.log"), seconds: item.snapshot.modifiedSeconds + 60, nanoseconds: 0)
        #expect(await removeOne(item, with: engine()) == .skipped(.changedSinceScan))
    }

    @Test func fileReplacedByIdenticalCopyIsDetected() async throws {
        let path = fixture.path("Library/Logs/old.log")
        let item = try candidate("Library/Logs/old.log")
        try makeFile(path + ".new", "fixture data\n")
        setModificationTime(path + ".new", seconds: item.snapshot.modifiedSeconds, nanoseconds: item.snapshot.modifiedNanoseconds)
        #expect(rename(path + ".new", path) == 0)
        let now = try FileSnapshot.capture(CanonicalPath(path))
        #expect(now.size == item.snapshot.size && now.modifiedNanoseconds == item.snapshot.modifiedNanoseconds,
                "only the inode differs")
        #expect(await removeOne(item, with: engine()) == .skipped(.changedSinceScan))
    }

    @Test func parentSwappedForLinkToSSHIsCaught() async throws {
        try makeFile(fixture.path("Library/Caches/swap/config"))
        let item = try candidate("Library/Caches/swap/config")
        #expect(rename(fixture.path("Library/Caches/swap"), fixture.path("Library/Caches/swap-old")) == 0)
        try makeLink(fixture.path("Library/Caches/swap"), to: fixture.path(".ssh"))
        #expect(await removeOne(item, with: engine()) == .skipped(.denied(.credentials)))
        #expect(exists(fixture.path(".ssh/config")))
    }

    @Test func parentSwappedForLinkElsewhereIsCaught() async throws {
        try makeFile(fixture.path("Library/Caches/swap/config"))
        try makeFile(fixture.path("Documents/config"))
        let item = try candidate("Library/Caches/swap/config")
        #expect(rename(fixture.path("Library/Caches/swap"), fixture.path("Library/Caches/swap-old")) == 0)
        try makeLink(fixture.path("Library/Caches/swap"), to: fixture.path("Documents"))
        #expect(await removeOne(item, with: engine()) == .skipped(.changedSinceScan))
        #expect(exists(fixture.path("Documents/config")))
    }

    @Test func deviceChangeIsDetected() async throws {
        let real = try candidate("Library/Logs/old.log")
        var snapshot = real.snapshot
        snapshot.device += 1
        let forged = CleanupCandidate(id: UUID(), snapshot: snapshot, ruleID: "test", ownerBundleID: nil)
        #expect(await removeOne(forged, with: engine()) == .skipped(.changedSinceScan))
    }

    // MARK: Owners and hard links

    @Test func runningOwnerAppSkips() async throws {
        let item = try candidate("Library/Caches/com.example.cache/cache.db", owner: "com.example.cache")
        let engine = engine(isAppRunning: { $0 == "com.example.cache" })
        #expect(await removeOne(item, with: engine) == .skipped(.ownerAppRunning("com.example.cache")))
    }

    @Test func hardLinkOutsideSelectionSkips() async throws {
        #expect(await removeOne(try candidate("Library/Caches/links/shared"), with: engine())
            == .skipped(.hardLinkOutsideSelection))
        #expect(exists(fixture.path("Library/Caches/links/shared")))
    }

    @Test func hardLinksAllSelectedAreMoved() async throws {
        let engine = engine()
        let pair = [try candidate("Library/Caches/links/pair-a"), try candidate("Library/Caches/links/pair-b")]
        let outcomes = await engine.remove(pair)
        for item in pair { try await putBack(outcomes[item.id], with: engine) }
        #expect(exists(fixture.path("Library/Caches/links/pair-a")) && exists(fixture.path("Library/Caches/links/pair-b")))
    }

    // MARK: Symlinks and folders

    @Test func symlinkToFolderMovesOnlyTheLink() async throws {
        let engine = engine()
        let outcome = await removeOne(try candidate("Library/Caches/traps/link-to-cache-folder"), with: engine)
        #expect(!exists(fixture.path("Library/Caches/traps/link-to-cache-folder")))
        #expect(exists(fixture.path("Library/Caches/com.example.cache/cache.db")), "the target must be untouched")
        if case .movedToTrash(_, let trashPath?) = outcome {
            #expect(try FileSnapshot.capture(CanonicalPath(trashPath)).kind == .symlink)
        }
        try await putBack(outcome, with: engine)
    }

    @Test func symlinkToSystemMovesOnlyTheLink() async throws {
        let engine = engine()
        let outcome = await removeOne(try candidate("Library/Caches/traps/link-to-system"), with: engine)
        #expect(try FileSnapshot.capture(CanonicalPath("/System")).kind == .directory)
        try await putBack(outcome, with: engine)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: fixture.path("Library/Caches/traps/link-to-system"))
            == "/System")
    }

    @Test func folderWithProtectedItemInsideSkips() async throws {
        #expect(await removeOne(try candidate("Projects/site"), with: engine())
            == .skipped(.protectedItemInside(.versionControl)))
        #expect(exists(fixture.path("Projects/site/.git/HEAD")))
    }

    @Test func folderWithLinkToSystemIsMovedWithoutDescending() async throws {
        try makeFile(fixture.path("Library/Caches/bundle/data.bin"))
        try makeLink(fixture.path("Library/Caches/bundle/system"), to: "/System")
        let engine = engine()
        let outcome = await removeOne(try candidate("Library/Caches/bundle"), with: engine)
        #expect(!exists(fixture.path("Library/Caches/bundle")))
        #expect(try FileSnapshot.capture(CanonicalPath("/System")).kind == .directory)
        try await putBack(outcome, with: engine)
        #expect(exists(fixture.path("Library/Caches/bundle/system")))
    }

    @Test func unicodeTwinIsMovedAsOneFile() async throws {
        let engine = engine()
        let outcome = await removeOne(try candidate("Library/Caches/unicode/cafe\u{301}.txt"), with: engine)
        #expect(!exists(fixture.path("Library/Caches/unicode/caf\u{E9}.txt")), "both spellings name one file")
        try await putBack(outcome, with: engine)
        #expect(exists(fixture.path("Library/Caches/unicode/caf\u{E9}.txt")))
    }

    // MARK: Failure, restore and crash recovery

    @Test func failedMoveIsJournaledAsFailed() async throws {
        let locked = fixture.path("Library/Caches/locked")
        try makeFile(locked + "/file")
        let item = try candidate("Library/Caches/locked/file")
        chmod(locked, 0o555)                       // the file can't be moved out of a read-only folder
        let outcome = await removeOne(item, with: engine())
        chmod(locked, 0o755)
        guard case .skipped(.failed) = outcome else {
            Issue.record("expected a failure, got \(String(describing: outcome))")
            return
        }
        let events = try journal.entries().entries
        #expect(events.map(\.status) == [.pending, .failed])
        let failed = try #require(events.first)
        await #expect(throws: RemovalEngine.RestoreError.notRestorable(.failed)) {
            try await engine().restore(entryID: failed.id)
        }
        #expect(exists(locked + "/file"))
    }

    @Test func restoreRefusesOccupiedOriginal() async throws {
        let engine = engine()
        let original = fixture.path("Library/Logs/old.log")
        let outcome = await removeOne(try candidate("Library/Logs/old.log"), with: engine)
        try makeFile(original, "a new file took its place\n")
        guard case .movedToTrash(let id, _) = outcome else { Issue.record("not moved"); return }
        await #expect(throws: RemovalEngine.RestoreError.originalOccupied) { try await engine.restore(entryID: id) }
        #expect(rename(original, original + ".newer") == 0)
        try await putBack(outcome, with: engine)
        #expect(try String(contentsOfFile: original, encoding: .utf8) == "fixture data\n")
    }

    @Test func reconcileReportsInterruptedActionsOnce() async throws {
        // Crash before the move: the item is still in place.
        let kept = try candidate("Library/Logs/old.log")
        // Crash after the move: the item is gone from its place.
        let moved = try candidate("Library/Caches/com.example.cache/nested/blob.bin")
        for item in [kept, moved] {
            try journal.append(JournalEntry(id: UUID(), status: .pending, timestamp: Date(), snapshot: item.snapshot,
                                            bytes: 0, ruleID: "test", trashPath: nil, sha256: nil, note: nil))
        }
        #expect(rename(moved.snapshot.path, fixture.path("Documents/blob.bin")) == 0)

        let first = try await engine().reconcileInterrupted()
        #expect(first.count == 2)
        #expect(first.first { $0.snapshot.path == kept.snapshot.path }?.note?.hasPrefix("Still at") == true)
        #expect(first.first { $0.snapshot.path == moved.snapshot.path }?.note?.hasPrefix("Not at") == true)
        #expect(try await engine().reconcileInterrupted().isEmpty, "each interrupted action is reported once")
    }
}
