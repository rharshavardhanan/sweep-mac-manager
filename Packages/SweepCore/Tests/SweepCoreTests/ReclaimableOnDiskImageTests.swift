import Darwin
import Foundation
import Testing
@testable import SweepCore

/// Checks "space you'd get back" against the disk itself, not against Sweep's own arithmetic:
/// on a private APFS disk image, creating a copy, a clone and a hard link costs exactly what
/// removing the copy and the clone would give back. Nothing is deleted; the image stays in the fixture.
@Suite("Reclaimable on a real APFS volume")
struct ReclaimableOnDiskImageTests {
    private func freeBytes(_ path: String) -> Int64 {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return -1 }
        return Int64(info.f_bavail) * Int64(info.f_bsize)
    }

    /// Flush, then give APFS a moment to settle its free-space count.
    private func settledFree(_ path: String) async throws -> Int64 {
        sync()
        try await Task.sleep(for: .milliseconds(500))
        return freeBytes(path)
    }

    @Test func groupFigureMatchesTheFreeSpaceDrop() async throws {
        let fixture = try FixtureFactory.make()
        let disk = try TestVolume(in: fixture, megabytes: 200)
        defer { disk.detach() }
        let volume = disk.path

        let a = volume + "/a.bin", b = volume + "/b.bin", c = volume + "/c.bin", d = volume + "/d.bin"
        var bytes = Data(count: 32 << 20)
        bytes.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
        try bytes.write(to: URL(fileURLWithPath: a))
        let free0 = try await settledFree(volume)

        try bytes.write(to: URL(fileURLWithPath: b))                      // a byte copy: new blocks
        #expect(clonefile(a, c, UInt32(CLONE_NOFOLLOW)) == 0)            // a clone: shares a's blocks
        #expect(link(a, d) == 0)                                          // a hard link: the same file
        let free1 = try await settledFree(volume)
        let cost = free0 - free1

        let groups = await DuplicateFinder().find(in: [volume], home: fixture.home, pathGuard: try fixture.pathGuard())
        let group = try #require(groups.first)
        #expect(groups.count == 1)
        let names = Set(group.files.map { ($0.path as NSString).lastPathComponent })
        #expect(names.isSuperset(of: ["b.bin", "c.bin"]) && names.intersection(["a.bin", "d.bin"]).count == 1, "\(names)")

        let removing = group.files.filter { ["b.bin", "c.bin"].contains(($0.path as NSString).lastPathComponent) }.map(\.id)
        let figure = group.reclaimableBytes(removing: removing)
        print("MEASURED free0=\(free0) free1=\(free1) drop=\(cost) sweepFigure=\(figure) gap=\(figure - cost)")
        #expect(cost > 30 << 20, "the copy must have cost real space")
        #expect(abs(figure - cost) <= cost / 100, "Sweep says \(figure), the disk lost \(cost)")
    }
}
