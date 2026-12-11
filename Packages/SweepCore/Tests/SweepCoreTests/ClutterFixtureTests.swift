import Darwin
import Foundation
import Testing
@testable import SweepCore

/// The Phase 5 parts of the fixture are what the My Clutter tests assume they are.
@Suite("Clutter fixture")
struct ClutterFixtureTests {
    let fixture: Fixture
    init() throws { fixture = try FixtureFactory.make() }

    private func stat(_ relative: String) -> stat {
        var info = Darwin.stat()
        _ = lstat(fixture.path(relative), &info)
        return info
    }

    @Test func dupsShareContent() throws {
        let a = try Data(contentsOf: URL(fileURLWithPath: fixture.path("Desktop/dups/a.bin")))
        #expect(a.count == 65_536)
        for twin in ["b.bin", "c.bin", "d.bin"] {
            #expect(try Data(contentsOf: URL(fileURLWithPath: fixture.path("Desktop/dups/" + twin))) == a)
        }
    }

    @Test func hardLinkSharesInodeAndTheOthersDont() {
        let a = stat("Desktop/dups/a.bin"), d = stat("Desktop/dups/d.bin")
        #expect(a.st_ino == d.st_ino && a.st_nlink == 2)
        #expect(stat("Desktop/dups/b.bin").st_ino != a.st_ino)
        #expect(stat("Desktop/dups/c.bin").st_ino != a.st_ino)
    }

    @Test func similarImagesExist() {
        for name in ["original.jpg", "reencoded.png", "brighter.jpg", "unrelated.jpg"] {
            #expect(stat("Pictures/similar/" + name).st_size > 1_000, "\(name)")
        }
    }

    @Test func oldFilesAreOldAndReal() {
        let movie = stat("Movies/old-big.mov")
        #expect(Int64(movie.st_blocks) * 512 >= 2_000_000)   // really allocated, not sparse
        #expect(Date(timeIntervalSince1970: TimeInterval(movie.st_mtimespec.tv_sec)) < Date(timeIntervalSinceNow: -190 * 86_400))
        let notes = stat("Downloads/notes.txt")
        #expect(Date(timeIntervalSince1970: TimeInterval(notes.st_mtimespec.tv_sec)) < Date(timeIntervalSinceNow: -700 * 86_400))
        #expect(stat("Downloads/Docker-4.38.dmg").st_size > 0)
    }

    @Test func projectsHaveLeftovers() {
        let old = stat("Projects/old-app/src/main.js")
        #expect(Date(timeIntervalSince1970: TimeInterval(old.st_mtimespec.tv_sec)) < Date(timeIntervalSinceNow: -100 * 86_400))
        for path in ["Projects/old-app/node_modules/left-pad/index.js", "Projects/old-app/src/__pycache__/main.cpython-312.pyc",
                     "Projects/old-app/.venv/pyvenv.cfg", "Projects/new-app/node_modules/kleur/index.js",
                     "Projects/venv/pyvenv.cfg", "Projects/venv/lib/python3.12/site-packages/pkg/__pycache__/x.pyc"] {
            #expect(stat(path).st_size > 0, "\(path)")
        }
    }

    /// The app's clone demo runs here, so a real swap and its Restore never reach the real Trash.
    @Test func fixtureOnDiskImageIsItsOwnVolume() throws {
        let fixture = try FixtureFactory.make(onDiskImage: true)
        defer { _ = try? ExternalCommand.run("/usr/bin/hdiutil", ["detach", fixture.root.path]) }
        var home = Darwin.stat(), tmp = Darwin.stat()
        #expect(lstat(fixture.home, &home) == 0 && lstat("/private/tmp", &tmp) == 0)
        #expect(home.st_dev != tmp.st_dev)
        #expect(FileManager.default.fileExists(atPath: fixture.path("Desktop/dups/c.bin")))
    }
}
