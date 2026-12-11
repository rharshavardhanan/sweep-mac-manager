import Foundation
import Testing
@testable import SweepCore

@Suite("Preview engine: sees real paths, changes nothing")
struct PreviewEngineTests {
    let fixture: Fixture

    init() throws { fixture = try FixtureFactory.make() }

    func scannedItems() async throws -> [CleanupItem] {
        try await CleanupScanner(rules: CleanupRules.load(), home: fixture.home, temporary: fixture.temporary,
                                 pathGuard: fixture.pathGuard(), runningApps: { [] }).scan().items
    }

    @Test func previewNeverMoves() async throws {
        let candidates = try await scannedItems().map(\.candidate)
        #expect(candidates.count > 15)
        let engine = RemovalEngine.preview(pathGuard: try fixture.pathGuard())
        let outcomes = await engine.remove(candidates)

        #expect(outcomes.count == candidates.count)
        for outcome in outcomes.values {
            switch outcome {
            case .wouldMoveToTrash, .skipped: break
            case .movedToTrash, .replacedWithClone, .wouldReplaceWithClone, .quarantined, .wouldQuarantine, .deleted:
                Issue.record("the preview did something else: \(outcome)")
            }
        }
        for candidate in candidates {
            let now = try FileSnapshot.capture(CanonicalPath(candidate.snapshot.path))
            #expect(now.sameFile(as: candidate.snapshot), "\(candidate.snapshot.path) changed")
        }
    }

    @Test func previewWritesNoJournal() async throws {
        let candidates = try await scannedItems().map(\.candidate)
        _ = await RemovalEngine.preview(pathGuard: try fixture.pathGuard()).remove(candidates)
        #expect(!FileManager.default.fileExists(atPath: fixture.journalDirectory.path))
        #expect(try await RemovalEngine.preview(pathGuard: fixture.pathGuard()).reconcileInterrupted().isEmpty)
    }

    @Test func previewRefusesToRestore() async throws {
        let engine = RemovalEngine.preview(pathGuard: try fixture.pathGuard())
        await #expect(throws: RemovalEngine.RestoreError.outsideScope) { try await engine.restore(entryID: UUID()) }
    }

    @Test func previewStillSkipsWhatTheEngineSkips() async throws {
        let guardian = try fixture.pathGuard()
        let chrome = try CleanupCandidate.make(path: fixture.path("Library/Caches/Google"), ruleID: "user-caches",
                                               ownerBundleID: "com.google.Chrome", guard: guardian)
        let twin = try CleanupCandidate.make(path: fixture.path("Library/Caches/links/shared"), ruleID: "user-caches",
                                             guard: guardian)
        let changed = try CleanupCandidate.make(path: fixture.path("Library/Logs/old.log"), ruleID: "user-logs",
                                                guard: guardian)
        try Data("grew after the scan\n".utf8).write(to: URL(fileURLWithPath: fixture.path("Library/Logs/old.log")))

        let engine = RemovalEngine.preview(pathGuard: guardian, isAppRunning: { $0 == "com.google.Chrome" })
        let outcomes = await engine.remove([chrome, twin, changed])
        #expect(outcomes[chrome.id] == .skipped(.ownerAppRunning("com.google.Chrome")))
        #expect(outcomes[twin.id] == .skipped(.hardLinkOutsideSelection))
        #expect(outcomes[changed.id] == .skipped(.changedSinceScan))
    }

    @Test func existingJournalDoesNotCreateTheFolder() throws {
        let folder = URL(fileURLWithPath: fixture.root.path + "/no-history-yet", isDirectory: true)
        #expect(Journal.existing(directory: folder) == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.path))

        let journal = try Journal(directory: folder)
        let snapshot = try FileSnapshot.capture(CanonicalPath(fixture.path("Library/Logs/old.log")))
        try journal.append(JournalEntry(id: UUID(), status: .done, timestamp: .now, snapshot: snapshot, bytes: 4096,
                                        ruleID: "user-logs", trashPath: nil, sha256: nil, note: nil))
        #expect(try Journal.existing(directory: folder)?.latest().count == 1)
    }
}
