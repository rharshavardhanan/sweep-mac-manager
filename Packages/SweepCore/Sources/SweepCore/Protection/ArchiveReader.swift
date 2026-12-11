import Foundation

/// Looks inside downloaded archives without unpacking them onto the disk.
/// - ZIP: lists members with `zipinfo`, then streams each one into memory with `unzip -p`.
/// - DMG: mounts read-only, hidden from Finder, never auto-opened, at a random folder; always detached afterwards.
enum ArchiveReader {
    /// Members bigger than this are skipped, as plain files are.
    static let memberLimit: Int64 = 100 << 20

    struct Member: Equatable {
        let name: String
        let size: Int64
    }

    /// File members of a ZIP (folders left out), from `zipinfo -l`.
    static func zipMembers(_ path: String) -> [Member]? {
        guard let text = try? String(decoding: ExternalCommand.run("/usr/bin/zipinfo", ["-l", path]), as: UTF8.self) else { return nil }
        return zipMembers(listing: text)
    }

    /// Parses `zipinfo -l` rows: `-rw-r--r--  3.0 unx  1234 tx  567 defN 26-Jan-01 00:00 name`.
    static func zipMembers(listing: String) -> [Member] {
        listing.split(whereSeparator: \.isNewline).compactMap { line in
            guard let row = line.wholeMatch(of: /[-dlrwxsStT?]{10}\s+\S+\s+\S+\s+(\d+)\s+\S+\s+\S+\s+\S+\s+\S+\s+\S+\s(.+)/),
                  !row.2.hasSuffix("/"), let size = Int64(row.1) else { return nil }
            return Member(name: String(row.2), size: size)
        }
    }

    /// One member's bytes. `unzip` treats names as patterns, so `[`, `*` and `?` are matched literally.
    static func zipMember(_ path: String, _ name: String) -> Data? {
        let literal = name.replacing(/[\[\*\?]/) { "[" + $0.output + "]" }
        return try? ExternalCommand.run("/usr/bin/unzip", ["-p", "-qq", path, literal])
    }

    /// Mounts a disk image read-only, hands its folder to `body`, and always detaches it. Nil when it can't be
    /// mounted: encrypted (Sweep never asks for its password), damaged, or not really a disk image.
    static func withMountedImage<T>(_ path: String, _ body: (String) -> T) -> T? {
        if let encrypted = ExternalCommand.output("/usr/bin/hdiutil", ["isencrypted", path]), encrypted.contains("encrypted: YES") {
            return nil
        }
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("sweep-scan", isDirectory: true).path
        try? FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        guard let data = try? ExternalCommand.run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen",
                                                                       "-noverify", "-mountrandom", parent, "-plist", path]),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]] else { return nil }
        let mounts = entities.compactMap { $0["mount-point"] as? String }
        let devices = entities.compactMap { $0["dev-entry"] as? String }
        defer {
            // Detach by the whole disk; -force in case a scan left a file handle open.
            if let disk = devices.min(by: { $0.count < $1.count }) {
                _ = try? ExternalCommand.run("/usr/bin/hdiutil", ["detach", disk, "-force", "-quiet"])
            }
        }
        guard let mount = mounts.first else { return nil }
        return body(mount)
    }
}
