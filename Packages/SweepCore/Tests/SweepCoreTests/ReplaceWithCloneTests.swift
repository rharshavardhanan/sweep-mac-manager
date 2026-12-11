import Darwin
import Foundation
import Testing
@testable import SweepCore

/// Replacing a duplicate with an APFS clone of the kept copy: same bytes, same dates, tags and permissions,
/// almost no space of its own, and Restore brings the original file back. Everything that changes files runs
/// on a private disk image, so neither the real Trash nor any real file is ever involved.
@Suite("Replace with clones", .serialized)
struct ReplaceWithCloneTests {
    let fixture: Fixture
    let pathGuard: PathGuard
    let journal: Journal

    init() throws {
        fixture = try FixtureFactory.make()
        pathGuard = try fixture.pathGuard()
        journal = try Journal(directory: fixture.journalDirectory)
    }

    private func engine(_ mode: RemovalEngine.Mode = .moveToTrash) -> RemovalEngine {
        RemovalEngine(scope: .fixture(root: fixture.root), mode: mode, pathGuard: pathGuard, journal: journal)
    }
    private func candidate(_ path: String) throws -> CleanupCandidate {
        try CleanupCandidate.make(path: path, ruleID: "duplicate", guard: pathGuard)
    }

    /// a.bin and its byte copy b.bin on a fresh volume, then the body; the volume is always detached.
    private func onVolume(bytes: Int = 65_536, _ body: (TestVolume, String, String) async throws -> Void) async throws {
        let volume = try TestVolume(in: fixture)
        defer { volume.detach() }
        let data = try TestVolume.writeRandom(volume.file("a.bin"), bytes: bytes)
        try data.write(to: URL(fileURLWithPath: volume.file("b.bin")))
        try await body(volume, volume.file("a.bin"), volume.file("b.bin"))
    }

    @Test func replacesAndSavesSpace() async throws {
        try await onVolume(bytes: 8 << 20) { volume, a, b in
            let free0 = volume.freeBytes
            let outcome = await engine().replaceWithClone(keep: try candidate(a), duplicate: try candidate(b))
            guard case .replacedWithClone(let entryID, let backup?) = outcome else { Issue.record("\(outcome)"); return }
            let free1 = volume.freeBytes

            #expect(abs(free0 - free1) < 1 << 20, "the clone itself costs almost nothing: \(free0 - free1)")
            #expect(FileHasher.sameBytes(a, b))
            let clone = try #require(CloneInfo.of(path: b)), kept = try #require(CloneInfo.of(path: a))
            #expect(clone.privateBytes < 65_536 && clone.cloneID == kept.cloneID)
            // The old copy waits in this volume's own Trash; emptying it would give back its 8 MB.
            #expect(backup.hasPrefix(volume.path + "/.Trashes/"), "\(backup)")
            #expect(CloneInfo.of(path: backup)?.privateBytes ?? 0 >= 8 << 20)
            try await engine().restore(entryID: entryID)
        }
    }

    @Test func keepsDatesTagsAndPermissions() async throws {
        try await onVolume { _, a, b in
            let created = Date(timeIntervalSince1970: 1_600_000_000), modified = Date(timeIntervalSince1970: 1_700_000_000)
            try FileManager.default.setAttributes([.creationDate: created, .modificationDate: modified,
                                                   .posixPermissions: 0o640], ofItemAtPath: b)
            var url = URL(fileURLWithPath: b)
            var values = URLResourceValues()
            values.tagNames = ["Sweep test"]
            try url.setResourceValues(values)
            let before = TestVolume.inode(b)

            let outcome = await engine().replaceWithClone(keep: try candidate(a), duplicate: try candidate(b))
            guard case .replacedWithClone(let entryID, _) = outcome else { Issue.record("\(outcome)"); return }

            url = URL(fileURLWithPath: b)
            url.removeAllCachedResourceValues()
            let attributes = try FileManager.default.attributesOfItem(atPath: b)
            #expect(TestVolume.inode(b) != before, "a new file: the clone")
            #expect(attributes[.creationDate] as? Date == created)
            #expect(attributes[.modificationDate] as? Date == modified)
            #expect(attributes[.posixPermissions] as? Int == 0o640)
            #expect(try url.resourceValues(forKeys: [.tagNamesKey]).tagNames == ["Sweep test"])
            try await engine().restore(entryID: entryID)
        }
    }

