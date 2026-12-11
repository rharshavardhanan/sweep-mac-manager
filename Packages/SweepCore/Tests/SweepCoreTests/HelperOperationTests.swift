import Foundation
import Testing
@testable import SweepCore

/// The helper's allow-list: each named job runs exactly one fixed command, and bad input never becomes a command.
@Suite struct HelperOperationTests {
    let volumes = ["/", "/Volumes/Backup"]

    private func commands(_ operation: HelperOperation, daemon: Bool = true) throws(HelperOperation.Refusal) -> [String] {
        try operation.commands(mountedVolumes: volumes, daemonPlist: { _ in daemon }).map(\.description)
    }

    @Test func eachOperationRunsItsFixedCommand() throws {
        #expect(try commands(.flushDNS) == ["/usr/bin/dscacheutil -flushcache", "/usr/bin/killall -HUP mDNSResponder"])
        #expect(try commands(.reindexSpotlight(volume: "/Volumes/Backup")) == ["/usr/bin/mdutil -E /Volumes/Backup"])
        #expect(try commands(.deleteLocalSnapshot(date: "2026-12-11-101500"))
                == ["/usr/bin/tmutil deletelocalsnapshots 2026-12-11-101500"])
        #expect(try commands(.thinLocalSnapshots(volume: "/")) == ["/usr/bin/tmutil thinlocalsnapshots / 10000000000 4"])
        #expect(try commands(.dumpBackgroundItems) == ["/usr/bin/sfltool dumpbtm"])
        #expect(try commands(.bootoutSystemDaemon(label: "com.example.updater")) == ["/bin/launchctl bootout system/com.example.updater"])
        #expect(try commands(.trashSystemItem(path: "/Library/Caches/x")).isEmpty)
        // Every executable is absolute.
        let all: [HelperOperation] = [.flushDNS, .reindexSpotlight(volume: "/"), .deleteLocalSnapshot(date: "2026-01-01-000000"),
                                      .thinLocalSnapshots(volume: "/"), .dumpBackgroundItems, .bootoutSystemDaemon(label: "a.b")]
        for operation in all {
            #expect(try operation.commands(mountedVolumes: volumes, daemonPlist: { _ in true }).allSatisfy { $0.executable.hasPrefix("/") })
        }
    }

    @Test(arguments: ["/Volumes/Missing", "/Volumes/Backup/..", "/Volumes/Backup/sub", "/Users", "Volumes/Backup", "/Volumes/", "; rm"])
    func refusesAVolumeThatIsNotMounted(_ volume: String) {
        #expect(throws: HelperOperation.Refusal.notAVolume(volume)) { try commands(.reindexSpotlight(volume: volume)) }
        #expect(throws: HelperOperation.Refusal.notAVolume(volume)) { try commands(.thinLocalSnapshots(volume: volume)) }
    }

    @Test(arguments: ["2026-12-11", "2026-12-11-1015", "2026-12-11-101500 -x", "../2026-12-11-101500", ""])
    func refusesAnythingButASnapshotDate(_ date: String) {
        #expect(throws: HelperOperation.Refusal.notASnapshotDate(date)) { try commands(.deleteLocalSnapshot(date: date)) }
    }

    @Test func refusesBadOrAppleOrMissingLabels() {
        for label in ["a/b", "..", "a..b", "-rf", "", "x y", "gui/501"] {
            #expect(throws: HelperOperation.Refusal.notALabel(label)) { try commands(.bootoutSystemDaemon(label: label)) }
        }
        #expect(throws: HelperOperation.Refusal.appleDaemon("com.apple.mDNSResponder")) {
            try commands(.bootoutSystemDaemon(label: "com.apple.mDNSResponder"))
        }
        #expect(throws: HelperOperation.Refusal.noSuchDaemon("com.example.gone")) {
            try commands(.bootoutSystemDaemon(label: "com.example.gone"), daemon: false)
        }
    }

    @Test func signingRequirementsNameEachSideAndCompile() {
        let app = HelperIdentity.requirement(for: HelperIdentity.appID, team: "ABCDE12345")
        #expect(app == #"anchor apple generic and identifier "\#(HelperIdentity.appID)" and certificate leaf[subject.OU] = "ABCDE12345""#)
        #expect(HelperIdentity.requirement(for: HelperIdentity.helperID, team: "ABCDE12345")
                    .contains(#"identifier "\#(HelperIdentity.helperID)""#))
        #expect(HelperIdentity.compiles(app))
        #expect(!HelperIdentity.compiles("identifier and and"))
    }

    /// An unsigned or ad-hoc build has no team, so it trusts nothing. `swift test` runs ad-hoc signed.
    @Test func withoutATeamNothingIsTrusted() {
        #expect(HelperIdentity.requirement(for: HelperIdentity.appID, team: nil) == "never")
        #expect(HelperIdentity.compiles("never"))
        #expect(HelperIdentity.teamID == nil)
        #expect(HelperIdentity.appRequirement == "never" && HelperIdentity.helperRequirement == "never")
    }
}

