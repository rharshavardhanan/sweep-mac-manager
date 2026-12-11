import Foundation
import Synchronization
import Testing
@testable import SweepCore

@Suite("This Mac: volumes and System Data")
struct DiskReportTests {
    /// The shape `diskutil apfs list -plist` prints, with made-up numbers.
    var samplePlist: Data {
        get throws {
            func volume(_ name: String, _ role: String, _ device: String, _ bytes: Int) -> [String: Any] {
                ["Name": name, "Roles": [role], "DeviceIdentifier": device, "CapacityInUse": bytes]
            }
            let plist: [String: Any] = ["Containers": [
                ["ContainerReference": "disk1", "CapacityCeiling": 500, "CapacityFree": 400,
                 "Volumes": [volume("iSCPreboot", "Preboot", "disk1s1", 100)]],
                ["ContainerReference": "disk3", "CapacityCeiling": 10_000, "CapacityFree": 4_000,
                 "Volumes": [volume("Macintosh HD", "System", "disk3s1", 1_000), volume("Preboot", "Preboot", "disk3s2", 500),
                             volume("Recovery", "Recovery", "disk3s3", 200), volume("Data", "Data", "disk3s5", 4_300)]],
            ]]
            return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        }
    }

    func folder(_ name: String, _ bytes: Int64 = 0, _ children: [ScanNode] = []) -> ScanNode {
        ScanNode(name: name, kind: .folder, allocatedBytes: bytes + children.reduce(0) { $0 + $1.allocatedBytes },
                 children: children)
    }

    @Test func parsesContainersVolumesAndRoles() throws {
        let containers = try APFSContainer.parse(samplePlist)
        #expect(containers.map(\.reference) == ["disk1", "disk3"])
        let boot = try #require(containers.last)
        #expect(boot.capacity == 10_000 && boot.free == 4_000)
        #expect(boot.volumes.map(\.name) == ["Macintosh HD", "Preboot", "Recovery", "Data"])
        #expect(boot.dataVolume?.bytesInUse == 4_300)
    }

    @Test func findsTheBootContainerFromTheDataVolumeDevice() throws {
        let containers = try APFSContainer.parse(samplePlist)
        #expect(APFSContainer.containing(device: "/dev/disk3s5", in: containers)?.reference == "disk3")
        #expect(APFSContainer.containing(device: "/dev/disk9s1", in: containers) == nil)
    }

    @Test func readsThisMacsVolumes() throws {
        let boot = try APFSContainer.boot()
        #expect((boot.dataVolume?.bytesInUse ?? 0) > 0)
        #expect(boot.free > 0 && boot.capacity > boot.free)
    }

    @Test func unexplainedIsTheRemainder() {
        #expect(DiskReport.unexplained(dataInUse: 100, measured: 70) == (bytes: 30, overcount: 0))
    }

    @Test func overcountIsReportedNotNegative() {
        #expect(DiskReport.unexplained(dataInUse: 100, measured: 130) == (bytes: 0, overcount: 30))
    }

    @Test func namedPartsAreFoundInTheTrees() async throws {
        let fixture = try FixtureFactory.make()
        let home = try await FolderScanner().scan(URL(fileURLWithPath: fixture.home), progress: nil)
        let other = folder("Data", 0, [
            folder("Library", 0, [folder("Caches", 100)]),
            folder("private", 0, [folder("var", 0, [folder("vm", 2_000), folder("folders", 0, [folder("xy", 0, [folder("me", 500)])])])]),
        ])
        let report = DiskReport.assemble(container: try APFSContainer.parse(samplePlist)[1], purgeableBytes: 0,
                                         snapshotCount: 0, home: home, other: other,
                                         userTempPath: "private/var/folders/xy/me")
        func part(_ id: String) -> DiskReport.MeasuredPart? { report.parts.first { $0.part.id == id } }
        let homeCaches = home.children.first { $0.name == "Library" }?.children.first { $0.name == "Caches" }
        #expect(part("user-caches")?.bytes == homeCaches?.allocatedBytes)
        #expect(part("system-caches")?.bytes == 100)
        #expect(part("swap")?.bytes == 2_000)
        #expect(part("temporary-files")?.bytes == 500)
        #expect(part("system-logs")?.found == false && part("system-logs")?.bytes == 0)
    }

