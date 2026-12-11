import Darwin
import Foundation
import Testing
@testable import SweepCore

/// Phase 7's done-when: quarantining the fixture's fake malicious launch agent isolates its plist and its program,
/// strips every permission, and Restore brings both back with the same bytes and permissions.
@Suite(.serialized) struct QuarantineTests {
    let fixture: Fixture
    let vault: String
    let plist: String
    let program: String

    init() throws {
        fixture = try FixtureFactory.make()
        vault = fixture.root.path + "/Quarantine"
        plist = fixture.path("Library/LaunchAgents/com.evil.updater.plist")
        program = fixture.path("Library/Application Support/.updater/updater")
    }

    private func candidates() throws -> [CleanupCandidate] {
        try [plist, program].map {
            try CleanupCandidate.make(path: $0, ruleID: RemovalEngine.quarantineRuleID, guard: try fixture.pathGuard())
        }
    }

    private func mode(_ path: String) -> mode_t? {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_mode & 0o7777 : nil
    }

    private func snapshot() -> [String: String] {
        var result: [String: String] = [:]
        for child in (try? FileManager.default.subpathsOfDirectory(atPath: fixture.home)) ?? [] {
            let path = fixture.home + "/" + child
            var info = stat()
            if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG {
                result[child] = "\(FileHasher.sha256(of: path) ?? "?") \(info.st_mode & 0o7777)"
            }
        }
        return result
    }

    @Test func previewChangesNothing() async throws {
        let before = snapshot()
        let engine = RemovalEngine.preview(pathGuard: try fixture.pathGuard())
        let outcomes = await engine.quarantine(try candidates(), vault: vault, label: "com.evil.updater")
        #expect(outcomes.values.allSatisfy { $0 == .wouldQuarantine })
        #expect(snapshot() == before)
        #expect(!FileManager.default.fileExists(atPath: vault))
    }

    @Test func quarantineThenRestoreRoundTrips() async throws {
        let before = snapshot()
        let originalModes = [plist: mode(plist), program: mode(program)]
        let journal = try Journal(directory: fixture.journalDirectory)
        let engine = RemovalEngine(scope: .fixture(root: fixture.root), mode: .moveToTrash,
                                   pathGuard: try fixture.pathGuard(), journal: journal)

        let outcomes = await engine.quarantine(try candidates(), vault: vault, label: "com.evil.updater")
        var vaulted: [String] = []
        for outcome in outcomes.values {
            guard case .quarantined(_, let vaultPath) = outcome else { Issue.record("\(outcome)"); continue }
            vaulted.append(vaultPath)
        }
        #expect(vaulted.count == 2)
        #expect(!FileManager.default.fileExists(atPath: plist) && !FileManager.default.fileExists(atPath: program))
        for path in vaulted {
            #expect(path.hasPrefix(vault + "/"))
            #expect(mode(path) == 0, "every permission removed")
        }
        // Nothing else in the home changed.
        var expected = before
        expected["Library/LaunchAgents/com.evil.updater.plist"] = nil
        expected["Library/Application Support/.updater/updater"] = nil
        #expect(snapshot() == expected)

        let entries = try journal.latest().values.filter { $0.ruleID == RemovalEngine.quarantineRuleID }
        #expect(entries.count == 2 && entries.allSatisfy { $0.status == .done && $0.note == "com.evil.updater" })
        let recorded: Set<UInt16?> = Set(entries.map(\.posixMode))
        let original: Set<UInt16?> = Set(originalModes.values.map { mode in mode.map { UInt16($0) } })
        #expect(recorded == original)

        for entry in entries { try await engine.restore(entryID: entry.id) }
        #expect(snapshot() == before, "same bytes and permissions as before")
        #expect(try journal.latest().values.filter { $0.ruleID == RemovalEngine.quarantineRuleID }.allSatisfy { $0.status == .restored })
        #expect((try? FileManager.default.contentsOfDirectory(atPath: vault)) == [], "each vault folder went with its file")
    }

    @Test func aChangedFileIsNotQuarantined() async throws {
        let journal = try Journal(directory: fixture.journalDirectory)
        let engine = RemovalEngine(scope: .fixture(root: fixture.root), mode: .moveToTrash,
                                   pathGuard: try fixture.pathGuard(), journal: journal)
        let scanned = try candidates()
        try Data("changed".utf8).write(to: URL(fileURLWithPath: program))
        let outcomes = await engine.quarantine(scanned, vault: vault, label: "x")
        #expect(outcomes[scanned[1].id] == .skipped(.changedSinceScan))
        #expect(FileManager.default.fileExists(atPath: program))
    }
}
