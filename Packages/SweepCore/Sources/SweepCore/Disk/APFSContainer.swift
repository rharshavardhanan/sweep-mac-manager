import Darwin
import Foundation

public struct APFSVolume: Sendable, Equatable {
    public let name: String
    /// What the volume is for: "System" (macOS itself), "Data", "Preboot", "Recovery", "VM", …
    public let roles: [String]
    /// Such as "disk3s5".
    public let device: String
    public let bytesInUse: Int64
}

/// One APFS container: a slice of the disk that its volumes share. The Mac's
/// internal disk is one container holding macOS, its Data volume and a few
/// small support volumes.
public struct APFSContainer: Sendable, Equatable {
    public let reference: String
    public let capacity: Int64
    public let free: Int64
    public let volumes: [APFSVolume]

    public var dataVolume: APFSVolume? { volumes.first { $0.roles.contains("Data") } }

    /// Reads the list printed by `diskutil apfs list -plist`.
    static func parse(_ plist: Data) throws -> [APFSContainer] {
        guard let root = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any],
              let containers = root["Containers"] as? [[String: Any]] else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        func bytes(_ value: Any?) -> Int64 { (value as? NSNumber)?.int64Value ?? 0 }
        return containers.map { container in
            let volumes = (container["Volumes"] as? [[String: Any]] ?? []).map { volume in
                APFSVolume(name: volume["Name"] as? String ?? "", roles: volume["Roles"] as? [String] ?? [],
                           device: volume["DeviceIdentifier"] as? String ?? "", bytesInUse: bytes(volume["CapacityInUse"]))
            }
            return APFSContainer(reference: container["ContainerReference"] as? String ?? "",
                                 capacity: bytes(container["CapacityCeiling"]), free: bytes(container["CapacityFree"]),
                                 volumes: volumes)
        }
    }

    /// The container holding the volume mounted from `device`, such as "/dev/disk3s5".
    static func containing(device: String, in containers: [APFSContainer]) -> APFSContainer? {
        let name = device.hasPrefix("/dev/") ? String(device.dropFirst(5)) : device
        return containers.first { $0.volumes.contains { $0.device == name } }
    }

    /// The container this Mac is running from, found through its Data volume.
    public static func boot() throws -> APFSContainer {
        let plist = try ExternalCommand.run("/usr/sbin/diskutil", ["apfs", "list", "-plist"])
        var info = statfs()
        guard statfs("/System/Volumes/Data", &info) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let device = withUnsafeBytes(of: info.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        guard let boot = containing(device: device, in: try parse(plist)) else { throw CocoaError(.fileReadNoSuchFile) }
        return boot
    }
}