    /// Splitting used space by category counts each byte once: System Data parts stay out of the categories.
    @Test func categoriesLeaveOutSystemData() throws {
        let movies = ScanNode(name: "Movies", kind: .folder, allocatedBytes: 1_000, category: .media)
        let home = folder("home", 50, [folder("Library", 0, [folder("Caches", 300)]), movies])
        let apps = ScanNode(name: "Applications", kind: .folder, allocatedBytes: 1_500, category: .apps)
        let report = DiskReport.assemble(container: try APFSContainer.parse(samplePlist)[1], purgeableBytes: 0,
                                         snapshotCount: 0, home: home, other: folder("Data", 0, [apps]),
                                         userTempPath: "private/var/folders/xy/me")
        #expect(report.categoryBytes == [.media: 1_000, .apps: 1_500, .other: 50])
        #expect(report.categoryBytes.values.reduce(0, +) == report.segment(.home) + report.segment(.applicationsAndOther))
    }

    @Test func segmentsCoverTheWholeDisk() throws {
        let container = try APFSContainer.parse(samplePlist)[1]
        let home = folder("home", 0, [folder("Library", 0, [folder("Caches", 300)]), folder("Documents", 1_700)])
        let other = folder("Data", 0, [folder("Applications", 1_500), folder("Library", 0, [folder("Caches", 100)])])
        let report = DiskReport.assemble(container: container, purgeableBytes: 0, snapshotCount: 0, home: home,
                                         other: other, userTempPath: "private/var/folders/xy/me")
        let total = report.segments.reduce(0) { $0 + $1.bytes }
        #expect(total == 1_000 + 500 + 200 + 4_300 + 4_000, "volumes in use plus free space")
        #expect(report.segment(.systemData) == 400, "both caches folders")
        #expect(report.segment(.home) == 1_700, "home minus its System Data parts")
        #expect(report.segment(.unexplained) == 4_300 - 2_000 - 1_600)
    }

    @Test func everyPartHasAnExplanationAndAHandling() {
        #expect(Set(SystemDataPart.all.map(\.id)).count == SystemDataPart.all.count)
        for part in SystemDataPart.all {
            #expect(!part.title.isEmpty && !part.explanation.isEmpty && !part.locations.isEmpty, "\(part.id)")
        }
    }

    /// A report is many scans in a row; the running total must keep growing, not restart at each folder.
    @Test func progressKeepsCountingAcrossScans() {
        let seen = Mutex<[ScanProgress]>([])
        let shifted = DiskReport.continuing({ progress in seen.withLock { $0.append(progress) } }, after: 10, 1000)
        shifted?(ScanProgress(items: 2, bytes: 30, currentFolder: "/Library"))
        #expect(seen.withLock { $0 } == [ScanProgress(items: 12, bytes: 1030, currentFolder: "/Library")])
        #expect(DiskReport.continuing(nil, after: 10, 1000) == nil)
    }

    /// The temp folder must be named the way the Data volume names it (/private/var/…), or it is never found.
    @Test func userTempPathIsOnTheDataVolume() {
        let path = DiskReport.userTempPath()
        #expect(path.hasPrefix("private/var/folders/"), "\(path)")
        #expect(FileManager.default.fileExists(atPath: "/System/Volumes/Data/" + path))
    }

    /// Folders Sweep builds itself (Users, the rest of the disk) count items the way scanned folders do.
    @Test func groupsCountTheirItems() {
        let small = ScanNode(name: "small", kind: .folder, allocatedBytes: 100, itemCount: 3)
        let large = ScanNode(name: "large", kind: .folder, allocatedBytes: 300, itemCount: 5)
        let group = DiskReport.group("Users", [small, large])
        #expect(group.allocatedBytes == 400)
        #expect(group.itemCount == 10)   // the two folders themselves, plus 3 + 5 inside them
        #expect(group.children.map { $0.name } == ["large", "small"])
    }
}
