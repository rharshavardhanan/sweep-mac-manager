import Darwin
import Foundation
@testable import SweepCore

/// A private APFS volume on a sparse disk image inside a fixture. Its Trash is on the image, so nothing a
/// test trashes there ever reaches the real Trash. Detach after use; the small image file stays in /tmp.
struct TestVolume {
    static let hdiutil = "/usr/bin/hdiutil"
    let path: String

    init(in fixture: Fixture, megabytes: Int = 120) throws {
        let name = "vol-" + UUID().uuidString.prefix(8)
        let image = fixture.root.path + "/" + name + ".sparseimage"
        path = fixture.root.path + "/" + name
        _ = try ExternalCommand.run(Self.hdiutil, ["create", "-size", "\(megabytes)m", "-type", "SPARSE", "-fs", "APFS",
                                                   "-volname", "SweepTest", image])
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
        _ = try ExternalCommand.run(Self.hdiutil, ["attach", "-nobrowse", "-mountpoint", path, image])
    }

    func detach() { _ = try? ExternalCommand.run(Self.hdiutil, ["detach", path]) }

    func file(_ name: String) -> String { path + "/" + name }

    var freeBytes: Int64 {
        sync()
        var info = statfs()
        return statfs(path, &info) == 0 ? Int64(info.f_bavail) * Int64(info.f_bsize) : -1
    }

    /// Random bytes, written as a real copy (never a clone).
    @discardableResult
    static func writeRandom(_ path: String, bytes: Int) throws -> Data {
        var data = Data(count: bytes)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
        try data.write(to: URL(fileURLWithPath: path))
        return data
    }

    static func inode(_ path: String) -> UInt64? {
        var info = stat()
        return lstat(path, &info) == 0 ? UInt64(info.st_ino) : nil
    }
}
