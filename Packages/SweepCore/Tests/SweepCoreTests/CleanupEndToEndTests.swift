import Foundation
import Testing
@testable import SweepCore

/// The whole Phase 4 path on a fixture: scan, move the ticked items to the
/// real Trash, then put every one back. Nothing is left in the Trash.
@Suite("Cleanup end to end (fixture)")
struct CleanupEndToEndTests {
    @Test func preselectedItemsMoveAndComeBack() async throws {
        let fixture = try FixtureFactory.make()
        let guardian = try fixture.pathGuard()
        let result = try await CleanupScanner(rules: CleanupRules.load(), home: fixture.home,
                                              temporary: fixture.temporary, pathGuard: guardian,
                                              runningApps: { [] }).scan()
        let ticked = result.items.filter(\.isPreselected)
        #expect(Set(ticked.map(\.name)) == ["com.example.cache", "Google", "repositories", "old.log",
                                            "com.example.writer", "Old.ips", "App-abc", "modules-2",
                                            "gradle-8.10-bin", "ABC", "com.example.fake", "com.example.fakeplus",
                                            "com.example.fake.helper", "com.example.gone"])

        let engine = RemovalEngine(scope: .fixture(root: fixture.root), mode: .moveToTrash, pathGuard: guardian,
                                   journal: try Journal(directory: fixture.journalDirectory))
        let outcomes = await engine.remove(ticked.map(\.candidate))

        var trashed: [(item: CleanupItem, entry: UUID, trashPath: String)] = []
        for item in ticked {
            guard case .movedToTrash(let entry, let trashPath?) = outcomes[item.id] else {
                Issue.record("\(item.name) wasn't moved: \(String(describing: outcomes[item.id]))")
                continue
            }
            #expect(!exists(item.path), "\(item.name) is still in place")
            trashed.append((item, entry, trashPath))
        }
        let done = try Journal(directory: fixture.journalDirectory).latest().values.filter { $0.status == .done }
        #expect(done.count == ticked.count)

        for (item, entry, trashPath) in trashed {
            try await engine.restore(entryID: entry)
            let back = try FileSnapshot.capture(CanonicalPath(item.path))
            #expect(back.device == item.candidate.snapshot.device && back.inode == item.candidate.snapshot.inode,
                    "\(item.name) came back as a different file")
            let inTrash = try? FileSnapshot.capture(CanonicalPath(trashPath))
            #expect(inTrash.map { $0.device == back.device && $0.inode == back.inode } != true,
                    "\(item.name) is still in the Trash")
        }
        #expect(trashed.count == ticked.count)
    }

    @Test func aReopenedFixtureRestoresAnEarlierRun() async throws {
        let fixture = try FixtureFactory.make()
        let item = try CleanupCandidate.make(path: fixture.path("Library/Logs/old.log"), ruleID: "user-logs",
                                             ownerBundleID: nil, guard: fixture.pathGuard())
        let first = RemovalEngine(scope: .fixture(root: fixture.root), mode: .moveToTrash,
                                  pathGuard: try fixture.pathGuard(), journal: try Journal(directory: fixture.journalDirectory))
        guard case .movedToTrash(let entry, _)? = await first.remove([item])[item.id] else {
            Issue.record("old.log wasn't moved")
            return
        }
        #expect(!exists(item.snapshot.path))

        // A later launch opens the same fixture by its path; its History can put the item back.
        let again = try FixtureFactory.open(root: fixture.root.path)
        #expect(again.root.path == fixture.root.path)
        let second = RemovalEngine(scope: .fixture(root: again.root), mode: .moveToTrash,
                                   pathGuard: try again.pathGuard(), journal: try Journal(directory: again.journalDirectory))
        try await second.restore(entryID: entry)
        #expect(exists(item.snapshot.path))
    }

    @Test func onlyFixturesCanBeReopened() {
        #expect(throws: (any Error).self) { try FixtureFactory.open(root: NSHomeDirectory()) }
        #expect(throws: (any Error).self) { try FixtureFactory.open(root: "/private/tmp/SweepFixture-gone") }
        #expect(throws: (any Error).self) { try FixtureFactory.open(root: "/private/tmp") }
    }
}
