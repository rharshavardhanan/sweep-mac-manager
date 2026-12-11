import Foundation
import Security

/// Who may talk to whom. The helper accepts XPC only from a process signed as Sweep by its own team, and Sweep only
/// talks to a helper signed as the helper by its own team. Apple's code-signing check enforces both, inside the
/// kernel's view of each process, so a renamed copy, or one re-signed by anyone else, is refused.
public enum HelperIdentity {
    public static let appID = "io.github.rharshavardhanan.Sweep"
    public static let helperID = "io.github.rharshavardhanan.Sweep.Helper"
    /// The team that signed this very program, read from its own signature. Sweep and its helper are built and signed
    /// together, so each demands that the other has the same signer. Nil for an unsigned or ad-hoc build.
    public static let teamID: String? = ownTeamID()
    /// The Mach service the helper listens on, also its launchd label.
    public static let machService = helperID
    /// The launchd plist inside `Sweep.app/Contents/Library/LaunchDaemons`.
    public static let plistName = helperID + ".plist"

    /// Without a team the answer is `never`: a build no developer signed trusts nothing.
    public static func requirement(for identifier: String, team: String? = teamID) -> String {
        guard let team else { return "never" }
        return "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    }

    /// What the helper demands of its caller.
    public static var appRequirement: String { requirement(for: appID) }
    /// What Sweep demands of the helper.
    public static var helperRequirement: String { requirement(for: helperID) }

    private static func ownTeamID() -> String? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// True when the text is a requirement the Security framework can compile.
    public static func compiles(_ requirement: String) -> Bool {
        var compiled: SecRequirement?
        return SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess && compiled != nil
    }
}

/// The helper's whole vocabulary. Each case is one named job with one fixed command (an absolute program and an
/// argument array, never a shell string). Its input is checked before any command exists. There is no case that
/// takes a command, so the helper can't be asked to run anything else.
public enum HelperOperation: Sendable, Equatable {
    case flushDNS
    case reindexSpotlight(volume: String)
    case deleteLocalSnapshot(date: String)
    case thinLocalSnapshots(volume: String)
    case dumpBackgroundItems
    case bootoutSystemDaemon(label: String)
    /// Moves one root-owned junk file to the Trash through `RemovalEngine`; it has no command of its own.
    case trashSystemItem(path: String)

    public struct Command: Sendable, Equatable, CustomStringConvertible {
        public let executable: String
        public let arguments: [String]
        public init(_ executable: String, _ arguments: [String]) { self.executable = executable; self.arguments = arguments }
        /// As a person would type it, for the dry-run message.
        public var description: String { ([executable] + arguments).joined(separator: " ") }
    }

    public enum Refusal: Error, Sendable, Equatable {
        case notAVolume(String)
        case notASnapshotDate(String)
        case notALabel(String)
        case appleDaemon(String)
        case noSuchDaemon(String)
    }

    public var title: String {
        switch self {
        case .flushDNS: "Flush DNS cache"
        case .reindexSpotlight: "Rebuild Spotlight index"
        case .deleteLocalSnapshot: "Delete local snapshot"
        case .thinLocalSnapshots: "Thin local snapshots"
        case .dumpBackgroundItems: "List background items"
        case .bootoutSystemDaemon: "Stop launch daemon"
        case .trashSystemItem: "Move system junk to the Trash"
        }
    }

    /// The commands this operation runs, in order, once its input passes.
    /// - Parameters:
    ///   - mountedVolumes: the volumes a Spotlight or snapshot job may name.
    ///   - daemonPlist: whether `/Library/LaunchDaemons/<label>.plist` exists.
    public func commands(mountedVolumes: @autoclosure () -> [String] = HelperOperation.mountedVolumes(),
                         daemonPlist: (String) -> Bool = { FileManager.default.fileExists(atPath: "/Library/LaunchDaemons/\($0).plist") })
        throws(Refusal) -> [Command] {
        switch self {
        case .flushDNS:
            return [Command("/usr/bin/dscacheutil", ["-flushcache"]), Command("/usr/bin/killall", ["-HUP", "mDNSResponder"])]
        case .reindexSpotlight(let volume):
            try Self.check(volume: volume, among: mountedVolumes())
            return [Command("/usr/bin/mdutil", ["-E", volume])]
        case .deleteLocalSnapshot(let date):
            guard date.wholeMatch(of: /\d{4}-\d{2}-\d{2}-\d{6}/) != nil else { throw .notASnapshotDate(date) }
            return [Command("/usr/bin/tmutil", ["deletelocalsnapshots", date])]
        case .thinLocalSnapshots(let volume):
            try Self.check(volume: volume, among: mountedVolumes())
            // Free up to 10 GB, at urgency 4 (of 1–4): what macOS itself does when space runs low.
            return [Command("/usr/bin/tmutil", ["thinlocalsnapshots", volume, "10000000000", "4"])]
        case .dumpBackgroundItems:
            return [Command("/usr/bin/sfltool", ["dumpbtm"])]
        case .bootoutSystemDaemon(let label):
            guard label.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]*/) != nil, !label.contains("..") else { throw .notALabel(label) }
            guard !label.lowercased().hasPrefix("com.apple.") else { throw .appleDaemon(label) }
            guard daemonPlist(label) else { throw .noSuchDaemon(label) }
            return [RemovalEngine.systemDaemonStopCommand(label: label)]
        case .trashSystemItem:
            return []
        }
    }

    /// `/` or a volume mounted under `/Volumes`, exactly as listed: no `..`, no sub-folder.
    private static func check(volume: String, among mounted: [String]) throws(Refusal) {
        let isVolume = volume == "/" || (volume.hasPrefix("/Volumes/") && !volume.dropFirst(9).contains("/")
                                         && volume != "/Volumes/" && !volume.contains(".."))
        guard isVolume, mounted.contains(volume) else { throw .notAVolume(volume) }
    }

    /// Every mounted volume's path, including `/`.
    public static func mountedVolumes() -> [String] {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []).map(\.path)
    }
}
