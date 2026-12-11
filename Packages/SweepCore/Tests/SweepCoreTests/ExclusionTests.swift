import Foundation
import Testing
@testable import SweepCore

/// Folders the user excludes in Settings are off limits everywhere, because every scanner and the engine ask PathGuard.
@Suite struct ExclusionTests {
    @Test func anExcludedFolderAndEverythingInItAreDenied() throws {
        let fixture = try FixtureFactory.make()
        let keep = fixture.path("Projects/Keep")
        try FileManager.default.createDirectory(atPath: keep, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: fixture.path("Projects/Other"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: keep + "/a.txt", contents: Data("a".utf8))
        let pathGuard = try PathGuard(home: fixture.home, sweepBundle: nil, excluded: [keep, "/no/such/folder"])

        for path in [keep, keep + "/a.txt", fixture.path("projects/keep/A.txt")] {
            #expect(pathGuard.check(try CanonicalPath(path)) == .denied(.excludedByYou), "\(path)")
        }
        #expect(pathGuard.check(try CanonicalPath(fixture.path("Projects/Other"))) == .allowed)
        #expect(pathGuard.check(try CanonicalPath(fixture.path("Projects/KeepSake.txt"))) == .allowed, "a name that only starts the same")
        #expect(PathGuard.Reason.excludedByYou.explanation == "In a folder you excluded in Settings.")
    }
}