    @Test func refusesDifferentBytes() async throws {
        try await onVolume { volume, a, b in
            var data = try Data(contentsOf: URL(fileURLWithPath: b))
            data[data.count - 1] ^= 0xFF
            try data.write(to: URL(fileURLWithPath: b))
            let before = TestVolume.inode(b)
            let outcome = await engine().replaceWithClone(keep: try candidate(a), duplicate: try candidate(b))
            #expect(outcome == .skipped(.contentsDiffer))
            #expect(TestVolume.inode(b) == before)
            #expect(try FileManager.default.contentsOfDirectory(atPath: volume.path).allSatisfy { !$0.hasPrefix(".sweep-") })
        }
    }

    @Test func refusesHardLinkedDuplicate() async throws {
        try await onVolume { _, a, b in
            #expect(link(b, b + ".link") == 0)
            let outcome = await engine().replaceWithClone(keep: try candidate(a), duplicate: try candidate(b))
            #expect(outcome == .skipped(.hardLinkOutsideSelection))
        }
    }

    @Test func refusesOutsideFixture() async throws {
        let other = try FixtureFactory.make()
        let outcome = await engine().replaceWithClone(keep: try candidate(other.path("Desktop/dups/a.bin")),
                                                      duplicate: try candidate(other.path("Desktop/dups/b.bin")))
        #expect(outcome == .skipped(.outsideFixture))
    }

    @Test func previewAndDryRunChangeNothing() async throws {
        let a = fixture.path("Desktop/dups/a.bin"), b = fixture.path("Desktop/dups/b.bin")
        let before = TestVolume.inode(b)
        #expect(await RemovalEngine.preview(pathGuard: pathGuard).replaceWithClone(keep: try candidate(a), duplicate: try candidate(b))
                == .wouldReplaceWithClone)
        #expect(await engine(.dryRun).replaceWithClone(keep: try candidate(a), duplicate: try candidate(b)) == .wouldReplaceWithClone)
        #expect(TestVolume.inode(b) == before)
        #expect(try journal.entries().entries.isEmpty)
    }

    @Test func restorePutsTheOriginalBack() async throws {
        try await onVolume { _, a, b in
            let original = TestVolume.inode(b)
            let outcome = await engine().replaceWithClone(keep: try candidate(a), duplicate: try candidate(b))
            guard case .replacedWithClone(let entryID, _) = outcome else { Issue.record("\(outcome)"); return }
            #expect(TestVolume.inode(b) != original)

            try await engine().restore(entryID: entryID)
            #expect(TestVolume.inode(b) == original)
            #expect(CloneInfo.of(path: b)?.privateBytes ?? 0 >= 65_536, "its own blocks again")
            let events = try journal.entries().entries.filter { $0.id == entryID }
            #expect(events.map(\.status) == [.pending, .done, .restored])
            #expect(events.allSatisfy { $0.ruleID == "clone-replace" && $0.cloneOf == a })
        }
    }

    @Test func restoreRefusesAFileChangedSinceTheSwap() async throws {
        try await onVolume { _, a, b in
            let outcome = await engine().replaceWithClone(keep: try candidate(a), duplicate: try candidate(b))
            guard case .replacedWithClone(let entryID, let backup?) = outcome else { Issue.record("\(outcome)"); return }
            try Data("edited after the swap".utf8).write(to: URL(fileURLWithPath: b))
            await #expect(throws: RemovalEngine.RestoreError.originalChanged) { try await engine().restore(entryID: entryID) }
            #expect(FileManager.default.fileExists(atPath: backup), "the old copy stays safe in the Trash")
        }
    }

    @Test func oldJournalLinesStillDecode() throws {
        let snapshot = try FileSnapshot.capture(CanonicalPath(fixture.path("Desktop/dups/a.bin")))
        let entry = JournalEntry(id: UUID(), status: .done, timestamp: .now, snapshot: snapshot, bytes: 1, ruleID: "x",
                                 trashPath: nil, sha256: nil, note: nil, cloneOf: "/somewhere")
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .iso8601; decoder.dateDecodingStrategy = .iso8601
        var object = try #require(try JSONSerialization.jsonObject(with: encoder.encode(entry)) as? [String: Any])
        object["cloneOf"] = nil  // a line written before Phase 5
        let old = try decoder.decode(JournalEntry.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.cloneOf == nil && old.id == entry.id)
    }
}
