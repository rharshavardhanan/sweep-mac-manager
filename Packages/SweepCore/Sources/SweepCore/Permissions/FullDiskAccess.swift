import Darwin
import Foundation

/// Whether Sweep has Full Disk Access. macOS offers no API to ask, so this is inferred by probing.
public enum FullDiskAccessStatus: Sendable, Equatable {
    case granted
    case notGranted
    /// None of the probe paths gave a conclusive answer (for example, none exist on this Mac).
    case unknown
}

/// The outcome of trying to open one protected path.
public enum ProbeResult: Sendable, Equatable {
    case readable
    /// `EPERM`: the privacy system (TCC) refused. This is the signal that FDA is missing.
    case notPermitted
    /// `ENOENT`: nothing at that path.
    case missing
    /// Any other errno, for example `EACCES` (ordinary POSIX permissions) or `ELOOP` (a symlink we refused to follow).
    case otherError(Int32)
}

public enum FullDiskAccess {
    /// Paths only an app with Full Disk Access can open.
    /// Measured on macOS 27.2.1 (2026-12-10): every one returns `EPERM` without FDA.
    public static var defaultProbePaths: [String] {
        let home = NSHomeDirectory()
        return [
            home + "/Library/Safari",
            home + "/Library/Mail",
            home + "/Library/Messages",
            home + "/Library/Containers/com.apple.Safari",
            "/Library/Application Support/com.apple.TCC",
            "/Library/Preferences/com.apple.TimeMachine.plist",
        ]
    }

    /// Opens `path` read-only without following a final symlink, closes it at once, and reports why it failed if it did.
    /// Contents are never read: the privacy check happens at `open()`, so opening is enough.
    public static func probe(_ path: String) -> ProbeResult {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW)
        if descriptor >= 0 {
            close(descriptor)
            return .readable
        }
        switch errno {
        case EPERM: return .notPermitted
        case ENOENT: return .missing
        case let code: return .otherError(code)
        }
    }

    /// One readable path proves access. Otherwise, one refusal proves its absence. Anything else is inconclusive.
    public static func classify(_ results: [ProbeResult]) -> FullDiskAccessStatus {
        if results.contains(.readable) { return .granted }
        if results.contains(.notPermitted) { return .notGranted }
        return .unknown
    }

    /// Probes every path and classifies the results. Takes microseconds, so it is safe to call from the main actor.
    public static func status(probing paths: [String] = defaultProbePaths) -> FullDiskAccessStatus {
        classify(paths.map(probe))
    }
}
