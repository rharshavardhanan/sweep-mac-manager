import Foundation
import Testing
@testable import SweepCore

/// Big files nobody has opened for months, by kind. A crawl here: Spotlight doesn't index /private/tmp.
@Suite("Large & old")
struct LargeOldTests {
    let fixture: Fixture
    let rules: CleanupRules
    init() throws { fixture = try FixtureFactory.make(); rules = try CleanupRules.load() }

    private func find(minimumBytes: Int64 = 1 << 20, unusedDays: Int = 90) throws -> [LargeOldItem] {
        LargeOld.find(home: fixture.home, minimumBytes: minimumBytes, unusedDays: unusedDays, now: .now, rules: rules,
                      pathGuard: try fixture.pathGuard(), useSpotlight: false)
    }

    @Test func findsTheOldMovieAsVideo() throws {
        let items = try find()
        // The 2 GiB sparse big.iso takes almost no disk space, and it's new: not listed.
        #expect(items.map(\.item.name) == ["old-big.mov"])
        let movie = try #require(items.first)
        #expect(movie.kind == .video)
        #expect(movie.item.rule.id == "large-old")
        #expect(movie.item.bytes >= 2 << 20)
        #expect(abs(movie.lastUsed.timeIntervalSinceNow + 200 * 86_400) < 86_400)
    }

    @Test func thresholdsAndAgesFilter() throws {
        #expect(try find(minimumBytes: 3 << 20).isEmpty, "the movie is 2 MB")
        #expect(try find(unusedDays: 365).isEmpty, "the movie is 200 days old")
    }

    @Test func kindsByExtension() {
        #expect(FileKind.of("Trip.MOV") == .video && FileKind.of("a.mp4") == .video && FileKind.of("a.mkv") == .video)
        #expect(FileKind.of("a.zip") == .archive && FileKind.of("a.tar.gz") == .archive && FileKind.of("a.7z") == .archive)
        #expect(FileKind.of("a.dmg") == .diskImage && FileKind.of("a.iso") == .diskImage)
        #expect(FileKind.of("IMG_0832.HEIC") == .image && FileKind.of("a.png") == .image)
        #expect(FileKind.of("a.pdf") == .document && FileKind.of("notes.txt") == .document)
        #expect(FileKind.of("README") == .other && FileKind.of("tool.py") == .other)
    }

    @Test func nothingIsPreselected() throws {
        #expect(try find().allSatisfy { !$0.item.isPreselected && $0.item.safety == .review })
    }
}
