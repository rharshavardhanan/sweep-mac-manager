import Foundation
import Testing
@testable import SweepCore

/// The scanner only reads. These tests scan a fresh fixture (or a scratch
/// folder) and compare with `du` and with what the fixture is known to hold.
@Suite("Scanner")
struct ScannerTests {
    let fixture: Fixture

    init() throws { fixture = try FixtureFactory.make() }

    func scan(_ path: String, _ detail: FolderScanner.Detail = .full) async throws -> ScanNode {
        try await FolderScanner(detail: detail).scan(URL(fileURLWithPath: path), progress: nil)
    }

    /// Calls `check` on `node` and everything below it.
    func walk(_ node: ScanNode, _ check: (ScanNode) -> Void) {
        check(node)
        node.children.forEach { walk($0, check) }
    }

    @Test func totalMatchesDuOnFixture() async throws {
        let root = try await scan(fixture.home)
        let du = try duKiB(fixture.home)
        #expect(abs(root.allocatedBytes / 1024 - du) <= 4, "Sweep \(root.allocatedBytes / 1024) KiB vs du \(du) KiB")
    }

    @Test func hardLinksCountedOnce() async throws {
        let folder = try await scan(fixture.path("Library/Caches/links"))
        let pair = try FileSnapshot.capture(CanonicalPath(fixture.path("Library/Caches/links/pair-a")))
        let shared = try FileSnapshot.capture(CanonicalPath(fixture.path("Library/Caches/links/shared")))
        #expect(folder.allocatedBytes == pair.allocatedBytes + shared.allocatedBytes)
    }

    @Test func sparseFileCountsAllocatedSpace() async throws {
        let downloads = try await scan(fixture.path("Downloads"))
        #expect(downloads.allocatedBytes < 1 << 20, "a 2 GiB sparse file uses almost no space")
    }

    @Test func symlinkIsNotFollowed() async throws {
        let traps = try await scan(fixture.path("Library/Caches/traps"))
        #expect(traps.allocatedBytes < 64 << 10, "the links to /System and ~/.ssh count only as links")
        #expect(traps.children.allSatisfy { $0.kind == .symlink })
        #expect(traps.children.count == 4)
    }

    @Test func packageIsOneTile() async throws {
        let apps = try await scan(fixture.path("Applications"))
        let fake = try #require(apps.children.first { $0.name == "Fake.app" })
        #expect(fake.kind == .package)
        #expect(fake.children.isEmpty)
        #expect(fake.allocatedBytes > 0 && fake.itemCount >= 4)
    }

    @Test func filesPastTheLimitMergeIntoOneTile() async throws {
        let folder = try scratch()
        for size in 1...105 { try makeFile(folder + "/file-\(size)", String(repeating: "x", count: size * 4096)) }
        let node = try await scan(folder)
        let merged = try #require(node.children.first { if case .smallerFiles = $0.kind { true } else { false } })
        #expect(node.children.count == FolderScanner.fileTileLimit + 1)
        #expect(merged.kind == .smallerFiles(5))
        #expect(merged.allocatedBytes == (1...5).reduce(0) { $0 + Int64($1 * 4096) })
        #expect(node.children.first?.name == "file-105")
    }

    @Test func unreadableFolderIsMarked() async throws {
        let folder = try scratch()
        try makeFile(folder + "/locked/secret.txt")
        chmod(folder + "/locked", 0o000)
        let node = try await scan(folder)
        chmod(folder + "/locked", 0o755)
        let locked = try #require(node.children.first { $0.name == "locked" })
        #expect(locked.kind == .unreadable)
        #expect(locked.allocatedBytes == 0)
    }

    @Test func childrenAreSortedBySize() async throws {
        walk(try await scan(fixture.home)) { node in
            let sizes = node.children.map(\.allocatedBytes)
            #expect(sizes == sizes.sorted(by: >), "\(node.name)")
        }
    }

    @Test func foldersOnlyKeepsNoFileTiles() async throws {
        let full = try await scan(fixture.home)
        let folders = try await scan(fixture.home, .foldersOnly)
        walk(folders) { #expect($0.kind != .file && $0.kind != .symlink, "\($0.name)") }
        #expect(folders.allocatedBytes == full.allocatedBytes)
    }

    @Test func downloadPolicyIsOffAfterScan() async throws {
        _ = try await scan(fixture.path("Library/Logs"))
        #expect(DatalessPolicy.downloadsForbidden)
    }
}

/// The dataless check that replaced the per-file iCloud key: local items, empty or not, are never cloud-only.
@Suite struct CloudOnlyCheckTests {
    @Test func localItemsAreNotCloudOnly() throws {
        let root = try scratch()
        try makeFile(root + "/full.txt", "data")
        try makeFile(root + "/empty.txt", "")
        try FileManager.default.createDirectory(atPath: root + "/folder", withIntermediateDirectories: true)
        for name in ["full.txt", "empty.txt", "folder"] {
            let url = URL(fileURLWithPath: root + "/" + name)
            let values = try url.resourceValues(forKeys: FolderScanner.keys)
            #expect(!FolderScanner.isCloudOnly(url, values), "\(name)")
        }
        #expect(!FolderScanner.keys.contains(.ubiquitousItemDownloadingStatusKey), "the per-file File Provider lookup stays out")
    }
}
