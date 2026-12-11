import Darwin
import Foundation
import Testing
@testable import SweepCore

/// Performance › Login Items: Disable moves a launch agent's plist into Sweep's Disabled folder, keeping its
/// permissions, and Restore puts back the very same file.
@Suite(.serialized) struct DisableAgentTests {
    let fixture: Fixture
    let plist: String
    let folder: String

    init() throws {
        fixture = try FixtureFactory.make()
        plist = fixture.path("Library/LaunchAgents/com.example.fake.agent.plist")
        folder = fixture.root.path + "/Disabled"
    }

    private func candidate() throws -> CleanupCandidate {
        try CleanupCandidate.make(path: plist, ruleID: RemovalEngine.disableRuleID, guard: try fixture.pathGuard())
    }

    private func mode(_ path: String) -> mode_t? {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_mode & 0o7777 : nil
    }

    @Test func previewChangesNothing() async throws {
        let engine = RemovalEngine.preview(pathGuard: try fixture.pathGuard())
        let outcomes = await engine.disable([try candidate()], folder: folder, label: "com.example.fake.agent")
        #expect(outcomes.values.allSatisfy { $0 == .wouldQuarantine })
        #expect(FileManager.default.fileExists(atPath: plist))
        #expect(!FileManager.default.fileExists(atPath: folder))
    }

    @Test func disableThenRestoreRoundTrips() async throws {
        let hash = FileHasher.sha256(of: plist)
        let originalMode = mode(plist)
        let journal = try Journal(directory: fixture.journalDirectory)
        let engine = RemovalEngine(scope: .fixture(root: fixture.root), mode: .moveToTrash,
                                   pathGuard: try fixture.pathGuard(), journal: journal)
        let outcomes = await engine.disable([try candidate()], folder: folder, label: "com.example.fake.agent")
        guard case .quarantined(let id, let moved)? = outcomes.values.first else {
            Issue.record("not disabled: \(outcomes)")
            return
        }
        #expect(!FileManager.default.fileExists(atPath: plist))
        #expect(moved.hasPrefix(folder + "/"))
        #expect(mode(moved) == originalMode, "Disable keeps permissions; only quarantine locks")
        #expect(try journal.latest()[id]?.ruleID == RemovalEngine.disableRuleID)

        try await engine.restore(entryID: id)
        #expect(FileHasher.sha256(of: plist) == hash)
        #expect(mode(plist) == originalMode)
        #expect(try journal.latest()[id]?.status == .restored)
        #expect((try? FileManager.default.contentsOfDirectory(atPath: folder)) == [])
    }
}
