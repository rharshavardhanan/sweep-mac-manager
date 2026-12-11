import Foundation
import Testing
@testable import SweepCore

/// Auto-select keeps exactly one chosen copy per group and never ticks a protected place.
@Suite("Duplicate selection")
struct DuplicateSelectionTests {
    let fixture: Fixture
    init() throws { fixture = try FixtureFactory.make() }

    /// A real file in the fixture, made a candidate through the door, with the age the test wants.
    private func file(_ relative: String, daysOld: Double) throws -> DuplicateFile {
        let path = fixture.path(relative)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 2048).write(to: URL(fileURLWithPath: path))
        let candidate = try CleanupCandidate.make(path: path, ruleID: "duplicate", guard: try fixture.pathGuard())
        return DuplicateFile(candidate: candidate, allocatedBytes: 4096, privateBytes: 4096, cloneID: nil, cloneRefCount: nil,
                             modified: Date(timeIntervalSinceNow: -daysOld * 86_400))
    }

    private func group(_ files: [DuplicateFile]) -> DuplicateGroup { DuplicateGroup(id: "g", byteLength: 2048, files: files) }
    private func kept(_ g: DuplicateGroup, _ ticked: Set<UUID>) -> [String] {
        g.files.filter { !ticked.contains($0.id) }.map { ($0.path as NSString).lastPathComponent }
    }

    @Test func keepsTheOldest() throws {
        let g = group([try file("Downloads/new.bin", daysOld: 1), try file("Documents/a/b/old.bin", daysOld: 300),
                       try file("Desktop/mid.bin", daysOld: 30)])
        #expect(kept(g, DuplicateSelection.autoSelect([g], keep: .oldest)) == ["old.bin"])
    }

    @Test func keepsTheShortestPath() throws {
        let g = group([try file("Documents/a/b/deep.bin", daysOld: 300), try file("Desktop/x.bin", daysOld: 1)])
        #expect(kept(g, DuplicateSelection.autoSelect([g], keep: .shortestPath)) == ["x.bin"])
    }

    @Test func keepsTheOneInOriginals() throws {
        let g = group([try file("Downloads/old.bin", daysOld: 300), try file("Documents/Originals/mine.bin", daysOld: 1)])
        let ticked = DuplicateSelection.autoSelect([g], keep: .inside(fixture.path("Documents/Originals")))
        #expect(kept(g, ticked) == ["mine.bin"])
        // No copy inside the folder: fall back to the oldest rather than ticking everything.
        let other = group([try file("Downloads/p.bin", daysOld: 9), try file("Desktop/q.bin", daysOld: 99)])
        #expect(kept(other, DuplicateSelection.autoSelect([other], keep: .inside(fixture.path("Nowhere")))) == ["q.bin"])
    }

    @Test func neverTicksEveryCopy() throws {
        let groups = [group([try file("Downloads/1.bin", daysOld: 5), try file("Desktop/2.bin", daysOld: 5)]),
                      group([try file("Movies/3.bin", daysOld: 2), try file("Music/4.bin", daysOld: 2), try file("Desktop/5.bin", daysOld: 2)])]
        for rule in [KeepRule.oldest, .shortestPath, .inside(fixture.path("Movies"))] {
            let ticked = DuplicateSelection.autoSelect(groups, keep: rule)
            for g in groups { #expect(kept(g, ticked).count == 1, "\(rule)") }
        }
    }

    @Test func lastCopyCantBeTicked() throws {
        let a = try file("Downloads/a.bin", daysOld: 1), b = try file("Desktop/b.bin", daysOld: 1)
        let g = group([a, b])
        #expect(DuplicateSelection.canTick(a.id, in: g, ticked: []))
        #expect(!DuplicateSelection.canTick(b.id, in: g, ticked: [a.id]), "b is the last copy")
        #expect(!DuplicateSelection.canTick(UUID(), in: g, ticked: []), "not in this group")
    }

    @Test func neverTicksInsideGitPhotosOrICloud() throws {
        let home = fixture.home
        #expect(DuplicateSelection.isProtected(home + "/Pictures/Photos Library.photoslibrary/originals/1/x.jpg"))
        #expect(DuplicateSelection.isProtected(home + "/Library/Mobile Documents/com~apple~CloudDocs/x.bin"))
        #expect(DuplicateSelection.isProtected(home + "/Library/CloudStorage/Dropbox/x.bin"))
        #expect(!DuplicateSelection.isProtected(home + "/Downloads/x.bin"))

        // Projects/site has a .git folder: a copy anywhere in its working tree stays.
        let inRepo = try file("Projects/site/assets/logo.bin", daysOld: 1), loose = try file("Downloads/logo.bin", daysOld: 1)
        let keeper = try file("Documents/logo.bin", daysOld: 500)
        #expect(DuplicateSelection.isProtected(inRepo.path))
        let g = group([inRepo, loose, keeper])
        let ticked = DuplicateSelection.autoSelect([g], keep: .oldest)
        #expect(ticked == [loose.id])
        #expect(!DuplicateSelection.canTick(inRepo.id, in: g, ticked: []))
    }
}
