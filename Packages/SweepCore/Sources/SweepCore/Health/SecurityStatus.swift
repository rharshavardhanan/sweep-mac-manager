import Foundation

/// Whether macOS's built-in protections are on: System Integrity Protection,
/// Gatekeeper, FileVault and the firewall, plus the XProtect definitions version.
/// Only reads, through the same tools an administrator would type.
public struct SecurityStatus: Sendable, Equatable {
    public enum State: Sendable {
        case on, off
        /// Sweep couldn't tell. Never shown as on or as off.
        case unknown
    }

    public let systemIntegrity: State
    public let gatekeeper: State
    public let fileVault: State
    public let firewall: State
    /// Apple's malware definitions, such as "5377".
    public let xprotectVersion: String?
    /// When those definitions were last updated on this Mac.
    public var xprotectDate: Date? = nil

    public static func current() -> SecurityStatus {
        let (sip, gatekeeper, fileVault, firewall) = parse(
            sip: ExternalCommand.output("/usr/bin/csrutil", ["status"]),
            gatekeeper: ExternalCommand.output("/usr/sbin/spctl", ["--status"]),
            fileVault: ExternalCommand.output("/usr/bin/fdesetup", ["status"]),
            firewall: ExternalCommand.output("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"]))
        let xprotect = xprotect()
        return SecurityStatus(systemIntegrity: sip, gatekeeper: gatekeeper, fileVault: fileVault, firewall: firewall,
                              xprotectVersion: xprotect?.version, xprotectDate: xprotect?.date)
    }

    /// Reads each tool's printed answer. Anything Sweep doesn't recognise is `.unknown`.
    static func parse(sip: String?, gatekeeper: String?, fileVault: String?,
                      firewall: String?) -> (State, State, State, State) {
        func state(_ text: String?, on: String, off: String) -> State {
            guard let text else { return .unknown }
            return text.contains(on) ? .on : text.contains(off) ? .off : .unknown
        }
        // 0 is off; 1 is on; 2 is on and blocking everything that isn't essential.
        let firewallState: State = switch firewall?.firstMatch(of: /State = (\d)/)?.1 {
        case "0": .off
        case "1", "2": .on
        default: .unknown
        }
        return (state(sip, on: "status: enabled.", off: "status: disabled."),
                state(gatekeeper, on: "assessments enabled", off: "assessments disabled"),
                state(fileVault, on: "FileVault is On.", off: "FileVault is Off."),
                firewallState)
    }

    /// macOS keeps XProtect in two places: the copy updated in the background (`/var/protected`) and the one in the
    /// system image. The newer version is the one in use.
    private static func xprotect() -> (version: String, date: Date?)? {
        ["/var/protected/xprotect/XProtect.bundle/Contents", "/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents"]
            .compactMap { folder -> (version: String, date: Date?)? in
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: folder + "/Info.plist")),
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                      let version = plist["CFBundleShortVersionString"] as? String else { return nil }
                let date = (try? FileManager.default.attributesOfItem(atPath: folder + "/Resources/XProtect.yara"))?[.modificationDate] as? Date
                return (version, date)
            }
            .max { $0.version.compare($1.version, options: .numeric) == .orderedAscending }
    }
}
