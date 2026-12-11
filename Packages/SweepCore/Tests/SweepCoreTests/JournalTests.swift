import Foundation
import Testing
@testable import SweepCore

@Suite("Removal journal")
struct JournalTests {
    let fixture: Fixture
    let journal: Journal

    init() throws {
        fixture = try FixtureFactory.make()
        journal = try Journal(directory: fixture.journalDirectory)
    }

    func event(_ status: JournalEntry.Status, id: UUID = UUID(), trashPath: String? = nil) throws -> JournalEntry {
        let snapshot = try FileSnapshot.capture(CanonicalPath(fixture.path("Library/Logs/old.log")))
        return JournalEntry(id: id, status: status, timestamp: Date(timeIntervalSince1970: 1_800_000_000),
                            snapshot: snapshot, bytes: snapshot.allocatedBytes, ruleID: "user-logs",
                            trashPath: trashPath, sha256: nil, note: nil)
    }

    @Test func appendThenReadRoundTrips() throws {
        let first = try event(.pending)
        let second = try event(.done, id: first.id, trashPath: "/Users/me/.Trash/old.log")
        try journal.append(first)
        try journal.append(second)
        let read = try journal.entries()
        #expect(read.entries == [first, second])
        #expect(read.unreadableLines == 0)
    }

    @Test func latestReturnsLastEventPerAction() throws {
        let a = UUID(), b = UUID()
        try journal.append(try event(.pending, id: a))
        try journal.append(try event(.pending, id: b))
        try journal.append(try event(.done, id: a))
        let latest = try journal.latest()
        #expect(latest[a]?.status == .done)
        #expect(latest[b]?.status == .pending)
    }

    @Test func tornLastLineIsSkippedAndCounted() throws {
        let first = try event(.pending)
        try journal.append(first)
        // Simulate a crash halfway through writing a line: no closing brace, no newline.
        let handle = try FileHandle(forWritingTo: journal.file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"id":"half-writ"#.utf8))
        try handle.close()

        let next = try event(.pending)
        try journal.append(next)
        let read = try journal.entries()
        #expect(read.entries == [first, next], "the next entry must not be glued onto the torn line")
        #expect(read.unreadableLines == 1)
    }

    @Test func journalFileIsPrivateToTheUser() throws {
        try journal.append(try event(.pending))
        let attributes = try FileManager.default.attributesOfItem(atPath: journal.file.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }

    @Test func smallFileGetsHash() throws {
        try Data("hello".utf8).write(to: URL(fileURLWithPath: fixture.path("Library/Logs/hello.txt")))
        #expect(Journal.sha256(ofFileAt: fixture.path("Library/Logs/hello.txt"))
            == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
    }

    @Test func largeFileLinkOrFolderGetsNoHash() throws {
        try Data("hello".utf8).write(to: URL(fileURLWithPath: fixture.path("Library/Logs/hello.txt")))
        #expect(Journal.sha256(ofFileAt: fixture.path("Library/Logs/hello.txt"), limit: 4) == nil)
        #expect(Journal.sha256(ofFileAt: fixture.path("Library/Caches/traps/link-to-system")) == nil)
        #expect(Journal.sha256(ofFileAt: fixture.path("Library/Logs")) == nil)
    }
}
