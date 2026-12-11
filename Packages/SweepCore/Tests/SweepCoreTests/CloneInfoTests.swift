import CryptoKit
import Foundation
import Testing
@testable import SweepCore

/// Clone-aware sizes: a byte copy owns its blocks, an APFS clone shares them.
@Suite("Clone info")
struct CloneInfoTests {
    let fixture: Fixture
    init() throws { fixture = try FixtureFactory.make() }

    @Test func copyOwnsAllItsBlocks() throws {
        let copy = try #require(CloneInfo.of(path: fixture.path("Desktop/dups/b.bin")))
        #expect(copy.privateBytes >= 65_536)
    }

    @Test func cloneOwnsAlmostNothing() throws {
        let clone = try #require(CloneInfo.of(path: fixture.path("Desktop/dups/c.bin")))
        let original = try #require(CloneInfo.of(path: fixture.path("Desktop/dups/a.bin")))
        #expect(clone.privateBytes < 4_096, "a clone shares its 64 KB with a.bin")
        #expect(original.privateBytes < 4_096, "and a.bin now shares them with the clone")
    }

    @Test func refusesSymlinks() {
        #expect(CloneInfo.of(path: fixture.path("Library/Caches/traps/link-to-system")) == nil)
    }
}

@Suite("File hasher")
struct FileHasherTests {
    let fixture: Fixture
    init() throws { fixture = try FixtureFactory.make() }

    @Test func edgesMatchForEqualFiles() throws {
        let a = try #require(FileHasher.edges(of: fixture.path("Desktop/dups/a.bin")))
        #expect(FileHasher.edges(of: fixture.path("Desktop/dups/b.bin")) == a)
        #expect(FileHasher.edges(of: fixture.path("Movies/old-big.mov")) != a)
    }

    @Test func sha256MatchesCryptoKit() throws {
        let path = fixture.path("Movies/old-big.mov")   // 2 MB: more than one read chunk
        let expected = SHA256.hash(data: try Data(contentsOf: URL(fileURLWithPath: path)))
            .map { String(format: "%02x", $0) }.joined()
        #expect(FileHasher.sha256(of: path) == expected)
    }

    @Test func sameBytesDetectsOneByteDifference() throws {
        let a = fixture.path("Desktop/dups/a.bin"), b = fixture.path("Desktop/dups/b.bin")
        #expect(FileHasher.sameBytes(a, b))
        var changed = try Data(contentsOf: URL(fileURLWithPath: b))
        changed[40_000] ^= 0xFF
        try changed.write(to: URL(fileURLWithPath: b))
        #expect(!FileHasher.sameBytes(a, b))
    }

    @Test func refusesSymlinks() {
        let link = fixture.path("Library/Caches/traps/link-to-cache-folder")
        #expect(FileHasher.sha256(of: link) == nil)
        #expect(FileHasher.edges(of: link) == nil)
        #expect(!FileHasher.sameBytes(link, link))
    }
}
