import Foundation
import Testing
@testable import SweepCore

/// Duplicates are byte-identical files; hard links are one file; clones give back almost nothing.
@Suite("Duplicate finder")
struct DuplicateFinderTests {
    let fixture: Fixture
    let groups: [DuplicateGroup]

    init() async throws {
        fixture = try FixtureFactory.make()
        // Byte copies of a.bin where the finder must never look: they'd join the dups group if it did.
        let bytes = try Data(contentsOf: URL(fileURLWithPath: fixture.path("Desktop/dups/a.bin")))
        for place in ["Library/Application Support/Planted", "Projects/site/.git/objects", "Projects/new-app/node_modules/kleur"] {
            try FileManager.default.createDirectory(atPath: fixture.path(place), withIntermediateDirectories: true)
            try bytes.write(to: URL(fileURLWithPath: fixture.path(place + "/planted.bin")))
        }
        groups = await DuplicateFinder().find(in: [fixture.home], home: fixture.home, pathGuard: try fixture.pathGuard())
    }

    private func names(_ group: DuplicateGroup) -> Set<String> { Set(group.files.map { ($0.path as NSString).lastPathComponent }) }
    private var dups: DuplicateGroup? { groups.first { $0.files.allSatisfy { $0.path.contains("/Desktop/dups/") } } }

    @Test func findsTheCopyAndTheClone() throws {
        let group = try #require(dups)
        #expect(group.files.count == 3)
        #expect(names(group).isSuperset(of: ["b.bin", "c.bin"]))
        #expect(group.byteLength == 65_536)
    }

    @Test func hardLinkTwinIsNotAGroupMember() throws {
        let group = try #require(dups)
        #expect(names(group).intersection(["a.bin", "d.bin"]).count == 1, "a.bin and d.bin are one file")
    }

    @Test func smallFilesAreIgnored() {
        #expect(!groups.contains { names($0).contains("report.txt") }, "under 1 KB")
    }

    @Test func skipsLibraryGitAndProtectedPlaces() {
        for file in groups.flatMap(\.files) {
            #expect(!file.path.contains("/Library/") && !file.path.contains("/.git/") && !file.path.contains(".photoslibrary"),
                    "\(file.path)")
            #expect(file.path.hasPrefix(fixture.home + "/"), "links are never followed out of the folder: \(file.path)")
        }
    }

    @Test func reclaimableIsCloneAware() throws {
        let group = try #require(dups)
        func file(_ name: String) throws -> DuplicateFile {
            try #require(group.files.first { ($0.path as NSString).lastPathComponent == name })
        }
        let copy = try file("b.bin"), clone = try file("c.bin")
        let original = try #require(group.files.first { $0.id != copy.id && $0.id != clone.id })
        #expect(clone.privateBytes < 4_096)
        // Keep the original: the copy gives back its 64 KB, the clone almost nothing.
        #expect(group.reclaimableBytes(removing: [copy.id, clone.id]) == copy.privateBytes + clone.privateBytes)
        #expect(group.reclaimableBytes(removing: [copy.id, clone.id]) >= 65_536)
        #expect(group.reclaimableBytes(removing: [clone.id]) < 4_096)
        // Keep the copy: removing the original and its clone frees the blocks they share.
        #expect(group.reclaimableBytes(removing: [original.id, clone.id]) >= 65_536)
    }

    @Test func everyFileIsACandidateMadeThroughTheDoor() {
        for file in groups.flatMap(\.files) {
            #expect(file.candidate.ruleID == "duplicate")
            #expect(file.candidate.snapshot.path == file.path)
        }
    }
}
