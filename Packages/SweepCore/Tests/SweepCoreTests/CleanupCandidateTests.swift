import Foundation
import Testing
@testable import SweepCore

@Suite("Cleanup candidates")
struct CleanupCandidateTests {
    let fixture: Fixture
    let pathGuard: PathGuard

    init() throws {
        fixture = try FixtureFactory.make()
        pathGuard = try fixture.pathGuard()
    }

    @Test func makeRecordsSnapshotAndRule() throws {
        let candidate = try CleanupCandidate.make(path: fixture.path("Library/Logs/../Logs/old.log"),
                                                  ruleID: "user-logs", ownerBundleID: "com.example.cache",
                                                  guard: pathGuard)
        #expect(candidate.snapshot.path == fixture.path("Library/Logs/old.log"))
        #expect(candidate.snapshot.kind == .file)
        #expect(candidate.ruleID == "user-logs")
        #expect(candidate.ownerBundleID == "com.example.cache")
    }

    @Test func makeRefusesDeniedPath() {
        #expect(throws: CandidateError.denied(.credentials)) {
            try CleanupCandidate.make(path: fixture.path("Library/Caches/traps/link-to-fake-ssh/config"),
                                      ruleID: "test", guard: pathGuard)
        }
    }

    @Test func makeRefusesMissingFile() {
        #expect(throws: CandidateError.missing(fixture.path("Library/Logs/gone.log"))) {
            try CleanupCandidate.make(path: fixture.path("Library/Logs/gone.log"), ruleID: "test", guard: pathGuard)
        }
    }
}
