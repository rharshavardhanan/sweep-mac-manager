import Darwin
import Foundation
import Testing
@testable import SweepCore

/// Permanent delete goes through the same door and the same checks as a move to the Trash, and journals
/// `pending → deleted`. From History it deletes only the very file Sweep moved. Fixture files only; anything a test
/// leaves in the real Trash it takes back out (with a move, never a deletion).
@Suite struct PermanentDeleteTests {
    let fixture: Fixture
    let pathGuard: PathGuard
    let journal: Journal

    init() throws {
        fixture = try FixtureFactory.make()
        pathGuard = try fixture.pathGuard()
        journal = try Journal(directory: fixture.journalDirectory)
    }

    func engine(_ mode: RemovalEngine.Mode) -> RemovalEngine {
        RemovalEngine(scope: .fixture(root: fixture.root), mode: mode, pathGuard: pathGuard, journal: journal)
    }

    func candidate(_ relative: String) throws -> CleanupCandidate {
        try CleanupCandidate.make(path: fixture.path(relative), ruleID: "test", guard: pathGuard)
    }

    func statuses(_ id: UUID) throws -> [JournalEntry.Status] {
        try journal.entries().entries.filter { $0.id == id }.map(\.status)
    }

    @Test func deleteModeRemovesAndJournals() async throws {
        let path = fixture.path("Library/Logs/old.log")
        let item = try candidate("Library/Logs/old.log")

        #expect(await engine(.dryRun).remove([item])[item.id] == .wouldMoveToTrash)
        #expect(await RemovalEngine.preview(pathGuard: pathGuard).remove([item])[item.id] == .wouldMoveToTrash)
        #expect(exists(path))

        let outcome = await engine(.deletePermanently).remove([item])[item.id]
        guard case .deleted(let id)? = outcome else { Issue.record("got \(String(describing: outcome))"); return }
        #expect(!exists(path))
        #expect(try statuses(id) == [.pending, .deleted])
    }

    @Test func deletesFromTheTrashOnlyTheFileItMoved() async throws {
        let engine = engine(.moveToTrash)
        let first = try candidate("Library/Logs/old.log")
        guard case .movedToTrash(let id, let trashPath?)? = await engine.remove([first])[first.id] else {
            Issue.record("not moved"); return
        }
        try await engine.deletePermanently(entryID: id)
        #expect(!exists(trashPath))
        #expect(try statuses(id) == [.pending, .done, .deleted])
        await #expect(throws: RemovalEngine.RestoreError.notRestorable(.deleted)) { try await engine.restore(entryID: id) }

        // A different file now sits where Sweep left the second one: it is refused and left alone.
        let second = try candidate("Library/Caches/com.example.cache")
        guard case .movedToTrash(let id2, let trash2?)? = await engine.remove([second])[second.id] else {
            Issue.record("not moved"); return
        }
        let parked = fixture.path("parked-original")
        #expect(rename(trash2, parked) == 0)
        try makeFile(trash2, "someone else's")
        await #expect(throws: RemovalEngine.RestoreError.trashItemChanged) { try await engine.deletePermanently(entryID: id2) }
        #expect(exists(trash2))
        // Take both back out of the real Trash.
        #expect(rename(trash2, fixture.path("impostor")) == 0)
        #expect(rename(parked, fixture.path("Library/Caches/com.example.cache")) == 0)
    }

    @Test func deletesFromTheVaultAndItsFolder() async throws {
        let engine = engine(.moveToTrash)
        let vault = fixture.root.path + "/Quarantine"
        let item = try candidate("Library/LaunchAgents/com.evil.updater.plist")
        guard case .quarantined(let id, let held)? = await engine.quarantine([item], vault: vault, label: "x")[item.id] else {
            Issue.record("not quarantined"); return
        }
        try await engine.deletePermanently(entryID: id)
        #expect(!exists(held))
        #expect(!exists((held as NSString).deletingLastPathComponent), "its own vault folder goes too")
        #expect(try statuses(id) == [.pending, .done, .deleted])
    }

    @Test func removeSweepDataTakesOnlySweepsOwnFolder() async throws {
        let support = fixture.path("Library/Application Support/Sweep")
        try makeFile(support + "/History/journal.jsonl", "{}")
        #expect(await engine(.dryRun).removeSweepData() == .wouldMoveToTrash)
        #expect(exists(support))

        let outcome = await engine(.moveToTrash).removeSweepData()
        guard case .movedToTrash(_, let trashPath?)? = Optional(outcome) else { Issue.record("got \(outcome)"); return }
        #expect(!exists(support))
        #expect(rename(trashPath, support) == 0, "back out of the real Trash")

        // Outside a fixture's scope (another home), nothing moves.
        let other = try FixtureFactory.make()
        try makeFile(other.path("Library/Application Support/Sweep/x"))
        let foreign = RemovalEngine(scope: .fixture(root: fixture.root), mode: .moveToTrash,
                                    pathGuard: try other.pathGuard(), journal: journal)
        #expect(await foreign.removeSweepData() == .skipped(.outsideFixture))
        #expect(exists(other.path("Library/Application Support/Sweep/x")))
    }
}
