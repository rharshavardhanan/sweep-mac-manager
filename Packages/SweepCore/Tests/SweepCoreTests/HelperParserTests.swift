import Testing
@testable import SweepCore

@Suite struct LocalSnapshotsTests {
    @Test func readsSnapshotNamesAndDates() {
        let text = """
            Snapshots for disk /:
            com.apple.TimeMachine.2026-12-10-091500.local
            com.apple.TimeMachine.2026-12-11-101500.local
            """
        let found = LocalSnapshots.parse(text)
        #expect(found.map(\.date) == ["2026-12-10-091500", "2026-12-11-101500"])
        #expect(found.first?.name == "com.apple.TimeMachine.2026-12-10-091500.local")
        // Every date is one the helper will accept.
        for snapshot in found {
            #expect(throws: Never.self) { try HelperOperation.deleteLocalSnapshot(date: snapshot.date).commands(mountedVolumes: ["/"]) }
        }
    }

    @Test func thisMacsListParses() {
        // Read-only. Today this Mac has none, which must parse as an empty list, not fail.
        #expect(LocalSnapshots.parse("Snapshots for disk /:\n").isEmpty)
        _ = LocalSnapshots.list()
    }
}

@Suite struct BackgroundTaskRecordsTests {
    /// Written from `sfltool dumpbtm`'s record format; to be checked against a real dump once the helper is installed.
    static let sample = """
        ========================
         Records for UID 501 : 7C3A1B2C-0000-0000-0000-000000000000
        ========================

         ServiceManagement Records:

         #1:
                         UUID: 11111111-2222-3333-4444-555555555555
                         Name: Docker
               Developer Name: Docker Inc
              Team Identifier: 9BNSXJN65R
                         Type: app (0x2)
                  Disposition: [enabled, allowed, visible, notified] (0xb)
                   Identifier: 2.com.docker.docker
                          URL: file:///Applications/Docker.app/
            Bundle Identifier: com.docker.docker

         #2:
                         UUID: 66666666-7777-8888-9999-000000000000
                         Name: com.evil.updater
               Developer Name: (null)
              Team Identifier: (null)
                         Type: legacy agent (0x10008)
                  Disposition: [disabled, allowed, visible, notified] (0xa)
                   Identifier: 16.com.evil.updater
                          URL: file:///Users/test/Library/LaunchAgents/com.evil.updater.plist
              Executable Path: /Users/test/Library/Application Support/.updater/updater
        """

    @Test func readsEachRecord() {
        let records = BackgroundTaskRecords.parse(Self.sample)
        #expect(records.count == 2)
        #expect(records[0].name == "Docker")
        #expect(records[0].teamID == "9BNSXJN65R")
        #expect(records[0].type == "app")
        #expect(records[0].enabled)
        #expect(records[0].bundleID == "com.docker.docker")
        #expect(records[0].path == "/Applications/Docker.app")
        #expect(records[1].developer == nil && records[1].teamID == nil)
        #expect(records[1].type == "legacy agent")
        #expect(!records[1].enabled)
        #expect(records[1].path == "/Users/test/Library/Application Support/.updater/updater")
    }

    @Test func emptyOrForeignTextGivesNothing() {
        #expect(BackgroundTaskRecords.parse("").isEmpty)
        #expect(BackgroundTaskRecords.parse("sfltool: must be run as root\n").isEmpty)
    }
}
