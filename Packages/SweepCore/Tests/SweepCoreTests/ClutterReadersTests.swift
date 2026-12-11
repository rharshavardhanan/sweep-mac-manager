import Foundation
import Testing
@testable import SweepCore

@Suite("Large & old, background items, developer junk, last cleanup")
struct ClutterReadersTests {
    let home = URL(fileURLWithPath: "/Users/someone")
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func largeAndOldFilter() {
        let cutoff = now.addingTimeInterval(-182 * 86_400)
        let old = now.addingTimeInterval(-365 * 86_400), recent = now.addingTimeInterval(-10 * 86_400)
        func keeps(_ bytes: Int64, used: Date?, modified: Date = .distantPast, dataless: Bool = false,
                   path: String = "/Users/someone/Movies/talk.mov") -> Bool {
            LargeOldFiles.isLargeAndOld(allocatedBytes: bytes, lastUsed: used, modified: modified, isDataless: dataless,
                                        path: path, home: home, cutoff: cutoff, minimumBytes: 500_000_000)
        }
        #expect(keeps(600_000_000, used: old))
        #expect(!keeps(400_000_000, used: old), "too small")
        #expect(!keeps(600_000_000, used: recent), "opened recently")
        #expect(keeps(600_000_000, used: nil, modified: old), "never opened: its modification date counts")
        #expect(!keeps(600_000_000, used: nil, modified: recent))
        #expect(!keeps(600_000_000, used: old, dataless: true), "only in iCloud, not on this Mac")
        #expect(!keeps(600_000_000, used: old, path: "/Users/someone/Library/Mobile Documents/com~apple~CloudDocs/a.mov"))
        #expect(!keeps(600_000_000, used: old, path: "/Users/someone/Library/CloudStorage/GoogleDrive-me/a.mov"))
        #expect(!keeps(600_000_000, used: old, path: "/Users/someone/.Trash/a.mov"))
    }

    @Test func findRunsOnThisMac() {
        #expect(LargeOldFiles.find(home: FileManager.default.homeDirectoryForCurrentUser, now: .now) != nil)
    }

    @Test func countsOnlyPlists() throws {
        let root = try scratch()
        try makeFile(root + "/Agents/com.example.one.plist")
        try makeFile(root + "/Agents/com.example.two.plist")
        try makeFile(root + "/Agents/notes.txt")
        try FileManager.default.createDirectory(atPath: root + "/Agents/folder.plist", withIntermediateDirectories: true)
        let folders = [URL(fileURLWithPath: root + "/Agents"), URL(fileURLWithPath: root + "/Missing")]
        #expect(LaunchItems.count(in: folders) == 2)
    }

    @Test func developerJunkFromATree() {
        func folder(_ name: String, _ bytes: Int64, _ children: [ScanNode] = []) -> ScanNode {
            ScanNode(name: name, kind: .folder, allocatedBytes: bytes, children: children)
        }
        let tree = folder("someone", 2_000, [
            folder(".npm", 300),
            folder("Library", 1_200, [folder("Developer", 1_000, [folder("Xcode", 1_000, [folder("DerivedData", 1_000)])])]),
        ])
        let found = DeveloperJunk.measure(in: tree)
        #expect(found.map { $0.item.id } == ["xcode-derived-data", "npm"])
        #expect(found.map { $0.bytes } == [1_000, 300])
    }

    /// Reading the last cleanup must never create Sweep's history folder.
    @Test func noJournalMeansNoCleanup() throws {
        let history = try scratch() + "/History"
        #expect(LastCleanup.read(historyDirectory: URL(fileURLWithPath: history)) == nil)
        #expect(!exists(history))
    }

    /// The last cleanup is the newest finished removal plus the ones finished in the 10 minutes before it.
    @Test func lastCleanupGroupsARun() throws {
        let root = try scratch()
        try makeFile(root + "/item.log")
        let snapshot = try FileSnapshot.capture(CanonicalPath(root + "/item.log"))
        let journal = try Journal(directory: URL(fileURLWithPath: root + "/History"))
        func entry(_ status: JournalEntry.Status, at offset: TimeInterval, bytes: Int64) -> JournalEntry {
            JournalEntry(id: UUID(), status: status, timestamp: now.addingTimeInterval(offset), snapshot: snapshot,
                         bytes: bytes, ruleID: "user-logs", trashPath: nil, sha256: nil, note: nil)
        }
        for event in [entry(.done, at: 0, bytes: 10), entry(.done, at: 120, bytes: 20),
                      entry(.done, at: -7_200, bytes: 1_000), entry(.pending, at: 300, bytes: 5)] {
            try journal.append(event)
        }
        let last = try #require(LastCleanup.read(historyDirectory: URL(fileURLWithPath: root + "/History")))
        #expect(last.date == now.addingTimeInterval(120))
        #expect(last.items == 2)
        #expect(last.bytes == 30)
    }
}