@Suite struct SystemPathGuardTests {
    @Test func realFoldersAllowOnlyWhatIsInsideAndRotatedLogs() {
        let allow = SystemPathGuard()
        func ok(_ path: String) -> Bool { allow.allows(CanonicalPath(trusted: path)) }
        #expect(ok("/Library/Caches/com.example.foo/x.db"))
        #expect(ok("/Library/Logs/DiagnosticReports/old.ips"))
        #expect(ok("/private/var/log/system.log.0.gz"))
        #expect(ok("/private/var/log/wifi.log.bz2"))
        #expect(ok("/private/var/log/install.log.1"))
        #expect(!ok("/Library/Caches"))
        #expect(!ok("/Library/Logs"))
        #expect(!ok("/private/var/log/system.log"))
        #expect(!ok("/private/var/log/asl/old.asl.gz"))   // only the log folder itself
        #expect(!ok("/System/Library/Caches/x"))
        #expect(!ok("/Library/Keychains/System.keychain"))
        #expect(!ok("/private/var/db/x.gz"))
    }

    @Test func aLinkCannotLeadOut() throws {
        let fixture = try FixtureFactory.make()
        let caches = fixture.root.path + "/SysCaches"
        try FileManager.default.createDirectory(atPath: caches + "/real", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: caches + "/escape", withDestinationPath: "/System/Library")
        let allow = SystemPathGuard(folders: [caches], logs: fixture.root.path + "/log")
        #expect(allow.allows(try CanonicalPath(caches + "/real")))
        // The link itself may go (it's inside); what it points to never can.
        #expect(allow.allows(try CanonicalPath(caches + "/escape")))
        #expect(!allow.allows(try CanonicalPath(caches + "/escape/Caches")))
    }

    @Test func theEngineRefusesWhatTheListDoesNot() async throws {
        let fixture = try FixtureFactory.make()
        let inside = fixture.root.path + "/SysCaches/com.example/cache.db"
        let outside = fixture.path("Library/Caches/com.example.fake/cache.db")
        try FileManager.default.createDirectory(atPath: (inside as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: URL(fileURLWithPath: inside))
        try FileManager.default.createDirectory(atPath: (outside as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: outside) { try Data("y".utf8).write(to: URL(fileURLWithPath: outside)) }
        let pathGuard = try fixture.pathGuard()
        let candidates = try [inside, outside].map {
            try CleanupCandidate.make(path: $0, ruleID: RemovalEngine.systemJunkRuleID, guard: pathGuard)
        }
        let engine = RemovalEngine(scope: .fixture(root: fixture.root), mode: .dryRun, pathGuard: pathGuard,
                                   journal: try Journal(directory: fixture.journalDirectory))
        let outcomes = await engine.trashSystemItems(candidates, allowList: SystemPathGuard(folders: [fixture.root.path + "/SysCaches"]))
        #expect(outcomes[candidates[0].id] == .wouldMoveToTrash)
        #expect(outcomes[candidates[1].id] == .skipped(.failed("Not in a folder Sweep may clear for the system.")))
    }
}
